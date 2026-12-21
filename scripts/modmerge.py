#!/usr/bin/env python3
import collections
import math
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modpack import img_entries, is_img, read_src

MODEL_EXT = ('.dff', '.col', '.ipl', '.txd', '.ifp')


def files_of(d):
    """{name (lower case): its file, or (archive, offset, size)} of a mod's folder."""
    loose, inside = {}, {}
    for root, dirs, fs in os.walk(d):
        dirs[:] = [x for x in dirs if not x.startswith('.')]
        for fn in fs:
            if fn.startswith('.'):
                continue
            p = os.path.join(root, fn)
            low = fn.lower()
            if low.endswith('.img') and is_img(p):
                for n, at in img_entries(p).items():
                    inside.setdefault(n, at)
            elif low.endswith(MODEL_EXT):
                loose.setdefault(low, p)
    return {**inside, **loose}


def game_files(game):
    """The game's model archives' entries (models/*.img: gta3's first)."""
    out = {}
    models = os.path.join(game, 'models')
    imgs = sorted((f for f in os.listdir(models) if f.lower().endswith('.img')), key=lambda f: (f.lower() != 'gta3.img', f.lower()))
    for f in imgs:
        p = os.path.join(models, f)
        if is_img(p):
            for n, at in img_entries(p).items():
                out.setdefault(n, at)
    return out


def col_entries(b):
    out, off = [], 0
    while off + 32 <= len(b):
        if b[off:off + 4] not in (b'COLL', b'COL2', b'COL3', b'COL4'):
            break
        end = off + 8 + struct.unpack_from('<I', b, off + 4)[0]
        if end > len(b):
            break
        out.append((b[off + 8:off + 30].split(b'\0')[0].decode('latin1').lower(), b[off:end]))
        off = end
    return out


def col_shape(raw):
    """A model's collision as what it is (its bounds, spheres, boxes, vertices,
    faces), not its bytes: a mod re-saving one unchanged doesn't count."""
    if raw[:4] == b'COLL':
        return raw[32:]
    try:
        body = raw[32:]
        ns, nb, nf = struct.unpack_from('<HHH', body, 40)
        o_s, o_b, _, o_v, o_f, _ = struct.unpack_from('<6I', body, 52)
        faces = [struct.unpack_from('<3H2B', raw, o_f + 4 + i * 8) for i in range(nf)]
        nv = max((max(f[:3]) for f in faces), default=-1) + 1
        parts = [struct.unpack_from('<10f', body, 0), struct.unpack_from('<I', body, 48),
                 [struct.unpack_from('<4f4B', raw, o_s + 4 + i * 20) for i in range(ns)],
                 [struct.unpack_from('<6f4B', raw, o_b + 4 + i * 28) for i in range(nb)],
                 [struct.unpack_from('<3h', raw, o_v + 4 + i * 6) for i in range(nv)], faces]
        if raw[:4] in (b'COL3', b'COL4'):
            nsf, _, o_sf = struct.unpack_from('<3I', body, 76)
            parts.append([struct.unpack_from('<3H2B', raw, o_sf + 4 + i * 8) for i in range(nsf)])
        return repr(parts)
    except struct.error:
        return raw[32:]


def merge_col(base, mods, labels):
    order, chosen, changed = [], {}, collections.defaultdict(list)
    shape = {}
    for n, raw in col_entries(base):
        order.append(n)
        chosen[n] = (raw, None)
        shape[n] = col_shape(raw)
    for label, m in zip(labels, mods):
        for n, raw in col_entries(m):
            if n not in shape:
                if n not in chosen:
                    order.append(n)
            elif col_shape(raw) == shape[n]:
                continue
            changed[n].append(label)
            chosen[n] = (raw, label)
    said = [f'{n}: {", ".join(changed[n])} (the later one\'s)' for n in order if len(changed[n]) > 1]
    return b''.join(chosen[n][0] for n in order), said


def ipl_parse(b):
    ni, _, _, _, nc = struct.unpack_from('<5i', b, 4)
    io = struct.unpack_from('<I', b, 0x1C)[0]
    co = struct.unpack_from('<I', b, 0x3C)[0]
    inst = [struct.unpack_from('<7f3i', b, io + i * 40) for i in range(ni)]
    cars = [struct.unpack_from('<4f8i', b, co + i * 48) for i in range(nc)]
    return inst, cars


