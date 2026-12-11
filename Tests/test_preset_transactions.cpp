#include "../Beat4AU/Beat4PresetStore.hpp"
#include <cassert>
#include <iostream>
#include <thread>
#include <filesystem>
#include <fstream>
using namespace beat4;
PresetRecord p(int v){PresetRecord r;r.kind=PresetKind::Present;r.values.fill(v);return r;}
PresetOperationID id(int n){PresetOperationID out{};out[0]=uint8_t(n);out[1]=uint8_t(n>>8);return out;}
int main(){char temp[]="/tmp/b4transactions-XXXXXX";assert(mkdtemp(temp));std::string root=temp;PresetStore a(root,"same"),b(root,"same"),other(root,"other");PresetLedger l;uint64_t receipt=999;int count=0;
 auto test=[&](const char*n,bool v){assert(v);++count;std::cout<<"PASS "<<n<<'\n';};
 test("no SAVE before explicit migration",a.save(id(1),0,p(3),receipt,l)==PresetEditResult::NotAdopted&&receipt==999);
 std::array<PresetRecord,presetSlotCount> seed{};seed[0]=p(1);seed[8]=p(8);auto invalid=seed;invalid[1]=p(128);
 test("bad seed rejected",!a.adopt(invalid,l));
 test("adopt complete baseline with empty slots",a.adopt(seed,l)&&l.baselineAdopted&&l.clock==0&&l.slots[9].kind==PresetKind::Missing);
 test("reopening older copy cannot reseed absent slots",!b.transaction([](auto&x){return x.merge(9,p(5),p(6));},l)&&b.read(l)&&l.slots[9].kind==PresetKind::Missing);
 test("second migration rejected",!b.adopt(seed,l));
 test("SAVE commits new revision",a.save(id(1),0,p(11),receipt,l)==PresetEditResult::Committed&&receipt==1&&l.slots[0].values[0]==11);
 test("lost ACK retry after restart no new SAVE",PresetStore(root,"same").save(id(1),0,p(11),receipt,l)==PresetEditResult::Duplicate&&receipt==1&&l.clock==1);
 test("older session explicit SAVE wins",b.save(id(2),0,p(12),receipt,l)==PresetEditResult::Committed&&receipt==2&&l.slots[0].values[0]==12);
 test("late duplicate cannot undo newer SAVE",a.save(id(1),0,p(11),receipt,l)==PresetEditResult::Duplicate&&receipt==1&&l.clock==2&&l.slots[0].values[0]==12);
 test("same ID changed payload rejected",a.save(id(1),0,p(13),receipt,l)==PresetEditResult::Conflict);
 test("same ID other slot rejected",a.save(id(1),1,p(11),receipt,l)==PresetEditResult::Conflict);
 test("zero ID rejected",a.save({},0,p(14),receipt,l)==PresetEditResult::Invalid);
 test("bad values rejected",a.save(id(3),0,p(128),receipt,l)==PresetEditResult::Invalid);
 test("legacy untagged SAVE rejected",!a.transaction([](auto&x){return x.edit(0,p(15));},l));
 PresetRecord d;d.kind=PresetKind::Deleted;
 test("delete tombstone committed",b.save(id(3),0,d,receipt,l)==PresetEditResult::Committed&&receipt==3&&l.slots[0].kind==PresetKind::Deleted);
 test("stale SAVE retry cannot resurrect tombstone",a.save(id(2),0,p(12),receipt,l)==PresetEditResult::Duplicate&&l.slots[0].kind==PresetKind::Deleted);
 test("explicit new SAVE refills",a.save(id(4),0,p(16),receipt,l)==PresetEditResult::Committed&&receipt==4);
 test("stale DELETE retry cannot erase new SAVE",b.save(id(3),0,d,receipt,l)==PresetEditResult::Duplicate&&receipt==3&&l.slots[0].values[0]==16);
 test("separate lineage independent",other.adopt(seed,l)&&other.save(id(1),0,p(77),receipt,l)==PresetEditResult::Committed&&receipt==1);
 auto edit=[&](int slot,int offset){PresetLedger state;uint64_t r=0;for(int n=0;n<12;++n)assert(PresetStore(root,"same").save(id(offset+n),slot,p(n),r,state)==PresetEditResult::Committed);};
 std::thread t1(edit,1,100),t2(edit,2,200);t1.join();t2.join();
 test("concurrent writers preserve every operation",a.read(l)&&l.clock==28&&l.operations.size()==28&&l.slots[1].values[0]==11&&l.slots[2].values[0]==11);
 test("replay old operation after concurrency",b.save(id(100),1,p(0),receipt,l)==PresetEditResult::Duplicate&&l.clock==28&&l.slots[1].values[0]==11);
 auto path=root+"/same.b4presets";{std::fstream f(path,std::ios::in|std::ios::out|std::ios::binary);f.seekg(50);char c;f.get(c);f.seekp(50);f.put(c^1);}
 test("corrupt ledger refuses ACK or overwrite",a.save(id(500),0,p(99),receipt,l)==PresetEditResult::StorageError&&!a.read(l));
 std::filesystem::remove_all(root);std::cout<<count<<'/'<<count<<" PASS\n";
}
