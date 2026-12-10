#import "SMWAudioOutput.h"

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <math.h>
#import <limits.h>
#import <string.h>
#import "common_rtl.h"

static OSStatus SMWAudioRender(void *context,
                               AudioUnitRenderActionFlags *actionFlags,
                               const AudioTimeStamp *timestamp,
                               UInt32 busNumber,
                               UInt32 frameCount,
                               AudioBufferList *ioData) {
    (void)context;
    (void)actionFlags;
    (void)timestamp;
    (void)busNumber;
    if (!ioData || ioData->mNumberBuffers != 1 ||
        !ioData->mBuffers[0].mData || frameCount > INT_MAX) {
        return kAudio_ParamError;
    }
    AudioBuffer *buffer = &ioData->mBuffers[0];
    const UInt32 requiredBytes = frameCount * 2u * (UInt32)sizeof(int16_t);
    if (buffer->mDataByteSize < requiredBytes) {
        memset(buffer->mData, 0, buffer->mDataByteSize);
        return kAudio_ParamError;
    }
    RtlRenderAudio((int16_t *)buffer->mData, (int)frameCount, 2);
    buffer->mDataByteSize = requiredBytes;
    return noErr;
}

@interface SMWAudioOutput ()
@property(nonatomic) AudioUnit outputUnit;
@property(nonatomic) BOOL running;
@end

@implementation SMWAudioOutput

- (instancetype)init {
    self = [super init];
    if (self) {
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(handleAudioInterruption:)
            name:AVAudioSessionInterruptionNotification
            object:AVAudioSession.sharedInstance];
    }
    return self;
}

- (void)handleAudioInterruption:(NSNotification *)notification {
    NSNumber *typeValue = notification.userInfo[AVAudioSessionInterruptionTypeKey];
    if (typeValue.unsignedIntegerValue == AVAudioSessionInterruptionTypeBegan) {
        [self stop];
        return;
    }
    NSNumber *optionsValue = notification.userInfo[AVAudioSessionInterruptionOptionKey];
    if (typeValue.unsignedIntegerValue == AVAudioSessionInterruptionTypeEnded &&
        (optionsValue.unsignedIntegerValue & AVAudioSessionInterruptionOptionShouldResume)) {
        NSError *resumeError = nil;
        if (![self start:&resumeError])
            NSLog(@"[SMW iOS] Audio interruption resume failed: %@", resumeError);
    }
}

- (BOOL)start:(NSError **)error {
    if (self.running) return YES;

    AVAudioSession *session = AVAudioSession.sharedInstance;
    NSError *sessionError = nil;
    if (![session setCategory:AVAudioSessionCategoryPlayback
                         mode:AVAudioSessionModeDefault
                      options:AVAudioSessionCategoryOptionMixWithOthers
                        error:&sessionError] ||
        ![session setPreferredSampleRate:48000.0 error:&sessionError] ||
        ![session setActive:YES error:&sessionError]) {
        if (error) *error = sessionError;
        return NO;
    }

    AudioComponentDescription description = {
        .componentType = kAudioUnitType_Output,
        .componentSubType = kAudioUnitSubType_RemoteIO,
        .componentManufacturer = kAudioUnitManufacturer_Apple,
        .componentFlags = 0,
        .componentFlagsMask = 0
    };
    AudioComponent component = AudioComponentFindNext(NULL, &description);
    if (!component) {
        if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain
            code: kAudioUnitErr_ComponentNotFound userInfo:nil];
        return NO;
    }

    OSStatus status = AudioComponentInstanceNew(component, &_outputUnit);
    if (status != noErr) {
        if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil];
        return NO;
    }

    const double rate = session.sampleRate > 0.0 ? session.sampleRate : 48000.0;
    AudioStreamBasicDescription format = {
        .mSampleRate = rate,
        .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        .mBytesPerPacket = 4,
        .mFramesPerPacket = 1,
        .mBytesPerFrame = 4,
        .mChannelsPerFrame = 2,
        .mBitsPerChannel = 16,
        .mReserved = 0
    };
    AURenderCallbackStruct callback = {
        .inputProc = SMWAudioRender,
        .inputProcRefCon = NULL
    };
    status = AudioUnitSetProperty(_outputUnit, kAudioUnitProperty_StreamFormat,
        kAudioUnitScope_Input, 0, &format, sizeof(format));
    if (status == noErr) {
        status = AudioUnitSetProperty(_outputUnit, kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input, 0, &callback, sizeof(callback));
    }
    if (status == noErr) status = AudioUnitInitialize(_outputUnit);
    if (status == noErr) {
        RtlSetAudioOutputRate((int)llround(rate));
        status = AudioOutputUnitStart(_outputUnit);
    }
    if (status != noErr) {
        AudioUnitUninitialize(_outputUnit);
        AudioComponentInstanceDispose(_outputUnit);
        _outputUnit = NULL;
        if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil];
        return NO;
    }
    self.running = YES;
    return YES;
}

- (void)stop {
    if (!_outputUnit) return;
    if (self.running) AudioOutputUnitStop(_outputUnit);
    AudioUnitUninitialize(_outputUnit);
    AudioComponentInstanceDispose(_outputUnit);
    _outputUnit = NULL;
    self.running = NO;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stop];
}

@end
