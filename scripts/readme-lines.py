#!/usr/bin/env python3
"""The data lines vehicle mods give in their readmes (as Modloader's readme
reader takes them), merged into copies of the game's vehicle data files.

    scripts/readme-lines.py GAME_DIR OUT_DIR MOD_DIR... [--skip REGEX] [--base DIR]...

Reads every .txt under each MOD_DIR (folders and files whose names start
with "." left out, as Modloader leaves them out) for:
- vehicles.ide lines (ID, model, txd, type, ...): replace the game's line
  with that ID (data/vehicles.ide's cars section);
- handling.cfg lines: a vehicle's (its handling name, then 32 values), a
  bike's (!), a boat's (%), a plane's ($): replace the game's of that kind
  and name;
- carcols.dat lines (model, colours...): two colours a car (car section) or
  four (car4: groups of four, as the readme spaces them, or a car the game
  lists in car4), replacing the model's line in either section;
- carmods.dat lines (model, upgrade, upgrade...) for a vehicle: replace the
  model's mods line.
Only models the game's vehicles.ide (or the mod's own lines) defines are
taken, so prose and other files' lines are left alone. Within a mod the
last line for a key wins (readmes that quote the game's line first and the
new one after it). Writes OUT_DIR/data/{vehicles.ide,handling.cfg,
carcols.dat,carmods.dat} (only those changed, CRLF as the game's) and
prints what it took. --base DIR: a folder whose data/ files (a mod's own
carmods.dat, say) are the starting point instead of the game's.
"""
import os
import re
import sys

VEH_TYPES = r'(car|mtruck|quad|heli|plane|boat|train|trailer|bike|bmx)'
IDE = re.compile(r'^\s*(\d+)\s*,\s*([A-Za-z0-9_]+)\s*,\s*([A-Za-z0-9_]+)\s*,\s*' + VEH_TYPES + r'\s*,(.*)$', re.I)
NUM = r'-?\d+(?:\.\d*)?(?:e[-+]?\d+)?'
NUMBER = re.compile(NUM + '$', re.I)


class _M:
    def __init__(self, *g): self.g = g
    def group(self, i): return self.g[i - 1]


class _Handling:
    @staticmethod
    def match(l):
        f = l.split()
        if len(f) >= 33 and re.fullmatch(r'[A-Z0-9_]{1,14}', f[0]) and all(NUMBER.match(x) for x in f[1:11]):
            return _M(f[0])
        return None


class _Special:
    @staticmethod
    def match(l):
        f = l.split()
        if f and len(f[0]) > 1 and f[0][0] in '!%$^':
            f = [f[0][0], f[0][1:]] + f[1:]
        if len(f) >= 7 and f[0] in ('!', '%', '$', '^') and re.fullmatch(r'[A-Z0-9_]{1,14}', f[1]) \
                and all(NUMBER.match(x) for x in f[2:]):
            return _M(f[0], f[1])
        return None


HANDLING, SPECIAL = _Handling, _Special
COLS = re.compile(r'^\s*([A-Za-z0-9_]+)\s*,\s*(\d+\s*(?:,\s*\d+\s*)+),?\s*$')
MODS = re.compile(r'^\s*([A-Za-z0-9_]+)\s*,\s*([A-Za-z0-9_]+\s*(?:,\s*[A-Za-z0-9_]+\s*)*),?\s*$')


def game_ide(line):
    """A vehicles.ide line's fields as the game reads them (its commas as
    spaces), or None: the 1.0 file's Dodo line has no comma after its model
    name ("593, dodo  dodo, plane, ..."), so IDE doesn't match it, and a mod's
    Dodo line would be added as a new vehicle beside it (a second 593: one
    more vehicle than the game's store of them holds)."""
    f = line.split('#')[0].replace(',', ' ').split()
    if len(f) >= 6 and f[0].isdigit() and re.fullmatch(VEH_TYPES, f[3], re.I):
        return f
    return None


def text_of(path):
    raw = open(path, 'rb').read()
    if raw[:2] in (b'\xff\xfe', b'\xfe\xff'):
        return raw.decode('utf-16', 'replace')
    try:
        return raw.decode('utf-8')
    except UnicodeDecodeError:
        return raw.decode('latin1')


def read_lines(path):
    return open(path, encoding='latin1').read().splitlines()


def handling_fields(line):
    return line.split('#')[0].split(';')[0].split()


