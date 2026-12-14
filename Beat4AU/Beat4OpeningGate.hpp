#pragma once
#include "Beat4PresetBridge.hpp"
#include <utility>
namespace beat4 {
// C09 software restoration status. This is not physical AUM/Circuit readback.
using OpeningToken=PresetOperationID;
enum class OpeningRole:uint8_t {Bank,LiveM2,LiveM3};
struct OpeningProof {
 PresetEpoch epoch{}; OpeningToken token{}; OpeningRole role=OpeningRole::Bank;
 uint32_t generation=0,clock=0;
 bool restored=false;
};
inline bool validOpeningProof(const OpeningProof& p) noexcept {
 return p.epoch!=PresetEpoch{}&&preset7Bit(p.epoch.data(),8)&&validOperationID(p.token)&&preset7Bit(p.token.data(),16)&&
  uint8_t(p.role)<=2&&p.generation>0&&p.generation<=8388607&&p.clock<=PresetLedger::maxOperations&&
  (p.role!=OpeningRole::Bank||!p.restored);
}
inline std::array<uint8_t,40> openingProofMessage(const OpeningProof& x) noexcept {
 std::array<uint8_t,40> b{0xf0,0x7d,'B','4','O',2}; auto p=b.data()+6;
 *p++=uint8_t(x.role);*p++=x.restored?1:0;
 for(auto v:x.epoch)*p++=v;
 for(auto v:x.token)*p++=v;
 presetPut7(p,x.generation,4);presetPut7(p,x.clock,3);*p=0xf7;return b;
}
inline bool decodeOpeningProof(const uint8_t* b,size_t n,OpeningProof& result) noexcept {
 if(!b||n!=40||b[0]!=0xf0||b[1]!=0x7d||b[2]!='B'||b[3]!='4'||b[4]!='O'||b[5]!=2||b[39]!=0xf7||!preset7Bit(b+1,n-2))return false;
 auto p=b+6;OpeningProof x;x.role=OpeningRole(*p++);const auto flags=*p++;
 if(flags>1)return false;
 x.restored=flags==1;
 for(auto& v:x.epoch)v=*p++;
 for(auto& v:x.token)v=*p++;
 x.generation=presetGet7(p,4);x.clock=presetGet7(p,3);
 if(!validOpeningProof(x))return false;
 result=x;return true;
}
enum class OpeningPhase {Unbound,AwaitProof,AwaitVerify,Ready,Opened,Fault};
class OpeningGate {
 PresetEpoch epoch{};OpeningToken token{};uint32_t generation=0,clock=0;
 std::array<bool,3> seen{}; OpeningPhase phase_=OpeningPhase::Unbound;
 PresetOperationID verifyID{};
public:
 OpeningPhase phase()const noexcept{return phase_;}
 bool begin(const PresetEpoch& e,const OpeningToken& t) noexcept {
  if(e==PresetEpoch{}||!preset7Bit(e.data(),e.size())||!validOperationID(t)||!preset7Bit(t.data(),t.size())||(e==epoch&&t==token))return false;
  epoch=e;token=t;generation=clock=0;seen.fill(false);verifyID={};phase_=OpeningPhase::AwaitProof;return true;
 }
 bool invalidate() noexcept {
  if(phase_==OpeningPhase::Opened||phase_==OpeningPhase::Unbound)return false;
  seen.fill(false);phase_=OpeningPhase::Fault;return true;
 }
 bool proof(const OpeningProof& p) noexcept {
  if(phase_!=OpeningPhase::AwaitProof&&phase_!=OpeningPhase::AwaitVerify&&phase_!=OpeningPhase::Ready)return false;
  if(!validOpeningProof(p)||p.epoch!=epoch||p.token!=token)return false;
  if(p.role!=OpeningRole::Bank&&!p.restored){
   if(seen[size_t(p.role)])invalidate();
   return false;
  }
  if(generation==0){generation=p.generation;clock=p.clock;}
  if(p.generation!=generation||p.clock!=clock){invalidate();return false;}
  seen[size_t(p.role)]=true;
  if(phase_==OpeningPhase::AwaitProof&&seen[0]&&seen[1]&&seen[2])phase_=OpeningPhase::AwaitVerify;
  return true;
 }
 bool verificationRequest(const PresetOperationID& id,PresetRequest& req) noexcept {
  if(phase_!=OpeningPhase::AwaitVerify||!validOperationID(id)||!preset7Bit(id.data(),id.size())||id==token)return false;
  if(validOperationID(verifyID)&&id!=verifyID)return false;
  verifyID=id;req={};req.command=PresetCommand::Verify;req.epoch=epoch;req.id=id;req.clock=clock;req.record.values.fill(-1);return true;
 }
 bool verified(const PresetReply& r) noexcept {
  if(phase_!=OpeningPhase::AwaitVerify||!validOperationID(verifyID)||r.id!=verifyID||r.epoch!=epoch||r.slot!=0)return false;
  if(r.code==PresetReplyCode::StorageError)return false;
  if(r.code!=PresetReplyCode::OK||r.clock!=clock||r.receipt!=0){invalidate();return false;}
  phase_=OpeningPhase::Ready;return true;
 }
 enum class ApplyResult{NoActivation,Committed,Uncertain};
 template<class F> bool tryOpen(bool validTransport,bool moving,bool output,F&& apply) noexcept {
  if(phase_!=OpeningPhase::Ready||!validTransport||moving||!output)return false;
  const auto status=std::forward<F>(apply)();
  if(status==ApplyResult::Committed){phase_=OpeningPhase::Opened;return true;}
  if(status==ApplyResult::Uncertain)invalidate();
  return false;
 }
 bool allowMusicalRequest() const noexcept {return phase_==OpeningPhase::Opened;}
};
}
