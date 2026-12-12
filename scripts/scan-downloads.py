#!/usr/bin/env python3
"""Finds the mods MacAndreas installs in the folders downloads land in.

    scripts/scan-downloads.py [--catalog FILE] [--mods DIR]... [--cache DIR] [--state FILE] [DIR...]

Each archive (.zip, .7z, .rar) anywhere in DIR, up to four folders down
(default: ~/Downloads), whose name matches a mod of the catalog
(packaging/mod-sources.tsv, and each --mods folder's mods: the
catalogue's <id>.json files with a download match, which win for their
pack) is put in the packs cache under the name its
install recipe expects (scripts/make-packs.sh), as an APFS clone where the
disk allows: the download itself stays where it is. Only names are read
to match; nothing else in those folders is opened. A file still arriving
(modified in the last few seconds, or a browser's partial download) waits
for the next scan. What was taken from where is kept in STATE.

Each cached mod's version is kept in the cache's versions.json (shown by
MacAndreas): from its readme ("Version: v2.0.2", as MixMods writes it),
else from its archive's name (ginputsa-1.11.zip). Reading the readme opens
that mod's archive (7zz), only for its text files.

Prints JSON: {"found": [{"pack", "title", "file", "new"}...], "broken":
[{"pack", "title", "file", "size", "why"}...]}, "new" when the cache got the
file in this scan (a mod to install); "broken": a mod with none found or
cached, whose newest file with its name is no archive ("why": "empty", a
few bytes ("short"), or something else, often a web page ("other")): a
download that didn't finish, said so MacAndreas can ask for it again.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time

ARCHIVES = ('.zip', '.7z', '.rar')
PARTIAL = ('.download', '.crdownload', '.part', '.partial', '.tmp')


def load_catalog(path):
    rows = []
    for line in open(path, encoding='utf-8'):
        if not line.strip() or line.startswith('#'):
            continue
        cols = line.rstrip('\n').split('\t')
        if len(cols) < 5:
            continue
        pack, cache, match, page, title = cols[:5]
        rows.append({'pack': pack, 'cache': cache, 'match': re.compile(match, re.I), 'page': page, 'title': title})
    return rows


def load_mods(dirs, rows):
    """The catalogue's mods with a download match (catalog/README.md), over
    the catalog's rows for the same pack; a pack it alone has comes last."""
    by_pack = {r['pack']: i for i, r in enumerate(rows)}
    for d in dirs:
        try:
            names = sorted(os.listdir(d))
        except OSError:
            continue
        for n in names:
            if not n.endswith('.json'):
                continue
            try:
                m = json.load(open(os.path.join(d, n), encoding='utf-8'))
                dl = m.get('download') or {}
                if not isinstance(dl, dict) or not dl.get('match'):
                    continue
                pack = m.get('pack') or str(m['id']).lower()
                old = rows[by_pack[pack]] if pack in by_pack else None
                cache = dl.get('cache') or (old['cache'] if old else pack)
                row = {'pack': pack, 'cache': cache.lower(), 'match': re.compile(dl['match'], re.I),
                       'page': m.get('link', ''), 'title': m.get('title', pack)}
            except (OSError, ValueError, KeyError, TypeError, AttributeError, re.error):
                continue
            if pack in by_pack:
                rows[by_pack[pack]] = row
            else:
                by_pack[pack] = len(rows)
                rows.append(row)
    return rows


SIGNATURES = (b'PK\x03\x04', b'7z\xbc\xaf\x27\x1c', b'Rar!\x1a\x07', b'MZ')


def is_archive(path):
    """A real archive by its first bytes (a failed download is often a few
    bytes or a web page with an archive's name)."""
    try:
        with open(path, 'rb') as f:
            head = f.read(8)
    except OSError:
        return False
    return any(head.startswith(sig) for sig in SIGNATURES)


MAX_DEPTH = 4
SKIP_DIRS = ('.app', '.bundle', '.framework', '.photoslibrary')


MIN_ARCHIVE = 32


