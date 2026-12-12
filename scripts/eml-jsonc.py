#!/usr/bin/env python3
"""ImVehFt's siren settings (.eml) as ModelExtras's per-model settings
(<model id>.jsonc), converted as ModelExtras converts them itself
(src/features/core/fileconverter.cpp at v3.1: Parse_EmlToMemory,
Convert_EmlToJsonc), when the mod is installed: ModelExtras converts an .eml
it finds in its data folder on its first run, writing the .jsonc beside it
and moving the .eml into data/backup, and in MacAndreas that folder is in
the game's app.

    scripts/eml-jsonc.py OUT_DIR EML...

An OUT_DIR/<id>.jsonc there already (the mod's own settings for that
model: its gauges, say) is kept but for its "sirens" and "metadata", which
the .eml's replace, as ModelExtras does. Prints what it made.
"""
import json
import os
import re
import sys


def color(t):
    try:
        if len(t) == 3:
            return int(re.match(r'[-+]?\d+', t).group(0))
        return int(t, 16)
    except (ValueError, AttributeError):
        return 0


def leading_int(t):
    m = re.match(r'[-+]?\d+', t)
    return int(m.group(0)) if m else None


def leading_float(t):
    m = re.match(r'[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?', t)
    return float(m.group(0)) if m else None


def parse(path):
    """(model id, {"metadata", "sirens"}) of an .eml, or None."""
    lines = open(path, encoding='latin-1').read().splitlines()
    model, i = None, 0
    while i < len(lines):
        line = lines[i]
        i += 1
        if not line or line[0] == '#':
            continue
        toks = line.split()
        model = leading_int(toks[0]) if toks else None
        break
    if not model or model <= 0:
        return None
    states = {}
    for line in lines[i:]:
        if not line or line[0] == '#':
            continue
        t = line.split()
        try:
            lid, _parent = int(t[0]), int(t[1])
            r, g, b, a = (color(x) for x in t[2:6])
            typ = int(t[6])
            size, shadow, flash = float(t[7]), float(t[8]), float(t[9])
            switches, starting = int(t[10]), int(t[11])
        except (IndexError, ValueError):
            continue
        pattern, count = [], 0
        for x in t[12:12 + max(switches, 0)]:
            val = leading_int(x)
            if val is None or val < 0:
                continue
            ms = val - count if val >= count else 0
            count = val
            if ms:
                pattern.append(ms)
        if count == 0 or count > 64553:
            starting, pattern = 1, []
        states[str(lid)] = {
            'size': size,
            'color': {'red': r, 'green': g, 'blue': b, 'alpha': a},
            'state': starting,
            'pattern': pattern,
            'shadow': {'angleoffset': 180.0 if typ == 1 else 0.0, 'size': shadow / 1.5,
                       'type': 'pointlight' if typ in (2, 4) else 'round'},
            'inertia': flash / 100.0,
            'type': 'directional' if typ == 0 else ('inversed-directional' if typ == 1 else 'non-directional'),
        }
    return model, {'metadata': {'author': 'Unknown', 'desc': 'Converted from ImVehFt', 'minver': 20000},
                   'sirens': {'imvehft': True, 'states': {'1. modelextras': states}}}


def read_jsonc(path):
    text = open(path, encoding='utf-8-sig').read()
    text = re.sub(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/',
                  lambda m: m.group(0) if m.group(0).startswith('"') else '', text, flags=re.S)
    return json.loads(text)


def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    out, emls = argv[0], argv[1:]
    os.makedirs(out, exist_ok=True)
    for p in sorted(emls):
        got = parse(p)
        if not got:
            print(f'eml-jsonc: {os.path.basename(p)}: no model id: left out')
            continue
        model, data = got
        dst = os.path.join(out, f'{model}.jsonc')
        base = {}
        if os.path.exists(dst):
            try:
                base = read_jsonc(dst)
            except ValueError:
                base = {}
        base['metadata'] = data['metadata']
        base['sirens'] = data['sirens']
        with open(dst, 'w', encoding='utf-8') as f:
            json.dump(base, f, indent=4)
        n = len(data['sirens']['states']['1. modelextras'])
        print(f'eml-jsonc: {os.path.basename(p)} -> {model}.jsonc ({n} lights{", merged" if len(base) > 2 else ""})')


if __name__ == '__main__':
    main(sys.argv[1:])
