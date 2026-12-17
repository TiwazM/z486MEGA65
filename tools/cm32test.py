#!/usr/bin/env python3
"""cm32test.py [OUT]: writes CM32TEST.MID, a MIDI file that tells the MT-32 from the CM-32L.

The CM-32L (and the LAPC-I) has sound effects on the rhythm part (MIDI channel 10) at keys the
MT-32 leaves empty; they play samples from the second half of its 1 MB PCM ROM. The file plays,
on channel 10 at 120 bpm:

  * two bass drums (key 36): the rhythm part works (both modules play them);
  * keys 87..108, one after the other, 0.6 s each with 0.3 s between: the CM-32L's sound
    effects (an MT-32 stays silent there);
  * key 100 three times more (Roland's manual: the dog).

Double-click it in Windows 95 with the MIDI output on the MPU-401 (Control Panel > Multimedia >
MIDI), or play it from DOS with any player that drives the MPU-401 at 330h.
"""
import struct
import sys

TPQ = 480                       # ticks a quarter note; 120 bpm: 1 tick = 1.0417 ms
NOTE = 576                      # ~0.6 s
GAP = 288                       # ~0.3 s
CH = 9                          # channel 10


def vlq(n):
    out = [n & 0x7F]
    n >>= 7
    while n:
        out.append(0x80 | (n & 0x7F))
        n >>= 7
    return bytes(reversed(out))


events = []                     # (delta ticks, bytes)
events.append((0, b"\xFF\x51\x03" + (500000).to_bytes(3, "big")))      # 120 bpm
events.append((0, b"\xFF\x03" + vlq(9) + b"CM32TEST"[:8] + b" "))       # track name


def hit(key, length=NOTE, gap=GAP):
    events.append((gap, bytes([0x90 | CH, key, 100])))
    events.append((length, bytes([0x80 | CH, key, 0])))


hit(36, 240, 0)
hit(36, 240, 240)
for key in range(87, 109):
    hit(key)
for _ in range(3):
    hit(100)
events.append((TPQ, b"\xFF\x2F\x00"))                                   # end of track

track = b"".join(vlq(d) + e for d, e in events)
data = (b"MThd" + struct.pack(">IHHH", 6, 0, 1, TPQ) +
        b"MTrk" + struct.pack(">I", len(track)) + track)
out = sys.argv[1] if len(sys.argv) > 1 else "CM32TEST.MID"
open(out, "wb").write(data)
print("%s: %d bytes, %d events" % (out, len(data), len(events)))
