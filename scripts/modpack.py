#!/usr/bin/env python3
"""Installs a Modloader-style mod folder as game files, for MacAndreas's
overlay (the game reads OUT_DIR over its own folder).

    scripts/modpack.py GAME_DIR OUT_DIR MOD_DIR... [--img-base IMG]
    scripts/modpack.py --relayout IMG...   (an archive's data in its directory's order: below)

Each file of a mod goes where the game has it, as Modloader would put it:
- under a folder named like an archive (models/<archive>.img/radar00.txd):
  that entry of the archive;
- at the same path as a game file, or with the same name as one anywhere in
  the game's folder (Modloader matches by name): over that file;
- with the name of an entry of the main archive (models/: the largest .img;
  loose .dff, .txd, .col...):
  that entry;
- else left out (scripts, plugins: Windows code that can't run here).
Folders and files whose names start with "." are skipped, as Modloader skips
them (a mod's options turned off, another mod's copy kept aside).
Archives are written as OUT_DIR/<their path>: a copy of the game's (an APFS
clone; for the main archive, --img-base if given, so earlier layers' entries
stay)
with the mod's entries appended and its directory pointing at them, then laid
out again in the directory's order (relayout: the game reads up to 16
entries next to each other in the directory as one block, sure each one's
data follows the one before; an entry appended at the end and read with its
neighbour gave the neighbour another entry's bytes: a ped's model with no
skeleton, the HD Skins with Project Immerse-Yourself).
Entries an archive doesn't have (a mod's new models, textures, collisions,
animations) go into a new archive, models/macandreas.img, which the data list
lists. The data list's lines a mod gives in its text files (IDE, IPL, COLFILE,
IMG: what Modloader adds for it; the list: the data/ .dat naming the most
maps) are added to a copy of it, and the
new map files they name are put where they say.
Later mods win over earlier ones.
"""
import atexit
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile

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


def img_entries(path):
    """{entry name (lower case): (path, byte offset, byte size)} of an archive."""
    d = img_dir(path)
    n = struct.unpack_from('<I', d, 4)[0]
    out = {}
    for i in range(n):
        off, size, size2 = struct.unpack_from('<IHH', d, 8 + i * 32)
        name = d[8 + i * 32 + 8:8 + i * 32 + 32].split(b'\0')[0].decode('latin1').lower()
        out.setdefault(name, (path, off * 2048, (size2 or size) * 2048))
    return out


def is_img(path):
    with open(path, 'rb') as f:
        return f.read(4) == b'VER2'


def read_src(src):
    """A file's bytes, or an archive entry's: (archive, offset, size)."""
    if isinstance(src, tuple):
        path, off, size = src
        with open(path, 'rb') as f:
            f.seek(off)
            return f.read(size)
    return open(src, 'rb').read()


def hidden(raw):
    dot = raw.find(b'.')
    return raw if dot < 0 or dot + 1 >= len(raw) else raw[:dot + 1] + b'~' + raw[dot + 2:]


