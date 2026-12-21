#!/usr/bin/env python3
"""Fills in the jump tables Ghidra found but couldn't size, in a plugin's
symbols (scripts/lift.sh, after Ghidra's export).

    scripts/jumptables-fill.py PLUGIN.asi SYMBOLS_DIR

A switch compiled without a bounds check before its jump (clang does that
when the switch covers every case: `jmp [table + eax*4]` straight after
`mov eax, [arg]`) leaves Ghidra no size for its table: jumptables.tsv has
the jump with no targets, nothing past it is lifted, and the game stops at
the first case run ("indirect branch to unlifted address"). Here each such
jump of the `jmp dword ptr [disp32 + reg*4]` form gets its table read from
the plugin itself: entries one after another, while each is an address in
the function's own code (from its start, up to the table when the table
sits after it in the same section, as clang lays them out); the first that
isn't ends it (the next function's int3 padding, another table's bytes).
Jumps of other forms (a register, an import) are left as they are.
Idempotent: a jump that has targets is never changed.
"""
import os
import struct
import sys


def sections(pe):
    """The image base and its sections: (start, end, file offset, raw size, executable)."""
    off = struct.unpack_from('<I', pe, 60)[0]
    count = struct.unpack_from('<H', pe, off + 6)[0]
    opt = struct.unpack_from('<H', pe, off + 20)[0]
    base = struct.unpack_from('<I', pe, off + 24 + 28)[0]
    out = []
    for i in range(count):
        s = off + 24 + opt + 40 * i
        vsize, va, rawsize, raw = struct.unpack_from('<IIII', pe, s + 8)
        flags = struct.unpack_from('<I', pe, s + 36)[0]
        out.append((base + va, base + va + max(vsize, rawsize), raw, rawsize, bool(flags & 0x20000000)))
    return base, out


def section_of(secs, va):
    return next((s for s in secs if s[0] <= va < s[1]), None)


def read32(pe, secs, va):
    s = section_of(secs, va)
    if not s or va + 4 > s[0] + s[3]:
        return None
    return struct.unpack_from('<I', pe, s[2] + va - s[0])[0]


def table_of(pe, secs, va):
    """The table address of a `jmp dword ptr [disp32 + reg*4]` at va, else None."""
    s = section_of(secs, va)
    if not s:
        return None
    at = s[2] + va - s[0]
    b = pe[at:at + 7]
    if len(b) == 7 and b[0] == 0xFF and b[1] == 0x24 and (b[2] & 0xC7) == 0x85 and (b[2] >> 3) & 7 != 4:
        return struct.unpack_from('<I', b, 3)[0]
    return None


def main(plugin, symdir):
    pe = open(plugin, 'rb').read()
    _, secs = sections(pe)
    path = os.path.join(symdir, 'jumptables.tsv')
    if not os.path.isfile(path):
        return
    lines = open(path).read().splitlines()
    funcs = []
    fpath = os.path.join(symdir, 'functions.tsv')
    if os.path.isfile(fpath):
        for line in open(fpath).read().splitlines()[1:]:
            p = line.split('\t')
            try:
                funcs.append((int(p[1], 16), int(p[2], 16)))
            except (IndexError, ValueError):
                pass
    filled = 0
    out = [lines[0]] if lines else ['jmp\ttargets']
    for line in lines[1:]:
        p = line.split('\t')
        if len(p) < 2 or p[1].strip():
            out.append(line)
            continue
        try:
            jmp = int(p[0], 16)
        except ValueError:
            out.append(line)
            continue
        table = table_of(pe, secs, jmp)
        code = section_of(secs, jmp)
        if table is None or not code or not code[4]:
            out.append(line)
            continue
        start = max((lo for lo, hi in funcs if lo <= jmp <= hi), default=jmp - 0x1000)
        same = section_of(secs, table) == code and table > jmp
        limit = table if same else start + 0x20000
        targets = []
        for i in range(1024):
            v = read32(pe, secs, table + 4 * i)
            if v is None or not (start <= v < limit) or not (code[0] <= v < code[1]):
                break
            targets.append(v)
        if targets:
            seen = []
            for v in targets:
                if v not in seen:
                    seen.append(v)
            out.append(f'{p[0]}\t' + ','.join(f'{v:08X}' for v in seen))
            filled += 1
        else:
            out.append(line)
    if filled:
        with open(path + '.tmp', 'w') as f:
            f.write('\n'.join(out) + '\n')
        os.replace(path + '.tmp', path)
        print(f'{os.path.basename(plugin)}: {filled} jump tables filled in')


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
