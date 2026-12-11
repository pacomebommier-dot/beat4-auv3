#pragma once
#include "Beat4PresetStore.hpp"
#include <atomic>
#include <memory>

namespace beat4 {
using PresetEpoch=std::array<uint8_t,8>;
enum class PresetCommand:uint8_t {Hello,Read,Save,Delete,Verify};
enum class PresetReplyCode:uint8_t {OK,Duplicate,Unbound,NotAdopted,StaleEpoch,Invalid,Conflict,Full,StorageError,Changed};
struct PresetRequest {PresetCommand command=PresetCommand::Hello;PresetEpoch epoch{};PresetOperationID id{};int slot=0;uint32_t clock=0;PresetRecord record{};};
struct PresetReply {PresetReplyCode code=PresetReplyCode::Invalid;PresetEpoch epoch{};PresetOperationID id{};int slot=0;uint32_t receipt=0,clock=0;PresetRecord current{};};
// Private B4J/B4A v1. All payload bytes are 7-bit. IDs are byte arrays,
// never combined into a floating point number in the Mozaic receiver.
inline bool preset7Bit(const uint8_t* b,size_t n) noexcept {for(size_t i=0;i<n;++i)if(b[i]>=128)return false;return true;}
inline bool presetHeader(const uint8_t* b,size_t n,size_t expected,uint8_t type) noexcept {
 return b&&n==expected&&b[0]==0xf0&&b[1]==0x7d&&b[2]=='B'&&b[3]=='4'&&b[4]==type&&b[5]==1&&b[n-1]==0xf7&&preset7Bit(b+1,n-2);
}
inline void presetPut7(uint8_t*& p,uint32_t v,int n) noexcept {while(n--){*p++=uint8_t(v&127);v>>=7;}}
inline uint32_t presetGet7(const uint8_t*& p,int n) noexcept {uint32_t v=0;for(int i=0;i<n;++i)v|=uint32_t(*p++)<<(i*7);return v;}
inline std::array<uint8_t,85> presetRequestMessage(const PresetRequest& r) noexcept {
 std::array<uint8_t,85> b{0xf0,0x7d,'B','4','J',1};auto p=b.data()+6;*p++=uint8_t(r.command);for(auto v:r.epoch)*p++=v;for(auto v:r.id)*p++=v;presetPut7(p,r.slot,2);presetPut7(p,r.clock,3);for(auto v:r.record.values)presetPut7(p,v+1,3);*p=0xf7;return b;
}
inline bool decodePresetRequest(const uint8_t* b,size_t n,PresetRequest& r) noexcept {
 if(!presetHeader(b,n,85,'J'))return false;
 auto p=b+6;PresetRequest x;x.command=PresetCommand(*p++);if(uint8_t(x.command)>uint8_t(PresetCommand::Verify))return false;
 for(auto& v:x.epoch)v=*p++;
 for(auto& v:x.id)v=*p++;
 if(!validOperationID(x.id))return false;
 x.slot=int(presetGet7(p,2));x.clock=presetGet7(p,3);
 if(x.slot<0||x.slot>=presetSlotCount||x.clock>PresetLedger::maxOperations)return false;
 x.record.kind=x.command==PresetCommand::Save?PresetKind::Present:x.command==PresetCommand::Delete?PresetKind::Deleted:PresetKind::Missing;
 for(int i=0;i<16;++i){const int v=int(presetGet7(p,3))-1;if(v< -1||v>(i==14?16383:127))return false;x.record.values[i]=v;}
 r=x;return true;
}
inline std::array<uint8_t,92> presetReplyMessage(const PresetReply& r) noexcept {
 std::array<uint8_t,92> b{0xf0,0x7d,'B','4','A',1};auto p=b.data()+6;*p++=uint8_t(r.code);for(auto v:r.epoch)*p++=v;for(auto v:r.id)*p++=v;presetPut7(p,r.slot,2);*p++=uint8_t(r.current.kind);presetPut7(p,r.receipt,3);presetPut7(p,uint32_t(r.current.revision),3);presetPut7(p,r.clock,3);for(auto v:r.current.values)presetPut7(p,v+1,3);*p=0xf7;return b;
}
// One producer and one consumer per queue. No allocation, locks, or IO on
// the render thread. A full input queue yields no ACK; resend same request ID.
template<class T,size_t N> class PresetQueue {
 static_assert(N>=2);std::array<T,N> data{};std::atomic<size_t> rd{0},wr{0};
public:
 bool push(const T& v) noexcept {auto w=wr.load(std::memory_order_relaxed),next=(w+1)%N;if(next==rd.load(std::memory_order_acquire))return false;data[w]=v;wr.store(next,std::memory_order_release);return true;}
 bool peek(T& v)const noexcept {auto r=rd.load(std::memory_order_relaxed);if(r==wr.load(std::memory_order_acquire))return false;v=data[r];return true;}
 void pop() noexcept {auto r=rd.load(std::memory_order_relaxed);rd.store((r+1)%N,std::memory_order_release);}
 bool full()const noexcept {auto w=wr.load(std::memory_order_relaxed);return (w+1)%N==rd.load(std::memory_order_acquire);}
};
class PresetBridge {
 PresetQueue<PresetRequest,65> requests;PresetQueue<PresetReply,65> replies;
 std::unique_ptr<PresetStore> store;PresetEpoch epoch{}; // worker only
public:
 // Explicit lineage only. Rebinding and service must be serialized by owner.
 // Do not infer this ID from file name or FLOOR ID. Do not auto-adopt legacy.
 void bind(const std::string& root,const std::string& lineage,const PresetEpoch& fresh) {
  store.reset();epoch=fresh;if(!lineage.empty()&&preset7Bit(fresh.data(),fresh.size())&&fresh!=PresetEpoch{})store=std::make_unique<PresetStore>(root,lineage);
 }
 bool receive(const uint8_t* b,size_t n) noexcept {PresetRequest r;if(!decodePresetRequest(b,n,r))return false;requests.push(r);return true;}
 bool peekReply(PresetReply& r)const noexcept{return replies.peek(r);}
 void popReply()noexcept{replies.pop();}
 // Only non-realtime worker calls. A blocked output queue prevents further
 // writes until prior committed responses can be delivered.
 void service(size_t budget=16){PresetRequest r;while(budget--&&!replies.full()&&requests.peek(r)){auto a=execute(r);if(!replies.push(a))break;requests.pop();}}
private:
 PresetReply execute(const PresetRequest& r){
  PresetReply a;a.epoch=epoch;a.id=r.id;a.slot=r.slot;
  if(!store){a.code=PresetReplyCode::Unbound;return a;}
  if(r.command!=PresetCommand::Hello&&r.epoch!=epoch){a.code=PresetReplyCode::StaleEpoch;return a;}
  PresetLedger l;
  if(r.command==PresetCommand::Save||r.command==PresetCommand::Delete){
   uint64_t receipt=0;auto status=store->save(r.id,r.slot,r.record,receipt,l);
   switch(status){
    case PresetEditResult::Committed:a.code=PresetReplyCode::OK;break;
    case PresetEditResult::Duplicate:a.code=PresetReplyCode::Duplicate;break;
    case PresetEditResult::Invalid:a.code=PresetReplyCode::Invalid;return a;
    case PresetEditResult::NotAdopted:a.code=PresetReplyCode::NotAdopted;return a;
    case PresetEditResult::Conflict:a.code=PresetReplyCode::Conflict;return a;
    case PresetEditResult::Full:a.code=PresetReplyCode::Full;return a;
    case PresetEditResult::StorageError:a.code=PresetReplyCode::StorageError;return a;
   }
   a.receipt=uint32_t(receipt);
  }else{
   if(!store->read(l)){a.code=PresetReplyCode::StorageError;return a;}
   if(!l.baselineAdopted){a.code=PresetReplyCode::NotAdopted;return a;}
   a.code=r.command==PresetCommand::Verify&&r.clock!=l.clock?PresetReplyCode::Changed:PresetReplyCode::OK;
  }
  a.clock=uint32_t(l.clock);a.current=l.slots[r.slot];return a;
 }
};
}
