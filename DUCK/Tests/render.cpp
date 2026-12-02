#include "../DuckAU/DuckRender.hpp"
#include <cassert>
#include <cmath>
int main() {
    duck::Render processor;
    processor.prepare(48000);
    auto near=[](float x,float y) {return std::abs(x-y)<1e-6;};
    auto a=processor.frame(.5f,.25f,.4f,.2f,0);
    assert(near(a.left,.9f) && near(a.right,.45f));
    a=processor.frame(.5f,.25f,.4f,.2f,1);
    assert(near(a.left,.7f) && near(a.right,.35f) && near(a.reduction,.4f));
    processor.reset();
    a=processor.frame(.5f,.25f,.1f,.05f,1);
    assert(near(a.left,.55f) && near(a.right,.275f));
    processor.reset();
    a=processor.frame(.5f,.25f,0,0,1);
    assert(a.left==.5f && a.right==.25f);
    for (const int sampleRate : {44100, 48000, 96000}) {
        processor.prepare(sampleRate);
        processor.reset();
        a = processor.frame(.5f, .25f, 1.f, 0.f, .85f);
        assert(near(a.reduction, .85f));
        const int silenceFrames = static_cast<int>(std::round(.025 * sampleRate));
        for (int frame = 0; frame < silenceFrames; ++frame) {
            a = processor.frame(.5f, .25f, 0.f, 0.f, .85f);
        }
        const float expected = .85f * std::exp(-silenceFrames / (.025f * sampleRate));
        assert(near(a.reduction, expected));
        assert(near(a.left, .5f * (1.f - expected)));
    }
}