def inst_key(i):
    return (i[7], round(i[0], 2), round(i[1], 2), round(i[2], 2), tuple(round(q, 4) for q in i[3:7]), i[8], i[9])


def car_key(c):
    return tuple(round(x, 2) for x in c[:4]) + tuple(c[4:])


def delta(base, mine, key, model):
    """One mod's list against the game's: ({base index: changed to}, {removed}, [added])."""
    cb, cm = collections.Counter(map(key, base)), collections.Counter(map(key, mine))
    gone_c, new_c = cb - cm, cm - cb
    gone = []
    for j, i in enumerate(base):
        if gone_c[key(i)]:
            gone_c[key(i)] -= 1
            gone.append(j)
    new = []
    for i in mine:
        if new_c[key(i)]:
            new_c[key(i)] -= 1
            new.append(i)
    changed, used = {}, set()
    for j in gone:
        best = None
        for k, i in enumerate(new):
            if k in used or model(i) != model(base[j]):
                continue
            d = math.dist(i[:3], base[j][:3])
            if d < 30 and (best is None or d < best[0]):
                best = (d, k)
        if best:
            used.add(best[1])
            changed[j] = new[best[1]]
    removed = {j for j in gone if j not in changed}
    added = [i for k, i in enumerate(new) if k not in used]
    return changed, removed, added


def merge_list(base, mods, labels, key, model):
    final = {j: ('game', i) for j, i in enumerate(base)}
    touched = collections.defaultdict(list)
    added, seen = [], set()
    for label, mine in zip(labels, mods):
        ch, rm, ad = delta(base, mine, key, model)
        for j, i in ch.items():
            touched[j].append(label)
            final[j] = (label, i)
        for j in rm:
            touched[j].append(label)
            final[j] = (label, None)
        for i in ad:
            if key(i) not in seen:
                seen.add(key(i))
                added.append(i)
    out = [v[1] for _, v in sorted(final.items()) if v[1] is not None] + added
    return out, sum(1 for t in touched.values() if len(t) > 1)


def merge_ipl(base, mods, labels):
    bi, bc = ipl_parse(base)
    ms = [ipl_parse(m) for m in mods]
    inst, n1 = merge_list(bi, [m[0] for m in ms], labels, inst_key, lambda i: i[7])
    cars, n2 = merge_list(bc, [m[1] for m in ms], labels, car_key, lambda c: c[4])
    io = 0x4C
    co = io + len(inst) * 40
    head = struct.pack('<4s18i', b'bnry', len(inst), 0, 0, 0, len(cars), 0, io, 0, 0, 0, 0, 0, 0, 0, co, 0, 0, 0)
    data = head + b''.join(struct.pack('<7f3i', *i) for i in inst) + b''.join(struct.pack('<4f8i', *c) for c in cars)
    said = [f'{n1 + n2} placements both change (the later one\'s)'] if n1 + n2 else []
    return data, said


def maps(game, out, earlier, later):
    gf = game_files(game)
    early = [files_of(d) for d in earlier]
    late = files_of(later)
    n = 0
    for name, src in sorted(late.items()):
        if not name.endswith(('.col', '.ipl')) or name not in gf:
            continue
        prior = next((e[name] for e in reversed(early) if name in e), None)
        if prior is None:
            continue
        base, a, b = read_src(gf[name]), read_src(prior), read_src(src)
        try:
            if name.endswith('.col'):
                data, said = merge_col(base, [a, b], ['earlier', 'later'])
            elif base[:4] == b'bnry' and a[:4] == b'bnry' and b[:4] == b'bnry':
                data, said = merge_ipl(base, [a, b], ['earlier', 'later'])
            else:
                continue
        except struct.error as e:
            print(f'modmerge: {name}: not merged ({e}): the later one\'s')
            continue
        open(os.path.join(out, name), 'wb').write(data)
        n += 1
        for s in said:
            print(f'modmerge: {name}: {s}')
    print(f'modmerge: {n} collision and stream map files merged')


