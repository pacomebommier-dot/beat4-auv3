#include "../Beat4AU/Beat4PresetLedger.hpp"
#include <cassert>
#include <iostream>
using namespace beat4;
PresetRecord p(int value,uint64_t rev=0){PresetRecord r;r.kind=PresetKind::Present;r.revision=rev;r.values.fill(value);return r;}
PresetRecord del(uint64_t rev){PresetRecord r;r.kind=PresetKind::Deleted;r.revision=rev;return r;}
int main(){
 PresetRecord none;PresetLedger a,b;
 auto test=[](const char* n,bool ok){assert(ok);std::cout<<"PASS "<<n<<'\n';};
 test("legacy primary priority",resolvePreset(p(1),p(2),none).record.values[0]==1);
 test("legacy missing primary recovery",resolvePreset(none,p(2),none).source==PresetResolution::Backup);
 test("corrupt primary recovery",resolvePreset(p(128),p(2),none).record.values[0]==2);
 test("legacy import not SAVE",a.merge(8,p(1),none)&&a.clock==0);
 test("older legacy copy cannot reseed an adopted baseline",a.merge(8,p(11),p(12))&&a.clock==0&&a.slots[8].values[0]==1);
 test("explicit SAVE",a.edit(8,p(3))&&a.clock==1&&a.slots[8].revision==1);
 test("old copy cannot replace SAVE",a.merge(8,p(1),p(2))&&a.slots[8].values[0]==3&&a.clock==1);
 test("independent slots",a.edit(9,p(4))&&a.slots[8].revision==1&&a.slots[9].revision==2);
 test("newer copy wins",a.merge(8,p(5,5),p(3,1))&&a.clock==5&&a.slots[8].values[0]==5);
 test("reopening same copy no new revision",a.merge(8,p(5,5),p(3,1))&&a.clock==5);
 test("explicit delete",a.edit(8,del(0))&&a.slots[8].kind==PresetKind::Deleted&&a.clock==6);
 test("old valid backup cannot resurrect",a.merge(8,p(5,5),p(3,1))&&a.slots[8].kind==PresetKind::Deleted);
 test("new explicit SAVE can refill",a.edit(8,p(0))&&a.slots[8].kind==PresetKind::Present&&a.slots[8].values[0]==0&&a.clock==7);
 test("same revision conflict",!a.merge(8,p(4,7),none)&&a.slots[8].values[0]==0);
 test("higher revision supersedes conflict",resolvePreset(p(1,2),p(2,2),p(3,3)).source==PresetResolution::Shared);
 test("missing all",resolvePreset(none,none,none).source==PresetResolution::Missing);
 test("other lineage model independent",b.clock==0&&b.slots[8].kind==PresetKind::Missing);
 test("invalid edit no change",!a.edit(8,p(128))&&a.clock==7&&!a.edit(-1,p(0))&&!a.edit(136,p(0)));
 auto r=p(-1);r.values[14]=16383;r.values[15]=127;
 test("known zero, unknown and 14bit values preserved",a.edit(135,r)&&a.slots[135].values==r.values);
 a.clock=UINT64_MAX;test("revision exhaustion fails closed",!a.edit(8,p(1)));
 std::cout<<"20/20 PASS\n";
}
