#import "SMWGameViewController.h"
#import <Metal/Metal.h>
#import <AVFAudio/AVFAudio.h>
#import <GameController/GameController.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "ios_host.h"
#import "Networking/SMWDirectIPClient.h"
#import "Networking/SMWDirectIPHost.h"
#import "smw_ios_game.h"
#import "smw_ios_lobby_bridge.h"
#import "SMWMetalRenderer.h"
#include "smw_ios_input.h"
#include "common_rtl.h"
#include "mods/coop/coop_runtime.h"
#include "mods/coop/coop_storage.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>

@interface SMWGameViewController () <UIDocumentPickerDelegate>
@property(nonatomic, strong) CAMetalLayer *metalLayer;
@property(nonatomic, strong) CADisplayLink *displayLink;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UIButton *openRomButton;
@property(nonatomic, strong) UITextField *hostAddressField;
@property(nonatomic, strong) UITextField *hostPortField;
@property(nonatomic, strong) UIButton *joinGameButton;
@property(nonatomic, strong) SMWDirectIPClient *directIPClient;
@property(nonatomic, strong) SMWDirectIPHost *directIPHost;
@property(nonatomic, strong) UIButton *hostGameButton;
@property(nonatomic, strong) UIButton *onlinePlayButton;
@property(nonatomic, strong) NSTimer *lobbyPumpTimer;
@property(nonatomic) BOOL onlineSessionWasActive;
@property(nonatomic) BOOL onlineSessionReadyReported;
@property(nonatomic, strong) AVAudioEngine *audioEngine;
@property(nonatomic, strong) AVAudioSourceNode *audioSource;
@property(nonatomic, strong) NSMutableArray<UIButton *> *touchButtons;
@property(nonatomic, strong) UISegmentedControl *playerSelector;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, GCController *> *gameControllers;
@property(nonatomic) uint16_t touchInput;
@property(nonatomic) unsigned touchPlayer;
@property(nonatomic) SnesIOSHostState host;
@property(nonatomic) uint8_t *romBytes;
@property(nonatomic) BOOL hostStarted;
@property(nonatomic) BOOL bootAttempted;
@property(nonatomic) BOOL audioInterrupted;
@property(nonatomic) BOOL saveFlushFailed;
@property(nonatomic) UIBackgroundTaskIdentifier saveBackgroundTask;
@property(nonatomic) NSInteger directIPRole; /* 0 none, 1 host, 2 guest */
@property(nonatomic) BOOL directIPNetplayStarted;
@property(nonatomic) BOOL directIPNetplayReadyReported;
@property(nonatomic) CFTimeInterval nextDirectIPRetryTime;
@property(nonatomic, copy) NSString *directIPPeerAddress;
@property(nonatomic, copy) NSString *directIPPort;
- (void)tryStartDirectIPNetplay;
- (void)stopDirectIPNetplayWithMessage:(NSString *)message;
@end

static int16_t g_smwAudioScratch[8192 * 2];

@implementation SMWGameViewController

- (BOOL)startAudio {
  NSError *error = nil;
  AVAudioSession *session = AVAudioSession.sharedInstance;
  if (![session setCategory:AVAudioSessionCategoryPlayback
                       mode:AVAudioSessionModeDefault
                    options:0
                      error:&error]) {
    NSLog(@"[SMW iOS] Audio session category failed: %@", error);
    return NO;
  }
  [session setPreferredSampleRate:48000 error:nil];
  if (![session setActive:YES error:&error]) {
    NSLog(@"[SMW iOS] Audio session activation failed: %@", error);
    return NO;
  }

  double rate = session.sampleRate;
  if (rate < 8000.0 || rate > 192000.0) rate = 48000.0;
  RtlSetAudioOutputRate((int)rate);
  AVAudioFormat *format = [[AVAudioFormat alloc]
      initWithCommonFormat:AVAudioPCMFormatFloat32
                sampleRate:rate
                  channels:2
               interleaved:NO];
  if (!format) return NO;

  self.audioEngine = [AVAudioEngine new];
  __weak SMWGameViewController *weakSelf = self;
  self.audioSource = [[AVAudioSourceNode alloc] initWithFormat:format
      renderBlock:^OSStatus(BOOL *isSilence, const AudioTimeStamp *timestamp,
                            AVAudioFrameCount frameCount, AudioBufferList *outputData) {
        (void)timestamp;
        SMWGameViewController *strongSelf = weakSelf;
        if (!strongSelf || frameCount > 8192 || outputData->mNumberBuffers < 2) {
          for (UInt32 i = 0; i < outputData->mNumberBuffers; ++i) {
            if (outputData->mBuffers[i].mData)
              memset(outputData->mBuffers[i].mData, 0, outputData->mBuffers[i].mDataByteSize);
          }
          if (isSilence) *isSilence = YES;
          return noErr;
        }
        RtlRenderAudio(g_smwAudioScratch, (int)frameCount, 2);
        float *left = (float *)outputData->mBuffers[0].mData;
        float *right = (float *)outputData->mBuffers[1].mData;
        if (!left || !right) {
          if (isSilence) *isSilence = YES;
          return noErr;
        }
        for (AVAudioFrameCount i = 0; i < frameCount; ++i) {
          left[i] = (float)g_smwAudioScratch[i * 2] / 32768.0f;
          right[i] = (float)g_smwAudioScratch[i * 2 + 1] / 32768.0f;
        }
        if (isSilence) *isSilence = NO;
        return noErr;
      }];
  if (!self.audioSource) {
    self.audioEngine = nil;
    [session setActive:NO error:nil];
    return NO;
  }
  [self.audioEngine attachNode:self.audioSource];
  [self.audioEngine connect:self.audioSource to:self.audioEngine.mainMixerNode format:format];
  if (![self.audioEngine startAndReturnError:&error]) {
    NSLog(@"[SMW iOS] Audio engine start failed: %@", error);
    [self.audioEngine stop];
    self.audioSource = nil;
    self.audioEngine = nil;
    [session setActive:NO error:nil];
    return NO;
  }
  return YES;
}

