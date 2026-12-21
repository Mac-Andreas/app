#!/usr/bin/env python3
"""Reads and writes the game's text files (text/*.gxt), to translate a player's
own copy.

    scripts/gxt.py dump GXT OUT.json        every table and text, in Unicode
    scripts/gxt.py build IN.json OUT.gxt    writes a dump (edited or not) back
    scripts/gxt.py strings GXT OUT.jsonl    the unique texts to translate
    scripts/gxt.py apply GXT TRANSLATIONS.jsonl CHARMAP.json OUT.gxt [--report R.json]
    scripts/gxt.py language GXT TRANSLATIONS.jsonl CODE NAME OUT.json
                                            the game's language file (UTF-8)
    scripts/gxt.py info GXT                 table sizes, texts near the limits
    scripts/gxt.py charset [OUT.json]       the base character map

Python 3 standard library only (run it as python3 -I). Importable: read, write,
parse, serialize, key_hash, decode, encode, Encoder, protect, restore,
PlaceholderError, unique_texts, risks, engine_text.

THE FORMAT (the 8-bit one of the PC game; all integers little-endian)

    u16 version = 4, u16 bits per character = 8
    "TABL", u32 size, then size/12 entries: name[8] (NUL-padded), u32 offset.
        MAIN first, then the mission tables by name.
    Each table at its offset, which is 4-byte aligned (zero bytes fill the gap
    before it; none after the last table):
        mission tables only: name[8], the table's name again
        "TKEY", u32 size, then size/8 entries: u32 offset into TDAT, u32 hash,
            sorted by hash (the game binary-searches them)
        "TDAT", u32 size, then the texts, each NUL-terminated, each once, in
            their own order (not the keys'), no padding.
    The game loads MAIN straight after TABL, and a mission table by seeking to
    its offset and skipping the name.

    The hash: CRC-32 (reflected polynomial 0xEDB88320, start 0xFFFFFFFF) with
    no final XOR, of the key name upper-cased; zlib.crc32 does the final XOR,
    so key_hash(name) = zlib.crc32(NAME) ^ 0xFFFFFFFF. Names aren't stored.

    read() keeps each table's texts in TDAT order and write() sorts the keys
    by hash: that reproduces the official files byte for byte.

THE CHARACTER SET (the base font, models/fonts.txd: a byte's glyph is cell
byte - 0x20 of a 16-column grid; the letters sit alike in both textures)

    0x20-0x7E  ASCII, but:
               0x5E is ¡ (the Spanish text writes ¡ as ^), 0x7C is ° (degrees;
               the Spanish "Nº"); 0x2A, 0x40, 0x7B, 0x7D hold other glyphs (an
               ampersand, ¡ again, a question mark, a dollar) and no official
               text uses them, so they stay escapes; 0x7E ~ marks tokens.
    0x80-0x96  À Á Â Ä Æ Ç È É Ê Ë Ì Í Î Ï Ò Ó Ô Ö Ù Ú Û Ü ß
    0x97-0xAC  à á â ä æ ç è é ê ë ì í î ï ò ó ô ö ù ú û ü  (capital + 0x17)
    0xAD-0xAF  Ñ ñ ¿
    the rest   no character: 0x01-0x1F, 0x7F; 0xB0-0xFF hold the font's
               second alphabet (digits and letters the game remaps to for
               some fonts), not text.

    Derived from the four official translations: German uses 83 91 95 96 9A
    A8 AC (Ä Ö Ü ß ä ö ü), Spanish 81 87 8B 8F 93 98 9E A2 A6 AA AD AE AF and
    5E (Á É Í Ó Ú á é í ó ú Ñ ñ ¿ ¡), French 85 90 97 99 9C 9D 9E 9F A3 A4 A7
    A9 AB (Ç Ô à â ç è é ê î ï ô ù û), Italian 80 86 87 8A 8E 92 97 9D 9E A1
    A5 A9 (À È É Ì Ò Ù à è é ì ò ù). The ones no file uses (Â Æ Ê Ë Î Ï Û æ ë)
    fill the gaps of that same Latin-1 order, and the font's glyphs confirm
    every one.

    In Unicode text, a byte with no character is written \\xNN (two hex
    digits) and a backslash \\\\. Encoding takes CHARMAP.json's extra letters
    ({"char": byte}, the font tool's) over the base set; a character neither
    has becomes the closest one that is there (ą→a, ł→l, ő→ö, “→", …→...),
    or ? when nothing is close, and is counted.

TOKENS AND PLACEHOLDERS

    The texts' markup, kept byte for byte: ~X~ with one character (colours
    ~r~ ~g~ ~b~ ~y~ ~p~ ~w~ ~l~ ~s~ ~h~, ~n~ new line, ~1~ a number, ~a~ a
    string, ~z~ subtitles, arrows ~<~ ~>~ ~u~ ~d~, pad buttons) and
    ~k~~ACTION~, the key bound to ACTION (as ~k~~PED_FIREWEAPON~).

    protect(text) -> (body, info) hides it from a machine translator:
      - tokens and spaces at the start or the end go into info (prefix,
        suffix): the translator never sees them, so most subtitles (~z~...)
        and coloured titles carry no placeholder at all;
      - every other run of tokens (spaces between them included) becomes a
        placeholder, numbered from 0 in order: [0], [1], ...;
      - \\xNN, \\\\ and anything already shaped like a placeholder are
        protected the same way.
      info is JSON-ready: {"prefix": str, "suffix": str, "tokens": [str]}.
    restore(translated, info) puts the markup back. It takes a placeholder
    however the translator returns it: spaces inside ([ 0 ]), full-width or
    CJK brackets (［0］ 【0】 〔0〕 〖0〗 ⟦0⟧), any script's digits (٣). It raises
    PlaceholderError unless each of [0]..[n-1] is there exactly once (apply
    then keeps that text untranslated). A ~ or \\ the translator adds is
    neutralised (- and a literal backslash) and a line break becomes ~n~.

    Why [n]: plain ASCII, short, a number in brackets like a citation, which
    translators keep in place; the official texts never contain [ or ], so it
    is unambiguous.

SIZE LIMITS (from the 1.0 code)

    Tables: none that matter. CText::Load (006A01A0) and LoadMissionText
    (0069FBF0) read TKEY and TDAT into operator-new blocks of the sizes in
    the file, so longer texts just take more memory (official MAIN: about
    150-170 KB of text, the largest mission table 17-20 KB). Fixed: at most
    200 tables (the TABL array), 32767 keys a table (16-bit binary search),
    names of up to 7 characters; serialize() enforces them.

    Texts, when shown:
      - 400 bytes. Subtitles and big messages are filled in (~1~ numbers,
        ~a~ strings, ~k~ key names) into 400-byte stack buffers with no bound
        (CMessages::Display 0069EFC0 and the Insert* functions it calls); help
        boxes are cut at 399 then filled in the same way. 400 bytes or more
        after filling in overruns the stack.
      - 256 bytes. When the font wraps a line after a colour token, it copies
        "~c~" and the rest of the text into a 256-byte stack buffer
        (CFont::ProcessCurrentString 0071A220): text with tokens past 252
        bytes can overrun it.
      - 128 bytes: big messages (titles) are cut to 128; harmless.
      - A text starting with * is never drawn (CFont::PrintString).
    The official texts stay under 300 bytes (one unused debug text has 456).
    risks() flags a text past the first two, counting ~1~ as 11 bytes and ~a~
    or a key name as 24; apply and info list them.

THE FILES THE COMMANDS WRITE

    dump: {"version": 4, "bits": 8, "tables": {name: [[hash_hex, text], ...]}}
          with the texts in TDAT order; build writes it back as it was.
    strings: one {"id": n, "text": body} a line: each distinct protected body
          once, in file order, leaving out bodies without a letter.
    apply: reads {"id": n, "text": translated} lines (the ids of strings run on
          the same GXT; later lines win), writes the GXT and prints what it
          replaced, what it kept, the table sizes and the texts at risk.
    language: the same translations as the file the game reads with
          MACANDREAS_GAME_LANGUAGE (src/textengine.cpp), which draws any
          script itself, so no character set and no byte limits:
          {"language": CODE, "name": NAME, "tables": {table: {"0xHASH":
          text}}}, the hash as 0x and 8 hex digits, the text UTF-8 with the
          game's markup and ~n~ for a line break. A text without a
          translation, with its placeholders lost, or translated as it was
          is left out: the game shows its own (English) there. Written
          beside OUT.json, then renamed; prints the counts.
"""
import argparse
import collections
import json
import os
import re
import struct
import unicodedata
import zlib

