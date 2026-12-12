#import <Foundation/Foundation.h>
#import "Networking/SMWDirectIPClient.h"
#import "Networking/SMWDirectIPHost.h"
#include <stdio.h>
#include <stdlib.h>

static void RunLoopUntil(BOOL (^done)(void), NSTimeInterval timeout) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
  while (!done() && [deadline timeIntervalSinceNow] > 0) {
    NSDate *next = [NSDate dateWithTimeIntervalSinceNow:0.05];
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:next];
  }
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    if (argc != 3) {
      fprintf(stderr, "usage: direct-ip-handshake-test host|join PORT\n");
      return 2;
    }
    NSString *role = [NSString stringWithUTF8String:argv[1]];
    NSString *port = [NSString stringWithUTF8String:argv[2]];
    if ([role isEqualToString:@"host"]) {
      SMWDirectIPHost *host = [SMWDirectIPHost new];
      __block BOOL accepted = NO;
      __block uint32_t sessionID = 0;
      host.statusHandler = ^(BOOL listening, BOOL peerConnected, NSString *message) {
        (void)message;
        if (listening && !peerConnected) {
          printf("HOST_LISTENING\n");
          fflush(stdout);
        }
        if (peerConnected) {
          sessionID = host.sessionID;
          accepted = sessionID != 0;
          printf("HOST_ACCEPT session=%08x\n", sessionID);
          fflush(stdout);
        }
      };
      [host startOnPort:port];
      RunLoopUntil(^BOOL{ return accepted; }, 12.0);
      if (!accepted) {
        fprintf(stderr, "host did not accept a TCP peer\n");
        [host stop];
        return 3;
      }
      RunLoopUntil(^BOOL{ return NO; }, 0.5);
      [host stop];
      RunLoopUntil(^BOOL{ return NO; }, 0.1);
      return 0;
    }
    if ([role isEqualToString:@"join"]) {
      SMWDirectIPClient *client = [SMWDirectIPClient new];
      __block BOOL completed = NO;
      __block BOOL connected = NO;
      __block uint32_t sessionID = 0;
      __block NSString *failure = nil;
      client.statusHandler = ^(BOOL isConnected, NSString *message) {
        if (isConnected) {
          connected = YES;
          sessionID = client.sessionID;
          completed = YES;
          printf("CLIENT_ACCEPT session=%08x\n", sessionID);
          fflush(stdout);
        } else if (![message hasPrefix:@"Connecting to "]) {
          failure = [message copy];
          completed = YES;
        }
      };
      [client connectToHost:@"127.0.0.1" port:port];
      RunLoopUntil(^BOOL{ return completed; }, 12.0);
      if (!connected || sessionID == 0) {
        fprintf(stderr, "client handshake failed: %s\n", failure.UTF8String ?: "timeout");
        [client disconnect];
        return 4;
      }
      [client disconnect];
      RunLoopUntil(^BOOL{ return NO; }, 0.1);
      return 0;
    }
    fprintf(stderr, "unknown role: %s\n", role.UTF8String);
    return 2;
  }
}