- (void)stopAudio {
  [self.audioEngine stop];
  if (self.audioSource && self.audioEngine)
    [self.audioEngine detachNode:self.audioSource];
  self.audioSource = nil;
  self.audioEngine = nil;
  [AVAudioSession.sharedInstance setActive:NO error:nil];
}

- (void)pauseAudio {
  [self.audioEngine pause];
  [AVAudioSession.sharedInstance setActive:NO error:nil];
}

- (void)resumeAudio {
  NSError *error = nil;
  AVAudioSession *session = AVAudioSession.sharedInstance;
  if (![session setActive:YES error:&error]) {
    NSLog(@"[SMW iOS] Audio session resume failed: %@", error);
    return;
  }
  if (self.audioEngine && !self.audioEngine.isRunning &&
      ![self.audioEngine startAndReturnError:&error])
    NSLog(@"[SMW iOS] Audio engine resume failed: %@", error);
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  self.metalLayer = [CAMetalLayer layer];
  self.metalLayer.device = MTLCreateSystemDefaultDevice();
  self.metalLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
  self.metalLayer.framebufferOnly = YES;
  self.metalLayer.contentsScale = UIScreen.mainScreen.scale;
  self.metalLayer.frame = self.view.bounds;
  [self.view.layer addSublayer:self.metalLayer];
  smw_ios_metal_renderer_set_layer((__bridge void *)self.metalLayer);

  self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
  self.statusLabel.text = @"Select your legally obtained Super Mario World ROM";
  self.statusLabel.textColor = UIColor.whiteColor;
  self.statusLabel.textAlignment = NSTextAlignmentCenter;
  self.statusLabel.numberOfLines = 0;
  self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:self.statusLabel];

  self.openRomButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [self.openRomButton setTitle:@"Choose ROM…" forState:UIControlStateNormal];
  self.openRomButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  self.openRomButton.translatesAutoresizingMaskIntoConstraints = NO;
  [self.openRomButton addTarget:self action:@selector(chooseROM) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.openRomButton];

  self.hostAddressField = [[UITextField alloc] initWithFrame:CGRectZero];
  self.hostAddressField.text = @"192.168.1.100";
  self.hostAddressField.placeholder = @"Host IP address";
  self.hostAddressField.borderStyle = UITextBorderStyleRoundedRect;
  self.hostAddressField.backgroundColor = UIColor.whiteColor;
  self.hostAddressField.textColor = UIColor.blackColor;
  self.hostAddressField.autocorrectionType = UITextAutocorrectionTypeNo;
  self.hostAddressField.autocapitalizationType = UITextAutocapitalizationTypeNone;
  self.hostAddressField.keyboardType = UIKeyboardTypeURL;
  self.hostAddressField.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:self.hostAddressField];

  self.hostPortField = [[UITextField alloc] initWithFrame:CGRectZero];
  self.hostPortField.text = @"24872";
  self.hostPortField.placeholder = @"Port";
  self.hostPortField.borderStyle = UITextBorderStyleRoundedRect;
  self.hostPortField.backgroundColor = UIColor.whiteColor;
  self.hostPortField.textColor = UIColor.blackColor;
  self.hostPortField.keyboardType = UIKeyboardTypeNumberPad;
  self.hostPortField.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:self.hostPortField];

  self.joinGameButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [self.joinGameButton setTitle:@"Join Game" forState:UIControlStateNormal];
  self.joinGameButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  self.joinGameButton.translatesAutoresizingMaskIntoConstraints = NO;
  [self.joinGameButton addTarget:self action:@selector(joinDirectIP) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.joinGameButton];

  self.hostGameButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [self.hostGameButton setTitle:@"Host Game" forState:UIControlStateNormal];
  self.hostGameButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  self.hostGameButton.translatesAutoresizingMaskIntoConstraints = NO;
  [self.hostGameButton addTarget:self action:@selector(toggleDirectIPHost) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.hostGameButton];

  self.onlinePlayButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [self.onlinePlayButton setTitle:@"Online Play" forState:UIControlStateNormal];
  self.onlinePlayButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  self.onlinePlayButton.translatesAutoresizingMaskIntoConstraints = NO;
  [self.onlinePlayButton addTarget:self action:@selector(showOnlinePlay) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.onlinePlayButton];

  __weak SMWGameViewController *weakSelf = self;
  self.directIPClient = [SMWDirectIPClient new];
  self.directIPHost = [SMWDirectIPHost new];
  self.directIPHost.statusHandler = ^(BOOL listening, BOOL peerConnected, NSString *message) {
    SMWGameViewController *strongSelf = weakSelf;
    if (!strongSelf) return;
    strongSelf.statusLabel.text = message;
    strongSelf.statusLabel.hidden = NO;
    [strongSelf.hostGameButton setTitle:(listening ? @"Stop Hosting" : @"Host Game") forState:UIControlStateNormal];
    if (peerConnected) {
      strongSelf.directIPRole = 1;
      strongSelf.directIPPeerAddress = nil;
      [strongSelf.joinGameButton setEnabled:NO];
      [strongSelf tryStartDirectIPNetplay];
    } else {
      [strongSelf.joinGameButton setEnabled:YES];
      if (strongSelf.directIPRole == 1) {
        if (strongSelf.directIPNetplayStarted)
          [strongSelf stopDirectIPNetplayWithMessage:@"The host peer disconnected; the game returned to offline mode."];
        else {
          strongSelf.directIPRole = 0;
          strongSelf.directIPPeerAddress = nil;
        }
      }
    }
  };
  self.directIPClient.statusHandler = ^(BOOL connected, NSString *message) {
    SMWGameViewController *strongSelf = weakSelf;
    if (!strongSelf) return;
    strongSelf.statusLabel.text = message;
    strongSelf.statusLabel.hidden = NO;
    [strongSelf.joinGameButton setTitle:(connected ? @"Disconnect" : @"Join Game") forState:UIControlStateNormal];
    if (connected) {
      strongSelf.directIPRole = 2;
      strongSelf.directIPPeerAddress = [strongSelf.hostAddressField.text copy];
      [strongSelf tryStartDirectIPNetplay];
    } else if (strongSelf.directIPRole == 2) {
      if (strongSelf.directIPNetplayStarted)
        [strongSelf stopDirectIPNetplayWithMessage:@"The TCP host connection closed; the game returned to offline mode."];
      else {
        strongSelf.directIPRole = 0;
        strongSelf.directIPPeerAddress = nil;
      }
    }
  };

  NSArray<NSString *> *labels = @[@"B", @"Y", @"Select", @"Start",
      @"↑", @"↓", @"←", @"→", @"A", @"X", @"L", @"R"];
  self.touchButtons = [NSMutableArray arrayWithCapacity:12];
  self.gameControllers = [NSMutableDictionary dictionary];
  for (NSUInteger bit = 0; bit < labels.count; ++bit) {
    UIButton *control = [UIButton buttonWithType:UIButtonTypeSystem];
    control.tag = (NSInteger)bit;
    [control setTitle:labels[bit] forState:UIControlStateNormal];
    control.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    [control setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    control.backgroundColor = [UIColor colorWithWhite:0.18 alpha:0.72];
    control.layer.cornerRadius = 28;
    control.layer.borderWidth = 1;
    control.layer.borderColor = UIColor.whiteColor.CGColor;
    control.multipleTouchEnabled = YES;
    control.hidden = YES;
    [control addTarget:self action:@selector(touchControlDown:)
       forControlEvents:UIControlEventTouchDown];
    [control addTarget:self action:@selector(touchControlUp:)
       forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                        UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [control addTarget:self action:@selector(touchControlDown:)
       forControlEvents:UIControlEventTouchDragEnter];
    [self.view addSubview:control];
    [self.touchButtons addObject:control];
  }
  self.playerSelector = [[UISegmentedControl alloc] initWithItems:@[@"P1", @"P2"]];
  self.playerSelector.selectedSegmentIndex = 0;
  self.playerSelector.hidden = YES;
  self.playerSelector.translatesAutoresizingMaskIntoConstraints = NO;
  [self.playerSelector addTarget:self action:@selector(changeTouchPlayer:)
                 forControlEvents:UIControlEventValueChanged];
  [self.view addSubview:self.playerSelector];
  [NSLayoutConstraint activateConstraints:@[
    [self.playerSelector.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.playerSelector.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12]
  ]];

  [NSLayoutConstraint activateConstraints:@[
    [self.statusLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.statusLabel.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:-36],
    [self.statusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:20],
    [self.statusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-20],
    [self.openRomButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.hostAddressField.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.hostAddressField.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:12],
    [self.hostAddressField.widthAnchor constraintEqualToConstant:260],
    [self.hostAddressField.heightAnchor constraintEqualToConstant:38],
    [self.hostPortField.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.hostPortField.topAnchor constraintEqualToAnchor:self.hostAddressField.bottomAnchor constant:8],
    [self.hostPortField.widthAnchor constraintEqualToConstant:260],
    [self.hostPortField.heightAnchor constraintEqualToConstant:38],
    [self.joinGameButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor constant:-70],
    [self.joinGameButton.topAnchor constraintEqualToAnchor:self.hostPortField.bottomAnchor constant:8],
    [self.hostGameButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor constant:70],
    [self.hostGameButton.centerYAnchor constraintEqualToAnchor:self.joinGameButton.centerYAnchor],
    [self.openRomButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.openRomButton.topAnchor constraintEqualToAnchor:self.joinGameButton.bottomAnchor constant:12],
    [self.onlinePlayButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.onlinePlayButton.topAnchor constraintEqualToAnchor:self.openRomButton.bottomAnchor constant:8]
  ]];

  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(controllerDidConnect:)
      name:GCControllerDidConnectNotification object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(controllerDidDisconnect:)
      name:GCControllerDidDisconnectNotification object:nil];
  for (GCController *controller in GCController.controllers)
    [self attachController:controller];

  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(audioSessionInterrupted:)
      name:AVAudioSessionInterruptionNotification object:AVAudioSession.sharedInstance];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(audioRouteChanged:)
      name:AVAudioSessionRouteChangeNotification object:AVAudioSession.sharedInstance];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(hostDidSuspend)
      name:@"SMWHostDidSuspend" object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(hostWillResume)
      name:@"SMWHostWillResume" object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(hostWillTerminate)
      name:@"SMWHostWillTerminate" object:nil];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  self.metalLayer.frame = self.view.bounds;
  CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
  CGFloat s = 56, inset = 22, bottom = h - 76;
  for (UIButton *control in self.touchButtons) {
    CGFloat x = inset, y = bottom;
    switch (control.tag) {
      case 4: x = inset + s + 8; y = bottom - s - 8; break;
      case 5: x = inset + s + 8; y = bottom + 8; break;
      case 6: x = inset; y = bottom; break;
      case 7: x = inset + 2 * (s + 8); y = bottom; break;
      case 0: x = w - inset - s; y = bottom; break;
      case 1: x = w - inset - 2 * s - 8; y = bottom + 34; break;
      case 8: x = w - inset - s; y = bottom - s - 8; break;
      case 9: x = w - inset - 2 * s - 8; y = bottom - 2 * s - 16; break;
      case 10: x = w - inset - 3 * s - 16; y = bottom - 2 * s - 16; break;
      case 11: x = w - inset - s; y = bottom - 2 * s - 16; break;
      case 2: x = w / 2 - s - 8; y = bottom + 8; break;
      case 3: x = w / 2 + 8; y = bottom + 8; break;
    }
    control.frame = CGRectMake(x, y, s, s);
  }
  self.metalLayer.drawableSize = CGSizeMake(self.view.bounds.size.width * self.metalLayer.contentsScale,
                                             self.view.bounds.size.height * self.metalLayer.contentsScale);
}

