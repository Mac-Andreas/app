#!/usr/bin/env python3
"""A file you chose for a mod (the Mods tab's Select File, for a mod not
found in Downloads): checked to be that mod's, then put in the packs cache
as the download scanner would have (scripts/scan-downloads.py).

    scripts/select-download.py --pack PACK [--mods DIR]... [--catalog FILE]
                               [--cache DIR] [--recipes make-packs.sh] [--force] FILE

The scanner goes by a download's name. A file chosen by hand may be named
anything, so this one goes by what is in it: the archive's list of files
(nothing is unpacked) against what the mod's install recipe looks for in
it (scripts/make-packs.sh: the files and folders its recipe names; a CLEO
mod's folder or scripts), and against the mod's name. --test: every mod
whose archive is in the cache, against its own pack and another's.

Prints one JSON object:
  {"ok": true, "pack", "title", "cache": the name it has in the cache, "by": "contents" | "name"}
  {"ok": false, "pack", "title", "why": "missing" | "not-archive" | "unreadable" | "other-mod" | "unsure",
   "wanted": [what its recipe looks for]}
"unsure": nothing in it says it is this mod, and nothing says it isn't (a
recipe with nothing distinctive): --force puts it in anyway (MacAndreas
asks first). "other-mod": its recipe's files aren't in it: never put in.
Exit 0 put in, 2 not.
"""
import fnmatch
import importlib.util
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def scanner():
    spec = importlib.util.spec_from_file_location('scan_downloads', os.path.join(HERE, 'scan-downloads.py'))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def entries(archive, seven):
    """The archive's file and folder names (forward slashes), or None: from
    the first of bsdtar, 7zz and lsar that reads it whole (a solid RAR stops
    bsdtar after a name or two), else the longest list any gave."""
    best = None
    lsar = next((p for p in ('/opt/homebrew/bin/lsar', '/usr/local/bin/lsar') if os.access(p, os.X_OK)), None)
    for cmd in (['/usr/bin/bsdtar', '-tf', archive], [seven, 'l', '-ba', '-slt', archive] if seven else None,
                [lsar, archive] if lsar else None):
        if not cmd:
            continue
        try:
            r = subprocess.run(cmd, capture_output=True, timeout=120)
        except (OSError, subprocess.TimeoutExpired):
            continue
        text = r.stdout.decode('utf-8', 'replace')
        if cmd[0].endswith('bsdtar'):
            names = [l.strip() for l in text.split('\n') if l.strip()]
        elif cmd[0].endswith('lsar'):
            names = [l.strip() for l in text.split('\n')[1:] if l.strip()]
        else:
            names = [l[7:].strip() for l in text.split('\n') if l.startswith('Path = ')]
        names = [n.replace('\\', '/').rstrip('/') for n in names]
        if names and r.returncode == 0:
            return names
        if names and (best is None or len(names) > len(best)):
            best = names
    return best


WEAK = re.compile(r'^\*?\.?[a-z0-9]{0,5}$|^\*\.[a-z0-9]+$|^cleo$|^data$|^models$|^\*$', re.I)


def recipe_wants(recipes, cache):
    """What the recipe for a cache name looks for in its archive: (strong
    patterns, weak ones), each (kind 'name'|'path', glob). Strong: the file
    its recipe finds the mod by (dir_of), a CLEO mod's folder. Weak: what
    its recipe's other searches name (often anybody's: "*models/*"): they
    can say a file isn't the mod, not that it is."""
    try:
        text = open(recipes, encoding='utf-8').read()
    except OSError:
        return [], []
    strong, weak = [], []

    def add(kind, pat, soft=False):
        pat = pat.rstrip(')').strip('"\'')
        if not pat or '$' in pat:
            return
        whole = '*' not in pat and '?' not in pat and '.' in pat and len(pat) >= 10
        (weak if (soft and not whole) or WEAK.match(pat) else strong).append((kind, pat))

    m = re.search(r'^CLEO_MODS="(.*?)"', text, re.S | re.M)
    for line in (m.group(1).split('\n') if m else []):
        f = line.split('|')
        if len(f) >= 3 and cache.startswith(f[0]):
            if f[2].strip() != '.':
                add('path', '*' + f[2].strip().split('/')[-1] + '*')
            add('name', '*.cs')
    blocks = list(re.finditer(r'^    ([^\n()]*\*)\)(.*?)^      ;;', text, re.S | re.M))
    for b in blocks:
        pats = [p.strip() for p in b.group(1).split('|')]
        if pats == ['*'] or not any(fnmatch.fnmatch(cache, p) for p in pats):
            continue
        body = b.group(2)
        for name in re.findall(r'dir_of "\$a" ("[^"]+"|\'[^\']+\'|\S+)', body):
            add('name', name)
        for flag, pat in re.findall(r'-(i?name|i?path) ("[^"]+"|\'[^\']+\'|[^\s|)]+)', body):
            add('path' if 'path' in flag else 'name', pat, soft=True)
        break
    return strong, weak


