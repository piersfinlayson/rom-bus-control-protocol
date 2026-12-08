#!/usr/bin/env python3
"""make_images.py — make the ROM images of the TRS-80 Model I Virtual Cassette
Recorder ROM.

usage: make_images.py [--hex-dir DIR] <rom_a> <rom_b> <out_dir>

<rom_a> and <rom_b> are Level II BASIC v1.2 or v1.3.  ROM A is 8KB and ROM B
4KB or 8KB, of which the first 4KB is used.  The patches are image1.hex and
image2.hex, from this script's directory or --hex-dir.  image1_rom_a.bin,
image1_rom_b.bin, image2_rom_a.bin and image2_rom_b.bin are written to
<out_dir>, each the size of the ROM it is made from.
"""
# Copyright (C) 2026 Piers Finlayson <piers@piers.rocks>

import argparse
import os
import sys
import zlib

# CRC-32s of ROM A's two halves and ROM B's first 4KB, MAME's three ROM files
VERSIONS = {
    (0x37C59DB2, 0x05818718, 0x306E5D66): "1.2",
    (0xBE46FAF5, 0x6C791C2D, 0x55B3AD13): "1.3",
}

# The address ranges, inclusive, where each image may differ from Level II.
# They follow src/image_defs.z.
SHARED = [(0x01D9, 0x01F7), (0x0238, 0x0260), (0x028A, 0x028B), (0x029C, 0x02A7)]
ALLOWED = {
    1: SHARED + [
        (0x0235, 0x0237), (0x0264, 0x0266), (0x0287, 0x0289), (0x0296, 0x0298),
        (0x022C, 0x0234), (0x0267, 0x0283), (0x02D1, 0x031C),
        (0x21AC, 0x21BF), (0x2BF8, 0x2C1C), (0x2C43, 0x2C82), (0x2C8A, 0x2CA9),
    ],
    2: SHARED + [
        (0x0000, 0x0002), (0x0066, 0x0068), (0x01F8, 0x01FA), (0x0235, 0x0237),
        (0x19B4, 0x19B6),
        (0x0264, 0x0266), (0x0287, 0x0289), (0x0296, 0x0298),
        (0x028C, 0x028C), (0x0299, 0x029B), (0x02A8, 0x02A8),
        (0x0075, 0x00FB), (0x0267, 0x0283), (0x0674, 0x06CB), (0x06D2, 0x0707),
        (0x1650, 0x1821), (0x1BC0, 0x1C8F), (0x2B29, 0x2BF4), (0x2E60, 0x2FFA),
    ],
}

ST_ID = 0x028A
ROM_A_SIZE = 0x2000
ROM_B_BASE = 0x2000
ROM_B_USED = 0x1000


def read_hex(path):
    """The bytes an Intel HEX file sets, by address."""
    out = {}
    with open(path) as f:
        for n, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            if not line.startswith(":"):
                sys.exit("%s:%d isn't Intel HEX" % (path, n))
            rec = bytes.fromhex(line[1:])
            if sum(rec) & 0xFF:
                sys.exit("%s:%d has a bad checksum" % (path, n))
            count, addr, kind = rec[0], (rec[1] << 8) | rec[2], rec[3]
            if kind == 1:
                return out
            if kind != 0:
                sys.exit("%s:%d is record type %d" % (path, n, kind))
            for i, b in enumerate(rec[4:4 + count]):
                out[addr + i] = b
    sys.exit("%s has no end record" % path)


def apply(rom_a, rom_b, patch, image):
    a, b = bytearray(rom_a), bytearray(rom_b)
    for addr, v in sorted(patch.items()):
        if not any(lo <= addr <= hi for lo, hi in ALLOWED[image]):
            sys.exit("image %d's patch sets $%04X, outside the space it may use"
                     % (image, addr))
        if addr < ROM_A_SIZE:
            a[addr] = v
        else:
            b[addr - ROM_B_BASE] = v
    return a, b


def crc16(data):
    crc = 0xFFFF
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) if crc & 0x8000 else crc << 1
            crc &= 0xFFFF
    return crc


def main():
    ap = argparse.ArgumentParser(
        description="Make the two ROM images of the TRS-80 Model I Virtual "
                    "Cassette Recorder ROM.")
    ap.add_argument("--hex-dir", default=os.path.dirname(os.path.abspath(__file__)),
                    help="where image1.hex and image2.hex are")
    ap.add_argument("rom_a")
    ap.add_argument("rom_b")
    ap.add_argument("out_dir")
    args = ap.parse_args()

    with open(args.rom_a, "rb") as f:
        rom_a = f.read()
    with open(args.rom_b, "rb") as f:
        rom_b = f.read()
    if len(rom_a) != ROM_A_SIZE:
        sys.exit("%s is %d bytes, not 8KB" % (args.rom_a, len(rom_a)))
    if len(rom_b) not in (ROM_B_USED, 2 * ROM_B_USED):
        sys.exit("%s is %d bytes, not 4KB or 8KB" % (args.rom_b, len(rom_b)))
    crcs = (zlib.crc32(rom_a[:0x1000]), zlib.crc32(rom_a[0x1000:]),
            zlib.crc32(rom_b[:ROM_B_USED]))
    version = VERSIONS.get(crcs)
    if not version:
        sys.exit("these aren't Level II BASIC v1.2 or v1.3 (CRC-32s %08x %08x %08x)"
                 % crcs)

    p1 = read_hex(os.path.join(args.hex_dir, "image1.hex"))
    p2 = read_hex(os.path.join(args.hex_dir, "image2.hex"))
    a2, b2 = apply(rom_a, rom_b, p2, 2)
    # Image 2's identity is the CRC-16 of image 2 with the identity bytes zero.
    ident = crc16(bytes(a2) + bytes(b2[:ROM_B_USED]))
    a1, b1 = apply(rom_a, rom_b, p1, 1)
    for a in (a1, a2):
        a[ST_ID], a[ST_ID + 1] = ident & 0xFF, ident >> 8

    os.makedirs(args.out_dir, exist_ok=True)
    for name, data in (("image1_rom_a.bin", a1), ("image1_rom_b.bin", b1),
                       ("image2_rom_a.bin", a2), ("image2_rom_b.bin", b2)):
        with open(os.path.join(args.out_dir, name), "wb") as f:
            f.write(data)
    print("Level II v%s, image 2 identity $%04X, written to %s"
          % (version, ident, args.out_dir))


if __name__ == "__main__":
    main()
