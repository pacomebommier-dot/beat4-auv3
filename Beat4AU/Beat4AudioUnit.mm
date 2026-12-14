#import "Beat4AudioUnit.h"
#import <AVFoundation/AVFoundation.h>
#import <mach/mach_time.h>
#include "Beat4Producer.hpp"
#import <atomic>
#import <cmath>
#import <memory>
#import <cstdint>
#import <cstring>
#import <array>
#import "Beat4Math.hpp"
#import "Beat4Transport.hpp"
#import "Beat4Songs.hpp"
#import "Beat4Program.hpp"
#import "Beat4PresetTimeline.hpp"
#import "Beat4PresetBridge.hpp"
#import "Beat4PresetSeed.hpp"
#import "Beat4OpeningCoordinator.hpp"
#include <cstdlib>
#import "Beat4Set.hpp"
#import "Beat4Journal.hpp"
#import "Beat4Incidents.hpp"
#import "Beat4LocalPresets.hpp"
#import "Beat4Store.h"
#import "Beat4Config.h"
#import "Beat4ValidatedConfig.hpp"
#include <mutex>
#import "Beat4Kick.hpp"
#import "Beat4SampleKick.hpp"
#import "Beat4KickControls.hpp"
#import "Beat4KickSidechain.hpp"
#include <vector>
#include <cstring>
#import "Beat4BeatGate.hpp"
#import "Beat4AudioGain.hpp"

