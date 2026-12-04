#!/usr/bin/env python3
"""The .exe to lift, with manifest/exe-patch.manifest's bytes changed (scripts/lift.sh).

    scripts/exe-patch.py <exe> <patch list> <out exe> <flags header>

Copies <exe> to <out exe> and, for each line of the list ("<va> <bytes
there> <bytes instead>"), changes the bytes at that address when they are
the ones expected. A patch whose bytes aren't (a plugin changed them first)
is left out, and so are the rest of its group: a group is the lines between
blank lines (comments inside it don't part it), named by its "name <Name>"
line. <flags header> gets a constant for each, the code's to test (k<Name>:
all of the group applied), written only when it changes (no needless
rebuilds).
"""
import struct
import sys


def sections(data):
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    count = struct.unpack_from("<H", data, pe + 6)[0]
    optional = struct.unpack_from("<H", data, pe + 20)[0]
    base = struct.unpack_from("<I", data, pe + 24 + 28)[0]
    at = pe + 24 + optional
    out = []
    for i in range(count):
        _, vsize, va, rsize, raw = struct.unpack_from("<8sIIII", data, at + 40 * i)
        out.append((base + va, max(vsize, rsize), raw, rsize))
    return out


def file_offset(secs, va):
    for start, size, raw, rsize in secs:
        if start <= va < start + size and va - start < rsize:
            return raw + (va - start)
    return None


def main():
    if len(sys.argv) != 5:
        print(__doc__, file=sys.stderr)
        return 2
    exe, listing, out, header = sys.argv[1:]
    data = bytearray(open(exe, "rb").read())
    secs = sections(data)
    groups = []
    names = []
    fresh = True
    for line in open(listing, encoding="utf-8"):
        line = line.strip()
        if not line:
            fresh = True
            continue
        if line.startswith("#"):
            continue
        if fresh:
            groups.append([])
            names.append(f"ExePatch{len(groups)}")
            fresh = False
        if line.startswith("name "):
            names[-1] = line.split()[1]
            continue
        va, old, new = line.split()[:3]
        groups[-1].append((int(va, 16), bytes.fromhex(old), bytes.fromhex(new)))
    applied = []
    for n, group in enumerate(groups, 1):
        ok = all((o := file_offset(secs, va)) is not None and data[o:o + len(old)] == old and len(old) == len(new)
                 for va, old, new in group)
        if ok:
            for va, old, new in group:
                o = file_offset(secs, va)
                data[o:o + len(new)] = new
        else:
            print(f"exe-patch: {names[n - 1]} left out (its bytes are not the ones expected)", file=sys.stderr)
        applied.append(ok)
    open(out, "wb").write(data)
    text = "// The .exe's patches lifted (scripts/exe-patch.py, manifest/exe-patch.manifest).\n#pragma once\n"
    text += "".join(f"constexpr bool k{name} = {'true' if ok else 'false'};\n" for name, ok in zip(names, applied))
    try:
        same = open(header, encoding="utf-8").read() == text
    except OSError:
        same = False
    if not same:
        open(header, "w", encoding="utf-8").write(text)
    print(f"exe-patch: {sum(len(g) for g, ok in zip(groups, applied) if ok)} of {sum(len(g) for g in groups)} changes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