VERSION, BITS = 4, 8
MAX_TABLES = 200
MAX_KEYS = 32767
MAX_NAME = 7

MESSAGE_BUFFER = 400
FONT_LINE_BUFFER = 256
NUMBER_ROOM = 11
STRING_ROOM = 24


ACCENTED = ('ÀÁÂÄÆÇÈÉÊËÌÍÎÏÒÓÔÖÙÚÛÜß'
            'àáâäæçèéêëìíîïòóôöùúûü'
            'Ññ¿')

CHARS = {b: chr(b) for b in range(0x20, 0x7F)}
for _b in (0x2A, 0x40, 0x7B, 0x7D):
    del CHARS[_b]
CHARS[0x5E] = '¡'
CHARS[0x7C] = '°'
CHARS.update({0x80 + _i: _c for _i, _c in enumerate(ACCENTED)})
BASE = {c: b for b, c in CHARS.items()}


def _shown(b):
    c = CHARS.get(b)
    if c is None:
        return '\\x%02x' % b
    return '\\\\' if c == '\\' else c


_DECODE = [_shown(b) for b in range(256)]


def decode(raw):
    """A text's bytes as Unicode (\\xNN for a byte with no character, \\\\ for
    a backslash)."""
    return ''.join([_DECODE[b] for b in raw])


