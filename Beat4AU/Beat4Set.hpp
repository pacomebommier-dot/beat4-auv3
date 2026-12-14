#pragma once
#include "Beat4Program.hpp"
namespace beat4 {
// XONE K2 documented integration: physical channel15 (index14), note12.
// NoteOff and NoteOn velocity0 both terminate the held gesture.
inline bool xonePlayEvent(uint8_t status,uint8_t note,uint8_t velocity,bool& pressed) noexcept {
 if(note!=12 || (status!=0x9E&&status!=0x8E))return false;
 pressed=status==0x9E&&velocity>0;return true;
}
// XONE K2 BASE 4.3, physical channel 15, with layers disabled.
inline constexpr uint8_t xoneRampNote=26, xoneRampAmberNote=xoneRampNote+36;
inline bool xoneRampPress(uint8_t status,uint8_t note,uint8_t velocity) noexcept {
 return status==0x9E&&note==xoneRampNote&&velocity>0;
}
// Saved settings use the draft layout, with 64 for a named song without a duration.
inline int xoneRampActivation(int pc,int saved,int draft) noexcept {
 if(pc<0||saved==0)return 0;
 const int settings=((draft>>6)-1==pc)?(draft&63):(saved&63);
 if(settings&1)return 0;
 const int bars=(settings>>1)-1;
 return ((pc+1)<<6)|(((bars<0?4:bars)+1)<<1)|1;
}
enum class RequestOrigin { None, Set, Page, External, CircuitQueued };
enum class Gesture { None, Short, Long };
// Technical default matches UIKit's existing long-press recognizer (0.5s).
struct PressRelease {
 static constexpr double longSeconds=.5;
 bool down=false;double start=0;
 Gesture event(bool pressed,double seconds) noexcept {
  if(pressed){if(!down){down=true;start=seconds;}return Gesture::None;}
  if(!down)return Gesture::None;
  down=false;return seconds-start>=longSeconds?Gesture::Long:Gesture::Short;
 }
 void cancel() noexcept {down=false;}
};
// Latch MAJ at RED press. Releasing MAJ first still consumes the RED release.
struct XoneSetGesture {
 PressRelease red;
 bool majDown=false, setChord=false;
 enum class Action { None, Short, Long, ToggleSet };
 Action event(uint8_t note,bool pressed,double seconds) noexcept {
  if(note==31){majDown=pressed;return Action::None;}
  if(note!=12)return Action::None;
  if(pressed&&!red.down)setChord=majDown;
  const Gesture gesture=red.event(pressed,seconds);
  if(gesture==Gesture::None)return Action::None;
  const bool toggle=setChord;setChord=false;
  if(toggle)return Action::ToggleSet;
  return gesture==Gesture::Long?Action::Long:Action::Short;
 }
 void cancel() noexcept {red.cancel();majDown=false;setChord=false;}
};
inline int redLedNote(bool moving,bool setOn) noexcept {
 return moving?(setOn?12:16):-1;
}
// Render-thread owner. No secondary queue: ProgramEngine.selected is authoritative.
struct SetEngine {
 ProgramEngine program;
 std::array<int,kSetCount> slots{{-1,-1,-1,-1,-1,-1,-1,-1,-1,-1}};
 bool on=false,restartTerminal=false,advanceFromCursor=false,startAtCursor=false;
 int cursor=-1,activePosition=-1,queuedPosition=-1,reachedPosition=-1;
 RequestOrigin origin=RequestOrigin::None;
 int beforeCursor=-1,beforeActive=-1,beforeQueued=-1,beforeReached=-1;
 RequestOrigin beforeOrigin=RequestOrigin::None;
 int first() const noexcept {for(int i=0;i<kSetCount;++i)if(slots[i]>=0)return i;return -1;}
 // Opening selection is independent of SET ON/OFF and its old cursor.
 int openingSong(int savedActive) const noexcept {
  const int index=first();
  return index>=0?slots[index]:(savedActive>=0&&savedActive<64?savedActive:0);
 }
 ProgramAction openStopped(int savedActive,const HostPosition& h,const ProgramMemory& m) noexcept {
  if(!h.valid||h.moving)return {};
  const int index=first();
  return index>=0?pad(index,h,m):request(openingSong(savedActive),RequestOrigin::Page,-1,h,m);
 }
 int last() const noexcept {for(int i=kSetCount-1;i>=0;--i)if(slots[i]>=0)return i;return -1;}
 void toggleFromXone() noexcept {enable(!on);}
 void assign(int index,int pc) noexcept {
  if(index<0||index>=kSetCount||pc< -1||pc>=64)return;
  slots[index]=pc;if(first()<0)on=false;
 }
 int positionFor(int pc,int preferred=-1) const noexcept {
  if(pc<0)return -1;
  if(preferred>=0&&preferred<kSetCount&&slots[preferred]==pc)return preferred;
  for(int i=0;i<kSetCount;++i)if(slots[i]==pc)return i;
  return -1;
 }
 void enable(bool value,const HostPosition& = {}) noexcept {
  if(value&&!on){
   // SET-010/Q36: the cursor occurrence has priority over the old activePosition.
   const int playing=positionFor(program.active,cursor);
   if(playing>=0){
    cursor=activePosition=reachedPosition=playing;
    restartTerminal=false;advanceFromCursor=true;startAtCursor=false;
   }else{
    // SET-002/005/010 Q37: do not advance past the current cursor on the first PLAY.
    startAtCursor=true;advanceFromCursor=false;
   }
  }
  on=value&&first()>=0;
  if(!on)startAtCursor=false;
 }
 ProgramAction request(int pc,RequestOrigin source,int index,const HostPosition& h,const ProgramMemory& m) noexcept {
  if(pc<0||pc>=64)return {};
  advanceFromCursor=false;if(source==RequestOrigin::Set)startAtCursor=false;origin=source;queuedPosition=source==RequestOrigin::Set?index:-1;
  const bool repeatFromPage=source==RequestOrigin::Page&&!on&&pc==program.active;
  auto a=program.request(pc,source!=RequestOrigin::CircuitQueued,source==RequestOrigin::CircuitQueued,h,m,source==RequestOrigin::Set||repeatFromPage);
  executed(a);return a;
 }
 ProgramAction pad(int index,const HostPosition& h,const ProgramMemory& m) noexcept {
  if(index<0||index>=kSetCount||slots[index]<0)return {};
  cursor=index;restartTerminal=false;
  return request(slots[index],RequestOrigin::Set,index,h,m);
 }
 // SET-009/Q35: stopped PLAY resumes an existing SONG, without NEXT.
 ProgramAction resumeStopped(const HostPosition& h,const ProgramMemory& m) noexcept {
  if(!h.valid||h.moving||!on||first()<0)return {};
  stop();
  const int playing=positionFor(program.active,cursor);
  if(playing>=0){
   cursor=activePosition=reachedPosition=playing;
   restartTerminal=false;advanceFromCursor=false;startAtCursor=false;
   return {};
  }
  const int index=cursor>=0&&cursor<kSetCount&&slots[cursor]>=0?cursor:first();
  return pad(index,h,m);
 }
 ProgramAction play(const HostPosition& h,const ProgramMemory& m) noexcept {
  if(!on||first()<0)return {};
  if(!h.moving)return resumeStopped(h,m);
  if(startAtCursor){
   const int index=cursor>=0&&cursor<kSetCount&&slots[cursor]>=0?cursor:first();
   restartTerminal=false;
   return request(slots[index],RequestOrigin::Set,index,h,m);
  }
  int base=!advanceFromCursor&&program.selected>=0&&origin==RequestOrigin::Set?queuedPosition:cursor;
  int next=-1;
  if(base<0 || restartTerminal || (base>=last()&&(base>=kSetCount||slots[base]<0)))next=first();
  else {for(int i=base+1;i<kSetCount;++i)if(slots[i]>=0){next=i;break;}if(next<0)next=last();}
  restartTerminal=false;
  return request(slots[next],RequestOrigin::Set,next,h,m);
 }
 void executed(ProgramAction a) noexcept {
  if(a.activated<0)return;
  advanceFromCursor=false;
  beforeCursor=cursor;beforeActive=activePosition;beforeQueued=queuedPosition;beforeOrigin=origin;beforeReached=reachedPosition;
  activePosition=origin==RequestOrigin::Set?queuedPosition:-1;
  if(activePosition>=0){if(!restartTerminal)cursor=activePosition;reachedPosition=activePosition;}
  queuedPosition=-1;origin=RequestOrigin::None;
 }
 ProgramAction advance(const HostPosition& h,const ProgramMemory& m) noexcept {
  auto a=program.advance(h,m);executed(a);
  if(program.selected<0){queuedPosition=-1;origin=RequestOrigin::None;}
  return a;
 }
 // A Circuit 0..63 PC is a hardware confirmation, not an unexecuted request.
 ProgramAction confirm(int pc,const HostPosition& h,const ProgramMemory& m) noexcept {
  const bool matching=program.selected==pc;
  if(!matching){origin=RequestOrigin::External;queuedPosition=-1;}
  auto a=program.request(pc,false,false,h,m);executed(a);return a;
 }
 void outputFailed(int previous,int requested) noexcept {
  reachedPosition=beforeReached;cursor=beforeCursor;activePosition=beforeActive;queuedPosition=beforeQueued;origin=beforeOrigin;
  program.outputFailed(previous,requested);
 }
 void stop() noexcept {program.cancel();queuedPosition=-1;origin=RequestOrigin::None;}
 // Legacy persisted name: restartTerminal now means restart at the first filled
 // occurrence after any RESET, not just after reaching the terminal pad.
 void configure(const std::array<int,kSetCount>& assignments,bool enabled,int position,bool restart) noexcept {
  slots=assignments;advanceFromCursor=false;startAtCursor=false;
  cursor=first()<0?-1:(position==-1?-1:(position>=0&&position<kSetCount?position:first()));
  on=enabled&&first()>=0;restartTerminal=restart&&cursor>=0;
  activePosition=-1;reachedPosition=-1;
  // A queued SONG belongs to the old SET. Preserve its PC, not its old index.
  if(origin==RequestOrigin::Set){origin=RequestOrigin::External;queuedPosition=-1;}
 }
 void reset() noexcept {cursor=first();restartTerminal=cursor>=0;startAtCursor=false;}
};
}
