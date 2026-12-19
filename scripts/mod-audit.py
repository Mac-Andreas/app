#!/usr/bin/env python3
"""Which of the chosen mods overlap: the same game file given by more than one
(only the last one's is used: Modloader's order, which make-packs.sh keeps,
later over earlier), from what make-packs.sh recorded:
  work/asi/texture-packs.tsv  <pack> TAB <its folder>: models, textures, maps,
                              data and sound files, merged as Modloader would
                              (scripts/modpack.py: an archive's entry or a
                              game file, by its name)
  work/asi/installed.tsv      <pack> TAB <its file in the packs>: plugins, CLEO
                              scripts and their files, by their path
and, with --code PATCHES, the game's code two plugins change (work/asi/
patches.txt with the plugin each change jumps into: a hook's own; a change
that jumps nowhere is no one's).

    scripts/mod-audit.py [--code work/asi/patches.txt] [--writes LOG] [PLUGIN:BASE...]
"""
import os
import struct
import sys
from collections import defaultdict

SKIP_EXT = {'.asi', '.dll', '.cs', '.cs3', '.cs4', '.cleo', '.ini', '.txt', '.url', '.md', '.png', '.jpg', '.fxt',
            '.pdf', '.htm', '.html', '.rtf', '.doc', '.docx', '.exe'}


def files_of(folder):
    """A mod folder's files as the game sees them: (key, relative path)."""
    for root, dirs, files in os.walk(folder):
        dirs[:] = [d for d in dirs if not d.startswith('.')]
        for f in files:
            if f.startswith('.') or os.path.splitext(f)[1].lower() in SKIP_EXT:
                continue
            rel = os.path.relpath(os.path.join(root, f), folder)
            yield f.lower(), rel


def main(argv):
    order, by_key = [], defaultdict(list)
    if os.path.exists('work/asi/texture-packs.tsv'):
        for line in open('work/asi/texture-packs.tsv'):
            pack, _, folder = line.rstrip('\n').partition('\t')
            if not os.path.isdir(folder):
                continue
            if pack not in order:
                order.append(pack)
            for key, rel in files_of(folder):
                if not any(p == pack for p, _ in by_key[key]):
                    by_key[key].append((pack, rel))
    plugin_files = defaultdict(list)
    if os.path.exists('work/asi/installed.tsv'):
        for line in open('work/asi/installed.tsv'):
            pack, _, path = line.rstrip('\n').partition('\t')
            if path.startswith('asi/') and pack not in [p for p, _ in plugin_files[path.lower()]]:
                plugin_files[path.lower()].append((pack, path))

    pairs = defaultdict(list)
    for key, given in by_key.items():
        if len(given) > 1:
            for i in range(len(given) - 1):
                pairs[(given[i][0], given[-1][0])].append(key)
    for path, given in plugin_files.items():
        if len(given) > 1:
            pairs[(given[0][0], given[-1][0])].append(path)

    print('== Files more than one mod gives (the later one is used)')
    if not pairs:
        print('   none')
    for (a, b), keys in sorted(pairs.items(), key=lambda kv: -len(kv[1])):
        ex = ', '.join(sorted(keys)[:6]) + (f' and {len(keys) - 6} more' if len(keys) > 6 else '')
        print(f'   {a} under {b}: {len(keys)} file(s): {ex}')

    plugins = []
    for a in argv:
        if ':' not in a or a.startswith('--'):
            continue
        name, _, base = a.rpartition(':')
        if name and os.path.exists(name):
            d = open(name, 'rb').read()
            pe = struct.unpack_from('<I', d, 0x3C)[0]
            plugins.append((os.path.basename(name), int(base, 16),
                            int(base, 16) + struct.unpack_from('<I', d, pe + 24 + 56)[0]))
    if '--writes' in argv:
        writes_report(argv[argv.index('--writes') + 1], plugins)
    if '--code' in argv:
        patches = argv[argv.index('--code') + 1]
        def owner(t):
            return next((n for n, lo, hi in plugins if lo <= t < hi), None)

        hooks = defaultdict(set)
        for line in open(patches):
            if line.startswith('#'):
                continue
            p = line.split()
            if len(p) < 2:
                continue
            va, b = int(p[0], 16), bytes.fromhex(p[1])
            for i in range(len(b) - 4):
                if b[i] in (0xE8, 0xE9):
                    t = (va + i + 5 + struct.unpack_from('<i', b, i + 1)[0]) & 0xFFFFFFFF
                    if owner(t):
                        hooks[(va + i) & ~0x3F].add(owner(t))
        print('\n== Places in the game\'s code more than one plugin hooks (the same 64 bytes)')
        shared = {k: v for k, v in hooks.items() if len(v) > 1}
        if not shared:
            print('   none')
        for va, who in sorted(shared.items()):
            print(f'   {va:08X}: {", ".join(sorted(who))}')


def writes_report(log, plugins):
    """--writes LOG (SwARc's <ID>_ASI_AUDIT: each VirtualProtect's range and
    caller): the game's code each plugin opened to change, by the plugin its
    caller is in; ranges two plugins both opened. (A range over 4 KB, a whole
    section opened, is left out: it says nothing of where.)"""
    def owner(t):
        return next((n for n, lo, hi in plugins if lo <= t < hi), None)
    spans = []
    for line in open(log):
        p = line.split()
        if len(p) != 3:
            continue
        addr, size, caller = (int(x, 16) for x in p)
        who = owner(caller)
        if who and size <= 0x1000 and 0x401000 <= addr < 0x1600000:
            spans.append((addr, addr + max(size, 1), who))
    spans.sort()
    clashes = defaultdict(set)
    for i, (lo, hi, who) in enumerate(spans):
        for lo2, hi2, who2 in spans[i + 1:]:
            if lo2 >= hi:
                break
            if who2 != who:
                clashes[(lo2 & ~0xF)].update({who, who2})
    print('\n== Places in the game\'s code more than one plugin changes (each opened it to write)')
    if not clashes:
        print('   none')
    for va, who in sorted(clashes.items()):
        print(f'   {va:08X}: {", ".join(sorted(who))}')


if __name__ == '__main__':
    main(sys.argv[1:])
