#!/usr/bin/env python3
"""Finds your game's .exe in a folder by what it is, never by its name: the
.exe whose SHA-256 or MD5 is one MacAndreas knows (the 1.0 US exe it is made
from first, then the common 1.0 US one, then the editions the downgrade
starts from), else the one of 1.0 US's size, else the largest .exe there.

  python3 -I scripts/exe.py <folder>      its path (exit status 1: none)
"""
import hashlib
import os
import sys

SIZE_10 = 14383616
KNOWN = [
    "a5112e9cbbb0d06f271399697abe2a4e76aa8ea94568f51dfea19117518d7521",
    "9369501599574d19ac93de41547c4ec1",
    "a559aa772fd136379155efa71f00c47aad34bbfeae6196b0fe1047d0645cbd26",
    "170b3a9108687b26da2d8901c6948a18",
    "2b5066bd4097ac2944ce6a9cf8fe5677",
    "5bfd4dd83989a8264de4b8e771f237fd",
    "d9cb35c898d3298ca904a63e10ee18d7",
    "d9cb35c898d3298ca904a63e10ee18d9",
    "73b4195d442f5e0ff82bbd27bc21c60c14acc215d4121fd19718a308785d273e",
]


def digests(path):
    sha, md5 = hashlib.sha256(), hashlib.md5()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            sha.update(block)
            md5.update(block)
    return sha.hexdigest(), md5.hexdigest()


def exes(folder):
    try:
        names = sorted(os.listdir(folder))
    except OSError:
        return []
    return [os.path.join(folder, n) for n in names
            if n.lower().endswith(".exe") and os.path.isfile(os.path.join(folder, n))]


def find(folder):
    """The game's .exe in folder, or None."""
    found = exes(folder)
    best, rank = None, len(KNOWN)
    for path in found:
        for d in digests(path):
            if d in KNOWN and KNOWN.index(d) < rank:
                best, rank = path, KNOWN.index(d)
    if best:
        return best
    sized = [p for p in found if os.path.getsize(p) == SIZE_10]
    if sized:
        return sized[0]
    return max(found, key=os.path.getsize, default=None)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    exe = find(sys.argv[1])
    if not exe:
        print(f"no .exe in {sys.argv[1]}", file=sys.stderr)
        sys.exit(1)
    print(exe)
