#!/usr/bin/env python3
"""Installs a Modloader-style mod folder as game files, for MacAndreas's
overlay (the game reads OUT_DIR over its own folder).

    scripts/modpack.py GAME_DIR OUT_DIR MOD_DIR... [--img-base IMG]

Each file of a mod goes where the game has it, as Modloader would put it:
- under a folder named like an archive (models/<archive>.img/radar00.txd):
  that entry of the archive;
- at the same path as a game file, or with the same name as one anywhere in
  the game's folder (Modloader matches by name): over that file;
- with the name of an entry of the main archive (models/: the largest .img;
  loose .dff, .txd, .col...):
  that entry;
- else left out (scripts, plugins: Windows code that can't run here).
Archives are written as OUT_DIR/<their path>: a copy of the game's (an APFS
clone; for the main archive, --img-base if given, so earlier layers' entries
stay)
with the mod's entries appended and its directory pointing at them.
Entries an archive doesn't have (a mod's new models, textures, collisions,
animations) go into a new archive, models/macandreas.img, which the data list
lists. The data list's lines a mod gives in its text files (IDE, IPL, COLFILE,
IMG: what Modloader adds for it; the list: the data/ .dat naming the most
maps) are added to a copy of it, and the
new map files they name are put where they say.
Later mods win over earlier ones.
"""
import os
import re
import shutil
import struct
import subprocess
import sys

SKIP_EXT = {'.asi', '.dll', '.cs', '.cs3', '.cs4', '.cleo', '.ini', '.txt', '.url', '.md', '.png', '.jpg', '.fxt'}


def clone(src, dst):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if os.path.exists(dst):
        os.remove(dst)
    if subprocess.run(['cp', '-c', src, dst], capture_output=True).returncode != 0:
        shutil.copyfile(src, dst)


def img_dir(path):
    with open(path, 'rb') as f:
        head = f.read(8)
        if head[:4] != b'VER2':
            raise SystemExit(f'modpack: {path} is not a version 2 IMG archive')
        n = struct.unpack_from('<I', head, 4)[0]
        return bytearray(head + f.read(n * 32))


def img_names(path):
    d = img_dir(path)
    n = struct.unpack_from('<I', d, 4)[0]
    return {d[8 + i * 32 + 8:8 + i * 32 + 32].split(b'\0')[0].decode('latin1').lower(): i for i in range(n)}


