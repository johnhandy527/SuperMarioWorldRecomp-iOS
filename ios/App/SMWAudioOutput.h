#import <Foundation/Foundation.h>

@interface SMWAudioOutput : NSObject
- (BOOL)start:(NSError **)error;
- (void)stop;
@end
