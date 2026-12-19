#!/usr/bin/env python3
"""Makes MacAndreas's 1.0 US exe from the other common 1.0 US build, the
widely used one (the one Open Downgrader gives):

  scripts/exe-normalise.py <common 1.0 US exe> <copy to write>

The two differ in 13 bytes, none of them the game's own code: the exe
MacAndreas is made from (kExeSHA256 in app/launcher.mm) has an intro-skip
patch, "mov dword [0xC8D4C0], 5; jmp" in place of the start-up logo calls at
0x748AA8 (the intro movies, which MacAndreas can't play anyway: there is no
DirectShow), and one byte of data at 0x8D47F8 that goes with it. This writes
those bytes into a copy (the file given is only read), at their file offsets
from the exe's section table, then checks the copy is exactly MacAndreas's
exe. Exit status 0: written (or the input was MacAndreas's already: copied).
"""
import hashlib
import os
import shutil
import struct
import sys

COMMON10_SHA256 = "a559aa772fd136379155efa71f00c47aad34bbfeae6196b0fe1047d0645cbd26"
MACANDREAS_SHA256 = "a5112e9cbbb0d06f271399697abe2a4e76aa8ea94568f51dfea19117518d7521"
PATCH = [
    (0x748AA8, bytes.fromhex("5357e80176e4ff5757e8fa77"), bytes.fromhex("c705c0d4c80005000000ebdf")),
    (0x8D47F8, bytes.fromhex("19"), bytes.fromhex("1a")),
]


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def file_offset(exe, va):
    """A virtual address's offset in the file (PE section table)."""
    pe = struct.unpack_from("<I", exe, 0x3C)[0]
    count = struct.unpack_from("<H", exe, pe + 6)[0]
    opt = struct.unpack_from("<H", exe, pe + 20)[0]
    base = struct.unpack_from("<I", exe, pe + 52)[0]
    for i in range(count):
        s = pe + 24 + opt + 40 * i
        vsize, vaddr, rsize, raw = struct.unpack_from("<IIII", exe, s + 8)
        if base + vaddr <= va < base + vaddr + max(vsize, rsize) and va - base - vaddr < rsize:
            return raw + va - base - vaddr
    raise ValueError(f"{va:#x} isn't in the exe's sections")


def normalise(src, dst):
    """src (the common 1.0 US exe, or MacAndreas's) to dst as MacAndreas's exe;
    raises ValueError if it can't be."""
    if os.path.abspath(src) == os.path.abspath(dst):
        raise ValueError("the exe given is only read: write the copy elsewhere")
    have = sha256(src)
    if have not in (COMMON10_SHA256, MACANDREAS_SHA256):
        raise ValueError(f"{src} is neither 1.0 US exe (SHA-256 {have})")
    with open(src, "rb") as f:
        exe = bytearray(f.read())
    if have == COMMON10_SHA256:
        for va, old, new in PATCH:
            at = file_offset(exe, va)
            if exe[at : at + len(old)] != old:
                raise ValueError(f"unexpected bytes at {va:#x}")
            exe[at : at + len(new)] = new
    tmp = f"{dst}.{os.getpid()}.tmp"
    with open(tmp, "wb") as f:
        f.write(exe)
    shutil.copymode(src, tmp)
    if sha256(tmp) != MACANDREAS_SHA256:
        os.remove(tmp)
        raise ValueError("the result isn't MacAndreas's 1.0 US exe")
    os.replace(tmp, dst)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: scripts/exe-normalise.py <common 1.0 US exe> <copy to write>")
    try:
        normalise(sys.argv[1], sys.argv[2])
    except (OSError, ValueError) as e:
        sys.exit(f"exe-normalise: {e}")
    print(f"MacAndreas's 1.0 US exe written to {sys.argv[2]}.")