FALLBACK = {
    '‘': "'", '’': "'", '‚': "'", '\u201b': "'", '\u2032': "'", '´': "'",
    '\u02bc': "'", '‹': "'", '›': "'",
    '“': '"', '”': '"', '„': '"', '\u201f': '"', '\u2033': '"', '«': '"',
    '»': '"',
    '–': '-', '—': '-', '―': '-', '\u2012': '-', '\u2212': '-', '\u2010': '-',
    '\u2011': '-',
    '…': '...', '•': '-', '·': '.', '×': 'x', '÷': '/', '±': '+-',
    'º': '°', 'ª': 'a', '€': 'EUR',
    '\u00a0': ' ', '\u2002': ' ', '\u2003': ' ', '\u2004': ' ', '\u2005': ' ',
    '\u2006': ' ', '\u2007': ' ', '\u2008': ' ', '\u2009': ' ', '\u200a': ' ',
    '\u202f': ' ', '\u205f': ' ', '\u3000': ' ', '\t': ' ',
    '\u200b': '', '\u200c': '', '\u200d': '', '\u2060': '', '\ufeff': '',
    '\u00ad': '', '\r': '',
    'œ': 'oe', 'Œ': 'OE', 'ł': 'l', 'Ł': 'L', 'đ': 'd', 'Đ': 'D', 'ð': 'd',
    'Ð': 'D', 'þ': 'th', 'Þ': 'TH', 'ø': 'o', 'Ø': 'O', 'ı': 'i', 'ħ': 'h',
    'Ħ': 'H', 'ŋ': 'n', 'Ŋ': 'N', 'ĸ': 'k', 'ſ': 's', 'ƒ': 'f', 'ẞ': 'SS',
    'ŀ': 'l', 'Ŀ': 'L', 'ő': 'ö', 'Ő': 'Ö', 'ű': 'ü', 'Ű': 'Ü',
    '。': '.', '、': ',', '「': '"', '」': '"', '『': '"', '』': '"',
    'æ': 'ae', 'Æ': 'AE', 'ß': 'ss', '¡': '!', '¿': '?', '°': 'o',
    '*': '', '^': '', '|': '/', '{': '(', '}': ')', '@': 'a',
}

_UNIT = re.compile(r'\\x[0-9A-Fa-f]{2}|\\\\?|\n|.', re.S)


