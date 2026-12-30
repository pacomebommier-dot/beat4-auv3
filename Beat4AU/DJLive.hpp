#pragma once
#include "YellowLayer.hpp"
#include "Beat4Set.hpp"
namespace beat4 {
struct DJLive {
 uint64_t held=0;
 bool deferred=false,releaseNext=false,stopHeld=false,transportSeen=false,wasRunning=false;
 bool startPending=false,needSong=false;
 double redAt=0;
 void observe(bool ok,bool moving,bool yellow) noexcept {
  if(!ok){stopHeld=false;return;}
  if(transportSeen && moving!=wasRunning){
   stopHeld=false;
   if(moving){needSong=startPending||yellow;startPending=false;}
   else {needSong=false;startPending=false;}
  }
  transportSeen=true;wasRunning=moving;
 }
 bool due(double at) noexcept {
  if(!stopHeld||at-redAt+1e-7<3.)return false;
  stopHeld=false;return true;
 }
 bool surface(YellowLayer& y,unsigned status,unsigned note,unsigned val,double now) noexcept {
  if(status!=0x9e && status!=0x8e)return false;
  bool down=status==0x9e && val;
  if(note==15){
   if(down&&(held||deferred))return true;
   bool old=y.on;
   y.toggle(status,note,val,now);
   if(old&&!y.on&&held){deferred=true;y.on=true;}
   if(old!=y.on)stopHeld=false;
   return true;
  }
  if(note==13||note==14||(note>=24&&note<=55)){
   auto bit=uint64_t(1)<<note;
   if(down)held|=bit;else held&=~bit;
   if(!held&&deferred)releaseNext=true;
  }
  return false;
 }
 void finish(YellowLayer& y) noexcept {
  if(releaseNext&&!held){y.on=false;stopHeld=false;deferred=false;releaseNext=false;}
 }
 ProgramAction launch(SetEngine& set,HostPosition h,const ProgramMemory& m) noexcept {
  h.moving=false;
  set.stop();
  auto a=set.request(51,RequestOrigin::Page,-1,h,m);
  a.tempo=0;set.program.stopTempo();
  return a;
 }
};
}
