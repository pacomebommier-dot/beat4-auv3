#pragma once
#include <array>
#include <cstdint>
#include <limits>

namespace beat4 {
// C09B.1: portable policy only. The caller must serialize durable transactions
// per session lineage; a reopened AUM archive is not an explicit SAVE.
constexpr int presetSlotCount=136;
enum class PresetKind : uint8_t { Missing, Present, Deleted };
struct PresetRecord {
    PresetKind kind=PresetKind::Missing;
    uint64_t revision=0; // 0: unversioned imported baseline, not a SAVE
    std::array<int,16> values{};
};
inline bool validPreset(const PresetRecord& r) noexcept {
    if(r.kind==PresetKind::Missing)return r.revision==0;
    if(r.kind==PresetKind::Deleted)return r.revision>0;
    if(r.kind!=PresetKind::Present)return false;
    for(int i=0;i<16;++i)if(r.values[i]<-1||r.values[i]>(i==14?16383:127))return false;
    return true;
}
inline bool samePreset(const PresetRecord& a,const PresetRecord& b) noexcept {
    return a.kind==b.kind&&a.revision==b.revision&&(a.kind!=PresetKind::Present||a.values==b.values);
}
enum class PresetResolution { Missing, Primary, Backup, Shared, Conflict };
struct ResolvedPreset {PresetRecord record{};PresetResolution source=PresetResolution::Missing;};
// All inputs MUST already be from the same verified lineage. An equal positive
// revision with conflicting data is corruption: refuse automatic restoration.
// Revision zero is legacy; prefer a valid primary, then backup, then shared.
inline ResolvedPreset resolvePreset(const PresetRecord& primary,const PresetRecord& backup,const PresetRecord& shared) noexcept {
    ResolvedPreset result;
    const PresetRecord* inputs[]={&primary,&backup,&shared};
    const PresetResolution sources[]={PresetResolution::Primary,PresetResolution::Backup,PresetResolution::Shared};
    for(int i=0;i<3;++i){
        const auto& r=*inputs[i];
        if(!validPreset(r)||r.kind==PresetKind::Missing)continue;
        if(result.source==PresetResolution::Missing||r.revision>result.record.revision){result={r,sources[i]};continue;}
        if(r.revision>0&&r.revision==result.record.revision&&!samePreset(r,result.record))result.source=PresetResolution::Conflict;
    }
    return result;
}
struct PresetLedger {
    uint64_t clock=0;
    std::array<PresetRecord,presetSlotCount> slots{};
    // Import/merge is not a SAVE; never create a new revision during reopen.
    bool merge(int slot,const PresetRecord& primary,const PresetRecord& backup) noexcept {
        if(slot<0||slot>=presetSlotCount)return false;
        // Observe high revisions even if a record conflicts, to prevent reuse.
        for(const auto* r:{&primary,&backup})if(validPreset(*r)&&r->revision>clock)clock=r->revision;
        // A shared unversioned seed must come from the explicitly chosen
        // migration reference. Opening another legacy copy cannot reseed it.
        // Revision zero has no historical chronology; unresolved empty slots
        // still require migration arbitration outside this policy.
        const auto chosen=resolvePreset(primary,backup,slots[slot]);
        if(chosen.source==PresetResolution::Conflict)return false;
        if(chosen.record.revision==0&&slots[slot].kind==PresetKind::Present&&
           slots[slot].revision==0&&validPreset(slots[slot]))return true;
        slots[slot]=chosen.record;
        if(slots[slot].revision>clock)clock=slots[slot].revision;
        return true;
    }
    // Only explicit SAVE/DELETE may call this, after reading the authoritative
    // durable ledger in a serialized transaction. Callers must commit before ACK.
    bool edit(int slot,PresetRecord r) noexcept {
        if(slot<0||slot>=presetSlotCount||r.kind==PresetKind::Missing||clock==std::numeric_limits<uint64_t>::max())return false;
        r.revision=clock+1;
        if(!validPreset(r))return false;
        if(r.kind==PresetKind::Deleted)r.values.fill(-1);
        slots[slot]=r;clock=r.revision;return true;
    }
};
}
