#import "SMWDirectIPClient.h"
#include <string.h>
#include <stdlib.h>
#include <stdint.h>
#include <ctype.h>

static const char kSMWJoinHello[] = "SMWNET/2 JOIN\n";

@interface SMWDirectIPClient ()
@property(nonatomic, strong) nw_connection_t connection;
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, strong) NSMutableData *receiveBuffer;
@property(nonatomic, copy) NSString *host;
@property(nonatomic, copy) NSString *port;
@property(nonatomic, getter=isConnected) BOOL connected;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) BOOL handshakeComplete;
@property(nonatomic) uint32_t sessionID;
@end

@implementation SMWDirectIPClient

- (instancetype)init {
  self = [super init];
  if (self) {
    _queue = dispatch_queue_create("com.smwrecomp.direct-ip", DISPATCH_QUEUE_SERIAL);
    _receiveBuffer = [NSMutableData data];
  }
  return self;
}

- (void)reportConnected:(BOOL)connected message:(NSString *)message {
  SMWDirectIPStatusHandler handler = self.statusHandler;
  dispatch_async(dispatch_get_main_queue(), ^{
    self.connected = connected;
    if (handler) handler(connected, message);
  });
}

- (void)cancelCurrentConnectionOnQueue {
  ++self.generation;
  nw_connection_t oldConnection = self.connection;
  self.connection = nil;
  self.handshakeComplete = NO;
  self.sessionID = 0;
  self.connected = NO;
  if (oldConnection) nw_connection_cancel(oldConnection);
}

- (void)connectToHost:(NSString *)host port:(NSString *)port {
  dispatch_async(self.queue, ^{
    [self cancelCurrentConnectionOnQueue];
    self.host = [host copy];
    self.port = [port copy];
    [self.receiveBuffer setLength:0];
    NSUInteger generation = self.generation;

    nw_endpoint_t endpoint = nw_endpoint_create_host(host.UTF8String, port.UTF8String);
    // Plain TCP without TLS. nw_parameters_create_secure_tcp is the
    // documented constructor and is present in the iOS 26.5 SDK.
    nw_parameters_t parameters = nw_parameters_create_secure_tcp(
        NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    self.connection = nw_connection_create(endpoint, parameters);
    if (!self.connection) {
      [self reportConnected:NO message:@"Could not create the network connection."];
      return;
    }

    __weak typeof(self) weakSelf = self;
    nw_connection_set_state_changed_handler(self.connection, ^(nw_connection_state_t state, nw_error_t error) {
      __strong typeof(weakSelf) self = weakSelf;
      if (!self || generation != self.generation) return;
      switch (state) {
        case nw_connection_state_ready: {
          dispatch_data_t data = dispatch_data_create((void *)kSMWJoinHello, sizeof(kSMWJoinHello) - 1,
              self.queue, ^(void) {});
          nw_connection_send(self.connection, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true,
                             ^(nw_error_t sendError) {
            if (sendError) {
              [self failWithMessage:@"Could not send the join request." generation:generation];
              return;
            }
            [self receiveNextMessageForGeneration:generation];
          });
          break;
        }
        case nw_connection_state_failed:
          if (self.handshakeComplete) {
            self.handshakeComplete = NO;
            self.sessionID = 0;
            self.connection = nil;
            [self reportConnected:NO message:@"The host connection was lost."];
          } else {
            NSString *message = error
                ? [NSString stringWithFormat:@"Connection failed (%d).", nw_error_get_error_code(error)]
                : @"Connection failed.";
            [self failWithMessage:message generation:generation];
          }
          break;
        case nw_connection_state_cancelled:
          if (self.handshakeComplete) {
            self.handshakeComplete = NO;
            self.sessionID = 0;
            self.connection = nil;
            [self reportConnected:NO message:@"The host closed the connection."];
          } else if (self.connection) {
            [self reportConnected:NO message:@"Connection cancelled."];
          }
          break;
        default:
          break;
      }
    });
    nw_connection_set_queue(self.connection, self.queue);
    nw_connection_start(self.connection);
    [self reportConnected:NO message:[NSString stringWithFormat:@"Connecting to %@:%@…", host, port]];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), self.queue, ^{
      if (generation == self.generation && !self.handshakeComplete && self.connection) {
        [self failWithMessage:@"Timed out waiting for the host handshake." generation:generation];
      }
    });
  });
}

