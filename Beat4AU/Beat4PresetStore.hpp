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

namespace beat4 {
// Work-stage storage. Call on non-realtime serial worker, never audio callback.
// A stable lineage ID from the AUM document selects a single file. POSIX lock
// protects the entire read/modify/write across instances and processes.
class PresetStore {
    std::string file;
    struct FD {int fd=-1;explicit FD(int v):fd(v){} ~FD(){if(fd>=0)::close(fd);} FD(const FD&)=delete;};
    static constexpr size_t payloadSize=8+8+presetSlotCount*(1+8+32);
    static constexpr size_t size=payloadSize+4;
    using Bytes=std::array<uint8_t,size>;
    static void put(Bytes& b,size_t& pos,uint64_t v,int n){for(int i=0;i<n;++i)b[pos++]=uint8_t(v>>(i*8));}
    static uint64_t get(const Bytes& b,size_t& pos,int n){uint64_t v=0;for(int i=0;i<n;++i)v|=uint64_t(b[pos++])<<(i*8);return v;}
    static uint32_t checksum(const Bytes& b){uint32_t crc=0xffffffffu;for(size_t i=0;i<payloadSize;++i){crc^=b[i];for(int j=0;j<8;++j)crc=(crc>>1)^(0xedb88320u & (0u-(crc&1u)));}return ~crc;}
    static Bytes encode(const PresetLedger& l){Bytes b{};size_t pos=0;for(char c:std::string("B4PRE001"))b[pos++]=c;put(b,pos,l.clock,8);for(const auto& r:l.slots){put(b,pos,uint8_t(r.kind),1);put(b,pos,r.revision,8);for(auto v:r.values)put(b,pos,uint16_t(v+1),2);}put(b,pos,checksum(b),4);return b;}
    static bool decode(const Bytes& b,PresetLedger& l){if(std::memcmp(b.data(),"B4PRE001",8))return false;size_t tail=payloadSize;if(get(b,tail,4)!=checksum(b))return false;size_t pos=8;l.clock=get(b,pos,8);for(auto& r:l.slots){r.kind=PresetKind(get(b,pos,1));r.revision=get(b,pos,8);for(auto& v:r.values)v=int(get(b,pos,2))-1;if(!validPreset(r)||r.revision>l.clock)return false;}return true;}
    static bool readAll(int fd,uint8_t* b,size_t n){while(n){auto s=::read(fd,b,n);if(s<0&&errno==EINTR)continue;if(s<=0)return false;b+=s;n-=s;}return true;}
    static bool writeAll(int fd,const uint8_t* b,size_t n){while(n){auto s=::write(fd,b,n);if(s<0&&errno==EINTR)continue;if(s<=0)return false;b+=s;n-=s;}return true;}
    bool load(PresetLedger& l)const{FD f(::open(file.c_str(),O_RDONLY));if(f.fd<0)return errno==ENOENT;struct stat st{};Bytes b{};return ::fstat(f.fd,&st)==0&&st.st_size==size&&readAll(f.fd,b.data(),b.size())&&decode(b,l);}
    bool commit(const PresetLedger& l)const{auto b=encode(l);auto temp=file+".tmp.XXXXXX";std::vector<char> name(temp.begin(),temp.end());name.push_back(0);FD f(::mkstemp(name.data()));if(f.fd<0)return false;bool ok=writeAll(f.fd,b.data(),b.size())&&::fsync(f.fd)==0&&::rename(name.data(),file.c_str())==0;if(!ok)::unlink(name.data());return ok;}
    static bool validLineage(const std::string& id){if(id.empty()||id.size()>64)return false;for(unsigned char c:id)if(!((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='-'||c=='_'))return false;return true;}
public:
    PresetStore(const std::string& root,const std::string& lineage){if(!root.empty()&&validLineage(lineage))file=root+"/"+lineage+".b4presets";}
    template<class Change> bool transaction(Change change,PresetLedger& result)const{if(file.empty())return false;FD lock(::open((file+".lock").c_str(),O_CREAT|O_RDWR,0600));if(lock.fd<0||::flock(lock.fd,LOCK_EX)!=0)return false;PresetLedger current;if(!load(current)||!change(current)||!commit(current))return false;result=current;return true;}
    bool read(PresetLedger& result)const{if(file.empty())return false;FD lock(::open((file+".lock").c_str(),O_CREAT|O_RDWR,0600));if(lock.fd<0||::flock(lock.fd,LOCK_SH)!=0)return false;PresetLedger current;if(!load(current))return false;result=current;return true;}
};
}
