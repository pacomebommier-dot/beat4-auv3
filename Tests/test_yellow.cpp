#include "../Beat4AU/Beat4Set.hpp"
#include "../Beat4AU/YellowLayer.hpp"
#include <cassert>
int main(){
 using namespace beat4;
 YellowLayer y;
 int count=0;
 auto send=[&](const uint8_t* d){++count;assert(d[0]==0xe9&&d[1]==89&&d[2]==(y.on?96:32));return true;};
 y.publish(0,send);y.publish(.12,send);assert(count==1);
 y.publish(.125,send);assert(count==2);
 y.toggle(0x9e,15,127);
 y.publish(.126,[](const uint8_t*){return false;});
 y.publish(.127,send);assert(count==3);
 y.toggle(0x8e,15,0);y.toggle(0x9e,15,127);y.toggle(0x8e,15,0);
 y.publish(.128,send);assert(count==4);
 assert(!y.toggle(0x9d,15,127));
 y.toggle(0x9e,15,127);y.toggle(0x9e,15,127);
 assert(y.on&&y.directRed(true)&&!y.directRed(true));
 assert(!y.directRed(false));
 for(bool moving:{false,true}) for(bool set:{false,true}) for(int bars:{-1,4}){
  ProgramMemory m; m.bpm[2]=145;m.rampBars[2]=bars;
  SetEngine s; HostPosition h{true,false,0,0,4,120};
  s.enable(set,h);s.confirm(1,h,m);h.moving=moving;
  auto a=s.confirm(2,h,m);y.protectTempo(s.program,a);
  assert(a.activated==2&&!s.program.tempoRamping()&&!shouldEmitTempo(a,120));
 }
 ProgramEngine p;ProgramMemory m;m.bpm[1]=140;m.rampBars[1]=4;
 HostPosition h{true,true,0,0,4,120};
 p.request(1,false,false,h,m);assert(p.tempoRamping());
 h.beat=8;auto a=p.advance(h,m);y.protectTempo(p,a);assert(a.tempo==133.75);
 a=p.request(2,false,false,h,m);y.protectTempo(p,a);assert(!p.tempoRamping()&&a.tempo==0);
 y.toggle(0x9e,15,0);y.toggle(0x9e,15,127);assert(!y.on);
}
