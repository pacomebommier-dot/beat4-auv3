#include "../Beat4AU/Beat4PresetBridge.hpp"
#include <cassert>
#include <filesystem>
#include <iostream>
using namespace beat4;
int main(){char temp[]="/tmp/b4bridge-XXXXXX";assert(mkdtemp(temp));std::string root=temp;PresetBridge b;PresetRequest q;PresetReply a;int count=0;
 auto test=[&](const char*n,bool v){assert(v);++count;std::cout<<"PASS "<<n<<'\n';};
 q.id[0]=1;auto send=[&](){auto bytes=presetRequestMessage(q);assert(b.receive(bytes.data(),bytes.size()));b.service();assert(b.peekReply(a));b.popReply();return a.code;};
 test("unbound bridge refuses",send()==PresetReplyCode::Unbound);
 PresetEpoch e{};e[0]=23;b.bind(root,"lineage",e);test("hello requires explicit adoption",send()==PresetReplyCode::NotAdopted);
 std::array<PresetRecord,presetSlotCount> seed{};seed[0].kind=PresetKind::Present;seed[0].values.fill(12);PresetLedger l;assert(PresetStore(root,"lineage").adopt(seed,l));
 test("hello returns current epoch and clock",send()==PresetReplyCode::OK&&a.epoch==e&&a.clock==0);
 q.command=PresetCommand::Read;q.epoch=e;q.slot=135;q.id[0]=2;test("read last slot and confirmed empty",send()==PresetReplyCode::OK&&a.current.kind==PresetKind::Missing);
 q.command=PresetCommand::Save;q.slot=8;q.id[0]=3;q.record.values.fill(0);q.record.values[14]=16383;q.record.values[1]=-1;
 auto bytes=presetRequestMessage(q);PresetRequest decoded;test("wire preserves -1 and full 14-bit max",decodePresetRequest(bytes.data(),bytes.size(),decoded)&&decoded.record.values[14]==16383&&decoded.record.values[1]==-1);
 test("bad frame length refused",!b.receive(bytes.data(),bytes.size()-1));bytes[10]=128;test("non MIDI payload refused",!b.receive(bytes.data(),bytes.size()));
 test("SAVE worker commits and returns ACK",send()==PresetReplyCode::OK&&a.receipt==1&&a.clock==1&&a.current.values[14]==16383);
 auto reply=presetReplyMessage(a);test("response framing",presetHeader(reply.data(),reply.size(),92,'A'));
 q.id[0]=4;q.record.values[0]=77;test("new SAVE",send()==PresetReplyCode::OK&&a.receipt==2);
 q.id[0]=3;q.record.values[0]=0;test("replay returns receipt but authoritative current slot",send()==PresetReplyCode::Duplicate&&a.receipt==1&&a.current.revision==2&&a.current.values[0]==77);
 q.command=PresetCommand::Verify;q.clock=1;q.id[0]=5;test("mixed revision bank rejected",send()==PresetReplyCode::Changed);q.clock=2;test("coherent bank verified",send()==PresetReplyCode::OK);
 auto old=q.epoch;e[0]=24;b.bind(root,"lineage",e);q.command=PresetCommand::Delete;q.id[0]=6;q.epoch=old;test("stale epoch cannot delete after rebind",send()==PresetReplyCode::StaleEpoch);q.epoch=e;test("new epoch delete",send()==PresetReplyCode::OK&&a.current.kind==PresetKind::Deleted);
 test("storage actually persisted",PresetStore(root,"lineage").read(l)&&l.clock==3&&l.slots[8].kind==PresetKind::Deleted);
 q.command=PresetCommand::Read;q.id[0]=7;for(int i=0;i<80;++i){auto f=presetRequestMessage(q);assert(b.receive(f.data(),f.size()));}b.service(100);int n=0;while(b.peekReply(a)){++n;b.popReply();}test("bounded queue overflow does not invent ACK",n==64);
 std::filesystem::remove_all(root);std::cout<<count<<'/'<<count<<" PASS\n";
}
