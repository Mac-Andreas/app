#!/usr/bin/env python3
"""A texture mod's biggest textures one step smaller, in its archives, for a
Mac with 8 GB of memory (scripts/make-packs.sh: RoSA Project Evolved).

    scripts/txd-reduce.py [--side N] IMG...

In each archive (changed in place: give it an APFS clone, whose untouched
blocks stay shared), each texture of its texture dictionaries (.txd) whose
longer side is N texels or more (2048 unless given) loses its first mip
level: the next one, half as wide and high, is the texture, a quarter of
the memory. Only textures that have a next level (mipmaps), not cube maps
or palettes; none is decoded or encoded again.

Each changed dictionary is written back where it was, the rest of its
sectors zeros: the archive's directory keeps every entry's place and size.
(The game reads entries next to each other in the directory as one block,
sure each one's data follows the one before: see scripts/modpack.py's
relayout. A dictionary read with a few more sectors is read as it was,
RenderWare reads its chunks by their sizes.)
"""
import mmap
import struct
import sys

TEXDICT, NATIVE, STRUCT = 0x16, 0x15, 0x01


def chunks(buf, off, end):
    """(type, header offset, body offset, body size, version) of each chunk."""
    while off + 12 <= end:
        t, size, ver = struct.unpack_from('<III', buf, off)
        if off + 12 + size > end:
            return
        yield t, off, off + 12, size, ver
        off += 12 + size


def smaller_native(data, side):
    """A texture native's struct body one level smaller, or None."""
    if len(data) < 88:
        return None
    platform = struct.unpack_from('<I', data, 0)[0]
    if platform not in (8, 9):
        return None
    raster = struct.unpack_from('<I', data, 72)[0]
    w, h = struct.unpack_from('<HH', data, 80)
    levels, flags = data[85], data[87]
    if max(w, h) < side or levels < 2 or raster & 0x6000:
        return None
    if platform == 9 and flags & 2:
        return None
    first = struct.unpack_from('<I', data, 88)[0]
    if 92 + first > len(data):
        return None
    out = bytearray(data[:88])
    struct.pack_into('<HH', out, 80, max(1, w >> 1), max(1, h >> 1))
    out[85] = levels - 1
    if levels - 1 == 1:
        struct.pack_into('<I', out, 72, raster & ~0x8000)
    out += data[92 + first:]
    return bytes(out)


def reduce_txd(buf, side):
    """A texture dictionary with its big textures smaller: (bytes, how
    many), or (None, 0) when none is."""
    top = list(chunks(buf, 0, len(buf)))
    if not top or top[0][0] != TEXDICT:
        return None, 0
    _, _, body, size, ver = top[0]
    parts, changed = [], 0
    for t, hdr, cbody, csize, cver in chunks(buf, body, body + size):
        if t == NATIVE:
            inner, mine = [], False
            for it, ihdr, ibody, isize, iver in chunks(buf, cbody, cbody + csize):
                piece = bytes(buf[ibody:ibody + isize])
                if it == STRUCT and not mine:
                    new = smaller_native(piece, side)
                    if new is not None:
                        piece, mine = new, True
                inner.append(struct.pack('<III', it, len(piece), iver) + piece)
            if mine:
                changed += 1
                inner = b''.join(inner)
                parts.append(struct.pack('<III', t, len(inner), cver) + inner)
                continue
        parts.append(bytes(buf[hdr:cbody + csize]))
    if not changed:
        return None, 0
    body = b''.join(parts)
    return struct.pack('<III', TEXDICT, len(body), ver) + body, changed


def reduce_img(path, side):
    textures = dicts = 0
    saved = 0
    with open(path, 'r+b') as f:
        head = f.read(8)
        if head[:4] != b'VER2':
            raise SystemExit(f'txd-reduce: {path} is not a version 2 IMG archive')
        n = struct.unpack_from('<I', head, 4)[0]
        d = f.read(n * 32)
        m = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
        try:
            for i in range(n):
                off, s1, s2 = struct.unpack_from('<IHH', d, i * 32)
                name = d[i * 32 + 8:i * 32 + 32].split(b'\0')[0].lower()
                if not name.endswith(b'.txd'):
                    continue
                size = (s2 or s1) * 2048
                old = m[off * 2048:off * 2048 + size]
                new, k = reduce_txd(old, side)
                if new is None or len(new) > size:
                    continue
                f.seek(off * 2048)
                f.write(new + b'\0' * (size - len(new)))
                textures += k
                dicts += 1
                saved += len(old.rstrip(b'\0')) - len(new)
        finally:
            m.close()
    return textures, dicts, saved


def main(argv):
    side = 2048
    if argv[:1] == ['--side']:
        side, argv = int(argv[1]), argv[2:]
    if not argv:
        sys.exit(__doc__)
    for path in argv:
        textures, dicts, saved = reduce_img(path, side)
        print(f'txd-reduce: {path}: {textures} textures in {dicts} dictionaries a step smaller '
              f'({saved / 2**20:.0f} MB less)')


if __name__ == '__main__':
    main(sys.argv[1:])