- (void)controllerDidConnect:(NSNotification *)notification {
  [self attachController:notification.object];
}

- (void)controllerDidDisconnect:(NSNotification *)notification {
  GCController *controller = notification.object;
  NSNumber *playerKey = nil;
  for (NSNumber *key in self.gameControllers) {
    if (self.gameControllers[key] == controller) {
      playerKey = key;
      break;
    }
  }
  /* Ignore unassigned/unsupported controllers; they must never clear a seat. */
  if (!playerKey) return;
  smw_ios_game_set_controller_input(playerKey.unsignedIntValue, 0);
  [self.gameControllers removeObjectForKey:playerKey];
}

- (void)attachController:(GCController *)controller {
  if (!controller.extendedGamepad) return;
  /* viewDidLoad enumeration and connect notifications may report the same pad. */
  if ([self.gameControllers.allValues containsObject:controller]) return;
  NSInteger player = self.gameControllers[@0] ? 1 : 0;
  if (player > 1 || self.gameControllers[@(player)]) return;
  controller.playerIndex = player == 0 ? GCControllerPlayerIndex1 : GCControllerPlayerIndex2;
  self.gameControllers[@(player)] = controller;
  __weak SMWGameViewController *weakSelf = self;
  controller.extendedGamepad.valueChangedHandler =
      ^(GCExtendedGamepad *gamepad, GCControllerElement *element) {
    (void)element;
    uint16_t mask = 0;
    if (gamepad.buttonB.isPressed) mask |= 1u << 0;
    if (gamepad.buttonY.isPressed) mask |= 1u << 1;
    if (gamepad.buttonOptions.isPressed) mask |= 1u << 2;
    if (gamepad.buttonMenu.isPressed) mask |= 1u << 3;
    /* D-pad and left stick feed the same four SNES direction bits. */
    if (gamepad.dpad.up.isPressed) mask |= SMW_IOS_INPUT_UP;
    if (gamepad.dpad.down.isPressed) mask |= SMW_IOS_INPUT_DOWN;
    if (gamepad.dpad.left.isPressed) mask |= SMW_IOS_INPUT_LEFT;
    if (gamepad.dpad.right.isPressed) mask |= SMW_IOS_INPUT_RIGHT;
    mask = SmwIOSMergeStickDirections(mask,
        gamepad.leftThumbstick.xAxis.value,
        gamepad.leftThumbstick.yAxis.value);
    if (gamepad.buttonA.isPressed) mask |= 1u << 8;
    if (gamepad.buttonX.isPressed) mask |= 1u << 9;
    if (gamepad.leftShoulder.isPressed) mask |= 1u << 10;
    if (gamepad.rightShoulder.isPressed) mask |= 1u << 11;
    GCController *sourceController = controller;
    dispatch_async(dispatch_get_main_queue(), ^{
      SMWGameViewController *strongSelf = weakSelf;
      if (strongSelf.gameControllers[@(player)] == sourceController)
        [strongSelf updateControllerMask:mask player:(unsigned)player];
    });
  };
}

