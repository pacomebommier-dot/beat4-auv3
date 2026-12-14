#include "../Beat4AU/Beat4Producer.hpp"
#include "../Beat4AU/Beat4PresetTimeline.hpp"
#include <cassert>
int main(){
 using namespace beat4;
 for(uint64_t id : {1ULL,127ULL,128ULL,65536ULL,0x8000000000000000ULL,~0ULL}){
    auto p=withProducer(presetFrameMessage({}),id);
    auto k=withProducer(koalaFrame(9,32,1),id);
    assert(p.size()==38 && k.size()==25 && p[5]==2 && k[5]==2);
    uint64_t seen=0;
    for(int i=0;i<10;++i){
        assert(p[27+i]==k[14+i] && p[27+i]<128);
        seen=(seen<<7)|p[27+i];
    }
    assert(seen==id);
    auto f=withProducer(std::array<uint8_t,13>{0xf0,125,66,52,70,1,1,0,0,0,9,3,247},id);
    KoalaFloorReturn r{};
    assert(producerFloor(f.data(),f.size(),id,r) && r.token==1 && r.pc==9 && r.floor==3);
    assert(!producerFloor(f.data(),f.size(),id-1,r));
    for(unsigned n=0;n<f.size();++n) assert(!producerFloor(f.data(),n,id,r));
    for(int i=12;i<22;++i){f[i]^=1;assert(!producerFloor(f.data(),f.size(),id,r));f[i]^=1;}
 }
}
