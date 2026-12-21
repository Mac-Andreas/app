#!/usr/bin/env python3
"""ASI plugins (SilentPatch, GInput, High FPS Fixes...) for the lifted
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


def live_site(exe, pref, secs, va, b, instructions, functions=None):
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
    if (b[:1] == b'\xE9' and len(b) >= 5 and all(x in (0x90, 0xCC) for x in b[5:]) and va in instructions and
            (functions is None or va in functions or aligned_start(exe, pref, secs, va))):
        return va
    return None


def aligned_start(exe, pref, secs, va):
    """Whether va starts a function by its place: aligned to 16, right after
    padding (nop, int3) or a ret."""
    if va % 16:
        return False
    off = file_offset(secs, va - 1 - pref)
    return off is not None and off < len(exe) and exe[off] in (0x90, 0xCC, 0xC3)


def table_targets(exe, pref, secs, instructions):
    """The game's instruction starts its read-only data holds, aligned: its
    vtables' and tables' functions, starts Ghidra may have missed and no
    padding marks (CAutomobile::Fix, 006A3440, after a jump table: only
    three vtables name it). A jmp a plugin writes over one takes the function
    over (live), as over Ghidra's: built in instead, a hook calling back into
    it would match again and call itself (Dynamic Glass Shattering's)."""
    out = set()
    for _, va, vsize, raw, rsize, flags in secs:
        if flags & 0x20000000 or not flags & 0x40000000 or flags & 0x80000000:
            continue
        chunk = exe[raw:raw + rsize]
        for i in range(0, len(chunk) - 3, 4):
            v = struct.unpack_from('<I', chunk, i)[0]
            if v in instructions:
                out.add(v)
    return out


def merge_runs(exe, pref, secs, runs):
    """Runs a few unchanged bytes apart as one, the bytes between from the exe:
    an instruction a plugin wrote whole whose bytes partly match the old ones
    (SilentPatch's jmp at 004C9223, E9 F8 7E 34 11 over 83 F8 02 0F 84: two
    runs, E9 and 7E3411), so it is classified (live or built in) whole."""
    def orig(a):
        off = file_offset(secs, a - pref)
        return exe[off:off + 1] if off is not None and off < len(exe) else b'\0'
    out = []
    for va, b in sorted(runs):
        if out and va - (out[-1][0] + len(out[-1][1])) <= 4 and va >= out[-1][0] + len(out[-1][1]):
            pva, pb = out[-1]
            gap = b''.join(orig(a) for a in range(pva + len(pb), va))
            out[-1] = (pva, pb + gap + b)
        else:
            out.append((va, b))
    return out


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
        if after is not None and after < v + 16:
            return False
        if before is None or q - before >= 16:
            return True
        return q in _sweep(exe, before, q + 1)
    if ((at(p) == 0xC3 and known(p)) or (at(p - 2) == 0xC2 and known(p - 2)) or
            (at(p - 4) == 0xE9 and known(p - 4)) or (at(p - 1) == 0xEB and known(p - 1))):
        return True
    if not undiscovered or v % 16:
        return False
    starts = _sorted_starts(instructions)
    i = bisect.bisect_left(starts, v - 15)
    if i < len(starts) and starts[i] < v + 16:
        return False

    def dword(a):
        bs = [at(a + k) for k in range(4)]
        return None if None in bs else bs

    q = p
    while at(q) in (0x90, 0xCC) and v - q < 32:
        q -= 1
    before, own = dword(q - 3), dword(v)
    if before is None or own is None:
        return False

    def near(bs):
        x = bs[0] | bs[1] << 8 | bs[2] << 16 | bs[3] << 24
        return abs(x - v) < 0x10000
    if near(own) or not (near(before) or all(b < 0x40 for b in before)):
        return False
    found = _sweep(exe, v, v + 32)
    return v in found and len(found) >= 4


_starts_cache = {}


_sweep_cache = {}


def _sweep(exe_path_or_bytes, lo, hi):
    """The instruction starts a linear disassembly of the game from lo (one
    of its instructions) finds before hi (llvm-objdump; none without it)."""
    key = (lo, hi)
    if key in _sweep_cache:
        return _sweep_cache[key]
    found = set()
    tool = next((t for t in OBJDUMP if os.access(t, os.X_OK)), None)
    exe = _EXE_PATH[0]
    if tool and exe:
        r = subprocess.run([tool, '-d', '--no-show-raw-insn', f'--start-address={lo:#x}', f'--stop-address={hi:#x}', exe],
                           capture_output=True, text=True)
        for line in r.stdout.splitlines():
            m = re.match(r'\s*([0-9a-f]+):', line)
            if m and '<unknown>' not in line and '(bad)' not in line:
                found.add(int(m.group(1), 16))
    _sweep_cache[key] = found
    return found


_EXE_PATH = [None]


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


_code_values_cache = {}


def code_values(path):
    if path not in _code_values_cache:
        _code_values_cache[path] = _code_values(path)
    return _code_values_cache[path]


def _code_values(path):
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


def jumped_through(data, pref, secs):
    """The addresses in a plugin's data that its code jumps or calls through
    (FF 25, FF 15: jmp, call dword ptr [address]): those it can't change, and
    those it could (a variable, what it starts as: Model Variations' hooks it
    makes itself)."""
    fixed, could = set(), set()
    for _, va, vsize, raw, rsize, flags in secs:
        if not flags & 0x20000000:
            continue
        for m in re.finditer(rb'\xFF[\x15\x25](.{4})', data[raw:raw + rsize], re.S):
            rva = struct.unpack('<I', m.group(1))[0] - pref
            off = file_offset(secs, rva)
            if off is None or off + 4 > len(data):
                continue
            own = next((f for _, v, vs, _, rs, f in secs if v <= rva < v + max(vs, rs)), 0)
            (could if own & 0x80000000 else fixed).add(struct.unpack_from('<I', data, off)[0])
    return fixed, could


def hooked_functions(runs, lo, hi, functions, exe, epref, esecs):
    """The game's functions (Ghidra's starts) whose code goes into a plugin
    (lo to hi) by a jmp, a call or a conditional jump the changes make."""
    starts = _sorted_starts(functions)

    def orig(a):
        off = file_offset(esecs, a - epref)
        return exe[off] if off is not None and off < len(exe) else 0
    out = set()
    for va, b in runs:
        def mem(a):
            return b[a - va] if va <= a < va + len(b) else orig(a)
        for s in range(va - 5, va + len(b)):
            op = mem(s)
            if op in (0xE8, 0xE9):
                at = s + 1
            elif op == 0x0F and 0x80 <= mem(s + 1) <= 0x8F:
                at = s + 2
            else:
                continue
            t = (at + 4 + struct.unpack('<i', bytes(mem(at + i) for i in range(4)))[0]) & 0xFFFFFFFF
            if lo <= t < hi:
                i = bisect.bisect_right(starts, s) - 1
                if i >= 0:
                    out.add(starts[i])
    return out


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
        fixed, could = jumped_through(data, pref, secs)
        for v in fixed:
            if in_code(v) and v in instructions:
                found.add(v)
        if could and exe and functions:
            hooked = hooked_functions(runs, base, base + image_size(data), functions, exe, epref, esecs)
            fstarts = _sorted_starts(functions)
            for v in could:
                i = bisect.bisect_right(fstarts, v) - 1
                if i >= 0 and fstarts[i] in hooked and in_code(v) and v in instructions:
                    found.add(v)
    plugin_ranges = []
    for path, base in asis:
        plugin_ranges.append((base, base + image_size(open(path, 'rb').read())))
    for va, b in runs:
        for i in range(len(b) - 4):
            if b[i] in (0xE8, 0xE9):
                t = (va + i + 5 + struct.unpack_from('<i', b, i + 1)[0]) & 0xFFFFFFFF
                if in_code(t) and t in instructions:
                    found.add(t)
        end = va + len(b)
        if end in instructions:
            found.add(end)
        elif (b[:1] == b'\xE9' and len(b) >= 5 and va in instructions and va not in functions and
              any(lo <= (va + 5 + struct.unpack_from('<i', b, 1)[0]) & 0xFFFFFFFF < hi for lo, hi in plugin_ranges)):
            starts = _sorted_starts(instructions)
            k = bisect.bisect_left(starts, end)
            if k < len(starts) and starts[k] - end < 16:
                found.add(starts[k])
        if exe:
            def orig(a):
                off = file_offset(esecs, a - epref)
                return exe[off] if off is not None and off < len(exe) else 0
            for s in range(va - 6, end):
                if s not in instructions:
                    continue
                op = orig(s)
                imm = (s + 1 if op == 0x68 or 0xB8 <= op <= 0xBF else
                       s + 6 if op == 0xC7 and orig(s + 1) == 0x05 else None)
                if imm is None or imm + 4 <= va or imm >= end:
                    continue
                v = struct.unpack('<I', bytes(orig(imm + i) for i in range(4)))[0]
                if in_code(v) and (v in functions or gap_function(exe, epref, esecs, v, instructions)):
                    found.add(v)
    def changed(v, va, b):
        if not exe:
            return True
        off = file_offset(esecs, v - epref)
        return off is None or off >= len(exe) or exe[off] != b[v - va]
    return {v for v in found if not any(va <= v < va + len(b) and changed(v, va, b) for va, b in runs)}


def image_size(data):
    pe = struct.unpack_from('<I', data, 0x3C)[0]
    return struct.unpack_from('<I', data, pe + 24 + 56)[0]


def outside_hooks(exe, pref, secs, instructions, asis, runs, late, live=lambda va, b: False):
    """The runs without those that jump or call outside the game and the
    plugins: into memory a plugin allocated as the game ran (a hook library's
    stub: SafetyHook's mid-function hooks, as Rain Droplets' at 007F7F70),
    code there is no translation of. Lifted in, the game would stop there
    ("branch ... outside lifted code"); left out, the game's own code runs
    at that place and the plugin's hook there doesn't (said, with the plugin
    that names the place). Kept where the run is live code (a jmp over a
    function's start, a call's target): read as the game runs, its target is
    followed there, a hook library's relay into the plugin (SafetyHook's:
    BloodStains', a jmp on into its hook; Dispatch, src/x86/dispatch.cpp)."""
    ranges = [(pref, pref + image_size(exe))]
    files = []
    for path, base in asis:
        d = open(path, 'rb').read()
        ranges.append((base, base + image_size(d)))
        files.append((os.path.basename(path), d))

    def inside(t):
        return any(lo <= t < hi for lo, hi in ranges)

    def stray(va, b):
        """The target outside them of a jmp or call the run writes, or None:
        a whole one written at one of the game's instructions (E8/E9 and its
        four bytes), or a call's or jmp's target rewritten (the run within
        the four bytes after one)."""
        def orig(a):
            off = file_offset(secs, a - pref)
            return exe[off] if off is not None and off < len(exe) else 0
        t = None
        if va in instructions and len(b) >= 5 and b[0] in (0xE8, 0xE9):
            t = (va + 5 + struct.unpack_from('<i', b, 1)[0]) & 0xFFFFFFFF
        else:
            for start in range(va - 4, va):
                if start in instructions and orig(start) in (0xE8, 0xE9) and va + len(b) <= start + 5:
                    raw = bytes(b[a - va] if va <= a < va + len(b) else orig(a) for a in range(start + 1, start + 5))
                    t = (start + 5 + struct.unpack('<i', raw)[0]) & 0xFFFFFFFF
                    break
        return t if t is not None and not inside(t) else None

    def keep(rs, kind):
        out = []
        for va, b in rs:
            t = stray(va, b)
            if t is None or live(va, b):
                out.append((va, b))
                continue
            who = [n for n, d in files if struct.pack('<I', va) in d]
            print(f'asi: {va:08X}: {kind}a hook into {t:08X}, memory {", ".join(who) or "a plugin"} '
                  f'allocated as the game ran (code built as it runs): left out, that hook of it doesn\'t run')
        return out
    return keep(runs, ''), keep(late, 'late: ')


def read_union(path):
    """(union id, [(set id, [(va, bytes)])]) from a file of every set learnt
    with one build of all the plugins (asi-learn.sh): "# asi-union ID", then
    each set's "# set ID NAMES" and its runs; (None, []) if it is no such file."""
    ident, sets = None, []
    for line in open(path):
        line = line.strip()
        if line.startswith('# asi-union '):
            ident = line.split()[2].rstrip(':')
        elif line.startswith('# set '):
            sets.append((line.split()[2], []))
        elif line and not line.startswith('#') and sets:
            f = line.split()
            sets[-1][1].append((int(f[0], 16), bytes.fromhex(f[1])))
    return ident, sets


def regions(original, pref, secs, starts, runs):
    """One set's runs as the code a plugin makes of the game's: each from the
    start of the instruction it begins in to the first instruction start of
    the game's at or after its end, runs whose regions meet as one, the bytes
    there as the set leaves them. [(start, bytes)]."""
    def orig(a):
        off = file_offset(secs, a - pref)
        return original[off] if off is not None and off < len(original) else 0
    spans = []
    for va, b in runs:
        i = bisect.bisect_right(starts, va) - 1
        s = starts[i] if i >= 0 and va - starts[i] < 15 else va
        k = bisect.bisect_left(starts, va + len(b))
        e = starts[k] if k < len(starts) and starts[k] - (va + len(b)) < 15 else va + len(b)
        spans.append([s, e])
    spans.sort()
    merged = []
    for s, e in spans:
        if merged and s < merged[-1][1]:
            merged[-1][1] = max(merged[-1][1], e)
        else:
            merged.append([s, e])
    out = []
    for s, e in merged:
        b = bytearray(orig(a) for a in range(s, e))
        for va, rb in runs:
            for i, x in enumerate(rb):
                if s <= va + i < e:
                    b[va + i - s] = x
        if any(b[a - s] != orig(a) for a in range(s, e)):
            out.append((s, bytes(b)))
    return out


def prepare_union(exe, sets, instr_path, manifest, out, asis, union):
    """prepare for one build of all the plugins (scripts/asi-learn.sh): the
    game lifted as it is, with every set's changes as variants (each place a
    plugin changes runs the code memory has there: the game's own, or the
    plugin's), the call targets and function starts they take over live,
    the entries where their code goes back into the game. Any of them, any
    set, without building again."""
    original = open(exe, 'rb').read()
    _EXE_PATH[0] = exe
    pref, secs = pe_sections(original)
    instructions = set()
    for line in open(instr_path):
        instructions.add(int(line, 16))
    lifted = os.path.join(os.path.dirname(instr_path), 'instructions-lifted.txt')
    ftsv0 = os.path.join(os.path.dirname(instr_path), 'functions.tsv')
    if os.path.exists(lifted) and os.path.exists(ftsv0):
        bodies = []
        for line in open(ftsv0):
            c = line.split('\t')
            try:
                bodies.append((int(c[0], 16), int(c[2], 16)))
            except (ValueError, IndexError):
                pass
        bodies.sort()
        bstarts = [b[0] for b in bodies]

        def in_body(v):
            i = bisect.bisect_right(bstarts, v)
            return any(bodies[j][0] <= v <= bodies[j][1] for j in range(max(0, i - 8), i))
        for line in open(lifted):
            try:
                v = int(line, 16)
            except ValueError:
                continue
            if v not in instructions and not in_body(v):
                instructions.add(v)
    starts = sorted(instructions)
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
    functions |= table_targets(original, pref, secs, instructions)
    ranges = [(base, base + image_size(open(path, 'rb').read())) for path, base in asis]
    live, plugin_targets, variants, every_run, left_out = set(), set(), {}, [], set()

    def is_live(va, b):
        return live_site(original, pref, secs, va, b, instructions, functions) is not None
    for _, runs in sets:
        runs = merge_runs(original, pref, secs, runs)
        kept, _ = outside_hooks(original, pref, secs, instructions, asis, runs, [], is_live)
        for va, b in set(runs) - set(kept):
            n = len(b)
            for start in range(va - 4, va):
                off = file_offset(secs, start - pref)
                op = original[off] if off is not None and off < len(original) else 0
                if start in instructions and op in (0xE8, 0xE9) and va + n <= start + 5:
                    va, n = start + 1, 4
                    break
            left_out.add((va, n))
        runs = kept
        every_run += runs
        built = []
        for va, b in runs:
            site = live_site(original, pref, secs, va, b, instructions, functions)
            if site is None:
                built.append((va, b))
                continue
            live.add(site)

            def byte(a):
                if va <= a < va + len(b):
                    return b[a - va]
                off = file_offset(secs, a - pref)
                return original[off] if off is not None and off < len(original) else 0
            t = (site + 5 + struct.unpack('<i', bytes(byte(site + 1 + i) for i in range(4)))[0]) & 0xFFFFFFFF
            if any(lo <= t < hi for lo, hi in ranges):
                plugin_targets.add(t)
            if b[:1] == b'\xE9' and site == va and site not in functions:
                plugin_targets.add(site)
        for s, b in regions(original, pref, secs, starts, built):
            forms = variants.setdefault(s, [])
            if b not in forms:
                forms.append(b)
    os.makedirs(out, exist_ok=True)
    open(os.path.join(out, 'game.exe'), 'wb').write(original)
    found = set()
    for _, runs in sets:
        found |= entries(instructions, asis, merge_runs(original, pref, secs, runs), original, functions)
    if not sets:
        found = entries(instructions, asis, [], original, functions)
    unusable = set()
    cleo_dir = os.environ.get('MACANDREAS_CLEO_DIR', '')
    if cleo_dir and os.path.isdir(cleo_dir):
        for v in cleo_calls(cleo_scripts(cleo_dir)):
            if v in instructions or gap_function(original, pref, secs, v, instructions):
                found.add(v)
            else:
                unusable.add(v)
    n = sum(len(f) for f in variants.values())
    with open(os.path.join(out, 'game.manifest'), 'w') as m:
        m.write(open(manifest).read())
        m.write(f'\n# ASI plugins, all ({union}): {len(sets)} sets learnt; {n} variants, {len(live)} live.\n')
        for v in sorted(found | plugin_targets):
            m.write(f'entry {v:08X}\n')
        for v in sorted(live):
            m.write(f'live {v:08X}\n')
        for s in sorted(variants):
            for b in variants[s]:
                m.write(f'variant {s:08X} {b.hex().upper()}\n')
        for v in sorted(unusable):
            m.write(f'# cleo call, not an instruction of the game: {v:08X}\n')
    with open(os.path.join(out, 'cover.inc'), 'w') as c:
        c.write('// The changes to the game\'s code this build runs (scripts/asi.py): each\n'
                '// variant (a place, the bytes a plugin writes there), each live place.\n#pragma once\n')
        c.write('constexpr struct {\n  uint32_t va, n;\n  const char* bytes;\n} kAsiVariants[] = {\n')
        for s in sorted(variants):
            for b in variants[s]:
                c.write(f'    {{0x{s:08X}, {len(b)}, "' + ''.join(f'\\x{x:02X}' for x in b) + '"},\n')
        c.write('    {0, 0, nullptr},\n};\nconstexpr uint32_t kAsiLive[] = {\n')
        for v in sorted(live):
            c.write(f'    0x{v:08X},\n')
        c.write('    0,\n};\n')
        c.write('constexpr struct {\n  uint32_t va, n;\n} kAsiLeftOut[] = {\n')
        for va, n in sorted(left_out):
            c.write(f'    {{0x{va:08X}, {n}}},\n')
        c.write('    {0, 0},\n};\n')
    print(f'asi: all plugins ({len(asis)}), {len(sets)} sets learnt: {n} variants at {len(variants)} places, '
          f'{len(live)} live, {len(found)} entries for the plugins\' code -> {out}')


def prepare(exe, patches, instr_path, manifest, out, asi_args):
    asis = []
    for a in asi_args:
        path, base = a.rsplit(':', 1)
        asis.append((path, int(base, 16)))
    want = set_id([p for p, _ in asis])
    if os.environ.get('MACANDREAS_ASI_UNION') == '1':
        union, sets = read_union(patches) if os.path.exists(patches) else (None, [])
        if union != want:
            print(f'asi: {patches} is for another build of the plugins ({union}, this one is {want}): entries only')
            sets = []
        prepare_union(exe, sets, instr_path, manifest, out, asis, want)
        return
    late = []
    ident, runs = read_patches(patches, late) if os.path.exists(patches) else (None, [])
    if ident != want:
        print(f'asi: {patches} is for another set of plugins ({ident}, these are {want}): entries only')
        runs, late = [], []
    original = open(exe, 'rb').read()
    _EXE_PATH[0] = exe
    data = bytearray(original)
    pref, secs = pe_sections(data)
    instructions = set()
    for line in open(instr_path):
        instructions.add(int(line, 16))
    runs = merge_runs(original, pref, secs, runs)
    late = merge_runs(original, pref, secs, late)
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
    functions |= table_targets(original, pref, secs, instructions)
    runs, late = outside_hooks(original, pref, secs, instructions, asis, runs, late,
                               lambda va, b: live_site(original, pref, secs, va, b, instructions, functions) is not None)
    every_run = runs + late
    live = set()
    built = []
    plugin_targets = set()
    ranges = []
    for path, base in asis:
        ranges.append((base, base + image_size(open(path, 'rb').read())))

    def into_plugin(site, va, b):
        def byte(a):
            if va <= a < va + len(b):
                return b[a - va]
            off = file_offset(secs, a - pref)
            return original[off] if off is not None and off < len(original) else 0
        t = (site + 5 + struct.unpack('<i', bytes(byte(site + 1 + i) for i in range(4)))[0]) & 0xFFFFFFFF
        if any(lo <= t < hi for lo, hi in ranges):
            plugin_targets.add(t)
    for kind, rs in (('', runs), ('late', late)):
        for va, b in rs:
            site = live_site(original, pref, secs, va, b, instructions, functions)
            if site is None:
                if kind:
                    print(f'asi: {va:08X}: a change made once the game runs, built in (not a call or jmp)')
                built.append((va, b))
            else:
                live.add(site)
                into_plugin(site, va, b)
                if b[:1] == b'\xE9' and site == va and site not in functions:
                    plugin_targets.add(site)
    runs = built
    for va, b in runs:
        off = file_offset(secs, va - pref)
        if off is None:
            sys.exit(f'asi: {va:08X} is not in the exe\'s file')
        data[off:off + len(b)] = b
    os.makedirs(out, exist_ok=True)
    open(os.path.join(out, 'game.exe'), 'wb').write(data)
    found = entries(instructions, asis, every_run, original, functions)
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
        for v in sorted(found | plugin_targets):
            m.write(f'entry {v:08X}\n')
        for v in sorted(live):
            m.write(f'live {v:08X}\n')
        for v in sorted(unusable):
            m.write(f'# cleo call, not an instruction of the game: {v:08X}\n')
    print(f'asi: {sum(len(b) for _, b in runs)} bytes patched in {len(runs)} places, {len(live)} live, '
          f'{len(found)} entries for the plugins\' code -> {out}')


BASES = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'packaging', 'asi-bases.tsv')


