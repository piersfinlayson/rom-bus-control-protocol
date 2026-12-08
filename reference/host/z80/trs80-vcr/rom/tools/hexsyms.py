#!/usr/bin/env python3
"""hexsyms.py — print symbols from a zmac listing as zmac equates.

usage: hexsyms.py <listing> <symbol>...

Image 1 jumps into image 2 at drv_entry, so the Makefile writes its address
for image1.z to include.
"""
# Copyright (C) 2026 Piers Finlayson <piers@piers.rocks>

import re
import sys


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__.strip().splitlines()[2])
    syms = {}
    with open(sys.argv[1]) as f:
        for line in f:
            m = re.match(r"^(\w+)\s+([0-9A-F]+)\s+\d+\s*$", line)
            if m:
                syms[m.group(1).lower()] = int(m.group(2), 16)
    for name in sys.argv[2:]:
        if name.lower() not in syms:
            sys.exit("%s isn't in %s" % (name, sys.argv[1]))
        print("%-20sequ $%04X" % (name, syms[name.lower()]))


if __name__ == "__main__":
    main()