def main(argv):
    skip = None
    if '--skip' in argv:
        i = argv.index('--skip')
        skip = re.compile(argv[i + 1], re.I)
        del argv[i:i + 2]
    bases = []
    while '--base' in argv:
        i = argv.index('--base')
        bases.append(argv[i + 1])
        del argv[i:i + 2]
    game, out, mods = argv[0], argv[1], argv[2:]

    def base_file(name):
        for b in reversed(bases):
            for root, _, files in os.walk(b):
                for fn in files:
                    if fn.lower() == name and os.path.basename(root).lower() == 'data':
                        return os.path.join(root, fn)
        return os.path.join(game, 'data', name)
    ide = read_lines(base_file('vehicles.ide'))
    hnd = read_lines(base_file('handling.cfg'))
    cols = read_lines(base_file('carcols.dat'))
    cmods = read_lines(base_file('carmods.dat'))

    models, by_id = {}, {}
    for l in ide:
        f = game_ide(l)
        if f:
            models[f[1].lower()] = f[4].upper()
            by_id[f[0]] = f[1].lower()
    handling_names = set(models.values())
    car4 = set()
    sec = None
    for l in cols:
        s = l.split('#')[0].strip().lower()
        if s in ('col', 'car', 'car4', 'end'):
            sec = None if s == 'end' else s
        elif sec == 'car4' and s:
            car4.add(s.split(',')[0].strip())

    new_ide, new_hnd, new_cols, new_mods = {}, {}, {}, {}
    took = {}
    for mod in mods:
        for root, dirs, files in os.walk(mod):
            dirs[:] = sorted(d for d in dirs if not d.startswith('.') and not (skip and skip.search(os.path.join(root, d))))
            for fn in sorted(files):
                if fn.startswith('.') or not fn.lower().endswith('.txt'):
                    continue
                path = os.path.join(root, fn)
                if skip and skip.search(path):
                    continue
                n = 0
                lines = [l.split('#')[0].rstrip() for l in text_of(path).splitlines()]
                lines = [l for l in lines if l.strip() and not l.lstrip().startswith((';', '//'))]
                mine = {}
                for l in lines:
                    m = IDE.match(l)
                    if m and len(l.split(',')) >= 14:
                        f = [x.strip() for x in l.split(',')]
                        new_ide[f[0]] = (l.strip(), path)
                        mine[f[1].lower()] = f[4].upper()
                        n += 1
                names = {**models, **mine}
                hnames = handling_names | set(mine.values())
                for l in lines:
                    if IDE.match(l):
                        continue
                    m = SPECIAL.match(l)
                    if m and m.group(2).upper() in hnames:
                        new_hnd[(m.group(1), m.group(2).upper())] = (l.strip(), path)
                        n += 1
                        continue
                    m = HANDLING.match(l)
                    if m and m.group(1).upper() in hnames and len(handling_fields(l)) >= 33:
                        new_hnd[('', m.group(1).upper())] = (l.strip(), path)
                        n += 1
                        continue
                    m = COLS.match(l)
                    if m and m.group(1).lower() in names:
                        name = m.group(1).lower()
                        vals = [v.strip() for v in m.group(2).split(',')]
                        groups = [g for g in re.split(r',\s+', m.group(2).strip()) if g]
                        sizes = {len(g.split(',')) for g in groups}
                        four = sizes == {4} or (sizes != {2} and name in car4 and len(vals) % 4 == 0)
                        if len(vals) % (4 if four else 2):
                            continue
                        new_cols[name] = ('car4' if four else 'car', name + ', ' + ', '.join(
                            ','.join(vals[i:i + (4 if four else 2)]) for i in range(0, len(vals), 4 if four else 2)), path)
                        n += 1
                        continue
                    m = MODS.match(l)
                    if m and m.group(1).lower() in names and not re.fullmatch(r'[\d,\s]+', m.group(2)):
                        new_mods[m.group(1).lower()] = (l.strip().rstrip(',').rstrip(), path)
                        n += 1
                if n:
                    took[path] = n

    os.makedirs(os.path.join(out, 'data'), exist_ok=True)
    def write(name, lines):
        open(os.path.join(out, 'data', name), 'w', encoding='latin1', newline='\r\n').write('\n'.join(lines) + '\n')

    if new_ide:
        res = []
        for l in ide:
            f = game_ide(l)
            res.append(new_ide.pop(f[0])[0] if f and f[0] in new_ide else l)
        if new_ide:
            first_end = next(i for i, l in enumerate(res) if l.strip().lower() == 'end')
            res[first_end:first_end] = [v[0] for v in new_ide.values()]
            print(f'readme-lines: {len(new_ide)} new vehicle IDs (need a limit adjuster for new vehicles): '
                  + ', '.join(sorted(new_ide)))
        write('vehicles.ide', res)
    if new_hnd:
        res = []
        for l in hnd:
            f = handling_fields(l)
            key = None
            if f and f[0] in '!%$^' and len(f) > 1:
                key = (f[0], f[1].upper())
            elif f and re.fullmatch(r'[A-Z0-9_]{1,14}', f[0]) and len(f) >= 33:
                key = ('', f[0].upper())
            res.append(new_hnd.pop(key)[0] if key in new_hnd else l)
        at = next((i for i, l in enumerate(res) if l.strip().lower().startswith(';the end')), len(res))
        res[at:at] = [v[0] for v in new_hnd.values()]
        write('handling.cfg', res)
    if new_cols:
        replaced = set(new_cols)
        res, sec = [], None
        for l in cols:
            s = l.split('#')[0].strip()
            low = s.lower()
            if low in ('col', 'car', 'car4'):
                sec = low
            elif low == 'end':
                if sec in ('car', 'car4'):
                    res += [v[1] for k, v in list(new_cols.items()) if v[0] == sec]
                    for k in [k for k, v in new_cols.items() if v[0] == sec]:
                        del new_cols[k]
                sec = None
            elif sec in ('car', 'car4') and s:
                name = s.split(',')[0].strip().lower()
                if name in replaced:
                    continue
            res.append(l)
        write('carcols.dat', res)
    if new_mods:
        res, sec = [], None
        for l in cmods:
            s = l.split('#')[0].strip()
            if s.lower() in ('link', 'mods', 'wheel', 'end'):
                if s.lower() == 'end' and sec == 'mods':
                    res += [v[0] for v in new_mods.values()]
                    new_mods.clear()
                sec = None if s.lower() == 'end' else s.lower()
            elif sec == 'mods' and s and s.split(',')[0].strip().lower() in new_mods:
                continue
            res.append(l)
        write('carmods.dat', res)
    for p, n in sorted(took.items()):
        print(f'readme-lines: {n:3d} {os.path.relpath(p, os.path.commonpath(mods))}')
    print(f'readme-lines: {len(took)} readmes')


if __name__ == '__main__':
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    main(sys.argv[1:])
