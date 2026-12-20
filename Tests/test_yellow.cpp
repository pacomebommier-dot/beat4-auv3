#include "../Beat4AU/Beat4Set.hpp"
#include "../Beat4AU/YellowLayer.hpp"
#include <cassert>
int main(){
 using namespace beat4;
 YellowLayer y;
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
