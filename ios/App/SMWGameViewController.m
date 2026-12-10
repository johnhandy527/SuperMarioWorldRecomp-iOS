#import "SMWGameViewController.h"
#import <Metal/Metal.h>
#import <AVFAudio/AVFAudio.h>
#import <GameController/GameController.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "ios_host.h"
#import "smw_ios_game.h"
#import "SMWMetalRenderer.h"
#include "common_rtl.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

@interface SMWGameViewController () <UIDocumentPickerDelegate>
@property(nonatomic, strong) CAMetalLayer *metalLayer;
@property(nonatomic, strong) CADisplayLink *displayLink;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UIButton *openRomButton;
@property(nonatomic, strong) UIButton *timeTrialButton;
@property(nonatomic, strong) UILabel *timeTrialLabel;
@property(nonatomic, strong) UIButton *timeTrialReplayButton;
@property(nonatomic, strong) UIButton *staffGhostRecordButton;
@property(nonatomic, strong) UIButton *staffGhostSelectButton;
@property(nonatomic) BOOL staffGhostSelected;
@property(nonatomic) BOOL timeTrialEnabled;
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
@end

static int16_t g_smwAudioScratch[8192 * 2];

static NSString *SMWFormatTimeTrialFrames(uint32_t frames) {
  uint64_t centiseconds = ((uint64_t)frames * 100u + 30u) / 60u;
  uint64_t minutes = centiseconds / 6000u;
  uint64_t seconds = (centiseconds / 100u) % 60u;
  uint64_t fraction = centiseconds % 100u;
  if (minutes > 99u) { minutes = 99u; seconds = 59u; fraction = 99u; }
  return [NSString stringWithFormat:@"%02llu:%02llu.%02llu",
      (unsigned long long)minutes, (unsigned long long)seconds,
      (unsigned long long)fraction];
}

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

  self.timeTrialButton = [UIButton buttonWithType:UIButtonTypeSystem];
  self.timeTrialEnabled = NO;
  [self.timeTrialButton setTitle:@"Time Trial: OFF" forState:UIControlStateNormal];
  self.timeTrialButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  self.timeTrialButton.translatesAutoresizingMaskIntoConstraints = NO;
  [self.timeTrialButton addTarget:self action:@selector(toggleTimeTrialMode)
                  forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.timeTrialButton];

  self.timeTrialLabel = [UILabel new];
  self.timeTrialLabel.textColor = UIColor.whiteColor;
  self.timeTrialLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.72];
  self.timeTrialLabel.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightSemibold];
  self.timeTrialLabel.textAlignment = NSTextAlignmentCenter;
  self.timeTrialLabel.layer.cornerRadius = 6;
  self.timeTrialLabel.layer.masksToBounds = YES;
  self.timeTrialLabel.translatesAutoresizingMaskIntoConstraints = NO;
  self.timeTrialLabel.hidden = YES;
  [self.view addSubview:self.timeTrialLabel];

  self.timeTrialReplayButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [self.timeTrialReplayButton setTitle:@"PLAY BEST REPLAY" forState:UIControlStateNormal];
  self.timeTrialReplayButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
  self.timeTrialReplayButton.translatesAutoresizingMaskIntoConstraints = NO;
  self.timeTrialReplayButton.hidden = YES;
  [self.timeTrialReplayButton addTarget:self action:@selector(playBestTimeTrialReplay)
                       forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.timeTrialReplayButton];

  self.staffGhostRecordButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [self.staffGhostRecordButton setTitle:@"RECORD IN-HOUSE STAFF GHOST" forState:UIControlStateNormal];
  self.staffGhostRecordButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
  self.staffGhostRecordButton.translatesAutoresizingMaskIntoConstraints = NO;
  self.staffGhostRecordButton.hidden = YES;
  [self.staffGhostRecordButton addTarget:self action:@selector(recordInHouseStaffGhost)
                        forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.staffGhostRecordButton];

  self.staffGhostSelectButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [self.staffGhostSelectButton setTitle:@"SHOW STAFF GHOST" forState:UIControlStateNormal];
  self.staffGhostSelectButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
  self.staffGhostSelectButton.translatesAutoresizingMaskIntoConstraints = NO;
  self.staffGhostSelectButton.hidden = YES;
  [self.staffGhostSelectButton addTarget:self action:@selector(toggleStaffGhostSelection)
                        forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.staffGhostSelectButton];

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
    [self.playerSelector.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.playerSelector.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12]
  ]];

  [NSLayoutConstraint activateConstraints:@[
    [self.statusLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.statusLabel.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:-36],
    [self.statusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:20],
    [self.statusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-20],
    [self.openRomButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.openRomButton.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:18],
    [self.timeTrialButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.timeTrialButton.topAnchor constraintEqualToAnchor:self.openRomButton.bottomAnchor constant:10],
    [self.timeTrialLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.timeTrialLabel.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:48],
    [self.timeTrialLabel.widthAnchor constraintGreaterThanOrEqualToConstant:340],
    [self.timeTrialLabel.heightAnchor constraintEqualToConstant:28],
    [self.timeTrialReplayButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.timeTrialReplayButton.topAnchor constraintEqualToAnchor:self.timeTrialLabel.bottomAnchor constant:2],
    [self.timeTrialReplayButton.heightAnchor constraintEqualToConstant:28],
    [self.staffGhostRecordButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.staffGhostRecordButton.topAnchor constraintEqualToAnchor:self.timeTrialReplayButton.bottomAnchor constant:2],
    [self.staffGhostRecordButton.heightAnchor constraintEqualToConstant:28],
    [self.staffGhostSelectButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.staffGhostSelectButton.topAnchor constraintEqualToAnchor:self.staffGhostRecordButton.bottomAnchor constant:0],
    [self.staffGhostSelectButton.heightAnchor constraintEqualToConstant:28]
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
    if (gamepad.dpad.up.isPressed) mask |= 1u << 4;
    if (gamepad.dpad.down.isPressed) mask |= 1u << 5;
    if (gamepad.dpad.left.isPressed) mask |= 1u << 6;
    if (gamepad.dpad.right.isPressed) mask |= 1u << 7;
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

- (void)toggleTimeTrialMode {
  self.timeTrialEnabled = !self.timeTrialEnabled;
  [self.timeTrialButton setTitle:(self.timeTrialEnabled ? @"Time Trial: ON" : @"Time Trial: OFF")
                        forState:UIControlStateNormal];
  smw_ios_game_set_time_trial_enabled(self.timeTrialEnabled ? 1 : 0);
}

- (void)toggleStaffGhostSelection {
  self.staffGhostSelected = !self.staffGhostSelected;
  smw_ios_game_time_trial_select_staff_ghost(self.staffGhostSelected ? 1 : 0);
  [self.staffGhostSelectButton setTitle:(self.staffGhostSelected ? @"SHOW PERSONAL-BEST GHOST" : @"SHOW STAFF GHOST")
                               forState:UIControlStateNormal];
}

- (void)recordInHouseStaffGhost {
  if (smw_ios_game_time_trial_staff_ghost_arm()) {
    [self.staffGhostRecordButton setTitle:@"STAFF GHOST ARMED — COMPLETE A RUN"
                                 forState:UIControlStateNormal];
    self.staffGhostRecordButton.enabled = NO;
  }
}

- (void)updateTimeTrialLabel {
  uint32_t elapsed = 0, best = 0;
  int running = 0, finished = 0;
  if (!smw_ios_game_time_trial_status(&elapsed, &best, &running, &finished)) {
    self.timeTrialLabel.hidden = YES;
    self.timeTrialReplayButton.hidden = YES;
    self.staffGhostRecordButton.hidden = YES;
    self.staffGhostSelectButton.hidden = YES;
    return;
  }
  NSString *elapsedText = (running || finished) ? SMWFormatTimeTrialFrames(elapsed) : @"--:--.--";
  NSString *bestText = best ? SMWFormatTimeTrialFrames(best) : @"--:--.--";
  int32_t dx1 = 0, dy1 = 0, dx2 = 0, dy2 = 0;
  BOOL hasGhost = smw_ios_game_time_trial_ghost_delta(&dx1, &dy1, &dx2, &dy2) != 0;
  NSString *ghostText = !hasGhost ? @"GHOST --" :
      ((running || finished)
        ? [NSString stringWithFormat:@"GHOST ΔX %ld ΔY %ld", (long)dx1, (long)dy1]
        : @"GHOST READY");
  NSString *replayText = smw_ios_game_time_trial_replay_playing() ? @"   REPLAY" : @"";
  self.timeTrialLabel.text = [NSString stringWithFormat:@"TIME %@   BEST %@   %@ %@%@", elapsedText, bestText, (self.staffGhostSelected ? @"STAFF" : @"BEST"), ghostText, replayText];
  self.timeTrialLabel.hidden = NO;
  BOOL replayAvailable = smw_ios_game_time_trial_replay_available() != 0;
  self.timeTrialReplayButton.hidden = !replayAvailable;
  self.timeTrialReplayButton.enabled = replayAvailable && !running;
  BOOL hasStaffGhost = smw_ios_game_time_trial_staff_ghost_available() != 0;
  self.staffGhostRecordButton.hidden = running;
  self.staffGhostSelectButton.hidden = !hasStaffGhost;
  if (!hasStaffGhost && self.staffGhostSelected) {
    self.staffGhostSelected = NO;
    smw_ios_game_time_trial_select_staff_ghost(0);
  }
  [self.staffGhostSelectButton setTitle:(self.staffGhostSelected
      ? @"SHOW PERSONAL-BEST GHOST" : @"SHOW STAFF GHOST") forState:UIControlStateNormal];
  if (!self.staffGhostRecordButton.enabled && hasStaffGhost) {
    self.staffGhostRecordButton.enabled = YES;
    [self.staffGhostRecordButton setTitle:@"IN-HOUSE STAFF GHOST SAVED"
                                 forState:UIControlStateNormal];
  } else if (!self.staffGhostRecordButton.enabled && !running) {
    self.staffGhostRecordButton.enabled = YES;
    [self.staffGhostRecordButton setTitle:@"RECORD IN-HOUSE STAFF GHOST"
                                 forState:UIControlStateNormal];
  } else if (self.staffGhostRecordButton.enabled) {
    [self.staffGhostRecordButton setTitle:(hasStaffGhost
        ? @"RE-RECORD IN-HOUSE STAFF GHOST" : @"RECORD IN-HOUSE STAFF GHOST")
                                 forState:UIControlStateNormal];
  }
  [self.timeTrialReplayButton setTitle:(smw_ios_game_time_trial_replay_playing()
      ? @"REPLAY PLAYING" : @"PLAY BEST REPLAY (NEXT RUN)")
      forState:UIControlStateNormal];
}

- (void)playBestTimeTrialReplay {
  if (!smw_ios_game_time_trial_replay_start()) {
    self.timeTrialLabel.text = @"Replay unavailable here. Arm it before entering the level.";
    return;
  }
  self.timeTrialLabel.text = @"BEST REPLAY ARMED";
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

  /* Keep SRAM, save states, and Time Trial personal bests in the writable
   * application Documents container, never inside the read-only app bundle. */
  NSArray<NSString *> *documentDirectories = NSSearchPathForDirectoriesInDomains(
      NSDocumentDirectory, NSUserDomainMask, YES);
  NSString *documents = documentDirectories.firstObject;
  NSString *saveRoot = [documents stringByAppendingPathComponent:@"SuperMarioWorldRecomp/saves"];
  if (!documents.length || !RtlSetSaveBaseRoot(saveRoot.fileSystemRepresentation)) {
    [self setStatus:@"Could not prepare the writable save folder."];
    return;
  }
  RtlEnsureSaveDir();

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
  self.timeTrialButton.hidden = YES;
  self.playerSelector.hidden = NO;
  [self updateTimeTrialLabel];
  for (UIButton *control in self.touchButtons) control.hidden = NO;
  self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(displayFrame:)];
  if (@available(iOS 15.0, *)) self.displayLink.preferredFrameRateRange = CAFrameRateRangeMake(60, 60, 60);
  else self.displayLink.preferredFramesPerSecond = 60;
  [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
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
    self.timeTrialLabel.hidden = YES;
  } else if (self.hostStarted) {
    [self updateTimeTrialLabel];
  }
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
