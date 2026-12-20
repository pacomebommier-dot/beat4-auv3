#pragma once
namespace beat4 {
struct YellowLayer {
 bool on=false, held=false, redHeld=false;
 bool toggle(unsigned status,unsigned note,unsigned value) noexcept {
  if(note!=15 || (status!=0x9e && status!=0x8e))return false;
  const bool down=status==0x9e && value>0;
  if(down&&!held)on=!on;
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
