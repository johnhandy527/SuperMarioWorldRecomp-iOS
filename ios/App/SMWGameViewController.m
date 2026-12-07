#import "SMWGameViewController.h"
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "ios/ios_host.h"
#import "src/ios/smw_ios_game.h"
#import "ios/Renderer/SMWMetalRenderer.h"
#include <stdlib.h>
#include <string.h>

@interface SMWGameViewController () <UIDocumentPickerDelegate>
@property(nonatomic, strong) CAMetalLayer *metalLayer;
@property(nonatomic, strong) CADisplayLink *displayLink;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UIButton *openRomButton;
@property(nonatomic) SnesIOSHostState host;
@property(nonatomic) uint8_t *romBytes;
@property(nonatomic) BOOL hostStarted;
@property(nonatomic) BOOL bootAttempted;
@end

@implementation SMWGameViewController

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
    snesrecomp_ios_host_stop(&_host);
    self.hostStarted = NO;
    self.statusLabel.text = @"The game host stopped after a frame error. Please restart the app.";
    self.statusLabel.hidden = NO;
    self.openRomButton.hidden = YES;
  }
}

- (void)hostDidSuspend {
  if (self.hostStarted) snesrecomp_ios_host_set_active(&_host, 0);
}
- (void)hostWillResume {
  if (self.hostStarted) snesrecomp_ios_host_set_active(&_host, 1);
}

- (void)setStatus:(NSString *)text {
  self.statusLabel.hidden = NO;
  self.statusLabel.text = text;
  self.openRomButton.hidden = NO;
}

- (void)dealloc {
  [self.displayLink invalidate];
  if (self.hostStarted) snesrecomp_ios_host_stop(&_host);
  smw_ios_metal_renderer_shutdown();
  if (self.romBytes) free(self.romBytes);
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}
@end