def patch_img(src, dst, files):
    """dst: src with files {entry name (lower case): path} replacing entries."""
    clone(src, dst)
    d = img_dir(src)
    names = img_names(src)
    with open(dst, 'r+b') as f:
        f.seek(0, 2)
        at = f.tell()
        done = 0
        for name, path in sorted(files.items()):
            i = names.get(name)
            if i is None:
                print(f'modpack: {name}: not in {os.path.basename(src)} (new entries aren\'t supported)')
                continue
            data = open(path, 'rb').read()
            data += b'\0' * (-len(data) % 2048)
            at = (at + 2047) & ~2047
            f.seek(at)
            f.write(data)
            struct.pack_into('<IHH', d, 8 + i * 32, at // 2048, len(data) // 2048, 0)
            at += len(data)
            done += 1
        f.seek(0)
        f.write(d)
    return done


def write_img(path, files):
    """A new version 2 archive of files {entry name: path}."""
    names = sorted(files)
    count = len(names)
    first = (8 + count * 32 + 2047) // 2048
    with open(path, 'wb') as f:
        f.write(b'VER2' + struct.pack('<I', count))
        f.write(b'\0' * (first * 2048 - 8))
        at = first
        dirs = bytearray()
        for name in names:
            data = open(files[name], 'rb').read()
            data += b'\0' * (-len(data) % 2048)
            f.seek(at * 2048)
            f.write(data)
            dirs += struct.pack('<IHH', at, len(data) // 2048, 0) + name.encode('latin1')[:23].ljust(24, b'\0')
            at += len(data) // 2048
        f.seek(8)
        f.write(dirs)


def map_sections(path):
    """[(section, [lines])] of an IDE or IPL file, in order (comments dropped)."""
    out, sec = [], None
    for raw in open(path, encoding='latin1'):
        line = raw.split('#')[0].strip()
        if not line:
            continue
        if sec is None:
            sec = (line.lower(), [])
            out.append(sec)
        elif line.lower() == 'end':
            sec = None
        else:
            sec[1].append(line)
    return out


def norm(line):
    return ','.join(f.strip().lower() for f in line.split(','))


def merge_map_file(orig, srcs):
    """An IDE or IPL several mods change, merged against the game's own:
    each mod's added and removed lines, a definition (IDE: by model ID) two
    mods change differently from the later one. (text, conflicts)."""
    base = map_sections(orig) if orig else []
    order = [name for name, _ in base]
    lines = {name: list(ls) for name, ls in base}
    base_norm = {name: {norm(l) for l in ls} for name, ls in base}
    removed, added = {}, {}
    for src in srcs:
        for name, ls in map_sections(src):
            if name not in order:
                order.append(name)
                lines[name] = []
            mine = {norm(l) for l in ls}
            removed.setdefault(name, set()).update(base_norm.get(name, set()) - mine)
            for l in ls:
                if norm(l) not in base_norm.get(name, set()):
                    added.setdefault(name, []).append(l)
    is_ide = orig is None or orig.lower().endswith('.ide')
    conflicts = 0
    text = ''
    for name in order:
        keep = [l for l in lines[name] if norm(l) not in removed.get(name, set())]
        new, seen = [], {}
        for l in added.get(name, []):
            key = norm(l).split(',')[0] if is_ide else norm(l)
            if key in seen:
                if norm(new[seen[key]]) != norm(l):
                    conflicts += 1
                new[seen[key]] = l
            else:
                seen[key] = len(new)
                new.append(l)
        if is_ide:
            keys = {norm(l).split(',')[0] for l in new}
            keep = [l for l in keep if norm(l).split(',')[0] not in keys]
        text += name + '\n' + ''.join(l + '\n' for l in keep + new) + 'end\n'
    return text, conflicts


DAT_LINE = re.compile(r'^\s*(IDE|IPL|COLFILE\s+\d+|IMG|TEXDICTION|MODELFILE)\s+(.+?)\s*$', re.I)


def main_archive(game):
    """The game's main archive, relative: models/'s largest .img."""
    d = os.path.join(game, 'models')
    imgs = [n for n in os.listdir(d) if n.lower().endswith('.img')] if os.path.isdir(d) else []
    best = max(imgs, key=lambda n: os.path.getsize(os.path.join(d, n)), default=None)
    return os.path.join('models', best) if best else None


def data_list(game):
    """The game's data list, relative: the .dat in data/ naming the most maps (IPL)."""
    d = os.path.join(game, 'data')
    best, most = None, -1
    for n in sorted(os.listdir(d)) if os.path.isdir(d) else []:
        if not n.lower().endswith('.dat'):
            continue
        text = open(os.path.join(d, n), encoding='latin1', errors='replace').read()
        k = len(re.findall(r'^\s*IPL\s', text, re.I | re.M))
        if k > most:
            best, most = n, k
    return os.path.join('data', best)


def main(argv):
    base = None
    argv = [a for a in argv if a not in ('--strict', '--check')]
    owners_file = None
    if '--owners' in argv:
        i = argv.index('--owners')
        owners_file = argv[i + 1]
        del argv[i:i + 2]
    if '--img-base' in argv:
        i = argv.index('--img-base')
        base = argv[i + 1]
        del argv[i:i + 2]
    game, out, mods = argv[0], argv[1], argv[2:]

    by_path, by_name = {}, {}
    for root, _, files in os.walk(game):
        for fn in files:
            rel = os.path.relpath(os.path.join(root, fn), game)
            by_path[rel.lower()] = rel
            by_name.setdefault(fn.lower(), rel)
    main_img = main_archive(game)
    main_entries = img_names(os.path.join(game, main_img)) if main_img else {}

    archives = {}
    def entries_of(rel):
        if rel not in archives:
            archives[rel] = img_names(os.path.join(game, rel))
        return archives[rel]

    dat_lines, named = [], {}
    for mod in mods:
        for root, _, files in os.walk(mod):
            for fn in files:
                if fn.lower().endswith('.txt'):
                    try:
                        raw = open(os.path.join(root, fn), 'rb').read()
                    except OSError:
                        continue
                    text = (raw.decode('utf-16', 'replace') if raw[:2] in (b'\xff\xfe', b'\xfe\xff')
                            else raw.decode('latin1'))
                    for line in text.splitlines():
                        m = DAT_LINE.match(line)
                        if m and re.search(r'\.(ide|ipl|col|img|txd|dff)$', m.group(2), re.I):
                            dat_lines.append(line.strip())
                            p = m.group(2).replace('\\', '/')
                            named[os.path.basename(p).lower()] = os.path.join(*p.split('/'))

    loose = {}
    loose_all = {}
    imgs = {}
    new_img = {}
    owner = {}
    outs = {}

    def claim(what, mod):
        key = what.lower()
        owner.setdefault(key, [])
        if mod not in owner[key]:
            owner[key].append(mod)
        i = what.lower().find('.img/')
        outs.setdefault(mod, set()).add(what[:i + 4] if i >= 0 else what)

    for mod in mods:
        for root, _, files in os.walk(mod):
            for fn in files:
                src = os.path.join(root, fn)
                rel = os.path.relpath(src, mod)
                low = rel.lower()
                ext = os.path.splitext(fn)[1].lower()
                parts = low.split(os.sep)
                arch = next((k for k, p in enumerate(parts[:-1]) if p.endswith('.img')), None)
                if arch is not None:
                    img_rel = by_path.get(os.sep.join(parts[:arch + 1])) or by_name.get(parts[arch])
                    if img_rel and fn.lower() in entries_of(img_rel):
                        imgs.setdefault(img_rel, {})[fn.lower()] = src
                        claim(f'{img_rel}/{fn}', mod)
                    elif ext in ('.dff', '.txd', '.col', '.ifp', '.dat', '.ipl', '.rrr', '.scm'):
                        new_img[fn.lower()] = src
                        claim(f'models/macandreas.img/{fn}', mod)
                    continue
                if ext in SKIP_EXT or fn.lower() == 'desktop.ini':
                    continue
                if low in by_path:
                    loose[by_path[low]] = src
                    loose_all.setdefault(by_path[low], []).append(src)
                    claim(by_path[low], mod)
                elif fn.lower() in named:
                    loose[named[fn.lower()]] = src
                    loose_all.setdefault(named[fn.lower()], []).append(src)
                    claim(named[fn.lower()], mod)
                elif fn.lower() in by_name:
                    loose[by_name[fn.lower()]] = src
                    loose_all.setdefault(by_name[fn.lower()], []).append(src)
                    claim(by_name[fn.lower()], mod)
                elif fn.lower() in main_entries:
                    imgs.setdefault(main_img, {})[fn.lower()] = src
                    claim(f'{main_img}/{fn}', mod)
                elif parts[:2] == ['models', 'txd']:
                    loose[rel] = src
                    claim(rel, mod)
                elif ext in ('.dff', '.txd', '.ifp'):
                    new_img[fn.lower()] = src
                    claim(f'models/macandreas.img/{fn}', mod)
                elif parts[0] in ('data', 'models', 'audio', 'anim', 'text', 'movies'):
                    loose[rel] = src
                    claim(rel, mod)
                else:
                    print(f'modpack: left out {rel}')

    overlaps = {w: m for w, m in owner.items() if len(m) > 1}
    if '--check' in sys.argv:
        pairs = {}
        for w, m in overlaps.items():
            key = ' + '.join(os.path.basename(os.path.normpath(x)) for x in m)
            pairs.setdefault(key, []).append(w)
        for key, files in sorted(pairs.items(), key=lambda kv: -len(kv[1])):
            print(f'{len(files):5d}  {key}: {", ".join(sorted(files)[:6])}{" ..." if len(files) > 6 else ""}')
        print(f'modpack: {len(overlaps)} files given by more than one mod, {len(owner)} in all')
        return
    for w, m in sorted(overlaps.items()):
        names = ', '.join(os.path.basename(os.path.normpath(x)) for x in m)
        print(f'modpack: overlap: {w}: {names} (the last one is used)')
    if '--strict' in sys.argv and overlaps:
        sys.exit(f'modpack: {len(overlaps)} files given by more than one mod')

    merged = conflicts = 0
    for rel, src in loose.items():
        dst = os.path.join(out, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if os.path.exists(dst):
            os.remove(dst)
        srcs = loose_all.get(rel, [src])
        if len(srcs) > 1 and rel.lower().endswith(('.ide', '.ipl')):
            orig = os.path.join(game, rel)
            text, n = merge_map_file(orig if os.path.exists(orig) else None, srcs)
            open(dst, 'w', encoding='latin1', newline='\r\n').write(text)
            merged += 1
            conflicts += n
            continue
        shutil.copyfile(src, dst)
    if merged:
        print(f'modpack: {merged} map files several mods change, merged ({conflicts} definitions two mods '
              f'change differently: the later one\'s kept)')
    entries = 0
    for rel, files in imgs.items():
        src = base if (base and rel == main_img and os.path.exists(base)) else os.path.join(game, rel)
        entries += patch_img(src, os.path.join(out, rel), files)
    if new_img:
        dst = os.path.join(out, 'models', 'macandreas.img')
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        write_img(dst, new_img)
        dat_lines.insert(0, 'IMG MODELS\\MACANDREAS.IMG')
    if dat_lines:
        rel = data_list(game)
        lines = open(os.path.join(game, rel), encoding='latin1').read().splitlines()
        have = {l.strip().lower() for l in lines}
        add = []
        for l in dat_lines:
            if l.lower() not in have and l.lower() not in {a.lower() for a in add}:
                add.append(l)
        def kind(l):
            return l.strip().split()[0].upper() if l.strip() else ''
        def after_last(k):
            return max((i for i, l in enumerate(lines) if kind(l) == k), default=-1) + 1
        new_imgs = [l for l in add if kind(l) == 'IMG']
        defs = [l for l in add if kind(l) == 'IDE'] + [l for l in add if kind(l) not in ('IMG', 'IPL', 'IDE')]
        maps = [l for l in add if kind(l) == 'IPL']
        at = after_last('IDE')
        lines = lines[:at] + defs + lines[at:]
        at = after_last('IMG')
        lines = lines[:at] + new_imgs + lines[at:] + maps
        dst = os.path.join(out, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        open(dst, 'w', encoding='latin1', newline='\r\n').write('\n'.join(lines) + '\n')
    if owners_file:
        with open(owners_file, 'w', encoding='utf-8') as f:
            for mod, files in outs.items():
                for rel in sorted(files):
                    f.write(f'{mod}\t{rel}\n')
    print(f'modpack: {len(loose)} files, {entries} archive entries, {len(new_img)} new entries, '
          f'{len(dat_lines)} data list lines -> {out}')


if __name__ == '__main__':
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    main(sys.argv[1:])