namespace {
constexpr AUParameterAddress kLevel = 0;
constexpr AUParameterAddress kEnabled = 1;
constexpr AUParameterAddress kSidechain = 2;
struct KickFile {
    double rate = 0;
    std::vector<float> samples;
};

static std::shared_ptr<const KickFile> decodeKick(NSURL *url) {
    AVAudioFile *file=[[AVAudioFile alloc] initForReading:url commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:nullptr];
    if(!file || file.length<=0 || file.length>1000000 || file.processingFormat.channelCount<1 ||
       file.processingFormat.channelCount>2 || !(file.processingFormat.sampleRate>0))return {};
    AVAudioPCMBuffer *buffer=[[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat
        frameCapacity:static_cast<AVAudioFrameCount>(file.length)];
    if(!buffer || ![file readIntoBuffer:buffer error:nullptr] || buffer.frameLength==0 || !buffer.floatChannelData)return {};
    auto kick=std::make_shared<KickFile>();
    kick->rate=file.processingFormat.sampleRate;
    kick->samples.reserve(buffer.frameLength);
    for(AVAudioFrameCount i=0;i<buffer.frameLength;++i){
        float sample=buffer.floatChannelData[0][i];
        if(file.processingFormat.channelCount==2)sample=(sample+buffer.floatChannelData[1][i])*.5f;
        if(!std::isfinite(sample))return {};
        kick->samples.push_back(sample);
    }
    return kick;
}

struct KickSelection {
    std::mutex mutex;
    std::shared_ptr<const KickFile> selected, playing;
    std::vector<std::shared_ptr<const KickFile>> retired;
    int root=beat4::defaultKickRoot;
    double playingRatio=1;

    void set(std::shared_ptr<const KickFile> file) {
        if(selected && selected!=file)retired.push_back(selected);
        selected=std::move(file);
        retired.erase(std::remove_if(retired.begin(),retired.end(),
            [](const auto &old){return old.use_count()==1;}),retired.end());
    }
};
struct State {
    const uint64_t producer=mach_continuous_time();
    std::atomic<uint64_t> sequence{0}, tick{0}, callbacks{0}, revision{1};
    std::atomic<double> sampleRate{48000};
    std::atomic<int> localStop{0}, transportStatus{0};
    std::atomic<uint64_t> receivedStart{0},receivedStop{0},sentTransport{0};
    std::atomic<int> lastRealtime{-1},awaitingTransport{-1};
    std::atomic<uint64_t> invalidTimestamps{0};
    std::atomic<double> beat{0}, bpm{0}, samplePosition{0}, bufferSeconds{0.005};
    std::atomic<int> numerator{4}, denominator{4}, mode{0};
    std::atomic<bool> transportValid{false}, musicalValid{false}, moving{false}, transportChanged{false};
    std::atomic<int> currentPG{-1};
    std::atomic<bool> loadAcid{true};
    std::atomic<int> openingSavedPC{-1};
    beat4::PresetBridge presetBridge; // render queues, disk worker separate
    std::atomic<uint64_t> openingEpoch{0}; // published after worker binding
    beat4::OpeningCoordinator opening; // render owner only
    std::array<std::atomic<int>,128> notes;
    std::array<std::atomic<int>,128> koalaSettings{};
    int koalaSent=-1,koalaProgram=-2,koalaStepsSent=-1;
    double koalaSentAt=-1;
    int koalaAtomicPC=-2,koalaAtomicWord=-1;
    uint32_t koalaToken=0,koalaAtomicActivation=0;
    double koalaAtomicSentAt=-1;
    void loadKoala(int pc,NSDictionary *song) {
        const int note=song[@"sub"]?[song[@"sub"] intValue]:-1;
        const NSUInteger rack=[beat4::koalaRacks() indexOfObject:song[@"rack"]?:NSNull.null];
        const int octave=std::clamp([song[@"floor"] intValue],0,4);
        const int generation=((koalaSettings[pc].load()>>11)+1)&127;
        koalaSettings[pc].store(beat4::koalaSettingsWord(note,
            [song[@"scaleMode"] isEqual:@"maj"],rack==NSNotFound?0:static_cast<int>(rack),
            octave,generation));
    }
    std::array<std::atomic<double>,128> tempos;
    std::atomic<float> kickLevel{0.60f}, sidechainDepth{0.f};
    std::array<double,2> kickResetFlashUntil{};
    std::array<bool,2> kickResetLED{};
    std::atomic<bool> kickEnabled{false}; // OFF at first boot: no surprising audio.
    std::array<std::atomic<int>,128> queues, cycleSteps, rampBars;
    std::array<std::atomic<uint32_t>,128> relaySettings{};
    beat4::RelayClock relayClock;beat4::RelayDelivery relayDelivery;
    std::atomic<uint64_t> relaySent{0},relayTransitions{0},relayFailures{0},relayCanceled{0},relayDropped{0};std::atomic<int> relayStatus{0};
    uint32_t relayLastSettings=~uint32_t(0);bool relayLastMoving=false,relayLastValid=false;double relayLastBeat=-1e20,relayLastOrigin=-1e20;
    std::array<std::atomic<int>,64> draftRamps{};
    std::array<std::atomic<int>,64> xoneRampSettings{};
    int xoneRampShown=-1;
    int xoneRampDraft(int pc,int draft) const noexcept {
        return pc<0?0:beat4::xoneRampActivation(pc,xoneRampSettings[pc].load(),draft);
    }
    void updateXoneRampSettings(int pc,NSDictionary *song) noexcept {
        const int bars=std::clamp(beat4::songRampBars(song),-1,20);
        // Zero is reserved for an unnamed song.
        xoneRampSettings[pc].store(beat4::namedSong(song)
            ? (bars<0?64:((bars+1)<<1)|int(beat4::songRampEnabled(song))) : 0);
    }
    std::atomic<int> draftSteps{16}, localPC{-1}, selectedPC{-1}, transportRequest{-1};
    std::atomic<bool> uncertain{false},estimated{false};
    beat4::TransportPulse transportPulse;
    beat4::Journal journal;
    std::array<std::atomic<uint8_t>, 64> localPresets{};
    beat4::IncidentHistory incidentTrace;
    beat4::IncidentAlerts incidentAlerts;
    std::atomic<double> incidentClock{0};
    std::atomic<int> incidentSession{0};
    int incidentMode=0;
    beat4::SetEngine set;
    beat4::ProgramEngine& engine=set.program; // render thread only
    struct Command {int kind=0,index=0,value=0;std::array<int,beat4::kSetCount> slots{};uint64_t serial=0;};
    std::mutex producerMutex; // Never acquired by the render thread.
    std::atomic<uint64_t> appliedConfiguration{0};
    std::array<Command,256> commands{};
    std::atomic<unsigned> readCommand{0},writeCommand{0};
    std::atomic<uint64_t> setPublished{0};
    std::atomic<int> setActive{-1},setQueued{-1},setReached{-1},setCursor{-1};
    beat4::PressRelease xone;
    beat4::XoneSetGesture xoneSet;
    int xoneRedShown=-2;
    int presetActiveSent=-2, presetQueuedSent=-2;
    double presetStateSentAt=-1;
    beat4::PresetTimeline presetTimeline;
    std::array<std::uint8_t,28> presetFrameSent{};
    uint32_t presetFrameSequence=0, presetActivation=0;
    double presetFrameSentAt=-1;
    bool presetRelayExpected=false;
    int presetProgressSent=-2;
    double presetProgressSentAt=-1;
    double gestureClock=0;
    beat4::KickSidechain kickSidechain;
    int duckSent=-1;
    double duckSentAt=-1;
    bool enqueue(int kind,int index=0,int value=0) noexcept {
        std::lock_guard<std::mutex> guard(producerMutex);
        const unsigned w=writeCommand.load(),next=(w+1)%commands.size();
        if(next==readCommand.load(std::memory_order_acquire))return false;
        commands[w]={kind,index,value};writeCommand.store(next,std::memory_order_release);return true;
    }
    bool enqueueConfiguration(const std::array<int,beat4::kSetCount>& slots,bool on,int cursor,bool restart,uint64_t serial) noexcept {
        std::lock_guard<std::mutex> guard(producerMutex);
        const unsigned w=writeCommand.load(),next=(w+1)%commands.size();
        if(next==readCommand.load(std::memory_order_acquire))return false;
        Command command;command.kind=6;command.slots=slots;command.index=cursor;
        command.value=(on?1:0)|(restart?2:0);command.serial=serial;
        commands[w]=command;writeCommand.store(next,std::memory_order_release);return true;
    }
    uint64_t packedSet() const noexcept {
        uint64_t bits=0;
        for(int i=beat4::kSetCount-1;i>=0;--i)bits=bits*65+uint64_t(set.slots[i]+1);
        return bits|(uint64_t(set.on)<<61)|(uint64_t(set.restartTerminal)<<62);
    }
    beat4::ProgramMemory memories;
    double lastTempoSent=0;
    std::atomic<bool> midiOutputConfigured{false};
    State() {for(auto& status:localPresets)status.store(0);for(int i=0;i<128;++i){notes[i].store(-1);koalaSettings[i].store(beat4::koalaSettingsWord(-1,false,0,0,0));tempos[i].store(0);queues[i].store(0);cycleSteps[i].store(16);rampBars[i].store(-1);relaySettings[i].store(0);}}
};
// Stable, realtime-readable callback slots. Host callbacks are installed during
// allocateRenderResources, which can occur after internalRenderBlock is queried.
struct HostHooks {
    std::atomic<void *> transport{nullptr};
    std::atomic<void *> musical{nullptr};
    std::atomic<void *> midiOut{nullptr};
};
struct Snapshot {
    uint64_t tick, callbacks;
    double beat, bpm, samplePosition, bufferSeconds;
    int numerator, denominator, mode, pg, selected;
    bool uncertain,estimated;
    bool transportValid, musicalValid, moving, transportChanged;
    int cycleSteps;
};
Snapshot load(const State& s) noexcept {
    Snapshot result{};
    for(;;){
        const auto a=s.sequence.load(std::memory_order_acquire);
        if(a&1) continue;
        result={s.tick.load(std::memory_order_relaxed), s.callbacks.load(std::memory_order_relaxed),
                s.beat.load(std::memory_order_relaxed), s.bpm.load(std::memory_order_relaxed),
                s.samplePosition.load(std::memory_order_relaxed), s.bufferSeconds.load(std::memory_order_relaxed),
                s.numerator.load(std::memory_order_relaxed), s.denominator.load(std::memory_order_relaxed),
                s.mode.load(std::memory_order_relaxed), s.currentPG.load(),s.selectedPC.load(),s.uncertain.load(),s.estimated.load(), s.transportValid.load(std::memory_order_relaxed),
                s.musicalValid.load(std::memory_order_relaxed), s.moving.load(std::memory_order_relaxed),
                s.transportChanged.load(std::memory_order_relaxed),s.draftSteps.load(std::memory_order_relaxed)};
        const auto b=s.sequence.load(std::memory_order_acquire);
        if(a==b && !(b&1)) break;
    }
    return result;
}
}
@interface Beat4AudioUnit () {
    AUAudioUnitBus *_output;
    AUAudioUnitBusArray *_outputs;
    AUAudioUnitBusArray *_inputs;
    AUParameterTree *_params;
    AUParameter *_levelParameter;
    AUParameter *_enabledParameter;
    std::shared_ptr<State> _state;
    std::shared_ptr<HostHooks> _hostHooks;
    std::shared_ptr<beat4::HostMemory> _hostMemory;
    std::shared_ptr<beat4::KickVoice> _kickVoice;
    std::shared_ptr<beat4::SampleKick> _sampleKick;
    std::shared_ptr<beat4::KickRamp> _kickRamp;
    std::shared_ptr<KickSelection> _kickSelection;
    std::shared_ptr<const KickFile> _defaultKick;
    NSData *_importedKickData;
    std::shared_ptr<beat4::BeatGate> _beatGate;
    std::shared_ptr<beat4::AudioGain> _audioGain;
    NSMutableArray *_hostCallbackKeepalive;
    AUHostTransportStateBlock _cachedTransport;
    AUHostMusicalContextBlock _cachedMusical;
    AUMIDIOutputEventBlock _cachedMIDIOutput;
    dispatch_source_t _setPersistenceTimer;
    dispatch_source_t _presetPersistenceTimer;
    NSString *_presetLineageID;
    uint64_t _lastPersistedSet;
    int _lastPersistedReached,_lastPersistedCursor;
    NSString *_floorSessionID;
    NSMutableDictionary<NSString*,NSDictionary*> *_songCache; // Protected by @synchronized(self), never used in render.
    NSDictionary *_pendingImportedSet;
    uint64_t _setImportSerial;
}
- (void)refreshHostCallbacks:(BOOL)replace;
- (void)servicePresetBridge;
- (void)bindPresetBridge:(id)identifier seed:(id)seed;
- (BOOL)installKickData:(NSData *)data;
@end

@implementation Beat4AudioUnit
- (instancetype)initWithComponentDescription:(AudioComponentDescription)desc
                                  options:(AudioComponentInstantiationOptions)options
                                    error:(NSError * _Nullable __autoreleasing *)outError {
    self=[super initWithComponentDescription:desc options:options error:outError];
    if(!self)return nil;
    _state=std::make_shared<State>();
    _hostHooks=std::make_shared<HostHooks>();
    _hostMemory=std::make_shared<beat4::HostMemory>();
    _kickVoice=std::make_shared<beat4::KickVoice>();
    _sampleKick=std::make_shared<beat4::SampleKick>();
    _kickRamp=std::make_shared<beat4::KickRamp>();
    _kickSelection=std::make_shared<KickSelection>();
    NSURL *kickURL=[[NSBundle bundleForClass:[Beat4AudioUnit class]] URLForResource:@"KickDefault" withExtension:@"wav"];
    if(kickURL)_defaultKick=decodeKick(kickURL);
    _kickSelection->selected=_kickSelection->playing=_defaultKick;
    _beatGate=std::make_shared<beat4::BeatGate>();
    _audioGain=std::make_shared<beat4::AudioGain>();
    _hostCallbackKeepalive=[NSMutableArray new];
    AVAudioFormat* format=[[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2];
    _output=[[AUAudioUnitBus alloc]initWithFormat:format error:outError];
    if(!_output)return nil;
    _outputs=[[AUAudioUnitBusArray alloc]initWithAudioUnit:self busType:AUAudioUnitBusTypeOutput busses:@[_output]];
    _inputs=[[AUAudioUnitBusArray alloc]initWithAudioUnit:self busType:AUAudioUnitBusTypeInput busses:@[]];
    self.maximumFramesToRender=4096;
    _levelParameter=[AUParameterTree createParameterWithIdentifier:@"kickLevel" name:@"Kick Level"
        address:kLevel min:0 max:1 unit:kAudioUnitParameterUnit_LinearGain unitName:nil
        flags:kAudioUnitParameterFlag_IsReadable|kAudioUnitParameterFlag_IsWritable
        valueStrings:nil dependentParameters:nil];
    _enabledParameter=[AUParameterTree createParameterWithIdentifier:@"kickEnabled" name:@"Kick ON/OFF"
        address:kEnabled min:0 max:1 unit:kAudioUnitParameterUnit_Boolean unitName:nil
        flags:kAudioUnitParameterFlag_IsReadable|kAudioUnitParameterFlag_IsWritable
        valueStrings:nil dependentParameters:nil];
    AUParameter *sidechain=[AUParameterTree createParameterWithIdentifier:@"sidechainDepth" name:@"Sidechain Depth"
        address:kSidechain min:0 max:1 unit:kAudioUnitParameterUnit_LinearGain unitName:nil
        flags:kAudioUnitParameterFlag_IsReadable|kAudioUnitParameterFlag_IsWritable
        valueStrings:nil dependentParameters:nil];
    _params=[AUParameterTree createTreeWithChildren:@[_levelParameter,_enabledParameter,sidechain]];
    std::shared_ptr<State> s=_state;
    _params.implementorValueObserver=^(AUParameter *parameter,AUValue value){
        if(parameter.address==kLevel){s->kickLevel.store(std::fmax(0.f,std::fmin(1.f,value)));s->revision.fetch_add(1);}
        else if(parameter.address==kSidechain){s->sidechainDepth.store(std::fmax(0.f,std::fmin(1.f,value)));s->revision.fetch_add(1);}
        else if(parameter.address==kEnabled){s->kickEnabled.store(value>=.5f);s->revision.fetch_add(1);}
    };
    _params.implementorValueProvider=^AUValue(AUParameter *parameter){
        if(parameter.address==kSidechain)return s->sidechainDepth.load();
        return parameter.address==kLevel?s->kickLevel.load():(s->kickEnabled.load()?1.f:0.f);
    };
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    NSData *validatedData=[NSData dataWithBytes:beat4::kValidatedConfig length:sizeof(beat4::kValidatedConfig)-1];
    NSDictionary *validated=beat4::parseConfigurationData(validatedData,nil);
    _songCache=beat4::loadSongStore(NSUserDefaults.standardUserDefaults);
    if(![defaults dictionaryForKey:@"beat4.songs.v2"]&&![defaults dictionaryForKey:@"beat4.songs.v1"])
        _songCache=beat4::mergeSongPatches(@{},validated[@"songs"]);
    s->draftSteps.store(16);
    [_songCache enumerateKeysAndObjectsUsingBlock:^(NSString *key,NSDictionary *entry,BOOL *stop){
        (void)stop;const int pc=key.intValue;
        s->tempos[pc].store([entry[@"bpm"] doubleValue]);
        s->notes[pc].store([entry[@"sub"] intValue]);
        s->loadKoala(pc,entry);
        s->queues[pc].store([entry[@"queue"] intValue]);
        s->cycleSteps[pc].store([entry[@"steps"] intValue]==32?32:16);
        s->rampBars[pc].store(beat4::songTempoRamp(entry));
        s->updateXoneRampSettings(pc,entry);
        s->relaySettings[pc].store(beat4::packRelaySettings(beat4::songRelaySettings(entry)));
    }];
    NSDictionary *savedSet=[NSUserDefaults.standardUserDefaults dictionaryForKey:@"beat4.set.v1"] ?: validated[@"set"];
    NSArray *slots=savedSet[@"slots"];
    if([slots isKindOfClass:NSArray.class] && (slots.count==8 || slots.count==beat4::kSetCount)){
        for(int i=0;i<(int)slots.count;++i){const int pc=(int)beat4::storedNumber(slots[i],-1);s->set.assign(i,pc);}
    }
    const int cursor=(int)beat4::storedNumber(savedSet[@"cursor"],s->set.first());
    s->set.cursor=cursor>=-1&&cursor<beat4::kSetCount?cursor:s->set.first();
    s->set.on=s->set.first()>=0&&[savedSet[@"on"] boolValue];
    s->set.restartTerminal=s->set.first()>=0&&[savedSet[@"restart"] boolValue];
    s->setCursor.store(s->set.cursor);_lastPersistedCursor=s->set.cursor;
    s->setPublished.store(s->packedSet());_lastPersistedSet=s->packedSet();
    s->setReached.store(s->set.reachedPosition);_lastPersistedReached=s->set.reachedPosition;
    __weak Beat4AudioUnit *weakSelf=self;
    _setPersistenceTimer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
    dispatch_source_set_timer(_setPersistenceTimer,dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),250*NSEC_PER_MSEC,10*NSEC_PER_MSEC);
    dispatch_source_set_event_handler(_setPersistenceTimer,^{[weakSelf persistSetSnapshot];});
    dispatch_resume(_setPersistenceTimer);
    dispatch_queue_t presetQueue=dispatch_queue_create("beat4.preset.storage",DISPATCH_QUEUE_SERIAL);
    _presetPersistenceTimer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,presetQueue);
    dispatch_source_set_timer(_presetPersistenceTimer,dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_MSEC),20*NSEC_PER_MSEC,5*NSEC_PER_MSEC);
    dispatch_source_set_event_handler(_presetPersistenceTimer,^{[weakSelf servicePresetBridge];});
    dispatch_resume(_presetPersistenceTimer);
    return self;
}
- (void)dealloc {
    if(_setPersistenceTimer)dispatch_source_cancel(_setPersistenceTimer);
    if(_presetPersistenceTimer)dispatch_source_cancel(_presetPersistenceTimer);
}
- (void)servicePresetBridge {
    // All filesystem access is on the serial non-audio worker.
    @synchronized(self){if(_state)_state->presetBridge.service();}
}
- (void)bindPresetBridge:(id)identifier seed:(id)seed {
    // Called under the same lock as the worker. Never infer lineage from
    // filename, FLOOR session, or another instance's defaults.
    @synchronized(self){
        _presetLineageID=nil;
        beat4::PresetEpoch epoch{};
        arc4random_buf(epoch.data(),epoch.size());
        for(auto& byte:epoch)byte&=127;
        if(epoch==beat4::PresetEpoch{})epoch[0]=1;
        if([identifier isKindOfClass:NSString.class]&&[identifier length]>0&&[identifier length]<=64){
            NSCharacterSet *allowed=[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"];
            NSString *lineage=(NSString*)identifier;
            if([lineage rangeOfCharacterFromSet:allowed.invertedSet].location==NSNotFound){
                // Even if storage is temporarily unavailable, retain the
                // document's verified lineage; saving it must not erase ID.
                _presetLineageID=[lineage copy];
                NSURL *base=[[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
                NSURL *dir=[base URLByAppendingPathComponent:@"BEAT4Presets" isDirectory:YES];
                if(dir&&[NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nullptr]){
                    // An explicit complete migration seed is accepted only
                    // for a pristine lineage. Existing adopted data wins.
                    // This is the non-render fullState path, under the
                    // storage worker's lock.
                    beat4::PresetStore store(dir.fileSystemRepresentation,_presetLineageID.UTF8String);
                    if([seed isKindOfClass:NSData.class]){
                        NSData *data=(NSData*)seed;
                        (void)beat4::provisionPresetStore(store,static_cast<const uint8_t*>(data.bytes),data.length);
                    }
                    _state->presetBridge.bind(dir.fileSystemRepresentation,_presetLineageID.UTF8String,epoch);
                    _state->openingEpoch.store(beat4::packOpeningEpoch(epoch),std::memory_order_release);
                    return;
                }
            }
        }
        // Unmigrated legacy documents remain untouched. No implicit seed.
        _state->presetBridge.bind("","",epoch);
        _state->openingEpoch.store(beat4::packOpeningEpoch(epoch),std::memory_order_release);
    }
}
- (NSString*)floorSessionKey {
    return _floorSessionID.length?[@"beat4.session-floor." stringByAppendingString:_floorSessionID]:nil;
}
- (void)saveSessionFloor:(int)floor forKey:(NSString*)key {
    NSString *storeKey=[self floorSessionKey];if(!storeKey)return;
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    @synchronized(defaults){
        NSMutableDictionary *saved=[[defaults dictionaryForKey:storeKey] mutableCopy]?:[NSMutableDictionary new];
        saved[key]=@(floor);[defaults setObject:saved forKey:storeKey];
    }
}
- (void)persistFloorChanges {
    @synchronized(self){
        BOOL changed=NO;
        for(NSString *key in [_songCache allKeys]){
            const int pc=key.intValue;
            if(pc<0||pc>=64)continue;
            NSDictionary *song=_songCache[key];
            const int floor=((_state->koalaSettings[pc].load()>>8)&7);
            if([song[@"floor"] intValue]==floor)continue;
            NSMutableDictionary *updated=[song mutableCopy];updated[@"floor"]=@(floor);
            _songCache[key]=updated;[self saveSessionFloor:floor forKey:key];changed=YES;
        }
        if(changed)beat4::writeSongStore(NSUserDefaults.standardUserDefaults,[_songCache copy]);
    }
}
- (void)persistSetSnapshot {
    [self persistFloorChanges];
    const uint64_t bits=_state->setPublished.load();
    const int reached=_state->setReached.load();
    const int cursor=_state->setCursor.load();
    if(bits==_lastPersistedSet&&reached==_lastPersistedReached&&cursor==_lastPersistedCursor)return;
    NSDictionary *snapshot=[self setSnapshot];
    [NSUserDefaults.standardUserDefaults setObject:snapshot forKey:@"beat4.set.v1"];
    _lastPersistedSet=bits;_lastPersistedReached=reached;_lastPersistedCursor=cursor;
}
// Host installation is independent of editor visibility. Publish only off render.
- (void)setTransportStateBlock:(AUHostTransportStateBlock)block {
    [super setTransportStateBlock:block];[self refreshHostCallbacks:YES];
}
- (void)setMusicalContextBlock:(AUHostMusicalContextBlock)block {
    [super setMusicalContextBlock:block];[self refreshHostCallbacks:YES];
}
- (void)setMIDIOutputEventBlock:(AUMIDIOutputEventBlock)block {
    [super setMIDIOutputEventBlock:block];[self refreshHostCallbacks:YES];
}
- (AUParameterTree *)parameterTree {return _params;}
- (AUAudioUnitBusArray *)inputBusses {return _inputs;}
- (AUAudioUnitBusArray *)outputBusses {return _outputs;}
- (NSArray<NSString *> *)MIDIOutputNames {return @[@"AUM Control", @"Circuit Projects", @"RELAY Control", @"XONE LED", @"Preset Song State"];}
- (NSInteger)virtualMIDICableCount {return 2;}
- (BOOL)allocateRenderResourcesAndReturnError:(NSError * _Nullable __autoreleasing *)outError {
    if(![super allocateRenderResourcesAndReturnError:outError])return NO;
    _state->sampleRate.store(_output.format.sampleRate);
    _hostMemory->reset();_kickVoice->reset();_sampleKick->reset();_kickRamp->reset();_beatGate->reset();_audioGain->reset();
    // Preserve the observed project, but invalidate pending phase and ramp on reallocation.
    const int active=_state->engine.active;
    _state->engine=beat4::ProgramEngine{};_state->engine.active=active;
    _state->set.queuedPosition=-1;_state->set.origin=beat4::RequestOrigin::None;
    _state->xone.cancel();
    _state->xoneSet.cancel();
    _state->xoneRedShown=-2;
    _state->xoneRampShown=-1;
    _state->kickResetFlashUntil.fill(0);
    _state->kickSidechain.reset();
    _state->duckSent=-1;
    _state->duckSentAt=-1;
    _state->presetActiveSent=-2;
    _state->presetQueuedSent=-2;
    _state->presetStateSentAt=-1;
    _state->presetTimeline.reset();
    _state->presetFrameSent.fill(0);_state->presetFrameSentAt=-1;
    _state->presetRelayExpected=false;
    _state->relayDelivery.invalidate();
    _state->relayClock.start(active,0,false);
    _state->relayClock.wasMoving=false;_state->relayClock.haveBeat=false;
    _state->relayLastSettings=~uint32_t(0);
    _state->koalaAtomicPC=-2;_state->koalaAtomicSentAt=-1;
    _state->koalaSent=-1;_state->koalaProgram=-2;_state->koalaSentAt=-1;
    _state->presetProgressSent=-2;
    _state->presetProgressSentAt=-1;
    _state->transportPulse=beat4::TransportPulse{};_state->lastTempoSent=0;
    _state->callbacks.store(0);_state->tick.store(0);_state->selectedPC.store(-1);
    _state->uncertain.store(false);_state->localStop.store(0);
    [self refreshHostCallbacks:YES];
    return YES;
}
- (void)refreshHostCallbacks:(BOOL)replace {
    if(!self.renderResourcesAllocated)return;
    @synchronized(self){
        AUHostTransportStateBlock transport=_cachedTransport;
        AUHostMusicalContextBlock musical=_cachedMusical;
        AUMIDIOutputEventBlock midi=_cachedMIDIOutput;
        if(replace || !transport)transport=[self.transportStateBlock copy];
        if(replace || !musical)musical=[self.musicalContextBlock copy];
        if(replace || !midi)midi=[self.MIDIOutputEventBlock copy];
        if(transport && transport!=_cachedTransport)[_hostCallbackKeepalive addObject:transport];
        if(musical && musical!=_cachedMusical)[_hostCallbackKeepalive addObject:musical];
        if(midi && midi!=_cachedMIDIOutput)[_hostCallbackKeepalive addObject:midi];
        _cachedTransport=transport;_cachedMusical=musical;_cachedMIDIOutput=midi;
        _hostHooks->transport.store((__bridge void*)transport,std::memory_order_release);
        _hostHooks->musical.store((__bridge void*)musical,std::memory_order_release);
        _hostHooks->midiOut.store((__bridge void*)midi,std::memory_order_release);
        _state->midiOutputConfigured.store(midi!=nil);
    }
}
- (void)deallocateRenderResources {
    _hostHooks->transport.store(nullptr,std::memory_order_release);
    _hostHooks->musical.store(nullptr,std::memory_order_release);
    _hostHooks->midiOut.store(nullptr,std::memory_order_release);
    [super deallocateRenderResources];
    _cachedTransport=nil;_cachedMusical=nil;_cachedMIDIOutput=nil;
    [_hostCallbackKeepalive removeAllObjects];
    _state->midiOutputConfigured.store(false);_state->revision.fetch_add(1);
}
- (AUInternalRenderBlock)internalRenderBlock {
    const std::shared_ptr<State> shared=_state;
    const std::shared_ptr<beat4::HostMemory> memory=_hostMemory;
    const std::shared_ptr<beat4::KickVoice> voice=_kickVoice;
    const std::shared_ptr<beat4::BeatGate> gate=_beatGate;
    const std::shared_ptr<HostHooks> hooks=_hostHooks;
    const auto gain=_audioGain;
    const auto sampleKick=_sampleKick;
    const auto kickRamp=_kickRamp;
    const auto kickSelection=_kickSelection;
    return ^AUAudioUnitStatus(AudioUnitRenderActionFlags *actionFlags,
         const AudioTimeStamp *timestamp, AVAudioFrameCount frameCount, NSInteger outputBusNumber,
         AudioBufferList *outputData, const AURenderEvent *events, AURenderPullInputBlock pullInput) {
        (void)outputBusNumber;(void)pullInput;
        State *s=shared.get();
        const double sampleRate=s->sampleRate.load();
        // Resolve callbacks when rendering, not when the host first queries the
        // block. The backing blocks remain retained in the AU while allocated.
        const AUHostTransportStateBlock transport=(__bridge AUHostTransportStateBlock)hooks->transport.load(std::memory_order_acquire);
        const AUHostMusicalContextBlock musical=(__bridge AUHostMusicalContextBlock)hooks->musical.load(std::memory_order_acquire);
        const AUMIDIOutputEventBlock midiOut=(__bridge AUMIDIOutputEventBlock)hooks->midiOut.load(std::memory_order_acquire);
        const bool validTime=timestamp && (timestamp->mFlags & kAudioTimeStampSampleTimeValid) &&
            std::isfinite(timestamp->mSampleTime) && std::abs(timestamp->mSampleTime)<9e15;
        if(!validTime)s->invalidTimestamps.fetch_add(1);
        const auto sampleTime=validTime?static_cast<AUEventSampleTime>(timestamp->mSampleTime):AUEventSampleTimeImmediate;
        AUHostTransportStateFlags flags=(AUHostTransportStateFlags)0;
        double sample=0;
        const bool transportReturned=transport!=nil && transport(&flags,&sample,nullptr,nullptr);
        const bool transportOK=transportReturned && std::isfinite(sample);
        double tempo=0,beatsPerBar=4,beat=0,barStart=0;
        NSInteger denominator=4;
        const bool musicalReturned=musical!=nil && musical(&tempo,&beatsPerBar,&denominator,&beat,nullptr,&barStart);
        const bool musicalOK=musicalReturned && std::isfinite(tempo) && tempo>0 &&
            std::isfinite(beat) && std::abs(beat)<1e10 && std::isfinite(beatsPerBar) &&
            beatsPerBar>0 && beatsPerBar<=128 && denominator>0 && denominator<=128;
        const bool moving=transportOK && (flags & AUHostTransportStateMoving);
        s->transportPulse.observe(transportOK,moving);
        const bool changed=transportOK && (flags & AUHostTransportStateChanged);
        const auto mode=memory->observe({transportOK,musicalOK,moving,changed,beat,sample});
        const bool positionOK=transportOK && musicalOK && std::isfinite(beat) &&
            std::isfinite(barStart) && std::isfinite(tempo) && tempo>0 && beatsPerBar>0 && denominator>0;
        const double barLength=beatsPerBar*4.0/denominator;
        const beat4::HostPosition position{positionOK,moving,beat,barStart,barLength,tempo};
        if(s->opening.bind(s->openingEpoch.load(std::memory_order_acquire),s->gestureClock)){
            // Full-state binding only: never publish an old SONG or queued START.
            s->loadAcid.store(true);s->set.stop();s->engine.active=-1;
            s->transportPulse=beat4::TransportPulse{};s->transportPulse.observe(transportOK,moving);
            s->relayDelivery.invalidate();s->relayClock.start(-1,beat,false);
            s->relayLastSettings=~uint32_t(0);s->presetRelayExpected=false;s->presetTimeline.reset();
            s->presetActiveSent=-2;s->presetQueuedSent=-2;s->presetStateSentAt=-1;
            s->presetFrameSent.fill(0);s->presetFrameSentAt=-1;
            s->koalaAtomicPC=-2;s->koalaAtomicSentAt=-1;s->koalaProgram=-2;s->koalaSentAt=-1;
        }
        const bool openingAtEntry=s->opening.pending();
        for(int i=0;i<64;++i){
            s->memories.bpm[i]=s->tempos[i].load();
            s->memories.queue[i]=s->queues[i].load();
            s->memories.steps[i]=s->cycleSteps[i].load();
            s->memories.rampBars[i]=s->rampBars[i].load();
        }
        auto loadRampDraft=[&]{
            const int pc=s->engine.active;
            if(pc<0)return;
            const int draft=s->draftRamps[pc].load();
            if(draft)s->memories.rampBars[pc]=(draft&1)?((draft&63)>>1)-1:-1;
        };
        loadRampDraft();
        const bool relayDiscontinuity=!position.valid||!moving||
            (s->relayClock.haveBeat&&beat<s->relayClock.lastBeat-1e-7);
        if(relayDiscontinuity)s->presetRelayExpected=false;
        s->relayClock.observe(position);
        auto presetEnd=[&](double boundary, const beat4::RelaySettings& settings, bool phaseKnown){
            return boundary+(position.valid&&moving&&phaseKnown&&settings.enabled ? settings.fade*position.barLength : 0.);
        };
        auto midiFailure=[&](int program,int origin){
            s->journal.write(6,program,origin,beat);
            s->incidentAlerts.write(beat4::MidiFailure,program,origin,s->gestureClock);
        };
        auto sendRelay=[&](const beat4::RelayPacket& packet){
            // A stale event may never update either receiver or preset timeline.
            if(packet.kind>=2&&!s->relayClock.ownsTransition(packet))return true;
            if(!midiOut){s->relayStatus.store(kAudioUnitErr_CannotDoInCurrentContext);s->relayFailures.fetch_add(1);return false;}auto tagged=packet;tagged.producer=s->producer;const auto message=beat4::relayMessage(tagged);
            const auto status=midiOut(sampleTime,2,message.length,message.bytes.data());
            s->relayStatus.store(status);if(status==noErr){s->relaySent.fetch_add(1);if(packet.kind==2)s->relayTransitions.fetch_add(1);}
            if(status!=noErr){s->relayFailures.fetch_add(1);midiFailure(packet.program,4);}
            else {
                s->journal.write(packet.kind==2?21:packet.kind==3?22:20,packet.program,packet.previous,packet.effectiveBeat);
                if(packet.kind==2 || packet.kind==3){
                    s->presetRelayExpected=packet.kind==2&&packet.settings.enabled&&packet.phaseKnown&&position.valid&&moving;
                    s->presetTimeline.activate(packet.program,packet.effectiveBeat,
                        presetEnd(packet.effectiveBeat,packet.settings,packet.phaseKnown));
                }
            }
            return status==noErr;
        };
        int previousActive=s->engine.active;
        auto apply=[&](beat4::ProgramAction a){
            if(a.sendPC){
                if(!midiOut){midiFailure(a.activated,1);s->set.outputFailed(previousActive,a.activated);return false;}
                // Immediate PC at our boundary, avoiding a second native Circuit queue.
                auto message=beat4::circuitMessage(a.activated);
                const auto status=midiOut(sampleTime,message.cable,message.length,message.bytes.data());
                if(status==noErr)s->journal.write(4,a.activated,1,beat);
                else midiFailure(a.activated,1);
                if(status!=noErr){s->set.outputFailed(previousActive,a.activated);return false;}
            }
            if(a.activated>=0&&a.newCycle){
                s->presetRelayExpected=false;
                s->presetActivation=(s->presetActivation+1)&0x0fffffffu;
                const int outgoing=s->relayClock.active;
                if(outgoing>=0&&position.valid&&position.moving){
                    const auto settings=beat4::unpackRelaySettings(s->relaySettings[outgoing].load());
                    s->relayDelivery.offer(s->relayClock.transition(a.activated,a.activationBeat,settings,position));
                }else {
                    s->relayDelivery.invalidate();
                    s->relayClock.start(a.activated,a.activationBeat,position.valid&&position.moving);
                    s->relayLastSettings=~uint32_t(0);
                    s->presetTimeline.activate(a.activated,a.activationBeat,a.activationBeat);
                }
            }
            if(a.activated>=0){
                if(previousActive>=0&&previousActive!=a.activated){
                    s->draftRamps[previousActive].store(0);
                    s->memories.rampBars[previousActive]=s->rampBars[previousActive].load();
                }
                s->journal.write(3,a.activated,a.sendPC?1:0,beat);previousActive=a.activated;
            }
            if(midiOut && beat4::shouldEmitTempo(a,s->lastTempoSent)){
                auto message=beat4::tempoMessage(a.tempo);
                if(message.length){
                    const auto status=midiOut(sampleTime,message.cable,message.length,message.bytes.data());
                    if(status==noErr)s->lastTempoSent=a.tempo;
                    else {midiFailure(s->engine.active,2);return false;}
                }
            }
            if(!midiOut && beat4::shouldEmitTempo(a,s->lastTempoSent))return false;
            return true;
        };
        auto playGesture=[&](bool longPress){
            if(openingAtEntry||s->opening.pending()){
                // No replay of early PLAY; an explicit STOP stays available.
                if(moving||s->transportPulse.awaitingTarget()==1){s->set.stop();s->transportPulse.receive(0xFC);}
                return;
            }
            if(!s->set.on){s->transportPulse.request(moving);return;}
            if(longPress){if(moving||s->transportPulse.awaitingTarget()==1){s->set.stop();s->transportPulse.receive(0xFC);}return;}
            if(!moving){
                // SET-009: PC and stored BPM, if needed, precede START.
                // Do not advance to NEXT or start on a failed output.
                if(position.valid&&apply(s->set.resumeStopped(position,s->memories)))s->transportPulse.receive(0xFA);
                return;
            }
            apply(s->set.play(position,s->memories));
        };
        for(const AURenderEvent *e=events;e!=nullptr;e=e->head.next){
            if(e->head.eventType==AURenderEventParameter || e->head.eventType==AURenderEventParameterRamp){
                // AUM may schedule automation/MIDI Learn as realtime parameter events,
                // bypassing the UI-side AUParameter value observer.
                if(e->parameter.parameterAddress==kLevel)
                    {s->kickLevel.store(std::fmax(0.f,std::fmin(1.f,e->parameter.value)));s->revision.fetch_add(1);}
                else if(e->parameter.parameterAddress==kSidechain)
                    {s->sidechainDepth.store(std::fmax(0.f,std::fmin(1.f,e->parameter.value)));s->revision.fetch_add(1);}
                else if(e->parameter.parameterAddress==kEnabled)
                    {s->kickEnabled.store(e->parameter.value>=.5f);s->revision.fetch_add(1);}
                continue;
            }
            const auto type=e->head.eventType;
            if((type!=AURenderEventMIDI && type!=AURenderEventMIDISysEx) || e->MIDI.length<1)continue;
            // B4J request is consumed before legacy MIDI. No disk IO, lock
            // or allocation in the render callback; a lost ACK is retried
            // with the identical operation ID by the paired M2.
            if(s->opening.consume(e->MIDI.data,e->MIDI.length,s->gestureClock))continue;
            if(s->presetBridge.receive(e->MIDI.data,e->MIDI.length))continue;
            beat4::LocalPresetStatus localStatus{};
            if(beat4::decodeLocalPresetStatus(e->MIDI.data,e->MIDI.length,localStatus)){
                bool statusChanged=false;
                for(std::size_t pc=0;pc<localStatus.size();++pc){
                    if(s->localPresets[pc].load(std::memory_order_relaxed)!=localStatus[pc]){
                        s->localPresets[pc].store(localStatus[pc],std::memory_order_relaxed);
                        statusChanged=true;
                    }
                }
                if(statusChanged)s->revision.fetch_add(1);
                continue;
            }
            beat4::KoalaFloorReturn floorReply{};
            if(beat4::producerFloor(e->MIDI.data,e->MIDI.length,s->producer,floorReply)){
                const int pc=s->engine.active;
                if(pc>=0&&pc<64&&pc==s->koalaAtomicPC&&s->presetActivation==s->koalaAtomicActivation){
                    int word=s->koalaSettings[pc].load();
                    if(word==s->koalaAtomicWord){
                        const int updated=beat4::matchedKoalaFloor(word,pc,s->koalaToken,floorReply);
                        if(updated!=word&&s->koalaSettings[pc].compare_exchange_strong(word,updated))
                            s->revision.fetch_add(1);
                    }
                }
                continue;
            }
            if(type!=AURenderEventMIDI)continue;
            beat4::IncidentMidi incident{};
            if(beat4::decodeIncident(e->MIDI.data,e->MIDI.length,incident)){
                switch(incident.kind){
                    case beat4::SessionVersion:s->incidentSession.store(incident.value);break;
                    case beat4::MixSource:s->incidentMode=incident.value;break;
                    case beat4::InputRebound:case beat4::OutputRebound:
                        s->incidentAlerts.write(incident.kind,incident.value,s->incidentMode,s->gestureClock);break;
                    default:
                        s->incidentTrace.write(incident.kind,incident.value,s->incidentMode,s->gestureClock);break;
                }
                continue;
            }
            // Legacy generation-only FLOOR return is not authoritative in this paired build.
            if(e->MIDI.data[0]==0xE4 && e->MIDI.length==3)continue;
            if(e->MIDI.data[0]==0xF0)continue;
            s->journal.write(10,e->MIDI.data[0],e->MIDI.length>1?e->MIDI.data[1]:-1,e->MIDI.length>2?e->MIDI.data[2]:-1);
            // Realtime transport is one byte, without a MIDI channel. Never
            // forward clock or raw transport to Circuit Projects: AUM owns it.
            if(e->MIDI.length==1){
                const auto status=e->MIDI.data[0];
                if(status==0xFA || status==0xFB || status==0xFC){
                    s->lastRealtime.store(status);
                    if(status==0xFC)s->receivedStop.fetch_add(1);else s->receivedStart.fetch_add(1);
                    s->journal.write(8,status,0,beat);
                }
                if(!openingAtEntry||status==0xFC)s->transportPulse.receive(status);
                continue;
            }
            if(e->MIDI.length==3){
                const auto control=beat4::kickControl(e->MIDI.data[0],e->MIDI.data[1],e->MIDI.data[2]);
                if(control.target!=beat4::KickControlTarget::None){
                    const bool volume=control.target==beat4::KickControlTarget::Volume;
                    auto &parameter=volume?s->kickLevel:s->sidechainDepth;
                    float previous=parameter.load();
                    while(!parameter.compare_exchange_weak(previous,control.apply(previous))){}
                    s->revision.fetch_add(1);
                    if(control.reset)s->kickResetFlashUntil[volume?0:1]=s->gestureClock+.12;
                    continue;
                }
            }
            if(e->MIDI.length==3 && beat4::xoneRampPress(e->MIDI.data[0],e->MIDI.data[1],e->MIDI.data[2])){
                const int active=s->engine.active;
                if(active<0)continue;
                auto &ramp=s->draftRamps[active];
                int draft=ramp.load();
                const int next=s->xoneRampDraft(active,draft);
                if(next && ramp.compare_exchange_strong(draft,next)){
                    loadRampDraft();
                    s->revision.fetch_add(1);
                    if(moving)
                        apply(s->engine.applyTempo(position,s->memories,((next&63)>>1)-1));
                }
                continue;
            }
            bool xonePressed=false;
            const bool xoneNote=e->MIDI.length==3 && beat4::xonePlayEvent(e->MIDI.data[0],e->MIDI.data[1],e->MIDI.data[2],xonePressed);
            const bool majNote=e->MIDI.length==3 && e->MIDI.data[1]==31 &&
                (e->MIDI.data[0]==0x9E || e->MIDI.data[0]==0x8E);
            if(xoneNote || majNote || (e->MIDI.length==3 && e->MIDI.data[0]==0xBF && e->MIDI.data[1]==110)){
                double eventClock=s->gestureClock;
                if(validTime && e->head.eventSampleTime>=sampleTime)
                    eventClock+=(e->head.eventSampleTime-sampleTime)/sampleRate;
                if(xoneNote || majNote){
                    const bool pressed=xoneNote?xonePressed:(e->MIDI.data[0]==0x9E && e->MIDI.data[2]>0);
                    const auto action=s->xoneSet.event(e->MIDI.data[1],pressed,eventClock);
                    using XoneAction=beat4::XoneSetGesture::Action;
                    if(action==XoneAction::ToggleSet)s->set.toggleFromXone();
                    else if(action==XoneAction::Short || action==XoneAction::Long)
                        playGesture(action==XoneAction::Long);
                }else{
                    const auto gesture=s->xone.event(e->MIDI.data[2]>0,eventClock);
                    if(gesture!=beat4::Gesture::None)playGesture(gesture==beat4::Gesture::Long);
                }
                continue;
            }
            int raw=-1;
            if(e->MIDI.length>=2 && beat4::isCircuitProgramChange(e->MIDI.data[0],e->MIDI.data[1],raw)){
                if(openingAtEntry)continue;
                s->journal.write(1,raw,0,beat);
                // In1 retains Circuit's existing confirmation protocol. In2 is
                // for independent controllers requesting a quantized recall.
                if(e->MIDI.cable==1)apply(s->set.request(raw%64,beat4::RequestOrigin::External,-1,position,s->memories));
                else if(raw>=64)apply(s->set.request(raw%64,beat4::RequestOrigin::CircuitQueued,-1,position,s->memories));
                else {
                    auto confirmed=s->set.confirm(raw,position,s->memories);
                    if(confirmed.newCycle&&validTime&&e->head.eventSampleTime>=sampleTime)
                        confirmed.activationBeat=beat4::relayEventBeat(beat,tempo,sampleRate,e->head.eventSampleTime-sampleTime,frameCount);
                    apply(confirmed);
                }
            }
        }
        previousActive=s->engine.active;
        const int requestedLocal=s->localPC.exchange(-1);
        const int local=openingAtEntry?-1:requestedLocal;
        if(local>=0){s->loadAcid.store(false);s->journal.write(2,local,1,beat);}
        if(local>=0)apply(s->set.request(local,beat4::RequestOrigin::Page,-1,position,s->memories));
        // Preserve FIFO order, including RESET followed by PLAY in one buffer.
        // RESET alone first executes any queue due exactly at this boundary.
        uint64_t appliedConfiguration=0;
        unsigned r=s->readCommand.load();
        const unsigned w=s->writeCommand.load(std::memory_order_acquire);
        while(r!=w){
            const auto command=s->commands[r];
            if(command.kind==1)s->set.enable(command.value!=0,position);
            else if(command.kind==2)s->set.assign(command.index,command.value);
            else if(command.kind==3){
                if(!openingAtEntry){
                    if(command.index>=0&&command.index<beat4::kSetCount&&s->set.slots[command.index]>=0)s->loadAcid.store(false);
                    apply(s->set.pad(command.index,position,s->memories));
                }
            }
            else if(command.kind==4)playGesture(command.value!=0);
            else if(command.kind==5){if(!openingAtEntry)apply(s->set.advance(position,s->memories));s->set.reset();}
            else if(command.kind==6){
                if(!openingAtEntry)apply(s->set.advance(position,s->memories));
                s->set.configure(command.slots,(command.value&1)!=0,command.index,(command.value&2)!=0);
                appliedConfiguration=command.serial;
            }
            else if(command.kind==7&&command.index==s->engine.active){
                // The queued gesture owns its settings. SAVE only commits the UI draft.
                const int settings=command.value;
                if((settings&1)==0)s->engine.stopTempo();
                else if(moving){
                    const int bars=((settings&63)>>1)-1;
                    apply(s->engine.applyTempo(position,s->memories,bars));
                }
            }
            r=(r+1)%s->commands.size();
        }
        s->readCommand.store(r,std::memory_order_release);
        // C09: challenge, software restoration proofs and final durable VERIFY.
        // B4O does not attest physical AUM/Circuit state; that remains recipe evidence.
        s->opening.poll(s->gestureClock,[&](const auto& b){return midiOut&&midiOut(sampleTime,4,b.size(),b.data())==noErr;},
            [&](const auto& r){const auto b=beat4::presetRequestMessage(r);return s->presetBridge.receive(b.data(),b.size());});
        if(s->opening.tryOpen(s->gestureClock,position.valid,moving,midiOut!=nil,[&](){
            const auto opening=s->set.openStopped(s->openingSavedPC.load(),position,s->memories);
            using Result=beat4::OpeningGate::ApplyResult;
            if(opening.activated<0)return Result::NoActivation;
            // apply may have emitted a PC before a later tempo failure. Never retry that blindly.
            return apply(opening)?Result::Committed:Result::Uncertain;
        }))s->loadAcid.store(false);
        if(!s->opening.pending())apply(s->set.advance(position,s->memories));
        if(!s->opening.pending())s->relayDelivery.flush(position,sampleRate>0?frameCount/sampleRate:0,sendRelay);
        s->relayCanceled.store(s->relayDelivery.canceled);s->relayDropped.store(s->relayDelivery.dropped);
        const int relayPC=s->relayClock.active;
        const uint32_t relayWord=relayPC>=0?s->relaySettings[relayPC].load():0;
        if(!s->opening.pending()&&midiOut&&!s->relayDelivery.pending()&&(relayWord!=s->relayLastSettings||moving!=s->relayLastMoving||position.valid!=s->relayLastValid||
           s->relayClock.origin!=s->relayLastOrigin||beat<s->relayLastBeat||beat>=s->relayLastBeat+1)){
            if(sendRelay(s->relayClock.snapshot(beat4::unpackRelaySettings(relayWord),position))){
                s->relayLastSettings=relayWord;s->relayLastMoving=moving;s->relayLastValid=position.valid;
                s->relayLastOrigin=s->relayClock.origin;s->relayLastBeat=beat;
            }
        }
        s->gestureClock+=sampleRate>0?frameCount/sampleRate:0;
        s->incidentClock.store(s->gestureClock);
        const int presetActive=s->engine.active;
        const int presetQueued=s->engine.selected;
        if(presetQueued>=0 && position.valid && moving && !s->engine.uncertain){
            const double boundary=s->engine.queuedBoundary();
            const auto settings=beat4::unpackRelaySettings(presetActive>=0?s->relaySettings[presetActive].load():0);
            s->presetTimeline.queue(presetQueued,beat,presetEnd(boundary,settings,s->relayClock.phaseKnown));
        }else if(!s->relayDelivery.pending()){
            s->presetTimeline.cancelQueue();
        }

        if(!s->opening.pending()&&midiOut && presetActive>=0 && (presetActive!=s->presetActiveSent || presetQueued!=s->presetQueuedSent ||
                       s->gestureClock-s->presetStateSentAt>=1)){
            // Private cable 4 carries both PCH indices atomically. 127 means absent.
            const uint8_t songState[3]={0xEF, static_cast<uint8_t>(presetActive),
                                      static_cast<uint8_t>(presetQueued<0?127:presetQueued)};
            if(midiOut(sampleTime,4,3,songState)==noErr){
                s->presetActiveSent=presetActive;
                s->presetQueuedSent=presetQueued;
                s->presetStateSentAt=s->gestureClock;
            }
        }
        s->presetTimeline.observeTransport(transportOK,moving);
        const int progress=s->presetTimeline.progress(beat);
        const bool immediate=progress<=0 || progress==16382;
        // Supplement legacy EF/E0 (M3/M4 still use them). The paired M2 will
        // consume B4P instead, so no frame can mix old state and new progress.
        const bool expectsRelay=s->presetRelayExpected&&presetQueued<0&&
            position.valid&&moving&&s->presetTimeline.matchesActive(presetActive)&&
            s->relayClock.activationValid&&s->relayClock.active==presetActive;
        const beat4::PresetFrame frame{0,s->presetTimeline.identity(),s->presetActivation,
            expectsRelay?s->relayClock.activationSerial:0,expectsRelay,moving,position.valid,
            presetActive,presetQueued,progress};
        auto content=beat4::presetFrameMessage(frame);
        const bool frameChanged=content!=s->presetFrameSent;
        // M2 consumes a terminal status only on an authoritative state frame.
        // Refresh at 20 ms while waiting at the expected terminal point.
        const double frameHeartbeat=expectsRelay&&progress==16382?.02:1.;
        if(!s->opening.pending()&&midiOut&&(!s->relayDelivery.pending()||!moving||!position.valid)&&
            (frameChanged||s->gestureClock-s->presetFrameSentAt>=frameHeartbeat)&&
            (immediate||s->gestureClock-s->presetFrameSentAt>=.01)){
            auto outgoing=frame;outgoing.sequence=(++s->presetFrameSequence)&0x0fffffffu;
            const auto bytes=beat4::withProducer(beat4::presetFrameMessage(outgoing),s->producer);
            if(midiOut(sampleTime,4,bytes.size(),bytes.data())==noErr){
                s->presetFrameSent=content;s->presetFrameSentAt=s->gestureClock;
            }
        }
        if(!s->opening.pending()&&midiOut && presetActive==s->presetActiveSent && presetQueued==s->presetQueuedSent &&
           (progress!=s->presetProgressSent || s->presetProgressSentAt<s->presetStateSentAt) &&
           (immediate || s->gestureClock-s->presetProgressSentAt>=.01)){
            const unsigned encoded=progress<0?16383u:static_cast<unsigned>(progress);
            const uint8_t timing[3]={0xE0, static_cast<uint8_t>(encoded&127), static_cast<uint8_t>(encoded>>7)};
            if(midiOut(sampleTime,4,3,timing)==noErr){
                s->presetProgressSent=progress;
                s->presetProgressSentAt=s->gestureClock;
            }
        }



        if(s->engine.selected!=s->selectedPC.load() || s->engine.uncertain!=s->uncertain.load())
            s->journal.write(s->engine.uncertain?5:7,s->engine.selected,local>=0?1:0,beat);
        const int request=s->transportRequest.exchange(-1);
        if(request>=0)playGesture(false);
        s->setReached.store(s->set.reachedPosition);s->setActive.store(s->set.activePosition);s->setQueued.store(s->set.queuedPosition);
        const auto packed=s->packedSet();
        const bool cursorChanged=s->set.cursor!=s->setCursor.exchange(s->set.cursor);
        if(packed!=s->setPublished.exchange(packed)||cursorChanged)s->revision.fetch_add(1);
        if(appliedConfiguration)s->appliedConfiguration.store(appliedConfiguration,std::memory_order_release);
        if(midiOut && transportOK){
            const int led=beat4::redLedNote(moving,s->set.on);
            if(led!=s->xoneRedShown){
                auto sendRedLed=[&](uint8_t status,uint8_t note){
                    const uint8_t bytes[3]={status,note,static_cast<uint8_t>(status==0x9E?127:0)};
                    return midiOut(sampleTime,3,3,bytes)==noErr;
                };
                const bool cleared=s->xoneRedShown==-2
                    ? sendRedLed(0x8E,12)&&sendRedLed(0x8E,16)
                    : s->xoneRedShown<0||sendRedLed(0x8E,static_cast<uint8_t>(s->xoneRedShown));
                if(cleared&&(led<0||sendRedLed(0x9E,static_cast<uint8_t>(led))))
                    s->xoneRedShown=led;
            }
        }
        if(midiOut){
            const int active=s->engine.active;
            const bool showRamp=active>=0&&s->xoneRampDraft(active,s->draftRamps[active].load())!=0;
            if(s->xoneRampShown!=showRamp){
                const uint8_t bytes[3]={static_cast<uint8_t>(showRamp?0x9E:0x8E),
                    beat4::xoneRampAmberNote,static_cast<uint8_t>(showRamp?127:0)};
                if(midiOut(sampleTime,3,3,bytes)==noErr)s->xoneRampShown=showRamp;
            }
            for(std::size_t i=0;i<s->kickResetLED.size();++i){
                const bool show=s->gestureClock<s->kickResetFlashUntil[i];
                if(show!=s->kickResetLED[i]){
                    const uint8_t bytes[3]={static_cast<uint8_t>(show?0x9E:0x8E),
                        static_cast<uint8_t>(53+i),static_cast<uint8_t>(show?127:0)};
                    if(midiOut(sampleTime,3,3,bytes)==noErr)s->kickResetLED[i]=show;
                }
            }
            const auto message=s->transportPulse.next();
            if(message.length){
                const auto status=midiOut(sampleTime,message.cable,message.length,message.bytes.data());
                s->transportStatus.store(status);
                if(status==noErr && message.bytes[2]==127){
                    s->sentTransport.fetch_add(1);
                    s->journal.write(9,message.bytes[1],3,beat);
                }
                if(status!=noErr)midiFailure(s->engine.active,3);
                if(status==noErr && message.bytes[2]==127)s->localStop.store(message.bytes[1]==111);
            }
        }
        s->awaitingTransport.store(s->transportPulse.awaitingTarget());
        if(moving && !s->moving.load())s->localStop.store(0);
        const bool canPlay=!s->opening.pending()&&moving && musicalOK && sampleRate>0 && std::isfinite(beat) &&
                std::isfinite(tempo) && tempo>0 && beatsPerBar==4 && denominator==4;
        const bool on=s->kickEnabled.load(std::memory_order_relaxed);
        const double level=static_cast<double>(s->kickLevel.load(std::memory_order_relaxed));
        int pg=s->engine.active;
        int pitch=beat4::validProgram(pg)?s->notes[pg].load(std::memory_order_relaxed):-1;
        const double subHz=beat4::subFrequency(pitch);

        // The gate preserves the last triggered quarter-note across render buffers.
        // Visuals and sound use the same host musical position, with no free-running clock.
        gate->prepare(beat,tempo,sampleRate,frameCount,canPlay&&on);
        kickRamp->prepare(sampleRate);
        s->kickSidechain.prepare(sampleRate);
        const double duckDepth=s->sidechainDepth.load(std::memory_order_relaxed);
        double duck=0;
        const bool ramping=canPlay&&s->engine.tempoRamping();
        if(actionFlags)*actionFlags &= ~kAudioUnitRenderAction_OutputIsSilence;
        for(AVAudioFrameCount i=0;i<frameCount;++i){
            const bool playing=canPlay&&on;
            if(playing && gate->atSample(i)){
                if(kickSelection->mutex.try_lock()){
                    kickSelection->playing=kickSelection->selected;
                    kickSelection->playingRatio=beat4::kickPitchRatio(kickSelection->root,pitch);
                    kickSelection->mutex.unlock();
                }
                if(kickSelection->playing)sampleKick->trigger();
                else voice->trigger();
            }
            const auto &kick=kickSelection->playing;
            const double source=kick && sampleRate>0 ? sampleKick->next(kick->samples.data(),kick->samples.size(),kick->rate*kickSelection->playingRatio/sampleRate)
                                            : voice->process(sampleRate,subHz);
            const double volume=gain->next(playing,level,sampleRate);
            const double v=kickRamp->next(source*volume*0.70,ramping,volume==0);
            duck=s->kickSidechain.next(v,duckDepth);
            if(!playing && gain->silent()){
                voice->reset();
                sampleKick->reset();
            }
            if(outputData){
                if(outputData->mNumberBuffers>=2){
                    for(UInt32 b=0;b<2;++b){
                        AudioBuffer &buf=outputData->mBuffers[b];
                        if(buf.mData)reinterpret_cast<float*>(buf.mData)[i]=(float)v;
                    }
                }else if(outputData->mNumberBuffers==1 && outputData->mBuffers[0].mData){
                    AudioBuffer &buf=outputData->mBuffers[0];
                    if(buf.mNumberChannels==2){
                        float *dst=reinterpret_cast<float*>(buf.mData);
                        dst[2*i]=(float)v; dst[2*i+1]=(float)v;
                    }else reinterpret_cast<float*>(buf.mData)[i]=(float)v;
                }
            }
        }
        if(!moving && transportOK){
            s->kickSidechain.reset();
            duck=0;
        }
        if(!s->opening.pending()&&midiOut){
            const int pc=s->engine.active;
            const int word=pc>=0&&pc<64?s->koalaSettings[pc].load():12;
            const int steps=pc>=0&&pc<64?s->cycleSteps[pc].load():16;
            const bool atomicChanged=pc!=s->koalaAtomicPC||word!=s->koalaAtomicWord||s->presetActivation!=s->koalaAtomicActivation;
            if(atomicChanged||s->gestureClock-s->koalaAtomicSentAt>=1){
                const auto token=atomicChanged?(s->koalaToken+1)&0x0fffffffu:s->koalaToken;
                const auto frame=beat4::withProducer(beat4::koalaFrame(pc,word,token),s->producer);
                if(midiOut(sampleTime,4,frame.size(),frame.data())==noErr){
                    s->koalaToken=token;s->koalaAtomicPC=pc;s->koalaAtomicWord=word;
                    s->koalaAtomicActivation=s->presetActivation;s->koalaAtomicSentAt=s->gestureClock;
                }
            }
            // Deliver the PC before its settings. Repeat settings for a reloaded Mozaic.
            if((pc<0||pc==s->presetActiveSent)
               && (word!=s->koalaSent||pc!=s->koalaProgram||steps!=s->koalaStepsSent||s->gestureClock-s->koalaSentAt>=1)){
                // Each fragment is self-identifying: PC (6), edit generation (3), value (5).
                const int address=(pc<0||pc>=64?63:pc)|(((word>>11)&7)<<6);
                const auto sendSetting=[&](uint8_t status,int value){
                    const int packet=address|(value<<9);
                    const uint8_t bytes[3]={status,static_cast<uint8_t>(packet&127),static_cast<uint8_t>(packet>>7)};
                    return midiOut(sampleTime,4,3,bytes)==noErr;
                };
                // Commit the complete update with the full revision and active cycle.
                const uint8_t commit[3]={0xE7, static_cast<uint8_t>((pc<0||pc>=64?63:pc)|(steps==32?64:0)),
                                        static_cast<uint8_t>(word>>11)};
                if(sendSetting(0xE3,word&31) && sendSetting(0xE5,(word>>5)&7)
                   && sendSetting(0xE6,(word>>8)&7)
                   && midiOut(sampleTime,4,3,commit)==noErr){
                    s->koalaSent=word;s->koalaProgram=pc;s->koalaStepsSent=steps;s->koalaSentAt=s->gestureClock;
                }
            }
        }
        if(midiOut){
            beat4::PresetReply reply{};
            for(int i=0;i<4&&s->presetBridge.peekReply(reply);++i){
                if(s->opening.consumeReply(reply)){s->presetBridge.popReply();continue;}
                const auto bytes=beat4::presetReplyMessage(reply);
                if(midiOut(sampleTime,4,bytes.size(),bytes.data())!=noErr)break;
                s->presetBridge.popReply();
            }
        }
        const int duckWord=beat4::kickDuckMIDI(duck);
        if(midiOut && (duckWord!=s->duckSent || (duckWord>0 && s->gestureClock-s->duckSentAt>=.04))){
            // Private Preset Song State cable, channel 2 pitch bend. Channel 1
            // remains the preset timeline, and channel 16 the program pair.
            const uint8_t packet[3]={0xE1,static_cast<uint8_t>(duckWord&127),static_cast<uint8_t>(duckWord>>7)};
            if(midiOut(sampleTime,4,3,packet)==noErr){
                s->duckSent=duckWord;
                s->duckSentAt=s->gestureClock;
            }
        }
        const bool visibleChanged=s->currentPG.load()!=s->engine.active ||
            s->selectedPC.load()!=s->engine.selected || s->uncertain.load()!=s->engine.uncertain ||
            s->estimated.load()!=s->engine.estimated || s->moving.load()!=moving ||
            s->mode.load()!=(int)mode || s->transportValid.load()!=transportOK ||
            s->musicalValid.load()!=musicalOK || s->bpm.load()!=tempo;
        if(visibleChanged)s->revision.fetch_add(1);
        s->sequence.fetch_add(1,std::memory_order_acq_rel);
        if(s->currentPG.load()!=s->engine.active)
            s->draftSteps.store(s->engine.active>=0?s->cycleSteps[s->engine.active].load():16);
        s->currentPG.store(s->engine.active);
        s->selectedPC.store(s->engine.selected);
        s->uncertain.store(s->engine.uncertain);
        s->estimated.store(s->engine.estimated);
        s->tick.store(mach_absolute_time(),std::memory_order_relaxed);
        s->beat.store(beat,std::memory_order_relaxed);
        s->bpm.store(tempo,std::memory_order_relaxed);
        s->samplePosition.store(sample,std::memory_order_relaxed);
        s->bufferSeconds.store(sampleRate>0?frameCount/sampleRate:0,std::memory_order_relaxed);
        s->numerator.store(musicalOK?(int)beatsPerBar:4,std::memory_order_relaxed);
        s->denominator.store(musicalOK?(int)denominator:4,std::memory_order_relaxed);
        s->moving.store(moving,std::memory_order_relaxed);
        s->mode.store((int)mode,std::memory_order_relaxed);
        s->transportChanged.store(changed,std::memory_order_relaxed);
        s->transportValid.store(transportOK,std::memory_order_relaxed);
        s->musicalValid.store(musicalOK,std::memory_order_relaxed);
        s->callbacks.fetch_add(1,std::memory_order_relaxed);
        s->sequence.fetch_add(1,std::memory_order_release);
        return noErr;
    };
}
- (uint64_t)displayRevision {return _state->revision.load();}
- (NSDictionary<NSString*,NSNumber*>*)transportSnapshot {
    [self refreshHostCallbacks:NO];
    const Snapshot s=load(*_state);
    mach_timebase_info_data_t info{};mach_timebase_info(&info);
    const uint64_t now=mach_absolute_time();
    const double age=(s.tick>0 && now>=s.tick && info.denom!=0)
        ? (double)(now-s.tick)*info.numer/info.denom/1e9:1e6;
    const bool fresh=s.callbacks>0 && age<.25;
    const bool synced=fresh && s.transportValid && s.musicalValid && std::isfinite(s.bpm) && s.bpm>0;
    const double projected=synced?beat4::displayBeat(s.beat,s.bpm,s.moving,age,s.bufferSeconds):s.beat;
    const double safeBeat=std::isfinite(projected) && std::abs(projected)<1e10?projected:0;
    const auto d=beat4::project(safeBeat,s.samplePosition,s.moving);
    const int presetPC=s.selected>=0?s.selected:s.pg;
    const int localPresets=presetPC>=0&&presetPC<64?_state->localPresets[presetPC].load():0;
    return @{@"localPresets":@(localPresets),@"hasRender":@(fresh),@"synced":@(synced),@"moving":@(s.moving),
             @"mode":@(s.mode),@"active":@(d.cell),@"fraction":@(d.fractional),
             @"bpm":@(s.bpm),@"bar":@(d.bar),@"numerator":@(s.numerator),
             @"denominator":@(s.denominator),@"pg":@(s.pg),
             @"kickEnabled":@(_state->kickEnabled.load()),@"kickLevel":@(_state->kickLevel.load()),
             @"relayFailures":@(_state->relayFailures.load()),@"relayCanceled":@(_state->relayCanceled.load()),@"relayDropped":@(_state->relayDropped.load()),@"relaySent":@(_state->relaySent.load()),@"relayTransitions":@(_state->relayTransitions.load()),@"relayStatus":@(_state->relayStatus.load()),
             @"midiOut":@(_state->midiOutputConfigured.load()),
             @"selectedPC":@(s.selected),@"uncertain":@(s.uncertain),@"estimated":@(s.estimated),
             @"cycleSteps":@(s.cycleSteps),@"displayBeat":@(projected),
             @"localStop":@(_state->localStop.load()),@"transportStatus":@(_state->transportStatus.load()),
             @"receivedStart":@(_state->receivedStart.load()),@"receivedStop":@(_state->receivedStop.load()),
             @"sentTransport":@(_state->sentTransport.load()),@"lastRealtime":@(_state->lastRealtime.load()),
             @"awaitingTransport":@(_state->awaitingTransport.load()),
             @"invalidTimestamps":@(_state->invalidTimestamps.load()),@"renderAge":@(age),@"renderSampleRate":@(_state->sampleRate.load()),
             @"transportCallback":@(_cachedTransport!=nil),@"musicalCallback":@(_cachedMusical!=nil),
             @"transportValid":@(s.transportValid),@"musicalValid":@(s.musicalValid)};
}
- (NSString*)captureIncident {
    const double mark=_state->incidentClock.load();
    NSDictionary *snapshot=[self transportSnapshot];
    const auto trace=_state->incidentTrace.read();
    const auto alerts=_state->incidentAlerts.read();
    NSBundle *bundle=[NSBundle bundleForClass:self.class];
    NSDateFormatter *date=[NSDateFormatter new];
    date.dateFormat=@"yyyy-MM-dd HH:mm:ss.SSS ZZZZZ";
    NSString *hostVersion=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    const int session=_state->incidentSession.load();
    const int pg=[snapshot[@"pg"] intValue], queued=[snapshot[@"selectedPC"] intValue];
    NSString *transport=![snapshot[@"transportValid"] boolValue]?@"inconnu":([snapshot[@"moving"] boolValue]?@"lecture":@"arrêt");
    NSMutableString *report=[NSMutableString stringWithFormat:
        @"BEAT4 — incident marqué manuellement\nDate et heure : %@\nBEAT %@ (build %@) · iOS %@\n",
        [date stringFromDate:NSDate.date], [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"],
        [bundle objectForInfoDictionaryKey:@"CFBundleVersion"],
        NSProcessInfo.processInfo.operatingSystemVersionString];
    if([NSBundle.mainBundle.bundleIdentifier.lowercaseString containsString:@"aum"] && hostVersion)
        [report appendFormat:@"Hôte AUM %@\n",hostVersion];
    if(session>0)[report appendFormat:@"Session AUM V%d.%02d · Mozaic M2 identifié\n",session/100,session%100];
    else [report appendString:@"Session AUM et M2 : version non reçue\n"];
    [report appendFormat:@"Transport : %@ · morceau : %@ · QUEUE : %@ · SET %@ · BPM %@ · temps %@\n",
        transport,pg<0?@"aucun":[@(pg+1) stringValue],queued<0?@"vide":[@(queued+1) stringValue],
        [[self setSnapshot][@"on"] boolValue]?@"ON":@"OFF",snapshot[@"bpm"],snapshot[@"displayBeat"]];
    [report appendFormat:@"RELAY vu par BEAT : %@ transitions, %@ échecs MIDI, %@ abandons · version non reçue\n",
        snapshot[@"relayTransitions"],snapshot[@"relayFailures"],snapshot[@"relayDropped"]];
    NSArray<NSString*> *sources=@[@"inconnue",@"fader",@"preset",@"morphing",@"retour MIX"];
    [report appendString:@"\nAlertes des 10 dernières secondes\n"];
    bool hasAlert=false;
    double lastM2Alert=-1;
    for(const auto& r:alerts){
        if(r.beat<mark-10 || r.beat>mark)continue;
        hasAlert=true;
        if(r.event==beat4::MidiFailure)
            [report appendFormat:@"%+.0f ms · BEAT · échec MIDI (%@) · PC brut %d\n",1000*(r.beat-mark),
                @[@"",@"projet Circuit",@"tempo",@"transport AUM",@"RELAY"][r.origin],r.pc];
        else {
            lastM2Alert=r.beat;
            [report appendFormat:@"%+.0f ms · M2 · %@ · valeur brute %d\n",1000*(r.beat-mark),
                r.event==beat4::InputRebound?@"rebond CC19":@"remontée PB WET",r.pc];
        }
    }
    if(!hasAlert)[report appendString:@"Aucune alerte reçue dans cette fenêtre.\n"];
    [report appendString:@"\nTrace M2 autour du dernier signalement ou des dernières valeurs\n"];
    const double traceEnd=lastM2Alert>=0?std::min(mark,lastM2Alert+.3):mark;
    const double traceStart=lastM2Alert>=0?lastM2Alert-.7:mark-5;
    std::vector<beat4::JournalRecord> excerpt;
    for(const auto& r:trace){
        if(r.beat>=traceStart && r.beat<=traceEnd)excerpt.push_back(r);
    }
    if(excerpt.empty())[report appendString:@"Aucun événement M2 reçu dans cette fenêtre.\n"];
    else {
        // Preserve individual fader movements. Sample denser WET traffic first.
        std::vector<size_t> indexes;
        for(size_t i=0;i<excerpt.size();++i){
            if(excerpt[i].event==beat4::Fader4 || excerpt.size()<=32 || i%4==0 || i+1==excerpt.size())
                indexes.push_back(i);
        }
        const size_t lines=std::min<size_t>(32,indexes.size());
        if(lines<excerpt.size())[report appendFormat:@"Extrait : %zu valeurs affichées sur %zu.\n",lines,excerpt.size()];
        for(size_t n=0;n<lines;++n){
            const auto& r=excerpt[indexes[lines<=1?0:n*(indexes.size()-1)/(lines-1)]];
            [report appendFormat:@"%+.0f ms · %@ %d · commande %@\n",1000*(r.beat-mark),
                r.event==beat4::Fader4?@"CC19":@"PB WET",r.pc,sources[r.origin]];
        }
    }
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    NSString *key=@"beat4.incidents.v1";
    @synchronized(defaults){
        NSMutableArray *saved=[[defaults stringArrayForKey:key] mutableCopy]?:[NSMutableArray new];
        [saved addObject:[report copy]];
        if(saved.count>20)[saved removeObjectsInRange:NSMakeRange(0,saved.count-20)];
        [defaults setObject:saved forKey:key];
    }
    return [report copy];
}
- (NSArray<NSString*>*)savedIncidents {
    return [NSUserDefaults.standardUserDefaults stringArrayForKey:@"beat4.incidents.v1"]?:@[];
}
- (NSArray*)diagnosticLog {
    NSMutableArray *result=[NSMutableArray new];
    for(const auto& r:_state->journal.read())[result addObject:@{@"event":@(r.event),@"pc":@(r.pc),@"origin":@(r.origin),@"beat":@(r.beat)}];
    return result;
}
- (NSDictionary*)previewConfigurationData:(NSData*)data error:(NSError**)error {
    NSDictionary *configuration=beat4::parseConfigurationData(data,error);if(!configuration)return nil;
    return @{@"songs":@([configuration[@"songs"] count]),@"set":@(configuration[@"set"]!=nil)};
}
- (BOOL)applyConfiguration:(NSDictionary*)configuration replaceSongs:(BOOL)replace error:(NSError**)error {
    @synchronized(self){
        NSDictionary *set=configuration[@"set"];
        if(set){
            std::array<int,beat4::kSetCount> slots;for(int i=0;i<beat4::kSetCount;++i)slots[i]=[set[@"slots"][i] intValue];
            const uint64_t serial=_setImportSerial+1;
            if(!_state->enqueueConfiguration(slots,[set[@"on"] boolValue],[set[@"cursor"] intValue],[set[@"restart"] boolValue],serial)){
                beat4::configError(error,@"BEAT4 est occupé. Réessayez après le prochain buffer audio.");return NO;
            }
            _setImportSerial=serial;_pendingImportedSet=[set copy];
            [NSUserDefaults.standardUserDefaults setObject:set forKey:@"beat4.set.v1"];
        }
        if(configuration[@"songs"]){
            [self persistFloorChanges];
            for(auto &draft:_state->draftRamps)draft.store(0);
            _songCache=beat4::mergeSongPatches(replace?@{}:_songCache,configuration[@"songs"]);
            for(int pc=0;pc<64;++pc){
                NSDictionary *entry=_songCache[[NSString stringWithFormat:@"%d",pc]];
                _state->tempos[pc].store([entry[@"bpm"] doubleValue]);
                _state->notes[pc].store(entry?[entry[@"sub"] intValue]:-1);
                _state->loadKoala(pc,entry);
                _state->queues[pc].store([entry[@"queue"] intValue]);
                _state->cycleSteps[pc].store([entry[@"steps"] intValue]==32?32:16);
                _state->rampBars[pc].store(beat4::songTempoRamp(entry));
                _state->updateXoneRampSettings(pc,entry);
                _state->relaySettings[pc].store(beat4::packRelaySettings(beat4::songRelaySettings(entry)));
            }
            beat4::writeSongStore(NSUserDefaults.standardUserDefaults,[_songCache copy]);
        }
        _state->revision.fetch_add(1);return YES;
    }
}
- (BOOL)importConfigurationData:(NSData*)data error:(NSError**)error {
    NSDictionary *configuration=beat4::parseConfigurationData(data,error);
    @synchronized(self){
        if(!configuration||![self applyConfiguration:configuration replaceSongs:NO error:error])return NO;
        NSDictionary *songs=configuration[@"songs"];
        for(NSString *key in songs)if(songs[key][@"floor"])
            [self saveSessionFloor:[songs[key][@"floor"] intValue] forKey:key];
        return YES;
    }
}
- (NSData*)exportConfigurationData:(NSError**)error {
    @synchronized(self){[self persistFloorChanges];return beat4::configurationData([_songCache copy],[self setSnapshot],error);}
}
- (NSDictionary*)fullState {
    @synchronized(self){
        NSMutableDictionary *state=[[super fullState] mutableCopy]?:[NSMutableDictionary new];
        if(_state){NSData *data=[self exportConfigurationData:nil];if(data){state[@"BEAT4ConfigurationJSON"]=data;state[@"BEAT4ConfigurationMode"]=@"replace";}}
        if(_state){
            const int active=_state->loadAcid.load()?_state->openingSavedPC.load():_state->currentPG.load();
            if(active>=0&&active<64)state[@"BEAT4LastActiveSong"]=@(active);
        }
        if(_floorSessionID)state[@"BEAT4FloorSessionID"]=_floorSessionID;
        if(_presetLineageID)state[@"BEAT4PresetLineageID"]=_presetLineageID;
        if(_kickSelection){
            if(_importedKickData)state[@"BEAT4KickWAV"]=_importedKickData;
            state[@"BEAT4SidechainDepth"]=@(_state->sidechainDepth.load());
        }
        return state;
    }
}
- (void)setFullState:(NSDictionary*)state {
    @synchronized(self){
        if(_state&&state[@"BEAT4ConfigurationJSON"]){
            id data=state[@"BEAT4ConfigurationJSON"];if(![data isKindOfClass:NSData.class])return;
            NSDictionary *config=beat4::parseConfigurationData(data,nil);if(!config)return;
            if(config[@"set"] && [config[@"version"] intValue]==1){
                NSMutableDictionary *restored=[config mutableCopy],*set=[config[@"set"] mutableCopy];
                NSArray *slots=set[@"slots"];
                NSInteger first=-1;
                for(NSUInteger i=0;i<slots.count;++i){
                    if([slots[i] intValue]>=0){first=(NSInteger)i;break;}
                }
                set[@"on"]=@NO;set[@"cursor"]=@(first);set[@"restart"]=@NO;
                restored[@"set"]=set;config=restored;
            }
            [self persistFloorChanges];
            id identifier=state[@"BEAT4FloorSessionID"];
            NSString *sessionID=[identifier isKindOfClass:NSString.class]&&[identifier length]<=64?identifier:nil;
            if(sessionID.length&&config[@"songs"]){
                NSString *key=[@"beat4.session-floor." stringByAppendingString:sessionID];
                NSDictionary *saved=[NSUserDefaults.standardUserDefaults dictionaryForKey:key];
                NSMutableDictionary *configuration=[config mutableCopy];
                NSMutableDictionary *songs=[config[@"songs"] mutableCopy];
                for(NSString *pc in saved){
                    if(!songs[pc]||!beat4::configNumber(saved[pc],0,4))continue;
                    NSMutableDictionary *song=[songs[pc] mutableCopy];
                    song[@"floor"]=saved[pc];songs[pc]=song;
                }
                configuration[@"songs"]=songs;config=configuration;
            }
            if(![self applyConfiguration:config replaceSongs:[state[@"BEAT4ConfigurationMode"] isEqual:@"replace"] error:nil])return;
            _floorSessionID=[sessionID copy];
            id lastActive=state[@"BEAT4LastActiveSong"];
            _state->openingSavedPC.store(beat4::configNumber(lastActive,0,63)?[lastActive intValue]:-1);
            _state->loadAcid.store(true);
        }
        if(_state)[self bindPresetBridge:state[@"BEAT4PresetLineageID"] seed:state[@"BEAT4PresetMigrationSeed"]];
        [super setFullState:state];
        if(_kickSelection){
            [self resetKickWAV];
            id data=state[@"BEAT4KickWAV"];
            if([data isKindOfClass:NSData.class])[self installKickData:data];
            id depth=state[@"BEAT4SidechainDepth"];
            if([depth isKindOfClass:NSNumber.class])_state->sidechainDepth.store(std::fmax(0.f,std::fmin(1.f,[depth floatValue])));
        }
    }
}
- (NSDictionary*)fullStateForDocument {return [self fullState];}
- (void)setFullStateForDocument:(NSDictionary*)state {[self setFullState:state];}

- (NSInteger)currentProgram {return load(*_state).pg;}
- (NSDictionary<NSString*,id>*)currentSong {
    @synchronized(self){
    NSInteger pg=[self currentProgram];
    if(!beat4::validProgram((int)pg))return @{@"title":@"UNKNOWN",@"bpm":@0,@"sub":@(-1)};
    return [self songForProgram:pg];

    }
}
- (void)persistSong:(NSDictionary*)song program:(NSInteger)pg {
    @synchronized(self){
    if(!beat4::validProgram((int)pg))return;
    NSString *key=[NSString stringWithFormat:@"%ld",(long)pg];
    _songCache[key]=song;_state->revision.fetch_add(1);
    beat4::writeSongStore(NSUserDefaults.standardUserDefaults,[_songCache copy]);
    double bpm=[song[@"bpm"] doubleValue];
    NSInteger note=[song[@"sub"] integerValue];
    _state->tempos[pg].store(beat4::storedBPM(bpm));
    _state->notes[pg].store(beat4::validSub((int)note)?(int)note:-1);
    _state->queues[pg].store([song[@"queue"] intValue]);
    _state->cycleSteps[pg].store([song[@"steps"] intValue]==32?32:16);
    _state->rampBars[pg].store(beat4::songTempoRamp(song));
    _state->updateXoneRampSettings((int)pg,song);
    _state->relaySettings[pg].store(beat4::packRelaySettings(beat4::songRelaySettings(song)));

    }
}
- (void)saveSongTitle:(NSString*)title { [self saveSongTitle:title program:[self currentProgram]]; }
- (void)saveSongTitle:(NSString*)title program:(NSInteger)pg {
    @synchronized(self){
    if(pg<0||pg>=64)return;
    NSMutableDictionary *entry=[[self songForProgram:pg] mutableCopy];
    NSString *clean=[[title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] copy];
    entry[@"title"]=clean.length?clean:@"UNKNOWN";
    [self persistSong:entry program:pg];

    }
}
- (void)saveSongBPM:(double)bpm { [self saveSongBPM:bpm program:[self currentProgram]]; }
- (void)saveSongBPM:(double)bpm program:(NSInteger)pg {
    @synchronized(self){
    if(pg<0 || pg>=64 || !beat4::validBPM(bpm))return;
    NSMutableDictionary *entry=[[self songForProgram:pg] mutableCopy];
    entry[@"bpm"]=@(std::round(bpm));[self persistSong:entry program:pg];

    }
}
- (void)saveSongSubNote:(NSInteger)note { [self saveSongSubNote:note program:[self currentProgram]]; }
- (void)saveSongSubNote:(NSInteger)note program:(NSInteger)pg {
    [self saveKoalaValue:@(note) key:@"sub" program:pg];
}
- (void)saveSongSubNote:(NSInteger)note mode:(NSString*)mode program:(NSInteger)pc {
    @synchronized(self){
        if(pc<0||pc>=64||!beat4::validSub((int)note)||(![mode isEqual:@"maj"]&&![mode isEqual:@"min"]))return;
        NSMutableDictionary *song=[[self songForProgram:pc] mutableCopy];
        song[@"sub"]=@(note);
        song[@"scaleMode"]=mode;
        _state->loadKoala((int)pc,song);
        [self persistSong:song program:pc];
    }
}
- (void)saveKoalaValue:(id)value key:(NSString*)key program:(NSInteger)pc {
    @synchronized(self){
        if(pc<0||pc>=64)return;
        if([key isEqual:@"sub"]){
            if(!beat4::configNumber(value,0,11))return;
        }else if([key isEqual:@"rack"]){
            if(![beat4::koalaRacks() containsObject:value])return;
        }else if([key isEqual:@"floor"]){
            if(!beat4::configNumber(value,0,4))return;
        }else return;
        NSMutableDictionary *song=[[self songForProgram:pc] mutableCopy];
        song[key]=value;
        _state->loadKoala((int)pc,song);
        [self persistSong:song program:pc];
        if([key isEqual:@"floor"])[self saveSessionFloor:[value intValue] forKey:[NSString stringWithFormat:@"%ld",(long)pc]];
    }
}
- (BOOL)installKickData:(NSData *)data {
    if(!data.length || data.length>8*1024*1024)return NO;
    if(data.length<12)return NO;
    const char *bytes=static_cast<const char *>(data.bytes);
    if(std::memcmp(bytes,"RIFF",4)!=0 || std::memcmp(bytes+8,"WAVE",4)!=0)return NO;
    NSURL *url=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
        URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"wav"]];
    if(![data writeToURL:url options:NSDataWritingAtomic error:nullptr])return NO;
    auto sample=decodeKick(url);
    [NSFileManager.defaultManager removeItemAtURL:url error:nullptr];
    if(!sample)return NO;
    const int root=beat4::detectKickRoot(sample->samples.data(),sample->samples.size(),sample->rate);
    @synchronized(self){
        std::lock_guard<std::mutex> lock(_kickSelection->mutex);
        _kickSelection->root=root;
        _kickSelection->set(std::move(sample));
        _importedKickData=[data copy];
    }
    return YES;
}
- (BOOL)loadKickWAV:(NSURL *)url {
    BOOL scoped=[url startAccessingSecurityScopedResource];
    NSNumber *size=nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr];
    NSData *data=size && size.unsignedLongLongValue<=8*1024*1024 ? [NSData dataWithContentsOfURL:url] : nil;
    if(scoped)[url stopAccessingSecurityScopedResource];
    return [self installKickData:data];
}
- (void)resetKickWAV {
    @synchronized(self){
        std::lock_guard<std::mutex> lock(_kickSelection->mutex);
        _kickSelection->set(_defaultKick);
        _kickSelection->root=beat4::defaultKickRoot;
        _importedKickData=nil;
    }
}
- (void)setKickLevel:(float)level {float clamped=std::fmax(0.f,std::fmin(1.f,level));_state->kickLevel.store(clamped);_levelParameter.value=clamped;}
- (void)setKickEnabled:(BOOL)enabled {_state->kickEnabled.store(enabled);_enabledParameter.value=enabled?1:0;}
- (void)requestTransportToggle { [self refreshHostCallbacks:YES];_state->enqueue(4); }
- (NSDictionary*)setSnapshot {
    @synchronized(self){
    if(_pendingImportedSet&&_state->appliedConfiguration.load(std::memory_order_acquire)<_setImportSerial){
        NSMutableDictionary *pending=[_pendingImportedSet mutableCopy];
        pending[@"activePosition"]=@(-1);pending[@"queuedPosition"]=@(-1);pending[@"reachedPosition"]=@(-1);return pending;
    }

    const uint64_t bits=_state->setPublished.load();NSMutableArray *slots=[NSMutableArray new];
    uint64_t encoded=bits&((uint64_t(1)<<61)-1);
    for(int i=0;i<beat4::kSetCount;++i){[slots addObject:@((int)(encoded%65)-1)];encoded/=65;}
    return @{@"slots":slots,@"cursor":@(_state->setCursor.load()),@"on":@((bits>>61)&1),@"restart":@((bits>>62)&1),@"reachedPosition":@(_state->setReached.load()),@"activePosition":@(_state->setActive.load()),@"queuedPosition":@(_state->setQueued.load())};

    }
}
- (void)setEnabled:(BOOL)enabled {_state->enqueue(1,0,enabled);}
- (void)assignSetPosition:(NSInteger)index program:(NSInteger)pc {
    if(index>=0&&index<beat4::kSetCount&&pc>=-1&&pc<64)_state->enqueue(2,(int)index,(int)pc);
}
- (void)selectSetPosition:(NSInteger)index {if(index>=0&&index<beat4::kSetCount)_state->enqueue(3,(int)index);}
- (void)requestPlayGestureLong:(BOOL)isLong {_state->enqueue(4,0,isLong);}
- (void)resetSetCache {_state->enqueue(5);}
- (void)selectProgram:(NSInteger)pc {if(pc>=0 && pc<64)_state->localPC.store((int)pc);}
- (void)setCycleSteps:(NSInteger)steps {
    if(steps!=16 && steps!=32)return;
    _state->draftSteps.store((int)steps);
}
- (void)saveCurrentCycle {
    const auto snapshot=load(*_state);
    [self saveCycleSteps:snapshot.cycleSteps program:snapshot.pg];
}
- (void)saveCycleSteps:(NSInteger)steps program:(NSInteger)pc {
    @synchronized(self){
    if(pc<0 || pc>=64 || (steps!=16 && steps!=32))return;
    NSMutableDictionary *entry=[[self songForProgram:pc] mutableCopy];
    entry[@"steps"]=@(steps);[self persistSong:entry program:pc];
    if(pc==[self currentProgram])_state->draftSteps.store((int)steps);

    }
}
- (NSDictionary*)songForProgram:(NSInteger)pc {
    @synchronized(self){
    NSDictionary *song=_songCache[[NSString stringWithFormat:@"%ld",(long)pc]] ?: @{@"title":@"UNKNOWN",@"bpm":@0,@"sub":@(-1)};
    if(pc<0||pc>=64)return song;
    const int floor=((_state->koalaSettings[pc].load()>>8)&7);
    if(song[@"floor"]&&[song[@"floor"] intValue]==floor)return song;
    NSMutableDictionary *visible=[song mutableCopy];visible[@"floor"]=@(floor);
    return visible;

    }
}
- (NSDictionary *)rampForProgram:(NSInteger)pc {
    NSDictionary *song=[self songForProgram:pc];
    const int draft=pc>=0&&pc<64?_state->draftRamps[pc].load():0;
    BOOL temporary=draft!=0;
    return @{@"bars":@(temporary?((draft&63)>>1)-1:beat4::songRampBars(song)),
        @"enabled":@(temporary?((draft&1)!=0):beat4::songRampEnabled(song)),@"temporary":@(temporary)};
}
- (void)previewRamp:(NSInteger)bars enabled:(BOOL)enabled program:(NSInteger)pc apply:(BOOL)apply {
    if(pc<0||pc>=64||bars< -1||bars>20||!beat4::namedSong([self songForProgram:pc]))return;
    const int draft=((int)(pc+1)<<6)|((int)(bars+1)<<1)|(enabled&&bars>=0?1:0);
    _state->draftRamps[pc].store(draft);
    if(pc==[self currentProgram]&&(apply||bars<0))_state->enqueue(7,(int)pc,draft);
    _state->revision.fetch_add(1);
}
- (void)saveRampForProgram:(NSInteger)pc {
    @synchronized(self){
        if(pc<0||pc>=64)return;
        auto &ramp=_state->draftRamps[pc];
        int draft=ramp.load();
        if(!draft)return;
        NSMutableDictionary *entry=[[self songForProgram:pc] mutableCopy];
        entry[@"rampBars"]=@(((draft&63)>>1)-1);entry[@"rampEnabled"]=@((draft&1)!=0);
        [self persistSong:entry program:pc];
        ramp.compare_exchange_strong(draft,0);
    }
}
- (void)savePadColor:(NSString *)color program:(NSInteger)pc {
    if(pc<0||pc>=64||(color.length&&![beat4::rampPaletteNames() containsObject:color]))return;
    @synchronized(self){
        NSMutableDictionary *entry=[[self songForProgram:pc] mutableCopy];
        entry[@"padColor"]=color;[self persistSong:entry program:pc];
    }
}
- (NSDictionary *)relayForProgram:(NSInteger)pc {
    const auto s=beat4::songRelaySettings([self songForProgram:pc]);
    return @{@"enabled":@(s.enabled),@"bars":@(s.bars),@"fade":@(s.fade)};
}
- (void)saveRelayEnabled:(BOOL)enabled bars:(NSInteger)bars fade:(NSInteger)fade program:(NSInteger)pc {
    if(pc<0||pc>=64||bars<1||bars>15||fade<1||fade>24)return;
    @synchronized(self){
        if(pc!=[self currentProgram])return; // stale menu after external PCH
        if(!beat4::namedSong([self songForProgram:pc]))return;
        NSMutableDictionary *entry=[[self songForProgram:pc] mutableCopy];
        entry[@"relayEnabled"]=@(enabled);entry[@"relayBars"]=@(bars);entry[@"relayFadeBars"]=@(fade);
        [self persistSong:entry program:pc];
    }
}
- (void)saveQueue:(NSInteger)beats program:(NSInteger)pc {
    @synchronized(self){
    if(pc<0 || pc>=64 || beats<0 || beats>65536)return;
    NSMutableDictionary *entry=[[self songForProgram:pc] mutableCopy];
    entry[@"queue"]=@(beats);[self persistSong:entry program:pc];

    }
}
@end
