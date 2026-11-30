#include "../Beat4AU/Beat4SampleKick.hpp"
#include <cassert>
#include <cmath>
#include <vector>

int main() {
    assert(beat4::kickPitchRatio(2, 2) == 1);
    assert(beat4::kickPitchRatio(2, -1) == 1);
    assert(std::abs(beat4::kickPitchRatio(2, 4) - 1.122462048) < 1e-8);
    std::vector<float> kick(5760);
    for (std::size_t i=0;i<kick.size();++i)
        kick[i]=static_cast<float>(std::sin(i * 6.283185307 * 73.416 / 48000) * std::exp(-static_cast<double>(i) / 5000.));
    assert(beat4::detectKickRoot(kick.data(),kick.size(),48000)==2);
    assert(beat4::detectKickRoot(kick.data(),500,48000)==-1);
    std::fill(kick.begin(),kick.end(),0);
    assert(beat4::detectKickRoot(kick.data(),kick.size(),48000)==-1);
    assert(beat4::kickPitchRatio(-1,4)==beat4::kickPitchRatio(0,4));
    assert(beat4::kickPitchRatio(-1,-1)==1);
    beat4::SampleKick voice;
    const float wave[] = {0, 1, 0, -1};
    assert(voice.next(wave, 4, .5) == 0);
    voice.trigger();
    assert(voice.next(wave, 4, .5) == 0);
    assert(voice.next(wave, 4, .5) == .5);
    assert(voice.next(wave, 4, .5) == 1);
    voice.reset();
    assert(voice.next(wave, 4, .5) == 0);

    beat4::KickRamp ramp;
    ramp.prepare(48000);
    assert(ramp.next(.5, false) == .5);
    for (int i = 0; i < 12000; ++i) ramp.next(1, true);
    assert(std::abs(ramp.next(1, true)) <= beat4::KickRamp::ceiling);
    assert(ramp.next(0, true, true) == 0);
    for (int i = 0; i < 12000; ++i) ramp.next(.5, false);
    assert(ramp.next(.5, false) == .5);
}
