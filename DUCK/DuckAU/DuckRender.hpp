#pragma once
#include "Beat4KickSidechain.hpp"

namespace duck {
struct Stereo { float left, right; float reduction = 0; };

class Render {
public:
    void prepare(double rate) noexcept { sidechain_.prepare(rate); }
    void reset() noexcept { sidechain_.reset(); }
    Stereo frame(float left, float right, float kickLeft, float kickRight, float depth) noexcept {
        const auto peak = std::max(std::abs(kickLeft), std::abs(kickRight));
        const auto reduction = static_cast<float>(sidechain_.next(peak, depth));
        const float gain = 1 - reduction;
        return {left * gain + kickLeft, right * gain + kickRight, reduction};
    }
private:
    beat4::KickSidechain sidechain_;
};
}
