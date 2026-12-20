#include "YellowLayer.hpp"
#import <AVFoundation/AVFoundation.h>
#import <CoreAudioKit/CoreAudioKit.h>
#include <array>
#include <atomic>
#include <cstddef>
#include <cstring>
#include "Beat4KickControls.hpp"
#include "DuckRender.hpp"

namespace {
struct StereoBuffers {
    UInt32 count;
    AudioBuffer channels[2];
    AudioBufferList *list() { return reinterpret_cast<AudioBufferList *>(this); }
};
static_assert(offsetof(StereoBuffers, channels) == offsetof(AudioBufferList, mBuffers));
float clampDepth(float value) {
    return std::isfinite(value) ? std::clamp(value, 0.f, 1.f) : 0.f;
}
bool stereoFloat(AVAudioFormat *format) {
    return format.channelCount == 2 && format.commonFormat == AVAudioPCMFormatFloat32 &&
        !format.isInterleaved && format.sampleRate > 0;
}
}

@interface DuckAudioUnit : AUAudioUnit
- (float)takeReduction;
- (float)takeKickPeak;
- (float)depth;
@end

@implementation DuckAudioUnit {
    AUAudioUnitBusArray *_inputs, *_outputs;
    AUAudioUnitBus *_mix, *_kick, *_output;
    NSArray<AVAudioPCMBuffer *> *_scratch;
    AUHostTransportStateBlock _transport;
    AUParameterTree *_parameters;
    beat4::YellowLayer _layer;
    std::atomic<float> _depth, _reduction, _kickPeak;
    duck::Render _render;
}

- (instancetype)initWithComponentDescription:(AudioComponentDescription)desc
    options:(AudioComponentInstantiationOptions)options error:(NSError **)error {
    self = [super initWithComponentDescription:desc options:options error:error];
    if (!self) return nil;
    _depth.store(0);
    _reduction.store(0);
    _kickPeak.store(0);
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2];
    _mix = [[AUAudioUnitBus alloc] initWithFormat:format error:error];
    if (!_mix) return nil;
    _kick = [[AUAudioUnitBus alloc] initWithFormat:format error:error];
    if (!_kick) return nil;
    AUAudioUnitBus *aux1 = [[AUAudioUnitBus alloc] initWithFormat:format error:error];
    if (!aux1) return nil;
    AUAudioUnitBus *aux2 = [[AUAudioUnitBus alloc] initWithFormat:format error:error];
    if (!aux2) return nil;
    aux1.name = @"Aux 1";
    aux2.name = @"Aux 2";
    _output = [[AUAudioUnitBus alloc] initWithFormat:format error:error];
    if (!_output) return nil;
    _mix.name = @"Mix";
    _kick.name = @"Kick";
    _output.name = @"DUCK";
    _inputs = [[AUAudioUnitBusArray alloc] initWithAudioUnit:self busType:AUAudioUnitBusTypeInput busses:@[_mix, _kick, aux1, aux2]];
    _outputs = [[AUAudioUnitBusArray alloc] initWithAudioUnit:self busType:AUAudioUnitBusTypeOutput busses:@[_output]];
    self.maximumFramesToRender = 4096;
    AUParameter *depth = [AUParameterTree createParameterWithIdentifier:@"depth"
        name:@"Depth" address:0 min:0 max:1 unit:kAudioUnitParameterUnit_LinearGain unitName:nil
        flags:kAudioUnitParameterFlag_IsReadable | kAudioUnitParameterFlag_IsWritable
        valueStrings:nil dependentParameters:nil];
    _parameters = [AUParameterTree createTreeWithChildren:@[depth]];
    __weak DuckAudioUnit *weakUnit = self;
    _parameters.implementorValueObserver = ^(AUParameter *parameter, AUValue value) {
        (void)parameter;
        DuckAudioUnit *unit = weakUnit;
        if (unit) unit->_depth.store(clampDepth(value), std::memory_order_relaxed);
    };
    _parameters.implementorValueProvider = ^AUValue(AUParameter *parameter) {
        (void)parameter;
        DuckAudioUnit *unit = weakUnit;
        return unit ? unit->_depth.load(std::memory_order_relaxed) : 0;
    };
    return self;
}

