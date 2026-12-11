#include "../Beat4AU/Beat4PresetSeed.hpp"
#include <cassert>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <thread>
using namespace beat4;
using Seed=std::array<uint8_t,presetSeedSize>;
static Seed fixture(int first=7){Seed b{};std::memcpy(b.data(),"B4SEED01",8);for(int i=0;i<136;++i){auto pos=8+i*33;b[pos]=i==0?1:0;for(int j=0;j<16;++j){int v=i==0?(j==14?16383:j==8?-1:first):0;v++;b[pos+1+j*2]=v&255;b[pos+2+j*2]=v>>8;}}return b;}
int main(int argc,char**argv){
 auto test=[](const char*n,bool ok){assert(ok);std::cout<<"PASS "<<n<<'\n';};
 auto b=fixture();PresetBaseline out{};test("complete seed and exact fields",decodePresetSeed(b.data(),b.size(),out)&&out[0].values[14]==16383&&out[0].values[8]==-1&&out[135].kind==PresetKind::Missing);
 test("short seed rejected",!decodePresetSeed(b.data(),b.size()-1,out));
 auto bad=b;bad[0]=0;test("magic rejected",!decodePresetSeed(bad.data(),bad.size(),out));
 bad=b;bad[8]=2;test("no invented tombstone",!decodePresetSeed(bad.data(),bad.size(),out));
 bad=b;bad[8+33+1]=2;test("noncanonical missing rejected",!decodePresetSeed(bad.data(),bad.size(),out));
 bad=b;bad[9]=255;bad[10]=255;test("out of bounds rejected",!decodePresetSeed(bad.data(),bad.size(),out));
 char tmp[]="/tmp/b4seed-XXXXXX";assert(mkdtemp(tmp));PresetStore store(tmp,"reference"),other(tmp,"other");PresetLedger l;
 test("no seed means no adoption",provisionPresetStore(store,nullptr,0)==PresetProvision::NotAdopted);
 test("invalid seed does not write",provisionPresetStore(store,bad.data(),bad.size())==PresetProvision::InvalidSeed&&store.read(l)&&!l.baselineAdopted);
 test("first explicit adoption",provisionPresetStore(store,b.data(),b.size())==PresetProvision::Ready&&store.read(l)&&l.baselineAdopted&&l.clock==0&&l.slots[0].values[0]==7);
 PresetRecord row;row.kind=PresetKind::Present;row.values.fill(55);PresetOperationID id{};id[0]=1;uint64_t receipt=0;
 test("SAVE survives reopening",store.save(id,0,row,receipt,l)==PresetEditResult::Committed&&receipt==1&&provisionPresetStore(store,b.data(),b.size())==PresetProvision::Ready&&store.read(l)&&l.slots[0].values[0]==55);
 row.kind=PresetKind::Deleted;id[0]=2;test("DELETE survives old seed",store.save(id,0,row,receipt,l)==PresetEditResult::Committed&&provisionPresetStore(store,b.data(),b.size())==PresetProvision::Ready&&store.read(l)&&l.slots[0].kind==PresetKind::Deleted);
 test("lineage isolation",provisionPresetStore(other,nullptr,0)==PresetProvision::NotAdopted);
 PresetStore race(tmp,"race");PresetProvision x{},y{};auto b2=fixture(13);std::thread t1([&]{x=provisionPresetStore(race,b.data(),b.size());}),t2([&]{y=provisionPresetStore(race,b2.data(),b2.size());});t1.join();t2.join();test("concurrent adoption never overwrites",x==PresetProvision::Ready&&y==PresetProvision::Ready&&race.read(l)&&l.clock==0&&(l.slots[0].values[0]==7||l.slots[0].values[0]==13));
 {std::ofstream f(std::string(tmp)+"/reference.b4presets",std::ios::trunc);f<<"corrupt";}test("corruption not overwritten",provisionPresetStore(store,b.data(),b.size())==PresetProvision::StorageError&&std::filesystem::file_size(std::string(tmp)+"/reference.b4presets")==7);
 std::filesystem::remove_all(tmp);std::cout<<"14/14 PASS\n";
 if(argc==2){std::ifstream f(argv[1],std::ios::binary);std::vector<uint8_t> real((std::istreambuf_iterator<char>(f)),{});assert(decodePresetSeed(real.data(),real.size(),out));int present=0;for(auto&r:out)present+=r.kind==PresetKind::Present;assert(present==18);std::cout<<"Real reference seed decoded: 18 present / 118 missing PASS\n";}
}
