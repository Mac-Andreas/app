#!/usr/bin/env python3
"""Files' times kept across a rewrite that leaves them as they were.

    scripts/keep-times.py save <dir> <list> <file>...   each file's hash and time
    scripts/keep-times.py restore <dir> <list>          the time back where the
                                                        content is the same

scripts/build.sh updates this project's changes to SwARc by setting its files
back and applying them again: a file that comes out the same would still be
new by its time, and ninja would compile everything that includes it (every
translated file includes SwARc's runtime headers: an hour, not minutes).
"""
import hashlib
import os
import sys


def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def main():
    if len(sys.argv) < 4 or sys.argv[1] not in ("save", "restore"):
        print(__doc__, file=sys.stderr)
        return 2
    mode, root, listing = sys.argv[1:4]
    if mode == "save":
        with open(listing, "w", encoding="utf-8") as out:
            for rel in sys.argv[4:]:
                p = os.path.join(root, rel)
                if os.path.isfile(p):
                    st = os.stat(p)
                    out.write(f"{rel}\t{digest(p)}\t{st.st_atime_ns}\t{st.st_mtime_ns}\n")
        return 0
    kept = 0
    for line in open(listing, encoding="utf-8"):
        rel, sha, atime, mtime = line.rstrip("\n").split("\t")
        p = os.path.join(root, rel)
        if os.path.isfile(p) and digest(p) == sha:
            os.utime(p, ns=(int(atime), int(mtime)))
            kept += 1
    print(f"keep-times: {kept} unchanged files keep their times")
    return 0


if __name__ == "__main__":
    sys.exit(main())
