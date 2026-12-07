#import <Foundation/Foundation.h>
#import <Network/Network.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^SMWDirectIPStatusHandler)(BOOL connected, NSString *message);

/** Direct TCP control-channel client for the first LAN join milestone.
 * Wire handshake: client sends "SMWNET/1 JOIN\\n"; host replies
 * "SMWNET/1 ACCEPT\\n" or "SMWNET/1 REJECT <reason>\\n".
 * Gameplay UDP/input exchange is deliberately a separate next milestone.
 */
@interface SMWDirectIPClient : NSObject
@property(nonatomic, copy, nullable) SMWDirectIPStatusHandler statusHandler;
@property(nonatomic, readonly, getter=isConnected) BOOL connected;
- (void)connectToHost:(NSString *)host port:(NSString *)port;
- (void)disconnect;
@end

NS_ASSUME_NONNULL_END