def patch_img(src, dst, files, hide=()):
    """dst: src with files {entry name (lower case): path, or (archive,
    offset, size)} replacing entries, and the entries named in hide hidden."""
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
            data = read_src(path)
            data += b'\0' * (-len(data) % 2048)
            at = (at + 2047) & ~2047
            f.seek(at)
            f.write(data)
            struct.pack_into('<IHH', d, 8 + i * 32, at // 2048, len(data) // 2048, 0)
            at += len(data)
            done += 1
        for name in hide:
            i = names.get(name)
            if i is not None:
                o = 8 + i * 32 + 8
                d[o:o + 24] = hidden(bytes(d[o:o + 24]))
        f.seek(0)
        f.write(d)
    relayout(dst)
    if os.path.getsize(dst) > 0xFFFFF800:
        print(f'warning: modpack: {dst} is over 4 GB: the game can\'t read past that in an archive', file=sys.stderr)
    return done


def relayout(path):
    """The archive at path with its entries' data in its directory's order, each
    right after the one before, as the game's own are.

    The game's streaming (CStreaming::RequestModelStream, 0040CBA0) reads
    the models it wants that are next to each other in the directory (its
    "next on CD" chain, made in directory order) as one block, up to 16 at
    a time, and takes each one's data at the sum of the sizes before it:
    it never checks that one's data really follows the other's. Rewritten in
    place from the first entry out of that order, reading from a clone of the
    archive as it was (an APFS clone: no copy); the part before stays shared
    with what it was cloned from. False when nothing had to change."""
    with open(path, 'rb') as f:
        head = f.read(8)
        if head[:4] != b'VER2':
            raise SystemExit(f'modpack: {path} is not a version 2 IMG archive')
        n = struct.unpack_from('<I', head, 4)[0]
        d = bytearray(head + f.read(n * 32))
    entries = [struct.unpack_from('<IHH', d, 8 + i * 32) for i in range(n)]
    at = (8 + n * 32 + 2047) // 2048
    first = None
    for i, (off, size, size2) in enumerate(entries):
        size = size or size2
        if off != at:
            first = i
            break
        at += size
    if first is None:
        return False
    old = path + '.layout'
    if os.path.exists(old):
        os.remove(old)
    if subprocess.run(['cp', '-c', path, old], capture_output=True).returncode != 0:
        shutil.copyfile(path, old)
    try:
        with open(old, 'rb') as src, open(path, 'r+b') as dst:
            dst.seek(at * 2048)
            for i in range(first, n):
                off, size, size2 = entries[i]
                size = size or size2
                src.seek(off * 2048)
                data = src.read(size * 2048)
                data += b'\0' * (size * 2048 - len(data))
                dst.write(data)
                struct.pack_into('<IHH', d, 8 + i * 32, at, size, 0)
                at += size
            dst.truncate(at * 2048)
            dst.seek(0)
            dst.write(d)
    finally:
        os.remove(old)
    return True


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
            data = read_src(files[name])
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


def txd_textures(data):
    kind, size, ver = struct.unpack_from('<III', data, 0)
    if kind != 0x16:
        raise ValueError('not a texture dictionary')
    end = min(len(data), 12 + size)
    p = 12
    st, ssz, _ = struct.unpack_from('<III', data, p)
    device = struct.unpack_from('<H', data, p + 14)[0] if st == 1 and ssz >= 4 else 0
    p += 12 + ssz
    textures, ext = [], None
    while p + 12 <= end:
        ct, csz, _ = struct.unpack_from('<III', data, p)
        chunk = data[p:p + 12 + csz]
        if ct == 0x15:
            name = data[p + 32:p + 64].split(b'\0')[0].decode('latin1').lower()
            textures.append((name, chunk))
        elif ct == 0x3:
            ext = chunk
        p += 12 + csz
    return ver, device, textures, ext


def merge_txd(preferred, mine, keep=frozenset()):
    ver, device, theirs, ext = txd_textures(preferred)
    _, _, own, _ = txd_textures(mine)
    have = {n for n, _ in theirs}
    mine_by = {n: c for n, c in own}
    extra = [c for n, c in own if n not in have]
    chunks = [mine_by[n] if n in keep and n in mine_by else c for n, c in theirs] + extra
    body = struct.pack('<IIIHH', 1, 4, ver, len(chunks), device) + b''.join(chunks) + \
        (ext or struct.pack('<III', 3, 0, ver))
    return struct.pack('<III', 0x16, len(body), ver) + body, len(extra), len(own) - len(extra)


def texels(chunk):
    if len(chunk) < 108:
        return 0, 0
    return struct.unpack_from('<HH', chunk, 104)


def pick_version(mine, alts, favour, side):
    def px(c):
        w, h = texels(c)
        return w * h
    if not alts:
        return mine
    if favour == 'quality':
        best = max(alts, key=px)
        return best if px(best) > px(mine) else mine
    if favour == 'performance':
        best = min(alts, key=px)
        return best if 0 < px(best) < px(mine) else mine
    if max(texels(mine)) <= side:
        return mine
    fit = [c for c in alts if 0 < max(texels(c)) <= side]
    return max(fit, key=px) if fit else mine


def mix_txd(used, others, favour, side):
    ver, device, mine, ext = txd_textures(used)
    versions = {}
    for data in others:
        try:
            for n, c in txd_textures(data)[2]:
                versions.setdefault(n, []).append(c)
        except (ValueError, struct.error):
            continue
    chunks, swapped = [], 0
    for n, c in mine:
        best = pick_version(c, versions.get(n, []), favour, side)
        swapped += best is not c
        chunks.append(best)
    if not swapped:
        return None, 0
    body = struct.pack('<IIIHH', 1, 4, ver, len(chunks), device) + b''.join(chunks) + \
        (ext or struct.pack('<III', 3, 0, ver))
    return struct.pack('<III', 0x16, len(body), ver) + body, swapped


def main(argv):
    base = None
    prefer_dirs, defer_dirs, keep_tex = set(), set(), set()
    for opt, into in (('--prefer-dir', prefer_dirs), ('--defer-dir', defer_dirs), ('--keep-tex', keep_tex)):
        while opt in argv:
            i = argv.index(opt)
            into.add(argv[i + 1] if opt == '--keep-tex' else os.path.normpath(argv[i + 1]))
            del argv[i:i + 2]
    argv = [a for a in argv if a not in ('--strict', '--check')]
    owners_file = None
    if '--owners' in argv:
        i = argv.index('--owners')
        owners_file = argv[i + 1]
        del argv[i:i + 2]
    replaced_file = None
    if '--replaced' in argv:
        i = argv.index('--replaced')
        replaced_file = argv[i + 1]
        del argv[i:i + 2]
    if '--img-base' in argv:
        i = argv.index('--img-base')
        base = argv[i + 1]
        del argv[i:i + 2]
    choices, favour, side = {}, 'balanced', 1024
    if '--choices' in argv:
        i = argv.index('--choices')
        try:
            for line in open(argv[i + 1], encoding='utf-8'):
                c = line.rstrip('\n').split('\t')
                if len(c) == 2 and c[0] and c[1]:
                    choices.setdefault(c[0].lower(), set()).add(os.path.normpath(c[1]))
        except OSError:
            pass
        del argv[i:i + 2]
    if '--favour' in argv:
        i = argv.index('--favour')
        favour = argv[i + 1] if argv[i + 1] in ('balanced', 'quality', 'performance') else 'balanced'
        del argv[i:i + 2]
    if '--side' in argv:
        i = argv.index('--side')
        side = int(argv[i + 1])
        del argv[i:i + 2]
    game, out, mods = argv[0], argv[1], argv[2:]

    by_path, by_name = {}, {}
    for root, _, files in os.walk(game):
        for fn in files:
            rel = os.path.relpath(os.path.join(root, fn), game)
            by_path[rel.lower()] = rel
            by_name.setdefault(fn.lower(), rel)
    main_img = main_archive(game)

    archives = {}
    def entries_of(rel):
        if rel not in archives:
            archives[rel] = img_names(os.path.join(game, rel))
        return archives[rel]

    game_imgs = sorted((rel for rel in by_path.values()
                        if rel.lower().endswith('.img') and os.path.dirname(rel).lower() == 'models'),
                       key=lambda rel: (rel != main_img, rel.lower()))
    entry_owner = {}
    for rel in game_imgs:
        for name in entries_of(rel):
            entry_owner.setdefault(name, rel)
    game_img_names = {os.path.basename(rel).lower(): rel for rel in game_imgs}

    dat_lines, named = [], {}
    for mod in mods:
        for root, dirs, files in os.walk(mod):
            dirs[:] = [d for d in dirs if not d.startswith('.')]
            for fn in files:
                if fn.startswith('.'):
                    continue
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
                            p = m.group(2).replace('\\', '/')
                            if m.group(1).upper() == 'IMG' and os.path.basename(p).lower() in game_img_names:
                                continue
                            dat_lines.append(line.strip())
                            named[os.path.basename(p).lower()] = os.path.join(*p.split('/'))

    loose = {}
    loose_all = {}
    imgs = {}
    new_img = {}
    owner = {}
    outs = {}
    whole = {}
    whole_rank = {}
    arch_files = {}
    arch_rank = {}
    arch_new = {}
    new_archives = {}
    new_names = {}

    entry_mod = {}
    preferred = {}

    sizes = {}
    spelled = {}
    cands = {}
    def claim(what, mod, src=None, slot=None, own=True):
        key = what.lower()
        owner.setdefault(key, [])
        if mod not in owner[key]:
            owner[key].append(mod)
        spelled.setdefault(key, what)
        if src is not None:
            try:
                sizes[key, mod] = src[2] if isinstance(src, tuple) else os.path.getsize(src)
            except OSError:
                pass
        if slot is not None:
            cands.setdefault(key, []).append((mod, src, slot))
        if own:
            i = what.lower().find('.img/')
            outs.setdefault(mod, set()).add(what[:i + 4] if i >= 0 else what)

    for rank, mod in enumerate(mods):
        for root, dirs, files in os.walk(mod):
            dirs[:] = [d for d in dirs if not d.startswith('.')]
            for fn in files:
                if fn.startswith('.'):
                    continue
                src = os.path.join(root, fn)
                rel = os.path.relpath(src, mod)
                low = rel.lower()
                ext = os.path.splitext(fn)[1].lower()
                parts = low.split(os.sep)
                if ext == '.img' and is_img(src):
                    game_rel = by_path.get(low) if low in by_path and by_path[low] in game_imgs else \
                        game_img_names.get(fn.lower())
                    if game_rel:
                        theirs = img_entries(src)
                        mine = img_entries(os.path.join(game, game_rel))
                        if set(mine) <= set(theirs):
                            if os.path.normpath(mod) in prefer_dirs:
                                preferred.update({n: at for n, at in theirs.items() if n.endswith('.txd')})
                            whole[game_rel] = src
                            whole_rank[game_rel] = rank
                            arch_files.pop(game_rel, None)
                            claim(game_rel, mod, src)
                            continue
                        same = 0
                        for name, at in theirs.items():
                            if os.path.normpath(mod) in prefer_dirs and name.endswith('.txd'):
                                preferred[name] = at
                            if name in mine:
                                if read_src(at).rstrip(b'\0') == read_src(mine[name]).rstrip(b'\0'):
                                    same += 1
                                    continue
                                arch_files.setdefault(game_rel, {})[name] = at
                                arch_rank[game_rel, name] = rank
                                claim(f'{game_rel}/{name}', mod, at, ('arch', game_rel, name))
                            elif os.path.splitext(name)[1] in ('.dff', '.txd', '.col', '.ifp', '.dat', '.ipl', '.rrr', '.scm'):
                                arch_new[name] = at
                                claim(f'models/macandreas.img/{name}', mod, at, ('archnew', name))
                        if same:
                            print(f'modpack: {rel}: {same} of its {len(theirs)} entries the game\'s own, left as they are')
                        continue
                    if fn.lower() in named:
                        if os.path.normpath(mod) in prefer_dirs:
                            preferred.update({n: at for n, at in img_entries(src).items() if n.endswith('.txd')})
                        new_archives[named[fn.lower()]] = src
                        new_names.update(dict.fromkeys(img_names(src), rank))
                        claim(named[fn.lower()], mod, src)
                        for name, at in img_entries(src).items():
                            game_rel = entry_owner.get(name)
                            if game_rel and os.path.basename(game_rel).lower() != 'player.img':
                                claim(f'{game_rel}/{name}', mod, at, ('newarch', name), own=False)
                        continue
                arch = next((k for k, p in enumerate(parts[:-1]) if p.endswith('.img')), None)
                if arch is not None:
                    img_rel = by_path.get(os.sep.join(parts[:arch + 1])) or by_name.get(parts[arch])
                    if os.path.normpath(mod) in prefer_dirs and ext == '.txd':
                        preferred[fn.lower()] = src
                    if img_rel and fn.lower() in entries_of(img_rel):
                        imgs.setdefault(img_rel, {})[fn.lower()] = src
                        entry_mod[img_rel, fn.lower()] = mod
                        claim(f'{img_rel}/{fn}', mod, src, ('img', img_rel, fn.lower()))
                    elif ext in ('.dff', '.txd', '.col', '.ifp', '.dat', '.ipl', '.rrr', '.scm'):
                        new_img[fn.lower()] = src
                        entry_mod[None, fn.lower()] = mod
                        claim(f'models/macandreas.img/{fn}', mod, src, ('new', fn.lower()))
                    continue
                if ext in SKIP_EXT or fn.lower() == 'desktop.ini':
                    continue
                if low in by_path:
                    loose[by_path[low]] = src
                    loose_all.setdefault(by_path[low], []).append(src)
                    claim(by_path[low], mod, src, ('loose', by_path[low]))
                elif fn.lower() in named:
                    loose[named[fn.lower()]] = src
                    loose_all.setdefault(named[fn.lower()], []).append(src)
                    claim(named[fn.lower()], mod, src, ('loose', named[fn.lower()]))
                elif fn.lower() in by_name:
                    loose[by_name[fn.lower()]] = src
                    loose_all.setdefault(by_name[fn.lower()], []).append(src)
                    claim(by_name[fn.lower()], mod, src, ('loose', by_name[fn.lower()]))
                elif fn.lower() in entry_owner:
                    img_rel = entry_owner[fn.lower()]
                    if os.path.normpath(mod) in prefer_dirs and ext == '.txd':
                        preferred[fn.lower()] = src
                    imgs.setdefault(img_rel, {})[fn.lower()] = src
                    entry_mod[img_rel, fn.lower()] = mod
                    claim(f'{img_rel}/{fn}', mod, src, ('img', img_rel, fn.lower()))
                elif parts[:2] == ['models', 'txd']:
                    loose[rel] = src
                    claim(rel, mod, src, ('loose', rel))
                elif ext in ('.dff', '.txd', '.ifp', '.col'):
                    if os.path.normpath(mod) in prefer_dirs and ext == '.txd':
                        preferred[fn.lower()] = src
                    new_img[fn.lower()] = src
                    entry_mod[None, fn.lower()] = mod
                    claim(f'models/macandreas.img/{fn}', mod, src, ('new', fn.lower()))
                elif parts[0] in ('data', 'models', 'audio', 'anim', 'text', 'movies'):
                    loose[rel] = src
                    claim(rel, mod, src, ('loose', rel))
                else:
                    print(f'modpack: left out {rel}')

    for key in [k for k, cs in cands.items() if len(owner[k]) == 1 and all(c[2][0] == 'newarch' for c in cs)]:
        del cands[key], owner[key]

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

    rank_of_mod = {m: r for r, m in enumerate(mods)}
    unhide, force_hide, chose = set(), set(), {}
    def drop(slot, src):
        kind, at = slot[0], slot[1:]
        if kind == 'loose':
            if loose.get(at[0]) == src:
                del loose[at[0]]
            if src in loose_all.get(at[0], []):
                loose_all[at[0]].remove(src)
        elif kind in ('img', 'arch'):
            table = (imgs if kind == 'img' else arch_files).get(at[0], {})
            if table.get(at[1]) == src:
                del table[at[1]]
        elif kind in ('new', 'archnew'):
            table = new_img if kind == 'new' else arch_new
            if table.get(at[0]) == src:
                del table[at[0]]
        elif kind == 'newarch':
            unhide.add(at[0])
    def put(slot, src, mod):
        kind, at = slot[0], slot[1:]
        if kind == 'loose':
            loose[at[0]] = src
            loose_all[at[0]] = [src]
        elif kind == 'img':
            imgs.setdefault(at[0], {})[at[1]] = src
            entry_mod[at[0], at[1]] = mod
        elif kind == 'arch':
            arch_files.setdefault(at[0], {})[at[1]] = src
            arch_rank[at[0], at[1]] = rank_of_mod.get(mod, -1)
        elif kind == 'new':
            new_img[at[0]] = src
            entry_mod[None, at[0]] = mod
        elif kind == 'archnew':
            arch_new[at[0]] = src
        elif kind == 'newarch':
            unhide.discard(at[0])
            force_hide.add(at[0])
    for key, want in sorted(choices.items()):
        cs = cands.get(key, [])
        pick = [c for c in cs if os.path.normpath(c[0]) in want]
        if not pick or len({c[0] for c in cs}) < 2:
            continue
        w = pick[-1]
        for c in cs:
            if c is not w:
                drop(c[2], c[1])
        put(w[2], w[1], w[0])
        chose[key] = w[0]
        owner[key] = [m for m in owner[key] if m != w[0]] + [w[0]]
    if chose:
        print(f'modpack: {len(chose)} files as you chose them (of {len(choices)} chosen)')

    mdir = None
    def beside(name):
        nonlocal mdir
        if mdir is None:
            mdir = tempfile.mkdtemp(prefix='modpack-txd-', dir=os.path.dirname(os.path.abspath(out)))
            atexit.register(shutil.rmtree, mdir, True)
        return os.path.join(mdir, name.replace(os.sep, '_'))

    if defer_dirs and preferred:
        kept = dropped = files = 0
        for table, key in [(imgs[r], r) for r in imgs] + [(new_img, None)]:
            for name, src in list(table.items()):
                mod = entry_mod.get((key, name))
                if not name.endswith('.txd') or mod is None or os.path.normpath(mod) not in defer_dirs \
                        or name not in preferred or f'{key or "models/macandreas.img"}/{name}'.lower() in chose:
                    continue
                try:
                    data, own, same = merge_txd(read_src(preferred[name]), read_src(src), {k.lower() for k in keep_tex})
                except (ValueError, struct.error) as e:
                    print(f'modpack: {name}: not merged ({e})')
                    continue
                dst = beside(f'{key or "macandreas.img"}-{name}')
                open(dst, 'wb').write(data)
                table[name] = dst
                kept += own
                dropped += same
                files += 1
        if files:
            print(f'modpack: {files} texture dictionaries with a preferred pack\'s textures: {dropped} of the mods\' '
                  f'textures left for the pack\'s, {kept} of their own kept')

    def rank_in(rel, n):
        return arch_rank[rel, n] if n in arch_files.get(rel, {}) else whole_rank.get(rel, -1)
    def left_hidden(rel, n):
        return rel in game_imgs and os.path.basename(rel).lower() != 'player.img' and (
            n in force_hide or (n in new_names and n not in imgs.get(rel, {}) and n not in unhide
                                and new_names[n] > rank_in(rel, n)))
    def used(cs):
        kinds = {c[2][0] for c in cs}
        n = cs[0][2][-1]
        if 'loose' in kinds:
            p = next(c[2][1] for c in cs if c[2][0] == 'loose')
            return (loose, p, loose[p]) if p in loose else None
        if kinds & {'new', 'archnew'}:
            for table in (new_img, arch_new):
                if n in table:
                    return table, n, table[n]
            return None
        rel = next((c[2][1] for c in cs if c[2][0] in ('img', 'arch')), None) or entry_owner.get(n)
        if n in imgs.get(rel, {}):
            return imgs[rel], n, imgs[rel][n]
        if left_hidden(rel, n):
            src = next((c[1] for c in reversed(cs) if c[2][0] == 'newarch'), None)
            return (None, (rel, n), src) if src else None
        if n in arch_files.get(rel, {}):
            return arch_files[rel], n, arch_files[rel][n]
        return None
    mixed = swapped_all = 0
    for key, cs in sorted(cands.items()):
        if not key.endswith('.txd') or key in chose or len({c[0] for c in cs}) < 2:
            continue
        u = used(cs)
        if not u:
            continue
        table, name, src = u
        try:
            data, swapped = mix_txd(read_src(src), [read_src(c[1]) for c in cs if c[1] != src], favour, side)
        except (ValueError, struct.error, OSError) as e:
            print(f'modpack: {key}: not mixed ({e})')
            continue
        if not data:
            continue
        dst = beside(f'mixed-{key}'.replace('/', '_'))
        open(dst, 'wb').write(data)
        if table is None:
            rel, n = name
            imgs.setdefault(rel, {})[n] = dst
            unhide.add(n)
            force_hide.discard(n)
        else:
            table[name] = dst
        mixed += 1
        swapped_all += swapped
    if mixed:
        print(f'modpack: {favour}: {swapped_all} textures in {mixed} dictionaries several mods give in another mod\'s '
              f'version')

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
        clone(src, dst)
    if merged:
        print(f'modpack: {merged} map files several mods change, merged ({conflicts} definitions two mods '
              f'change differently: the later one\'s kept)')
    for rel, src in new_archives.items():
        clone(src, os.path.join(out, rel))
    entries = hid = 0
    for rel in game_imgs + [r for r in imgs if r not in game_imgs]:
        files = dict(arch_files.get(rel, {}))
        files.update(imgs.get(rel, {}))
        def rank_of(n):
            return arch_rank[rel, n] if n in arch_files.get(rel, {}) else whole_rank.get(rel, -1)
        hide = {n for n in entries_of(rel) if n in force_hide or (n in new_names and n not in imgs.get(rel, {})
                                                                  and n not in unhide and new_names[n] > rank_of(n))} \
            if rel in game_imgs and os.path.basename(rel).lower() != 'player.img' else set()
        for n in hide:
            files.pop(n, None)
        if not files and not hide and rel not in whole:
            continue
        src = whole.get(rel) or (base if (base and rel == main_img and os.path.exists(base)) else os.path.join(game, rel))
        entries += patch_img(src, os.path.join(out, rel), files, hide)
        hid += len(hide)
    if hid:
        print(f'modpack: {hid} entries of the game\'s archives hidden: a mod\'s archive has them')
    new_img = {**arch_new, **new_img}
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
    if replaced_file:
        def game_size(key):
            i = key.find('.img/')
            if i >= 0:
                arch, name = key[:i + 4], key[i + 5:]
                rel = by_path.get(arch)
                if rel and rel in game_imgs:
                    e = game_entries.setdefault(rel, img_entries(os.path.join(game, rel)))
                    return e[name][2] if name in e else None
                return None
            rel = by_path.get(key)
            return os.path.getsize(os.path.join(game, rel)) if rel else None
        game_entries = {}
        with open(replaced_file, 'w', encoding='utf-8') as f:
            for key in sorted(owner):
                g = game_size(key)
                cells = [spelled.get(key, key), '-' if g is None else str(g)]
                for mod in owner[key]:
                    sz = sizes.get((key, mod))
                    cells += [mod, '-' if sz is None else str(sz)]
                f.write('\t'.join(cells) + '\n')
    if owners_file:
        with open(owners_file, 'w', encoding='utf-8') as f:
            for mod, files in outs.items():
                for rel in sorted(files):
                    f.write(f'{mod}\t{rel}\n')
    print(f'modpack: {len(loose)} files, {entries} archive entries, {len(new_img)} new entries, '
          f'{len(dat_lines)} data list lines -> {out}')


if __name__ == '__main__':
    if len(sys.argv) >= 3 and sys.argv[1] == '--relayout':
        for img in sys.argv[2:]:
            if relayout(img):
                print(f'modpack: {img}: its data laid out in its directory\'s order')
        sys.exit(0)
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    main(sys.argv[1:])
