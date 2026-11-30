#include "../Beat4AU/Beat4KickControls.hpp"
#include <cassert>

int main() {
    using namespace beat4;
    assert(kickControl(0xBE, 1, 1).target == KickControlTarget::Volume);
    assert(kickControl(0xBE, 2, 127).delta == -1);
    assert(kickControl(0xBE, 2, 64).target == KickControlTarget::None);
    assert(kickControl(0x9E, 53, 127).reset);
    assert(kickControl(0x9E, 54, 127).target == KickControlTarget::Sidechain);
    assert(kickControl(0x9E, 53, 0).target == KickControlTarget::None);
    assert(kickControl(0x8E, 54, 64).target == KickControlTarget::None);
    assert(kickControl(0xBF, 1, 1).target == KickControlTarget::None);
    assert(kickControl(0x9E, 52, 127).target == KickControlTarget::None);
    assert(kickControl(0x9E, 55, 127).target == KickControlTarget::None);
    assert(kickControl(0xBE, 3, 1).target == KickControlTarget::None);
    assert(kickControl(0xBE, 1, 63).apply(.9f) == 1.f);
    assert(kickControl(0xBE, 2, 65).apply(.1f) == 0.f);
    assert(kickControl(0x9E, 53, 127).apply(.8f) == 0.f);
}
