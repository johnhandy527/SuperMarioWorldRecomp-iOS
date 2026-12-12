#import "SMWGameViewController.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <QuartzCore/QuartzCore.h>
#import <GameController/GameController.h>
#import <limits.h>
#import "SMWAudioOutput.h"
#import "smw_ios_game.h"
#import "smw_ios_lobby_bridge.h"
#import "ios_host.h"
#import "SMWMetalRenderer.h"
#import <QuartzCore/CAMetalLayer.h>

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
@property(nonatomic, strong) UIView *gameImageView;
@property(nonatomic, strong) UIButton *openButton;
@property(nonatomic, strong) UIButton *onlineButton;
@property(nonatomic, strong) UIButton *readyButton;
@property(nonatomic, strong) UIButton *startButton;
@property(nonatomic, strong) UIButton *leaveButton;
@property(nonatomic) BOOL lobbySessionStarted;
@property(nonatomic, strong) NSData *romData;
@property(nonatomic, strong) NSURL *securityScopedROMURL;
@property(nonatomic, strong) CADisplayLink *displayLink;
@property(nonatomic, strong) NSMutableArray<UIButton *> *inputButtons;
@property(nonatomic) SnesIOSHostState host;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *touchMasks;
@property(nonatomic, strong) NSMutableArray<GCController *> *connectedControllers;
@property(nonatomic, strong) SMWAudioOutput *audioOutput;
@property(nonatomic) BOOL hostStarted;
@property(nonatomic) BOOL saveFlushFailed;
- (void)showOnlineMenu;
- (void)promptLobbyConnect;
- (void)promptHostRoom;
- (void)showLobbyRooms;
- (void)promptJoinRoom:(SmwIOSLobbyRoom)room;
- (void)promptJoinByCode;
- (void)toggleLobbyReady;
- (void)startLobbyMatch;
- (void)leaveLobbyRoom;
- (void)updateLobbyControls;
- (void)renderFramePixels:(const uint8_t *)pixels pitch:(size_t)pitch width:(int)width height:(int)height;
@end

static void SMWUIKitFrameCallback(void *context, const uint8_t *pixels,
                                  size_t pitch, int width, int height) {
    SMWGameViewController *controller = (__bridge SMWGameViewController *)context;
    [controller renderFramePixels:pixels pitch:pitch width:width height:height];
}

@interface SMWMetalContainerView : UIView
@end

@implementation SMWMetalContainerView
+ (Class)layerClass {
    return CAMetalLayer.class;
}
@end

@implementation SMWGameViewController

- (void)showOnlineMenu {
    SmwIOSLobbySnapshot snapshot;
    smw_ios_lobby_snapshot(&snapshot);
    NSString *connectionMessage = snapshot.in_lobby ? @"Room options"
        : (snapshot.service_ready ? @"Connected to the lobby service."
        : (snapshot.connected ? @"Connecting to the lobby service…" : @"Connect to create or join a room."));
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Online Co-op"
        message:connectionMessage preferredStyle:UIAlertControllerStyleActionSheet];
    if (!snapshot.connected) {
        [menu addAction:[UIAlertAction actionWithTitle:@"Connect" style:UIAlertActionStyleDefault
            handler:^(__unused UIAlertAction *action) { [self promptLobbyConnect]; }]];
    } else if (!snapshot.service_ready) {
        [menu addAction:[UIAlertAction actionWithTitle:@"Disconnect" style:UIAlertActionStyleDestructive
            handler:^(__unused UIAlertAction *action) { smw_ios_lobby_disconnect(); [self updateLobbyControls]; }]];
    } else if (!snapshot.in_lobby) {
        [menu addAction:[UIAlertAction actionWithTitle:@"Host a Room" style:UIAlertActionStyleDefault
            handler:^(__unused UIAlertAction *action) { [self promptHostRoom]; }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"Refresh Rooms" style:UIAlertActionStyleDefault
            handler:^(__unused UIAlertAction *action) {
                smw_ios_lobby_refresh();
                self.statusLabel.text = @"Refreshing rooms. Open Online Co-op again to browse the updated list.";
            }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"Browse Rooms" style:UIAlertActionStyleDefault
            handler:^(__unused UIAlertAction *action) { [self showLobbyRooms]; }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"Disconnect" style:UIAlertActionStyleDestructive
            handler:^(__unused UIAlertAction *action) { smw_ios_lobby_disconnect(); [self updateLobbyControls]; }]];
    } else {
        [menu addAction:[UIAlertAction actionWithTitle:@"Room Details" style:UIAlertActionStyleDefault
            handler:^(__unused UIAlertAction *action) { [self updateLobbyControls]; }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"Leave Room" style:UIAlertActionStyleDestructive
            handler:^(__unused UIAlertAction *action) { [self leaveLobbyRoom]; }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = menu.popoverPresentationController;
    if (popover) popover.sourceView = self.onlineButton, popover.sourceRect = self.onlineButton.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)promptLobbyConnect {
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"Connect to Online Co-op"
        message:@"Choose a player name. Leave the server URL blank to use the default service."
        preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Player name";
        field.text = @"Player";
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Lobby server URL (optional)";
        field.keyboardType = UIKeyboardTypeURL;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Connect" style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) {
            NSString *name = prompt.textFields[0].text ?: @"";
            NSString *url = prompt.textFields[1].text ?: @"";
            smw_ios_lobby_connect(name.UTF8String, url.UTF8String);
            self.statusLabel.text = @"Connecting to online lobby…";
        }]];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:prompt animated:YES completion:nil];
}

