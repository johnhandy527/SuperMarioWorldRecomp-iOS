#import "SMWGameViewController.h"
#import <Metal/Metal.h>
#import <AVFAudio/AVFAudio.h>
#import <GameController/GameController.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "ios/ios_host.h"
#import "ios/Networking/SMWDirectIPClient.h"
#import "ios/Networking/SMWDirectIPHost.h"
#import "src/ios/smw_ios_game.h"
#import "ios/Renderer/SMWMetalRenderer.h"
#include "common_rtl.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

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
@property(nonatomic, strong) UIButton *traceExportButton;
@property(nonatomic, copy) NSString *traceExportPath;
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
@property(nonatomic) NSInteger directIPRole; /* 0 none, 1 host, 2 guest */
@property(nonatomic) BOOL directIPNetplayStarted;
@property(nonatomic) BOOL directIPNetplayReadyReported;
@property(nonatomic) CFTimeInterval nextDirectIPRetryTime;
@property(nonatomic, copy) NSString *directIPPeerAddress;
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

  self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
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

  self.traceExportButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [self.traceExportButton setTitle:@"Export Trace" forState:UIControlStateNormal];
  self.traceExportButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
  self.traceExportButton.translatesAutoresizingMaskIntoConstraints = NO;
  self.traceExportButton.hidden = YES;
  [self.traceExportButton addTarget:self action:@selector(exportRollbackTrace)
                   forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.traceExportButton];

  self.hostGameButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [self.hostGameButton setTitle:@"Host Game" forState:UIControlStateNormal];
  self.hostGameButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  self.hostGameButton.translatesAutoresizingMaskIntoConstraints = NO;
  [self.hostGameButton addTarget:self action:@selector(toggleDirectIPHost) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.hostGameButton];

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
    [self.traceExportButton.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],
    [self.traceExportButton.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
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
    [self.openRomButton.topAnchor constraintEqualToAnchor:self.joinGameButton.bottomAnchor constant:12]
  ]];

  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(controllerDidConnect:)
      name:GCControllerDidConnectNotification object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(controllerDidDisconnect:)
      name:GCControllerDidDisconnectNotification object:nil];
  for (GCController *controller in GCController.controllers)
    [self attachController:controller];

  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(hostDidSuspend)
      name:@"SMWHostDidSuspend" object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(hostWillResume)
      name:@"SMWHostWillResume" object:nil];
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
  NSInteger player = controller.playerIndex == GCControllerPlayerIndex2 ? 1 : 0;
  smw_ios_game_set_controller_input((unsigned)player, 0);
  [self.gameControllers removeObjectForKey:@(player)];
}

