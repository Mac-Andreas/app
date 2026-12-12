#!/usr/bin/env python3
"""Turns a capture of the single-player game's traffic (src/npcrec.cpp) into
open.mp NPC recordings.

    tools/npc/npc_rec.py CAPTURE.bin OUT_DIR [--min-seconds 20] [--min-metres 100]

Each car an AI drove for long enough becomes one driver recording (.rec):
int32 version 1000, int32 type 1, then 67 bytes a sample: uint32 time in ms
(from 0), then 63 of in-car sync (vehicle id, stick and keys; rotation;
position; velocity; the vehicle's and driver's health...). As players'
recordings have them: the rotation is the quaternion w, x, y, z with w's
sign flipped, the velocity metres a second / 50 (what the game keeps). Both
were checked against real recordings (trains), not yet with a car played on
a server.

OUT_DIR/recordings.json lists them: the model, colours, where and how it
starts and ends, and how far apart those are (a loop needs them close).
"""
import argparse
import json
import math
import os
import struct
import sys

MAGIC = b'MANPC1\0\0'
SAMPLE = struct.Struct('<IIHBBBBBB3f3f3f3ff')
RECORD = struct.Struct('<I4H4f3f3ff5BH4s')
MAX_GAP = 500


def stored_rotation(right, fwd):
    """The quaternion as recordings have it (w's sign flipped)."""
    up = (right[1] * fwd[2] - right[2] * fwd[1], right[2] * fwd[0] - right[0] * fwd[2],
          right[0] * fwd[1] - right[1] * fwd[0])
    m00, m10, m20 = right
    m01, m11, m21 = fwd
    m02, m12, m22 = up
    tr = m00 + m11 + m22
    if tr > 0:
        s = 2 * math.sqrt(1 + tr)
        q = (s / 4, (m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s)
    elif m00 > m11 and m00 > m22:
        s = 2 * math.sqrt(1 + m00 - m11 - m22)
        q = ((m21 - m12) / s, s / 4, (m01 + m10) / s, (m02 + m20) / s)
    elif m11 > m22:
        s = 2 * math.sqrt(1 + m11 - m00 - m22)
        q = ((m02 - m20) / s, (m01 + m10) / s, s / 4, (m12 + m21) / s)
    else:
        s = 2 * math.sqrt(1 + m22 - m00 - m11)
        q = ((m10 - m01) / s, (m02 + m20) / s, (m12 + m21) / s, s / 4)
    n = math.sqrt(sum(v * v for v in q)) or 1
    return (-q[0] / n, q[1] / n, q[2] / n, q[3] / n)


def read_capture(path):
    """Tracks: lists of samples of one vehicle, in order, without gaps."""
    data = open(path, 'rb').read()
    if data[:8] != MAGIC or len(data) < 16:
        sys.exit(f'{path}: not a traffic capture')
    size = struct.unpack_from('<I', data, 8)[0]
    if size != SAMPLE.size:
        sys.exit(f'{path}: {size}-byte samples, expected {SAMPLE.size}')
    tracks, current = [], {}
    for i in range((len(data) - 16) // size):
        s = SAMPLE.unpack_from(data, 16 + i * size)
        if not all(math.isfinite(v) for v in s[9:]):
            continue
        key = (s[1], s[2])
        t = current.get(key)
        if t is None or not t[-1][0] < s[0] <= t[-1][0] + MAX_GAP:
            t = current[key] = []
            tracks.append(t)
        t.append(s)
    return tracks


def metres(t):
    return sum(math.dist(a[15:18], b[15:18]) for a, b in zip(t, t[1:]))


SIMPLE = 2


def velocity(t, i):
    """As recordings have it (metres a second / 50). Simple traffic's stored
    speed doesn't match how it moves (recorded cars went 1.2 times as fast):
    theirs is worked out from where they were."""
    if t[i][4] >> 1 != SIMPLE:
        return t[i][18:21]
    a, b = t[max(i - 1, 0)], t[min(i + 1, len(t) - 1)]
    secs = (b[0] - a[0]) / 1000
    return tuple((q - p) / secs / 50 for p, q in zip(a[15:18], b[15:18])) if secs > 0 else t[i][18:21]


def write_rec(path, t):
    out = bytearray(struct.pack('<ii', 1000, 1))
    last = None
    for i, s in enumerate(t):
        q = stored_rotation(s[9:12], s[12:15])
        if last and sum(a * b for a, b in zip(q, last)) < 0:
            q = tuple(-v for v in q)
        last = q
        out += RECORD.pack(s[0] - t[0][0], 1, 0, 0, 0, *q, *s[15:18], *velocity(t, i), s[21], 100, 0, 0, 0, 0, 0, b'\0' * 4)
    with open(path, 'wb') as f:
        f.write(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('capture')
    ap.add_argument('out')
    ap.add_argument('--min-seconds', type=float, default=20)
    ap.add_argument('--min-metres', type=float, default=100)
    a = ap.parse_args()
    tracks = read_capture(a.capture)
    os.makedirs(a.out, exist_ok=True)
    made = []
    for t in tracks:
        secs = (t[-1][0] - t[0][0]) / 1000
        if len(t) < 2 or secs < a.min_seconds or metres(t) < a.min_metres:
            continue
        first, last = t[0], t[-1]
        name = f'car_{first[2]}_{len(made) + 1:03d}'
        write_rec(os.path.join(a.out, name + '.rec'), t)
        fx, fy = first[12], first[13]
        made.append({'file': name + '.rec', 'model': first[2], 'colours': [first[5], first[6]],
                     'start': [round(v, 4) for v in first[15:18]],
                     'heading': round(math.degrees(math.atan2(-fx, fy)) % 360, 2),
                     'end': [round(v, 4) for v in last[15:18]],
                     'start_to_end_metres': round(math.dist(first[15:18], last[15:18]), 1),
                     'seconds': round(secs, 1), 'metres': round(metres(t), 1)})
    with open(os.path.join(a.out, 'recordings.json'), 'w') as f:
        json.dump(made, f, indent=1)
    print(f'{len(tracks)} tracks, {len(made)} recordings -> {a.out}')


if __name__ == '__main__':
    main()
