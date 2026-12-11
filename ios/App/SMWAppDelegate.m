#import "SMWAppDelegate.h"
#import "SMWGameViewController.h"

@implementation SMWAppDelegate
- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  (void)application; (void)launchOptions;
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [SMWGameViewController new];
  [self.window makeKeyAndVisible];
  return YES;
}
- (void)applicationDidEnterBackground:(UIApplication *)application {
  (void)application;
  [[NSNotificationCenter defaultCenter] postNotificationName:@"SMWHostDidSuspend" object:nil];
}
- (void)applicationWillEnterForeground:(UIApplication *)application {
  (void)application;
  [[NSNotificationCenter defaultCenter] postNotificationName:@"SMWHostWillResume" object:nil];
}
- (void)applicationWillTerminate:(UIApplication *)application {
  (void)application;
  [[NSNotificationCenter defaultCenter] postNotificationName:@"SMWHostWillTerminate" object:nil];
}
@end
