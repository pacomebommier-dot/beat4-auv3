#include <new>
#include <cstddef>
#include <cstring>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import "../Beat4AU/Beat4ViewController.h"
#import "../Beat4AU/Beat4AudioUnit.h"
#include <cassert>
#include <cmath>
#include "../Beat4AU/Beat4Songs.hpp"
#include "../Beat4AU/Beat4Config.h"
#include "../Beat4AU/Beat4Relay.hpp"
#include "../Beat4AU/Beat4OpeningGate.hpp"
#include "../Beat4AU/Beat4PresetSeed.hpp"
#import <QuartzCore/QuartzCore.h>

// Test-only, explicitly empty lineage. Never use a user's seed or bypass the
// production gate. Actual VERIFY is handled by the AU's storage worker.
static void provisionSnapshotLineage(Beat4AudioUnit *unit,NSDictionary *state){
 NSMutableDictionary *fixture=[state mutableCopy];
 if(!fixture[@"BEAT4PresetLineageID"]){
  fixture[@"BEAT4PresetLineageID"]=NSUUID.UUID.UUIDString;
  std::array<uint8_t,beat4::presetSeedSize> seed{};
  std::memcpy(seed.data(),"B4SEED01",8);
  for(size_t i=0;i<beat4::presetSlotCount;++i)
   for(size_t j=0;j<16;++j)seed[8+i*33+1+j*2]=1;
  fixture[@"BEAT4PresetMigrationSeed"]=[NSData dataWithBytes:seed.data() length:seed.size()];
 }
 unit.fullStateForDocument=fixture;
}
static bool captureOpening(uint8_t cable,NSInteger length,const uint8_t *bytes,NSMutableData *challenge){
 if(cable!=4||length!=40||bytes[0]!=0xf0||bytes[1]!=0x7d||bytes[2]!='B'||bytes[3]!='4'||bytes[4]!='O'||bytes[5]!=2||bytes[6]!=3||bytes[39]!=0xf7)return false;
 [challenge setData:[NSData dataWithBytes:bytes length:40]];
 return true;
}
static void finishSnapshotOpening(Beat4AudioUnit *unit,NSMutableData *challenge,void (^render)(const AURenderEvent*)){
 render(nullptr);
 assert(unit.currentProgram<0); // before any simulated participant proof
 for(int i=0;i<1000&&unit.currentProgram<0;++i){
  if(challenge.length==40){
   NSData *frame=[challenge copy];const auto* bytes=static_cast<const uint8_t*>(frame.bytes);
   beat4::PresetEpoch epoch{};beat4::OpeningToken token{};
   std::copy(bytes+8,bytes+16,epoch.begin());std::copy(bytes+16,bytes+32,token.begin());
   for(int role=0;role<3&&unit.currentProgram<0;++role){
    const auto proof=beat4::openingProofMessage({epoch,token,beat4::OpeningRole(role),1,0,role!=0});
    alignas(AURenderEvent) uint8_t storage[sizeof(AURenderEvent)+40]{};
    auto *event=new (storage) AURenderEvent{};
    event->MIDI.eventType=AURenderEventMIDISysEx;event->MIDI.length=proof.size();
    std::memcpy(reinterpret_cast<uint8_t*>(event)+offsetof(AUMIDIEvent,data),proof.data(),proof.size());
    render(event);
   }
  }else render(nullptr);
  [NSThread sleepForTimeInterval:.002];
 }
 assert(unit.currentProgram>=0);
}

@interface Beat4ViewController (SnapshotTest)
- (void)updateDisplay:(CADisplayLink *)link;
- (UIMenu *)padColorMenuForProgram:(NSInteger)pc;
- (void)dragBPM:(UIPanGestureRecognizer*)gesture;
- (void)saveRamp:(id)sender;
@end

