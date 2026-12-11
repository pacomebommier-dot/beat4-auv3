#include "../Beat4AU/Beat4Songs.hpp"
#include "../Beat4AU/Beat4Kick.hpp"
#include "../Beat4AU/Beat4Display.hpp"
#include <cassert>
#include <cmath>
#include <iostream>
int main(){
    using namespace beat4;
    std::array<Song,128> songs{};
    songs[6] = {"DARK ROOM",128,5};
    songs[7] = {"HYPNOTIC",124,7};
    assert(songs[6].subNote==5 && songs[7].subNote==7);
    assert(songs[6].bpm==128 && songs[7].bpm==124);
    assert(songs[8].bpm==0 && songs[8].subNote==-1);
    int pg=-1;
    assert(isCircuitProgramChange(0xCF,6,pg) && pg==6);
    assert(isCircuitProgramChange(0xCF,70,pg) && pg==70);
    assert(!isCircuitProgramChange(0xC0,6,pg));
    assert(std::abs(subFrequency(5)-43.6535)<0.01);
    assert(std::abs(subFrequency(7)-48.9994)<0.01);
    assert(tempoPitchBend14(20)==0 && tempoPitchBend14(240)==16383);
    assert(tempoPitchBend14(130)==8192);
    assert(tempoPitchBend14(0)==-1);
    assert(tempoPitchBend14(241)==-1);
    assert(barBrightness(0,0,0)==1);
    assert(barBrightness(0,0,.58)==0);
    KickVoice k; k.trigger();
    double peak=0;
    for(int i=0;i<24000;++i) {double s=k.process(48000.0,subFrequency(5)); assert(std::isfinite(s)); assert(std::abs(s)<1.0); peak=std::max(peak,std::abs(s));}
    assert(peak>0.15);
    KickVoice f;KickVoice g;f.trigger();g.trigger();
    // First millisecond must be effectively the same regardless of sub note.
    double maxTransientDifference=0;
    for(int i=0;i<48;++i) {
      maxTransientDifference=std::max(maxTransientDifference,
        std::abs(f.process(48000,subFrequency(5))-g.process(48000,subFrequency(7))));
    }
    assert(maxTransientDifference<0.02);
    // All values: missing SUB must be C natural minor for KOALA only.
    for(int sub=-1;sub<=12;++sub)for(bool major:{false,true})
      for(int rack=0;rack<8;++rack)for(int floor=0;floor<=4;++floor)
      for(int revision:{0,7,8,127}) {
        const int word=koalaSettingsWord(sub,major,rack,floor,revision);
        assert((word&15)==(validSub(sub)?sub:0));
        assert(bool(word&16)==(validSub(sub)&&major));
        assert(((word>>5)&7)==rack&&((word>>8)&7)==floor&&(word>>11)==revision);
        const int reply=(revision&7)*8;
        assert(((koalaLowerFloor(word,reply)>>8)&7)==0);
        assert(koalaLowerFloor(word,((revision+1)&7)*8)==word);
        assert(koalaLowerFloor(word,reply+7)==word);
      }
    assert(songs[8].subNote==-1);
    assert((koalaSettingsWord(-1,true,2,3,7)&31)==0);
    assert((koalaSettingsWord(2,true,2,3,7)&31)==18);
    assert(((koalaSettingsWord(-1,false,-1,9,128)>>5)&7)==0);
    for(uint32_t token:{0u,127u,128u,16383u,16384u,0x0fffffffu}){
      int word=koalaSettingsWord(7,true,6,4,127);
      auto frame=koalaFrame(23,word,token);
      assert(frame[0]==0xf0&&frame[14]==0xf7&&frame[4]=='K');
      assert(frame[10]==23&&frame[11]==23&&frame[12]==6&&frame[13]==4);
      std::array<uint8_t,13> reply{0xf0,0x7d,'B','4','F',1,frame[6],frame[7],frame[8],frame[9],23,2,0xf7};
      KoalaFloorReturn r;
      assert(decodeKoalaFloor(reply.data(),reply.size(),r)&&r.token==token);
      assert(((matchedKoalaFloor(word,23,token,r)>>8)&7)==2);
      assert(matchedKoalaFloor(word,24,token,r)==word);
      assert(matchedKoalaFloor(word,23,(token+1)&0x0fffffffu,r)==word);
      assert(!decodeKoalaFloor(reply.data(),reply.size()-1,r));
      reply[11]=5;assert(!decodeKoalaFloor(reply.data(),reply.size(),r));
    }
    assert(koalaFrame(-1,12,0)[10]==127);
    std::cout<<"Atomic KOALA frame and matched FLOOR return: PASS\n";
    std::cout<<"KOALA effective SUB and FLOOR return: PASS\n";
    std::cout<<"Songs, PG channel, tempo encoding, sub tuning and kick: PASS\n";
}
