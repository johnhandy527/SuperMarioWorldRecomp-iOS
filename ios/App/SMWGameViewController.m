#import "SMWGameViewController.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <QuartzCore/QuartzCore.h>
#import <GameController/GameController.h>
#import <limits.h>
#import "smw_ios_game.h"
#import "ios_host.h"

enum {
    SMWButtonB = 1u << 0,
    SMWButtonY = 1u << 1,
    SMWButtonSelect = 1u << 2,
    SMWButtonStart = 1u << 3,
    SMWButtonUp = 1u << 4,
    SMWButtonDown = 1u << 5,
    SMWButtonLeft = 1u << 6,
    SMWButtonRight = 1u << 7,
    SMWButtonA = 1u << 8,
    SMWButtonX = 1u << 9,
    SMWButtonL = 1u << 10,
    SMWButtonR = 1u << 11,
};

@interface SMWGameViewController () <UIDocumentPickerDelegate>
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UIImageView *gameImageView;
@property(nonatomic, strong) UIButton *openButton;
@property(nonatomic, strong) NSData *romData;
@property(nonatomic, strong) NSURL *securityScopedROMURL;
@property(nonatomic, strong) CADisplayLink *displayLink;
@property(nonatomic, strong) NSMutableArray<UIButton *> *inputButtons;
@property(nonatomic) SnesIOSHostState host;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *touchMasks;
@property(nonatomic, strong) NSMutableArray<GCController *> *connectedControllers;
@property(nonatomic) BOOL hostStarted;
- (void)renderFramePixels:(const uint8_t *)pixels pitch:(size_t)pitch width:(int)width height:(int)height;
@end

static void SMWUIKitFrameCallback(void *context, const uint8_t *pixels,
                                  size_t pitch, int width, int height) {
    SMWGameViewController *controller = (__bridge SMWGameViewController *)context;
    [controller renderFramePixels:pixels pitch:pitch width:width height:height];
}

@implementation SMWGameViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.inputButtons = [NSMutableArray array];
    self.touchMasks = [NSMutableArray arrayWithObjects:@0, @0, nil];
    self.connectedControllers = [NSMutableArray array];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"Super Mario World Co-op";
    title.textColor = UIColor.whiteColor;
    title.font = [UIFont boldSystemFontOfSize:24];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:title];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.text = @"Choose your verified Super Mario World ROM to start.";
    self.statusLabel.textColor = UIColor.whiteColor;
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.statusLabel];

    self.gameImageView = [[UIImageView alloc] init];
    self.gameImageView.backgroundColor = UIColor.blackColor;
    self.gameImageView.contentMode = UIViewContentModeScaleAspectFit;
    self.gameImageView.layer.magnificationFilter = kCAFilterNearest;
    self.gameImageView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.gameImageView];

    self.openButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.openButton setTitle:@"Open ROM (.sfc / .smc)" forState:UIControlStateNormal];
    self.openButton.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    self.openButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.openButton addTarget:self action:@selector(openROM) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.openButton];

    UIStackView *p1 = [self makeControlsForPlayer:0];
    UIStackView *p2 = [self makeControlsForPlayer:1];
    p1.translatesAutoresizingMaskIntoConstraints = NO;
    p2.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:p1];
    [self.view addSubview:p2];

    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:24],
        [title.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [title.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [self.statusLabel.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:18],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:24],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-24],
        [self.openButton.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:18],
        [self.openButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.gameImageView.topAnchor constraintEqualToAnchor:self.openButton.bottomAnchor constant:12],
        [self.gameImageView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.gameImageView.widthAnchor constraintEqualToAnchor:self.view.widthAnchor multiplier:0.35],
        [self.gameImageView.heightAnchor constraintLessThanOrEqualToAnchor:self.view.heightAnchor multiplier:0.42],
        [self.gameImageView.widthAnchor constraintEqualToAnchor:self.gameImageView.heightAnchor multiplier:256.0/224.0],
        [p1.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:12],
        [p1.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-12],
        [p1.topAnchor constraintGreaterThanOrEqualToAnchor:self.gameImageView.bottomAnchor constant:12],
        [p1.bottomAnchor constraintEqualToAnchor:p2.topAnchor constant:-12],
        [p2.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:12],
        [p2.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-12],
        [p2.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-18],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(controllerDidConnect:)
        name:GCControllerDidConnectNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(controllerDidDisconnect:)
        name:GCControllerDidDisconnectNotification object:nil];
    for (GCController *controller in GCController.controllers) [self attachController:controller];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(appWillResignActive)
        name:UIApplicationWillResignActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(appDidBecomeActive)
        name:UIApplicationDidBecomeActiveNotification object:nil];
}

