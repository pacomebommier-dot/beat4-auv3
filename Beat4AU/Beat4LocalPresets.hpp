#pragma once
#include <array>
#include <cstddef>
#include <cstdint>

namespace beat4 {
using LocalPresetStatus = std::array<uint8_t, 64>;

// Private M2 SysEx: F0 7D 42 34 02, three two-bit PCH flags per byte, F7.
// Each pair holds PRESET1 in bit 0 and PRESET8 in bit 1. Final byte holds PCH 63.
inline bool decodeLocalPresetStatus(const uint8_t* bytes, std::size_t size,
                                    LocalPresetStatus& status) noexcept {
    if (size != 28 || bytes[0] != 0xF0 || bytes[1] != 0x7D || bytes[2] != 66 ||
        bytes[3] != 52 || bytes[4] != 2 || bytes[27] != 0xF7 || bytes[26] > 3)
        return false;
    for (std::size_t i = 5; i < 26; ++i)
        if (bytes[i] > 63) return false;
    for (std::size_t pc = 0; pc < status.size(); ++pc)
        status[pc] = (bytes[5 + pc / 3] >> (2 * (pc % 3))) & 3;
    return true;
}
}
