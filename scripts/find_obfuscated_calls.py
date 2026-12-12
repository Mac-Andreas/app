#!/usr/bin/env python3
"""Finds calls in disguise, for manifest/game.manifest (obfcall).

The game code restored into the exe's last section hides some calls:

    call $+5                  ; pushes the next address
    push eax                  ; room for the target...
    mov eax, [A] / xor eax, [B] / xchg [esp], eax   ; ...worked out from data
    add dword ptr [esp+4], K  ; the return address, moved past all this
    ret                       ; "returns" into the target

or `call $+5 / add [esp], K / jmp target`. Either is a call that returns to
the next address plus K. Lifted as written, the ret (or jmp) would end the
function there. This follows each `call $+5` through the disassembly, keeping
track of the return address it pushed, and prints the `obfcall <va> <resume>`
line for each disguised call: va is the ret or jmp, resume where the callee
returns to.

    scripts/find_obfuscated_calls.py <your .exe>
"""
import re
import struct
import subprocess
import sys

exe = sys.argv[1]
d = open(exe, 'rb').read()
pe = struct.unpack_from('<I', d, 0x3C)[0]
nsec = struct.unpack_from('<H', d, pe + 6)[0]
opt = struct.unpack_from('<H', d, pe + 20)[0]
base = struct.unpack_from('<I', d, pe + 24 + 28)[0]
hood = None
for i in range(nsec):
    o = pe + 24 + opt + 40 * i
    name = d[o:o + 8].rstrip(b'\0').decode()
    vs, va, rs, ra = struct.unpack_from('<IIII', d, o + 8)
    flags = struct.unpack_from('<I', d, o + 36)[0]
    if i == nsec - 1 and flags & 0x20:
        hood = (base + va, ra, rs)
if not hood:
    sys.exit('no code in the last section: not the 1.0 US exe')
sva, ra, rs = hood
blob = d[ra:ra + rs]

LINE = re.compile(r'^\s*([0-9a-f]+):\s+(\S+)\s*(.*)$')


def disasm(start, n=96):
    out = subprocess.run(
        ['xcrun', 'objdump', '-d', '--no-show-raw-insn', '--start-address=%#x' % start,
         '--stop-address=%#x' % (start + n), exe],
        capture_output=True, text=True, check=True).stdout
    insns = []
    for line in out.splitlines():
        m = LINE.match(line)
        if m:
            insns.append((int(m.group(1), 16), m.group(2), m.group(3).split('<')[0].strip()))
    return insns


def follow(site):
    """(kind, va, resume) for a disguised call at site, or None."""
    insns = disasm(site)
    if not insns or insns[0][1] != 'calll' or int(insns[0][2], 16) != site + 5:
        return None
    ra = site + 5
    slots = ['ra']
    for va, mn, ops in insns[1:20]:
        if mn in ('pushl', 'pushfl'):
            slots.append('x')
        elif mn in ('popl', 'popfl'):
            if slots.pop() == 'ra':
                return None
        elif mn in ('addl', 'subl') and re.fullmatch(r'\$0x[0-9a-f]+, (0x[0-9a-f]+)?\(%esp\)', ops):
            k = int(ops.split(',')[0][1:], 16)
            off = ops.split(',')[1].strip().split('(')[0]
            idx = len(slots) - 1 - (int(off, 16) // 4 if off else 0)
            if 0 <= idx < len(slots) and slots[idx] == 'ra':
                ra = (ra + k if mn == 'addl' else ra - k) & 0xFFFFFFFF
        elif '%esp' in ops.split(',')[-1] and not ops.endswith('(%esp)'):
            return None
        elif mn == 'retl':
            if len(slots) >= 2 and slots[-2] == 'ra':
                return ('ret', va, ra)
            return None
        elif mn == 'jmp':
            if slots[-1] == 'ra' and ops.startswith('0x'):
                return ('jmp', va, ra)
            return None
        elif mn.startswith('j') or mn.startswith('call') or mn.startswith('ret'):
            return None
    return None


found = []
i = blob.find(b'\xE8\x00\x00\x00\x00')
while i >= 0:
    r = follow(sva + i)
    if r:
        found.append(r)
    i = blob.find(b'\xE8\x00\x00\x00\x00', i + 1)
for kind, va, resume in found:
    print('obfcall %08X %08X' % (va, resume))
print('# %d disguised calls (%d ret, %d jmp)' % (
    len(found), sum(k == 'ret' for k, _, _ in found), sum(k == 'jmp' for k, _, _ in found)),
    file=sys.stderr)