- (float)takeReduction { return _reduction.exchange(0, std::memory_order_relaxed); }
- (float)takeKickPeak { return _kickPeak.exchange(0, std::memory_order_relaxed); }
- (float)depth { return _depth.load(std::memory_order_relaxed); }
- (AUAudioUnitBusArray *)inputBusses { return _inputs; }
- (AUAudioUnitBusArray *)outputBusses { return _outputs; }
- (AUParameterTree *)parameterTree { return _parameters; }
- (NSInteger)virtualMIDICableCount { return 1; }
- (NSString *)audioUnitShortName { return @"DUCK"; }
- (BOOL)shouldChangeToFormat:(AVAudioFormat *)format forBus:(AUAudioUnitBus *)bus {
    (void)bus;
    return stereoFloat(format);
}

- (BOOL)allocateRenderResourcesAndReturnError:(NSError **)error {
    for (NSUInteger i = 0; i < _inputs.count; ++i) {
        AUAudioUnitBus *input = [_inputs objectAtIndexedSubscript:i];
        if (!stereoFloat(_output.format) || ((i == 0 || input.enabled) && ![input.format isEqual:_output.format])) {
            if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:kAudioUnitErr_FormatNotSupported userInfo:nil];
            return NO;
        }
    }
    if (![super allocateRenderResourcesAndReturnError:error]) return NO;
    _layer = {};
    NSMutableArray<AVAudioPCMBuffer *> *scratch = [NSMutableArray new];
    for (NSUInteger i = 0; i < _inputs.count; ++i) {
        AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_output.format frameCapacity:self.maximumFramesToRender];
        if (!buffer) {
            [self deallocateRenderResources];
            if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:kAudioUnitErr_FailedInitialization userInfo:nil];
            return NO;
        }
        [scratch addObject:buffer];
    }
    _scratch = [scratch copy];
    _transport = [self.transportStateBlock copy];
    _render.prepare(_output.format.sampleRate);
    _render.reset();
    return YES;
}

- (void)deallocateRenderResources {
    [super deallocateRenderResources];
    _scratch = nil;
    _transport = nil;
    _render.reset();
}

- (void)reset {
    [super reset];
    _render.reset();
}

- (NSDictionary *)fullState {
    NSMutableDictionary *state = [[super fullState] mutableCopy] ?: [NSMutableDictionary new];
    state[@"DUCKDepth"] = @(_depth.load(std::memory_order_relaxed));
    return state;
}

- (void)setFullState:(NSDictionary *)state {
    [super setFullState:state];
    NSNumber *depth = state[@"DUCKDepth"];
    if ([depth isKindOfClass:NSNumber.class]) _depth.store(clampDepth(depth.floatValue), std::memory_order_relaxed);
}

