#import <Foundation/Foundation.h>
#import <Network/Network.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^SMWDirectIPHostStatusHandler)(BOOL listening, BOOL peerConnected, NSString *message);

/** Single-peer TCP host for the SMWNET/1 direct-IP control handshake. */
@interface SMWDirectIPHost : NSObject
@property(nonatomic, copy, nullable) SMWDirectIPHostStatusHandler statusHandler;
@property(nonatomic, readonly, getter=isListening) BOOL listening;
@property(nonatomic, readonly, getter=isPeerConnected) BOOL peerConnected;
- (void)startOnPort:(NSString *)port;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
