#!/usr/bin/env python3
import struct, sys
src, out = sys.argv[1], sys.argv[2]
SIZE, AT, N, EACH = 14383616, 0x45F2F0, 232, 36
d = open(src, 'rb').read()
if len(d) != SIZE or d[:2] != b'MZ':
    sys.exit(f'vehicle-audio: {src}: not the game file expected ({len(d)} bytes)')
t = d[AT:AT + N * EACH]
for i in range(N):
    kind, on, off = struct.unpack_from('<bxhh', t, i * EACH)
    if not (0 <= kind <= 10 and -1 <= on <= 400 and -1 <= off <= 400):
        sys.exit(f'vehicle-audio: {src}: vehicle {400 + i}: not a sound entry ({kind}, {on}, {off})')
open(out, 'wb').write(b'VAUD' + struct.pack('<HH', N, EACH) + t)
print(f'vehicle-audio: {N} vehicles')
