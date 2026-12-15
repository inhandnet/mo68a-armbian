#!/usr/bin/env python3
"""Find every word patch-c7x-shared-carveout.py has to rewrite, and print the
table to paste into it.

Run this when the TIDL release moves and patch-c7x-shared-carveout.py refuses
a new firmware.  It does not write anything.

The sites are the constant-extension words feeding an MVK64 that materialises
the shared carveout base (0x900000000) or that base minus the virtual base
(0x840000000 = 0x900000000 - 0xC0000000).  Both have to move together; see the
patch script's header for why.

Needs TI's C7x disassembler, dis7x, from the c7000 code generation tools.
A 14 MB firmware takes a couple of minutes.

Usage:
  python3 -I derive-c7x-carveout-sites.py <dis7x> <file.out> [<file.out> ...]

Each file prints its sha256 and one line per site, in the form the patch
script's RELEASES table wants.  Cross-check the site count against a locally
built C7x firmware before trusting it: build vision_apps twice, once with each
address, and diff the disassemblies -- that diff is the ground truth for which
constants change, and this script only locates them in TI's binary.
"""

import hashlib
import os
import re
import struct
import subprocess
import sys

# Constants to hunt for, as the disassembler prints them.
TARGETS = ("0x900000000", "0x840000000")
LINE = re.compile(r"^0x([0-9a-f]+)\s+([0-9a-f]{8})\s+(.*)$")
# How far back a constant-extension word may sit from the instruction it
# extends; one site has a CMPEQW in between, so this is not a fixed distance.
LOOKBACK = 8


def segments(blob):
    """(vaddr, file offset, size) for each loadable ELF64 segment."""
    if blob[:4] != b"\x7fELF" or blob[4] != 2:
        raise SystemExit("not an ELF64 file")
    phoff = struct.unpack_from("<Q", blob, 0x20)[0]
    phentsize, phnum = struct.unpack_from("<HH", blob, 0x36)
    out = []
    for i in range(phnum):
        o = phoff + i * phentsize
        p_type = struct.unpack_from("<I", blob, o)[0]
        p_offset, p_vaddr, _p, p_filesz = struct.unpack_from("<QQQQ", blob, o + 8)
        if p_type == 1 and p_filesz:
            out.append((p_vaddr, p_offset, p_filesz))
    return out


def to_offset(segs, vaddr):
    for v, off, sz in segs:
        if v <= vaddr < v + sz:
            return off + (vaddr - v)
    return None


def derive(dis7x, path):
    with open(path, "rb") as fh:
        blob = fh.read()
    segs = segments(blob)
    listing = subprocess.run([dis7x, path], capture_output=True, text=True,
                             errors="replace").stdout.splitlines()

    print(f'    "{hashlib.sha256(blob).hexdigest()}": {{')
    print(f'        "name": "{os.path.basename(path)}",')
    print('        "sites": [')

    found = 0
    for i, line in enumerate(listing):
        m = LINE.match(line)
        if not m or not any(t in m.group(3) for t in TARGETS):
            continue
        for j in range(i - 1, max(i - LOOKBACK, -1), -1):
            m2 = LINE.match(listing[j])
            if not (m2 and "CSTX0:" in m2.group(3)):
                continue
            vaddr, word = int(m2.group(1), 16), int(m2.group(2), 16)
            off = to_offset(segs, vaddr)
            if off is None:
                print(f"        # UNMAPPED vaddr 0x{vaddr:x} for {m.group(3).strip()}")
                break
            actual = struct.unpack_from("<I", blob, off)[0]
            if actual != word:
                print(f"        # MISMATCH at 0x{off:x}: file has {actual:08x}, "
                      f"listing says {word:08x}")
                break
            kind = "OLD_BASE,  NEW_BASE " if "0x900000000" in m.group(3) \
                else "OLD_DELTA, NEW_DELTA"
            print(f"            (0x{off:07X}, {kind}),"
                  f"  # {m.group(3).strip()}")
            found += 1
            break
    print("        ],")
    print("    },")
    if found == 0:
        print(f"# WARNING: no sites found in {path} -- already patched, or the "
              f"firmware no longer uses these constants", file=sys.stderr)
        return False
    return True


def main(argv):
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    dis7x, paths = argv[1], argv[2:]
    if not os.access(dis7x, os.X_OK):
        print(f"[FATAL] not executable: {dis7x}", file=sys.stderr)
        return 1
    ok = True
    for p in paths:
        ok = derive(dis7x, p) and ok
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