- (void)promptHostRoom {
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"Host a Room"
        message:@"Create a two-player online room."
        preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Room name";
        field.text = @"SMW Co-op";
    }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Create" style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) {
            smw_ios_lobby_host(prompt.textFields.firstObject.text.UTF8String);
            self.statusLabel.text = @"Creating online room…";
        }]];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:prompt animated:YES completion:nil];
}

- (void)showLobbyRooms {
    SmwIOSLobbySnapshot snapshot;
    smw_ios_lobby_snapshot(&snapshot);
    UIAlertController *list = [UIAlertController alertControllerWithTitle:@"Available Rooms"
        message:snapshot.room_count ? @"Select a room to join." : @"No rooms in the current list. Refresh and try again."
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (int i = 0; i < snapshot.room_count; ++i) {
        SmwIOSLobbyRoom room = snapshot.rooms[i];
        NSString *title = [NSString stringWithFormat:@"%@  (%d/%d)%@",
            [NSString stringWithUTF8String:room.name], room.players, room.max_players,
            room.has_password ? @"  🔒" : @""];
        [list addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
            handler:^(__unused UIAlertAction *action) {
                if (room.has_password) [self promptJoinRoom:room];
                else smw_ios_lobby_join(room.id, "");
            }]];
    }
    [list addAction:[UIAlertAction actionWithTitle:@"Enter Room Code" style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) { [self promptJoinByCode]; }]];
    [list addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = list.popoverPresentationController;
    if (popover) popover.sourceView = self.onlineButton, popover.sourceRect = self.onlineButton.bounds;
    [self presentViewController:list animated:YES completion:nil];
}

- (void)promptJoinRoom:(SmwIOSLobbyRoom)room {
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"Room Password"
        message:@"Enter the room password to join."
        preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Password";
        field.secureTextEntry = YES;
    }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Join" style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) {
            smw_ios_lobby_join(room.id, prompt.textFields.firstObject.text.UTF8String);
        }]];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:prompt animated:YES completion:nil];
}

- (void)promptJoinByCode {
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"Join by Room Code"
        message:@"Enter the lobby ID supplied by the host."
        preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Room ID";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Join" style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) {
            smw_ios_lobby_join(prompt.textFields.firstObject.text.UTF8String, "");
        }]];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:prompt animated:YES completion:nil];
}

- (void)toggleLobbyReady {
    SmwIOSLobbySnapshot snapshot;
    smw_ios_lobby_snapshot(&snapshot);
    smw_ios_lobby_set_ready(!snapshot.local_ready);
    [self updateLobbyControls];
}

- (void)startLobbyMatch {
    smw_ios_lobby_start();
    [self updateLobbyControls];
}

- (void)leaveLobbyRoom {
    smw_ios_lobby_leave();
    [self updateLobbyControls];
}

