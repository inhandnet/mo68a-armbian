#!/usr/bin/env python3
"""Move the vision_apps shared DDR carveout in TI's prebuilt C7x firmware.

TI's `update_target.sh` downloads vx_app_rtos_linux_c7x_{1,2}.out from

  https://software-dl.ti.com/jacinto7/esd/tidl-tools/<REL>/FIRMWARES/J721S2/adas/11_1/firmware.tar.gz

and those are the ones that actually run: the image build deliberately replaces
our locally built C7x binaries with TI's, because the TIDL libraries and the
C7x firmware have to be the same release.  TI's build hardcodes

    DDR_SHARED_MEM_ADDR      = 0xC0000000     (virtual, unchanged)
    DDR_SHARED_MEM_PHYS_ADDR = 0x900000000    (physical offset 4 GiB)

0x900000000 exists only on an 8 GB board.  The Mo 68A also ships as
Mo68A-4G-DC and we want one firmware for both, so the carveout moves to
0x8E0000000 (physical offset 3.5 GiB).  The R5F side gets this from a source
change in gen_linker_mem_map.py; TI's C7x binary has to be patched, because TI
publishes no variant with a different map and no source for this one.

WHAT CHANGES, AND HOW IT WAS DERIVED
------------------------------------
Not by reading TI's binary and guessing.  We build the same vision_apps C7x
firmware ourselves, once with TI's address and once with ours, and diff the
two disassemblies end to end.  The whole diff is two constant-extension words
-- no instruction word moves, no code shifts:

    48000017  (CSTX0: 0x02400000)  ->  47000017  (CSTX0: 0x02380000)
        extends MVK64 to 0x900000000 -> 0x8E0000000   (the carveout base)

    42000017  (CSTX0: 0x02100000)  ->  41000017  (CSTX0: 0x02080000)
        extends MVK64 to 0x840000000 -> 0x820000000
        the compiler folds DDR_SHARED_MEM_PHYS_ADDR - DDR_SHARED_MEM_ADDR
        into one constant for appShared2TargetConversion and friends, so the
        difference has to move with the base.  Missing this one was the first
        attempt's bug: the C7x attached and offloaded all 329 nodes, then hung
        creating the graph.

So the patched bytes are what TI's own C7x compiler emits for the new address.
Both MVK64 forms (.S1 ...,A5 and .L1 ...,D0/D1/D2) are left untouched.

The sites are pinned by file offset below rather than searched for by byte
pattern: the packets around them differ (one has a CMPEQW between the
extension word and the MVK64), so no fixed window matches them all, and the
bare extension word 42000017 also occurs at unrelated sites.  Regenerate the
table with derive-c7x-carveout-sites.py whenever the TIDL release moves --
the sha256 guard below will tell you when that is.

See work/Mo68/verify-rounds/58-ddr-4g-variant/findings.md F24, F28, F29.

Usage:  python3 -I patch-c7x-shared-carveout.py <file.out> [<file.out> ...]
Exit 0 only if every file ends up carrying the new address.  Re-running on an
already patched file is a no-op.
"""

import hashlib
import os
import struct
import sys

OLD_BASE, NEW_BASE = 0x48000017, 0x47000017   # carveout base
OLD_DELTA, NEW_DELTA = 0x42000017, 0x41000017  # base minus virtual base

# TIDL 11_02_17_00, FIRMWARES/J721S2/adas/11_1/firmware.tar.gz.
# sha256 of TI's file as published -> the words to rewrite, by file offset.
RELEASES = {
    "52a1d463767ae297498e97dab678026dde2cadc0ec8f15b82f65b6466a048068": {
        "name": "c7x_1 (TIDL 11_02_17_00)",
        "sites": [
            (0x0C96910, OLD_BASE,  NEW_BASE),
            (0x0DB31A0, OLD_DELTA, NEW_DELTA),
            (0x0DB33A0, OLD_DELTA, NEW_DELTA),
            (0x0DBE9C0, OLD_BASE,  NEW_BASE),
            (0x0DBE9CC, OLD_DELTA, NEW_DELTA),
        ],
    },
    "2f0f18a3c8b1ab7f47cb8a9ebff8545a4d00b5430dc8becbe25220a665afc718": {
        "name": "c7x_2 (TIDL 11_02_17_00)",
        "sites": [
            (0x08C358C, OLD_BASE,  NEW_BASE),
            (0x091B3E0, OLD_DELTA, NEW_DELTA),
            (0x091B560, OLD_DELTA, NEW_DELTA),
            (0x0921380, OLD_BASE,  NEW_BASE),
            (0x092138C, OLD_DELTA, NEW_DELTA),
        ],
    },
}


def _word(blob, off):
    return struct.unpack_from("<I", blob, off)[0]


def patch(path):
    with open(path, "rb") as fh:
        blob = bytearray(fh.read())

    digest = hashlib.sha256(blob).hexdigest()

    # Already patched? Recognise it by the words themselves, so this stays
    # idempotent without pinning a second sha256 per release.
    for rel in RELEASES.values():
        if all(0 <= off < len(blob) - 3 and _word(blob, off) == new
               for off, _old, new in rel["sites"]):
            print(f"[ok]    {path}: already at 0x8E0000000 ({rel['name']})")
            return True

    rel = RELEASES.get(digest)
    if rel is None:
        print(f"[FATAL] {path}: sha256 {digest} is not a TI firmware this "
              f"script was derived against, and it is not already patched. "
              f"Re-derive with derive-c7x-carveout-sites.py before patching.",
              file=sys.stderr)
        return False

    for off, old, _new in rel["sites"]:
        if not (0 <= off < len(blob) - 3):
            print(f"[FATAL] {path}: offset 0x{off:x} is past the end of the file",
                  file=sys.stderr)
            return False
        got = _word(blob, off)
        if got != old:
            print(f"[FATAL] {path}: offset 0x{off:x} holds {got:08x}, "
                  f"expected {old:08x}", file=sys.stderr)
            return False

    for off, _old, new in rel["sites"]:
        struct.pack_into("<I", blob, off, new)

    with open(path, "wb") as fh:
        fh.write(blob)

    # Read back rather than trust the write.
    with open(path, "rb") as fh:
        check = fh.read()
    if len(check) != len(blob):
        print(f"[FATAL] {path}: size changed by the patch", file=sys.stderr)
        return False
    for off, _old, new in rel["sites"]:
        if _word(check, off) != new:
            print(f"[FATAL] {path}: offset 0x{off:x} did not take the patch",
                  file=sys.stderr)
            return False

    print(f"[patch] {path}: {rel['name']}, {len(rel['sites'])} words, "
          f"0x900000000 -> 0x8E0000000")
    return True


def main(argv):
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    ok = True
    for path in argv[1:]:
        ok = patch(path) and ok
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
