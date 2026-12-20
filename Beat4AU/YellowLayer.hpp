#pragma once
#include <cstdint>
namespace beat4 {
struct YellowLayer {
 bool on=false, held=false, redHeld=false;
 // Private Preset Song State cable, pitch bend ch10. Never toggle on receipt.
 int published=-1;
 double sentAt=-1;
 template<class Send> void publish(double now,Send send) noexcept {
  if(published==int(on) && now>=sentAt && now-sentAt<0.125)return;
  const uint8_t bytes[3]={0xe9,89,static_cast<uint8_t>(on?96:32)};
  if(send(bytes)){published=int(on);sentAt=now;}
 }
 bool startedOn=false;
 double pressedAt=0;
 bool toggle(unsigned status,unsigned note,unsigned value,double now) noexcept {
  if(note!=15 || (status!=0x9e && status!=0x8e))return false;
  const bool down=status==0x9e && value>0;
  if(down==held)return true; // duplicate press or orphan release
  if(down){
   startedOn=on;
   pressedAt=now;
   on=true;
  }else{
   // 200 ms belongs to the momentary case. Allow sub-sample clock roundoff.
   on=!startedOn && now>=pressedAt && now-pressedAt+1e-7<0.200;
  }
  held=down;
  return true;
 }
 bool directRed(bool down) noexcept {
  const bool fire=on&&down&&!redHeld;
  redHeld=down;
  return fire;
 }
 template<class Engine,class Action>
 void protectTempo(Engine& engine,Action& action) const noexcept {
  if(on && action.newCycle){engine.stopTempo();action.tempo=0;}
 }
};
}
