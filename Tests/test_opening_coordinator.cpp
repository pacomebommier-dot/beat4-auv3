#include "../Beat4AU/Beat4OpeningCoordinator.hpp"
#include <cassert>
#include <iostream>
using namespace beat4;
int main(){
 OpeningCoordinator c; PresetEpoch e{1,2,3,4,5,6,7,8};const auto word=packOpeningEpoch(e);
 assert(c.bind(word,0));assert(c.pending());assert(!c.bind(word,0));
 std::array<uint8_t,40> ch{};PresetRequest req{};int verifies=0;
 auto poll=[&](double now){c.poll(now,[&](auto b){ch=b;return true;},[&](auto r){req=r;++verifies;return true;});};
 poll(0);assert(ch[5]==2&&ch[6]==3&&verifies==0);OpeningToken t{};std::copy(ch.begin()+16,ch.begin()+32,t.begin());
 auto proof=[&](OpeningRole role,bool restored,double now, uint32_t clock=1){auto b=openingProofMessage({e,t,role,6,clock,restored});assert(c.consume(b.data(),b.size(),now));};
 proof(OpeningRole::Bank,false,.1);proof(OpeningRole::LiveM2,true,.1);poll(.1);assert(verifies==0);
 proof(OpeningRole::LiveM3,true,.2);poll(.2);assert(verifies==1);auto id=req.id;
 poll(.5);assert(verifies==2&&id==req.id);PresetReply r{};r.id=id;r.epoch=e;r.code=PresetReplyCode::OK;r.clock=1;assert(c.consumeReply(r));
 int activations=0;auto apply=[&](){++activations;return OpeningGate::ApplyResult::Committed;};
 assert(!c.tryOpen(.5,true,true,true,apply));assert(c.tryOpen(.5,true,false,true,apply));assert(!c.pending()&&activations==1);assert(!c.tryOpen(.5,true,false,true,apply));
 e[0]=9;assert(c.bind(packOpeningEpoch(e),1));poll(1);assert(ch[8]==9);auto old=t;std::copy(ch.begin()+16,ch.begin()+32,t.begin());assert(t!=old);
 proof(OpeningRole::Bank,false,1.1);proof(OpeningRole::LiveM2,true,1.1);proof(OpeningRole::LiveM3,true,1.1);poll(1.1);r.id=req.id;r.epoch=e;assert(c.consumeReply(r));
 assert(!c.tryOpen(2.2,true,false,true,apply));poll(2.2);assert(c.pending());assert(ch[6]==3);std::copy(ch.begin()+16,ch.begin()+32,t.begin());
 proof(OpeningRole::Bank,false,2.3);proof(OpeningRole::LiveM2,true,2.3);proof(OpeningRole::LiveM3,true,2.3);poll(2.3);r.id=req.id;assert(c.consumeReply(r));
 assert(!c.tryOpen(2.3,true,false,true,[]{return OpeningGate::ApplyResult::Uncertain;}));assert(c.faulted());poll(30);assert(c.pending());assert(!c.tryOpen(30,true,false,true,apply));
 std::cout<<"C09 opening coordinator PASS\n";
}
