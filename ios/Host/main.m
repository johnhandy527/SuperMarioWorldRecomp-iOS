#import <UIKit/UIKit.h>
#import "session_probe.h"
#import "engine_slice_probe.h"

@interface HostController : UIViewController
@property(nonatomic, strong) UILabel *result;
@end
@implementation HostController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UILabel *title = [UILabel new];
    title.text = @"SMW iOS Host Foundation";
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle1];
    title.numberOfLines = 0;
    UILabel *status = [UILabel new];
    status.text = @"No game, ROM loading, online play, or rollback is implemented. This checks a local session snapshot and real joypad/viewport code, not simulation.";
    status.numberOfLines = 0;
    status.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:@"Run local snapshot diagnostic" forState:UIControlStateNormal];
    [button addTarget:self action:@selector(runDiagnostic) forControlEvents:UIControlEventTouchUpInside];
    self.result = [UILabel new];
    self.result.text = @"Not run";
    self.result.numberOfLines = 0;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, status, button, self.result]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 20;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24],
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:24]
    ]];
}
- (void)runDiagnostic {
    BOOL sessionOK = smw_host_session_diagnostic();
    BOOL sliceOK = smw_host_engine_slice_diagnostic();
    self.result.text = [NSString stringWithFormat:@"Session snapshot: %@. Engine input/geometry slice: %@. No game frame was run.",
                        sessionOK ? @"passed" : @"failed", sliceOK ? @"passed" : @"failed"];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application; (void)options;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [HostController new];
    [self.window makeKeyAndVisible];
    return YES;
}
@end
int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
