#import "SMWAppDelegate.h"
#import "SMWGameViewController.h"

@implementation SMWAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    (void)application;
    (void)launchOptions;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [[SMWGameViewController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}
@end