def bases(paths, update=False):
    """Each plugin's name, base and SHA-256 (16 digits) as scripts/lift.sh
    lifts them: the DLLs, the .asi plugins, then CLEO's .cleo ones, each in
    name order (case aside), each at the base packaging/asi-bases.tsv keeps
    for it, so that one added, updated or taken away leaves the others where
    they were and the changes learnt with them stay theirs
    (scripts/asi-learn.sh relearns only the sets with that one). One new, or
    grown past its place, goes after all the others (from 10800000, on a
    1 MiB boundary); one taken away leaves its place empty. update: the
    places written back (scripts/lift.sh)."""
    def group(ext):
        return sorted((p for p in paths if p.lower().endswith(ext)), key=lambda p: os.path.basename(p).lower())
    kept = {}
    if os.path.exists(BASES):
        for line in open(BASES):
            f = line.rstrip('\n').split('\t')
            if line.startswith('#') or len(f) < 3:
                continue
            kept[f[0].lower()] = (int(f[1], 16), int(f[2]))
    names = {k: k for k in kept}
    end = max((b + (m << 20) for b, m in kept.values()), default=0x10800000)
    out, changed = [], False
    for p in group('.dll') + group('.asi') + group('.cleo'):
        data = open(p, 'rb').read()
        name = os.path.basename(p)
        mib = (image_size(data) + 0xFFFFF) >> 20
        k = kept.get(name.lower())
        if k and k[1] >= mib:
            base = k[0]
        else:
            base = end
            kept[name.lower()] = (base, mib)
            end += mib << 20
            changed = True
        names[name.lower()] = name
        out.append((name, base, hashlib.sha256(data).hexdigest()[:16]))
    if update and (changed or not os.path.exists(BASES)):
        with open(BASES, 'w') as f:
            f.write('# Each plugin\'s base in the one build of the game with them all (scripts/asi.py bases),\n'
                    '# kept so that one added, updated or taken away leaves the others where they were.\n'
                    '# name\tbase\tMiB\n')
            for k, (b, m) in sorted(kept.items(), key=lambda kv: kv[1][0]):
                f.write(f'{names[k]}\t{b:08X}\t{m}\n')
    return out


