#pragma once
#include <algorithm>
#include <cstdint>

namespace beat4 {
enum class KickControlTarget { None, Volume, Sidechain };
struct KickControl {
    KickControlTarget target = KickControlTarget::None;
    int delta = 0;
    bool reset = false;

    float apply(float current) const noexcept {
        return reset ? 0.f : std::clamp(current + delta / 100.f, 0.f, 1.f);
    }
};

inline KickControl kickControl(uint8_t status, uint8_t number, uint8_t value) noexcept {
    if (status == 0xBE && (number == 1 || number == 2) && value > 0 && value != 64 && value < 128)
        return {number == 1 ? KickControlTarget::Volume : KickControlTarget::Sidechain,
                value < 64 ? value : value - 128, false};
    if (status == 0x9E && value > 0 && (number == 53 || number == 54))
        return {number == 53 ? KickControlTarget::Volume : KickControlTarget::Sidechain, 0, true};
    return {};
}
}
