#!/usr/bin/env python3
"""ASI plugins (SilentPatch, GInput, FramerateVigilante...) for the lifted
game: what the lifter needs to lift the game as they change it.

    scripts/asi.py prepare EXE PATCHES INSTRUCTIONS MANIFEST OUT_DIR ASI:BASE...

The plugins are lifted as DLLs, each at its own base. On Windows they
change the game's code in memory when they load (and later: SilentPatch at
WinMain's start); the lifted game is code already, so those changes are
learnt by running it (src/asi.cpp writes PATCHES: the bytes of the game's
code that differ after they loaded) and lifted in:
- OUT_DIR/game.exe: EXE with the patches applied (the lifter reads it;
  the game still maps the original, which the plugins patch again);
- OUT_DIR/game.manifest: MANIFEST plus an entry at each place in the
  game's code the plugins' code goes back to (their hooks jump back into
  the middle of the game's functions): values in their images that are the
  start of one of the game's instructions (INSTRUCTIONS, Ghidra's list),
  and their direct jumps and calls into the game, and the patches' own.

    scripts/asi.py id ASI...

prints the set's identity (names and contents), which PATCHES must carry.
"""
import hashlib
import bisect
import os
import re
import struct
import subprocess
import sys

CODE = ((0x00401000, 0x00857000), (0x01556000, 0x01577000))


def in_code(v):
    return any(lo <= v < hi for lo, hi in CODE)


def set_id(asis):
    h = hashlib.sha256()
    for path in sorted(asis, key=lambda p: os.path.basename(p).lower()):
        h.update(os.path.basename(path).lower().encode() + b'\0')
        h.update(open(path, 'rb').read())
    return h.hexdigest()[:16]


def pe_sections(data):
    pe = struct.unpack_from('<I', data, 0x3C)[0]
    n = struct.unpack_from('<H', data, pe + 6)[0]
    opt = struct.unpack_from('<H', data, pe + 20)[0]
    base = struct.unpack_from('<I', data, pe + 24 + 28)[0]
    out = []
    for i in range(n):
        o = pe + 24 + opt + i * 40
        name = data[o:o + 8].rstrip(b'\0').decode('latin1')
        vsize, va, rsize, raw, = struct.unpack_from('<IIII', data, o + 8)
        flags = struct.unpack_from('<I', data, o + 36)[0]
        out.append((name, va, vsize, raw, rsize, flags))
    return base, out


def file_offset(sections, rva):
    for _, va, vsize, raw, rsize, _ in sections:
        if va <= rva < va + max(vsize, rsize):
            return raw + rva - va if rva - va < rsize else None
    return None


def read_patches(path, late=None):
    """(set id, [(va, bytes)]) from src/asi.cpp's file; the runs marked
    "late" (made once the game runs) go to `late` instead when given."""
    ident, runs = None, []
    for line in open(path):
        line = line.strip()
        if line.startswith('# asi '):
            ident = line.split()[2].rstrip(':')
        if not line or line.startswith('#'):
            continue
        f = line.split()
        run = (int(f[0], 16), bytes.fromhex(f[1]))
        (late if late is not None and f[2:] == ['late'] else runs).append(run)
    return ident, runs


def live_site(exe, pref, secs, va, b, instructions):
    """Where a run made once the game runs can be live code instead (the
    lifter's manifest "live"): a call's 32-bit target (the run within the 4
    bytes after an E8 that is one of the game's instructions), or a jmp
    written over an instruction start (a function taken over). None if
    neither: built in as the menu's runs are."""
    def at(a):
        off = file_offset(secs, a - pref)
        return exe[off] if off is not None and off < len(exe) else None
    for start in range(va - 1, va - 5, -1):
        if at(start) == 0xE8 and start in instructions and va + len(b) <= start + 5:
            return start
    if b[:1] == b'\xE9' and len(b) <= 5 and va in instructions:
        return va
    return None


def gap_function(exe, pref, secs, v, instructions, undiscovered=True):
    """Whether v starts a function Ghidra didn't find (one only a pointer
    reaches, as in a table the plugins hook): right after a ret or a jmp,
    or after padding (nop or int3) that follows one, as the compiler lays
    them out. SilentPatch keeps 0070CFD0 so (aligned, after padding) and
    jumps there through it; CLEO's NewOpcodes calls 004041E0 (straight
    after a ret 10h). The ret or jmp must be one of the game's instructions
    (Ghidra's): a C3 byte inside another instruction or in data is not, and
    an entry after it would split a function where it has no instruction.
    Or, for a function after one Ghidra missed too (004041E0 after
    004041C0, small constructors the game inlines everywhere): a ret or jmp
    in code Ghidra has nothing of (none of its instructions starts in the 15
    bytes before it, so it can't be inside one, nor in the 16 from v, where
    v's own would be), before an address aligned as the compiler aligns
    functions. Only for values in a plugin's code (undiscovered): its data
    has tables of the game's addresses (plugin-sdk's), inside functions too,
    and those made entries that split functions (the crash drawing an
    entity at CCCCCCCC)."""
    def at(a):
        off = file_offset(secs, a - pref)
        return exe[off] if off is not None and off < len(exe) else None
    if at(v) in (0xCC, 0x90, 0x00, None):
        return False
    p, n = v - 1, 0
    while at(p) in (0x90, 0xCC) and n < 15:
        p, n = p - 1, n + 1
    if n > 0 and v % 16:
        return False

    def known(q):
        if q in instructions:
            return True
        if v % 16 or not undiscovered:
            return False
        starts = _sorted_starts(instructions)
        i = bisect.bisect_right(starts, q)
        before = starts[i - 1] if i else None
        after = starts[i] if i < len(starts) else None
        return (before is None or q - before >= 16) and (after is None or after >= v + 16)
    return ((at(p) == 0xC3 and known(p)) or (at(p - 2) == 0xC2 and known(p - 2)) or
            (at(p - 4) == 0xE9 and known(p - 4)) or (at(p - 1) == 0xEB and known(p - 1)))