- (void)updateLobbyControls {
    SmwIOSLobbySnapshot snapshot;
    smw_ios_lobby_snapshot(&snapshot);
    self.readyButton.hidden = !snapshot.in_lobby || snapshot.session_started;
    self.startButton.hidden = !snapshot.in_lobby || !snapshot.is_host || snapshot.session_started;
    self.leaveButton.hidden = !snapshot.in_lobby;
    [self.leaveButton setTitle:snapshot.session_started ? @"Leave Match" : @"Leave Room" forState:UIControlStateNormal];
    self.readyButton.enabled = snapshot.in_lobby && !snapshot.session_started;
    self.startButton.enabled = snapshot.in_lobby && snapshot.is_host && snapshot.all_ready && !snapshot.session_started;
    [self.readyButton setTitle:snapshot.local_ready ? @"Not Ready" : @"Ready" forState:UIControlStateNormal];
    if (snapshot.session_started) {
        self.statusLabel.text = snapshot.status[0] ? [NSString stringWithUTF8String:snapshot.status] : @"Online session launched. Establishing peer connection…";
        self.onlineButton.enabled = NO;
    } else if (snapshot.in_lobby) {
        NSMutableString *message = [NSMutableString stringWithFormat:@"Room %@\n%@",
            [NSString stringWithUTF8String:snapshot.lobby_id],
            snapshot.is_host ? @"Host" : @"Guest"];
        for (int i = 0; i < snapshot.member_count; ++i) {
            SmwIOSLobbyMember member = snapshot.members[i];
            [message appendFormat:@"\nP%d %@ — %@", member.slot + 1,
                [NSString stringWithUTF8String:member.name],
                member.ready ? @"Ready" : @"Not ready"];
        }
        if (snapshot.member_count < 2) [message appendString:@"\nWaiting for another player."];
        self.statusLabel.text = message;
        self.onlineButton.enabled = YES;
    } else if ((snapshot.connected || snapshot.display_name[0]) && snapshot.status[0]) {
        self.statusLabel.text = [NSString stringWithUTF8String:snapshot.status];
        self.onlineButton.enabled = YES;
    }
}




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

    self.gameImageView = [[SMWMetalContainerView alloc] init];
    self.gameImageView.backgroundColor = UIColor.blackColor;
    self.gameImageView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.gameImageView];
    smw_ios_metal_renderer_set_layer((__bridge void *)self.gameImageView.layer);

    self.openButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.openButton setTitle:@"Open ROM (.sfc / .smc)" forState:UIControlStateNormal];
    self.openButton.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    self.openButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.openButton addTarget:self action:@selector(openROM) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.openButton];

    self.onlineButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.onlineButton setTitle:@"Online Co-op" forState:UIControlStateNormal];
    self.onlineButton.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    self.onlineButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.onlineButton addTarget:self action:@selector(showOnlineMenu) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.onlineButton];

    self.readyButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.readyButton setTitle:@"Ready" forState:UIControlStateNormal];
    [self.readyButton addTarget:self action:@selector(toggleLobbyReady) forControlEvents:UIControlEventTouchUpInside];
    self.readyButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.readyButton.hidden = YES;
    [self.view addSubview:self.readyButton];

    self.startButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.startButton setTitle:@"Start Match" forState:UIControlStateNormal];
    [self.startButton addTarget:self action:@selector(startLobbyMatch) forControlEvents:UIControlEventTouchUpInside];
    self.startButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.startButton.hidden = YES;
    [self.view addSubview:self.startButton];

    self.leaveButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.leaveButton setTitle:@"Leave Room" forState:UIControlStateNormal];
    [self.leaveButton addTarget:self action:@selector(leaveLobbyRoom) forControlEvents:UIControlEventTouchUpInside];
    self.leaveButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.leaveButton.hidden = YES;
    [self.view addSubview:self.leaveButton];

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
        [self.onlineButton.topAnchor constraintEqualToAnchor:self.openButton.bottomAnchor constant:8],
        [self.onlineButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.readyButton.topAnchor constraintEqualToAnchor:self.onlineButton.bottomAnchor constant:4],
        [self.readyButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:24],
        [self.startButton.topAnchor constraintEqualToAnchor:self.onlineButton.bottomAnchor constant:4],
        [self.startButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.leaveButton.topAnchor constraintEqualToAnchor:self.onlineButton.bottomAnchor constant:4],
        [self.leaveButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-24],
        [self.gameImageView.topAnchor constraintEqualToAnchor:self.readyButton.bottomAnchor constant:12],
        [self.gameImageView.topAnchor constraintGreaterThanOrEqualToAnchor:self.onlineButton.bottomAnchor constant:12],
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
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(appWillTerminate)
        name:UIApplicationWillTerminateNotification object:nil];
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
    self.audioOutput = [[SMWAudioOutput alloc] init];
    NSError *audioError = nil;
    BOOL audioStarted = [self.audioOutput start:&audioError];
    self.statusLabel.text = audioStarted
        ? @"Game running. Touch controls, up to two external controllers, and native iOS audio are enabled."
        : [NSString stringWithFormat:@"Game running, but audio could not start: %@", audioError.localizedDescription ?: @"unknown audio error"];
    self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(displayTick:)];
    self.displayLink.preferredFramesPerSecond = 60;
    [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    /* Keep the security-scoped import alive while MSU-1 sidecar paths may be read. */
    (void)scoped;
}