- (UIStackView *)makeControlsForPlayer:(int)player {
    NSArray<NSArray *> *rows = @[
        @[@[@"L", @(SMWButtonL)], @[@"Y", @(SMWButtonY)], @[@"R", @(SMWButtonR)], @[@"X", @(SMWButtonX)], @[@"A", @(SMWButtonA)], @[@"B", @(SMWButtonB)]],
        @[@[@"Select", @(SMWButtonSelect)], @[@"Start", @(SMWButtonStart)], @[@"↑", @(SMWButtonUp)], @[@"↓", @(SMWButtonDown)], @[@"←", @(SMWButtonLeft)], @[@"→", @(SMWButtonRight)]]
    ];
    NSMutableArray<UIView *> *stacks = [NSMutableArray array];
    for (NSArray *row in rows) {
        NSMutableArray<UIView *> *buttons = [NSMutableArray array];
        for (NSArray *item in row) {
            UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
            [button setTitle:item[0] forState:UIControlStateNormal];
            [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
            button.backgroundColor = [UIColor colorWithWhite:0.2 alpha:1.0];
            button.layer.cornerRadius = 8;
            button.titleLabel.font = [UIFont boldSystemFontOfSize:14];
            button.tag = (player << 12) | [item[1] unsignedIntValue];
            [button addTarget:self action:@selector(inputDown:) forControlEvents:UIControlEventTouchDown];
            [button addTarget:self action:@selector(inputUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
            [buttons addObject:button];
            [self.inputButtons addObject:button];
        }
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:buttons];
        stack.axis = UILayoutConstraintAxisHorizontal;
        stack.distribution = UIStackViewDistributionFillEqually;
        stack.spacing = 6;
        [stacks addObject:stack];
    }
    UIStackView *container = [[UIStackView alloc] initWithArrangedSubviews:stacks];
    container.axis = UILayoutConstraintAxisVertical;
    container.spacing = 8;
    UILabel *label = [[UILabel alloc] init];
    label.text = player == 0 ? @"PLAYER 1" : @"PLAYER 2";
    label.textColor = UIColor.lightGrayColor;
    label.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    [container insertArrangedSubview:label atIndex:0];
    return container;
}

- (void)openROM {
    if (self.hostStarted) return;
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTType.data] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;
    NSURL *url = urls.firstObject;
    if (!url) return;
    NSString *extension = url.pathExtension.lowercaseString;
    if (![extension isEqualToString:@"sfc"] && ![extension isEqualToString:@"smc"]) {
        self.statusLabel.text = @"Please select a .sfc or .smc Super Mario World ROM.";
        return;
    }
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:&error];
    if (!data || data.length == 0 || data.length > INT_MAX) {
        self.statusLabel.text = error.localizedDescription ?: @"The selected ROM could not be read.";
        if (scoped) [url stopAccessingSecurityScopedResource];
        return;
    }

    smw_ios_game_set_frame_callback(SMWUIKitFrameCallback, (__bridge void *)self);
    const SnesIOSHostGame *game = NULL;
    if (smw_ios_game_configure((uint8_t *)data.bytes, data.length, url.path.UTF8String, &game) != 0 ||
        !game || snesrecomp_ios_host_start(&self->_host, game) != 0) {
        self.statusLabel.text = @"ROM verification or game startup failed. Check the device log.";
        if (scoped) [url stopAccessingSecurityScopedResource];
        return;
    }

    self.romData = data; /* Keep the caller-owned ROM bytes alive for the machine lifetime. */
    if (scoped) self.securityScopedROMURL = url;
    self.hostStarted = YES;
    self.openButton.enabled = NO;
    self.statusLabel.text = @"Game running. Touch controls and up to two external game controllers are enabled; audio output is not yet connected.";
    self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(displayTick:)];
    self.displayLink.preferredFramesPerSecond = 60;
    [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    /* Keep the security-scoped import alive while MSU-1 sidecar paths may be read. */
    (void)scoped;
}

- (void)renderFramePixels:(const uint8_t *)pixels pitch:(size_t)pitch width:(int)width height:(int)height {
    if (!pixels || width <= 0 || height <= 0 || pitch < (size_t)width * 4u) return;
    NSData *frame = [NSData dataWithBytes:pixels length:pitch * (size_t)height];
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)frame);
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo bitmapInfo = kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst;
    CGImageRef image = CGImageCreate((size_t)width, (size_t)height, 8, 32, pitch,
        colorSpace, bitmapInfo, provider, NULL, false, kCGRenderingIntentDefault);
    if (image) {
        self.gameImageView.image = [UIImage imageWithCGImage:image];
        CGImageRelease(image);
    }
    CGColorSpaceRelease(colorSpace);
    CGDataProviderRelease(provider);
}

- (void)displayTick:(CADisplayLink *)link {
    (void)link;
    if (!self.hostStarted) return;
    [self pollControllerInputs];
    if (!snesrecomp_ios_host_iterate(&self->_host)) {
        [self.displayLink invalidate];
        self.displayLink = nil;
        self.statusLabel.text = @"The game host stopped after a frame error. Check the device log.";
    }
}