- (void)updateControllerMask:(uint16_t)mask player:(unsigned)player {
  smw_ios_game_set_controller_input(player, mask);
}

- (void)touchControlDown:(UIButton *)control {
  self.touchInput |= (uint16_t)(1u << control.tag);
  smw_ios_game_set_touch_input(self.touchPlayer, self.touchInput);
  control.backgroundColor = [UIColor colorWithWhite:0.42 alpha:0.9];
}

- (void)touchControlUp:(UIButton *)control {
  self.touchInput &= (uint16_t)~(1u << control.tag);
  smw_ios_game_set_touch_input(self.touchPlayer, self.touchInput);
  control.backgroundColor = [UIColor colorWithWhite:0.18 alpha:0.72];
}

- (void)changeTouchPlayer:(UISegmentedControl *)selector {
  smw_ios_game_set_touch_input(self.touchPlayer, 0);
  self.touchInput = 0;
  self.touchPlayer = (unsigned)selector.selectedSegmentIndex;
}

- (BOOL)prepareSaveDirectory {
  NSFileManager *fileManager = NSFileManager.defaultManager;
  NSError *error = nil;
  NSURL *applicationSupport = [fileManager URLForDirectory:NSApplicationSupportDirectory
      inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:&error];
  if (!applicationSupport) {
    NSLog(@"[SMW iOS] Application Support lookup failed: %@", error);
    [self setStatus:@"Could not locate the app's save folder."];
    return NO;
  }

  NSURL *saveRoot = [applicationSupport URLByAppendingPathComponent:@"SuperMarioWorldRecomp"
                                                        isDirectory:YES];
  NSDictionary *attributes = @{
    NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication
  };
  if (![fileManager createDirectoryAtURL:saveRoot
             withIntermediateDirectories:YES attributes:attributes error:&error]) {
    NSLog(@"[SMW iOS] Save folder creation failed: %@", error);
    [self setStatus:@"Could not create the app's save folder."];
    return NO;
  }

  /* The shared SRAM and co-op storage APIs use relative "saves/..." paths.
   * Anchor them inside this app's writable, backed-up Application Support
   * directory before the engine initializes or attempts its first SRAM read. */
  if (chdir(saveRoot.fileSystemRepresentation) != 0) {
    NSLog(@"[SMW iOS] Could not enter save folder: %s", strerror(errno));
    [self setStatus:@"The app's save folder is not writable."];
    return NO;
  }
  return YES;
}

