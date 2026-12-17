#!/usr/bin/env python3
"""gmtest.py [OUT]: writes GMTEST.MID, a General MIDI file that shows whether a GM-to-MT-32 mapping
(Windows' MIDI mapper with an MT-32 instrument definition, a player's remap) is at work.

An MT-32 or CM-32L as it starts plays its eight parts on MIDI channels 2-9 and the rhythm on
channel 10; General MIDI files use channel 1 and 11-16 too. The file plays at 120 bpm:

  1. a drum bar on channel 10 (bass drum, snare, closed hi-hat): plays everywhere;
  2. a C major scale on channel 1 as piano (GM program 1);
  3. the scale on channel 1 as an acoustic guitar (GM program 26);
  4. the scale on channel 11 as strings (GM program 49).

A plain MT-32 plays only the drums; a mapping that moves channel 1 (and 11) onto its parts plays
the scales too, on whatever MT-32 sounds its patch map picks.
"""
import struct
import sys

TPQ = 480


def vlq(n):
    out = [n & 0x7F]
    n >>= 7
    while n:
        out.append(0x80 | (n & 0x7F))
        n >>= 7
    return bytes(reversed(out))


ev = []                                                  # (delta, bytes)
ev.append((0, b"\xFF\x51\x03" + (500000).to_bytes(3, "big")))
ev.append((0, b"\xFF\x03" + vlq(6) + b"GMTEST"))
for ch in (0, 9, 10):                                    # channel volume 110 on 1, 10, 11
    ev.append((0, bytes([0xB0 | ch, 7, 110])))

# 1. a drum bar, twice: kick, hat, snare, hat ...
for _ in range(2):
    for key in (36, 42, 38, 42, 36, 36, 38, 42):
        ev.append((0, bytes([0x99, key, 110])))
        ev.append((240, bytes([0x89, key, 0])))
ev.append((480, b""))                                    # a beat of rest (delta carried)


def scale(ch, prog, gap):
    ev.append((gap, bytes([0xC0 | ch, prog])))
    for i, key in enumerate((60, 62, 64, 65, 67, 69, 71, 72)):
        ev.append((0, bytes([0x90 | ch, key, 100])))
        ev.append((300, bytes([0x80 | ch, key, 0])))
    ev.append((0, bytes([0x90 | ch, 60, 100]) ))         # a closing chord, C E G
    ev.append((0, bytes([0x90 | ch, 64, 100])))
    ev.append((0, bytes([0x90 | ch, 67, 100])))
    ev.append((900, bytes([0x80 | ch, 60, 0])))
    ev.append((0, bytes([0x80 | ch, 64, 0])))
    ev.append((0, bytes([0x80 | ch, 67, 0])))


scale(0, 0, 0)          # channel 1, piano
scale(0, 25, 480)       # channel 1, acoustic guitar
scale(10, 48, 480)      # channel 11, strings
ev.append((480, b"\xFF\x2F\x00"))

# fold the empty rest entry's delta into the next event
out, carry = [], 0
for d, e in ev:
    if e == b"":
        carry += d
        continue
    out.append((d + carry, e))
    carry = 0
track = b"".join(vlq(d) + e for d, e in out)
data = (b"MThd" + struct.pack(">IHHH", 6, 0, 1, TPQ) +
        b"MTrk" + struct.pack(">I", len(track)) + track)
path = sys.argv[1] if len(sys.argv) > 1 else "GMTEST.MID"
open(path, "wb").write(data)
print("%s: %d bytes, %d events" % (path, len(data), len(out)))
