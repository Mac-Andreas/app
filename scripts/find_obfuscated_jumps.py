#!/usr/bin/env python3
"""Finds jumps in disguise in the game's code, for the manifest.

Some instructions in the 1.0 US exe's own code were replaced with a jmp to
a fragment near the start of .text that works out where to go from data (its
section's and the game's code bytes), puts it on the stack and returns to it:

    00403D7B  jmp 004020DA            ; in the game function
    004020DA  push eax / pushfd / mov eax, [0156071C] / push ecx /
              mov ecx, [00422761] / ror eax, cl / pop ecx /
              xchg [esp+4], eax / popfd / ret     ; = jmp <computed>

(one variant instead leaves the computed value on the stack and jmps on: a
push of it, then a jmp). Lifted as written, the jmp would leave the function
and the fragment's ret return from it. This runs each fragment on the exe's
data with a small x86 emulator and prints, for each jmp into one:

    obfjump <jmp va> <where it goes>                 (the ret kind)
    obfpush <jmp va> <value pushed> <where it goes>  (the push-and-jmp kind)

    scripts/find_obfuscated_jumps.py <your .exe>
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
secs = []
for i in range(nsec):
    o = pe + 24 + opt + 40 * i
    name = d[o:o + 8].rstrip(b'\0').decode()
    vs, va, rs, ra = struct.unpack_from('<IIII', d, o + 8)
    secs.append((name, base + va, vs, ra, rs))
text = next(s for s in secs if s[0] == '.text')
TEXT_LO, TEXT_HI = text[1], text[1] + text[2]


def u32(va):
    for _, sva, vs, ra, rs in secs:
        if sva <= va < sva + max(vs, rs):
            off = ra + va - sva
            return struct.unpack_from('<I', d, off)[0] if va - sva + 4 <= rs else 0
    raise KeyError(hex(va))


LINE = re.compile(r'^\s*([0-9a-f]+):\s+(\S+)\s*(.*)$')
REGS = ['eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi']
M32 = 0xFFFFFFFF


def disasm(start, n=64):
    out = subprocess.run(
        ['xcrun', 'objdump', '-d', '--no-show-raw-insn', '--start-address=%#x' % start,
         '--stop-address=%#x' % (start + n), exe],
        capture_output=True, text=True, check=True).stdout
    res = []
    for line in out.splitlines():
        m = LINE.match(line)
        if m:
            res.append((int(m.group(1), 16), m.group(2), m.group(3).split('#')[0].split('<')[0].strip()))
    return res


class Unknown(Exception):
    pass


def run(start):
    """Emulates the fragment at start: ('jump', target, ret va, moved, left)
    or ('push', value, target, moved, left), or None if it isn't one. moved:
    the game's own instructions moved there (they run first); left:
    values the fragment leaves on the stack under the target."""
    reg = {r: ('init', r) for r in REGS}
    stack = []
    cf = None
    moved = []

    def val(op):
        op = op.strip()
        if op.startswith('$'):
            return int(op[1:], 16) & M32
        if op.startswith('%'):
            r = op[1:]
            low = {'al': 'eax', 'cl': 'ecx', 'dl': 'edx', 'bl': 'ebx'}
            v = reg.get(low.get(r, r))
            if not isinstance(v, int):
                raise Unknown(op)
            return v & 0xFF if r in low else v
        if re.fullmatch(r'0x[0-9a-f]+', op):
            return u32(int(op, 16))
        raise Unknown(op)

    def setreg(op, v):
        if not op.startswith('%') or op[1:] not in REGS:
            raise Unknown(op)
        reg[op[1:]] = v & M32

    def stack_slot(op):
        m = re.fullmatch(r'(0x[0-9a-f]+)?\(%esp\)', op.strip())
        if not m:
            return None
        k = int(m.group(1), 16) // 4 if m.group(1) else 0
        return len(stack) - 1 - k

    def restored():
        return all(reg[r] == ('init', r) or reg[r] == ('moved', r) for r in REGS if r != 'esp')

    trick = False
    for va, mn, ops in disasm(start, 96):
        a = [x.strip() for x in ops.split(',')] if ops else []
        if not trick and mn not in ('pushl', 'pushfl'):
            if mn.startswith('j') or mn.startswith('call') or mn.startswith('ret') \
                    or '%esp' in ops or mn in ('pushal', 'popal', 'popl', 'popfl', 'leave'):
                return None
            if a and a[-1].startswith('%') and a[-1][1:] in REGS:
                reg[a[-1][1:]] = ('moved', a[-1][1:])
            moved.append(va)
            continue
        trick = True
        try:
            if mn == 'leal' and len(a) == 2 and a[0] == '(' + a[1] + ')':
                continue
            if mn == 'nop' or (mn == 'movl' and len(a) == 2 and a[0] == a[1]):
                continue
            if mn == 'pushl':
                if a[0].startswith('%'):
                    v = reg[a[0][1:]]
                    stack.append(('val', v) if isinstance(v, int) else ('sym', v))
                else:
                    stack.append(('val', val(a[0])))
                continue
            if mn == 'pushfl':
                stack.append(('flags', cf))
                continue
            if mn == 'popfl':
                if not stack or stack[-1][0] != 'flags':
                    return None
                cf = stack.pop()[1]
                continue
            if mn == 'popl':
                if not stack or not a[0].startswith('%'):
                    return None
                reg[a[0][1:]] = stack.pop()[1]
                continue
            if mn in ('clc', 'stc'):
                cf = int(mn == 'stc')
                continue
            if mn == 'movl' and len(a) == 2:
                setreg(a[1], val(a[0]))
                continue
            if mn in ('addl', 'subl', 'xorl', 'orl', 'andl', 'adcl', 'sbbl') and len(a) == 2:
                x, y = val(a[1]), val(a[0])
                if mn in ('adcl', 'sbbl') and cf is None:
                    return None
                if mn == 'addl':
                    r = x + y; cf = int(r > M32)
                elif mn == 'adcl':
                    r = x + y + cf; cf = int(r > M32)
                elif mn == 'subl':
                    r = x - y; cf = int(r < 0)
                elif mn == 'sbbl':
                    r = x - y - cf; cf = int(r < 0)
                elif mn == 'xorl':
                    r = x ^ y; cf = 0
                elif mn == 'orl':
                    r = x | y; cf = 0
                else:
                    r = x & y; cf = 0
                setreg(a[1], r)
                continue
            if mn in ('notl', 'negl'):
                x = val(a[0])
                setreg(a[0], ~x if mn == 'notl' else -x)
                continue
            if mn in ('rorl', 'roll'):
                n = (val(a[0]) if len(a) == 2 else 1) & 31
                x = val(a[-1])
                r = ((x >> n) | (x << (32 - n))) if mn == 'rorl' else ((x << n) | (x >> (32 - n)))
                setreg(a[-1], r)
                continue
            if mn == 'xchgl' and len(a) == 2:
                slot = stack_slot(a[1])
                if slot is None or slot < 0:
                    return None
                kind, old = stack[slot]
                stack[slot] = ('val', val(a[0]))
                reg[a[0][1:]] = old
                continue
            if mn == 'retl' and not a:
                if not stack or stack[-1][0] != 'val' or not restored():
                    return None
                t = stack.pop()[1]
                if any(k != 'val' for k, _ in stack):
                    return None
                return ('jump', t, va, moved, [v for _, v in stack])
            if mn == 'jmp' and a and re.fullmatch(r'0x[0-9a-f]+', a[0]):
                if not stack or any(k != 'val' for k, _ in stack) or not restored():
                    return None
                return ('push', stack[-1][1], int(a[0], 16), moved, [v for _, v in stack[:-1]])
        except (Unknown, KeyError):
            return None
        return None
    return None


frag_rets = set()
_, tva, _, tra, trs = text
blob = d[tra:tra + trs]
for m in re.finditer(rb'\x87[\x04\x0C\x14\x1C\x24\x2C\x34\x3C]\x24.{0,6}?[\xC3\xE9]|'
                     rb'\x87[\x44\x4C\x54\x5C\x64\x6C\x74\x7C]\x24\x04.{0,6}?[\xC3\xE9]', blob, re.S):
    frag_rets.add(tva + m.start())
out = []
for m in re.finditer(rb'\xE9', blob):
    va = tva + m.start()
    if m.start() + 5 > len(blob):
        continue
    t = (va + 5 + struct.unpack_from('<i', blob, m.start() + 1)[0]) & M32
    if not any(0 <= f - t < 48 for f in frag_rets):
        continue
    r = run(t)
    if not r:
        continue
    kind = r[0]
    dest = r[1] if kind == 'jump' else r[2]
    if not (TEXT_LO <= dest < TEXT_HI):
        continue
    if dest != va + 5:
        continue
    ins = disasm(va, 5)
    if not ins or ins[0][0] != va or ins[0][1] != 'jmp':
        continue
    out.append((va, t, r))
for va, t, r in sorted(out):
    kind, moved, left = r[0], r[3], r[4]
    if kind == 'jump' and not moved and not left:
        print('obfjump %08X %08X' % (va, r[1]))
    elif kind == 'push' and not moved and not left:
        print('obfpush %08X %08X %08X' % (va, r[1], r[2]))
    else:
        print('obfinline %08X' % va)
        if kind == 'jump':
            print('obfret %08X %08X' % (r[2], r[1]))
for v in sorted({r[1] for _, _, r in out if r[0] == 'push' and TEXT_LO <= r[1] < TEXT_HI}):
    print('entry %08X' % v)
print('# %d jumps into %d fragments' % (len(out), len({t for _, t, _ in out})), file=sys.stderr)