class Encoder:
    """Unicode -> the game's bytes, with charmap's extra letters.

    charmap: {"char": byte} for letters beyond the base set (the font tool's).
    It wins over the base set: a base character whose byte it takes is shown
    by its stand-in instead. replaced counts the characters given a stand-in
    and replacement says which (both cumulative over encode() calls).
    """

    def __init__(self, charmap=None):
        charmap = _check_charmap(charmap or {})
        taken = set(charmap.values())
        self.table = {c: b for c, b in BASE.items() if b not in taken}
        self.table.update(charmap)
        self.replaced = collections.Counter()
        self.replacement = {}

    def closest(self, ch):
        """The encodable string standing in for ch."""
        r = self.replacement.get(ch)
        if r is None:
            r = self._closest(ch)
            self.replacement[ch] = r
        return r

    def _ok(self, s):
        return all(c in self.table for c in s)

    def _closest(self, ch):
        if ch in FALLBACK and self._ok(FALLBACK[ch]):
            return FALLBACK[ch]
        nfd = unicodedata.normalize('NFD', ch)
        marks = [c for c in nfd if unicodedata.combining(c)]
        base = ''.join(c for c in nfd if not unicodedata.combining(c))
        for k in range(len(marks) - 1, -1, -1):
            s = unicodedata.normalize('NFC', base + ''.join(marks[:k]))
            if self._ok(s):
                return s
            if k == 0 and s in FALLBACK and self._ok(FALLBACK[s]):
                return FALLBACK[s]
        s = ''.join(c for c in unicodedata.normalize('NFKD', ch)
                    if not unicodedata.combining(c))
        if s != ch:
            s = ''.join(c if c in self.table else FALLBACK.get(c, '?')
                        for c in s)
            if s.strip('?') and self._ok(s):
                return s
        return '?'

    def encode(self, text):
        """text's bytes. Inside a ~token~ ASCII goes through as itself (the
        markup never depends on the charmap); outside, characters go through
        the table or their stand-in. \\xNN gives that byte, \\\\ (or a lone
        backslash) a backslash, a line break ~n~."""
        out = bytearray()
        in_token = False
        for m in _UNIT.finditer(unicodedata.normalize('NFC', text)):
            u = m.group()
            if len(u) == 4:
                out.append(int(u[2:], 16))
            elif u[0] == '\\':
                out.append(0x5C)
            elif u == '~':
                out.append(0x7E)
                in_token = not in_token
            elif u == '\n':
                out += b' ' if in_token else b'~n~'
            elif in_token and ' ' <= u < '\x7f':
                out.append(ord(u))
            elif u in self.table:
                out.append(self.table[u])
            else:
                r = self.closest(u)
                self.replaced[u] += 1
                out += bytes(self.table[c] for c in r)
        if 0 in out:
            raise ValueError('a text cannot contain a NUL byte (\\x00)')
        return bytes(out)


def encode(text, charmap=None):
    """text's bytes with the base set (and charmap); see Encoder."""
    return Encoder(charmap).encode(text)


def _check_charmap(charmap):
    if not isinstance(charmap, dict):
        raise ValueError('charmap: expected a JSON object {"char": byte}')
    out = {}
    for k, v in charmap.items():
        c = unicodedata.normalize('NFC', k)
        if isinstance(v, str):
            v = int(v, 0)
        if len(c) != 1:
            raise ValueError(f'charmap: {k!r} is not one character')
        if c in '~\\\n':
            raise ValueError(f'charmap: {k!r} is markup, it cannot be mapped')
        if not isinstance(v, int) or not 1 <= v <= 255 or v == 0x7E:
            raise ValueError(f'charmap: {k!r} -> {v!r}: bytes are 1-255, not 0x7E')
        out[c] = v
    return out


def key_hash(name):
    """The TKEY hash of a key name (as the game's CKeyGen::GetUppercaseKey)."""
    if isinstance(name, str):
        name = name.encode('ascii')
    return zlib.crc32(name.upper()) ^ 0xFFFFFFFF