def seed(out_dir, unions, now):
    """The sets another Mac learnt (a union file MacAndreas carries,
    asi-learn.sh: its "# plugin NAME SHA" lines) that hold for these plugins
    (now: name, base, sha as bases() gives them), written into out_dir as
    asi-learn.sh keeps them: each set whose plugins are all here, the same
    files. Returns the plugins whose sets must be learnt here (not in it, or
    another file; CLEO.asi too when a .cleo or .dll it loads is), and the
    number of sets kept; (None, 0) when no file has the plugins' lines. Of
    several files, the one that keeps the most sets."""
    have = {n: s for n, _, s in now}
    best = None
    for path in unions:
        if not os.path.isfile(path):
            continue
        ours, sets, cur = {}, [], None
        for line in open(path):
            if line.startswith('# plugin '):
                f = line.split()
                if len(f) >= 4:
                    ours[f[2]] = f[3]
            elif line.startswith('# set '):
                f = line.split()
                cur = (f[2], f[3:], [])
                sets.append(cur)
            elif line.strip() and not line.startswith('#') and cur:
                cur[2].append(line)
        if not ours:
            continue
        changed = {n for n, s in have.items() if n.lower().endswith('.asi') and ours.get(n) != s}
        if any(ours.get(n) != s for n, s in have.items() if not n.lower().endswith('.asi')):
            changed.add('CLEO.asi')
        kept = [(k, names, runs) for k, names, runs in sets
                if all(n in have for n in names) and not any(n in changed for n in names)]
        if best is None or len(kept) > len(best[1]):
            best = (changed, kept)
    if best is None:
        return None, 0
    os.makedirs(out_dir, exist_ok=True)
    for k, names, runs in best[1]:
        with open(os.path.join(out_dir, k + '.txt'), 'w') as f:
            f.write('# names ' + ' '.join(names) + '\n' + ''.join(runs))
    return sorted(best[0], key=str.lower), len(best[1])


if __name__ == '__main__':
    if len(sys.argv) >= 3 and sys.argv[1] == 'id':
        print(set_id(sys.argv[2:]))
    elif len(sys.argv) >= 5 and sys.argv[1] == 'seed' and '--' in sys.argv:
        cut = sys.argv.index('--')
        changed, n = seed(sys.argv[2], sys.argv[3:cut], bases(sys.argv[cut + 1:]))
        if changed is None:
            sys.exit(1)
        print(n, ' '.join(changed))
    elif len(sys.argv) >= 3 and sys.argv[1] == 'bases':
        upd = sys.argv[2] == '--update'
        for name, base, sha in bases(sys.argv[3 if upd else 2:], update=upd):
            print(f'{name}\t{base:08X}\t{sha}')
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
