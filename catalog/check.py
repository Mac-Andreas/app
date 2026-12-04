#!/usr/bin/env python3
"""Checks mods/*.json: python3 check.py (exit 1 with what is wrong)."""
import json
import os
import re
import sys

PREFIXES = {'VT', 'IC', 'AU', 'CJ', 'VE', 'NP', 'WO', 'QL', 'GR', 'CE', 'AS'}
FIELDS = {'id', 'title', 'author', 'version', 'about', 'link', 'link2', 'status', 'missing',
          'download', 'pack', 'key', 'default', 'env', 'parent', 'follow'}
TEXT = FIELDS - {'download', 'default'}

here = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'mods')
problems, ids = [], {}
for name in sorted(os.listdir(here)):
    if not name.endswith('.json'):
        continue
    path = os.path.join('mods', name)
    try:
        m = json.load(open(os.path.join(here, name), encoding='utf-8'))
    except ValueError as e:
        problems.append(f'{path}: not JSON ({e})')
        continue
    if not isinstance(m, dict):
        problems.append(f'{path}: not an object')
        continue
    mid = m.get('id', '')
    if not re.fullmatch(r'[A-Z]{2}-\d{3}', mid) or mid[:2] not in PREFIXES:
        problems.append(f'{path}: id "{mid}" is not a section prefix, a dash and three digits')
    elif name != mid + '.json':
        problems.append(f'{path}: named {name}, its id is {mid}')
    if mid in ids:
        problems.append(f'{path}: id {mid} is also {ids[mid]}')
    ids[mid] = path
    if not str(m.get('title', '')).strip():
        problems.append(f'{path}: no title')
    for k, v in m.items():
        if k not in FIELDS:
            problems.append(f'{path}: unknown field "{k}"')
        elif k in TEXT and not isinstance(v, str):
            problems.append(f'{path}: "{k}" is not text')
    if 'default' in m and not isinstance(m['default'], bool):
        problems.append(f'{path}: "default" is not true or false')
    for k in ('link', 'link2'):
        if k in m and not m[k].startswith('https://'):
            problems.append(f'{path}: "{k}" is not an https:// link')
    dl = m.get('download')
    if dl is not None:
        if not isinstance(dl, dict) or set(dl) - {'match', 'cache'}:
            problems.append(f'{path}: "download" takes only "match" and "cache"')
        elif 'match' in dl:
            try:
                re.compile(dl['match'], re.I)
            except re.error as e:
                problems.append(f'{path}: download.match: {e}')
for p in problems:
    print(p)
print(f'{len(ids)} mods, {len(problems)} problems')
sys.exit(1 if problems else 0)
