#pragma once
#include "Beat4PresetStore.hpp"
namespace beat4 {
using PresetBaseline=std::array<PresetRecord,presetSlotCount>;
constexpr size_t presetSeedSize=8+presetSlotCount*33;
// Imported only from the explicitly chosen complete reference archive.
// Seed is a baseline, never a SAVE. A Missing row has canonical zero data.
inline bool decodePresetSeed(const uint8_t* bytes,size_t length,PresetBaseline& result) noexcept {
    if(!bytes||length!=presetSeedSize||std::memcmp(bytes,"B4SEED01",8))return false;
    PresetBaseline parsed{};size_t at=8;
    for(auto& row:parsed){
        const auto kind=bytes[at++];if(kind>1)return false;
        row.kind=PresetKind(kind);
        for(int i=0;i<16;++i){
            const int v=int(bytes[at])+int(bytes[at+1])*256-1;at+=2;
            if(v< -1||v>(i==14?16383:127)||(kind==0&&v!=0))return false;
            row.values[i]=v;
        }
        if(!validPreset(row))return false;
    }
    result=parsed;return true;
}
enum class PresetProvision { Ready, InvalidSeed, NotAdopted, StorageError };
inline PresetProvision provisionPresetStore(PresetStore& store,const uint8_t* seed,size_t length) {
    PresetLedger l;
    if(!store.read(l))return PresetProvision::StorageError;
    // Existing adopted ledger always wins, even when a legacy document still
    // contains the original migration seed. No write on this path.
    if(l.baselineAdopted)return PresetProvision::Ready;
    if(!seed&&!length)return PresetProvision::NotAdopted;
    PresetBaseline baseline{};
    if(!decodePresetSeed(seed,length,baseline))return PresetProvision::InvalidSeed;
    if(store.adopt(baseline,l))return PresetProvision::Ready;
    // Another copy may have adopted during the preceding read/adopt gap.
    // Read back; never force replacement or pretend an IO failure is success.
    if(!store.read(l))return PresetProvision::StorageError;
    if(l.baselineAdopted)return PresetProvision::Ready;
    return PresetProvision::StorageError;
}
}
