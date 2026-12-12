#import <Foundation/Foundation.h>
#import <Network/Network.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^SMWDirectIPStatusHandler)(BOOL connected, NSString *message);

/** Direct TCP control channel. SMWNET/2 negotiates a nonzero session ID
 * which the paired RNet UDP gameplay session must use. */
@interface SMWDirectIPClient : NSObject
@property(nonatomic, copy, nullable) SMWDirectIPStatusHandler statusHandler;
@property(nonatomic, readonly, getter=isConnected) BOOL connected;
/** Nonzero session identifier negotiated by TCP and required by paired RNet UDP. */
@property(nonatomic, readonly) uint32_t sessionID;
- (void)connectToHost:(NSString *)host port:(NSString *)port;
- (void)disconnect;
@end

NS_ASSUME_NONNULL_END