- (void)renderFramePixels:(const uint8_t *)pixels pitch:(size_t)pitch width:(int)width height:(int)height {
    smw_ios_metal_renderer_present(pixels, width, height, pitch);
}

- (void)displayTick:(CADisplayLink *)link {
    (void)link;
    if (!self.hostStarted) return;
    [self pollControllerInputs];
    smw_ios_lobby_pump();
    [self updateLobbyControls];
    SmwIOSLobbySnapshot lobby;
    smw_ios_lobby_snapshot(&lobby);
    /* A seated waiting room is a pre-game barrier: never advance the SNES
     * simulation until the shared backend has admitted the match launch. */
    if (lobby.in_lobby && !lobby.session_started) return;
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
    NSLog(@"[SMW iOS] Connected controller assigned to player %lu",
          (unsigned long)self.connectedControllers.count);
}

- (void)assignControllerPlayerIndexes {
    for (NSUInteger i = 0; i < self.connectedControllers.count; ++i) {
        GCController *controller = self.connectedControllers[i];
        controller.playerIndex = (GCControllerPlayerIndex)i;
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
    [self.audioOutput stop];
    if (self.hostStarted) {
        snesrecomp_ios_host_set_active(&self->_host, 0);
        self.saveFlushFailed = !smw_ios_game_flush_sram();
        if (self.saveFlushFailed)
            self.statusLabel.text = @"SRAM save is pending. The app will retry when it becomes active.";
    }
    /* Avoid waking the app at 60 Hz while iPadOS has it backgrounded. */
    self.displayLink.paused = YES;
}

- (void)appDidBecomeActive {
    if (self.hostStarted) {
        if (self.saveFlushFailed) {
            self.saveFlushFailed = !smw_ios_game_flush_sram();
            if (self.saveFlushFailed)
                self.statusLabel.text = @"SRAM save retry failed. Keep the app open and check available storage.";
        }
        snesrecomp_ios_host_set_active(&self->_host, 1);
        NSError *audioError = nil;
        if (![self.audioOutput start:&audioError])
            self.statusLabel.text = [NSString stringWithFormat:@"Game running, audio resume failed: %@", audioError.localizedDescription ?: @"unknown audio error"];
    }
    self.displayLink.paused = NO;
}

- (void)appWillTerminate {
    if (self.hostStarted) {
        snesrecomp_ios_host_set_active(&self->_host, 0);
        self.saveFlushFailed = !smw_ios_game_flush_sram();
        if (self.saveFlushFailed)
            NSLog(@"[SMW iOS] SRAM flush failed during termination; pending image remains queued.");
    }
}

- (void)dealloc {
    [self.audioOutput stop];
    smw_ios_metal_renderer_shutdown();
    [self.displayLink invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (self.hostStarted) snesrecomp_ios_host_stop(&_host);
    smw_ios_game_set_frame_callback(NULL, NULL);
    if (self.securityScopedROMURL) [self.securityScopedROMURL stopAccessingSecurityScopedResource];
}

@end
