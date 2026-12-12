#import <Foundation/Foundation.h>
#import <Network/Network.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^SMWDirectIPHostStatusHandler)(BOOL listening, BOOL peerConnected, NSString *message);

/** Single-peer TCP host; SMWNET/2 negotiates the paired RNet UDP session ID. */
@interface SMWDirectIPHost : NSObject
@property(nonatomic, copy, nullable) SMWDirectIPHostStatusHandler statusHandler;
@property(nonatomic, readonly, getter=isListening) BOOL listening;
@property(nonatomic, readonly, getter=isPeerConnected) BOOL peerConnected;
/** Nonzero session identifier negotiated by TCP and required by paired RNet UDP. */
@property(nonatomic, readonly) uint32_t sessionID;
- (void)startOnPort:(NSString *)port;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