_starts_cache = {}


def _sorted_starts(instructions):
    key = id(instructions)
    if key not in _starts_cache:
        _starts_cache[key] = sorted(instructions)
    return _starts_cache[key]


CLEO_CALLS = (0x0AA5, 0x0AA6, 0x0AA7, 0x0AA8)
CLEO_SCRIPTS = ('.cs', '.csa', '.csi', '.cs3', '.cs4', '.cs5', '.cm')


def cleo_scripts(folder):
    out = []
    for root, _, names in os.walk(folder):
        out += [os.path.join(root, n) for n in sorted(names) if n.lower().endswith(CLEO_SCRIPTS)]
    return sorted(out)


def cleo_calls(paths):
    """The game's addresses CLEO scripts call, where the script names them
    as a number (an opcode of CLEO_CALLS, then its first argument: type 01,
    a 32-bit number). An address a script works out as it runs isn't seen."""
    found = set()
    for p in paths:
        d = open(p, 'rb').read()
        for i in range(len(d) - 6):
            if (d[i] | (d[i + 1] << 8)) & 0x7FFF in CLEO_CALLS and d[i + 2] == 0x01:
                v = struct.unpack_from('<I', d, i + 3)[0]
                if in_code(v):
                    found.add(v)
    return found


OBJDUMP = ('/opt/homebrew/opt/llvm@22/bin/llvm-objdump', '/opt/homebrew/opt/llvm/bin/llvm-objdump',
           '/usr/local/opt/llvm/bin/llvm-objdump')
OPERAND_HEX = re.compile(r'0x([0-9a-f]+)')


def code_values(path):
    """The numbers a plugin's code names: its instructions' operands
    (immediates, absolute memory addresses, branch targets), from a
    disassembly (llvm-objdump, Homebrew's llvm). None without one: every
    byte offset is read then (numbers inside instructions' bytes look like
    the game's addresses by chance, as its data's do)."""
    tool = next((t for t in OBJDUMP if os.access(t, os.X_OK)), None)
    if not tool:
        return None
    r = subprocess.run([tool, '-d', '--no-show-raw-insn', '--x86-asm-syntax=intel', path],
                       capture_output=True, text=True)
    if r.returncode != 0:
        return None
    vals = set()
    for line in r.stdout.splitlines():
        colon = line.find(':')
        if colon < 0:
            continue
        ops = line[colon + 1:].split('<', 1)[0]
        for h in OPERAND_HEX.findall(ops):
            vals.add(int(h, 16) & 0xFFFFFFFF)
    return vals


def entries(instructions, asis, runs, exe=None, functions=()):
    """The game's instruction starts the plugins' code may go to (and the
    functions Ghidra missed that they name: gap_function). A value in a
    plugin's data (not its code) counts only as a function's start (Ghidra's
    `functions`, or one it missed) or near a change the plugins make (where
    a hook returns): plugin-sdk's tables of the game's addresses, and text
    and numbers that happen to look like them, named places inside
    functions, and each entry there split a function (CWorldScan::ScanWorld
    at 0072D110, from SA.GameEntities.cleo: an entity drawn from the stack,
    CCCCCCCC)."""
    found = set()
    epref, esecs = pe_sections(exe) if exe else (0, [])
    starts = sorted(va for va, _ in runs)
    ends = {va: va + len(b) for va, b in runs}

    def near_patch(v):
        i = bisect.bisect_right(starts, v + 16)
        return any(starts[j] - 16 <= v <= ends[starts[j]] + 32 for j in range(max(0, i - 4), i))
    for path, base in asis:
        data = open(path, 'rb').read()
        pref, secs = pe_sections(data)
        named = code_values(path)
        for name, va, vsize, raw, rsize, flags in secs:
            chunk = data[raw:raw + rsize]
            code = bool(flags & 0x20000000)
            if code and named is not None:
                values = sorted(v for v in named if in_code(v))
            else:
                step = 1 if code else 4
                values = [struct.unpack_from('<I', chunk, i)[0] for i in range(0, len(chunk) - 3, step)]
            for v in values:
                if not in_code(v):
                    continue
                if code:
                    ok = v in instructions or (exe and gap_function(exe, epref, esecs, v, instructions))
                else:
                    ok = (v in functions or (v in instructions and near_patch(v)) or
                          (exe and gap_function(exe, epref, esecs, v, instructions, undiscovered=False)))
                if ok:
                    found.add(v)
            if flags & 0x20000000:
                at = base + va
                for i in range(len(chunk) - 4):
                    if chunk[i] in (0xE8, 0xE9):
                        t = (at + i + 5 + struct.unpack_from('<i', chunk, i + 1)[0]) & 0xFFFFFFFF
                        if in_code(t) and t in instructions:
                            found.add(t)
    for va, b in runs:
        for i in range(len(b) - 4):
            if b[i] in (0xE8, 0xE9):
                t = (va + i + 5 + struct.unpack_from('<i', b, i + 1)[0]) & 0xFFFFFFFF
                if in_code(t) and t in instructions:
                    found.add(t)
        end = va + len(b)
        if end in instructions:
            found.add(end)
    return {v for v in found if not any(va <= v < va + len(b) for va, b in runs)}


