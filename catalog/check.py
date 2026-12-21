#!/usr/bin/env python3
"""Checks mods/*.json: python3 check.py (exit 1 with what is wrong)."""
import json
import os
import re
import sys

PREFIXES = {'VT', 'IC', 'AU', 'CJ', 'VE', 'NP', 'WO', 'QL', 'GR', 'CE', 'AS'}
FIELDS = {'id', 'title', 'author', 'version', 'added', 'about', 'link', 'link2', 'status', 'missing',
          'download', 'pack', 'key', 'default', 'env', 'parent', 'follow', 'needs', 'without',
          'downloads', 'covers', 'duplicates', 'kept', 'fps', 'multiplayer'}
TEXT = FIELDS - {'download', 'default', 'needs', 'without', 'downloads', 'covers', 'duplicates', 'kept', 'fps',
                 'multiplayer'}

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
    if 'added' in m and not re.fullmatch(r'\d{4}-\d{2}-\d{2}', str(m['added'])):
        problems.append(f'{path}: "added" is not a date as 2026-12-05')
    for k in ('needs', 'without', 'downloads'):
        v = m.get(k)
        if v is not None and (not isinstance(v, list) or not v or
                              not all(isinstance(p, str) and re.fullmatch(r'[a-z0-9_]+', p) for p in v)):
            problems.append(f'{path}: "{k}" is not a list of pack names, as ["rosa", "skygfx"]')
    for k in ('covers', 'kept'):
        v = m.get(k)
        if v is not None and (not isinstance(v, list) or not v or
                              not all(isinstance(t, str) and t.strip() for t in v)):
            problems.append(f'{path}: "{k}" is not a list of lines')
    v = m.get('duplicates')
    if v is not None and (not isinstance(v, list) or not v or not all(
            isinstance(d, dict) and set(d) == {'pack', 'text'} and isinstance(d['pack'], str) and
            re.fullmatch(r'[a-z0-9_]+', d['pack']) and isinstance(d['text'], str) and d['text'].strip() for d in v)):
        problems.append(f'{path}: "duplicates" is not a list of {{"pack": "rosa", "text": "..."}}')
    v = m.get('fps')
    if v is not None and (not isinstance(v, dict) or set(v) - {'avg', 'low', 'base', 'chip', 'date'} or
                          not isinstance(v.get('avg'), (int, float)) or v['avg'] <= 0):
        problems.append(f'{path}: "fps" is not {{"avg": 71.2, "low": 61.0, "base": 72.1, "chip": "...", "date": "..."}}')
    if 'default' in m and not isinstance(m['default'], bool):
        problems.append(f'{path}: "default" is not true or false')
    if 'multiplayer' in m and m['multiplayer'] is not False:
        problems.append(f'{path}: "multiplayer" is false or not there')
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
