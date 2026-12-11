#include "../Beat4AU/Beat4Program.hpp"
#include "../Beat4AU/Beat4SampleKick.hpp"
#include "../Beat4AU/Beat4KickSidechain.hpp"
#include <cassert>
#include <cmath>
#include <iostream>
using namespace beat4;
static bool near(double a,double b){return std::abs(a-b)<1e-7;}
int main(){
 // A queued target starts its ramp at activation.
 ProgramMemory m;m.bpm[1]=148;m.mode[1]=2;m.rampBars[1]=2;
 ProgramEngine e;HostPosition h{true,false,0,0,4,128};e.request(0,false,false,h,m);
 h.moving=true;h.beat=1;e.advance(h,m);e.request(1,true,false,h,m);
 h.beat=3;assert(near(e.advance(h,m).tempo,0));
 h.beat=4;auto a=e.advance(h,m);assert(a.activated==1&&near(a.tempo,128));
 h.beat=12;assert(near(e.advance(h,m).tempo,148));
 // Immediate confirmation neither restarts a ramp nor echoes a PC.
 ProgramEngine c;h={true,true,1,0,4,128};c.request(1,false,true,h,m);
 h.beat=3;a=c.request(1,false,false,h,m);assert(a.activated==1&&!a.sendPC&&near(a.tempo,128));
 h.beat=7;assert(near(c.advance(h,m).tempo,141.75));
 h.beat=8;a=c.request(1,false,false,h,m);assert(a.tempo==0&&!a.sendPC);
 h.beat=11;assert(near(c.advance(h,m).tempo,148));
 // Threshold, immediate mode, falling tempo, and non-4/4 host bars.
 for(double target:{118.,138.,117.,139.}){
  ProgramMemory mm;mm.bpm[1]=target;mm.rampBars[1]=2;ProgramEngine x;
  h={true,true,1,0,3,128};a=x.request(1,false,false,h,mm);assert(a.activated==1);
  const double duration=6;
  h.beat=1+duration/2;assert(near(x.advance(h,mm).tempo,128+(target-128)*.6875));
  h.beat=1+duration;assert(near(x.advance(h,mm).tempo,target));
 }
 // Recovery schedules from valid host timeline; new selection supersedes old.
 ProgramEngine recovery;h={false,true,0,0,4,128};recovery.request(1,false,true,h,m);assert(recovery.uncertain);
 h={true,true,1,0,4,128};recovery.advance(h,m);assert(!recovery.uncertain);
 h.beat=4;assert(recovery.advance(h,m).activated==1);
 ProgramEngine latest;h={true,false,0,0,4,128};latest.request(0,false,false,h,m);
 h.moving=true;h.beat=1;latest.request(1,true,false,h,m);latest.request(2,true,false,h,m);
 h.beat=4;assert(latest.advance(h,m).activated==2);
 // STOP cancels queue and ramp, selecting ACTIVE cancels pending, seek recovers.
 h.beat=9;latest.request(1,true,false,h,m);latest.request(2,true,false,h,m);h.beat=10;
 assert(latest.selected<0&&latest.advance(h,m).tempo==0);
 latest.request(1,true,false,h,m);h.moving=false;latest.advance(h,m);h.moving=true;h.beat=20;
 assert(latest.advance(h,m).activated<0&&latest.selected<0);
 latest.request(1,true,false,h,m);h.beat=1;h.barStart=0;latest.advance(h,m);h.beat=4;
 assert(latest.advance(h,m).activated==1);
 // A real Circuit confirmation remains authoritative even without host callbacks.
 ProgramEngine confirmed;HostPosition missing{false,false,0,0,4,0};
 auto confirmedAction=confirmed.request(7,false,false,missing,m);
 assert(confirmedAction.activated==7&&!confirmedAction.sendPC&&confirmed.active==7&&confirmed.selected<0);
 missing={true,false,0,0,4,128};confirmed.advance(missing,m);assert(confirmed.active==7);
 // Backward seek reschedules pending activation but cancels the old tempo transition.
 ProgramEngine seek;h={true,false,0,0,4,128};seek.request(0,false,false,h,m);
 h={true,true,9,8,4,128};seek.request(1,true,false,h,m);h.beat=10;seek.advance(h,m);
 h.beat=1;h.barStart=0;assert(seek.advance(h,m).tempo==0);
 h.beat=2;assert(seek.advance(h,m).tempo==0);
 // A failed output remains blocked across a seek; never retry a stale PC silently.
 ProgramEngine failure;h={true,false,0,0,4,128};failure.request(0,false,false,h,m);
 h={true,true,9,8,4,128};failure.request(1,true,false,h,m);failure.outputFailed(0,1);
 h.beat=1;h.barStart=0;failure.advance(h,m);h.beat=8;
 assert(failure.advance(h,m).activated<0&&failure.uncertain&&failure.active==0);
 // Regression: disabled interpolation must not suppress a valid SONG tempo.
 // Use independent scenarios and report all failed assertions before aborting.
 bool activationContract=true;
 auto expect=[&](bool ok,const char* name){
  std::cerr<<(ok?"PASS: ":"FAIL: ")<<name<<'\n';
  activationContract=activationContract&&ok;
 };
 {
  ProgramMemory mm;mm.bpm[1]=140;mm.rampBars[1]=-1;
  ProgramEngine x;HostPosition t{true,false,0,0,4,128};
  auto a=x.request(1,true,false,t,mm);
  expect(a.activated==1&&a.sendPC&&near(a.tempo,140)&&!x.tempoRamping(),"STOP OFF applies tempo immediately");
 }
 {
  ProgramMemory mm;mm.bpm[1]=140;mm.rampBars[1]=-1;
  ProgramEngine x;HostPosition t{true,false,0,0,4,128};
  x.request(0,true,false,t,mm);t.moving=true;t.beat=1;
  x.advance(t,mm);auto a=x.request(1,true,false,t,mm);
  expect(a.activated<0&&a.tempo==0&&!x.tempoRamping(),"QUEUE OFF does not change tempo");
  t.beat=4;a=x.advance(t,mm);
  expect(a.activated==1&&a.sendPC&&near(a.tempo,140)&&!x.tempoRamping(),"PLAY OFF applies tempo at activation");
  t.beat=5;expect(x.advance(t,mm).tempo==0,"OFF leaves no residual ramp");
 }
 for(bool moving:{false,true}){
  ProgramMemory mm;mm.bpm[1]=0;mm.rampBars[1]=-1;
  ProgramEngine x;HostPosition t{true,moving,0,0,4,128};
  auto a=x.request(1,false,false,t,mm);
  expect(a.activated==1&&a.tempo==0&&!x.tempoRamping(),"missing BPM emits no tempo");
 }
 {
  ProgramMemory mm;mm.bpm[1]=130;mm.rampBars[1]=4;
  ProgramEngine x;HostPosition t{true,true,4,4,4,130};
  auto a=x.request(1,false,false,t,mm);
  expect(a.activated==1&&near(a.tempo,130)&&!x.tempoRamping(),"equal BPM does not arm KICK ramp");
  t.beat=8;expect(x.advance(t,mm).tempo==0,"equal BPM has no later tempo interpolation");
  // Host tempo readback may be quantized by the MIDI 14-bit mapping.
  t.bpm=20+tempoPitchBend14(130)*220./16383.;
  a=x.request(2,false,false,t,mm);a=x.request(1,false,false,t,mm);
  expect(a.activated==1&&!x.tempoRamping(),"equal encoded BPM does not arm ramp");
 }
 {
  ProgramMemory mm;mm.bpm[1]=140;mm.rampBars[1]=4;
  mm.bpm[2]=135;mm.rampBars[2]=-1;
  ProgramEngine x;HostPosition t{true,true,4,4,4,128};
  auto a=x.request(1,false,false,t,mm);
  expect(a.activated==1&&x.tempoRamping()&&near(a.tempo,128),"unequal BPM still arms configured ramp");
  t.beat=8;t.barStart=8;t.bpm=130;
  a=x.request(2,false,false,t,mm);
  expect(a.activated==2&&near(a.tempo,135)&&!x.tempoRamping(),"new OFF activation cancels previous ramp and applies new BPM");
 }
 {
  ProgramMemory mm;mm.bpm[1]=140;mm.rampBars[1]=-1;
  ProgramEngine x;HostPosition t{true,false,0,0,4,128};
  x.request(0,true,false,t,mm);t.moving=true;t.beat=1;x.advance(t,mm);
  x.request(1,true,false,t,mm);t.beat=4;t.moving=false;
  auto a=x.advance(t,mm);
  expect(a.activated<0&&x.active==0&&x.selected<0&&a.tempo==0,"confirmed STOP at exact QUEUE boundary cancels activation");
 }
 assert(activationContract);
 // Integration of the same native engines wired in AU render: tempo -> KICK -> DUCK.
 for(const auto scenario : {0,1,2,3}){
  ProgramMemory mm;mm.bpm[1]=(scenario==1?130:140);
  mm.rampBars[1]=(scenario==0?-1:4);
  if(scenario==3)mm.bpm[1]=0;
  ProgramEngine x;HostPosition t{true,true,4,4,4,130};
  const auto action=x.request(1,false,false,t,mm);
  const bool activeRamp=scenario==2;
  assert(action.activated==1&&x.tempoRamping()==activeRamp);
  KickRamp filter;KickSidechain key;
  filter.prepare(48000);key.prepare(48000);
  constexpr double input=.5*.8*.70; // same source x ENC2 gain x output coefficient
  double v=0, duck=0;
  for(int n=0;n<24000;++n){
   v=filter.next(input,x.tempoRamping());
   duck=key.next(v,.5);
  }
  if(activeRamp) {
   assert(std::abs(v-input*.177827941)<1e-6);
   assert(std::abs(duck-v*.5)<1e-5);
   assert(std::abs(v)<=KickRamp::ceiling);
  } else {
   assert(v==input&&near(duck,input*.5));
  }
  assert(key.next(v,0)==0);
  assert(near(key.next(v,.5),duck));
  // STOP cancels the RAMPE; smooth release reaches the unfiltered value.
  t.moving=false;x.advance(t,mm);assert(!x.tempoRamping());
  for(int n=0;n<10000;++n)v=filter.next(input,x.tempoRamping());
  assert(v==input);
  // A muted output yields exactly zero KICK and the key releases to zero.
  v=filter.next(input,false,true);assert(v==0);
  for(int n=0;n<48000;++n)duck=key.next(v,1);
  assert(duck==0);
  std::cerr<<"PASS: KICK/DUCK chain case "<<scenario<<'\n';
 }

 std::cout<<"Selection ramps, confirmation and recovery PASS\n";
}
