#!/usr/bin/env python3
"""A plugin's code the lifter wouldn't find, for it (scripts/lift.sh: the
plugin's own --manifest):
  - a "text <lo> <hi>" line for each executable section other than .text
    (ModelVariations' .asm, its hand-written hook stubs, which the game jumps
    into once ModelVariations hooks it);
  - an "entry" for each function of its own that Ghidra (SYMBOLS/functions.tsv)
    didn't find, whose address its code hands on: an operand of its code
    (a push or mov of it) that is in its code, outside every function Ghidra
    found, where a function starts (aligned to 16, or after padding or a
    ret) and that reads as code. Hook stubs written in assembly, whose
    address the plugin writes into the game (VehFuncs' 10012A50, put in the
    jump table the game's switch at 006AB36D reads);
  - an "entry" for each address its data holds (its relocations outside its
    code) that is in its code where none of Ghidra's functions starts, and
    reads as code: places reached through a table (the C runtime's x87 maths
    helpers jump through one by the operand's class: Izzy's Lively Vehicle
    Physics' 1006B0D0), catch handlers, callbacks.

    scripts/asi-text.py PLUGIN OUT_MANIFEST [SYMBOLS]
"""
import bisect
import os
import re
import struct
import subprocess
import sys

OBJDUMP = ['/usr/bin/objdump', '/opt/homebrew/opt/llvm/bin/llvm-objdump']


def main(plugin, out, symbols=None):
    d = open(plugin, 'rb').read()
    pe = struct.unpack_from('<I', d, 0x3C)[0]
    n = struct.unpack_from('<H', d, pe + 6)[0]
    opt = struct.unpack_from('<H', d, pe + 20)[0]
    base = struct.unpack_from('<I', d, pe + 24 + 28)[0]
    lines = [f'# {plugin.rsplit("/", 1)[-1]}: its code the lifter would not find (scripts/asi-text.py)']
    code = []
    sections = []
    for i in range(n):
        s = pe + 24 + opt + 40 * i
        name = d[s:s + 8].rstrip(b'\0').decode('latin1')
        vsize, va, rsize, raw = struct.unpack_from('<IIII', d, s + 8)
        flags = struct.unpack_from('<I', d, s + 36)[0]
        sections.append((base + va, base + va + min(vsize, rsize), raw))
        if flags & 0x20000000 and vsize:
            code.append((base + va, base + va + min(vsize, rsize), raw))
            if name != '.text':
                lines.append(f'text {base + va:08X} {base + va + vsize:08X}')
    ftsv = os.path.join(symbols, 'functions.tsv') if symbols else None
    tool = next((t for t in OBJDUMP if os.access(t, os.X_OK)), None)
    if ftsv and os.path.exists(ftsv) and tool:
        ranges = []
        for line in open(ftsv):
            parts = line.split('\t')
            try:
                ranges.append((int(parts[1], 16), int(parts[2], 16)))
            except (ValueError, IndexError):
                pass
        ranges.sort()
        los = [lo for lo, _ in ranges]

        def byte(v):
            for lo, hi, raw in code:
                if lo <= v < hi:
                    return d[raw + v - lo]
            return None

        def in_function(v):
            k = bisect.bisect_right(los, v)
            return any(ranges[j][0] <= v <= ranges[j][1] for j in range(max(0, k - 8), k))

        dis = subprocess.run([tool, '-d', '--no-show-raw-insn', plugin], capture_output=True, text=True).stdout
        found = set()

        def reads_as_code(v):
            r = subprocess.run([tool, '-d', '--no-show-raw-insn', f'--start-address={v:#x}', f'--stop-address={v + 16:#x}',
                                plugin], capture_output=True, text=True).stdout
            insns = [ln for ln in r.splitlines() if re.match(r'\s*[0-9a-f]+:', ln)]
            return bool(insns) and int(insns[0].split(':')[0], 16) == v and not any(
                '<unknown>' in ln or '(bad)' in ln or 'int3' in ln for ln in insns[:3])

        for v in {int(m, 16) for m in re.findall(r'\$0x([0-9a-f]{8})\b', dis)}:
            if byte(v) is None or in_function(v):
                continue
            if v % 16 and byte(v - 1) not in (0xCC, 0x90, 0xC3):
                continue
            if reads_as_code(v):
                found.add(v)
        starts = set(los)
        for loc in relocations(d, pe, base):
            if any(lo <= loc < hi for lo, hi, _ in code):
                continue
            sec = next(((lo, raw) for lo, hi, raw in sections if lo <= loc and loc + 4 <= hi), None)
            if not sec:
                continue
            v = struct.unpack_from('<I', d, sec[1] + loc - sec[0])[0]
            if byte(v) is None or v in starts or v in found:
                continue
            if reads_as_code(v):
                found.add(v)
        lines += [f'entry {v:08X}' for v in sorted(found)]
    resumes = set()
    for lo, hi, raw in code:
        blob = d[raw:raw + hi - lo]
        for m in re.finditer(re.escape(bytes.fromhex('8b45088b5d0c8b6dfc8b63fcffe0')), blob):
            resumes.add((lo + m.start() + 12, '_JumpToContinuation'))
        for m in re.finditer(rb'\x8b\xea\x8b\xf1\x8b\xc1\x6a\x01\xe8....\x33\xc0\x33\xdb\x33\xc9\x33\xd2\x33\xff\xff\xe6', blob, re.S):
            resumes.add((lo + m.end() - 2, '_EH4_TransferToHandler'))
    if ftsv and os.path.exists(ftsv):
        def code_byte(v):
            for lo, hi, raw in code:
                if lo <= v < hi:
                    return d[raw + v - lo]
            return None
        for line in open(ftsv):
            c = line.rstrip('\n').split('\t')
            if len(c) < 8 or not re.search(r'JumpToContinuation|EH[34]_TransferToHandler|_except_handler[34]_TransferToHandler', c[7]):
                continue
            try:
                lo, hi = int(c[0], 16), int(c[2], 16)
            except ValueError:
                continue
            for v in range(lo, hi):
                if code_byte(v) == 0xFF and (code_byte(v + 1) or 0) & 0xF8 == 0xE0:
                    resumes.add((v, c[7]))
    done = set()
    for v, name in sorted(resumes):
        if v not in done:
            done.add(v)
            lines += [f'# {name}', f'resume {v:08X}']
    open(out, 'w').write('\n'.join(lines) + '\n')


def relocations(d, pe, base):
    """The addresses of the 32-bit values the loader relocates (the base
    relocation table: data directory 5; IMAGE_REL_BASED_HIGHLOW)."""
    rva, size = struct.unpack_from('<II', d, pe + 24 + 96 + 5 * 8)
    if not rva or not size:
        return []
    n = struct.unpack_from('<H', d, pe + 6)[0]
    opt = struct.unpack_from('<H', d, pe + 20)[0]
    off = None
    for i in range(n):
        s = pe + 24 + opt + 40 * i
        vsize, va, rsize, raw = struct.unpack_from('<IIII', d, s + 8)
        if va <= rva < va + max(vsize, rsize):
            off = raw + rva - va
    if off is None:
        return []
    out, end = [], off + size
    while off + 8 <= end:
        page, block = struct.unpack_from('<II', d, off)
        if block < 8:
            break
        for k in range(8, block, 2):
            e = struct.unpack_from('<H', d, off + k)[0]
            if e >> 12 == 3:
                out.append(base + page + (e & 0xFFF))
        off += block
    return out


if __name__ == '__main__':
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    main(*sys.argv[1:])
