#!/usr/bin/env python3
"""Make an Extended CPC DSK image in the Einstein's format: 40 tracks, one
side, 10 sectors of 512 bytes per track, sector IDs 0-9 (Xtal DOS).

    tools/mkdsk.py OUT.dsk [DATA.bin] [--tracks N] [--first-sector S]

DATA (optional) is laid out track by track, sector by sector, from track 0
sector 0; the rest of the disk reads E5 (freshly formatted). Used by the
simulator tests (verilator/tests) to build boot disks."""
import argparse
import struct

ap = argparse.ArgumentParser()
ap.add_argument("out")
ap.add_argument("data", nargs="?")
ap.add_argument("--tracks", type=int, default=40)
ap.add_argument("--first-sector", type=int, default=0)
a = ap.parse_args()

SPT, SSIZE, N = 10, 512, 2
data = open(a.data, "rb").read() if a.data else b""
raw = bytearray(data) + b"\xE5" * (a.tracks * SPT * SSIZE - len(data))

track_len = 256 + SPT * SSIZE
hdr = bytearray(256)
hdr[0:34] = b"EXTENDED CPC DSK File\r\nDisk-Info\r\n"
hdr[34:48] = b"einstein-mkdsk"
hdr[48] = a.tracks
hdr[49] = 1
for t in range(a.tracks):
    hdr[52 + t] = track_len // 256

out = bytearray(hdr)
for t in range(a.tracks):
    ti = bytearray(256)
    ti[0:12] = b"Track-Info\r\n"
    ti[16] = t
    ti[17] = 0
    ti[20] = N
    ti[21] = SPT
    ti[22] = 0x4E
    ti[23] = 0xE5
    for s in range(SPT):
        ti[24 + s * 8: 32 + s * 8] = struct.pack("<BBBBBBH", t, 0, a.first_sector + s, N, 0, 0, SSIZE)
    out += ti
    off = t * SPT * SSIZE
    out += raw[off: off + SPT * SSIZE]

open(a.out, "wb").write(out)
print(f"{a.out}: {a.tracks} tracks x {SPT} x {SSIZE}, {len(data)} bytes of data, {len(out)} bytes")
