#import "SMWGameViewController.h"
#import <Metal/Metal.h>
#import <AVFAudio/AVFAudio.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "ios/ios_host.h"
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
@property(nonatomic, strong) AVAudioEngine *audioEngine;
@property(nonatomic, strong) AVAudioSourceNode *audioSource;
@property(nonatomic) SnesIOSHostState host;
@property(nonatomic) uint8_t *romBytes;
@property(nonatomic) BOOL hostStarted;
@property(nonatomic) BOOL bootAttempted;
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

  [NSLayoutConstraint activateConstraints:@[
    [self.statusLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.statusLabel.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:-36],
    [self.statusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:20],
    [self.statusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-20],
    [self.openRomButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    [self.openRomButton.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:18]
  ]];

  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(hostDidSuspend)
      name:@"SMWHostDidSuspend" object:nil];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(hostWillResume)
      name:@"SMWHostWillResume" object:nil];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  self.metalLayer.frame = self.view.bounds;
  self.metalLayer.drawableSize = CGSizeMake(self.view.bounds.size.width * self.metalLayer.contentsScale,
                                             self.view.bounds.size.height * self.metalLayer.contentsScale);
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
    snesrecomp_ios_host_stop(&_host);
    self.hostStarted = NO;
    self.statusLabel.text = @"The game host stopped after a frame error. Please restart the app.";
    self.statusLabel.hidden = NO;
    self.openRomButton.hidden = YES;
  }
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
  [self.displayLink invalidate];
  [self stopAudio];
  if (self.hostStarted) snesrecomp_ios_host_stop(&_host);
  smw_ios_metal_renderer_shutdown();
  if (self.romBytes) free(self.romBytes);
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}
@end
