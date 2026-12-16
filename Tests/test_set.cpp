#include "../Beat4AU/Beat4Set.hpp"
#include <cassert>
#include <iostream>
using namespace beat4;
int main(){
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

 for(bool on:{false,true})for(int pc=0;pc<64;++pc)for(int slot=0;slot<10;++slot){
  SetEngine open;open.assign(slot,pc);
  if(slot<9)open.assign(slot+1,(pc+1)%64);
  open.on=on;open.cursor=9;open.program.selected=(pc+2)%64;
  assert(open.openingSong((pc+3)%64)==pc);
  assert(open.cursor==9&&open.on==on&&open.program.selected==(pc+2)%64);
  auto action=open.request(open.openingSong(0),RequestOrigin::Page,-1,{true,false,0,0,4,120},m);
  assert(action.activated==pc&&open.program.selected==-1&&open.cursor==9);
 }
 for(int pc=-1;pc<=64;++pc)assert(SetEngine{}.openingSong(pc)==(pc>=0&&pc<64?pc:0));
 std::cout<<"SON-004 first populated slot and empty SET fallback PASS\n";

 for(bool valid:{false,true})for(bool output:{false,true}){
  HostPosition host{valid,false,0,0,4,120};SetEngine ui;std::atomic<int> pending{49};
  int pc=takePageSelection(pending,host,output);
  if(!valid||!output){
   assert(pc==-1&&pending.load()==49);
   pending.store(10);
   host.valid=true;pc=takePageSelection(pending,host,true);
   assert(pc==10);
  }else assert(pc==49);
  assert(ui.request(pc,RequestOrigin::Page,-1,host,m).activated==pc);
  assert(takePageSelection(pending,host,true)==-1);
 }
 std::cout<<"STOP page selection retained, latest wins, no duplicate PASS\n";
}
