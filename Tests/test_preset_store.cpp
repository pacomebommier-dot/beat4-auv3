#include "../Beat4AU/Beat4PresetStore.hpp"
#include <cassert>
#include <iostream>
#include <thread>
#include <filesystem>
#include <fstream>
using namespace beat4;
PresetRecord p(int v){PresetRecord r;r.kind=PresetKind::Present;r.values.fill(v);return r;}
int main(){char temp[]="/tmp/b4presets-XXXXXX";assert(mkdtemp(temp));std::string root=temp;PresetStore a(root,"same-lineage"),b(root,"same-lineage"),other(root,"other");PresetLedger l;
 auto test=[](const char*n,bool v){assert(v);std::cout<<"PASS "<<n<<'\n';};
 test("empty first open",a.read(l)&&l.clock==0);
 test("legacy seed not SAVE",a.transaction([](auto&x){return x.merge(0,p(1),{});},l)&&l.clock==0);
 test("SAVE copy A",a.transaction([](auto&x){return x.edit(0,p(9));},l)&&l.clock==1);
 test("reopen copy B sees A",b.read(l)&&l.slots[0].values[0]==9);
 test("SAVE copy B",b.transaction([](auto&x){return x.edit(0,p(10));},l)&&l.clock==2);
 test("old copy A cannot erase B",a.transaction([](auto&x){return x.merge(0,p(1),p(2));},l)&&l.clock==2&&l.slots[0].values[0]==10);
 PresetRecord d;d.kind=PresetKind::Deleted;
 test("durable tombstone",b.transaction([&](auto&x){return x.edit(0,d);},l)&&l.clock==3);
 test("tombstone after restart",PresetStore(root,"same-lineage").read(l)&&l.slots[0].kind==PresetKind::Deleted);
 test("independent lineage",other.read(l)&&l.clock==0);
 test("unsafe lineage rejected",!PresetStore(root,"../other").read(l));
 auto edit=[&](int slot){PresetLedger r;for(int n=0;n<20;++n)assert(PresetStore(root,"same-lineage").transaction([&](auto&x){return x.edit(slot,p(n));},r));};
 std::thread t1(edit,1),t2(edit,2);t1.join();t2.join();
 test("concurrent copies no lost commits",a.read(l)&&l.clock==43&&l.slots[1].values[0]==19&&l.slots[2].values[0]==19);
 auto path=root+"/same-lineage.b4presets";{std::fstream f(path,std::ios::in|std::ios::out|std::ios::binary);f.seekg(50);char c;f.get(c);f.seekp(50);f.put(c^1);}
 test("checksum detects bit corruption",!a.read(l));
 {std::ofstream f(path,std::ios::trunc);f<<"bad";}
 test("corrupt storage refuses silent overwrite",!a.read(l)&&!a.transaction([](auto&x){return x.edit(0,p(8));},l)&&std::filesystem::file_size(path)==3);
 std::filesystem::remove_all(root);std::cout<<"13/13 PASS\n";
}
