#include "../Beat4AU/Beat4KickSidechain.hpp"
#include <cassert>
#include <cmath>

int main() {
    beat4::KickSidechain duck;
    duck.prepare(48000);
    assert(duck.next(.4, 0) == 0);
    assert(duck.next(.4, 1) == .4);
    assert(duck.next(.4, .5) == .2);
    duck.reset();
    const double filtered=duck.next(.1, 1);
    assert(filtered == .1);
    assert(duck.next(0, 1) < filtered);
    for(int i=0;i<48000;++i)duck.next(0,1);
    assert(duck.next(0,1)==0);
    assert(beat4::kickDuckMIDI(0)==0);
    assert(beat4::kickDuckMIDI(1)==16383);
}
