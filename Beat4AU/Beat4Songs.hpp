#pragma once
#include <cmath>
#include <cstdint>
#include <string>
#include <array>
#include <algorithm>

namespace beat4 {
// MIDI PG is stored as its raw Program Change byte, 0..127. No off-by-one
// conversion and no special treatment of queued Circuit Tracks values.
struct Song {
    std::string title = "UNKNOWN";
    double bpm = 0; // 0 = not configured, NEVER send to AUM
    int subNote = -1; // pitch class 0=C ... 11=B; -1 = not configured
};
constexpr int kNumberOfPrograms = 128;
constexpr int kSetCount = 10;
constexpr double kTempoMin = 20, kTempoMax = 240;
inline bool validProgram(int pg) noexcept {return pg >= 0 && pg < kNumberOfPrograms;}
inline bool validBPM(double bpm) noexcept {return std::isfinite(bpm) && bpm >= 20 && bpm <= 240;}
inline bool validSub(int pitchClass) noexcept {return pitchClass >= 0 && pitchClass < 12;}
// KOALA's effective musical reference is independent of the stored SUB and KICK.
inline int koalaSettingsWord(int sub, bool major, int rack, int floor, int revision) noexcept {
    const bool configured=validSub(sub);
    return ((revision&127)<<11)|(std::clamp(floor,0,4)<<8)
         |((rack>=0&&rack<8?rack:0)<<5)
         |(configured&&major?16:0)|(configured?sub:0);
}
inline int koalaLowerFloor(int word,int reply) noexcept {
    if(reply<0||reply>=64||(word&15)>=12)return word;
    const int octave=reply&7;
    if((reply>>3)!=((word>>11)&7)||octave>=((word>>8)&7))return word;
    return (word&~(7<<8))|(octave<<8);
}
// Atomic KOALA state (B4K) and FLOOR return (B4F); 28-bit identity.
inline std::array<uint8_t,15> koalaFrame(int pc,int word,uint32_t token) noexcept {
 return {0xf0,0x7d,'B','4','K',1,uint8_t(token&127),uint8_t((token>>7)&127),
  uint8_t((token>>14)&127),uint8_t((token>>21)&127),uint8_t(pc>=0&&pc<64?pc:127),
  uint8_t(word&31),uint8_t((word>>5)&7),uint8_t((word>>8)&7),0xf7};
}
struct KoalaFloorReturn {uint32_t token=0;int pc=-1,floor=-1;};
inline bool decodeKoalaFloor(const uint8_t* b,size_t n,KoalaFloorReturn& r) noexcept {
 if(n!=13||b[0]!=0xf0||b[1]!=0x7d||b[2]!='B'||b[3]!='4'||b[4]!='F'||b[5]!=1||b[12]!=0xf7)return false;
 for(size_t i=6;i<12;++i)if(b[i]>=128)return false;
 if(b[10]>=64||b[11]>4)return false;
 r={uint32_t(b[6])|(uint32_t(b[7])<<7)|(uint32_t(b[8])<<14)|(uint32_t(b[9])<<21),b[10],b[11]};
 return true;
}
inline int matchedKoalaFloor(int word,int pc,uint32_t token,const KoalaFloorReturn& r) noexcept {
 if(pc<0||pc>=64||r.pc!=pc||r.token!=token||r.floor<0||r.floor>4||r.floor>=((word>>8)&7)||(word&15)>=12)return word;
 return (word&~(7<<8))|(r.floor<<8);
}
inline const char* noteName(int pitchClass) noexcept {
    static constexpr const char* names[] = {"C","C#","D","D#","E","F","F#","G","G#","A","A#","B"};
    return validSub(pitchClass) ? names[pitchClass] : "--";
}
inline double subFrequency(int pitchClass) noexcept {
    // MIDI C1 is 24, hence F1 is MIDI 29 -> 43.65 Hz.
    if (!validSub(pitchClass)) return 43.653528929; // neutral sound until song known
    return 440.0 * std::pow(2.0, (24 + pitchClass - 69.0) / 12.0);
}
// AUM Tempo: Pitch Bend on channel 15, linear 20–240 BPM.
inline int tempoPitchBend14(double bpm) noexcept {
    if (!std::isfinite(bpm) || bpm < kTempoMin || bpm > kTempoMax) return -1;
    return static_cast<int>(std::lround((bpm-kTempoMin)*16383/(kTempoMax-kTempoMin)));
}
inline bool isCircuitProgramChange(uint8_t status, uint8_t program, int &pg) noexcept {
    if (status != 0xCF || program > 127) return false; // channel 16 only
    pg = static_cast<int>(program);
    return true;
}
inline int storedQueue(int value) noexcept {return value>0 && value<=65536?value:0;}
inline int storedMode(int value) noexcept {return value>=0 && value<=2?value:-1;}
inline double storedBPM(double value) noexcept {return validBPM(value)?std::round(value):0;}
struct MIDIMessage { uint8_t cable=0,length=0;std::array<uint8_t,3> bytes{}; };
inline MIDIMessage circuitMessage(int pc) noexcept {
 if(pc<0 || pc>=64)return {};
 return {1,2,{0xCF,static_cast<uint8_t>(pc),0}};
}
inline MIDIMessage tempoMessage(double bpm) noexcept {
 int n=tempoPitchBend14(bpm);if(n<0)return {};
 return {0,3,{0xEE,static_cast<uint8_t>(n&127),static_cast<uint8_t>((n>>7)&127)}};
}

// Existing V0.5.6 AUM mapping: channel 16, CC110 START / CC111 STOP.
// Preserve each release before another press, as the previous SafetyPulse did.
class TransportPulse {
 int pending=-1,release=-1;
 int observed=-1,target=-1;
 void setTarget(bool play) noexcept {
  const int desired=play?1:0;
  // While waiting for the host, compare with the requested state instead of
  // stale host flags. This also makes local repeated presses deterministic.
  if(desired==(target>=0?target:observed))return;
  target=desired;pending=play?110:111;
 }
public:
 int awaitingTarget() const noexcept {return target;}
 void observe(bool valid,bool moving) noexcept {
  if(!valid)return;
  observed=moving?1:0;
  // A matching old host reading is not an acknowledgement of an unsent
  // opposite command waiting behind the previous CC release.
  if(target==observed && pending<0)target=-1;
 }
 void receive(uint8_t status) noexcept {
  if(status==0xFA || status==0xFB)setTarget(true);
  else if(status==0xFC)setTarget(false);
 }
 void request(bool moving) noexcept {setTarget(!(target>=0?target!=0:moving));}
 MIDIMessage next() noexcept {
  if(release>=0){const int cc=release;release=-1;return {0,3,{0xBF,static_cast<uint8_t>(cc),0}};}
  if(pending<0)return {};
  const int cc=pending;pending=-1;release=cc;
  return {0,3,{0xBF,static_cast<uint8_t>(cc),127}};
 }
};

}
