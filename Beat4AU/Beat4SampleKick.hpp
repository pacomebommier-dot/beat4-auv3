#pragma once
#include <algorithm>
#include <cmath>
#include <cstddef>

namespace beat4 {
inline constexpr int defaultKickRoot = 2; // Ré
inline double kickPitchRatio(int root, int target) noexcept {
    if (target < 0 || target > 11) return 1;
    if (root < 0 || root > 11) root = 0; // Do
    return std::exp2((target - root) / 12.);
}

// Analyze the low-frequency tail once when loading the WAV.
inline int detectKickRoot(const float* samples, std::size_t count, double rate) noexcept {
    if (!std::isfinite(rate) || rate < 1000 || rate > 768000 || count < .055 * rate) return -1;
    const std::size_t begin = count - std::min(count * 3 / 4, static_cast<std::size_t>(.22 * rate));
    const double alpha = 1 - std::exp(-1570.796326795 / rate);
    const double dcAlpha = 1 - std::exp(-62.831853072 / rate);
    double signal = 0, dc = 0, previous = 0, last = -1, sum = 0, smallest = rate, largest = 0;
    unsigned periods = 0;
    bool armed = false;
    for (std::size_t i = begin; i < count; ++i) {
        signal += alpha * (samples[i] - signal);
        dc += dcAlpha * (signal - dc);
        const double value = signal - dc;
        if (value < -.002) armed = true;
        if (armed && previous <= 0 && value > 0) {
            const double crossing = i - 1 - previous / (value - previous);
            if (last >= 0) {
                const double period = crossing - last;
                smallest = std::min(smallest, period);
                largest = std::max(largest, period);
                sum += period;
                ++periods;
            }
            last = crossing;
            armed = false;
        }
        previous = value;
    }
    if (periods < 3 || largest > smallest * 1.035) return -1;
    const double frequency = rate * periods / sum;
    if (frequency < 25 || frequency > 200) return -1;
    const double note = 69 + 12 * std::log2(frequency / 440);
    const int nearest = static_cast<int>(std::round(note));
    return std::abs(note - nearest) <= .35 ? nearest % 12 : -1;
}

class SampleKick {
public:
    void reset() noexcept { active_ = false; }
    void trigger() noexcept { position_ = 0; active_ = true; }
    double next(const float* samples, std::size_t count, double step) noexcept {
        if (!active_ || position_ >= count || !(step > 0) || !std::isfinite(step)) {
            reset();
            return 0;
        }
        const auto index = static_cast<std::size_t>(position_);
        const double fraction = position_ - index;
        const double following = index + 1 < count ? samples[index + 1] : 0;
        position_ += step;
        return samples[index] * (1 - fraction) + following * fraction;
    }
private:
    double position_ = 0;
    bool active_ = false;
};

class KickRamp {
public:
    // Peak measured on the approved filtered WAV during the settled ramp.
    static constexpr double ceiling = .13529;
    void reset() noexcept { z1_ = z2_ = blend_ = 0; }
    void prepare(double sampleRate) noexcept {
        if (sampleRate == rate_ || !(sampleRate > 200) || !std::isfinite(sampleRate)) return;
        rate_ = sampleRate;
        step_ = 1 / (.18 * rate_);
        constexpr double pi = 3.14159265358979323846;
        const double k = std::tan(pi * 100 / rate_);
        const double norm = 1 / (1 + std::sqrt(2.) * k + k * k);
        b_ = k * k * norm;
        a1_ = 2 * (k * k - 1) * norm;
        a2_ = (1 - std::sqrt(2.) * k + k * k) * norm;
    }
    double next(double input, bool ramp, bool muted = false) noexcept {
        blend_ = ramp ? std::min(1., blend_ + step_) : std::max(0., blend_ - step_);
        if (muted) {
            z1_ = z2_ = 0;
            return 0;
        }
        const double filtered = b_ * input + z1_;
        z1_ = 2 * b_ * input - a1_ * filtered + z2_;
        z2_ = b_ * input - a2_ * filtered;
        const double wet = std::clamp(filtered * .177827941, -ceiling, ceiling);
        if (blend_ == 1) return wet;
        if (blend_ == 0) return input;
        const double mix = blend_ * blend_ * (3 - 2 * blend_);
        return input + (wet - input) * mix;
    }
private:
    double rate_ = 0, step_ = 0, blend_ = 0;
    double b_ = 0, a1_ = 0, a2_ = 0, z1_ = 0, z2_ = 0;
};
}
