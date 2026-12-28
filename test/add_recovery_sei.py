#!/usr/bin/env python3
"""Insert a recovery point SEI before chosen frames of a raw HEVC stream.

usage: add_recovery_sei.py in.hevc out.hevc EVERY POC_CNT

x265 does not write this message for intra-refresh streams, cameras and
hardware encoders do. A message with recovery_poc_cnt = POC_CNT is put in
front of every EVERY-th frame, except IRAP frames. The stream must have one
slice per frame.
"""
import re
import sys


def se(v):
    """Signed Exp-Golomb code as a string of bits."""
    k = 2 * v - 1 if v > 0 else -2 * v
    b = bin(k + 1)[2:]
    return "0" * (len(b) - 1) + b


def recovery_sei(cnt):
    bits = se(cnt) + "1" + "0"          # exact_match_flag, broken_link_flag
    if len(bits) % 8:                   # payload alignment
        bits += "1"
        bits += "0" * (-len(bits) % 8)
    payload = bytes(int(bits[i:i + 8], 2) for i in range(0, len(bits), 8))
    # start code, NAL header (type 39 = prefix SEI), payload type 6, size,
    # payload, rbsp trailing bits
    return b"\0\0\0\1" + bytes([39 << 1, 1, 6, len(payload)]) + payload + b"\x80"


def main():
    src, dst, every, cnt = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
    data = open(src, "rb").read()
    starts = [m.start() for m in re.finditer(b"\0\0\1", data)] + [len(data)]
    out, frame = bytearray(data[:starts[0]]), 0
    for a, b in zip(starts, starts[1:]):
        nal_type = (data[a + 3] >> 1) & 0x3F
        if nal_type < 32:
            if frame % every == 0 and nal_type < 16:
                out += recovery_sei(cnt)
            frame += 1
        out += data[a:b]
    open(dst, "wb").write(out)


main()
