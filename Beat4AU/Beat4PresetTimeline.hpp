#pragma once

#include <algorithm>
#include <cmath>
#include <array>
#include <cstdint>

namespace beat4 {
// B4P v1: atomic state + progress on the existing private MIDI cable.
// F0 7D B4 P 01, seq[4], curve[4], activation[4], relay[4], flags, active, queue, progress[2], F7.
// All IDs modulo 2^28, LSB-first 7-bit groups. 127=absent PC, 16383=idle.
struct PresetFrame {
    std::uint32_t sequence=0, curve=0, activation=0, relay=0;
    bool relayExpected=false, moving=false, valid=false;
    int active=-1, queued=-1, progress=-1;
};
inline std::array<std::uint8_t,28> presetFrameMessage(PresetFrame f) noexcept {
    std::array<std::uint8_t,28> bytes{0xf0,0x7d,'B','4','P',1};
    int i=6;
    for(auto id:{f.sequence,f.curve,f.activation,f.relay})
        for(int shift=0;shift<28;shift+=7)bytes[i++]=static_cast<std::uint8_t>((id>>shift)&127);
    bytes[i++]=(f.relayExpected?1:0)|(f.moving?2:0)|(f.valid?4:0);
    bytes[i++]=f.active>=0&&f.active<64?f.active:127;
    bytes[i++]=f.queued>=0&&f.queued<64?f.queued:127;
    const auto progress=f.progress>=0&&f.progress<=16382?f.progress:16383;
    bytes[i++]=progress&127;bytes[i++]=progress>>7;bytes[i]=0xf7;
    return bytes;
}
inline bool newerPresetID(std::uint32_t incoming,std::uint32_t current) noexcept {
    const auto delta=(incoming-current)&0x0fffffffu;
    return delta!=0&&delta<0x08000000u;
}

// Beat-domain timing for a preset target. -1 on the wire model means idle.
class PresetTimeline {
public:
    void queue(int pc, double start, double end) noexcept {
        if (pc != target || !waiting) {
            bump();
            target = pc;
            from = start;
            waiting = true;
        }
        until = end;
    }

    void activate(int pc, double at, double end) noexcept {
        if (!waiting || pc != target) {
            bump();
            from = at;
        }
        target = pc;
        until = end;
        waiting = false;
    }

    void cancelQueue() noexcept {
        if (waiting)
            reset();
    }

    void reset() noexcept {
        if(target>=0)bump();
        target=-1;waiting=false;from=until=0;
    }
    std::uint32_t identity() const noexcept {return curve;}
    bool matchesActive(int pc) const noexcept {return !waiting&&target==pc;}

    void observeTransport(bool known, bool moving) noexcept {
        if (known && !moving)
            reset();
    }

    int progress(double beat) const noexcept {
        if (target < 0)
            return -1;
        constexpr int last = 16382;
        // Leave the final value to actual activation, even when a scheduled
        // boundary becomes overdue before the host can confirm the change.
        const int ceiling = waiting ? last - 1 : last;
        if (until <= from)
            return waiting ? 0 : last;
        return std::min(ceiling, int(std::round(std::clamp((beat - from) / (until - from), 0., 1.) * last)));
    }

private:
    void bump() noexcept {curve=(curve+1)&0x0fffffffu;}
    std::uint32_t curve=0;
    int target = -1;
    bool waiting = false;
    double from = 0;
    double until = 0;
};
}
