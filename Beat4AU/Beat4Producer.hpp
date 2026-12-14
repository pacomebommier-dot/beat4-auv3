#pragma once
#include <array>
#include <cstdint>
#include <cstddef>
#include "Beat4Songs.hpp"
namespace beat4 {
// v2: ten big-endian MIDI digits from the monotonic clock at AU creation.
// The clock is shared across processes for the lifetime of the running host.
template<std::size_t N>
inline std::array<uint8_t,N+10> withProducer(const std::array<uint8_t,N>& frame,uint64_t producer) noexcept {
    std::array<uint8_t,N+10> out{};
    for(std::size_t i=0;i<N-1;++i) out[i]=frame[i];
    out[5]=2;
    for(int i=0;i<10;++i) out[N-1+i]=(producer>>(63-7*i))&127;
    out.back()=0xf7;
    return out;
}
inline bool producerFloor(const uint8_t* b,std::size_t n,uint64_t producer,KoalaFloorReturn& reply) noexcept {
    if(n!=23 || b[5]!=2 || b[22]!=0xf7) return false;
    for(int i=0;i<10;++i) if(b[12+i]!=((producer>>(63-7*i))&127)) return false;
    std::array<uint8_t,13> body{};
    for(int i=0;i<12;++i) body[i]=b[i];
    body[5]=1; body[12]=0xf7;
    return decodeKoalaFloor(body.data(),body.size(),reply);
}
}
