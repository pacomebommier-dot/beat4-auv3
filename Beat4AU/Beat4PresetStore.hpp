#pragma once
#include "Beat4PresetLedger.hpp"
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#include <string>
#include <vector>
#include <set>

namespace beat4 {
// Non-realtime only. A single locked and atomically replaced file contains
// the ledger AND operation IDs; an ACK may not precede the durable commit.
class PresetStore {
    std::string file;
    struct FD {int fd=-1;explicit FD(int v):fd(v){} ~FD(){if(fd>=0)::close(fd);} FD(const FD&)=delete;};
    using Bytes=std::vector<uint8_t>;
    static constexpr size_t recordSize=41, legacySize=16+presetSlotCount*recordSize+4;
    static constexpr size_t headerSize=21, operationSize=16+2+recordSize;
    static constexpr size_t minSize=headerSize+presetSlotCount*recordSize+4;
    static constexpr size_t maxSize=minSize+PresetLedger::maxOperations*operationSize;
    static void put(Bytes& b,uint64_t v,int n){for(int i=0;i<n;++i)b.push_back(uint8_t(v>>(i*8)));}
    static uint64_t get(const Bytes& b,size_t& pos,int n){uint64_t v=0;for(int i=0;i<n;++i)v|=uint64_t(b[pos++])<<(i*8);return v;}
    static uint32_t checksum(const Bytes& b,size_t end){uint32_t crc=0xffffffffu;for(size_t i=0;i<end;++i){crc^=b[i];for(int j=0;j<8;++j)crc=(crc>>1)^(0xedb88320u & (0u-(crc&1u)));}return ~crc;}
    static void putRecord(Bytes& b,const PresetRecord& r){put(b,uint8_t(r.kind),1);put(b,r.revision,8);for(auto v:r.values)put(b,uint16_t(v+1),2);}
    static PresetRecord getRecord(const Bytes& b,size_t& pos){PresetRecord r;r.kind=PresetKind(get(b,pos,1));r.revision=get(b,pos,8);for(auto& v:r.values)v=int(get(b,pos,2))-1;return r;}
    static Bytes encode(const PresetLedger& l){Bytes b; b.reserve(minSize+l.operations.size()*operationSize);for(char c:std::string("B4PRE002"))b.push_back(c);put(b,l.clock,8);put(b,l.baselineAdopted,1);put(b,l.operations.size(),4);for(const auto& r:l.slots)putRecord(b,r);for(const auto& op:l.operations){b.insert(b.end(),op.id.begin(),op.id.end());put(b,op.slot,2);putRecord(b,op.record);}put(b,checksum(b,b.size()),4);return b;}
    static bool validLedger(const PresetLedger& l){
        if(l.operations.size()>PresetLedger::maxOperations)return false;
        for(const auto& r:l.slots)if(!validPreset(r)||r.revision>l.clock)return false;
        if(!l.baselineAdopted)return l.operations.empty();
        if(l.clock!=l.operations.size())return false;
        std::set<PresetOperationID> seen;
        std::array<const PresetOperation*,presetSlotCount> latest{};
        uint64_t rev=0;
        for(const auto& op:l.operations){
            if(!validOperationID(op.id)||!seen.insert(op.id).second||op.slot<0||op.slot>=presetSlotCount||op.record.kind==PresetKind::Missing||!validPreset(op.record)||op.record.revision!=++rev)return false;
            latest[op.slot]=&op;
        }
        for(int i=0;i<presetSlotCount;++i){if(latest[i]){if(!samePreset(latest[i]->record,l.slots[i]))return false;}else if(l.slots[i].revision!=0)return false;}
        return true;
    }
    static bool decode(const Bytes& b,PresetLedger& l){
        if(b.size()<legacySize||b.size()>maxSize)return false;
        size_t tail=b.size()-4;const auto expected=checksum(b,tail);if(get(b,tail,4)!=expected)return false;
        size_t pos=8;l.clock=get(b,pos,8);
        uint64_t count=0;
        if(!std::memcmp(b.data(),"B4PRE001",8)){if(b.size()!=legacySize)return false;}
        else if(!std::memcmp(b.data(),"B4PRE002",8)){
            if(b.size()<minSize)return false;
            auto adopted=get(b,pos,1);if(adopted>1)return false;l.baselineAdopted=adopted==1;
            count=get(b,pos,4);if(count>PresetLedger::maxOperations||b.size()!=minSize+count*operationSize)return false;
        }else return false;
        for(auto& r:l.slots)r=getRecord(b,pos);
        l.operations.reserve(static_cast<size_t>(count));
        for(uint64_t i=0;i<count;++i){PresetOperation op;for(auto& v:op.id)v=b[pos++];op.slot=int(get(b,pos,2));op.record=getRecord(b,pos);l.operations.push_back(op);}
        return validLedger(l);
    }
    static bool readAll(int fd,uint8_t* b,size_t n){while(n){auto s=::read(fd,b,n);if(s<0&&errno==EINTR)continue;if(s<=0)return false;b+=s;n-=s;}return true;}
    static bool writeAll(int fd,const uint8_t* b,size_t n){while(n){auto s=::write(fd,b,n);if(s<0&&errno==EINTR)continue;if(s<=0)return false;b+=s;n-=s;}return true;}
    bool load(PresetLedger& l)const{FD f(::open(file.c_str(),O_RDONLY));if(f.fd<0)return errno==ENOENT;struct stat st{};if(::fstat(f.fd,&st)!=0||st.st_size<static_cast<off_t>(legacySize)||st.st_size>static_cast<off_t>(maxSize))return false;Bytes b(static_cast<size_t>(st.st_size));return readAll(f.fd,b.data(),b.size())&&decode(b,l);}
    bool syncDirectory()const{auto dir=file.substr(0,file.find_last_of('/'));FD d(::open(dir.c_str(),O_RDONLY|O_DIRECTORY));return d.fd>=0&&::fsync(d.fd)==0;}
    bool commit(const PresetLedger& l)const{if(!validLedger(l))return false;auto b=encode(l);auto temp=file+".tmp.XXXXXX";std::vector<char> name(temp.begin(),temp.end());name.push_back(0);FD f(::mkstemp(name.data()));if(f.fd<0)return false;bool ok=writeAll(f.fd,b.data(),b.size())&&::fsync(f.fd)==0&&::rename(name.data(),file.c_str())==0;if(!ok)::unlink(name.data());return ok&&syncDirectory();}
    static bool validLineage(const std::string& id){if(id.empty()||id.size()>64)return false;for(unsigned char c:id)if(!((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='-'||c=='_'))return false;return true;}
public:
    PresetStore(const std::string& root,const std::string& lineage){if(!root.empty()&&validLineage(lineage))file=root+"/"+lineage+".b4presets";}
    template<class Change> bool transaction(Change change,PresetLedger& result)const{if(file.empty())return false;FD lock(::open((file+".lock").c_str(),O_CREAT|O_RDWR,0600));if(lock.fd<0||::flock(lock.fd,LOCK_EX)!=0)return false;PresetLedger current;if(!load(current)||!change(current)||!commit(current))return false;result=std::move(current);return true;}
    bool read(PresetLedger& result)const{if(file.empty())return false;FD lock(::open((file+".lock").c_str(),O_CREAT|O_RDWR,0600));if(lock.fd<0||::flock(lock.fd,LOCK_SH)!=0)return false;PresetLedger current;if(!load(current))return false;result=std::move(current);return true;}
    bool adopt(const std::array<PresetRecord,presetSlotCount>& baseline,PresetLedger& result)const{return transaction([&](auto& l){return l.adoptBaseline(baseline);},result);}
    // If the ACK is lost (or directory sync failed after rename), repeating
    // the same operation yields its original revision without replaying it.
    PresetEditResult save(const PresetOperationID& id,int slot,PresetRecord record,uint64_t& receipt,PresetLedger& result)const{
        PresetEditResult status=PresetEditResult::StorageError;uint64_t candidate=0;
        const bool ok=transaction([&](auto& l){status=l.explicitEdit(id,slot,record,candidate);return status==PresetEditResult::Committed||status==PresetEditResult::Duplicate;},result);
        if(!ok){if(status==PresetEditResult::Committed||status==PresetEditResult::Duplicate)return PresetEditResult::StorageError;return status;}
        receipt=candidate;return status;
    }
};
}