- (AUInternalRenderBlock)internalRenderBlock {
    __unsafe_unretained DuckAudioUnit *unit = self;
    return ^AUAudioUnitStatus(AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time,
        AVAudioFrameCount frames, NSInteger bus, AudioBufferList *out,
        const AURenderEvent *events, AURenderPullInputBlock pull) {
        if (bus != 0) return kAudioUnitErr_InvalidElement;
        NSArray<AVAudioPCMBuffer *> *scratch = unit->_scratch;
        if (!pull || !scratch) return kAudioUnitErr_Uninitialized;
        if (frames > scratch[0].frameCapacity) return kAudioUnitErr_TooManyFramesToProcess;
        if (!out || out->mNumberBuffers != 2) return kAudioUnitErr_FormatNotSupported;
        constexpr unsigned busCount = 4;
        const auto bytes = frames * sizeof(float);
        const float *signals[busCount][2]{};
        bool hasSignal = false;
        for (unsigned input = 0; input < busCount; ++input) {
            AUAudioUnitBus *inputBus = [unit->_inputs objectAtIndexedSubscript:input];
            if (input != 0 && !inputBus.enabled) continue;
            AVAudioPCMBuffer *buffer = scratch[input];
            buffer.frameLength = frames;
            const auto *owned = buffer.audioBufferList;
            StereoBuffers io{2, {owned->mBuffers[0], owned->mBuffers[1]}};
            AudioUnitRenderActionFlags inputFlags = 0;
            const auto status = pull(&inputFlags, time, frames, input, io.list());
            if (status != noErr) {
                if (input != 0 && status == kAudioUnitErr_NoConnection) continue;
                return status;
            }
            if (inputFlags & kAudioUnitRenderAction_OutputIsSilence) continue;
            if (io.count != 2) return kAudioUnitErr_FormatNotSupported;
            for (unsigned channel = 0; channel < 2; ++channel) {
                if (!io.channels[channel].mData || io.channels[channel].mDataByteSize < bytes)
                    return kAudioUnitErr_InvalidPropertyValue;
                void *destination = owned->mBuffers[channel].mData;
                if (destination != io.channels[channel].mData)
                    std::memmove(destination, io.channels[channel].mData, bytes);
                signals[input][channel] = static_cast<const float *>(destination);
            }
            hasSignal = true;
        }
        for (unsigned channel = 0; channel < 2; ++channel) {
            auto &dst = out->mBuffers[channel];
            if (dst.mData && dst.mDataByteSize < bytes) return kAudioUnitErr_InvalidPropertyValue;
            if (!dst.mData) dst.mData = scratch[0].audioBufferList->mBuffers[channel].mData;
            dst.mDataByteSize = static_cast<UInt32>(bytes);
        }
        const auto transport = unit->_transport;
        AUHostTransportStateFlags state = (AUHostTransportStateFlags)0;
        const bool stopped = transport && transport(&state, nullptr, nullptr, nullptr) &&
            !(state & AUHostTransportStateMoving);
        if (stopped || !unit->_kick.enabled) unit->_render.reset();
        float depth = unit->_depth.load(std::memory_order_relaxed);
        const bool validTime = time && (time->mFlags & kAudioTimeStampSampleTimeValid) &&
            std::isfinite(time->mSampleTime) && std::abs(time->mSampleTime) < 9e15;
        const auto *event = events;
        auto sample = [&](unsigned input, unsigned channel, AVAudioFrameCount frame) {
            const float *data = signals[input][channel];
            return data ? data[frame] : 0.f;
        };
        auto *left = static_cast<float *>(out->mBuffers[0].mData);
        auto *right = static_cast<float *>(out->mBuffers[1].mData);
        float reduction = 0, kickPeak = 0;
        for (AVAudioFrameCount i = 0; i < frames; ++i) {
            while (event && (!validTime || event->head.eventSampleTime <= time->mSampleTime + i)) {
                const auto &head = event->head;
                if (head.eventType == AURenderEventMIDI && event->MIDI.length == 3) {
                    const auto *data = event->MIDI.data;
                    unit->_layer.receive(data[0],data[1],data[2]);
                    const auto control = beat4::kickControl(data[0], data[1], data[2]);
                    if (unit->_layer.enabled() && control.target == beat4::KickControlTarget::Sidechain) {
                        depth = control.apply(depth);
                        unit->_depth.store(depth, std::memory_order_relaxed);
                    }
                } else if ((head.eventType == AURenderEventParameter || head.eventType == AURenderEventParameterRamp)
                           && event->parameter.parameterAddress == 0) {
                    depth = clampDepth(event->parameter.value);
                    unit->_depth.store(depth, std::memory_order_relaxed);
                }
                event = head.next;
            }
            const float a = sample(0,0,i) + sample(2,0,i) + sample(3,0,i);
            const float b = sample(0,1,i) + sample(2,1,i) + sample(3,1,i);
            const float k1 = sample(1,0,i), k2 = sample(1,1,i);
            const auto result = stopped ? duck::Stereo{a+k1,b+k2} : unit->_render.frame(a,b,k1,k2,depth);
            reduction = std::max(reduction, result.reduction);
            kickPeak = std::max({kickPeak, std::abs(k1), std::abs(k2)});
            left[i] = result.left;
            right[i] = result.right;
        }
        auto publishPeak = [](std::atomic<float>& meter, float value) {
            float previous = meter.load(std::memory_order_relaxed);
            while (value > previous && !meter.compare_exchange_weak(previous, value, std::memory_order_relaxed)) {}
        };
        publishPeak(unit->_reduction, reduction);
        publishPeak(unit->_kickPeak, kickPeak);
        if (flags) {
            if (!hasSignal) *flags |= kAudioUnitRenderAction_OutputIsSilence;
            else *flags &= ~kAudioUnitRenderAction_OutputIsSilence;
        }
        return noErr;
    };
}
@end

@interface DuckHistoryView : UIView
- (void)pushDecibels:(float)decibels;
@end

@implementation DuckHistoryView {
    std::array<float,120> _history;
    NSUInteger _next;
}