- (BOOL)flushBatterySave {
  if (!self.hostStarted || !SmwCoopStorageSelected()) return YES;
  /* Called only after the host has stopped admitting simulation frames.
   * QueueStorage copies live SRAM on this thread; FinishStorage waits for the
   * iOS writer and retains failed images so a later retry cannot lose progress. */
  if (!SmwCoopQueueStorage() || !SmwCoopFinishStorage()) {
    self.saveFlushFailed = YES;
    NSLog(@"[SMW iOS] SRAM flush failed; pending save image retained for retry.");
    return NO;
  }
  self.saveFlushFailed = NO;
  return YES;
}

- (void)showSaveFailure {
  if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
      !self.view.window || self.presentedViewController) return;
  UIAlertController *alert = [UIAlertController
      alertControllerWithTitle:@"Save could not be written"
                       message:@"Your latest game progress is still pending. Keep the app open and retry the save."
                preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"Retry"
      style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        if (![self flushBatterySave]) [self showSaveFailure];
      }]];
  [alert addAction:[UIAlertAction actionWithTitle:@"Continue Playing"
      style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:alert animated:YES completion:nil];
}

- (void)startLobbyPump {
  if (self.lobbyPumpTimer) return;
  self.lobbyPumpTimer = [NSTimer scheduledTimerWithTimeInterval:0.05
      target:self selector:@selector(pumpOnlineLobby) userInfo:nil repeats:YES];
}

- (void)pumpOnlineLobby {
  smw_ios_lobby_pump();
  if (self.hostStarted && smw_ios_game_netplay_ready()) {
    int started = smw_ios_lobby_consume_launch();
    if (started > 0) {
      self.onlineSessionWasActive = YES;
      self.onlineSessionReadyReported = NO;
      self.statusLabel.text = @"Lobby launch received. Starting the shared rollback session…";
      self.statusLabel.hidden = NO;
    } else if (started < 0) {
      self.statusLabel.text = [NSString stringWithUTF8String:smw_ios_lobby_last_error()];
      self.statusLabel.hidden = NO;
    }
  }
  SmwIOSLobbySnapshot snapshot;
  if (smw_ios_lobby_snapshot(&snapshot) != 0) return;
  if (snapshot.netplay_active && !self.onlineSessionReadyReported) {
    self.onlineSessionReadyReported = YES;
    self.onlineSessionWasActive = YES;
    self.statusLabel.text = snapshot.rollback_active
        ? @"Online multiplayer connected. Deterministic rollback is active."
        : @"Online multiplayer connected, but rollback is not active.";
    self.statusLabel.hidden = NO;
  } else if (!snapshot.netplay_active && self.onlineSessionWasActive) {
    self.onlineSessionWasActive = NO;
    self.onlineSessionReadyReported = NO;
    NSString *message = snapshot.error[0]
        ? [NSString stringWithUTF8String:snapshot.error]
        : @"The online session ended. You are back in the lobby.";
    self.statusLabel.text = message;
    self.statusLabel.hidden = NO;
  } else if (snapshot.error[0]) {
    self.statusLabel.text = [NSString stringWithUTF8String:snapshot.error];
    self.statusLabel.hidden = NO;
  }
}

- (void)showOnlinePlay {
  SmwIOSLobbySnapshot snapshot;
  smw_ios_lobby_pump();
  smw_ios_lobby_snapshot(&snapshot);
  UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Online Multiplayer"
      message:!snapshot.connected ? @"Connect to the shared online lobby to host or join a co-op room." : (!snapshot.server_ready ? @"The lobby server is finishing its connection handshake. Wait a moment, then check again." : (snapshot.in_lobby ? @"Room connected. Both players must be ready before the host starts." : @"Connected to the game lobby."))
      preferredStyle:UIAlertControllerStyleAlert];

  if (!snapshot.connected) {
    [menu addAction:[UIAlertAction actionWithTitle:@"Connect"
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
      int rc = smw_ios_lobby_connect(NULL, "iPad Player");
      if (rc == 0) {
        [self startLobbyPump];
        [self setStatus:@"Connecting to the online lobby…"];
      } else {
        [self setStatus:@"Could not connect to the online lobby."];
      }
    }]];
  } else if (!snapshot.server_ready) {
    [menu addAction:[UIAlertAction actionWithTitle:@"Check Again"
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(400 * NSEC_PER_MSEC)),
                     dispatch_get_main_queue(), ^{ [self showOnlinePlay]; });
    }]];
  } else if (!snapshot.in_lobby) {
    [menu addAction:[UIAlertAction actionWithTitle:@"Host Room"
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
      [self promptHostOnlineRoom];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Browse Rooms"
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
      (void)smw_ios_lobby_refresh();
      [self startLobbyPump];
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(800 * NSEC_PER_MSEC)),
                     dispatch_get_main_queue(), ^{ [self showOnlineRoomList]; });
    }]];
  } else {
    [menu addAction:[UIAlertAction actionWithTitle:(snapshot.local_ready ? @"Set Not Ready" : @"Ready")
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
      int rc = smw_ios_lobby_set_ready(!snapshot.local_ready);
      if (rc != 0)
        [self setStatus:[NSString stringWithUTF8String:smw_ios_lobby_last_error()]];
      [self pumpOnlineLobby];
      dispatch_async(dispatch_get_main_queue(), ^{ [self showOnlinePlay]; });
    }]];
    if (snapshot.is_host) {
      [menu addAction:[UIAlertAction actionWithTitle:@"Start Match"
          style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        int rc = smw_ios_lobby_start();
        [self setStatus:(rc == 0 ? @"Start requested. Waiting for the online session…" :
                         [NSString stringWithUTF8String:smw_ios_lobby_last_error()])];
      }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Leave Room"
        style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
      (void)smw_ios_lobby_leave();
      [self setStatus:@"You left the online room."];
    }]];
  }

  if (snapshot.connected) {
    [menu addAction:[UIAlertAction actionWithTitle:@"Disconnect"
        style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
      [self.lobbyPumpTimer invalidate];
      self.lobbyPumpTimer = nil;
      smw_ios_lobby_disconnect();
      [self setStatus:@"Disconnected from the online lobby."];
    }]];
  }
  [menu addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:menu animated:YES completion:nil];
}

