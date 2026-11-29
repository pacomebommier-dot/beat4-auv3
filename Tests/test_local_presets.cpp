#include "../Beat4AU/Beat4LocalPresets.hpp"
#include <cassert>

int main() {
    using beat4::LocalPresetStatus;
    using beat4::decodeLocalPresetStatus;
    std::array<uint8_t, 28> packet{0xF0, 0x7D, 66, 52, 2};
    packet.back() = 0xF7;
    packet[5] = 1 | (2 << 2) | (3 << 4);
    packet[26] = 2;
    LocalPresetStatus presets{};
    assert(decodeLocalPresetStatus(packet.data(), packet.size(), presets));
    assert(presets[0] == 1 && presets[1] == 2 && presets[2] == 3);
    assert(presets[3] == 0 && presets[62] == 0 && presets[63] == 2);
    assert(!decodeLocalPresetStatus(packet.data(), packet.size() - 1, presets));
    packet[4] = 1; // Incident message namespace.
    assert(!decodeLocalPresetStatus(packet.data(), packet.size(), presets));
    packet[4] = 2;
    packet[26] = 4; // Unused bits in the final byte.
    assert(!decodeLocalPresetStatus(packet.data(), packet.size(), presets));
    packet[26] = 0;
    packet[25] = 64; // Three two-bit masks only.
    assert(!decodeLocalPresetStatus(packet.data(), packet.size(), presets));
    packet[25] = 0;
    assert(decodeLocalPresetStatus(packet.data(), packet.size(), presets) && presets[63] == 0);
}
