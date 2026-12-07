#import "SMWDirectIPClient.h"

@interface SMWDirectIPClient ()
@property(nonatomic) nw_connection_t connection;
@property(nonatomic) dispatch_queue_t queue;
@property(nonatomic, strong) NSMutableData *receiveBuffer;
@property(nonatomic, copy) NSString *host;
@property(nonatomic, copy) NSString *port;
@property(nonatomic, getter=isConnected) BOOL connected;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) BOOL handshakeComplete;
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
  self.connected = connected;
  SMWDirectIPStatusHandler handler = self.statusHandler;
  if (handler) dispatch_async(dispatch_get_main_queue(), ^{ handler(connected, message); });
}

- (void)connectToHost:(NSString *)host port:(NSString *)port {
  [self disconnect];
  self.host = [host copy];
  self.port = [port copy];
  self.handshakeComplete = NO;
  [self.receiveBuffer setLength:0];
  NSUInteger generation = ++self.generation;

  nw_endpoint_t endpoint = nw_endpoint_create_host(host.UTF8String, port.UTF8String);
  nw_parameters_t parameters = nw_parameters_create_tcp(NW_PARAMETERS_DEFAULT_CONFIGURATION);
  self.connection = nw_connection_create(endpoint, parameters);
  nw_release(endpoint);
  nw_release(parameters);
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
        const char hello[] = "SMWNET/1 JOIN\\n";
        dispatch_data_t data = dispatch_data_create(hello, sizeof(hello) - 1,
                                                    self.queue, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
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
        [self failWithMessage:error ? [NSString stringWithFormat:@"Connection failed (%d).", nw_error_get_error_code(error)] : @"Connection failed." generation:generation];
        break;
      case nw_connection_state_cancelled:
        if (!self.handshakeComplete)
          [self reportConnected:NO message:@"Connection cancelled."];
        break;
      default:
        break;
    }
  });
  nw_connection_start(self.connection);
  [self reportConnected:NO message:[NSString stringWithFormat:@"Connecting to %@:%@…", host, port]];

  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), self.queue, ^{
    if (generation == self.generation && !self.handshakeComplete && self.connection) {
      [self failWithMessage:@"Timed out waiting for the host handshake." generation:generation];
    }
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
      const uint8_t *newline = memchr(buffer, '\\n', self.receiveBuffer.length);
      if (newline) {
        NSUInteger lineLength = (NSUInteger)(newline - buffer);
        NSString *line = [[NSString alloc] initWithBytes:buffer length:lineLength
                                                 encoding:NSUTF8StringEncoding];
        if ([line isEqualToString:@"SMWNET/1 ACCEPT"]) {
          self.handshakeComplete = YES;
          [self reportConnected:YES message:[NSString stringWithFormat:@"Host accepted the direct connection to %@:%@. Gameplay input transport is not active yet.", self.host, self.port]];
          return;
        }
        if ([line hasPrefix:@"SMWNET/1 REJECT "]) {
          NSString *reason = [line substringFromIndex:[@"SMWNET/1 REJECT " length]];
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

- (void)failWithMessage:(NSString *)message generation:(NSUInteger)generation {
  if (generation != self.generation || self.handshakeComplete) return;
  nw_connection_t connection = self.connection;
  self.connection = nil;
  if (connection) nw_connection_cancel(connection);
  [self reportConnected:NO message:message];
}

- (void)disconnect {
  ++self.generation;
  nw_connection_t connection = self.connection;
  self.connection = nil;
  self.handshakeComplete = NO;
  self.connected = NO;
  if (connection) nw_connection_cancel(connection);
}

- (void)dealloc {
  [self disconnect];
}
@end
