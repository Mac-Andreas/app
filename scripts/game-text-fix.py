#!/usr/bin/env python3
"""Corrections to the game's text as translated on the player's Mac.

  scripts/game-text-fix.py <language.json>... --game <game folder> [--packs <dist/packs>]

Each file (~/Library/Application Support/MacAndreas/game-languages/<code>.json,
as scripts/gxt.py language writes it) is corrected in place, by
packaging/game-text-fixes.json:

- vehicle names (the game names data/vehicles.ide gives, the game's and any
  mod's in the packs): names, not words (a translator made the Rancher a
  "farm owner", the Buffalo an animal). Spelled out as the fixes give them
  for the file's language; else taken out, so the game's English shows.
- texts, by key, per language and table (WASTED, a translator's "unnecessary").

Run again it changes nothing more. Prints what it changed.
"""

import argparse
import glob
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gxt

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FIXES = os.path.join(ROOT, 'packaging', 'game-text-fixes.json')


def vehicle_names(paths):
    """The game names (the sixth field) of every cars line in these vehicles.ide files."""
    names = set()
    for path in paths:
        section = None
        try:
            lines = open(path, encoding='latin1').read().splitlines()
        except OSError:
            continue
        for line in lines:
            line = line.split('#')[0].strip()
            if not line:
                continue
            if line.lower() in ('cars', 'end'):
                section = line.lower()
                continue
            if section == 'cars':
                f = [x.strip() for x in line.split(',')]
                if len(f) >= 6 and f[5] and f[5].lower() not in ('null', 'van', 'wayfarer'):
                    names.add(f[5].upper())
    return names


def ide_files(game, packs):
    out = glob.glob(os.path.join(game, 'data', 'vehicles.ide')) + glob.glob(os.path.join(game, 'DATA', 'vehicles.ide'))
    if packs:
        for root, _, files in os.walk(packs):
            out += [os.path.join(root, f) for f in files if f.lower() == 'vehicles.ide']
    return out


def key(name):
    return '0x%08X' % gxt.key_hash(name)


def fix(path, names, fixes):
    doc = json.load(open(path, encoding='utf-8'))
    code = doc.get('language') or os.path.basename(path)[:-5]
    tables = doc.setdefault('tables', {})
    main = tables.get('MAIN', {})
    spelled = fixes.get('names', {}).get(code, {})
    changed = 0
    for name in sorted(names):
        k = key(name)
        want = spelled.get(name)
        if want:
            if main.get(k) != want:
                main[k] = want
                changed += 1
        elif k in main:
            del main[k]
            changed += 1
    if main:
        tables['MAIN'] = main
    for table, rows in fixes.get('texts', {}).get(code, {}).items():
        t = tables.setdefault(table, {})
        for name, text in rows.items():
            k = key(name)
            if t.get(k) != text:
                t[k] = text
                changed += 1
    if changed:
        part = path + '.part'
        with open(part, 'w', encoding='utf-8') as f:
            json.dump(doc, f, ensure_ascii=False, indent=1)
            f.write('\n')
        os.replace(part, path)
    print(f'{os.path.basename(path)}: {changed} texts corrected ({len(names)} vehicle names)')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('files', nargs='+')
    ap.add_argument('--game', required=True)
    ap.add_argument('--packs')
    a = ap.parse_args()
    fixes = json.load(open(FIXES, encoding='utf-8'))
    names = vehicle_names(ide_files(a.game, a.packs))
    for path in a.files:
        if os.path.isfile(path):
            fix(path, names, fixes)


if __name__ == '__main__':
    main()