def has(names, kind, pat):
    pat = pat.lower()
    for n in names:
        low = n.lower()
        if kind == 'name':
            if any(fnmatch.fnmatch(part, pat) for part in low.split('/')):
                return True
        elif fnmatch.fnmatch(low, pat) or fnmatch.fnmatch('/' + low, pat) or fnmatch.fnmatch(low + '/', pat):
            return True
    return False


def judge(row, archive, names, recipes):
    """('contents' | 'name' | 'other-mod' | 'unsure', what the recipe wants)."""
    strong, weak = recipe_wants(recipes, row['cache'])
    wanted = [p for _, p in strong]
    named = bool(row['match'].search(os.path.basename(archive))) or any(row['match'].search(n) for n in names)
    if strong:
        if any(has(names, k, p) for k, p in strong):
            return 'contents', wanted
        return ('unsure' if any(has(names, k, p) for k, p in weak) else 'other-mod'), wanted
    if weak and not any(has(names, k, p) for k, p in weak):
        return 'other-mod', [p for _, p in weak]
    return ('name' if named else 'unsure'), [p for _, p in weak]


def main(argv):
    scan = scanner()
    home = os.path.expanduser('~')
    catalog = os.path.join(HERE, '..', 'packaging', 'mod-sources.tsv')
    cache = os.path.join(home, 'Library/Caches/MacAndreas/packs')
    recipes = os.path.join(HERE, 'make-packs.sh')
    mods, pack, force, test, files = [], None, False, False, []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ('--mods', '--catalog', '--cache', '--recipes', '--pack') and i + 1 < len(argv):
            v = argv[i + 1]
            if a == '--mods':
                mods.append(os.path.expanduser(v))
            elif a == '--catalog':
                catalog = os.path.expanduser(v)
            elif a == '--cache':
                cache = os.path.expanduser(v)
            elif a == '--recipes':
                recipes = os.path.expanduser(v)
            else:
                pack = v
            i += 2
            continue
        if a == '--force':
            force = True
        elif a == '--test':
            test = True
        else:
            files.append(os.path.expanduser(a))
        i += 1
    rows = scan.load_mods(mods, scan.load_catalog(catalog))
    seven = scan.seven_zip()

    if test:
        have = []
        for r in rows:
            f = next((os.path.join(cache, n) for n in sorted(os.listdir(cache))
                      if n.lower().startswith(r['cache']) and n.lower().endswith(scan.ARCHIVES)), None)
            if f:
                have.append((r, f, entries(f, seven)))
        bad = 0
        for k, (r, f, names) in enumerate(have):
            if names is None:
                print(f"{r['pack']}: unreadable {os.path.basename(f)}")
                bad += 1
                continue
            own, wanted = judge(r, f, names, recipes)
            other_row = have[(k + 1) % len(have)][0]
            other, _ = judge(other_row, '/x/chosen-file' + os.path.splitext(f)[1], names, recipes)
            line = f"{r['pack']:16} own: {own:9} as {other_row['pack']}: {other:9} wants {wanted[:3]}"
            if own not in ('contents', 'name', 'unsure') or other in ('contents', 'name'):
                bad += 1
                line += '   <-- WRONG'
            print(line)
        print(f'{len(have)} mods, {bad} wrong')
        return 1 if bad else 0

    row = next((r for r in rows if r['pack'] == pack), None)
    if not row or len(files) != 1:
        print(json.dumps({'ok': False, 'pack': pack, 'why': 'missing'}))
        return 2
    path = files[0]
    out = {'ok': False, 'pack': pack, 'title': row['title'], 'wanted': []}
    try:
        st = os.stat(path)
    except OSError:
        out['why'] = 'missing'
        print(json.dumps(out))
        return 2
    if not path.lower().endswith(scan.ARCHIVES) or scan.broken_why(path, st):
        out['why'] = 'not-archive'
        print(json.dumps(out))
        return 2
    names = entries(path, seven)
    if names is None:
        out['why'] = 'unreadable'
        print(json.dumps(out))
        return 2
    verdict, wanted = judge(row, path, names, recipes)
    out['wanted'] = wanted[:6]
    if verdict == 'other-mod' or (verdict == 'unsure' and not force):
        out['why'] = verdict
        print(json.dumps(out))
        return 2
    os.makedirs(cache, exist_ok=True)
    ext = os.path.splitext(path)[1].lower()
    dst = os.path.join(cache, row['cache'] + ext)
    for n in os.listdir(cache):
        if n.lower().startswith(row['cache']) and n.lower().endswith(scan.ARCHIVES):
            os.remove(os.path.join(cache, n))
    scan.clone(path, dst)
    scan.update_versions(cache, rows)
    print(json.dumps({'ok': True, 'pack': pack, 'title': row['title'], 'cache': os.path.basename(dst),
                      'by': 'name' if verdict == 'unsure' else verdict}))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
