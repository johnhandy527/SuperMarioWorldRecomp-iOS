#import "SMWAppDelegate.h"
#import "SMWGameViewController.h"
#import "SMWOfficialRecordApple.h"
#include "mods/time_trial/official_records.h"

@implementation SMWAppDelegate
- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  (void)application; (void)launchOptions;
  /* Install the Apple Ed25519 verifier before official-record access. It
   * rejects all records until an authenticated publisher key is shipped in
   * the signed application trust store. */
  SmwOfficialRecordSetVerifier(SmwOfficialRecordAppleVerify, NULL);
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
@end
