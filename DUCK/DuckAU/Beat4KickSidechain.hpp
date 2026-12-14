#pragma once
#include <algorithm>
#include <cmath>

namespace beat4 {
class KickSidechain {
public:
    void prepare(double rate) noexcept {
        if (rate == rate_ || !(rate > 0) || !std::isfinite(rate)) return;
        rate_ = rate;
        release_ = std::exp(-1 / (.025 * rate));
    }
    double next(double kick, double depth) noexcept {
        envelope_ = std::max(std::abs(kick), envelope_ * release_);
        if (envelope_ < 1e-6) envelope_ = 0;
        return std::clamp(envelope_, 0., 1.) * std::clamp(depth, 0., 1.);
    }
    void reset() noexcept { envelope_ = 0; }
private:
    double rate_ = 0, release_ = 0, envelope_ = 0;
};

inline int kickDuckMIDI(double attenuation) noexcept {
    return static_cast<int>(std::lround(std::clamp(attenuation, 0., 1.) * 16383));
}
}