- (void)attachController:(GCController *)controller {
  if (!controller.extendedGamepad) return;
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
    if (gamepad.dpad.up.isPressed) mask |= 1u << 4;
    if (gamepad.dpad.down.isPressed) mask |= 1u << 5;
    if (gamepad.dpad.left.isPressed) mask |= 1u << 6;
    if (gamepad.dpad.right.isPressed) mask |= 1u << 7;
    if (gamepad.buttonA.isPressed) mask |= 1u << 8;
    if (gamepad.buttonX.isPressed) mask |= 1u << 9;
    if (gamepad.leftShoulder.isPressed) mask |= 1u << 10;
    if (gamepad.rightShoulder.isPressed) mask |= 1u << 11;
    dispatch_async(dispatch_get_main_queue(), ^{
      [weakSelf updateControllerMask:mask player:(unsigned)player];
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

- (void)toggleDirectIPHost {
  [self.hostAddressField resignFirstResponder];
  [self.hostPortField resignFirstResponder];
  if (self.directIPHost.isListening) {
    [self.directIPHost stop];
    return;
  }
  NSString *port = self.hostPortField.text ?: @"";
  [self.directIPHost startOnPort:port];
}

- (void)joinDirectIP {
  [self.hostAddressField resignFirstResponder];
  [self.hostPortField resignFirstResponder];
  if (self.directIPClient.isConnected) {
    [self.directIPClient disconnect];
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
  if (self.hostStarted && !snesrecomp_ios_host_iterate(&_host)) {
    [self.displayLink invalidate];
    self.displayLink = nil;
    [self stopAudio];
    smw_ios_game_set_touch_input(0, 0);
    smw_ios_game_set_touch_input(1, 0);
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
  unsigned long tcpPort = self.hostPortField.text.longLongValue;
  if (tcpPort == 0 || tcpPort >= 65535) {
    self.statusLabel.text = @"The TCP port must be between 1 and 65534 so its paired UDP port is available.";
    self.statusLabel.hidden = NO;
    return;
  }
  NSString *roleName = self.directIPRole == 1 ? @"host" : @"guest";
  NSString *traceName = [NSString stringWithFormat:@"%@-rollback-trace.jsonl", roleName];
  NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
      NSUserDomainMask, YES).firstObject;
  NSString *tracePath = [documents stringByAppendingPathComponent:traceName];
  self.traceExportPath = tracePath;
  smw_ios_game_configure_telemetry(tracePath.UTF8String, roleName.UTF8String, @"1");
  [self.traceExportButton setTitle:[NSString stringWithFormat:@"Export %@ Trace",
      self.directIPRole == 1 ? @"Host" : @"Guest"] forState:UIControlStateNormal];
  self.traceExportButton.hidden = NO;
  const char *peer = self.directIPRole == 2 ? self.directIPPeerAddress.UTF8String : NULL;
  int result = smw_ios_game_start_direct_ip_netplay(
      self.directIPRole == 1, peer, (uint16_t)tcpPort);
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

- (void)exportRollbackTrace {
  if (!self.traceExportPath.length ||
      ![NSFileManager.defaultManager fileExistsAtPath:self.traceExportPath]) {
    [self setStatus:@"No rollback trace has been written yet. Start a UDP session first."];
    return;
  }
  NSURL *traceURL = [NSURL fileURLWithPath:self.traceExportPath];
  UIActivityViewController *activity =
      [[UIActivityViewController alloc] initWithActivityItems:@[traceURL]
                                        applicationActivities:nil];
  UIPopoverPresentationController *popover = activity.popoverPresentationController;
  if (popover) {
    popover.sourceView = self.traceExportButton;
    popover.sourceRect = self.traceExportButton.bounds;
  }
  [self presentViewController:activity animated:YES completion:nil];
}

- (void)stopDirectIPNetplayWithMessage:(NSString *)message {
  smw_ios_game_stop_direct_ip_netplay();
  self.directIPNetplayStarted = NO;
  self.directIPNetplayReadyReported = NO;
  self.directIPRole = 0;
  self.directIPPeerAddress = nil;
  self.playerSelector.enabled = YES;
  [self.playerSelector setTitle:@"P1" forSegmentAtIndex:0];
  [self.playerSelector setTitle:@"P2" forSegmentAtIndex:1];
  self.statusLabel.text = message;
  self.statusLabel.hidden = NO;
}

- (void)hostDidSuspend {
  if (self.hostStarted) snesrecomp_ios_host_set_active(&_host, 0);
  [self pauseAudio];
}
- (void)hostWillResume {
  if (self.hostStarted) snesrecomp_ios_host_set_active(&_host, 1);
  [self resumeAudio];
}

- (void)setStatus:(NSString *)text {
  self.statusLabel.hidden = NO;
  self.statusLabel.text = text;
  self.openRomButton.hidden = NO;
}

- (void)dealloc {
  smw_ios_game_stop_direct_ip_netplay();
  [self.directIPClient disconnect];
  [self.directIPHost stop];
  [self.displayLink invalidate];
  [self stopAudio];
  smw_ios_game_set_touch_input(0, 0);
  smw_ios_game_set_touch_input(1, 0);
  if (self.hostStarted) snesrecomp_ios_host_stop(&_host);
  smw_ios_metal_renderer_shutdown();
  if (self.romBytes) free(self.romBytes);
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}
@end