def chunks(b, off, end):
    while off + 12 <= end:
        t, size = struct.unpack_from('<II', b, off)
        body = off + 12
        size = min(size, end - body)
        yield t, body, size
        off = body + size


def geometries(b):
    """Each geometry's vertices, UVs, normals and its colours: day (prelit)
    and night (0x253F2F9), with where those are in the file."""
    out = []
    for t, body, size in chunks(b, 0, len(b)):
        if t != 0x10:
            continue
        for t2, b2, s2 in chunks(b, body, body + size):
            if t2 != 0x1A:
                continue
            for t3, b3, s3 in chunks(b, b2, b2 + s2):
                if t3 == 0x0F:
                    out.append(geometry(b, b3, s3))
        break
    return out


def geometry(b, body, size):
    g = {'verts': [], 'uv': [], 'normals': [], 'prelit': None, 'prelit_off': None, 'night': None, 'night_off': None}
    it = chunks(b, body, body + size)
    _, sb, _ = next(it)
    flags, ntri, nv, _ = struct.unpack_from('<IIII', b, sb)
    g['nv'] = nv
    if flags & 0x01000000:
        return g
    p = sb + 16
    ntex = (flags >> 16) & 0xFF or (2 if flags & 0x80 else 1 if flags & 0x04 else 0)
    if flags & 0x08:
        g['prelit_off'] = p
        g['prelit'] = [bytes(b[p + i * 4:p + i * 4 + 4]) for i in range(nv)]
        p += nv * 4
    if ntex:
        g['uv'] = [struct.unpack_from('<2f', b, p + i * 8) for i in range(nv)]
    p += ntex * nv * 8 + ntri * 8 + 16
    hasv, hasn = struct.unpack_from('<II', b, p)
    p += 8
    if hasv:
        g['verts'] = [struct.unpack_from('<3f', b, p + i * 12) for i in range(nv)]
        p += nv * 12
    if hasn:
        g['normals'] = [struct.unpack_from('<3f', b, p + i * 12) for i in range(nv)]
    for t, cb, cs in it:
        if t == 0x03:
            for t2, b2, s2 in chunks(b, cb, cb + cs):
                if t2 == 0x253F2F9 and s2 >= 4:
                    g['night_off'] = b2 + 4
                    g['night'] = [bytes(b[b2 + 4 + i * 4:b2 + 8 + i * 4]) for i in range((s2 - 4) // 4)]
    return g


def recolour_one(base_b, paint_b, target_b, tol=0.02):
    base, paint, target = geometries(base_b), geometries(paint_b), geometries(target_b)
    if len(base) != len(paint) or any(len(a['verts']) != len(p['verts']) or
                                      any(math.dist(u, w) > 1e-3 for u, w in zip(a['verts'], p['verts']))
                                      for a, p in zip(base, paint)):
        return None
    grid = collections.defaultdict(list)
    for gi, g in enumerate(base):
        for vi, v in enumerate(g['verts']):
            grid[tuple(int(math.floor(c / tol)) for c in v)].append((gi, vi))
    out = bytearray(target_b)
    painted = 0
    for g in target:
        for vi, v in enumerate(g['verts']):
            uv = g['uv'][vi] if g['uv'] else None
            n = g['normals'][vi] if g['normals'] else None
            night = g['night'][vi] if g['night'] and vi < len(g['night']) else None
            best = None
            k = tuple(int(math.floor(c / tol)) for c in v)
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    for dz in (-1, 0, 1):
                        for gi, bi in grid.get((k[0] + dx, k[1] + dy, k[2] + dz), ()):
                            bg = base[gi]
                            d = math.dist(v, bg['verts'][bi])
                            if d > tol:
                                continue
                            du = math.dist(uv, bg['uv'][bi]) if uv and bg['uv'] else 0
                            dn = math.dist(n, bg['normals'][bi]) if n and bg['normals'] else 0
                            same = night is not None and bg['night'] is not None and bi < len(bg['night']) and \
                                bg['night'][bi] == night
                            s = (du > 0.01, dn > 0.1, not same, d + du + dn)
                            if best is None or s < best[0]:
                                best = (s, gi, bi)
            if not best:
                continue
            _, gi, bi = best
            for kind, at in (('night', 'night_off'), ('prelit', 'prelit_off')):
                tc, bc, pc = g[kind], base[gi][kind], paint[gi][kind]
                if not tc or not bc or not pc or g[at] is None or vi >= len(tc) or bi >= len(bc) or bi >= len(pc):
                    continue
                if pc[bi] != bc[bi] and tc[vi] == bc[bi]:
                    o = g[at] + vi * 4
                    out[o:o + 4] = pc[bi]
                    painted += 1
    return bytes(out), painted


def recolour(game, out, paint, targets):
    gf = game_files(game)
    pf = files_of(paint)
    tf = [files_of(d) for d in targets]
    n = kept = 0
    for name, src in sorted(pf.items()):
        if not name.endswith('.dff') or name not in gf:
            continue
        target = next((t[name] for t in tf if name in t), None)
        if target is None:
            continue
        try:
            r = recolour_one(read_src(gf[name]), read_src(src), read_src(target))
        except (struct.error, StopIteration, IndexError):
            r = None
        if r is None:
            kept += 1
            continue
        open(os.path.join(out, name), 'wb').write(r[0])
        n += 1
    print(f'modmerge: {n} models recoloured on the other mod\'s, {kept} left as the recolouring mod\'s')


def find(b, off, end, want, path):
    while off + 12 <= end:
        t, size = struct.unpack_from('<II', b, off)
        body = off + 12
        if t == want[0]:
            if len(want) == 1:
                return path + [off]
            return find(b, body, min(end, body + size), want[1:], path + [off])
        off = body + size
    return None


def add_effects(donor, target):
    p = find(donor, 0, len(donor), [0x10, 0x1A, 0x0F, 0x03, 0x253F2F8], [])
    if not p:
        return None
    o = p[-1]
    chunk = donor[o:o + 12 + struct.unpack_from('<I', donor, o + 4)[0]]
    b = bytearray(target)
    path = find(b, 0, len(b), [0x10, 0x1A, 0x0F, 0x03], [])
    if not path:
        return None
    ext = path[-1]
    esize = struct.unpack_from('<I', b, ext + 4)[0]
    have = find(b, ext + 12, ext + 12 + esize, [0x253F2F8], [])
    if have:
        h = have[0]
        s = struct.unpack_from('<I', b, h + 4)[0]
        extra = chunk[16:]
        b[h + 12 + s:h + 12 + s] = extra
        struct.pack_into('<I', b, h + 12, struct.unpack_from('<I', b, h + 12)[0] + struct.unpack_from('<I', chunk, 12)[0])
        struct.pack_into('<I', b, h + 4, s + len(extra))
        grow = len(extra)
    else:
        b[ext + 12 + esize:ext + 12 + esize] = chunk
        grow = len(chunk)
    for q in path:
        struct.pack_into('<I', b, q + 4, struct.unpack_from('<I', b, q + 4)[0] + grow)
    return bytes(b)


def effects(out, donor, target):
    df, tf = files_of(donor), files_of(target)
    n = 0
    for name, src in sorted(df.items()):
        if not name.endswith('.dff') or name not in tf:
            continue
        try:
            data = add_effects(read_src(src), read_src(tf[name]))
        except struct.error:
            data = None
        if data:
            open(os.path.join(out, name), 'wb').write(data)
            n += 1
    print(f'modmerge: {n} models with the other mod\'s effects added')


FRAME_SIZE = {1: 20, 2: 32, 3: 10, 4: 16}


def ifp_anims(b):
    """(the package's name field, [(name lower, its raw block, its keyframes)])."""
    if b[:4] != b'ANP3':
        raise ValueError('not an ANP3 package')
    pos = 32
    n = struct.unpack_from('<I', b, pos)[0]
    pos += 4
    out = []
    for _ in range(n):
        start = pos
        name = b[pos:pos + 24].split(b'\0')[0].decode('latin1').lower()
        nobj = struct.unpack_from('<I', b, pos + 24)[0]
        pos += 36
        objs = []
        for _ in range(nobj):
            ftype, nfr, bone = struct.unpack_from('<IIi', b, pos + 24)
            pos += 36
            size = FRAME_SIZE[ftype]
            frames = []
            for i in range(nfr):
                at = pos + i * size
                if ftype in (3, 4):
                    v = struct.unpack_from('<%dh' % (size // 2), b, at)
                    frames.append((tuple(x / 4096 for x in v[:4]), v[4] / 60, tuple(x / 1024 for x in v[5:8])))
                else:
                    v = struct.unpack_from('<%df' % (size // 4), b, at)
                    frames.append((v[:4], v[4], v[5:8]))
            pos += nfr * size
            objs.append((bone, frames))
        out.append((name, b[start:pos], objs))
    return b[8:32], out


def same_anim(a, b, tol=0.002, dt=0.04):
    """The same poses (rotations, translations within tol; times within dt)."""
    if len(a) != len(b):
        return False
    for (ba, fa), (bb, fb) in zip(sorted(a, key=lambda o: o[0]), sorted(b, key=lambda o: o[0])):
        if ba != bb or len(fa) != len(fb):
            return False
        for (qa, ta, ra), (qb, tb, rb) in zip(fa, fb):
            if abs(ta - tb) > dt or any(abs(x - y) > tol for x, y in zip(qa, qb)) or \
                    any(abs(x - y) > tol for x, y in zip(ra, rb)):
                return False
    return True


def anims(game, out, earlier, later):
    gf = {}
    for root, _, fs in os.walk(os.path.join(game, 'anim')):
        for fn in fs:
            if fn.lower().endswith('.ifp'):
                gf[fn.lower()] = os.path.join(root, fn)
    ef, lf = files_of(earlier), files_of(later)
    for name in sorted(set(ef) & set(lf)):
        if not name.endswith('.ifp') or name not in gf:
            continue
        try:
            head, base = ifp_anims(read_src(gf[name]))
            mods = [ifp_anims(read_src(ef[name]))[1], ifp_anims(read_src(lf[name]))[1]]
        except (ValueError, KeyError, struct.error) as e:
            print(f'modmerge: {name}: not merged ({e}): the later one\'s')
            continue
        chosen = {n: raw for n, raw, _ in base}
        order = [n for n, _, _ in base]
        frames = {n: f for n, _, f in base}
        by = collections.Counter()
        for k, mod in enumerate(mods):
            for n, raw, f in mod:
                if n not in frames:
                    if n not in chosen:
                        order.append(n)
                    chosen[n] = raw
                    by['earlier' if k == 0 else 'later'] += 1
                elif not same_anim(f, frames[n]):
                    chosen[n] = raw
                    by['earlier' if k == 0 else 'later'] += 1
        body = head + struct.pack('<I', len(order)) + b''.join(chosen[n] for n in order)
        data = b'ANP3' + struct.pack('<I', len(body)) + body
        os.makedirs(os.path.join(out, 'anim'), exist_ok=True)
        open(os.path.join(out, 'anim', name), 'wb').write(data)
        print(f'modmerge: {name}: {by["earlier"]} animations the earlier mod changes, {by["later"]} the later one\'s '
              f'(over the earlier\'s where both do), {len(order)} in all')


def main(argv):
    if len(argv) < 3 or '--' not in argv:
        sys.exit('usage: modmerge.py maps GAME OUT EARLIER... -- LATER | recolour GAME OUT PAINT -- TARGET... | '
                 'effects OUT DONOR -- TARGET')
    cmd, i = argv[0], argv.index('--')
    head, tail = argv[1:i], argv[i + 1:]
    if cmd == 'maps':
        game, out, earlier = head[0], head[1], head[2:]
        os.makedirs(out, exist_ok=True)
        maps(game, out, earlier, tail[0])
    elif cmd == 'recolour':
        game, out, paint = head
        os.makedirs(out, exist_ok=True)
        recolour(game, out, paint, tail)
    elif cmd == 'anims':
        game, out, earlier = head
        os.makedirs(out, exist_ok=True)
        anims(game, out, earlier, tail[0])
    elif cmd == 'effects':
        out, donor = head
        os.makedirs(out, exist_ok=True)
        effects(out, donor, tail[0])
    else:
        sys.exit(f'modmerge: no command {cmd}')


if __name__ == '__main__':
    main(sys.argv[1:])
