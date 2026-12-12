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
    if (self.hostStarted) snesrecomp_ios_host_set_active(&self->_host, 0);
    /* Avoid waking the app at 60 Hz while iPadOS has it backgrounded. */
    self.displayLink.paused = YES;
}

- (void)appDidBecomeActive {
    if (self.hostStarted) {
        snesrecomp_ios_host_set_active(&self->_host, 1);
        NSError *audioError = nil;
        if (![self.audioOutput start:&audioError])
            self.statusLabel.text = [NSString stringWithFormat:@"Game running, audio resume failed: %@", audioError.localizedDescription ?: @"unknown audio error"];
    }
    self.displayLink.paused = NO;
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
