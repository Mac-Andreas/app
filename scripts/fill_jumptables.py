#!/usr/bin/env python3
"""Fill in the switch tables Ghidra left empty in symbols/jumptables.tsv,
and drop the ones that aren't switches.

`jmp dword [disp32]` (no index) jumps through a pointer, which Ghidra lists
as a "table" with the one target the pointer holds in the exe. RenderWare's
CPU-specific routines are such pointers that it changes at start-up (to the
SSE versions): lifted as a one-case switch, any other value stops the game.
Those rows are removed, so the lifter dispatches on the pointer.

Ghidra gives up on some `jmp [reg*4 + table]` switches ("too many branches",
or a range check in a neighbouring block); the lifter then can't follow them
and the game stops at the first case it takes. For each such jump in code we
lift, read the table from the exe: entries while they are code addresses near
the jump (within 64 KB) and the table hasn't run into a known function.

Ghidra also cuts some short: the table of the save's blocks (the jump at
005D14A3, 28 cases) came with its first case alone, so the game stopped at
the second block of every save made. A table it gave targets for is read
the same way, more strictly (each entry the start of an instruction Ghidra
listed, the table ending where another switch's begins or code does), and
the cases it left out are added.

  python3 -I scripts/fill_jumptables.py <your .exe> <symbols dir> <lo:hi>...
"""
import struct
import sys


def main():
    exe, symdir, ranges = sys.argv[1], sys.argv[2], sys.argv[3:]
    code = [tuple(int(x, 16) for x in r.split(':')) for r in ranges]
    d = open(exe, 'rb').read()
    pe = struct.unpack_from('<I', d, 0x3C)[0]
    osz = struct.unpack_from('<H', d, pe + 20)[0]
    nsec = struct.unpack_from('<H', d, pe + 6)[0]
    base = struct.unpack_from('<I', d, pe + 24 + 28)[0]
    secs = [struct.unpack_from('<8sIIII', d, pe + 24 + osz + i * 40) for i in range(nsec)]

    def off(va):
        r = va - base
        for _, vs, v, rs, ro in secs:
            if v <= r < v + rs:
                return r - v + ro
        return None

    def in_code(va):
        return any(lo <= va < hi for lo, hi in code)

    entries = set()
    for line in open(f'{symdir}/functions.tsv'):
        c = line.rstrip('\n').split('\t')
        if c and c[0] != 'entry':
            entries.add(int(c[0], 16))

    try:
        starts = {int(l, 16) for l in open(f'{symdir}/instructions.txt') if l.strip()}
    except OSError:
        starts = set()

    path = f'{symdir}/jumptables.tsv'
    lines = open(path).read().split('\n')
    filled = dropped = widened = 0

    def table_of(jmp):
        o = off(jmp)
        if o is None or not in_code(jmp):
            return None
        b = d[o:o + 7]
        if len(b) < 7 or b[0] != 0xFF or b[1] != 0x24 or (b[2] & 0xC7) != 0x85:
            return None
        return struct.unpack_from('<I', b, 3)[0]

    tables = set()
    for line in lines:
        c = line.split('\t')
        if len(c) >= 2 and c[0] != 'jmp':
            t = table_of(int(c[0], 16))
            if t is not None:
                tables.add(t)
    keep = [True] * len(lines)
    for i, line in enumerate(lines):
        c = line.split('\t')
        if len(c) < 2 or c[0] == 'jmp':
            continue
        o = off(int(c[0], 16))
        if o is not None and d[o] == 0xFF and d[o + 1] == 0x25:
            keep[i] = False
            dropped += 1
            continue
        if c[1]:
            jmp = int(c[0], 16)
            table = table_of(jmp)
            if table is None or not starts:
                continue
            have = [int(x, 16) for x in c[1].split(',')]
            more = []
            for k in range(512):
                ta = table + 4 * k
                if k and (ta in entries or ta in tables or ta in starts):
                    break
                to = off(ta)
                if to is None:
                    break
                t = struct.unpack_from('<I', d, to)[0]
                if not in_code(t) or abs(t - jmp) >= 0x10000 or t not in starts:
                    break
                if t not in have and t not in more:
                    more.append(t)
            if more:
                lines[i] = '%s\t%s' % (c[0], ','.join('%08X' % t for t in have + more))
                widened += 1
            continue
        jmp = int(c[0], 16)
        o = off(jmp)
        if not in_code(jmp) or o is None:
            continue
        b = d[o:o + 7]
        if len(b) < 7 or b[0] != 0xFF or b[1] != 0x24 or (b[2] & 0xC7) != 0x85:
            continue
        table = struct.unpack_from('<I', b, 3)[0]
        targets = []
        for k in range(512):
            ta = table + 4 * k
            if k and ta in entries:
                break
            to = off(ta)
            if to is None:
                break
            t = struct.unpack_from('<I', d, to)[0]
            if not in_code(t) or abs(t - jmp) >= 0x10000:
                break
            targets.append(t)
        targets = list(dict.fromkeys(targets))
        if len(targets) >= 2:
            lines[i] = '%s\t%s' % (c[0], ','.join('%08X' % t for t in targets))
            filled += 1
    open(path, 'w').write('\n'.join(l for l, k in zip(lines, keep) if k))
    print(f'switch tables filled in: {filled}, cut short and completed: {widened}; pointer jumps (not switches) dropped: {dropped}')


if __name__ == '__main__':
    main()