- (void)promptHostOnlineRoom {
  UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"Host Co-op Room"
      message:@"Choose a room name. A password is optional." preferredStyle:UIAlertControllerStyleAlert];
  [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
    field.placeholder = @"Room name";
    field.text = @"SMW Co-op";
  }];
  [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
    field.placeholder = @"Password (optional)";
    field.secureTextEntry = YES;
  }];
  [prompt addAction:[UIAlertAction actionWithTitle:@"Create"
      style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
    int rc = smw_ios_lobby_host(prompt.textFields[0].text.UTF8String,
                                prompt.textFields[1].text.UTF8String);
    [self setStatus:(rc == 0 ? @"Room created. Waiting for another player to join and ready up." :
                     [NSString stringWithUTF8String:smw_ios_lobby_last_error()])];
    [self startLobbyPump];
  }]];
  [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:prompt animated:YES completion:nil];
}

- (void)showOnlineRoomList {
  int count = smw_ios_lobby_room_count();
  UIAlertController *list = [UIAlertController alertControllerWithTitle:@"Available SMW Rooms"
      message:(count ? @"Choose a room to join." : @"No Super Mario World rooms are listed yet. Refresh and try again.")
      preferredStyle:UIAlertControllerStyleAlert];
  for (int i = 0; i < count; ++i) {
    SmwIOSLobbyRoom room;
    if (!smw_ios_lobby_room_get(i, &room)) continue;
    NSString *title = [NSString stringWithFormat:@"%@ (%d/%d)%@",
        [NSString stringWithUTF8String:room.name], room.player_count, room.max_slots,
        room.has_password ? @" (Password)" : @""];
    NSString *lobbyID = [NSString stringWithUTF8String:room.lobby_id];
    BOOL needsPassword = room.has_password;
    [list addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) {
      if (needsPassword) {
        UIAlertController *password = [UIAlertController alertControllerWithTitle:@"Room Password"
            message:@"Enter the room password." preferredStyle:UIAlertControllerStyleAlert];
        [password addTextFieldWithConfigurationHandler:^(UITextField *field) {
          field.placeholder = @"Password";
          field.secureTextEntry = YES;
        }];
        [password addAction:[UIAlertAction actionWithTitle:@"Join" style:UIAlertActionStyleDefault
            handler:^(__unused UIAlertAction *joinAction) {
          int rc = smw_ios_lobby_join(lobbyID.UTF8String, password.textFields.firstObject.text.UTF8String);
          [self setStatus:(rc == 0 ? @"Joining room…" :
                           [NSString stringWithUTF8String:smw_ios_lobby_last_error()])];
          [self startLobbyPump];
        }]];
        [password addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:password animated:YES completion:nil];
      } else {
        int rc = smw_ios_lobby_join(lobbyID.UTF8String, "");
        [self setStatus:(rc == 0 ? @"Joining room…" :
                         [NSString stringWithUTF8String:smw_ios_lobby_last_error()])];
        [self startLobbyPump];
      }
    }]];
  }
  [list addAction:[UIAlertAction actionWithTitle:@"Refresh" style:UIAlertActionStyleDefault
      handler:^(__unused UIAlertAction *action) {
    (void)smw_ios_lobby_refresh();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(800 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{ [self showOnlineRoomList]; });
  }]];
  [list addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:list animated:YES completion:nil];
}

- (void)toggleDirectIPHost {
  [self.hostAddressField resignFirstResponder];
  [self.hostPortField resignFirstResponder];
  if (self.directIPHost.isListening) {
    [self.directIPHost stop];
    self.directIPPort = nil;
    return;
  }
  NSString *port = self.hostPortField.text ?: @"";
  self.directIPPort = port;
  [self.directIPHost startOnPort:port];
}

- (void)joinDirectIP {
  [self.hostAddressField resignFirstResponder];
  [self.hostPortField resignFirstResponder];
  if (self.directIPClient.isConnected) {
    [self.directIPClient disconnect];
    self.directIPPort = nil;
    [self.joinGameButton setTitle:@"Join Game" forState:UIControlStateNormal];
    [self stopDirectIPNetplayWithMessage:@"Disconnected from the direct-IP host."];
    return;
  }
  NSString *host = self.hostAddressField.text ?: @"";
  NSString *port = self.hostPortField.text ?: @"";
  NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
  if (host.length == 0 || port.length == 0 || [port rangeOfCharacterFromSet:nonDigits].location != NSNotFound) {
    [self setStatus:@"Enter a host IP address and numeric port."];
    return;
  }
  unsigned long portNumber = port.longLongValue;
  if (portNumber == 0 || portNumber > 65535) {
    [self setStatus:@"Port must be between 1 and 65535."];
    return;
  }
  self.directIPPort = port;
  [self.directIPClient connectToHost:host port:port];
}

