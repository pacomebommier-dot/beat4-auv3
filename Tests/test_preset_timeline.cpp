#include "../Beat4AU/Beat4PresetTimeline.hpp"

#include <cassert>

int main() {
    beat4::PresetTimeline timing;
    assert(timing.progress(8) == -1);
    timing.queue(7, 8, 12);
    assert(timing.progress(8) == 0);
    assert(timing.progress(10) == 8191);
    assert(timing.progress(12) == 16381);
    timing.activate(7, 12, 12);
    assert(timing.progress(12) == 16382);

    timing.queue(8, 12, 20);
    assert(timing.progress(16) == 8191);
    timing.queue(9, 16, 24);
    assert(timing.progress(16) == 0);
    timing.queue(9, 17, 24);
    assert(timing.progress(20) == 8191);
    timing.cancelQueue();
    assert(timing.progress(20) == -1);

    timing.queue(10, 20, 32);
    timing.activate(10, 24, 32);
    timing.cancelQueue();
    assert(timing.progress(26) == 8191);
    assert(timing.progress(32) == 16382);
    timing.reset();
    timing.activate(11, 34, 42);
    assert(timing.progress(34) == 0);
    assert(timing.progress(38) == 8191);

    // Loss of host information alone is not an observed STOP.
    timing.observeTransport(false, false);
    assert(timing.progress(38) == 8191);
    timing.observeTransport(true, false);
    assert(timing.progress(38) == -1);
    timing.observeTransport(true, true);
    assert(timing.progress(38) == -1);

    timing.queue(12, 40, 48);
    timing.observeTransport(true, false);
    assert(timing.progress(44) == -1);
    timing.queue(13, 44, 52);
    assert(timing.progress(44) == 0);
    assert(timing.progress(48) == 8191);
    const auto queuedID=timing.identity();
    timing.queue(13,45,52);assert(timing.identity()==queuedID);
    timing.activate(13,48,52);assert(timing.identity()==queuedID&&timing.matchesActive(13));
    timing.activate(13,48,52);assert(timing.identity()!=queuedID);
    const auto activeID=timing.identity();
    timing.reset();assert(timing.identity()!=activeID);
    const auto idleID=timing.identity();
    timing.reset();assert(timing.identity()==idleID);
    assert(beat4::newerPresetID(0,0x0fffffffu));
    assert(!beat4::newerPresetID(0x0fffffffu,0));
    assert(!beat4::newerPresetID(4,4));
    for(auto id:{0u,127u,128u,16383u,16384u,0x0fffffffu}){
      for(int p:{-1,0,8191,16381,16382}){
        auto bytes=beat4::presetFrameMessage({id,id,id,id,true,true,true,63,-1,p});
        assert(bytes[0]==0xf0&&bytes[27]==0xf7&&bytes[4]=='P'&&bytes[5]==1);
        for(int i=1;i<27;++i)assert(bytes[i]<128);
        for(int start:{6,10,14,18}){
          std::uint32_t decoded=0;
          for(int i=0;i<4;++i)decoded|=std::uint32_t(bytes[start+i])<<(7*i);
          assert(decoded==id);
        }
        assert(bytes[22]==7&&bytes[23]==63&&bytes[24]==127);
        assert(bytes[25]+128*bytes[26]==(p<0?16383:p));
      }
    }
}