@interface GoldenTestPan : UIPanGestureRecognizer
@property(nonatomic,assign) UIGestureRecognizerState testState;
@property(nonatomic,assign) CGFloat testX;
@end
@implementation GoldenTestPan
- (UIGestureRecognizerState)state{return self.testState;}
- (CGPoint)translationInView:(UIView*)view{(void)view;return CGPointMake(self.testX,0);}
@end
@interface SnapshotApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong)UIWindow *window;
@end
@implementation SnapshotApp
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
 (void)app;(void)options;
 @try {
  NSString *bundle=NSBundle.mainBundle.bundleIdentifier;
  [NSUserDefaults.standardUserDefaults removePersistentDomainForName:bundle];
  Beat4ViewController *vc=[Beat4ViewController new];NSError *error=nil;
  AudioComponentDescription desc={kAudioUnitType_MusicDevice,'bt04','B4MT',0,0};
  Beat4AudioUnit *unit=(Beat4AudioUnit*)[vc createAudioUnitWithComponentDescription:desc error:&error];
  assert(unit && !error);
  __block BOOL moving=NO, musicalReady=NO, transportReady=YES;__block double beat=0,hostBPM=128;
  unit.musicalContextBlock=^BOOL(double *tempo,double *num,NSInteger *den,double *position,NSInteger *offset,double *downbeat){
   if(tempo)*tempo=hostBPM;if(num)*num=4;if(den)*den=4;if(position)*position=beat;
   if(offset)*offset=0;if(downbeat)*downbeat=std::floor(beat/4)*4;return musicalReady;
  };
  unit.transportStateBlock=^BOOL(AUHostTransportStateFlags *flags,double *sample,double *start,double *end){
   if(flags)*flags=moving?AUHostTransportStateMoving:(AUHostTransportStateFlags)0;
   if(sample)*sample=beat*48000*60/128;if(start)*start=0;if(end)*end=0;return transportReady;
  };
  NSMutableArray *messages=[NSMutableArray new],*relayMessages=[NSMutableArray new],*ledMessages=[NSMutableArray new],*songStates=[NSMutableArray new];
  NSMutableData *openingChallengeBytes=[NSMutableData data];
  unit.MIDIOutputEventBlock=^OSStatus(AUEventSampleTime time,uint8_t cable,NSInteger length,const uint8_t *bytes){
   if(captureOpening(cable,length,bytes,openingChallengeBytes))return noErr;
   NSMutableArray *data=[NSMutableArray new];for(NSInteger i=0;i<length;++i)[data addObject:@(bytes[i])];
   if(cable==4 && bytes[0]!=0xEF)return noErr;
   [(cable==4?songStates:cable==3?ledMessages:cable==2?relayMessages:messages) addObject:@{@"sample":@(time),@"cable":@(cable),@"bytes":data}];
   return noErr;
  };
  assert([unit allocateRenderResourcesAndReturnError:&error] && !error);
  AUInternalRenderBlock render=unit.internalRenderBlock;
  __block const AURenderEvent *input=nullptr;
  void (^tick)(void)=^{
   float samples[256]={};AudioBufferList buffers{};buffers.mNumberBuffers=1;
   buffers.mBuffers[0]={2,sizeof(samples),samples};
   AudioTimeStamp stamp{};stamp.mFlags=kAudioTimeStampSampleTimeValid;stamp.mSampleTime=beat*48000*60/128;
   AudioUnitRenderActionFlags flags=0;
   assert(render(&flags,&stamp,128,0,&buffers,input,nil)==noErr);
  };
  assert([[unit songForProgram:0][@"title"] isEqual:@"Acid"]);
  assert([[unit songForProgram:17][@"bpm"] intValue]==128);
  assert([unit.setSnapshot[@"cursor"] intValue]==9);
  assert([unit.setSnapshot[@"slots"][2] intValue]==49);
  provisionSnapshotLineage(unit,unit.fullStateForDocument);
  tick();assert(songStates.count==0&&unit.currentProgram<0);
  musicalReady=YES;
  void (^completeOpening)(void)=^{
   finishSnapshotOpening(unit,openingChallengeBytes,^(const AURenderEvent* e){input=e;tick();input=nullptr;});
  };
  completeOpening();assert(unit.currentProgram==0);
  assert(songStates.count==1 && [songStates.firstObject[@"bytes"] isEqual:(@[@239,@0,@127])]);
  assert(messages.count>=1 && [messages[0][@"bytes"] isEqual:(@[@207,@0])]);
  self.window=[[UIWindow alloc]initWithFrame:CGRectMake(0,0,1024,768)];self.window.rootViewController=vc;
  [self.window makeKeyAndVisible];
  [vc setValue:@2 forKey:@"page"];[vc updateDisplay:nil];
  NSArray<UIButton*> *validatedPads=[vc valueForKey:@"pads"];
  assert([validatedPads[49-33].currentTitle isEqualToString:@"SPEED"]);
  assert([validatedPads[50-33].currentTitle isEqualToString:@"MAUDIT"]);
  assert([validatedPads[57-33].currentTitle isEqualToString:@"SPEED"]);
  [vc.view layoutIfNeeded];
  UIButton *subButton=[vc valueForKey:@"noteButton"];
  UIButton *rackButton=[vc valueForKey:@"rackButton"];
  UIButton *floorButton=[vc valueForKey:@"floorButton"];
  assert(subButton.menu.children.count==24 && rackButton.menu.children.count==8 && floorButton.menu.children.count==5);
  assert(CGRectGetMidY(subButton.frame)==CGRectGetMidY(rackButton.frame));
  assert(CGRectGetMidY(rackButton.frame)==CGRectGetMidY(floorButton.frame));
  assert(CGRectGetMaxX(rackButton.frame)<CGRectGetMinX(floorButton.frame));
  assert(CGRectGetMaxX(floorButton.frame)<=CGRectGetWidth(vc.view.bounds));
  NSDictionary *initialState=unit.fullStateForDocument;
  NSMutableDictionary *floorSession=[initialState mutableCopy];
  floorSession[@"BEAT4FloorSessionID"]=@"snapshot-floor-session";
  [openingChallengeBytes setLength:0];unit.fullStateForDocument=floorSession;
  completeOpening();
  [unit saveKoalaValue:@3 key:@"floor" program:0];
  assert([[unit songForProgram:0][@"floor"] intValue]==3);
  [openingChallengeBytes setLength:0];unit.fullStateForDocument=floorSession;
  completeOpening();
  assert([[unit songForProgram:0][@"floor"] intValue]==3);

  NSMutableDictionary *emptyState=[unit.fullStateForDocument mutableCopy];
  emptyState[@"BEAT4ConfigurationJSON"]=[@"{\"format\":\"BEAT4_CONFIG\",\"version\":1,\"songs\":[],\"set\":{\"slots\":[null,null,null,null,null,null,null,null,null,null]}}" dataUsingEncoding:NSUTF8StringEncoding];
  [openingChallengeBytes setLength:0];unit.fullStateForDocument=emptyState;
  completeOpening();
  [messages removeAllObjects];[relayMessages removeAllObjects];
  [unit selectProgram:7];tick();assert(unit.currentProgram==7 && messages.count==1);
  assert([songStates.lastObject[@"bytes"] isEqual:(@[@239,@7,@127])]);
  NSArray *expectedPC=@[@207,@7];
  assert([messages[0][@"cable"] intValue]==1 && [messages[0][@"bytes"] isEqual:expectedPC]);
  // A routed Mozaic incident must reach the report without producing MIDI control.
  alignas(AURenderEvent) uint8_t incidentBytes[sizeof(AURenderEvent)+9]{};
  auto *incidentEvent=new (incidentBytes) AURenderEvent{};
  incidentEvent->MIDI.eventType=AURenderEventMIDI;
  incidentEvent->MIDI.length=9;
  void (^sendIncident)(uint8_t,int)=^(uint8_t kind,int payload){
   const uint8_t bytes[]{0xF0,0x7D,66,52,1,kind,uint8_t(payload%128),uint8_t(payload/128),0xF7};
   std::memcpy(reinterpret_cast<uint8_t*>(incidentEvent)+offsetof(AUMIDIEvent,data),bytes,sizeof(bytes));
   input=incidentEvent;tick();input=nullptr;
  };
  const auto outputBeforeIncident=messages.count;
  sendIncident(5,1518);sendIncident(6,1);sendIncident(1,0);sendIncident(2,466);sendIncident(3,1);
  assert(messages.count==outputBeforeIncident);
  NSString *incidentReport=[unit captureIncident];
  assert([incidentReport containsString:@"Session AUM V15.18"]);
  assert([incidentReport containsString:@"PB WET 466 · commande fader"]);
  assert([incidentReport containsString:@"rebond CC19"]);
  assert([unit.savedIncidents.lastObject isEqualToString:incidentReport]);
  [unit saveSongBPM:117 program:6];
  assert([[[unit songForProgram:6] objectForKey:@"bpm"] doubleValue]==117);
  assert([[[unit songForProgram:7] objectForKey:@"bpm"] doubleValue]==0);
  [unit saveSongTitle:@"R10 NATIVE TEST"];[unit saveSongBPM:135];[unit saveSongSubNote:5];
  [unit previewRamp:3 enabled:NO program:7 apply:NO];
  tick();
  assert(([ledMessages.lastObject[@"bytes"] isEqual:@[@158,@62,@127]]));
  AURenderEvent rampPress{};
  rampPress.MIDI.eventType=AURenderEventMIDI;
  rampPress.MIDI.length=3;
  rampPress.MIDI.data[0]=0x9E;
  rampPress.MIDI.data[1]=26;
  rampPress.MIDI.data[2]=127;
  const auto beforeRampPress=messages.count;
  input=&rampPress;tick();input=nullptr;
  assert(messages.count==beforeRampPress && unit.currentProgram==7);
  assert(([ledMessages.lastObject[@"bytes"] isEqual:@[@142,@62,@0]]));
  NSDictionary *xoneRamp=[unit rampForProgram:7];
  assert([xoneRamp[@"enabled"] boolValue] && [xoneRamp[@"temporary"] boolValue] && [xoneRamp[@"bars"] intValue]==3);
  [unit previewRamp:3 enabled:YES program:7 apply:NO];
  [unit saveRelayEnabled:YES bars:5 fade:2 program:7];
  assert([unit relayForProgram:7][@"enabled"]&&[[unit relayForProgram:7][@"bars"] intValue]==5);
  assert([[unit rampForProgram:7][@"temporary"] boolValue]);
  assert(![unit songForProgram:7][@"rampBars"]||[[unit songForProgram:7][@"rampBars"] intValue]!=3);
  auto relayState=unit.fullStateForDocument;Beat4AudioUnit *relayRestored=[[Beat4AudioUnit alloc]initWithComponentDescription:desc options:0 error:&error];
  assert(relayRestored&&!error);relayRestored.fullStateForDocument=relayState;
  assert([[relayRestored relayForProgram:7][@"bars"] intValue]==5&&[[relayRestored relayForProgram:7][@"fade"] intValue]==2);
  [unit saveRelayEnabled:NO bars:5 fade:2 program:7];
  assert(![[unit relayForProgram:7][@"enabled"] boolValue]&&[[unit relayForProgram:7][@"fade"] intValue]==2);
  // STOP + PCH loads the next song without emitting a RELAY transition.
  const NSUInteger stoppedRelayCount=relayMessages.count;
  [unit selectProgram:6];tick();
  [unit saveRelayEnabled:YES bars:12 fade:9 program:7];
  assert(![[unit relayForProgram:7][@"enabled"] boolValue]&&[[unit relayForProgram:7][@"bars"] intValue]==5&&[[unit relayForProgram:7][@"fade"] intValue]==2);
  [unit selectProgram:7];tick();
  for(NSUInteger n=stoppedRelayCount;n<relayMessages.count;++n)assert([relayMessages[n][@"bytes"][6] intValue]==1);
  assert([unit.transportSnapshot[@"relayTransitions"] intValue]==0);
  // Existing assertions concern only the unchanged legacy outputs.
  [messages removeObjectsInRange:NSMakeRange(1,messages.count-1)];
  [unit setCycleSteps:32];[unit saveCurrentCycle];
  // EDIT can browse the ten positions and assign without changing the active PC.
  [vc.view layoutIfNeeded];
  [vc updateDisplay:nil];
  NSArray<UIButton*> *miniForEdit=[vc valueForKey:@"setPads"];
  UIButton *editor=[vc valueForKey:@"setEditButton"];
  UIButton *songControl=[vc valueForKey:@"songButton"];
  [editor sendActionsForControlEvents:UIControlEventTouchUpInside];
  NSArray<UIButton*> *programPads=[vc valueForKey:@"pads"];
  for(int index=8;index<10;++index){
   UIButton *pad=miniForEdit[index];
   CGPoint center=[pad convertPoint:CGPointMake(CGRectGetMidX(pad.bounds),CGRectGetMidY(pad.bounds)) toView:vc.view];
   assert([vc.view hitTest:center withEvent:nil]==pad);
   [pad sendActionsForControlEvents:UIControlEventTouchUpInside];
   [programPads[index+6] sendActionsForControlEvents:UIControlEventTouchUpInside];
   tick();[vc updateDisplay:nil];
   NSArray *assigned=unit.setSnapshot[@"slots"];
   assert([assigned[index] intValue]==index+6);
   assert([songControl.currentTitle isEqualToString:@"UNKNOWN"]);
   assert(unit.currentProgram==7);
   assert(messages.count==1);
   NSString *name=[NSString stringWithFormat:@"Recette %d",index+1];
   [unit saveSongTitle:name program:index+6];[vc updateDisplay:nil];
   assert([songControl.currentTitle isEqualToString:name]);
   assert([unit.currentSong[@"title"] isEqualToString:@"R10 NATIVE TEST"]);
   [unit saveSongTitle:@"" program:index+6];
  }
  assert([unit.setSnapshot[@"slots"][8] intValue]==14);
  assert([unit.setSnapshot[@"slots"][9] intValue]==15);
  [miniForEdit[8] sendActionsForControlEvents:UIControlEventTouchUpInside];tick();
  assert([unit.setSnapshot[@"slots"][8] intValue]==14);
  [unit assignSetPosition:8 program:-1];
  [unit assignSetPosition:9 program:-1];
  tick();
  [editor sendActionsForControlEvents:UIControlEventTouchUpInside];
  moving=YES;beat=1;tick();[unit selectProgram:39];tick();
  assert([unit.transportSnapshot[@"selectedPC"] intValue]==39 && messages.count==1);
  NSString *directory=[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/R10"];
  [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:&error];
  assert(!error);
  const CGSize sizes[]={{720,400},{667,375},{1024,768},{390,844}};
  for(CGSize size:sizes){
   for(int page=0;page<3;++page){
    [vc setValue:@(page) forKey:@"page"];
    vc.view.frame=CGRectMake(0,0,size.width,size.height);
    [vc.view setNeedsLayout];[vc.view layoutIfNeeded];
    [vc updateDisplay:nil];
    UIButton *relayToggle=[vc valueForKey:@"relayToggle"],*relayFade=[vc valueForKey:@"relayFade"],*relayDuration=[vc valueForKey:@"relayDuration"];
    assert(!relayFade.enabled&&[relayDuration.currentTitle isEqual:@"5"]);
    [relayToggle sendActionsForControlEvents:UIControlEventTouchUpInside];[vc updateDisplay:nil];assert(relayFade.enabled);
    [relayToggle sendActionsForControlEvents:UIControlEventTouchUpInside];[vc updateDisplay:nil];assert(!relayFade.enabled);
    assert(CGRectGetMaxX(relayFade.frame)<=size.width+0.1&&CGRectGetMaxY(relayFade.frame)<=size.height);
    assert([[vc valueForKey:@"modeControl"] clipsToBounds]);
    assert(std::abs(((UISegmentedControl*)[vc valueForKey:@"modeControl"]).bounds.size.height-32)<.01);
    UISlider *slider=[vc valueForKey:@"levelSlider"];
    CGFloat trackCenter=CGRectGetMidY(slider.frame);
    auto capCenter=[](UIView *v,UIFont *font){
      return CGRectGetMidY(v.frame)+(font.ascender+font.descender-font.capHeight)/2;
    };
    UIButton *kick=[vc valueForKey:@"kickButton"],*note=[vc valueForKey:@"noteButton"];
    UILabel *sub=[vc valueForKey:@"subLabel"],*level=[vc valueForKey:@"levelLabel"];
    CGFloat textCenter=capCenter(kick,kick.titleLabel.font);
    UILabel *rackLabel=[vc valueForKey:@"rackLabel"],*floorLabel=[vc valueForKey:@"floorLabel"];
    const CGFloat songCenter=capCenter(sub,sub.font);
    assert(std::abs(capCenter(note,note.titleLabel.font)-songCenter)<.01);
    assert(std::abs(capCenter(rackLabel,rackLabel.font)-songCenter)<.01);
    assert(std::abs(capCenter(floorLabel,floorLabel.font)-songCenter)<.01);
    assert(std::abs(capCenter(rackButton,rackButton.titleLabel.font)-songCenter)<.01);
    assert(std::abs(capCenter(floorButton,floorButton.titleLabel.font)-songCenter)<.01);
    assert(CGRectGetMaxX(floorButton.frame)<=size.width+0.1);
    assert(CGRectGetMaxY(floorButton.frame)<=size.height+0.1);
    assert(std::abs(capCenter(level,level.font)-trackCenter)<.01);
    if(size.width>size.height)assert(std::abs(textCenter-trackCenter)<.01);
    UILabel *title=[vc valueForKey:@"host"];
    CGPoint target=CGPointMake(CGRectGetMidX(title.bounds),-8);
    assert([vc.view hitTest:[title convertPoint:target toView:vc.view] withEvent:nil]==title);
    NSArray<UIButton*> *pads=[vc valueForKey:@"pads"];assert(pads.count==32);
    UILabel *header=[vc valueForKey:@"pgLabel"];
    assert([header.text containsString:@"ACTIVE PC 08"] && [header.text containsString:@"SELECTED 40"]);
    if(page>0){
     for(UIButton *pad in pads){
      int pc=(page-1)*32+(int)pad.tag;
      assert(!pad.hidden);
      if(pc==7){assert([pad.accessibilityLabel containsString:@"ACTIF"]);assert([pad.currentTitle isEqual:@"R10 NATIVE TEST"]);}
      else assert(([pad.currentTitle isEqual:[NSString stringWithFormat:@"%02d",pc+1]]));
      if(pc==39)assert([pad.accessibilityLabel containsString:@"EN ATTENTE"]);
      CGFloat r=0,g=0,b=0,a=0;assert([pad.backgroundColor getRed:&r green:&g blue:&b alpha:&a]);
      if(pc==7)assert(std::abs(r-60./255)<.01&&std::abs(g-145./255)<.01);
      else assert(r<.15&&g<.15);
     }
    }
    UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat defaultFormat];format.scale=1;
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc]initWithSize:size format:format];
    UIImage *image=[renderer imageWithActions:^(UIGraphicsImageRendererContext *context){[vc.view.layer renderInContext:context.CGContext];}];
    NSString *file=[NSString stringWithFormat:@"%@/%.0fx%.0f_page%d.png",directory,size.width,size.height,page];
    assert([UIImagePNGRepresentation(image) writeToFile:file atomically:YES]);
   }
  }
  // FIX-03/04: title cycle is visual only; eight fixed mini-pads on title row.
  [vc setValue:@0 forKey:@"page"];[vc updateDisplay:nil];
  NSDictionary *before=unit.transportSnapshot;
  UILabel *viewTitle=[vc valueForKey:@"host"];
  for(int i=0;i<3;++i){
   UITapGestureRecognizer *tap=(UITapGestureRecognizer*)viewTitle.gestureRecognizers.firstObject;
   assert([viewTitle pointInside:CGPointMake(CGRectGetWidth(viewTitle.bounds)/2,-8) withEvent:nil]);
   [vc performSelector:@selector(nextView:) withObject:tap];
   assert([viewTitle.text isEqualToString:(i==0?@"PC 01–32":i==1?@"PC 33–64":@"MÉTRONOME")]);
   assert([[vc valueForKey:@"canvas"] valueForKey:@"showBars"] &&
          [[[vc valueForKey:@"canvas"] valueForKey:@"showBars"] boolValue]==(i==2));
  }
  assert([[vc valueForKey:@"page"] intValue]==0);
  assert([unit.transportSnapshot[@"pg"] isEqual:before[@"pg"]]);
  assert([unit.transportSnapshot[@"selectedPC"] isEqual:before[@"selectedPC"]]);
  assert([unit.transportSnapshot[@"moving"] isEqual:before[@"moving"]]);
  NSArray<UIButton*> *mini=[vc valueForKey:@"setPads"];assert(mini.count==10);
  for(UIButton *pad in mini){
   assert(!pad.hidden && pad.frame.size.height>=viewTitle.font.capHeight);
   assert(CGRectGetMinX(pad.frame)>=CGRectGetMaxX(viewTitle.frame));
  }
  [editor sendActionsForControlEvents:UIControlEventTouchUpInside];
  assert(![[vc valueForKey:@"setEditing"] boolValue] && [vc valueForKey:@"editWarningColor"]);
  [vc setValue:@0 forKey:@"page"];[vc updateDisplay:nil];
  AURenderEvent event{};event.head.eventType=AURenderEventMIDI;event.head.eventSampleTime=AUEventSampleTimeImmediate;
  event.MIDI.length=2;event.MIDI.data[0]=0xCF;event.MIDI.data[1]=103;input=&event;tick();
  assert(unit.currentProgram==7 && ![unit.transportSnapshot[@"uncertain"] boolValue] && messages.count==1);
  assert([songStates.lastObject[@"bytes"] isEqual:(@[@239,@7,@39])]);
  input=nullptr;beat=3.99;tick();assert(unit.currentProgram==7);
  beat=4;tick();assert(unit.currentProgram==7 && messages.count==1);
  beat=8;tick();assert(unit.currentProgram==39 && messages.count==1);
  assert([songStates.lastObject[@"bytes"] isEqual:(@[@239,@39,@127])]);
  input=&event;
  event.MIDI.data[1]=39;tick();assert(unit.currentProgram==39 && messages.count==1);input=nullptr;
  [unit requestTransportToggle];tick();tick();
  NSArray *stopPress=@[@191,@111,@127],*stopRelease=@[@191,@111,@0];
  assert(messages.count==3 && [messages[1][@"bytes"] isEqual:stopPress] && [messages[2][@"bytes"] isEqual:stopRelease]);
  moving=NO;[unit requestTransportToggle];tick();tick();
  NSArray *playPress=@[@191,@110,@127],*playRelease=@[@191,@110,@0];
  assert(messages.count==5 && [messages[3][@"bytes"] isEqual:playPress] && [messages[4][@"bytes"] isEqual:playRelease]);
  // Stored BPMs use the full range, including values skipped by CC118.
  NSData *named=[@"{\"format\":\"BEAT4_CONFIG\",\"version\":1,\"songs\":[{\"song\":1,\"name\":\"A\"},{\"song\":2,\"name\":\"B\"},{\"song\":3,\"name\":\"C\"},{\"song\":12,\"name\":\"RAMP\",\"rampBars\":1}]}" dataUsingEncoding:NSUTF8StringEncoding];
  assert([unit importConfigurationData:named error:&error]);
  for(int pc=0;pc<3;++pc){
   const int bpm=pc==0?20:pc==1?97:240;
   const NSUInteger before=messages.count;
   [unit saveSongBPM:bpm program:pc];tick();assert(messages.count==before);
   assert([[unit songForProgram:pc][@"bpm"] intValue]==bpm);
   [unit selectProgram:pc];tick();assert(messages.count==before+2);
   assert([messages[before][@"cable"] intValue]==1);
   assert(([messages[before][@"bytes"] isEqual:@[@207,@(pc)]]));
   const int bend=beat4::tempoPitchBend14(bpm);
   assert([messages[before+1][@"cable"] intValue]==0);
   assert(([messages[before+1][@"bytes"] isEqual:@[@238,@(bend&127),@(bend>>7)]]));
   tick();assert(messages.count==before+2);
  }
  [unit previewRamp:2 enabled:YES program:0 apply:NO];
  [unit previewRamp:4 enabled:NO program:1 apply:NO];
  assert([[unit rampForProgram:0][@"bars"] intValue]==2);
  assert([[unit rampForProgram:1][@"bars"] intValue]==4);
  [unit saveRampForProgram:0];
  assert(![[unit rampForProgram:0][@"temporary"] boolValue]);
  assert([[unit rampForProgram:1][@"temporary"] boolValue]);
  const NSUInteger beforeUnknown=messages.count;
  [unit selectProgram:3];tick();assert(messages.count==beforeUnknown+1); // PC only
  // Real single-byte render events from Circuit. Host changes are applied
  // separately, reproducing the delay between a CC request and its observation.
  moving=YES;tick(); // acknowledge the preceding local START
  const NSUInteger beforeTransport=messages.count;
  event.MIDI.length=1;event.MIDI.data[0]=0xFC;input=&event;
  tick();tick();tick(); // duplicate STOP before acknowledgement: one press/release
  assert(messages.count==beforeTransport+2);
  assert([messages[beforeTransport][@"cable"] intValue]==0);
  assert([messages[beforeTransport][@"bytes"] isEqual:stopPress]);
  assert([messages[beforeTransport+1][@"bytes"] isEqual:stopRelease]);
  moving=NO;tick();tick();assert(messages.count==beforeTransport+2);
  event.MIDI.data[0]=0xFA;tick();tick();tick();
  assert(messages.count==beforeTransport+4);
  assert([messages[beforeTransport+2][@"bytes"] isEqual:playPress]);
  assert([messages[beforeTransport+3][@"bytes"] isEqual:playRelease]);
  moving=YES;tick();tick(); // simulated Circuit echo after AUM START
  event.MIDI.data[0]=0xFB;tick(); // continue while already playing
  event.MIDI.data[0]=0xF8;for(int n=0;n<100;++n)tick();
  assert(messages.count==beforeTransport+4); // no clock/transport echo on either cable
  input=nullptr;
  NSDictionary *diagnostic=unit.transportSnapshot;
  assert([diagnostic[@"receivedStart"] intValue]==6 && [diagnostic[@"receivedStop"] intValue]==5);
  assert([diagnostic[@"sentTransport"] intValue]==4 && [diagnostic[@"lastRealtime"] intValue]==0xFB);
  assert([diagnostic[@"awaitingTransport"] intValue]==-1);
  for(NSDictionary *message in messages){
   NSArray *bytes=message[@"bytes"];
   if(([bytes[0] intValue]&0xF0)==0xE0)assert([bytes[0] intValue]==0xEE&&[message[@"cable"] intValue]==0); // no pitch bend on either output
  }
  // Native AU regression: selection starts tempo during queue and SAVE edits ACTIVE.
  input=nullptr;moving=NO;tick();[unit selectProgram:10];tick();
  [unit saveSongBPM:148 program:11];
  moving=YES;beat=33;tick();[unit selectProgram:11];tick();
  assert(unit.currentProgram==10 && [unit.transportSnapshot[@"selectedPC"] intValue]==11);
  [unit setCycleSteps:32];[unit saveCurrentCycle];
  assert([[unit songForProgram:10][@"steps"] intValue]==32);
  assert(![unit songForProgram:11][@"steps"] || [[unit songForProgram:11][@"steps"] intValue]==16);
  const NSUInteger rampBefore=messages.count;beat=35;tick();
  assert(messages.count==rampBefore && unit.currentProgram==10);
  beat=36;tick();assert(unit.currentProgram==11); // queued under active default16 before SAVE
  assert(messages.count==rampBefore+2);
  beat=38;tick();
  const int middle=beat4::tempoPitchBend14(141.75);
  assert(([messages.lastObject[@"bytes"] isEqual:@[@238,@(middle&127),@(middle>>7)]]));
  beat=40;tick();const int target=beat4::tempoPitchBend14(148);
  assert(([messages.lastObject[@"bytes"] isEqual:@[@238,@(target&127),@(target>>7)]]));
  beat=41;tick();
  [unit selectProgram:12];tick();[unit setCycleSteps:16];[unit saveCurrentCycle];
  assert([[unit songForProgram:11][@"steps"] intValue]==16);
  beat=44;tick();assert(unit.currentProgram==12);
  // Native selector really exposes16/32, never the obsolete0/1/2.
  [vc updateDisplay:nil];UISegmentedControl *cycles=[vc valueForKey:@"modeControl"];
  assert(cycles.numberOfSegments==2 && [[cycles titleForSegmentAtIndex:0] isEqual:@"16"] && [[cycles titleForSegmentAtIndex:1] isEqual:@"32"]);
  assert(cycles.selectedSegmentIndex==0);
  moving=NO;tick();[unit selectProgram:10];tick();[vc updateDisplay:nil];
  assert(cycles.selectedSegmentIndex==1); // recall explicit32 when returning to the active project

  // SET AU path: stopped PC/BPM before START, repeated NEXT, replacement and STOP.
  moving=NO;beat=0;tick();
  [unit assignSetPosition:1 program:0];[unit assignSetPosition:3 program:1];
  [unit assignSetPosition:5 program:0];[unit assignSetPosition:6 program:2];
  [unit setEnabled:YES];[unit selectSetPosition:1];tick();
  NSUInteger setBefore=messages.count;
  [unit requestPlayGestureLong:NO];tick();tick();
  assert(unit.currentProgram==0 && [unit.setSnapshot[@"cursor"] intValue]==1);
  assert(messages.count==setBefore+2);
  assert([messages[setBefore][@"bytes"] isEqual:playPress]);
  vc.view.frame=CGRectMake(0,0,1024,768);[vc.view setNeedsLayout];[vc.view layoutIfNeeded];[vc updateDisplay:nil];
  UIGraphicsImageRenderer *setRenderer=[[UIGraphicsImageRenderer alloc]initWithSize:vc.view.bounds.size];
  UIImage *setImage=[setRenderer imageWithActions:^(UIGraphicsImageRendererContext *context){[vc.view.layer renderInContext:context.CGContext];}];
  assert([UIImagePNGRepresentation(setImage) writeToFile:[directory stringByAppendingPathComponent:@"SET_ON_1024x768.png"] atomically:YES]);
  for(UIButton *pad in mini)assert(!pad.hidden);
  moving=YES;beat=1;tick();
  setBefore=messages.count;
  [unit requestPlayGestureLong:NO];tick();
  [unit requestPlayGestureLong:NO];tick();
  assert([unit.transportSnapshot[@"selectedPC"] intValue]==0);
  assert([unit.setSnapshot[@"cursor"] intValue]==1);
  for(NSUInteger i=setBefore;i<messages.count;++i)
   assert(![messages[i][@"bytes"] isEqual:playPress]);
  // External queued PC replaces pending SET and does not move cursor.
  event.MIDI.length=2;event.MIDI.data[0]=0xCF;event.MIDI.data[1]=66;input=&event;tick();input=nullptr;
  assert([unit.transportSnapshot[@"selectedPC"] intValue]==2 && [unit.setSnapshot[@"cursor"] intValue]==1);
  [unit requestPlayGestureLong:NO];tick();assert([unit.transportSnapshot[@"selectedPC"] intValue]==1);
  beat=3.99;tick();assert(unit.currentProgram==0);
  beat=4;tick();assert(unit.currentProgram==1 && [unit.setSnapshot[@"cursor"] intValue]==3);
  [unit requestPlayGestureLong:NO];tick();[unit requestPlayGestureLong:YES];tick();tick();
  assert([unit.transportSnapshot[@"selectedPC"] intValue]==-1);
  beat=8;tick();assert(unit.currentProgram==1);
  // Independent external-request cable must use the same quantized queue.
  [unit selectSetPosition:3];tick();
  event.MIDI.length=2;event.MIDI.cable=1;event.MIDI.data[0]=0xCF;event.MIDI.data[1]=2;input=&event;
  setBefore=messages.count;tick();input=nullptr;event.MIDI.cable=0;
  assert(unit.currentProgram==1 && [unit.transportSnapshot[@"selectedPC"] intValue]==2);
  assert([unit.setSnapshot[@"cursor"] intValue]==3);
  assert(messages.count==setBefore);
  beat=12;tick();assert(unit.currentProgram==2);
  assert([messages[setBefore][@"bytes"] isEqual:(@[@207,@2])]);
  // RESET from an intermediate pad: immediate published cursor + visible marker,
  // no transport/PC output, both ON and OFF; sparse first slot is index 1.
  for(NSNumber *enabled in @[@YES,@NO]){
   [unit setEnabled:enabled.boolValue];[unit selectSetPosition:3];tick();
   NSUInteger count=messages.count;
   NSInteger active=unit.currentProgram,queued=[unit.transportSnapshot[@"selectedPC"] integerValue];
   [unit resetSetCache];tick();[vc updateDisplay:nil];
   assert([unit.setSnapshot[@"cursor"] intValue]==1);
   assert(unit.currentProgram==active && [unit.transportSnapshot[@"selectedPC"] integerValue]==queued);
   assert(messages.count==count);
   assert([mini[1].accessibilityLabel containsString:@"curseur"]);
   assert(![mini[3].accessibilityLabel containsString:@"curseur"]);
  }
  [unit setEnabled:YES];tick();
  // RESET exactly at terminal boundary: queue first then reset -> first on PLAY.
  [unit selectSetPosition:6];tick();beat=16;[unit resetSetCache];tick();
  assert(unit.currentProgram==2 && [unit.setSnapshot[@"cursor"] intValue]==1);
  [unit resetSetCache];[unit requestPlayGestureLong:NO];tick();assert([unit.transportSnapshot[@"selectedPC"] intValue]==0);
  [unit setEnabled:NO];tick();assert([unit.transportSnapshot[@"selectedPC"] intValue]==0);
  for(int i=0;i<beat4::kSetCount;++i)[unit assignSetPosition:i program:-1];tick();
  assert(![unit.setSnapshot[@"on"] boolValue] && [unit.transportSnapshot[@"selectedPC"] intValue]==0);
  beat=20;tick();assert(unit.currentProgram==0);

  // SET-009: with an active SONG outside SET, load cursor PC/BPM before START.
  moving=NO;tick();[unit assignSetPosition:0 program:1];[unit setEnabled:YES];tick();
  NSUInteger beforeStoppedSetPlay=messages.count;
  // Accessible activation has no preceding TouchDown and still requests short PLAY.
  UIButton *playControl=[vc valueForKey:@"playButton"];
  [playControl sendActionsForControlEvents:UIControlEventTouchUpInside];tick();
  assert(unit.currentProgram==1 && [messages[beforeStoppedSetPlay][@"bytes"] isEqual:(@[@207,@1])]);
  assert([messages.lastObject[@"bytes"] isEqual:playPress]);
  // Long STOP must override a START not yet acknowledged by the host.
  setBefore=messages.count;[unit requestPlayGestureLong:YES];tick();tick();tick();
  BOOL foundStop=NO;for(NSUInteger i=setBefore;i<messages.count;++i)
   if([messages[i][@"bytes"] isEqual:stopPress])foundStop=YES;
  assert(foundStop && !moving);

  // Real XONE byte shape from the archived integration, not a CC assumption.
  moving=YES;tick();[unit requestPlayGestureLong:NO];tick();
  event.MIDI.length=3;event.MIDI.data[0]=0x9E;event.MIDI.data[1]=12;event.MIDI.data[2]=127;input=&event;
  setBefore=messages.count;tick();input=nullptr;
  assert(messages.count==setBefore); // no NEXT at press
  for(int i=0;i<210;++i)tick();
  event.MIDI.data[2]=0;input=&event;tick();input=nullptr;tick();
  assert([unit.transportSnapshot[@"selectedPC"] intValue]==-1);
  assert([messages[messages.count-2][@"bytes"] isEqual:stopPress]);
  moving=NO;tick();event.MIDI.data[2]=127;input=&event;setBefore=messages.count;tick();
  assert(messages.count==setBefore);
  event.MIDI.data[0]=0x8E;event.MIDI.data[2]=0;tick();input=nullptr;tick();
  assert([messages[messages.count-2][@"bytes"] isEqual:playPress]);
  // Autosave restores the saved SET position and enable flag, without restoring transport.
  [unit performSelector:@selector(persistSetSnapshot)];
  Beat4AudioUnit *restored=[[Beat4AudioUnit alloc]initWithComponentDescription:desc options:0 error:&error];
  assert([restored.setSnapshot[@"slots"] isEqual:unit.setSnapshot[@"slots"]]);
  assert([restored.setSnapshot[@"cursor"] isEqual:unit.setSnapshot[@"cursor"]]);
  assert([restored.setSnapshot[@"on"] isEqual:unit.setSnapshot[@"on"]]);
  assert([restored.setSnapshot[@"restart"] isEqual:unit.setSnapshot[@"restart"]]);
  assert([restored.transportSnapshot[@"selectedPC"] intValue]==-1 && ![restored.transportSnapshot[@"moving"] boolValue]);

  // Portable bank + SET: same API as the native JSON picker and AU state.
  error=nil;
  Beat4AudioUnit *bank=[[Beat4AudioUnit alloc]initWithComponentDescription:desc options:0 error:&error];
  assert(bank&&!error);
  NSDictionary *payload=@{@"format":@"BEAT4_CONFIG",@"version":@1,
    @"songs":@[@{@"song":@1,@"name":@"PORTABLE",@"bpm":@137,@"sub":@"Do#",@"steps":@32},@{@"song":@64,@"bpm":@240,@"sub":@"Ré"}],
    @"set":@{@"slots":@[@1,[NSNull null],@64,[NSNull null],[NSNull null],[NSNull null],[NSNull null],[NSNull null]],@"on":@YES}};
  NSData *config=[NSJSONSerialization dataWithJSONObject:payload options:0 error:&error];
  NSDictionary *summary=[bank previewConfigurationData:config error:&error];
  assert([summary[@"songs"] intValue]==2&&[summary[@"set"] boolValue]);
  assert([bank importConfigurationData:config error:&error]&&!error);
  assert([[bank songForProgram:0][@"title"] isEqual:@"PORTABLE"]&&[[bank songForProgram:0][@"sub"] intValue]==1);
  assert([[bank songForProgram:63][@"bpm"] intValue]==240&&[[bank songForProgram:63][@"sub"] intValue]==2);
  NSDictionary *portable=bank.fullStateForDocument;
  assert([portable[@"BEAT4ConfigurationJSON"] isKindOfClass:NSData.class]);
  // AU state must remain a valid property list (JSON nulls live inside NSData).
  assert([NSPropertyListSerialization dataWithPropertyList:portable format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error]);
  Beat4AudioUnit *bankRestored=[[Beat4AudioUnit alloc]initWithComponentDescription:desc options:0 error:&error];
  NSData *extra=[@"{\"format\":\"BEAT4_CONFIG\",\"version\":1,\"songs\":[{\"song\":61,\"name\":\"ONLY_LOCAL\"}]}" dataUsingEncoding:NSUTF8StringEncoding];
  assert([bankRestored importConfigurationData:extra error:&error]);
  provisionSnapshotLineage(bankRestored,portable);
  assert(![[bankRestored songForProgram:60][@"title"] isEqual:@"ONLY_LOCAL"]);
  assert([bankRestored.setSnapshot[@"on"] boolValue]);
  assert([bankRestored.setSnapshot[@"cursor"] intValue]==0&&[bankRestored.setSnapshot[@"slots"][2] intValue]==63);
  // Partial import keeps fields and songs absent from the file.
  NSData *partial=[@"{\"format\":\"BEAT4_CONFIG\",\"version\":1,\"songs\":[{\"song\":1,\"name\":\"RENAMED\"}]}" dataUsingEncoding:NSUTF8StringEncoding];
  assert([bankRestored importConfigurationData:partial error:&error]);
  assert([[bankRestored songForProgram:0][@"bpm"] intValue]==137&&[[bankRestored songForProgram:0][@"steps"] intValue]==32);
  assert([[bankRestored songForProgram:63][@"bpm"] intValue]==240);
  NSData *beforeBad=[bankRestored exportConfigurationData:&error];
  error=nil;assert(![bankRestored importConfigurationData:[@"{}" dataUsingEncoding:NSUTF8StringEncoding] error:&error]&&error);
  error=nil;assert([[bankRestored exportConfigurationData:&error] isEqual:beforeBad]);
  // Restore selects ACID/PC 01 once the host callbacks are available, without START.
  NSUInteger midiBefore=messages.count;
  moving=NO;
  bankRestored.MIDIOutputEventBlock=unit.MIDIOutputEventBlock;
  bankRestored.musicalContextBlock=unit.musicalContextBlock;
  bankRestored.transportStateBlock=unit.transportStateBlock;
  assert([bankRestored allocateRenderResourcesAndReturnError:&error]);
  AUInternalRenderBlock bankRender=bankRestored.internalRenderBlock;
  [openingChallengeBytes setLength:0];
  finishSnapshotOpening(bankRestored,openingChallengeBytes,^(const AURenderEvent* e){
   float samples[256]={};AudioBufferList b{};b.mNumberBuffers=1;b.mBuffers[0]={2,sizeof(samples),samples};
   AudioTimeStamp stamp{};stamp.mFlags=kAudioTimeStampSampleTimeValid;AudioUnitRenderActionFlags flags=0;
   assert(bankRender(&flags,&stamp,128,0,&b,e,nil)==noErr);
  });
  assert(messages.count>midiBefore&&bankRestored.currentProgram==0&&[bankRestored.transportSnapshot[@"selectedPC"] intValue]==-1);
  assert([messages[midiBefore][@"bytes"] isEqual:(@[@207,@0])]);
  assert([bankRestored.setSnapshot[@"cursor"] intValue]==0&&[bankRestored.setSnapshot[@"on"] boolValue]);
  [bankRestored deallocateRenderResources];
  // Name-only and note-only configuration also mark PC pads; musical colors win.
  NSData *colorData=[@"{\"format\":\"BEAT4_CONFIG\",\"version\":1,\"songs\":[{\"song\":30,\"name\":\"NAMED\"},{\"song\":31,\"sub\":\"C\"}]}" dataUsingEncoding:NSUTF8StringEncoding];
  assert([unit importConfigurationData:colorData error:&error]);
  [vc setValue:@1 forKey:@"page"];[vc updateDisplay:nil];
  NSArray *grid=[vc valueForKey:@"pads"];
  assert([[(UIButton*)grid[29] currentTitle] isEqual:@"NAMED"]);
  assert([[(UIButton*)grid[30] currentTitle] isEqual:@"31"]);
  [unit savePadColor:@"orange" program:29];[vc updateDisplay:nil];
  CGFloat r=0,g=0,b=0,a=0;[[(UIButton*)grid[29] backgroundColor] getRed:&r green:&g blue:&b alpha:&a];
  assert(std::abs(r-232./255)<.01);
  UIMenu *colorMenu=[vc padColorMenuForProgram:29];
  assert(colorMenu.children.count==10);
  for(NSUInteger i=0;i<8;++i){
    UIAction *action=(UIAction *)colorMenu.children[i];
    assert(action.image!=nil && action.state==(i==7?UIMenuElementStateOn:UIMenuElementStateOff));
  }
  UIButton *bpmControl=[vc valueForKey:@"bpmButton"];
  [vc setValue:@YES forKey:@"bpmDragging"];
  [vc setValue:@(unit.currentProgram) forKey:@"bpmDragProgram"];
  [vc setValue:@128 forKey:@"bpmDragTarget"];
  hostBPM=128.4;tick();[vc updateDisplay:nil];
  assert([[(UILabel*)[vc valueForKey:@"hostBPM"] text] isEqual:@"HOST 128 BPM"]);
  assert([bpmControl.currentTitleColor isEqual:UIColor.whiteColor]);
  [vc setValue:@129 forKey:@"bpmDragTarget"];
  [vc updateDisplay:nil];
  assert(![bpmControl.currentTitleColor isEqual:UIColor.whiteColor]);
  [vc setValue:@NO forKey:@"bpmDragging"];
  hostBPM=128;tick();

  [vc performSelector:@selector(showConfigurationMenu:) withObject:nil];
  UIAlertController *menu=(UIAlertController*)vc.presentedViewController;
  assert([menu isKindOfClass:UIAlertController.class]&&menu.actions.count==5);
  assert([menu.actions[0].title containsString:@"Importer"]&&[menu.actions[1].title containsString:@"Exporter"]);
  assert([menu.actions[2].title isEqualToString:@"Incidents enregistrés"]);
  [vc dismissViewControllerAnimated:NO completion:nil];
  for(NSDictionary *message in messages){
   NSArray *bytes=message[@"bytes"];
   assert(!([bytes[0] intValue]==0xBE&&bytes.count>1&&[bytes[1] intValue]==118));
   if(([bytes[0] intValue]&0xF0)==0xE0)assert([bytes[0] intValue]==0xEE&&[message[@"cable"] intValue]==0);
  }
  // ON and SAVE can both occur before the render thread sees the command.
  moving=NO;tick();[unit selectProgram:0];tick();
  [unit saveSongBPM:148 program:0];
  moving=YES;beat+=4;tick();
  [unit previewRamp:1 enabled:YES program:0 apply:YES];
  [unit saveRampForProgram:0];
  NSDictionary *savedRamp=[unit rampForProgram:0];
  assert([savedRamp[@"bars"] intValue]==1&&[savedRamp[@"enabled"] boolValue]&&![savedRamp[@"temporary"] boolValue]);
  tick();
  const NSUInteger beforeRampMiddle=messages.count;
  beat+=2;tick();
  const int savedMid=beat4::tempoPitchBend14(141.75);
  assert(messages.count==beforeRampMiddle+1);
  assert(([messages.lastObject[@"bytes"] isEqual:@[@238,@(savedMid&127),@(savedMid>>7)]]));
  [unit previewRamp:2 enabled:YES program:0 apply:NO];
  [unit saveRampForProgram:0];
  assert([[unit rampForProgram:0][@"bars"] intValue]==2);
  beat+=2;tick();
  const int savedEnd=beat4::tempoPitchBend14(148);
  assert(([messages.lastObject[@"bytes"] isEqual:@[@238,@(savedEnd&127),@(savedEnd>>7)]]));
  NSData *trace=[NSJSONSerialization dataWithJSONObject:@{@"host":@"SIMULATED",@"midiOutput":messages,@"journal":unit.diagnosticLog} options:NSJSONWritingPrettyPrinted error:&error];
  assert(trace && !error && [trace writeToFile:[directory stringByAppendingPathComponent:@"mock-host-midi-trace.json"] atomically:YES]);
  // A host may query the block before negotiation and install callbacks after allocation.
  Beat4AudioUnit *late=[[Beat4AudioUnit alloc]initWithComponentDescription:desc options:0 error:&error];
  AUInternalRenderBlock lateRender=late.internalRenderBlock;
  assert([late allocateRenderResourcesAndReturnError:&error]);
  [late deallocateRenderResources];
  AVAudioFormat *format=[[AVAudioFormat alloc]initStandardFormatWithSampleRate:44100 channels:2];
  assert([late.outputBusses[0] setFormat:format error:&error]);
  assert([late allocateRenderResourcesAndReturnError:&error]);
  late.musicalContextBlock=unit.musicalContextBlock;
  late.transportStateBlock=unit.transportStateBlock;
  late.MIDIOutputEventBlock=unit.MIDIOutputEventBlock;
  // No snapshot/UI call: host setter publication must work with the editor closed.
  float lateSamples[256]={};AudioBufferList lateBuffers{};lateBuffers.mNumberBuffers=1;
  lateBuffers.mBuffers[0]={2,sizeof(lateSamples),lateSamples};
  AudioTimeStamp lateStamp{};lateStamp.mFlags=kAudioTimeStampSampleTimeValid;
  AudioUnitRenderActionFlags lateFlags=kAudioUnitRenderAction_OutputIsSilence;
  assert(lateRender(&lateFlags,&lateStamp,128,0,&lateBuffers,nullptr,nil)==noErr);
  NSDictionary *lateSnapshot=late.transportSnapshot;
  assert([lateSnapshot[@"synced"] boolValue]);
  assert([lateSnapshot[@"renderSampleRate"] doubleValue]==44100);
  assert(!(lateFlags&kAudioUnitRenderAction_OutputIsSilence));
  [late deallocateRenderResources];
  // A malformed successful callback must not be advertised as synchronized.
  late.musicalContextBlock=^BOOL(double *tempo,double *num,NSInteger *den,double *position,NSInteger *offset,double *downbeat){
   (void)offset;if(tempo)*tempo=128;if(num)*num=NAN;if(den)*den=4;
   if(position)*position=INFINITY;if(downbeat)*downbeat=0;return YES;
  };
  assert([late allocateRenderResourcesAndReturnError:&error]);
  lateStamp.mSampleTime=NAN;
  assert(lateRender(&lateFlags,&lateStamp,128,0,&lateBuffers,nullptr,nil)==noErr);
  assert(![late.transportSnapshot[@"synced"] boolValue]);
  assert([late.transportSnapshot[@"invalidTimestamps"] unsignedLongLongValue]>0);
  [late deallocateRenderResources];
  // Real AU output failure injection, isolated from legacy MIDI assertions.
  Beat4AudioUnit *deliveryUnit=[[Beat4AudioUnit alloc]initWithComponentDescription:desc options:0 error:&error];assert(deliveryUnit&&!error);
  moving=NO;beat=0;hostBPM=120;
  deliveryUnit.musicalContextBlock=unit.musicalContextBlock;deliveryUnit.transportStateBlock=unit.transportStateBlock;
  __block int failTransitions=0;NSMutableArray<NSData*> *attempts=[NSMutableArray new];
  NSMutableData *deliveryChallenge=[NSMutableData data];
  NSMutableDictionary *deliveryState=[deliveryUnit.fullStateForDocument mutableCopy];
  deliveryState[@"BEAT4ConfigurationJSON"]=[@"{\"format\":\"BEAT4_CONFIG\",\"version\":1,\"songs\":[],\"set\":{\"slots\":[null,null,null,null,null,null,null,null,null,null]}}" dataUsingEncoding:NSUTF8StringEncoding];
  deliveryState[@"BEAT4LastActiveSong"]=@0;
  provisionSnapshotLineage(deliveryUnit,deliveryState);
  deliveryUnit.MIDIOutputEventBlock=^OSStatus(AUEventSampleTime t,uint8_t cable,NSInteger length,const uint8_t *bytes){
   (void)t;if(captureOpening(cable,length,bytes,deliveryChallenge))return noErr;if(cable==2&&length==77&&bytes[5]==3&&bytes[6]>=2){[attempts addObject:[NSData dataWithBytes:bytes length:length]];if(bytes[6]==2&&failTransitions>0){--failTransitions;return -1;}}return noErr;
  };
  assert([deliveryUnit allocateRenderResourcesAndReturnError:&error]);auto deliveryRender=deliveryUnit.internalRenderBlock;
  __block const AURenderEvent *deliveryInput=nullptr;
  void (^deliveryTick)(void)=^{float samples[256]={};AudioBufferList b{};b.mNumberBuffers=1;b.mBuffers[0]={2,sizeof(samples),samples};AudioTimeStamp t{};t.mFlags=kAudioTimeStampSampleTimeValid;t.mSampleTime=beat*24000;AudioUnitRenderActionFlags f=0;assert(deliveryRender(&f,&t,128,0,&b,deliveryInput,nil)==noErr);};
  finishSnapshotOpening(deliveryUnit,deliveryChallenge,^(const AURenderEvent* e){deliveryInput=e;deliveryTick();deliveryInput=nullptr;});
  assert(deliveryUnit.currentProgram==0);[deliveryUnit saveSongTitle:@"DELIVERY OLD"];[deliveryUnit saveRelayEnabled:YES bars:5 fade:2 program:0];
  moving=YES;deliveryTick();beat=1;[deliveryUnit selectProgram:1];deliveryTick();failTransitions=1;beat=4;deliveryTick();
  assert(attempts.count==1&&[deliveryUnit.transportSnapshot[@"relayTransitions"] intValue]==0);
  beat=4.005;deliveryTick();assert(attempts.count==2&&[attempts[0] isEqual:attempts[1]]);
  beat4::RelayMIDI wire;wire.length=77;[attempts[1] getBytes:wire.bytes.data() length:77];auto decoded=beat4::decodeRelayMessage(wire);
  assert(decoded.kind==2&&decoded.previous==0&&decoded.program==1&&decoded.settings.bars==5&&decoded.settings.fade==2&&decoded.effectiveBeat==4&&decoded.producer!=0);
   const auto deliveryProducer=decoded.producer;
  assert([deliveryUnit.transportSnapshot[@"relayFailures"] intValue]==1&&[deliveryUnit.transportSnapshot[@"relayTransitions"] intValue]==1);
  beat=5;[deliveryUnit selectProgram:2];deliveryTick();failTransitions=1;beat=8;deliveryTick();moving=NO;deliveryTick();
  assert(((const uint8_t*)attempts.lastObject.bytes)[6]==3&&[deliveryUnit.transportSnapshot[@"relayTransitions"] intValue]==1);
  assert([deliveryUnit.transportSnapshot[@"relayCanceled"] intValue]==1);
  moving=YES;beat=9;deliveryTick();AURenderEvent confirmation{};confirmation.head.eventType=AURenderEventMIDI;confirmation.head.eventSampleTime=static_cast<AUEventSampleTime>(beat*24000)+64;confirmation.MIDI.length=2;confirmation.MIDI.data[0]=0xCF;confirmation.MIDI.data[1]=3;deliveryInput=&confirmation;deliveryTick();deliveryInput=nullptr;
  [attempts.lastObject getBytes:wire.bytes.data() length:77];decoded=beat4::decodeRelayMessage(wire);assert(decoded.kind==2&&decoded.producer==deliveryProducer&&std::abs(decoded.effectiveBeat-(9+64./24000))<1e-9);
  const NSUInteger beforeEcho=attempts.count;confirmation.head.eventSampleTime=AUEventSampleTimeImmediate;deliveryInput=&confirmation;deliveryTick();deliveryInput=nullptr;assert(attempts.count==beforeEcho);
  [deliveryUnit deallocateRenderResources];

  // Local preset witnesses describe the selected PCH, including while it is queued.
  moving=NO;beat=0;[unit setEnabled:NO];[unit selectProgram:7];tick();
  assert(unit.currentProgram==7);
  alignas(AURenderEvent) uint8_t presetEventStorage[sizeof(AURenderEvent)+28]{};
  auto *presetEvent=new (presetEventStorage) AURenderEvent{};
  presetEvent->head.eventType=AURenderEventMIDISysEx;
  presetEvent->MIDI.length=28;
  uint8_t localFlags[28]{0xF0,0x7D,66,52,2};
  localFlags[7]=(1<<2)|(2<<4); // PCH 7: preset 1 only. PCH 8: preset 8 only.
  localFlags[27]=0xF7;
  std::memcpy(reinterpret_cast<uint8_t*>(presetEvent)+offsetof(AUMIDIEvent,data),localFlags,sizeof(localFlags));
  const NSUInteger beforePresetStatus=messages.count;
  input=presetEvent;tick();input=nullptr;
  assert(messages.count==beforePresetStatus && [unit.transportSnapshot[@"localPresets"] intValue]==1);
  [vc updateDisplay:nil];
  UILabel *presetA=[vc valueForKey:@"presetA"],*presetB=[vc valueForKey:@"presetB"];
  assert([presetA.accessibilityValue isEqual:@"Enregistré"] && [presetB.accessibilityValue isEqual:@"Absent"]);
  moving=YES;beat=1;tick();[unit selectProgram:8];tick();[vc updateDisplay:nil];
  assert(unit.currentProgram==7 && [unit.transportSnapshot[@"selectedPC"] intValue]==8);
  assert([presetA.accessibilityValue isEqual:@"Absent"] && [presetB.accessibilityValue isEqual:@"Enregistré"]);
  [unit selectProgram:7];tick();
  assert([unit.transportSnapshot[@"selectedPC"] intValue]==7);
  assert([[unit songForProgram:7][@"steps"] intValue]==32);
  const NSUInteger beforeRepeat=messages.count;
  beat=4;tick();
  assert(messages.count==beforeRepeat && [unit.transportSnapshot[@"selectedPC"] intValue]==7);
  beat=8;tick();
  assert(unit.currentProgram==7 && [unit.transportSnapshot[@"selectedPC"] intValue]==-1);
  assert(messages.count>beforeRepeat && [messages[beforeRepeat][@"bytes"] isEqual:(@[@207,@7])]);
  // GOLDEN residual assertions; synthetic fixture, no production data.
  moving=NO;beat=0;hostBPM=128;musicalReady=YES;transportReady=YES;tick();
  NSMutableArray *residualSongs=[NSMutableArray new];
  for(int n=0;n<28;++n)[residualSongs addObject:@{@"song":@(n+1),@"name":[NSString stringWithFormat:@"TEST %d",n],@"bpm":@(128+n%8),@"sub":@"Ré min",@"rack":@"A1",@"floor":@0,@"steps":@16,@"queue":@0,@"rampBars":@(4+n%3),@"rampEnabled":@(n!=1),@"relayEnabled":@NO,@"relayBars":@1,@"relayFadeBars":@1}];
  NSMutableDictionary *residualState=[unit.fullStateForDocument mutableCopy];
  residualState[@"BEAT4ConfigurationJSON"]=[NSJSONSerialization dataWithJSONObject:@{@"format":@"BEAT4_CONFIG",@"version":@2,@"songs":residualSongs,@"set":@{@"slots":@[[NSNull null],[NSNull null],[NSNull null],[NSNull null],[NSNull null],[NSNull null],[NSNull null],[NSNull null],[NSNull null],[NSNull null]],@"on":@NO}} options:0 error:&error];
  assert(residualState[@"BEAT4ConfigurationJSON"]&&!error);
  residualState[@"BEAT4ConfigurationMode"]=@"replace";
  residualState[@"BEAT4LastActiveSong"]=@0;
  residualState[@"BEAT4FloorSessionID"]=NSUUID.UUID.UUIDString;
  [openingChallengeBytes setLength:0];unit.fullStateForDocument=residualState;completeOpening();
  NSDictionary *beforeSongs=beat4::parseConfigurationData([unit exportConfigurationData:&error],&error)[@"songs"];assert(beforeSongs.count==28&&!error);
  [unit selectProgram:60];tick();assert(unit.currentProgram==60);
  assert([[unit songForProgram:60][@"bpm"] intValue]==0&&[[unit songForProgram:60][@"sub"] intValue]==-1);
  [unit saveSongTitle:@"EDITED" program:0];
  NSDictionary *afterSongs=beat4::parseConfigurationData([unit exportConfigurationData:&error],&error)[@"songs"];
  assert(afterSongs.count==28&&[afterSongs[@"0"][@"title"] isEqual:@"EDITED"]);
  for(int n=1;n<28;++n){NSString *k=[NSString stringWithFormat:@"%d",n];assert([beforeSongs[k] isEqual:afterSongs[k]]);}
  NSDictionary *savedEdit=unit.fullStateForDocument;
  [openingChallengeBytes setLength:0];unit.fullStateForDocument=savedEdit;completeOpening();
  NSDictionary *reopenedSongs=beat4::parseConfigurationData([unit exportConfigurationData:&error],&error)[@"songs"];
  assert([afterSongs isEqual:reopenedSongs]);fprintf(stderr,"PASS SON-003 27 untouched SONGS, empty PC and full state reload\n");
  assert([[unit rampForProgram:1][@"bars"] intValue]==5&&![[unit rampForProgram:1][@"enabled"] boolValue]);
  [unit saveSongTitle:@"NEW SONG" program:28];
  assert([[unit rampForProgram:28][@"bars"] intValue]==4&&[[unit rampForProgram:28][@"enabled"] boolValue]);
  NSDictionary *newSongState=unit.fullStateForDocument;
  [openingChallengeBytes setLength:0];unit.fullStateForDocument=newSongState;completeOpening();
  assert([[unit rampForProgram:28][@"bars"] intValue]==4&&[[unit rampForProgram:28][@"enabled"] boolValue]);
  assert([[unit rampForProgram:1][@"bars"] intValue]==5&&![[unit rampForProgram:1][@"enabled"] boolValue]);
  fprintf(stderr,"PASS BPM-008 new named SONG ON/4 BAR, explicit OFF neighbor and reload\n");
  NSDictionary *floorBefore=unit.fullStateForDocument;
  [unit saveKoalaValue:@2 key:@"floor" program:0];
  [unit saveKoalaValue:@4 key:@"floor" program:1];
  [unit selectProgram:0];tick();assert([[unit currentSong][@"floor"] intValue]==2);
  [unit selectProgram:1];tick();assert([[unit currentSong][@"floor"] intValue]==4);
  [openingChallengeBytes setLength:0];unit.fullStateForDocument=floorBefore;completeOpening();
  assert([[unit songForProgram:0][@"floor"] intValue]==2&&[[unit songForProgram:1][@"floor"] intValue]==4&&[[unit songForProgram:2][@"floor"] intValue]==0);
  fprintf(stderr,"PASS FLR-001 two independent SONG floors, stale same-lineage archive reopen\n");
  [unit selectProgram:0];tick();[unit setEnabled:NO];tick();
  moving=YES;beat=4;tick();[vc updateDisplay:nil];assert(unit.currentProgram==0);
  NSUInteger beforeDrag=messages.count;GoldenTestPan *pan=[GoldenTestPan new];
  pan.testState=UIGestureRecognizerStateBegan;pan.testX=0;[vc dragBPM:pan];
  pan.testState=UIGestureRecognizerStateChanged;pan.testX=36;[vc dragBPM:pan];
  pan.testState=UIGestureRecognizerStateEnded;[vc dragBPM:pan];tick();
  assert(messages.count==beforeDrag&&[[unit transportSnapshot][@"bpm"] intValue]==128);
  assert([[unit songForProgram:0][@"bpm"] intValue]==137);
  auto dragExport=beat4::parseConfigurationData([unit exportConfigurationData:&error],&error);
  assert([dragExport[@"songs"][@"0"][@"bpm"] intValue]==137);
  fprintf(stderr,"PASS BPM-001 actual UI pan in PLAY, memory/export only, no tempo order\n");
  [unit previewRamp:1 enabled:YES program:0 apply:YES];[unit saveRampForProgram:0];tick();
  beat+=2;tick();assert([messages.lastObject[@"bytes"][0] intValue]==0xEE);
  auto rampExport=beat4::parseConfigurationData([unit exportConfigurationData:&error],&error)[@"songs"];
  // Host follows the last observed partial tempo; STOP then PLAY must not replay.
  hostBPM=128+(137-128)*.6875;moving=NO;tick();NSUInteger stopped=messages.count;
  moving=YES;beat+=1;tick();beat+=1;tick();
  for(NSUInteger i=stopped;i<messages.count;++i)assert([messages[i][@"bytes"][0] intValue]!=0xEE);
  assert([rampExport isEqual:beat4::parseConfigurationData([unit exportConfigurationData:&error],&error)[@"songs"]]);
  fprintf(stderr,"PASS BPM-004 mid-ramp STOP/PLAY preserves export without replay\n");
  // Exercise native WAV import and document-state storage on synthetic PCM.
  NSMutableData *waveData=[NSMutableData data];uint32_t count=4410;
  auto bytes16=[&](uint16_t x){uint8_t b[]={uint8_t(x),uint8_t(x>>8)};[waveData appendBytes:b length:2];};
  auto bytes32=[&](uint32_t x){uint8_t b[]={uint8_t(x),uint8_t(x>>8),uint8_t(x>>16),uint8_t(x>>24)};[waveData appendBytes:b length:4];};
  [waveData appendBytes:"RIFF" length:4];bytes32(36+2*count);[waveData appendBytes:"WAVEfmt " length:8];bytes32(16);bytes16(1);bytes16(1);bytes32(44100);bytes32(88200);bytes16(2);bytes16(16);[waveData appendBytes:"data" length:4];bytes32(2*count);
  for(unsigned i=0;i<count;++i)bytes16(uint16_t(int16_t(12000*sin(2*3.141592653589793*73.416*i/44100.))));
  NSURL *wavURL=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:@"golden-residual-test.wav"];
  assert([waveData writeToURL:wavURL atomically:YES]&&[unit loadKickWAV:wavURL]);
  auto kickState=unit.fullStateForDocument;assert([kickState[@"BEAT4KickWAV"] isEqual:waveData]);
  assert([NSFileManager.defaultManager removeItemAtURL:wavURL error:&error]);assert(![unit loadKickWAV:wavURL]&&[unit.fullStateForDocument[@"BEAT4KickWAV"] isEqual:waveData]);
  assert([[@"INVALID" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:wavURL atomically:YES]);assert(![unit loadKickWAV:wavURL]&&[unit.fullStateForDocument[@"BEAT4KickWAV"] isEqual:waveData]);
  [NSFileManager.defaultManager removeItemAtURL:wavURL error:nil];
  moving=NO;tick();[openingChallengeBytes setLength:0];unit.fullStateForDocument=kickState;completeOpening();
  assert([unit.fullStateForDocument[@"BEAT4KickWAV"] isEqual:waveData]);[unit resetKickWAV];assert(!unit.fullStateForDocument[@"BEAT4KickWAV"]);
  fprintf(stderr,"PASS KIK-002 native WAV import, missing/invalid file retention, reopen without file, reset\n");
  fprintf(stderr,"PASS GOLDEN residual native scenarios\n");
  // Synthetic host only. Check callback loss, active vs queued settings, and document reload.
  moving=NO;beat=0;hostBPM=128;[unit setEnabled:NO];tick();
  [unit selectProgram:28];tick();
  moving=YES;beat=1;tick();
  assert(unit.currentProgram==28 && [[unit rampForProgram:28][@"enabled"] boolValue]);
  assert([[unit rampForProgram:28][@"bars"] intValue]==4);
  NSDictionary *playExport=beat4::parseConfigurationData([unit exportConfigurationData:&error],&error)[@"songs"];
  assert(playExport[@"28"] && ![playExport[@"1"][@"rampEnabled"] boolValue] && [playExport[@"1"][@"rampBars"] intValue]==5);
  NSUInteger lossLED=ledMessages.count, lossOut=messages.count;
  transportReady=NO;tick();[vc updateDisplay:nil];
  assert(![unit.transportSnapshot[@"transportValid"] boolValue] && ![unit.transportSnapshot[@"synced"] boolValue]);
  transportReady=YES;tick();[vc updateDisplay:nil];
  assert([unit.transportSnapshot[@"transportValid"] boolValue] && [unit.transportSnapshot[@"moving"] boolValue]);
  for(NSUInteger i=lossLED;i<ledMessages.count;++i){
   int note=[ledMessages[i][@"bytes"][1] intValue];
   assert(note!=12 && note!=16);
  }
  for(NSUInteger i=lossOut;i<messages.count;++i){
   NSArray *bytes=messages[i][@"bytes"];
   assert(!([bytes[0] intValue]==191 && ([bytes[1] intValue]==110 || [bytes[1] intValue]==111)));
  }
  moving=NO;beat=0;tick();
  NSDictionary *playState=unit.fullStateForDocument;
  [openingChallengeBytes setLength:0];unit.fullStateForDocument=playState;completeOpening();
  assert([playExport isEqual:beat4::parseConfigurationData([unit exportConfigurationData:&error],&error)[@"songs"]]);
  [unit selectProgram:1];tick();moving=YES;beat=33;tick();[unit selectProgram:2];tick();
  assert(unit.currentProgram==1 && [unit.transportSnapshot[@"selectedPC"] intValue]==2);
  NSDictionary *untouchedB=[[unit songForProgram:2] copy];
  assert(![[unit rampForProgram:1][@"enabled"] boolValue]);
  NSUInteger ledStart=ledMessages.count;
  input=&rampPress;tick();input=nullptr;
  assert(unit.currentProgram==1 && [unit.transportSnapshot[@"selectedPC"] intValue]==2);
  assert([[unit rampForProgram:1][@"enabled"] boolValue] && [[unit rampForProgram:1][@"temporary"] boolValue]);
  BOOL amberCleared=NO;
  for(NSUInteger i=ledStart;i<ledMessages.count;++i)
   if([ledMessages[i][@"bytes"] isEqual:@[@142,@62,@0]])amberCleared=YES;
  assert(amberCleared);
  [unit saveRampForProgram:unit.currentProgram];tick();
  assert([untouchedB isEqual:[unit songForProgram:2]]);
  NSDictionary *queueState=unit.fullStateForDocument;
  moving=NO;beat=0;tick();[openingChallengeBytes setLength:0];unit.fullStateForDocument=queueState;completeOpening();
  assert([[unit rampForProgram:1][@"enabled"] boolValue] && [[unit rampForProgram:1][@"bars"] intValue]==5);
  assert(![[unit rampForProgram:1][@"temporary"] boolValue] && [untouchedB isEqual:[unit songForProgram:2]]);
  [unit selectProgram:1];tick();
  assert(![[unit rampForProgram:1][@"temporary"] boolValue]);
  [@"BPM-008 PLAY export reload; TRN-006 callback loss/recovery; XON-008 queue LED save reload" writeToFile:[directory stringByAppendingPathComponent:@"V05.txt"] atomically:YES encoding:NSUTF8StringEncoding error:&error];
  assert(!error);
  [@"PASS: 12 native UIKit renders, ACTIVE/SELECTED, grid colors, AUv3 MIDI anti-echo and Pitch Bend tempo on simulated host\n" writeToFile:[directory stringByAppendingPathComponent:@"DONE.txt"] atomically:YES encoding:NSUTF8StringEncoding error:&error];
  assert(!error);[unit deallocateRenderResources];
 } @catch(NSException *exception){
  NSLog(@"R10 snapshot failure: %@",exception);abort();
 }
 return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(SnapshotApp.class));}}