- (void)chooseROM {
  UIDocumentPickerViewController *picker =
      [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData]
      asCopy:YES];
  picker.delegate = self;
  picker.allowsMultipleSelection = NO;
  [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
 didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
  (void)controller;
  NSURL *url = urls.firstObject;
  if (!url || self.bootAttempted) return;
  if (![self prepareSaveDirectory]) return;
  NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
  if (!data.length) { [self setStatus:@"Could not read the selected file."]; return; }

  /* The C game descriptor retains the caller-owned ROM bytes for the life of
   * the process. malloc keeps that address stable beyond this callback. */
  if (self.romBytes) { free(self.romBytes); self.romBytes = NULL; }
  self.romBytes = malloc(data.length);
  if (!self.romBytes) { [self setStatus:@"Not enough memory to load this ROM."]; return; }
  memcpy(self.romBytes, data.bytes, data.length);

  const SnesIOSHostGame *game = NULL;
  NSString *path = url.path;
  if (smw_ios_game_configure(self.romBytes, data.length, path.UTF8String, &game) != 0 || !game) {
    free(self.romBytes);
    self.romBytes = NULL;
    [self setStatus:@"The selected file is not a supported Super Mario World ROM."];
    return;
  }

  /* The engine currently permits only one machine boot per process and may
   * retain the ROM pointer even when a later startup callback fails. Keep the
   * bytes alive and require an app restart after this point. */
  self.bootAttempted = YES;
  if (snesrecomp_ios_host_start(&_host, game) != 0) {
    snesrecomp_ios_host_stop(&_host);
    self.statusLabel.text = @"Game startup failed. Please restart the app before trying again.";
    self.statusLabel.hidden = NO;
    self.openRomButton.hidden = YES;
    return;
  }
  self.hostStarted = YES;
  if (![self startAudio]) NSLog(@"[SMW iOS] Game started without an audio output device.");
  self.statusLabel.hidden = YES;
  self.openRomButton.hidden = YES;
  self.playerSelector.hidden = NO;
  for (UIButton *control in self.touchButtons) control.hidden = NO;
  self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(displayFrame:)];
  if (@available(iOS 15.0, *)) self.displayLink.preferredFrameRateRange = CAFrameRateRangeMake(60, 60, 60);
  else self.displayLink.preferredFramesPerSecond = 60;
  [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  [self tryStartDirectIPNetplay];
}

- (void)displayFrame:(CADisplayLink *)link {
  (void)link;
  smw_ios_lobby_pump();
  if (self.hostStarted && smw_ios_game_netplay_ready())
    (void)smw_ios_lobby_consume_launch();
  if (self.hostStarted && !snesrecomp_ios_host_iterate(&_host)) {
    [self.displayLink invalidate];
    self.displayLink = nil;
    [self stopAudio];
    smw_ios_game_set_touch_input(0, 0);
    smw_ios_game_set_touch_input(1, 0);
    snesrecomp_ios_host_set_active(&_host, 0);
    (void)[self flushBatterySave];
    snesrecomp_ios_host_stop(&_host);
    self.hostStarted = NO;
    self.statusLabel.text = @"The game host stopped after a frame error. Please restart the app.";
    self.statusLabel.hidden = NO;
    self.openRomButton.hidden = YES;
  }
  if (self.hostStarted && self.directIPRole != 0 && !self.directIPNetplayStarted &&
      CACurrentMediaTime() >= self.nextDirectIPRetryTime && smw_ios_game_netplay_ready()) {
    [self tryStartDirectIPNetplay];
  }
  if (self.directIPNetplayStarted && !self.directIPNetplayReadyReported &&
      smw_ios_game_netplay_connected()) {
    self.directIPNetplayReadyReported = YES;
    self.statusLabel.text = smw_ios_game_netplay_rollback_active()
        ? @"UDP peer connected. The framework rollback session is active."
        : @"UDP peer connected, but rollback did not activate; the framework is using its delay-sync fallback.";
    self.statusLabel.hidden = NO;
  }
}

- (void)tryStartDirectIPNetplay {
  if (!self.hostStarted || self.directIPRole == 0 || self.directIPNetplayStarted)
    return;
  if (!smw_ios_game_netplay_ready()) {
    self.statusLabel.text = @"Game startup has not finished its co-op and rollback setup yet.";
    self.statusLabel.hidden = NO;
    return;
  }
  NSString *portText = self.directIPPort ?: self.hostPortField.text;
  unsigned long tcpPort = portText.longLongValue;
  if (tcpPort == 0 || tcpPort >= 65535) {
    self.statusLabel.text = @"The TCP port must be between 1 and 65534 so its paired UDP port is available.";
    self.statusLabel.hidden = NO;
    return;
  }
  const char *peer = self.directIPRole == 2 ? self.directIPPeerAddress.UTF8String : NULL;
  uint32_t sessionID = self.directIPRole == 1
      ? self.directIPHost.sessionID : self.directIPClient.sessionID;
  if (sessionID == 0) {
    self.statusLabel.text = @"TCP Host/Join has not negotiated a gameplay session ID yet.";
    self.statusLabel.hidden = NO;
    return;
  }
  int result = smw_ios_game_start_direct_ip_netplay(
      self.directIPRole == 1, peer, (uint16_t)tcpPort, sessionID);
  if (result != 0) {
    self.nextDirectIPRetryTime = CACurrentMediaTime() + 1.0;
    self.statusLabel.text = [NSString stringWithFormat:@"Could not start the framework UDP netplay session (error %d). Retrying…", result];
    self.statusLabel.hidden = NO;
    return;
  }
  self.directIPNetplayStarted = YES;
  self.directIPNetplayReadyReported = NO;
  self.nextDirectIPRetryTime = 0;
  self.touchPlayer = 0;
  self.touchInput = 0;
  smw_ios_game_set_touch_input(0, 0);
  smw_ios_game_set_touch_input(1, 0);
  [self.playerSelector setTitle:(self.directIPRole == 1 ? @"P1" : @"P2") forSegmentAtIndex:0];
  [self.playerSelector setTitle:@"Remote" forSegmentAtIndex:1];
  self.playerSelector.selectedSegmentIndex = 0;
  self.playerSelector.enabled = NO;
  self.statusLabel.text = @"TCP control accepted. Starting the framework UDP session and waiting for the peer…";
  self.statusLabel.hidden = NO;
}