def prepare(exe, patches, instr_path, manifest, out, asi_args):
    asis = []
    for a in asi_args:
        path, base = a.rsplit(':', 1)
        asis.append((path, int(base, 16)))
    want = set_id([p for p, _ in asis])
    late = []
    ident, runs = read_patches(patches, late) if os.path.exists(patches) else (None, [])
    if ident != want:
        print(f'asi: {patches} is for another set of plugins ({ident}, these are {want}): entries only')
        runs, late = [], []
    original = open(exe, 'rb').read()
    data = bytearray(original)
    pref, secs = pe_sections(data)
    instructions = set()
    for line in open(instr_path):
        instructions.add(int(line, 16))
    live = set()
    for va, b in late:
        site = live_site(original, pref, secs, va, b, instructions)
        if site is None:
            print(f'asi: {va:08X}: a change made once the game runs, built in (not a call or jmp)')
            runs.append((va, b))
        else:
            live.add(site)
    for va, b in runs:
        off = file_offset(secs, va - pref)
        if off is None:
            sys.exit(f'asi: {va:08X} is not in the exe\'s file')
        data[off:off + len(b)] = b
    os.makedirs(out, exist_ok=True)
    open(os.path.join(out, 'game.exe'), 'wb').write(data)
    functions = set()
    ftsv = os.path.join(os.path.dirname(instr_path), 'functions.tsv')
    if os.path.exists(ftsv):
        for line in open(ftsv):
            head = line.split('\t', 1)[0]
            if len(head) == 8:
                try:
                    functions.add(int(head, 16))
                except ValueError:
                    pass
    found = entries(instructions, asis, runs + late, original, functions)
    unusable = set()
    cleo_dir = os.environ.get('MACANDREAS_CLEO_DIR', '')
    if cleo_dir and os.path.isdir(cleo_dir):
        epref, esecs = pe_sections(original)
        for v in cleo_calls(cleo_scripts(cleo_dir)):
            if v in instructions or gap_function(original, epref, esecs, v, instructions):
                found.add(v)
            else:
                unusable.add(v)
    with open(os.path.join(out, 'game.manifest'), 'w') as m:
        m.write(open(manifest).read())
        m.write(f'\n# ASI plugins ({want}): {len(runs)} patched runs; where their code goes back into the game.\n')
        for v in sorted(found):
            m.write(f'entry {v:08X}\n')
        for v in sorted(live):
            m.write(f'live {v:08X}\n')
        for v in sorted(unusable):
            m.write(f'# cleo call, not an instruction of the game: {v:08X}\n')
    print(f'asi: {sum(len(b) for _, b in runs)} bytes patched in {len(runs)} places, {len(live)} live, '
          f'{len(found)} entries for the plugins\' code -> {out}')


if __name__ == '__main__':
    if len(sys.argv) >= 3 and sys.argv[1] == 'id':
        print(set_id(sys.argv[2:]))
    elif len(sys.argv) == 5 and sys.argv[1] == 'cleo-missing':
        have = set()
        for line in open(sys.argv[3]):
            head = line.split('\t', 1)[0]
            if len(head) == 8:
                try:
                    have.add(int(head, 16))
                except ValueError:
                    pass
        if os.path.exists(sys.argv[4]):
            for line in open(sys.argv[4]):
                if line.startswith('entry ') or line.startswith('# cleo call'):
                    have.add(int(line.split()[-1], 16))
        for v in sorted(cleo_calls(cleo_scripts(sys.argv[2])) - have):
            print(f'{v:08X}')
    elif len(sys.argv) >= 7 and sys.argv[1] == 'prepare':
        prepare(*sys.argv[2:7], sys.argv[7:])
    else:
        sys.exit(__doc__)