- (void)receiveNextMessageForGeneration:(NSUInteger)generation {
  if (!self.connection || generation != self.generation || self.handshakeComplete) return;
  __weak typeof(self) weakSelf = self;
  nw_connection_receive(self.connection, 1, 512, ^(dispatch_data_t content,
      nw_content_context_t context, bool isComplete, nw_error_t error) {
    (void)context;
    __strong typeof(weakSelf) self = weakSelf;
    if (!self || generation != self.generation || self.handshakeComplete) return;
    if (error) {
      [self failWithMessage:@"The host closed the connection during handshake." generation:generation];
      return;
    }
    if (content) {
      const void *bytes = NULL;
      size_t length = 0;
      dispatch_data_t mapped = dispatch_data_create_map(content, &bytes, &length);
      (void)mapped;
      if (bytes && length) [self.receiveBuffer appendBytes:bytes length:length];
      if (self.receiveBuffer.length > 1024) {
        [self failWithMessage:@"Host handshake response was too large." generation:generation];
        return;
      }
      const uint8_t *buffer = self.receiveBuffer.bytes;
      const uint8_t *newline = memchr(buffer, '\n', self.receiveBuffer.length);
      if (newline) {
        NSUInteger lineLength = (NSUInteger)(newline - buffer);
        NSString *line = [[NSString alloc] initWithBytes:buffer length:lineLength
                                                 encoding:NSUTF8StringEncoding];
        NSString *acceptPrefix = @"SMWNET/2 ACCEPT ";
        if ([line hasPrefix:acceptPrefix]) {
          NSString *token = [line substringFromIndex:acceptPrefix.length];
          const char *tokenBytes = token.UTF8String;
          char *end = NULL;
          BOOL validHex = token.length == 8 && tokenBytes != NULL;
          for (NSUInteger i = 0; validHex && i < 8; ++i)
            validHex = isxdigit((unsigned char)tokenBytes[i]) != 0;
          unsigned long parsed = validHex ? strtoul(tokenBytes, &end, 16) : 0;
          if (!validHex || !end || end != tokenBytes + 8 || parsed == 0 || parsed > UINT32_MAX) {
            [self failWithMessage:@"Host returned an invalid UDP session identifier." generation:generation];
            return;
          }
          self.sessionID = (uint32_t)parsed;
          self.handshakeComplete = YES;
          [self reportConnected:YES message:[NSString stringWithFormat:@"TCP Host/Join accepted for %@:%@; paired UDP session negotiated.", self.host, self.port]];
          [self monitorAcceptedConnectionForGeneration:generation];
          return;
        }
        if ([line hasPrefix:@"SMWNET/2 REJECT "]) {
          NSString *reason = [line substringFromIndex:[@"SMWNET/2 REJECT " length]];
          [self failWithMessage:[NSString stringWithFormat:@"Host rejected the connection: %@", reason] generation:generation];
          return;
        }
        [self failWithMessage:@"Host returned an unsupported SMW network protocol response." generation:generation];
        return;
      }
    }
    if (isComplete) {
      [self failWithMessage:@"Host closed the connection before accepting the join request." generation:generation];
      return;
    }
    [self receiveNextMessageForGeneration:generation];
  });
}

- (void)monitorAcceptedConnectionForGeneration:(NSUInteger)generation {
  nw_connection_t connection = self.connection;
  if (!connection || generation != self.generation || !self.handshakeComplete) return;
  __weak typeof(self) weakSelf = self;
  nw_connection_receive(connection, 1, 512, ^(dispatch_data_t content,
      nw_content_context_t context, bool isComplete, nw_error_t error) {
    (void)content; (void)context;
    __strong typeof(weakSelf) self = weakSelf;
    if (!self || generation != self.generation || self.connection != connection ||
        !self.handshakeComplete) return;
    if (error || isComplete) {
      self.handshakeComplete = NO;
      self.sessionID = 0;
      self.connection = nil;
      nw_connection_cancel(connection);
      [self reportConnected:NO message:@"The host closed the direct-IP session."];
      return;
    }
    [self monitorAcceptedConnectionForGeneration:generation];
  });
}

- (void)failWithMessage:(NSString *)message generation:(NSUInteger)generation {
  if (generation != self.generation || self.handshakeComplete) return;
  nw_connection_t failedConnection = self.connection;
  self.connection = nil;
  self.sessionID = 0;
  if (failedConnection) nw_connection_cancel(failedConnection);
  [self reportConnected:NO message:message];
}

- (void)disconnect {
  dispatch_async(self.queue, ^{
    [self cancelCurrentConnectionOnQueue];
  });
}

- (void)dealloc {
  if (_connection) nw_connection_cancel(_connection);
}

@end
