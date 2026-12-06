#pragma once

namespace beat4 {
inline constexpr char kValidatedConfig[] = R"BEAT4({
  "format": "BEAT4_CONFIG",
  "set": {
    "cursor": 1,
    "on": false,
    "restart": false,
    "slots": [
      1,
      18,
      50,
      16,
      11,
      63,
      56,
      5,
      6,
      null
    ]
  },
  "songs": [
    {
      "bpm": 114,
      "name": "Acid",
      "pcMode": -1,
      "queue": 0,
      "relayBars": 4,
      "relayEnabled": true,
      "relayFadeBars": 4,
      "song": 1,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 112,
      "name": "ACID2",
      "pcMode": 2,
      "queue": 0,
      "song": 2,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 240,
      "name": "Mask240",
      "padColor": "moutarde",
      "pcMode": -1,
      "queue": 0,
      "rampBars": 2,
      "rampEnabled": true,
      "relayBars": 5,
      "relayEnabled": true,
      "relayFadeBars": 10,
      "song": 5,
      "steps": 16,
      "sub": "--"
    },
    {
      "bpm": 96,
      "name": "Mask",
      "pcMode": -1,
      "queue": 0,
      "rampBars": 16,
      "rampEnabled": false,
      "relayBars": 1,
      "relayEnabled": true,
      "relayFadeBars": 5,
      "song": 6,
      "steps": 16,
      "sub": "D"
    },
    {
      "bpm": 96,
      "name": "MASK2",
      "pcMode": -1,
      "queue": 0,
      "song": 7,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 96,
      "name": "MASK3",
      "pcMode": -1,
      "queue": 0,
      "song": 8,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 123,
      "name": "TUK",
      "pcMode": -1,
      "queue": 0,
      "song": 9,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 123,
      "name": "TUK",
      "pcMode": -1,
      "queue": 0,
      "relayBars": 3,
      "relayEnabled": true,
      "relayFadeBars": 4,
      "song": 10,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 117,
      "name": "TUKTUK",
      "pcMode": -1,
      "queue": 0,
      "relayBars": 3,
      "relayEnabled": true,
      "relayFadeBars": 8,
      "song": 11,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 105,
      "name": "Générique",
      "pcMode": -1,
      "queue": 0,
      "relayBars": 3,
      "relayEnabled": true,
      "relayFadeBars": 8,
      "song": 16,
      "steps": 16,
      "sub": "A"
    },
    {
      "bpm": 127,
      "name": "N morceau OLD",
      "pcMode": -1,
      "queue": 0,
      "song": 17,
      "steps": 16,
      "sub": "E"
    },
    {
      "bpm": 128,
      "name": "Nouveau morceau",
      "pcMode": -1,
      "queue": 0,
      "relayBars": 2,
      "relayEnabled": true,
      "relayFadeBars": 8,
      "song": 18,
      "steps": 32,
      "sub": "E"
    },
    {
      "bpm": 122,
      "name": "CD",
      "pcMode": -1,
      "queue": 0,
      "song": 25,
      "steps": 16,
      "sub": "B"
    },
    {
      "bpm": 122,
      "name": "CD",
      "pcMode": -1,
      "queue": 0,
      "song": 26,
      "steps": 16,
      "sub": "B"
    },
    {
      "bpm": 122,
      "name": "CD",
      "pcMode": -1,
      "queue": 0,
      "relayBars": 5,
      "relayEnabled": true,
      "relayFadeBars": 4,
      "song": 27,
      "steps": 16,
      "sub": "B"
    },
    {
      "bpm": 127,
      "name": "User Session",
      "pcMode": -1,
      "queue": 0,
      "song": 31,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 127,
      "name": "User Session",
      "pcMode": -1,
      "queue": 0,
      "song": 32,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 120,
      "name": "SEPT",
      "pcMode": -1,
      "queue": 0,
      "song": 33,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 122,
      "name": "ACID",
      "pcMode": -1,
      "queue": 0,
      "song": 40,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 120,
      "name": "CHALON",
      "pcMode": -1,
      "queue": 0,
      "song": 41,
      "steps": 16,
      "sub": "G"
    },
    {
      "bpm": 120,
      "name": "CHALON",
      "pcMode": -1,
      "queue": 0,
      "song": 42,
      "steps": 16,
      "sub": "G"
    },
    {
      "bpm": 131,
      "name": "SPEED",
      "pcMode": -1,
      "queue": 0,
      "song": 49,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 120,
      "name": "Maudit",
      "pcMode": -1,
      "queue": 0,
      "song": 50,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 240,
      "name": "UNKNOWN",
      "pcMode": -1,
      "queue": 0,
      "song": 52,
      "steps": 16,
      "sub": "--"
    },
    {
      "bpm": 130,
      "name": "Ulk2",
      "pcMode": -1,
      "queue": 0,
      "relayBars": 3,
      "relayEnabled": true,
      "relayFadeBars": 4,
      "song": 56,
      "steps": 16,
      "sub": "C#"
    },
    {
      "bpm": 131,
      "name": "SPEED",
      "pcMode": -1,
      "queue": 0,
      "song": 57,
      "steps": 16,
      "sub": "C"
    },
    {
      "bpm": 130,
      "name": "Ulk",
      "pcMode": -1,
      "queue": 0,
      "relayBars": 3,
      "relayEnabled": true,
      "relayFadeBars": 8,
      "song": 63,
      "steps": 16,
      "sub": "C#"
    },
    {
      "bpm": 130,
      "name": "Ulk3",
      "pcMode": -1,
      "queue": 0,
      "song": 64,
      "steps": 16,
      "sub": "C#"
    }
  ],
  "version": 1
})BEAT4";
}
