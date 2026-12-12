#!/usr/bin/env python3
"""Functions only reached through a pointer the code stores, for the manifest.

RenderWare fills its tables of CPU-specific routines (the SSE versions) and
its plugin callbacks with `mov dword ptr [...], <function>`; Ghidra doesn't
take a constant stored to memory for a reference, so those functions are
never found, and the first call through the table lands outside lifted code.
This prints `entry` for every such constant in the game's code that isn't in
a function Ghidra found (constants inside one are labels, left alone).

    scripts/find_stored_functions.py <your .exe> symbols/functions.tsv
"""
import bisect
import re
import subprocess
import sys

exe, tsv = sys.argv[1], sys.argv[2]
TEXT_LO, TEXT_HI = 0x401000, 0x857000
JUNK_HI = 0x410000
fns = []
for line in open(tsv):
    if line.startswith('entry'):
        continue
    c = line.split('\t')
    fns.append((int(c[1], 16), int(c[2], 16)))
fns.sort()
starts = [f[0] for f in fns]


def in_function(v):
    i = bisect.bisect_right(starts, v) - 1
    return i >= 0 and fns[i][0] <= v <= fns[i][1]


out = subprocess.run(['xcrun', 'objdump', '-d', '--no-show-raw-insn',
                      '--start-address=%#x' % TEXT_LO, '--stop-address=%#x' % TEXT_HI, exe],
                     capture_output=True, text=True, check=True).stdout
pat = re.compile(r'^\s*[0-9a-f]+:\s+movl\s+\$0x([0-9a-f]+),\s*([^%].*)$')
found = set()
for line in out.splitlines():
    m = pat.match(line)
    if m:
        v = int(m.group(1), 16)
        if JUNK_HI <= v < TEXT_HI and not in_function(v):
            found.add(v)
for v in sorted(found):
    print('entry %08X' % v)
print('# %d functions only stored pointers reach' % len(found), file=sys.stderr)
