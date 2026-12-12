#import "SMWDirectIPHost.h"
#include <string.h>
#include <stdlib.h>
#include <stdint.h>

static const NSUInteger kSMWMaximumHandshakeBytes = 1024;

@interface SMWDirectIPHost ()
@property(nonatomic, strong) nw_listener_t listener;
@property(nonatomic, strong) nw_connection_t peer;
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, strong) NSMutableData *receiveBuffer;
@property(nonatomic, getter=isListening) BOOL listening;
@property(nonatomic, getter=isPeerConnected) BOOL peerConnected;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) BOOL handshakeAccepted;
@property(nonatomic) uint32_t sessionID;
@end

@implementation SMWDirectIPHost

- (instancetype)init {
  self = [super init];
  if (self) {
    _queue = dispatch_queue_create("com.smwrecomp.direct-ip-host", DISPATCH_QUEUE_SERIAL);
    _receiveBuffer = [NSMutableData data];
  }
  return self;
}

- (void)reportListening:(BOOL)listening peer:(BOOL)peer message:(NSString *)message {
  SMWDirectIPHostStatusHandler handler = self.statusHandler;
  dispatch_async(dispatch_get_main_queue(), ^{
    self.listening = listening;
    self.peerConnected = peer;
    if (handler) handler(listening, peer, message);
  });
}

- (void)startOnPort:(NSString *)port {
  dispatch_async(self.queue, ^{
    [self stopOnQueue];
    NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    unsigned long portNumber = port.longLongValue;
    if (port.length == 0 || [port rangeOfCharacterFromSet:nonDigits].location != NSNotFound || portNumber == 0 || portNumber > 65535) {
      [self reportListening:NO peer:NO message:@"Port must be between 1 and 65535."];
      return;
    }
    // Plain TCP without TLS. nw_parameters_create_secure_tcp is the
    // documented constructor and is present in the iOS 26.5 SDK.
    nw_parameters_t parameters = nw_parameters_create_secure_tcp(
        NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_listener_t listener = nw_listener_create_with_port(port.UTF8String, parameters);
    if (!listener) {
      [self reportListening:NO peer:NO message:@"Could not create the TCP host listener."];
      return;
    }
    NSUInteger generation = self.generation;
    self.listener = listener;
    __weak typeof(self) weakSelf = self;
    nw_listener_set_state_changed_handler(listener, ^(nw_listener_state_t state, nw_error_t error) {
      __strong typeof(weakSelf) self = weakSelf;
      if (!self || generation != self.generation) return;
      switch (state) {
        case nw_listener_state_ready:
          [self reportListening:YES peer:(self.peer != nil)
                        message:[NSString stringWithFormat:@"Hosting direct-IP session on TCP port %@. Waiting for one player.", port]];
          break;
        case nw_listener_state_failed: {
          NSString *message = error
              ? [NSString stringWithFormat:@"Host listener failed (%d).", nw_error_get_error_code(error)]
              : @"Host listener failed.";
          [self stopOnQueue];
          [self reportListening:NO peer:NO message:message];
          break;
        }
        case nw_listener_state_cancelled:
          [self reportListening:NO peer:NO message:@"Direct-IP host stopped."];
          break;
        default:
          break;
      }
    });
    nw_listener_set_queue(listener, self.queue);
    nw_listener_set_new_connection_handler(listener, ^(nw_connection_t connection) {
      __strong typeof(weakSelf) self = weakSelf;
      if (!self || generation != self.generation) {
        nw_connection_cancel(connection);
        return;
      }
      if (self.peer) {
        nw_connection_set_queue(connection, self.queue);
        nw_connection_start(connection);
        [self sendLine:@"SMWNET/2 REJECT BUSY\n" onConnection:connection closeAfterSend:YES];
        return;
      }
      self.peer = connection;
      [self.receiveBuffer setLength:0];
      self.handshakeAccepted = NO;
      nw_connection_set_queue(connection, self.queue);
      __weak typeof(self) weakPeerSelf = self;
      nw_connection_set_state_changed_handler(connection, ^(nw_connection_state_t peerState, nw_error_t peerError) {
        __strong typeof(weakPeerSelf) self = weakPeerSelf;
        if (!self || generation != self.generation || self.peer != connection) return;
        if (peerState == nw_connection_state_failed || peerState == nw_connection_state_cancelled) {
          self.peer = nil;
          self.handshakeAccepted = NO;
          self.sessionID = 0;
          [self.receiveBuffer setLength:0];
          [self reportListening:(self.listener != nil) peer:NO
                        message:peerError ? @"Player disconnected from the host." : @"Player connection closed."];
        }
      });
      nw_connection_start(connection);
      [self receiveJoinRequestForConnection:connection generation:generation];
    });
    nw_listener_start(listener);
  });
}

- (void)receiveJoinRequestForConnection:(nw_connection_t)connection generation:(NSUInteger)generation {
  if (generation != self.generation || self.peer != connection) return;
  __weak typeof(self) weakSelf = self;
  nw_connection_receive(connection, 1, 512, ^(dispatch_data_t content,
      nw_content_context_t context, bool isComplete, nw_error_t error) {
    (void)context;
    __strong typeof(weakSelf) self = weakSelf;
    if (!self || generation != self.generation || self.peer != connection) return;
    if (error) {
      self.peer = nil;
      self.handshakeAccepted = NO;
      self.sessionID = 0;
      nw_connection_cancel(connection);
      [self reportListening:(self.listener != nil) peer:NO message:@"Player failed during join handshake."];
      return;
    }
    if (content) {
      const void *bytes = NULL;
      size_t length = 0;
      dispatch_data_t mapped = dispatch_data_create_map(content, &bytes, &length);
      (void)mapped;
      if (bytes && length) [self.receiveBuffer appendBytes:bytes length:length];
      if (self.receiveBuffer.length > kSMWMaximumHandshakeBytes) {
        [self rejectPeer:connection reason:@"HANDSHAKE_TOO_LARGE" generation:generation];
        return;
      }
      const uint8_t *buffer = self.receiveBuffer.bytes;
      const uint8_t *newline = memchr(buffer, '\n', self.receiveBuffer.length);
      if (newline) {
        NSUInteger lineLength = (NSUInteger)(newline - buffer);
        NSString *line = [[NSString alloc] initWithBytes:buffer length:lineLength
                                                 encoding:NSUTF8StringEncoding];
        if ([line isEqualToString:@"SMWNET/2 JOIN"]) {
          self.sessionID = arc4random();
          if (self.sessionID == 0) self.sessionID = 1;
          self.handshakeAccepted = YES;
          NSString *accept = [NSString stringWithFormat:@"SMWNET/2 ACCEPT %08x\n", self.sessionID];
          [self sendLine:accept onConnection:connection closeAfterSend:NO];
          [self reportListening:YES peer:YES message:@"TCP Host/Join accepted; paired UDP gameplay session negotiated."];
          [self monitorAcceptedPeer:connection generation:generation];
          return;
        }
        [self rejectPeer:connection reason:@"BAD_REQUEST" generation:generation];
        return;
      }
    }
    if (isComplete) {
      self.peer = nil;
      self.handshakeAccepted = NO;
      self.sessionID = 0;
      nw_connection_cancel(connection);
      [self reportListening:(self.listener != nil) peer:NO message:@"Player closed connection before sending a join request."];
      return;
    }
    [self receiveJoinRequestForConnection:connection generation:generation];
  });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), self.queue, ^{
    if (generation == self.generation && self.peer == connection && !self.handshakeAccepted) {
      [self rejectPeer:connection reason:@"TIMEOUT" generation:generation];
    }
  });
}