def broken_why(path, st):
    """Why a file named as an archive is none: None when it is one."""
    if st.st_size == 0:
        return 'empty'
    if st.st_size >= MIN_ARCHIVE and is_archive(path):
        return None
    return 'short' if st.st_size < 1024 else 'other'


def candidates(dirs):
    """The files named as archives anywhere in each folder, MAX_DEPTH
    folders down at most (hidden folders, apps and browsers' partial
    downloads left out), with why each is no archive (None: it is one)."""
    now = time.time()
    for d in dirs:
        if not os.path.isdir(d):
            continue
        base = d.rstrip(os.sep).count(os.sep)
        for folder, subdirs, names in os.walk(d):
            if folder.count(os.sep) - base >= MAX_DEPTH:
                subdirs[:] = []
            subdirs[:] = sorted(n for n in subdirs if not n.startswith('.')
                                and not n.lower().endswith(PARTIAL + SKIP_DIRS))
            for n in sorted(names):
                p = os.path.join(folder, n)
                low = n.lower()
                if n.startswith('.') or not low.endswith(ARCHIVES) or not os.path.isfile(p):
                    continue
                try:
                    st = os.stat(p)
                except OSError:
                    continue
                if now - st.st_mtime < 5:
                    continue
                yield p, st, broken_why(p, st)


README_VERSION = [
    re.compile(r'(?im)^[\s\-=*]*vers(?:ion|ão|ia)\s*[:\-]?\s*v?\s*([0-9]+(?:\.[0-9]+)+[a-z]?)\b'),
    re.compile(r'(?i)\bv(?:er(?:sion)?)?\.?\s?([0-9]+\.[0-9]+(?:\.[0-9]+)*[a-z]?)\b'),
]
NAME_VERSION = re.compile(r'(?i)(?<![0-9.])v?([0-9]{1,3}\.[0-9]+(?:\.[0-9]+)*[a-z]?)(?![0-9])')


def seven_zip():
    for p in ('/opt/homebrew/bin/7zz', '/usr/local/bin/7zz', shutil.which('7zz') or ''):
        if p and os.access(p, os.X_OK):
            return p
    return None


def version_of(archive, title):
    """A mod's version: its readme's ("Version: 2.0.2", "v2.0.2"), else its
    own name followed by one in the readme or the archive's folders
    ("GInputSA 1.11", "VehDeform1.3c/"), else its archive name's; '' if none."""
    word = re.escape(re.split(r'[\s(:]', title.strip())[0]) if title.strip() else None
    own = re.compile(rf'(?i)\b{word}\s*[-_]?\s*v?([0-9]+\.[0-9]+(?:\.[0-9]+)*[a-z]?)\b') if word else None
    sz = seven_zip()
    if sz:
        try:
            r = subprocess.run([sz, 'e', '-so', '-plibertycity', archive, '*.txt', '*.TXT', '*.md', '-r'],
                               capture_output=True, timeout=60)
            text = r.stdout[:4 << 20].decode('utf-8', 'replace')
            for pat in README_VERSION:
                m = pat.search(text)
                if m:
                    return m.group(1)
            listing = subprocess.run([sz, 'l', '-ba', '-plibertycity', archive], capture_output=True,
                                     timeout=60).stdout.decode('utf-8', 'replace')
            for where in (text, listing):
                m = own.search(where) if own else None
                if m:
                    return m.group(1)
        except (OSError, subprocess.TimeoutExpired):
            pass
    m = NAME_VERSION.search(os.path.basename(archive))
    return m.group(1) if m else ''


def update_versions(cache, rows):
    """versions.json: each catalog mod's cached archive -> its version
    (looked up once per archive: name and size)."""
    path = os.path.join(cache, 'versions.json')
    try:
        known = json.load(open(path))
    except (OSError, ValueError):
        known = {}
    changed = False
    names = os.listdir(cache)
    for r in rows:
        for n in names:
            if not n.lower().startswith(r['cache']) or not n.lower().endswith(ARCHIVES):
                continue
            p = os.path.join(cache, n)
            key = f'{n}:{os.path.getsize(p)}'
            if known.get(r['pack'], {}).get('key') != key:
                known[r['pack']] = {'key': key, 'version': version_of(p, r['title'])}
                changed = True
    if changed:
        json.dump(known, open(path + '.tmp', 'w'), indent=1, sort_keys=True)
        os.replace(path + '.tmp', path)


