#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import "../Beat4AU/Beat4AudioUnit.h"
#include <cassert>
#include <cmath>
#include <cstring>
#include <new>
int main(int argc,char **argv){@autoreleasepool{
  assert(argc==3);NSError *error=nil;
  __block BOOL moving=NO;__block double beat=0;
  AudioComponentDescription desc={kAudioUnitType_MusicDevice,'bt04','B4MT',0,0};
  NSString *directory=[NSString stringWithUTF8String:argv[2]];
  // Use real M1 PC bytes and real M2 preset flags, generated from their sources.
  NSURL *fixtureURL=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
  NSDictionary *fixture=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:fixtureURL] options:0 error:&error];
  assert(fixture && !error);
  NSMutableArray *chainCases=[NSMutableArray new];
  for(BOOL running : {NO,YES}){
   moving=NO;beat=0;
   Beat4AudioUnit *chain=[[Beat4AudioUnit alloc]initWithComponentDescription:desc options:0 error:&error];
   assert(chain && !error);chain.musicalContextBlock=^BOOL(double *tempo,double *num,NSInteger *den,double *position,NSInteger *offset,double *bar){
    if(tempo)*tempo=120;if(num)*num=4;if(den)*den=4;if(position)*position=beat;if(offset)*offset=0;if(bar)*bar=std::floor(beat/4)*4;return YES;
   };
   chain.transportStateBlock=^BOOL(AUHostTransportStateFlags *flags,double *sample,double *from,double *to){
    if(flags)*flags=moving?AUHostTransportStateMoving:(AUHostTransportStateFlags)0;if(sample)*sample=beat*24000;if(from)*from=0;if(to)*to=0;return YES;
   };
   NSMutableArray *wire=[NSMutableArray new];
   chain.MIDIOutputEventBlock=^OSStatus(AUEventSampleTime t,uint8_t cable,NSInteger length,const uint8_t *bytes){
    (void)t;NSMutableArray *data=[NSMutableArray new];for(int i=0;i<length;++i)[data addObject:@(bytes[i])];
    [wire addObject:@{@"cable":@(cable),@"bytes":data}];return noErr;
   };
   NSData *config=[@"{\"format\":\"BEAT4_CONFIG\",\"version\":2,\"songs\":[{\"song\":1,\"bpm\":0,\"queue\":0,\"steps\":16},{\"song\":3,\"bpm\":0,\"queue\":0,\"steps\":16},{\"song\":4,\"bpm\":0,\"queue\":0,\"steps\":16}],\"set\":{\"slots\":[1,null,null,null,null,null,null,null,null,null],\"on\":false,\"restart\":false}}" dataUsingEncoding:NSUTF8StringEncoding];
   chain.fullStateForDocument=@{@"BEAT4ConfigurationJSON":config};
   assert([chain allocateRenderResourcesAndReturnError:&error]);auto chainRender=chain.internalRenderBlock;
   __block const AURenderEvent *chainInput=nullptr;
   void (^chainTick)(void)=^{float samples[256]={};AudioBufferList b{};b.mNumberBuffers=1;b.mBuffers[0]={2,sizeof(samples),samples};AudioTimeStamp t{};t.mFlags=kAudioTimeStampSampleTimeValid;t.mSampleTime=beat*24000;AudioUnitRenderActionFlags f=0;assert(chainRender(&f,&t,128,0,&b,chainInput,nil)==noErr);};
   chainTick();
   for(int pc : {0,2,3})[chain saveRelayEnabled:NO bars:1 fade:1 program:pc];
   alignas(AURenderEvent) uint8_t storage[sizeof(AURenderEvent)+28]{};
   auto *status=new(storage) AURenderEvent{};status->head.eventType=AURenderEventMIDISysEx;status->head.eventSampleTime=AUEventSampleTimeImmediate;status->MIDI.length=28;
   uint8_t flags[28];for(int i=0;i<28;++i)flags[i]=[fixture[@"status"][i] intValue];
   std::memcpy(reinterpret_cast<uint8_t*>(status)+offsetof(AUMIDIEvent,data),flags,28);
   chainInput=status;chainTick();chainInput=nullptr;
   moving=running;beat=running?1:0;chainTick();[wire removeAllObjects];
   AURenderEvent pc{};pc.head.eventType=AURenderEventMIDI;pc.head.eventSampleTime=AUEventSampleTimeImmediate;pc.MIDI.length=2;
   pc.MIDI.data[0]=[fixture[@"circuit"][0] intValue];pc.MIDI.data[1]=[fixture[@"circuit"][1] intValue];
   chainInput=&pc;chainTick();chainInput=nullptr;assert(chain.currentProgram==2);
   for(NSDictionary *event in wire)assert([event[@"cable"] intValue]!=1); // no Circuit echo
   assert([chain.transportSnapshot[@"localPresets"] intValue]==3);
   [chainCases addObject:@{@"label":running?@"Circuit PLAY":@"Circuit STOP",@"moving":@(running),@"after":@2,@"flags":@3,@"events":[wire copy]}];
   [wire removeAllObjects];[chain selectProgram:3];chainTick();
   if(running){assert(chain.currentProgram==2);assert([chain.transportSnapshot[@"selectedPC"] intValue]==3);beat=4;chainTick();}
   assert(chain.currentProgram==3&&[chain.transportSnapshot[@"localPresets"] intValue]==1);
   bool emitted=false;for(NSDictionary *event in wire)if([event[@"cable"] intValue]==1&&[event[@"bytes"] isEqual:(@[@207,@3])])emitted=true;assert(emitted);
   [chainCases addObject:@{@"label":running?@"BEAT page PLAY":@"BEAT page STOP",@"moving":@(running),@"after":@3,@"flags":@1,@"events":[wire copy]}];
   [chain assignSetPosition:1 program:2];chainTick();[wire removeAllObjects];[chain selectSetPosition:1];chainTick();
   if(running){assert(chain.currentProgram==3);beat=8;chainTick();}
   assert(chain.currentProgram==2&&[chain.transportSnapshot[@"localPresets"] intValue]==3);
   [chainCases addObject:@{@"label":running?@"BEAT pad PLAY":@"BEAT pad STOP",@"moving":@(running),@"after":@2,@"flags":@3,@"events":[wire copy]}];
   [chain deallocateRenderResources];
  }
  NSData *chainTrace=[NSJSONSerialization dataWithJSONObject:chainCases options:NSJSONWritingPrettyPrinted error:&error];
  assert(chainTrace&&!error&&[chainTrace writeToFile:[directory stringByAppendingPathComponent:@"song-chain.json"] atomically:YES]);
  puts("PASS native Circuit/BEAT page/SET pad, STOP and PLAY, actual M2 status input");
  return 0;
}}
