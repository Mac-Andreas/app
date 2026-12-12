#!/usr/bin/env python3
"""A mod's texture dictionary given back the textures it left out.

    scripts/txd-merge.py TXD SOURCE

TXD (a mod's .txd, changed in place) gets every texture of SOURCE whose name
it hasn't. SOURCE is a .txd file, or an entry of an archive as
ARCHIVE.img:NAME.txd (its name's case aside). A mod that replaces some of the
models sharing a dictionary with a copy holding only its own textures leaves
the others without theirs (white): Quality Objects' cgo_barx.txd, without
the explosive and quarry barrels' two.

RenderWare's layout: a texture dictionary chunk (0x16) holds a struct (0x01:
the texture count, 16 bits, and the device, 16 bits), the textures (0x15
each, whole) and an extension (0x03). Exit 1 when either isn't one.
"""
import os
import struct
import sys

DICT, STRUCT, NATIVE, EXT = 0x16, 0x01, 0x15, 0x03


def chunks(buf, off, end):
    """(type, start, end, version) of each chunk in buf[off:end]."""
    while off + 12 <= end:
        kind, size, ver = struct.unpack_from('<III', buf, off)
        if off + 12 + size > end:
            raise ValueError('a chunk runs past its parent')
        yield kind, off, off + 12 + size, ver
        off += 12 + size


def textures(buf):
    """The dictionary's version, device, textures [(name, bytes)] and extension."""
    kind, size, ver = struct.unpack_from('<III', buf, 0)
    if kind != DICT:
        raise ValueError('not a texture dictionary')
    device, out, ext = 0, [], b''
    for k, s, e, _ in chunks(buf, 12, 12 + size):
        if k == STRUCT:
            device = struct.unpack_from('<H', buf, s + 14)[0]
        elif k == NATIVE:
            body = next(c for c in chunks(buf, s + 12, e) if c[0] == STRUCT)
            name = buf[body[1] + 12 + 8:body[1] + 12 + 40].split(b'\0')[0].decode('latin-1').lower()
            out.append((name, buf[s:e]))
        elif k == EXT:
            ext = buf[s:e]
    return ver, device, out, ext


def read_source(spec):
    if os.path.exists(spec):
        return open(spec, 'rb').read()
    img, _, entry = spec.rpartition(':')
    with open(img, 'rb') as f:
        if f.read(4) != b'VER2':
            raise ValueError(f'{img}: not an archive')
        count = struct.unpack('<I', f.read(4))[0]
        for _ in range(count):
            off, s1, s2, name = struct.unpack('<IHH24s', f.read(32))
            if name.split(b'\0')[0].decode('latin-1').lower() == entry.lower():
                f.seek(off * 2048)
                return f.read((s2 or s1) * 2048)
    raise ValueError(f'{entry}: not in {img}')


def main(argv):
    if len(argv) != 3:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    target, source = argv[1], argv[2]
    try:
        mine = open(target, 'rb').read()
        ver, device, have, ext = textures(mine)
        _, _, theirs, _ = textures(read_source(source))
    except (OSError, ValueError, StopIteration, struct.error) as e:
        print(f'txd-merge: {e}', file=sys.stderr)
        return 1
    names = {n for n, _ in have}
    added = [(n, b) for n, b in theirs if n not in names]
    if not added:
        return 0
    natives = b''.join(b for _, b in have + added)
    head = struct.pack('<IIIHH', STRUCT, 4, ver, len(have) + len(added), device)
    body = head + natives + (ext or struct.pack('<III', EXT, 0, ver))
    with open(target + '.new', 'wb') as f:
        f.write(struct.pack('<III', DICT, len(body), ver) + body)
    os.replace(target + '.new', target)
    print(f'{os.path.basename(target)}: {", ".join(n for n, _ in added)} added')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
