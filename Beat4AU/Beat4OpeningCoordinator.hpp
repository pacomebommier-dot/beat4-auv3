#pragma once
#include "Beat4OpeningGate.hpp"
#include <cmath>
namespace beat4 {
// Single render owner. Full-state binding publishes an epoch from the worker.
inline uint64_t packOpeningEpoch(const PresetEpoch& e) noexcept {
 uint64_t v=0; for(size_t i=0;i<e.size();++i)v|=uint64_t(e[i]&127)<<(7*i);return v;
}
inline PresetEpoch unpackOpeningEpoch(uint64_t v) noexcept {
 PresetEpoch e{};for(auto& x:e){x=v&127;v>>=7;}return e;
}
inline std::array<uint8_t,40> openingChallenge(const PresetEpoch& e,const OpeningToken& t) noexcept {
 auto b=openingProofMessage({e,t,OpeningRole::Bank,0,0,false});b[6]=3;return b;
}
class OpeningCoordinator {
 OpeningGate gate; PresetEpoch epoch{};OpeningToken token{},verifyID{};
 uint64_t epochWord=0,counter=0;double lastChallenge=-1,lastVerify=-1,started=0;
 std::array<double,3> lastProof{{-1,-1,-1}};bool uncertain=false;
 void restart(double now) noexcept {
  ++counter;token={};verifyID={};for(size_t i=0;i<8;++i){token[i]=epoch[i];verifyID[i]=epoch[i];}
  for(size_t i=0;i<7;++i){token[8+i]=(counter>>(i*7))&127;verifyID[8+i]=token[8+i];}
  token[15]=1;verifyID[15]=2;gate.begin(epoch,token);
  lastChallenge=lastVerify=-1;lastProof.fill(-1);started=now;
 }
public:
 bool pending()const noexcept{return !gate.allowMusicalRequest();}
 bool faulted()const noexcept{return uncertain;}
 bool bound()const noexcept{return epochWord!=0;}
 bool bind(uint64_t word,double now) noexcept {
  if(word==epochWord)return false;
  epochWord=word;epoch=unpackOpeningEpoch(word);uncertain=false;gate=OpeningGate{};
  if(word)restart(now);
  return true;
 }
 bool consume(const uint8_t* b,size_t n,double now) noexcept {
  OpeningProof p{};if(!decodeOpeningProof(b,n,p))return false;
  if(!pending()||!bound()||uncertain)return true;
  if(gate.proof(p))lastProof[size_t(p.role)]=now;
  return true;
 }
 bool consumeReply(const PresetReply& r) noexcept {
  if(!bound()||r.epoch!=epoch||r.id!=verifyID)return false;
  if(pending()&&!uncertain)gate.verified(r);
  return true;
 }
 template<class Send,class Verify> void poll(double now,Send&& send,Verify&& verify) noexcept {
  if(!bound()||!pending()||uncertain||!std::isfinite(now))return;
  if(gate.phase()==OpeningPhase::Fault||now-started>20.0)restart(now);
  for(double t:lastProof)if(t>=0&&now-t>1.0){gate.invalidate();restart(now);break;}
  if(lastChallenge<0||now-lastChallenge>=.20){auto b=openingChallenge(epoch,token);if(send(b))lastChallenge=now;}
  if(gate.phase()==OpeningPhase::AwaitVerify&&(lastVerify<0||now-lastVerify>=.25)){
   PresetRequest r;if(gate.verificationRequest(verifyID,r)&&verify(r))lastVerify=now;
  }
 }
 template<class F> bool tryOpen(double now,bool valid,bool moving,bool output,F&& f) noexcept {
  if(uncertain||!bound())return false;
  for(double t:lastProof)if(t<0||now-t>1.0)return false;
  return gate.tryOpen(valid,moving,output,[&](){auto a=f();if(a==OpeningGate::ApplyResult::Uncertain)uncertain=true;return a;});
 }
};
}
