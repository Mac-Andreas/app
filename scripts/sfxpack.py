#!/usr/bin/env python3
"""Puts loose WAV sounds into SA's sound banks.

    scripts/sfxpack.py GAME_DIR SOUNDS_DIR [SOUNDS_DIR...] OUT_DIR

Each SOUNDS_DIR holds sounds as community packs lay them out (Modloader's):
PAK/Bank_NNN/sound_NNN.wav, banks and sounds counted from 1 within the pak
(audio/SFX/PAK); a later one's sound wins over an earlier one's (V.S.R's
over the SFX pack's). Writes OUT_DIR/audio/SFX/PAK for each pak with sounds
(the game's pak, an APFS clone where it can be, with the changed banks
appended) and OUT_DIR/audio/CONFIG/BankLkup.dat pointing at them, and
BankSlot.dat with its slots made large enough for the larger banks.

The formats: PakFiles.dat, 52-byte names; BankLkup.dat, 12 bytes a bank
(pak index, 3 bytes, offset in the pak, size of its sounds); a bank, a
4804-byte header (count, 2 bytes, 400 sounds of offset, loop offset, sample
rate, headroom) then 16-bit mono PCM; BankSlot.dat, a count then 4820 bytes
a slot, its buffer size at 4 (the game lays the buffers out itself).
"""
import math
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import wave

HEADER = 4804


def read_pcm(path):
    """(16-bit mono PCM bytes, sample rate) of a WAV, converted with ffmpeg
    when it isn't 16-bit mono already."""
    try:
        with wave.open(path, 'rb') as w:
            if w.getsampwidth() == 2 and w.getnchannels() == 1:
                return w.readframes(w.getnframes()), w.getframerate()
            rate = w.getframerate()
    except wave.Error:
        rate = 0
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, 'mono.wav')
        args = ['ffmpeg', '-v', 'error', '-y', '-i', path, '-ac', '1', '-sample_fmt', 's16']
        if not rate or rate > 48000:
            args += ['-ar', '48000']
        subprocess.run(args + [out], check=True)
        with wave.open(out, 'rb') as w:
            return w.readframes(w.getnframes()), w.getframerate()


def main(game, sound_dirs, out):
    cfg = os.path.join(game, 'audio', 'CONFIG')
    paks_raw = open(os.path.join(cfg, 'PakFiles.dat'), 'rb').read()
    paks = [paks_raw[i:i + 52].split(b'\0')[0].decode() for i in range(0, len(paks_raw), 52)]
    lookup = bytearray(open(os.path.join(cfg, 'BankLkup.dat'), 'rb').read())
    banks = [struct.unpack_from('<BxxxII', lookup, i * 12) for i in range(len(lookup) // 12)]

    wanted = {}
    for sounds in sound_dirs:
        for root, _, files in os.walk(sounds):
            for f in files:
                m = re.fullmatch(r'sound_(\d+)\.wav', f, re.I)
                b = re.fullmatch(r'bank_(\d+)', os.path.basename(root), re.I)
                if not m or not b:
                    continue
                pak = os.path.basename(os.path.dirname(root)).upper()
                if pak in paks:
                    wanted[(pak, int(b.group(1)), int(m.group(1)))] = os.path.join(root, f)
    if not wanted:
        print('sfxpack: no sounds in', ', '.join(sound_dirs))
        return

    grown = []
    changed = 0
    os.makedirs(os.path.join(out, 'audio', 'SFX'), exist_ok=True)
    os.makedirs(os.path.join(out, 'audio', 'CONFIG'), exist_ok=True)
    for pi, pak in enumerate(paks):
        mine = sorted((b, s) for (p, b, s) in wanted if p == pak)
        if not mine:
            continue
        src = os.path.join(game, 'audio', 'SFX', pak)
        dst = os.path.join(out, 'audio', 'SFX', pak)
        if os.path.exists(dst):
            os.remove(dst)
        if subprocess.run(['cp', '-c', src, dst], capture_output=True).returncode != 0:
            shutil.copyfile(src, dst)
        in_pak = [i for i, (p, _, _) in enumerate(banks) if p == pi]
        with open(src, 'rb') as fin, open(dst, 'r+b') as fout:
            fout.seek(0, 2)
            for bank_no in sorted({b for b, _ in mine}):
                if bank_no < 1 or bank_no > len(in_pak):
                    continue
                gi = in_pak[bank_no - 1]
                _, off, size = banks[gi]
                fin.seek(off)
                head = bytearray(fin.read(HEADER))
                data = fin.read(size)
                count = struct.unpack_from('<H', head, 0)[0]
                sounds_in = []
                for k in range(count):
                    so, loop, rate, room = struct.unpack_from('<IiHh', head, 4 + 12 * k)
                    end = struct.unpack_from('<I', head, 4 + 12 * (k + 1))[0] if k + 1 < count else size
                    sounds_in.append([data[so:end], loop, rate, room])
                for k in range(count):
                    path = wanted.get((pak, bank_no, k + 1))
                    if not path:
                        continue
                    pcm, rate = read_pcm(path)
                    old_len = max(1, len(sounds_in[k][0]))
                    loop = sounds_in[k][1]
                    if loop > 0:
                        loop = int(loop * (len(pcm) / 2) / (old_len / 2))
                    sounds_in[k] = [pcm, loop, min(rate, 65535), sounds_in[k][3]]
                    changed += 1
                new_data = bytearray()
                for k, (pcm, loop, rate, room) in enumerate(sounds_in):
                    struct.pack_into('<IiHh', head, 4 + 12 * k, len(new_data), loop, rate, room)
                    new_data += pcm
                grown.append((size, len(new_data)))
                at = fout.tell()
                at = (at + 3) & ~3
                fout.seek(at)
                fout.write(head)
                fout.write(new_data)
                struct.pack_into('<II', lookup, gi * 12 + 4, at, len(new_data))
    open(os.path.join(out, 'audio', 'CONFIG', 'BankLkup.dat'), 'wb').write(lookup)

    slots = bytearray(open(os.path.join(cfg, 'BankSlot.dat'), 'rb').read())
    n = struct.unpack_from('<H', slots, 0)[0]
    before = after = 0
    for i in range(n):
        o = 2 + i * 4820 + 4
        size = struct.unpack_from('<I', slots, o)[0]
        need = max([new for old, new in grown if old <= size] + [size])
        new_size = (need + 0xFFF) & ~0xFFF if need > size else size
        struct.pack_into('<I', slots, o, new_size)
        before += size
        after += new_size
    open(os.path.join(out, 'audio', 'CONFIG', 'BankSlot.dat'), 'wb').write(slots)
    print(f'sfxpack: {changed} sounds in {len(grown)} banks; bank slots {before >> 20} MB -> {after >> 20} MB')


if __name__ == '__main__':
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2:-1], sys.argv[-1])