- (void)monitorAcceptedPeer:(nw_connection_t)connection generation:(NSUInteger)generation {
  if (generation != self.generation || self.peer != connection || !self.handshakeAccepted) return;
  __weak typeof(self) weakSelf = self;
  nw_connection_receive(connection, 1, 512, ^(dispatch_data_t content,
      nw_content_context_t context, bool isComplete, nw_error_t error) {
    (void)content; (void)context;
    __strong typeof(weakSelf) self = weakSelf;
    if (!self || generation != self.generation || self.peer != connection) return;
    if (error || isComplete) {
      self.peer = nil;
      self.handshakeAccepted = NO;
      self.sessionID = 0;
      [self.receiveBuffer setLength:0];
      nw_connection_cancel(connection);
      [self reportListening:(self.listener != nil) peer:NO
                    message:@"Player disconnected from the host."];
      return;
    }
    [self monitorAcceptedPeer:connection generation:generation];
  });
}

- (void)rejectPeer:(nw_connection_t)connection reason:(NSString *)reason generation:(NSUInteger)generation {
  if (generation != self.generation || self.peer != connection) return;
  NSString *line = [NSString stringWithFormat:@"SMWNET/2 REJECT %@\n", reason];
  self.peer = nil;
  self.handshakeAccepted = NO;
  self.sessionID = 0;
  [self sendLine:line onConnection:connection closeAfterSend:YES];
  [self reportListening:(self.listener != nil) peer:NO message:[NSString stringWithFormat:@"Rejected incoming player: %@.", reason]];
}

- (void)sendLine:(NSString *)line onConnection:(nw_connection_t)connection closeAfterSend:(BOOL)closeAfterSend {
  NSData *bytes = [line dataUsingEncoding:NSUTF8StringEncoding];
  void *ownedBytes = malloc(bytes.length);
  if (!ownedBytes) {
    nw_connection_cancel(connection);
    return;
  }
  memcpy(ownedBytes, bytes.bytes, bytes.length);
  dispatch_data_t data = dispatch_data_create(ownedBytes, bytes.length, self.queue,
      ^{ free(ownedBytes); });
  nw_connection_send(connection, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t error) {
    if (error || closeAfterSend) nw_connection_cancel(connection);
  });
}

- (void)stopOnQueue {
  ++self.generation;
  nw_listener_t oldListener = self.listener;
  nw_connection_t oldPeer = self.peer;
  self.listener = nil;
  self.peer = nil;
  self.handshakeAccepted = NO;
  self.sessionID = 0;
  [self.receiveBuffer setLength:0];
  if (oldPeer) nw_connection_cancel(oldPeer);
  if (oldListener) nw_listener_cancel(oldListener);
}

- (void)stop {
  dispatch_async(self.queue, ^{
    [self stopOnQueue];
    [self reportListening:NO peer:NO message:@"Direct-IP host stopped."];
  });
}

- (void)dealloc {
  if (_peer) nw_connection_cancel(_peer);
  if (_listener) nw_listener_cancel(_listener);
}

@end