def clone(src, dst):
    tmp = dst + '.partial'
    if subprocess.run(['cp', '-c', src, tmp], capture_output=True).returncode != 0:
        shutil.copyfile(src, tmp)
    os.replace(tmp, dst)


def main(argv):
    home = os.path.expanduser('~')
    here = os.path.dirname(os.path.abspath(__file__))
    catalog = os.path.join(here, '..', 'packaging', 'mod-sources.tsv')
    cache = os.path.join(home, 'Library/Caches/MacAndreas/packs')
    state_path = os.path.join(home, 'Library/Application Support/MacAndreas/downloads.json')
    dirs = []
    mods = []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == '--mods' and i + 1 < len(argv):
            mods.append(os.path.expanduser(argv[i + 1]))
            i += 2
            continue
        if a in ('--catalog', '--cache', '--state') and i + 1 < len(argv):
            v = os.path.expanduser(argv[i + 1])
            if a == '--catalog':
                catalog = v
            elif a == '--cache':
                cache = v
            else:
                state_path = v
            i += 2
            continue
        dirs.append(os.path.expanduser(a))
        i += 1
    dirs = dirs or [os.path.join(home, 'Downloads')]
    rows = load_mods(mods, load_catalog(catalog))
    os.makedirs(cache, exist_ok=True)
    try:
        state = json.load(open(state_path))
    except (OSError, ValueError):
        state = {}

    newest, failed = {}, {}
    for path, st, why in candidates(dirs):
        name = os.path.basename(path)
        row = next((r for r in rows if r['match'].search(name)), None)
        into = failed if why else newest
        if row and (row['pack'] not in into or st.st_mtime > into[row['pack']][1].st_mtime):
            into[row['pack']] = (path, st, row, why)

    found = {}
    for path, st, row, _ in newest.values():
        name = os.path.basename(path)
        ext = os.path.splitext(name)[1].lower()
        dst = os.path.join(cache, row['cache'] + ext)
        cached = [os.path.join(cache, n) for n in os.listdir(cache)
                  if n.lower().startswith(row['cache']) and n.lower().endswith(ARCHIVES)]
        new = not any(os.path.getsize(c) == st.st_size for c in cached)
        if new:
            for c in cached:
                os.remove(c)
            clone(path, dst)
        prev = found.get(row['pack'])
        if not prev or new:
            found[row['pack']] = {'pack': row['pack'], 'title': row['title'], 'file': name, 'new': new}
        state[path] = {'size': st.st_size, 'mtime': int(st.st_mtime), 'pack': row['pack'],
                       'cache': os.path.basename(dst)}

    for path in list(state):
        row = next((r for r in rows if r['match'].search(os.path.basename(path))), None)
        if not isinstance(state[path], dict) or not row or row['pack'] != state[path].get('pack'):
            del state[path]

    broken = []
    for path, st, row, why in failed.values():
        if row['pack'] in newest or any(n.lower().startswith(row['cache']) and n.lower().endswith(ARCHIVES)
                                        for n in os.listdir(cache)):
            continue
        broken.append({'pack': row['pack'], 'title': row['title'], 'file': os.path.basename(path),
                       'size': st.st_size, 'why': why})

    update_versions(cache, rows)
    os.makedirs(os.path.dirname(state_path), exist_ok=True)
    tmp = state_path + '.tmp'
    json.dump(state, open(tmp, 'w'), indent=1, sort_keys=True)
    os.replace(tmp, state_path)
    json.dump({'found': sorted(found.values(), key=lambda f: f['pack']),
               'broken': sorted(broken, key=lambda f: f['pack'])}, sys.stdout)
    print()


if __name__ == '__main__':
    main(sys.argv[1:])