def parse(data):
    """{table name: [(hash, text bytes), ...]} in file order; each table's
    texts in TDAT order."""
    if len(data) < 12:
        raise ValueError('too short for a GXT')
    version, bits = struct.unpack_from('<HH', data, 0)
    if (version, bits) != (VERSION, BITS):
        raise ValueError(f'not an 8-bit GXT of this game (header {version}, {bits})')
    if data[4:8] != b'TABL':
        raise ValueError('no TABL section after the header')
    size = struct.unpack_from('<I', data, 8)[0]
    if size % 12 or 12 + size > len(data):
        raise ValueError(f'bad TABL size {size}')
    tables = {}
    for i in range(size // 12):
        raw_name, offset = struct.unpack_from('<8sI', data, 12 + 12 * i)
        name = raw_name.split(b'\0')[0].decode('ascii')
        if name in tables:
            raise ValueError(f'table {name} listed twice')
        pos = offset
        if i:
            if data[pos:pos + 8].split(b'\0')[0] != raw_name.split(b'\0')[0]:
                raise ValueError(f'table {name}: its name does not start it')
            pos += 8
        keys = texts = None
        while keys is None or texts is None:
            if pos + 8 > len(data):
                raise ValueError(f'table {name}: no TKEY/TDAT')
            magic, n = struct.unpack_from('<4sI', data, pos)
            body = data[pos + 8:pos + 8 + n]
            if len(body) != n:
                raise ValueError(f'table {name}: {magic!r} runs past the end')
            if magic == b'TKEY':
                keys = [struct.unpack_from('<II', body, 8 * j) for j in range(n // 8)]
            elif magic == b'TDAT':
                texts = body
            pos += 8 + n
        entries = []
        for off, h in sorted(keys):
            end = texts.find(b'\0', off)
            if off >= len(texts) or end < 0:
                raise ValueError(f'table {name}: key {h:08x} points outside TDAT')
            entries.append((h, texts[off:end]))
        tables[name] = entries
    if tables and next(iter(tables)) != 'MAIN':
        raise ValueError('the first table is not MAIN')
    return tables


def read(path):
    """parse() of a file."""
    with open(path, 'rb') as f:
        return parse(f.read())


def serialize(tables):
    """The GXT bytes of {name: [(hash, bytes), ...]}: tables in the given
    order (MAIN first), texts in the given order, keys sorted by hash."""
    names = list(tables)
    if not names or names[0] != 'MAIN':
        raise ValueError('the first table must be MAIN')
    if len(names) > MAX_TABLES:
        raise ValueError(f'{len(names)} tables: the game takes {MAX_TABLES}')
    out = bytearray(struct.pack('<HH', VERSION, BITS))
    out += b'TABL' + struct.pack('<I', 12 * len(names))
    tabl = len(out)
    out += bytes(12 * len(names))
    for i, name in enumerate(names):
        raw_name = name.encode('ascii')
        if not 0 < len(raw_name) <= MAX_NAME or b'\0' in raw_name:
            raise ValueError(f'table name {name!r}: 1-{MAX_NAME} characters')
        entries = tables[name]
        if len(entries) > MAX_KEYS:
            raise ValueError(f'table {name}: {len(entries)} keys, '
                             f'the game takes {MAX_KEYS}')
        out += bytes(-len(out) % 4)
        struct.pack_into('<8sI', out, tabl + 12 * i, raw_name, len(out))
        if i:
            out += raw_name.ljust(8, b'\0')
        data = bytearray()
        keys = []
        for h, raw in entries:
            if b'\0' in raw:
                raise ValueError(f'table {name}, key {h:08x}: NUL inside the text')
            keys.append((h, len(data)))
            data += raw + b'\0'
        keys.sort()
        for a, b in zip(keys, keys[1:]):
            if a[0] == b[0]:
                raise ValueError(f'table {name}: key {a[0]:08x} twice')
        out += b'TKEY' + struct.pack('<I', 8 * len(keys))
        out += b''.join(struct.pack('<II', off, h) for h, off in keys)
        out += b'TDAT' + struct.pack('<I', len(data)) + data
    return bytes(out)


def write(tables, path):
    """serialize() into a file."""
    data = serialize(tables)
    with open(path, 'wb') as f:
        f.write(data)


_BRACKETS = '[［【〔〖⟦', ']］】〕〗⟧'
_SLOT = (f'[{re.escape(_BRACKETS[0])}]' r'\s*(\d+)\s*'
         f'[{re.escape(_BRACKETS[1])}]')
_SLOT_RE = re.compile(_SLOT)
_MARKUP = re.compile(r'~k~~[^~]*~|~[^~]*~|~|\\x[0-9A-Fa-f]{2}|\\\\|'
                     + _SLOT.replace('(', '(?:'))
PLACEHOLDER = '[{}]'


class PlaceholderError(ValueError):
    """A translation lost, repeated or invented a placeholder."""


def protect(text):
    """(body for a translator, info for restore); see the module notes."""
    runs = []
    for m in _MARKUP.finditer(text):
        s, e = m.span()
        if runs and not text[runs[-1][1]:s].strip():
            runs[-1][1] = e
        else:
            runs.append([s, e])
    i = len(text) - len(text.lstrip())
    if runs and runs[0][0] == i:
        i = runs.pop(0)[1]
        i += len(text[i:]) - len(text[i:].lstrip())
    j = len(text.rstrip())
    if runs and runs[-1][1] == j:
        j = runs.pop()[0]
        j = len(text[:j].rstrip())
    if i >= j:
        return '', {'prefix': text, 'suffix': '', 'tokens': []}
    body, pos, tokens = [], i, []
    for s, e in runs:
        body.append(text[pos:s])
        body.append(PLACEHOLDER.format(len(tokens)))
        tokens.append(text[s:e])
        pos = e
    body.append(text[pos:j])
    return ''.join(body), {'prefix': text[:i], 'suffix': text[j:], 'tokens': tokens}


def restore(translated, info):
    """The full text from a translated body; PlaceholderError if the
    placeholders don't come back exactly once each."""
    tokens = info['tokens']
    body = translated.strip().replace('~', '-').replace('\\', '\\\\')
    seen = []

    def put(m):
        n = int(m.group(1))
        if n >= len(tokens):
            raise PlaceholderError(f'placeholder [{n}] was not in the text')
        seen.append(n)
        return tokens[n]

    body = _SLOT_RE.sub(put, body)
    if sorted(seen) != list(range(len(tokens))):
        count = collections.Counter(seen)
        lost = [n for n in range(len(tokens)) if not count[n]]
        twice = sorted(n for n, k in count.items() if k > 1)
        raise PlaceholderError(f'placeholders lost {lost}, repeated {twice}')
    return info['prefix'] + body + info['suffix']


def has_letters(body):
    return any(c.isalpha() for c in body)


def unique_texts(tables):
    """The protected bodies to translate, in file order; a body's index is
    its id."""
    ids = {}
    for entries in tables.values():
        for _, raw in entries:
            body = protect(decode(raw))[0]
            if has_letters(body):
                ids.setdefault(body, len(ids))
    return list(ids)


_TOKENS = re.compile(rb'~k~~[^~]*~|~([^~]*)~')
_NOT_STYLE = (b'1', b'a', b'n', b'N')


def filled_length(raw):
    """raw's length with ~1~, ~a~ and ~k~ key names filled in (as large as
    they are likely to get)."""
    n = len(raw)
    for m in _TOKENS.finditer(raw):
        if m.group(1) is None or m.group(1) == b'a':
            n += STRING_ROOM - len(m.group())
        elif m.group(1) == b'1':
            n += NUMBER_ROOM - len(m.group())
    return n


def _styled(raw):
    """Whether raw has a token that may set a colour (conservatively: any
    but ~1~ ~a~ ~n~ and keys)."""
    return any(m.group(1) is not None and m.group(1) not in _NOT_STYLE
               for m in _TOKENS.finditer(raw))


def risks(raw):
    """Why a text could overrun a fixed buffer when shown ([] if it can't)."""
    n = filled_length(raw)
    if n >= MESSAGE_BUFFER:
        return [f'{n} bytes filled in: messages hold {MESSAGE_BUFFER - 1}']
    if n > FONT_LINE_BUFFER - 4 and _styled(raw):
        return [f'{n} bytes with colour tokens: '
                f'a wrapped line holds {FONT_LINE_BUFFER - 4}']
    return []


def _sizes(tables):
    return {name: sum(len(raw) + 1 for _, raw in entries)
            for name, entries in tables.items()}


def _risk_list(tables):
    out = []
    for name, entries in tables.items():
        for h, raw in entries:
            why = risks(raw)
            if why:
                out.append({'table': name, 'hash': f'{h:08x}', 'bytes': len(raw),
                            'why': why})
    return out


def _dump(args):
    tables = read(args.gxt)
    with open(args.out, 'w', encoding='utf-8') as f:
        f.write('{"version": %d, "bits": %d, "tables": {' % (VERSION, BITS))
        for t, (name, entries) in enumerate(tables.items()):
            f.write(',' if t else '')
            f.write('\n %s: [' % json.dumps(name))
            f.write(','.join('\n  ' + json.dumps([f'{h:08x}', decode(raw)],
                                                  ensure_ascii=False)
                             for h, raw in entries))
            f.write(']')
        f.write('\n}}\n')
    n = sum(len(e) for e in tables.values())
    print(f'{args.gxt}: {len(tables)} tables, {n} texts -> {args.out}')


def _build(args):
    with open(args.json, encoding='utf-8') as f:
        doc = json.load(f)
    if (doc.get('version', VERSION), doc.get('bits', BITS)) != (VERSION, BITS):
        raise SystemExit(f'{args.json}: not an 8-bit GXT dump')
    enc = Encoder()
    try:
        tables = {name: [(int(h, 16), enc.encode(text)) for h, text in rows]
                  for name, rows in doc['tables'].items()}
    except (KeyError, TypeError, AttributeError) as e:
        raise SystemExit(f'{args.json}: not a dump ({e!r})')
    write(tables, args.out)
    print(f'{args.json} -> {args.out}')
    _print_replaced(enc)


def _strings(args):
    bodies = unique_texts(read(args.gxt))
    with open(args.out, 'w', encoding='utf-8') as f:
        for n, body in enumerate(bodies):
            f.write(json.dumps({'id': n, 'text': body}, ensure_ascii=False) + '\n')
    print(f'{args.gxt}: {len(bodies)} texts to translate -> {args.out}')


def _load_translations(path):
    out = {}
    with open(path, encoding='utf-8') as f:
        for line_no, line in enumerate(f, 1):
            if not line.strip():
                continue
            try:
                obj = json.loads(line)
                out[int(obj['id'])] = str(obj['text'])
            except (ValueError, KeyError, TypeError) as e:
                raise SystemExit(f'{path}:{line_no}: {e}')
    return out


def _apply(args):
    tables = read(args.gxt)
    translations = _load_translations(args.translations)
    if args.charmap == '-':
        charmap = {}
    else:
        with open(args.charmap, encoding='utf-8') as f:
            charmap = json.load(f)
    enc = Encoder(charmap)
    ids = {}
    missing, errors, changed = {}, {}, 0
    out = {}
    for name, entries in tables.items():
        rows = []
        for h, raw in entries:
            text = decode(raw)
            body, info = protect(text)
            if has_letters(body):
                n = ids.setdefault(body, len(ids))
                t = translations.get(n)
                if t is None or not t.strip():
                    missing[n] = None
                else:
                    try:
                        text = restore(t, info)
                    except PlaceholderError as e:
                        errors.setdefault(n, {'id': n, 'table': name,
                                              'hash': f'{h:08x}', 'error': str(e)})
            new = enc.encode(text)
            changed += new != raw
            rows.append((h, new))
        out[name] = rows
    write(out, args.out)

    missing, errors = list(missing), list(errors.values())
    unknown = sorted(n for n in translations if n >= len(ids))
    before, after = _sizes(tables), _sizes(out)
    risky = _risk_list(out)
    old = {(r['table'], r['hash']) for r in _risk_list(tables)}
    print(f'{args.gxt} -> {args.out}: {len(ids)} texts to translate, '
          f'{len(ids) - len(missing) - len(errors)} translated, {len(missing)} without '
          f'a translation, {len(errors)} kept (placeholders lost); '
          f'{changed} entries changed')
    if unknown:
        print(f'  {len(unknown)} translation ids not in this file (first {unknown[0]}): '
              'was strings run on another GXT?')
    for e in errors[:10]:
        print(f'  kept id {e["id"]} ({e["table"]} {e["hash"]}): {e["error"]}')
    _print_replaced(enc)
    _print_sizes(before, after)
    _print_risks(risky, old)
    if args.report:
        report = {
            'texts': len(ids), 'missing': missing, 'placeholder_errors': errors,
            'unknown_ids': unknown, 'changed': changed,
            'replaced': {c: {'with': enc.replacement[c], 'count': k}
                         for c, k in enc.replaced.most_common()},
            'table_bytes': {n: [before[n], after[n]] for n in before},
            'risks': risky,
        }
        with open(args.report, 'w', encoding='utf-8') as f:
            json.dump(report, f, ensure_ascii=False, indent=1)


_ESCAPE = re.compile(r'\\x[0-9A-Fa-f]{2}|\\\\')


def engine_text(text):
    """A decoded (or restored) text as the language file has it: \\\\ a
    backslash, \\xNN its ASCII character (none if it has none), a line break
    ~n~."""
    def char(m):
        u = m.group()
        if u == '\\\\':
            return '\\'
        b = int(u[2:], 16)
        return chr(b) if 0x20 <= b < 0x7F else ''
    return _ESCAPE.sub(char, text).replace('\r', '').replace('\n', '~n~')


def _language(args):
    tables = read(args.gxt)
    translations = _load_translations(args.translations)
    ids = {}
    done, same, missing, errors = set(), set(), set(), set()
    out = {}
    for name, entries in tables.items():
        rows = {}
        for h, raw in entries:
            text = decode(raw)
            body, info = protect(text)
            if not has_letters(body):
                continue
            n = ids.setdefault(body, len(ids))
            t = translations.get(n)
            if t is None or not t.strip():
                missing.add(n)
                continue
            try:
                new = restore(t, info)
            except PlaceholderError:
                errors.add(n)
                continue
            if new == text:
                same.add(n)
                continue
            if new.startswith('*') and not text.startswith('*'):
                new = new.lstrip('*')
            done.add(n)
            rows['0x%08X' % h] = engine_text(new)
        if rows:
            out[name] = rows
    doc = {'language': args.code, 'name': args.name, 'tables': out}
    part = args.out + '.part'
    with open(part, 'w', encoding='utf-8') as f:
        json.dump(doc, f, ensure_ascii=False, indent=1)
        f.write('\n')
    os.replace(part, args.out)
    entries = sum(len(rows) for rows in out.values())
    unknown = sum(1 for n in translations if n >= len(ids))
    print(f'{len(ids)} texts: {len(done)} translated, {len(same)} the same as in '
          f'English, {len(errors)} kept in English (placeholders lost), '
          f'{len(missing)} not translated; {entries} entries in {len(out)} tables')
    if unknown:
        print(f'  {unknown} translation ids not in this file: was strings run on another GXT?')


def _print_replaced(enc):
    if not enc.replaced:
        return
    total = sum(enc.replaced.values())
    print(f'  {total} characters the font lacks, replaced:')
    for c, k in enc.replaced.most_common():
        print(f'    {c!r} -> {enc.replacement[c]!r} x{k}')


def _print_sizes(before, after=None):
    after = after or before
    missions = sorted((n for n in before if n != 'MAIN'), key=lambda n: -after[n])
    shown = ['MAIN'] + missions[:3]
    total_b, total_a = sum(before.values()), sum(after.values())
    for n in shown:
        change = '' if after is before else f' -> {after[n]} ({after[n] - before[n]:+d})'
        print(f'  {n:8} {before[n]} bytes of text{change}')
    change = '' if after is before else f' -> {total_a}'
    print(f'  all {len(before)} tables {total_b}{change} '
          '(loaded into blocks of their own size: no table limit)')


def _print_risks(risky, old=()):
    if not risky:
        print('  no text past the 400/256-byte message and font buffers')
        return
    was = sum((r['table'], r['hash']) in old for r in risky)
    print(f'  {len(risky)} texts past a fixed buffer when shown'
          + (f' ({was} already in the original)' if old else '') + ':')
    for r in risky[:20]:
        mark = ' (original)' if (r['table'], r['hash']) in old else ''
        print(f'    {r["table"]} {r["hash"]}: {"; ".join(r["why"])}{mark}')


def _info(args):
    tables = read(args.gxt)
    n = sum(len(e) for e in tables.values())
    longest = sorted((len(raw) for e in tables.values() for _, raw in e), reverse=True)
    print(f'{args.gxt}: {len(tables)} tables, {n} texts, '
          f'{len(unique_texts(tables))} distinct to translate; longest texts '
          f'{", ".join(map(str, longest[:5]))} bytes')
    _print_sizes(_sizes(tables))
    _print_risks(_risk_list(tables))


def _charset(args):
    doc = json.dumps({c: b for c, b in BASE.items()}, ensure_ascii=False, indent=1)
    if args.out:
        with open(args.out, 'w', encoding='utf-8') as f:
            f.write(doc + '\n')
    else:
        print(doc)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    sub = p.add_subparsers(dest='command', required=True)
    c = sub.add_parser('dump', help='every table and text as JSON')
    c.add_argument('gxt')
    c.add_argument('out')
    c.set_defaults(run=_dump)
    c = sub.add_parser('build', help='a dump back into a GXT')
    c.add_argument('json')
    c.add_argument('out')
    c.set_defaults(run=_build)
    c = sub.add_parser('strings', help='the unique texts to translate, as JSONL')
    c.add_argument('gxt')
    c.add_argument('out')
    c.set_defaults(run=_strings)
    c = sub.add_parser('apply', help='a GXT with the translations put in')
    c.add_argument('gxt')
    c.add_argument('translations')
    c.add_argument('charmap', help='{"char": byte} JSON, or - for the base set only')
    c.add_argument('out')
    c.add_argument('--report', help='also write the report as JSON here')
    c.set_defaults(run=_apply)
    c = sub.add_parser('language', help="the game's language file (UTF-8 JSON) "
                       'with the translations')
    c.add_argument('gxt')
    c.add_argument('translations')
    c.add_argument('code', help='the language code (de, cy, zh-Hans...)')
    c.add_argument('name', help='its name, in itself')
    c.add_argument('out')
    c.set_defaults(run=_language)
    c = sub.add_parser('info', help='table sizes and texts near the limits')
    c.add_argument('gxt')
    c.set_defaults(run=_info)
    c = sub.add_parser('charset', help='the base character map as JSON')
    c.add_argument('out', nargs='?')
    c.set_defaults(run=_charset)
    args = p.parse_args(argv)
    try:
        args.run(args)
    except (OSError, ValueError) as e:
        raise SystemExit(f'gxt.py: {e}')


if __name__ == '__main__':
    main()
