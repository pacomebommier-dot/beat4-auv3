#pragma once
namespace beat4 {
// Wait for an authoritative state before accepting XONE gestures.
struct YellowLayer {
 bool on=false, ready=false;
 void receive(unsigned status,unsigned key,unsigned value) noexcept {
  if(status==0xe9 && key==89 && (value==32||value==96)){
   ready=true;
   on=value==96;
  }
  // An edge may precede its routed state. Never infer the layer from it.
  if(status==0x9e && key==15 && value>0 && !on)ready=false;
 }
 bool enabled() const noexcept {return ready&&!on;}
};
}
