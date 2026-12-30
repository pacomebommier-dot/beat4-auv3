#include "../Beat4AU/DJLive.hpp"
#include <cassert>
int main(){
 using namespace beat4;
 YellowLayer y;DJLive d;
 d.observe(true,false,false);
 auto key=[&](unsigned n,bool on,double t){d.surface(y,on?158:142,n,on?127:0,t);};
 key(31,true,0);key(15,true,.1);key(15,false,.2);assert(!y.on);key(31,false,.3);
 key(15,true,.4);key(26,true,.5);key(27,true,.6);key(15,false,.7);assert(y.on);
 key(26,false,.8);d.finish(y);assert(y.on);
 key(27,false,.9);d.finish(y);assert(!y.on);
 d.startPending=true;d.observe(true,true,false);assert(d.needSong);
 d.stopHeld=true;d.redAt=1;assert(!d.due(3.999)&&d.due(4)&&!d.due(5));
 SetEngine s;ProgramMemory m;HostPosition h{true,true,10,8,4,120};
 s.assign(3,8);s.cursor=3;s.on=true;m.bpm[51]=240;
 auto a=d.launch(s,h,m);assert(s.on&&s.cursor==3&&a.activated==51&&a.sendPC&&a.tempo==0);
 d.stopHeld=true;d.observe(true,false,true);assert(!d.due(10));
}