- (void)stopDirectIPNetplayWithMessage:(NSString *)message {
  smw_ios_game_stop_direct_ip_netplay();
  self.directIPNetplayStarted = NO;
  self.directIPNetplayReadyReported = NO;
  self.directIPRole = 0;
  self.directIPPeerAddress = nil;
  if (!self.directIPHost.isListening) self.directIPPort = nil;
  self.playerSelector.enabled = YES;
  [self.playerSelector setTitle:@"P1" forSegmentAtIndex:0];
  [self.playerSelector setTitle:@"P2" forSegmentAtIndex:1];
  self.statusLabel.text = message;
  self.statusLabel.hidden = NO;
}

- (void)restartAudioForCurrentRoute {
  if (!self.hostStarted) return;
  [self stopAudio];
  if (![self startAudio])
    NSLog(@"[SMW iOS] Audio could not restart after an audio-route change.");
}

- (void)audioSessionInterrupted:(NSNotification *)notification {
  NSNumber *typeValue = notification.userInfo[AVAudioSessionInterruptionTypeKey];
  if (!typeValue) return;
  AVAudioSessionInterruptionType type = (AVAudioSessionInterruptionType)typeValue.unsignedIntegerValue;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (type == AVAudioSessionInterruptionTypeBegan) {
      self.audioInterrupted = YES;
      [self pauseAudio];
    } else {
      self.audioInterrupted = NO;
      NSNumber *optionsValue = notification.userInfo[AVAudioSessionInterruptionOptionKey];
      AVAudioSessionInterruptionOptions options =
          (AVAudioSessionInterruptionOptions)optionsValue.unsignedIntegerValue;
      if ((options & AVAudioSessionInterruptionOptionShouldResume) && self.hostStarted)
        [self restartAudioForCurrentRoute];
    }
  });
}

- (void)audioRouteChanged:(NSNotification *)notification {
  (void)notification;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self.hostStarted && !self.audioInterrupted)
      [self restartAudioForCurrentRoute];
  });
}

- (void)hostDidSuspend {
  /* Suspension is not a gameplay tick. Stop admitting frames and discard
   * held inputs so a touch/controller state cannot stick across backgrounding. */
  if (self.hostStarted) snesrecomp_ios_host_set_active(&_host, 0);
  self.touchInput = 0;
  smw_ios_game_set_touch_input(0, 0);
  smw_ios_game_set_touch_input(1, 0);
  for (NSNumber *player in self.gameControllers)
    smw_ios_game_set_controller_input(player.unsignedIntValue, 0);
  for (UIButton *control in self.touchButtons)
    control.backgroundColor = [UIColor colorWithWhite:0.18 alpha:0.72];
  [self pauseAudio];
  self.saveBackgroundTask = [UIApplication.sharedApplication
      beginBackgroundTaskWithName:@"SMW SRAM persistence"
      expirationHandler:^{
        UIBackgroundTaskIdentifier task = self.saveBackgroundTask;
        self.saveBackgroundTask = UIBackgroundTaskInvalid;
        if (task != UIBackgroundTaskInvalid)
          [UIApplication.sharedApplication endBackgroundTask:task];
      }];
  if (![self flushBatterySave])
    NSLog(@"[SMW iOS] Background save flush needs retry on resume.");
  if (self.saveBackgroundTask != UIBackgroundTaskInvalid) {
    [UIApplication.sharedApplication endBackgroundTask:self.saveBackgroundTask];
    self.saveBackgroundTask = UIBackgroundTaskInvalid;
  }
}
- (void)hostWillResume {
  if (self.saveFlushFailed) {
    (void)[self flushBatterySave];
    if (self.saveFlushFailed) [self showSaveFailure];
  }
  if (self.hostStarted) snesrecomp_ios_host_set_active(&_host, 1);
  [self resumeAudio];
}
- (void)hostWillTerminate {
  if (self.hostStarted) snesrecomp_ios_host_set_active(&_host, 0);
  (void)[self flushBatterySave];
}

- (void)setStatus:(NSString *)text {
  self.statusLabel.hidden = NO;
  self.statusLabel.text = text;
  self.openRomButton.hidden = NO;
}

- (void)dealloc {
  [self.lobbyPumpTimer invalidate];
  smw_ios_lobby_disconnect();
  smw_ios_game_stop_direct_ip_netplay();
  [self.directIPClient disconnect];
  [self.directIPHost stop];
  [self.displayLink invalidate];
  [self stopAudio];
  smw_ios_game_set_touch_input(0, 0);
  smw_ios_game_set_touch_input(1, 0);
  if (self.hostStarted) {
    snesrecomp_ios_host_set_active(&_host, 0);
    (void)[self flushBatterySave];
    snesrecomp_ios_host_stop(&_host);
  }
  smw_ios_metal_renderer_shutdown();
  if (self.romBytes) free(self.romBytes);
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}
@end
