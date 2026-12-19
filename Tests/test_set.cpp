#include "../Beat4AU/Beat4Set.hpp"
#include <cassert>
#include <iostream>
using namespace beat4;
int main(){
 {
  ProgramMemory mem;mem.bpm[0]=120;mem.bpm[1]=135;mem.bpm[2]=142;
  HostPosition pos{true,false,0,0,4,120};
  SetEngine seq;seq.assign(0,0);seq.assign(1,1);seq.assign(2,2);seq.enable(true,pos);
  assert(seq.pad(0,pos,mem).tempo==120);
  assert(seq.pad(1,pos,mem).tempo==0);
  assert(seq.confirm(0,pos,mem).tempo==0);
  pos.moving=true;seq.advance(pos,mem);seq.pad(1,pos,mem);
  pos.beat=pos.barStart=4;
  auto held=seq.advance(pos,mem);
  assert(held.activated==1 && held.sendPC && !shouldEmitTempo(held,120));
  assert(mem.bpm[1]==135 && !seq.program.tempoRamping());
  int next=xoneRampActivation(1,10,0);
  assert(seq.program.applyTempo(pos,mem,((next&63)>>1)-1).tempo==120);
  pos.beat=pos.barStart=12;assert(seq.advance(pos,mem).tempo==130.3125);
  pos.beat=pos.barStart=20;assert(seq.advance(pos,mem).tempo==135);
  pos.bpm=135;mem.rampBars[2]=4;
  seq.pad(2,pos,mem);pos.beat=pos.barStart=24;
  assert(seq.advance(pos,mem).tempo==135 && seq.program.tempoRamping());
  seq.pad(0,pos,mem);pos.beat=pos.barStart=28;
  assert(seq.advance(pos,mem).tempo==0 && !seq.program.tempoRamping());
  seq.enable(false,pos);assert(seq.confirm(1,pos,mem).tempo==135);
 }
 ProgramMemory m; m.bpm[3]=117;m.rampBars[3]=4; HostPosition h{true,false,0,0,4,128};
 SetEngine s; s.assign(1,3);s.assign(3,7);s.assign(5,3);s.assign(6,9);s.enable(true,h);
 auto a=s.play(h,m);assert(a.activated==3 && a.tempo==117 && s.cursor==1);
 h.moving=true;h.beat=1;s.advance(h,m);
 s.play(h,m);assert(s.program.selected==7 && s.cursor==1 && s.queuedPosition==3);
 s.play(h,m);assert(s.program.selected==3 && s.queuedPosition==5);
 s.request(15,RequestOrigin::External,-1,h,m);assert(s.cursor==1 && s.queuedPosition==-1);
 s.play(h,m);assert(s.program.selected==7 && s.queuedPosition==3);
 h.beat=3.99;assert(s.advance(h,m).activated<0 && s.program.active==3);
 h.beat=4;h.barStart=4;a=s.advance(h,m);assert(a.activated==7 && s.cursor==3);
 s.pad(5,h,m);assert(s.cursor==5 && s.program.active==7);
 s.play(h,m);assert(s.queuedPosition==6);s.play(h,m);assert(s.queuedPosition==6);
 assert(s.program.selected==9);s.play(h,m);assert(s.queuedPosition==6);
 h.beat=8;h.barStart=8;s.advance(h,m);assert(s.cursor==6);
 s.play(h,m);assert(s.queuedPosition==6&&s.program.selected==9); // replay the terminal occurrence without wrapping
 h.beat=12;h.barStart=12;s.advance(h,m);s.reset();s.play(h,m);assert(s.queuedPosition==1);
 s.stop();assert(s.program.selected==-1 && s.cursor==1);
 h.beat=16;h.barStart=16;assert(s.advance(h,m).activated<0);
 s.assign(6,-1);s.play(h,m);assert(s.queuedPosition==3); // resumes after reset cursor
 s.pad(3,h,m);s.assign(3,-1);assert(s.cursor==3 && s.program.selected==7);
 s.enable(false,h);assert(s.program.selected==7); // OFF preserves queue
 s.advance({true,true,20,20,4,128},m);assert(s.program.active==7);
 for(int i=0;i<kSetCount;++i){s.assign(i,-1);}assert(!s.on);
 // External recall does not erase the reached terminal for RESET.
 SetEngine resetAfterExternal;resetAfterExternal.assign(0,3);resetAfterExternal.assign(6,7);resetAfterExternal.on=true;
 resetAfterExternal.pad(6,{true,false,0,0,4,128},m);
 resetAfterExternal.request(9,RequestOrigin::External,-1,{true,false,0,0,4,128},m);
 resetAfterExternal.reset();resetAfterExternal.play(h,m);assert(resetAfterExternal.queuedPosition==0);
 // SET ON reanchors an old cursor on the current program, including while stopped.
 for(bool moving : {false,true}){
  const HostPosition position{true,moving,1,0,4,128};
  SetEngine reanchor;reanchor.assign(0,6);reanchor.assign(2,3);reanchor.assign(4,7);
  reanchor.cursor=0;reanchor.restartTerminal=true;reanchor.program.active=3;
  reanchor.enable(true,position);
  assert(reanchor.on&&reanchor.cursor==2&&reanchor.activePosition==2);
  assert(reanchor.program.active==3&&reanchor.program.selected==-1);
  const auto next=reanchor.play(position,m);
  assert(moving?reanchor.program.selected==7:next.activated==7);
 }
 // Enabling SET keeps the playing position as the anchor even with a pending SONG.
 SetEngine pending;pending.assign(0,3);pending.assign(2,7);pending.assign(4,9);
 pending.program.active=3;pending.cursor=0;
 const HostPosition playing{true,true,1,0,4,128};
 pending.request(7,RequestOrigin::Page,-1,playing,m);
 pending.enable(true,playing);
 assert(pending.cursor==0&&pending.activePosition==0&&pending.program.selected==7);
 pending.play(playing,m);assert(pending.program.selected==7&&pending.queuedPosition==2);
 // An unmatched program leaves the historical cursor alone.
 SetEngine outside;outside.assign(3,6);outside.cursor=3;outside.program.active=19;
 outside.enable(true,playing);assert(outside.on&&outside.cursor==3&&outside.activePosition==-1);

 // An explicit PAGE repeat reloads the active song in SET OFF only.
 SetEngine page;page.program.active=3;
 page.request(6,RequestOrigin::Page,-1,playing,m);
 assert(page.request(3,RequestOrigin::Page,-1,playing,m).activated<0);
 assert(page.program.selected==3&&page.program.active==3);
 assert(page.advance({true,true,3.99,0,4,128},m).activated<0);
 const auto reload=page.advance({true,true,4,4,4,128},m);
 assert(reload.activated==3&&reload.sendPC&&reload.newCycle);
 const auto stoppedReload=page.request(3,RequestOrigin::Page,-1,{true,false,4,4,4,128},m);
 assert(stoppedReload.activated==3&&stoppedReload.sendPC&&stoppedReload.newCycle);
 page.assign(0,3);page.enable(true,playing);
 page.request(6,RequestOrigin::Page,-1,playing,m);
 page.request(3,RequestOrigin::Page,-1,playing,m);assert(page.program.selected==-1);
 // Failed SET output keeps effective cursor and pending occurrence separate.
 SetEngine failed;failed.assign(0,3);failed.assign(1,7);failed.on=true;
 failed.play({true,false,0,0,4,128},m);
 failed.play(h,m);auto failedAction=failed.advance({true,true,20,20,4,128},m);
 failed.outputFailed(3,failedAction.activated);
 assert(failed.cursor==0&&failed.program.active==3&&failed.program.selected==7&&failed.queuedPosition==1);
 // STOPPED repeated recall must still apply stored tempo.
 ProgramEngine p;p.request(3,true,false,{true,false,0,0,4,128},m);
 assert(p.request(3,true,false,{true,false,0,0,4,128},m).tempo==117);
 bool pressed=false;
 assert(xonePlayEvent(0x9E,12,127,pressed)&&pressed);
 assert(xonePlayEvent(0x9E,12,0,pressed)&&!pressed);
 assert(xonePlayEvent(0x8E,12,64,pressed)&&!pressed);
 assert(!xonePlayEvent(0x9D,12,127,pressed));
 assert(!xonePlayEvent(0xBE,12,127,pressed));
 PressRelease gesture;
 assert(gesture.event(true,0)==Gesture::None);
 assert(gesture.event(false,.2)==Gesture::Short);
 assert(gesture.event(false,.3)==Gesture::None);
 assert(gesture.event(true,1)==Gesture::None);
 assert(gesture.event(false,1.6)==Gesture::Long);
 assert(gesture.event(true,2)==Gesture::None);gesture.cancel();
 assert(gesture.event(false,3)==Gesture::None);
 std::cout<<"SET cursor, duplicates, queue replacement, terminal/reset, gesture PASS\n";

 // SET-009/010: a stopped start resumes a matching SONG; an outsider
 // enters at the retained cursor, including the first PLAY while moving.
 for(int cursor=0;cursor<9;cursor++){
  SetEngine x;
  for(int j=0;j<9;j++)x.assign(j,j+2);
  x.cursor=cursor;x.program.active=40;
  x.enable(true,playing);
  assert(x.program.active==40&&x.program.selected<0&&x.cursor==cursor);
  auto y=x;
  auto recalled=y.prepareStart({true,false,0,0,4,120},m);
  assert(recalled.activated==cursor+2&&y.cursor==cursor);
  assert(y.prepareStart({true,false,0,0,4,120},m).activated<0);
  x.play(playing,m);assert(x.program.active==40&&x.program.selected==cursor+2);
  x.play(playing,m);assert(x.program.selected==(cursor==8?10:cursor+3));
 }
 SetEngine duplicate;
 duplicate.assign(1,7);duplicate.assign(4,7);duplicate.cursor=4;
 duplicate.program.active=7;duplicate.enable(true,playing);
 assert(duplicate.cursor==4);
 duplicate.enable(false,playing);duplicate.program.active=16;
 assert(duplicate.prepareStart({true,false,0,0,4,120},m).activated<0);
 std::cout<<"SET-009/010 stopped recall, repeat, duplicate and OFF PASS\n";
 // The saved cursor may point to a trailing empty slot.
 SetEngine gap;gap.assign(0,0);gap.assign(8,5);gap.cursor=9;gap.program.active=40;
 gap.enable(true,playing);auto stoppedGap=gap;
 gap.play(playing,m);assert(gap.program.selected==0&&gap.program.active==40);
 assert(stoppedGap.prepareStart({true,false,0,0,4,120},m).activated==0);

 // SON-004: opening follows SET contents, independent of ON/cursor.
 for(bool on:{false,true}) {
  SetEngine open;open.assign(3,17);open.assign(8,4);open.on=on;open.cursor=8;
  assert(open.openingSong(22)==17 && open.cursor==8 && open.on==on);
  auto a=open.request(open.openingSong(22),RequestOrigin::Page,-1,{true,false,0,0,4,120},m);
  assert(a.activated==17 && open.program.selected==-1);
 }
 assert(SetEngine{}.openingSong(22)==22);
 assert(SetEngine{}.openingSong(-1)==0);
 assert(SetEngine{}.openingSong(64)==0);
}