- (void)pushDecibels:(float)decibels {
    _history[_next] = decibels;
    _next = (_next + 1) % _history.size();
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    const CGRect plot = CGRectMake(44, 12, MAX(1,self.bounds.size.width-54), MAX(1,self.bounds.size.height-24));
    NSDictionary *style = @{NSFontAttributeName:[UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightMedium],
                             NSForegroundColorAttributeName:UIColor.secondaryLabelColor};
    for (int mark=0; mark<=12; mark+=6) {
        const CGFloat y=CGRectGetMinY(plot)+CGRectGetHeight(plot)*mark/12.;
        NSString *label=mark==0 ? @"0 dB" : [NSString stringWithFormat:@"−%d",mark];
        [label drawAtPoint:CGPointMake(5,y-6) withAttributes:style];
        UIBezierPath *grid=[UIBezierPath bezierPath];
        [grid moveToPoint:CGPointMake(CGRectGetMinX(plot),y)];
        [grid addLineToPoint:CGPointMake(CGRectGetMaxX(plot),y)];
        [UIColor.separatorColor setStroke];
        [grid stroke];
    }
    UIBezierPath *curve=[UIBezierPath bezierPath];
    for (NSUInteger i=0;i<_history.size();++i) {
        const float db=_history[(_next+i)%_history.size()];
        const CGPoint point=CGPointMake(CGRectGetMinX(plot)+CGRectGetWidth(plot)*i/(_history.size()-1),
            CGRectGetMinY(plot)+CGRectGetHeight(plot)*std::clamp(-db/12.f,0.f,1.f));
        if(i==0)[curve moveToPoint:point]; else [curve addLineToPoint:point];
    }
    [UIColor.systemOrangeColor setStroke];
    curve.lineWidth=2;
    [curve stroke];
}
@end

@interface DuckViewController : AUViewController <AUAudioUnitFactory>
@end

@implementation DuckViewController {
    DuckAudioUnit *_unit;
    DuckHistoryView *_history;
    UILabel *_depthLabel, *_mixLabel, *_kickLabel;
    NSTimer *_meterTimer;
}

- (AUAudioUnit *)createAudioUnitWithComponentDescription:(AudioComponentDescription)desc error:(NSError **)error {
    _unit = [[DuckAudioUnit alloc] initWithComponentDescription:desc options:0 error:error];
    return _unit;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.preferredContentSize = CGSizeMake(360,200);
    NSString *version = [[NSBundle bundleForClass:DuckViewController.class] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    UILabel *title = [UILabel new];
    title.font = [UIFont boldSystemFontOfSize:18];
    title.text = [NSString stringWithFormat:@"DUCK  %@",version ?: @""];
    _depthLabel = [UILabel new];
    _mixLabel = [UILabel new];
    _kickLabel = [UILabel new];
    for (UILabel *label in @[_depthLabel,_mixLabel,_kickLabel])
        label.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium];
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[title,_depthLabel]];
    UIStackView *footer = [[UIStackView alloc] initWithArrangedSubviews:@[_kickLabel,_mixLabel]];
    header.distribution = footer.distribution = UIStackViewDistributionEqualSpacing;
    _history = [DuckHistoryView new];
    _history.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _history.layer.cornerRadius = 6;
    _history.isAccessibilityElement = YES;
    _history.accessibilityLabel = @"Historique de réduction du mix sur deux secondes";
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[header,_history,footer]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
        [stack.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10]
    ]];
    [self updateMeters];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [_meterTimer invalidate];
    __weak DuckViewController *weakSelf = self;
    _meterTimer = [NSTimer scheduledTimerWithTimeInterval:1./60 repeats:YES block:^(NSTimer *timer) {
        DuckViewController *owner = weakSelf;
        if (owner) [owner updateMeters]; else [timer invalidate];
    }];
}

- (void)viewDidDisappear:(BOOL)animated {
    [_meterTimer invalidate];
    _meterTimer = nil;
    [super viewDidDisappear:animated];
}

- (void)updateMeters {
    const float reduction = [_unit takeReduction];
    const float peak = [_unit takeKickPeak];
    const float db = 20 * std::log10(std::max(1.f-reduction,.001f));
    [_history pushDecibels:db];
    _depthLabel.text = [NSString stringWithFormat:@"ENC3  %.0f %%",[_unit depth]*100];
    _mixLabel.text = [NSString stringWithFormat:@"MIX  %.1f dB",db == 0 ? 0.f : db];
    _kickLabel.text = peak > .0001f ? @"KICK  ●" : @"KICK  ○";
    _kickLabel.textColor = peak > .0001f ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;
}
@end