- (void)inputDown:(UIButton *)sender {
    int player = (int)((unsigned)sender.tag >> 12);
    uint32_t mask = (uint32_t)sender.tag & 0x0fffu;
    if (player < 0 || player > 1) return;
    uint32_t buttons = self.touchMasks[player].unsignedIntValue | mask;
    self.touchMasks[player] = @(buttons);
    if (self.hostStarted) snesrecomp_ios_host_set_touch(&self->_host, player, buttons);
}

- (void)inputUp:(UIButton *)sender {
    int player = (int)((unsigned)sender.tag >> 12);
    uint32_t mask = (uint32_t)sender.tag & 0x0fffu;
    if (player < 0 || player > 1) return;
    uint32_t buttons = self.touchMasks[player].unsignedIntValue & ~mask;
    self.touchMasks[player] = @(buttons);
    if (self.hostStarted) snesrecomp_ios_host_set_touch(&self->_host, player, buttons);
}

- (void)controllerDidConnect:(NSNotification *)notification {
    GCController *controller = notification.object;
    if (controller) [self attachController:controller];
}

- (void)controllerDidDisconnect:(NSNotification *)notification {
    GCController *controller = notification.object;
    NSUInteger index = [self.connectedControllers indexOfObjectIdenticalTo:controller];
    if (index != NSNotFound) {
        [self.connectedControllers removeObjectAtIndex:index];
        [self assignControllerPlayerIndexes];
        [self pollControllerInputs];
    }
}

- (void)attachController:(GCController *)controller {
    if (!controller || [self.connectedControllers containsObject:controller]) return;
    if (self.connectedControllers.count >= 2) {
        NSLog(@"[SMW iOS] Ignoring controller: both local player seats are assigned.");
        return;
    }
    [self.connectedControllers addObject:controller];
    [self assignControllerPlayerIndexes];
    controller.controllerPausedHandler = ^(GCController *pausedController) {
        (void)pausedController;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.hostStarted) {
                [self.displayLink invalidate];
                self.displayLink = nil;
                self.statusLabel.text = @"Controller pause requested. Resume with the on-screen Start button.";
                self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(displayTick:)];
                self.displayLink.preferredFramesPerSecond = 60;
                [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
            }
        });
    };
    NSLog(@"[SMW iOS] Connected controller assigned to player %lu",
          (unsigned long)self.connectedControllers.count);
}

- (void)assignControllerPlayerIndexes {
    for (NSUInteger i = 0; i < self.connectedControllers.count; ++i) {
        GCController *controller = self.connectedControllers[i];
        controller.playerIndex = (GCControllerPlayerIndex)(i + 1);
    }
    for (NSUInteger player = self.connectedControllers.count; player < 2; ++player) {
        snesrecomp_ios_host_set_controller(&self->_host, (int)player, 0);
    }
}

- (uint32_t)buttonsForController:(GCController *)controller {
    GCExtendedGamepad *pad = controller.extendedGamepad;
    if (!pad) return 0;
    uint32_t mask = 0;
    if (pad.buttonA.isPressed) mask |= SMWButtonB;
    if (pad.buttonB.isPressed) mask |= SMWButtonA;
    if (pad.buttonX.isPressed) mask |= SMWButtonY;
    if (pad.buttonY.isPressed) mask |= SMWButtonX;
    if (pad.leftShoulder.isPressed) mask |= SMWButtonL;
    if (pad.rightShoulder.isPressed) mask |= SMWButtonR;
    if (pad.buttonMenu.isPressed) mask |= SMWButtonStart;
    if (pad.buttonOptions.isPressed) mask |= SMWButtonSelect;
    if (pad.dpad.up.isPressed) mask |= SMWButtonUp;
    if (pad.dpad.down.isPressed) mask |= SMWButtonDown;
    if (pad.dpad.left.isPressed) mask |= SMWButtonLeft;
    if (pad.dpad.right.isPressed) mask |= SMWButtonRight;
    return mask;
}

- (void)pollControllerInputs {
    if (!self.hostStarted) return;
    for (NSUInteger i = 0; i < 2; ++i) {
        uint32_t mask = i < self.connectedControllers.count
            ? [self buttonsForController:self.connectedControllers[i]] : 0;
        snesrecomp_ios_host_set_controller(&self->_host, (int)i, mask);
    }
}

- (void)appWillResignActive {
    if (self.hostStarted) snesrecomp_ios_host_set_active(&self->_host, 0);
    /* Avoid waking the app at 60 Hz while iPadOS has it backgrounded. */
    self.displayLink.paused = YES;
}

- (void)appDidBecomeActive {
    if (self.hostStarted) snesrecomp_ios_host_set_active(&self->_host, 1);
    self.displayLink.paused = NO;
}

- (void)dealloc {
    [self.displayLink invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (self.hostStarted) snesrecomp_ios_host_stop(&_host);
    smw_ios_game_set_frame_callback(NULL, NULL);
    if (self.securityScopedROMURL) [self.securityScopedROMURL stopAccessingSecurityScopedResource];
}

@end
