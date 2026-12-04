#!/usr/bin/env python3
"""MacAndreas's translators, for scripts/game-language.sh and
scripts/app-language.sh: Apple's (tools/translate: macOS 26's Translation
framework) or MADLAD-400 (tools/madlad: MLX on the GPU). Both take JSON lines
{"id": n, "text": "..."}, keep [N], {N} and ⟦…⟧ placeholders, and report
"translated N of M" as they go.

  translator.py names CODE
      the language's names, "English<TAB>its own" (Foundation's, from CLDR;
      else tools/madlad/languages.json's English name for both)
  translator.py tool apple|madlad
      the translator's command, its path (Apple's built first if need be;
      exit 3 if there is none): for its --download (Apple's: the system's
      prompt for a language) or --setup (MADLAD-400's)
  translator.py translate CODE IN.jsonl OUT.jsonl [--limit N]
      chooses the translator, prints "== Translating into <English name>
      with Apple's translator" (or "with MADLAD-400"), then translates IN's
      texts into OUT, printing "translated N of M" over all of IN (with
      --limit, its first N lines), N growing to M
  translator.py app-input STRINGS.json SAME.json OUT.jsonl
      the launcher's words to translate (languages/_strings.json), those
      every language keeps as they are (_same.json) left out
  translator.py app-output STRINGS.json SAME.json TRANSLATIONS.jsonl CODE NAME OUT.json
      the translations as a launcher language, languages/<code>.json's
      format: {"language": NAME, "code": CODE, "strings": {English: text}}

CHOOSING (MACANDREAS_TRANSLATOR=apple|madlad|auto; auto when unset)
    auto: Apple's when it has the language installed. When it has it but not
    downloaded: stop, "needs: apple-download" (exit 2). When it hasn't it
    (or can't run on this Mac: macOS before 26), MADLAD-400: set up -> it;
    not set up -> "needs: madlad-setup" (exit 2); not one of its languages ->
    "unsupported" (exit 3). apple or madlad: that one only, with the same
    lines.
    Apple's tool is the kit's tools/translate/translate (scripts/make-dmg.sh
    builds it into the app); without one (a checkout), it is built once from
    translate.swift into ~/Library/Caches/MacAndreas/translate/bin/. When it
    can't be built, Apple's counts as not having the language.

RESUMING
    Each translator's work is kept beside OUT, in OUT.<apple|madlad>.jsonl
    (translations.apple.jsonl...): {"id", "text", "source", "by"} lines, a
    translation, the text it was made from and the translator. The
    translators write their output only once done, so the texts go to them a
    chunk at a time and each chunk is added there whole (then synced). Run
    again, a line whose id still has the same text in IN counts as done and
    only the rest is translated (lines for other texts are dropped: another
    copy of the game, MacAndreas's words changed). Once done, OUT gets the
    chosen translator's lines; the other's stay for when it's chosen again.

Exit 0 done; 1 an error, its last line on stdout "error: ..."; 2 and 3 as
above. The translators' own messages go to stderr. Python 3.9 or later,
standard library only (run it as python3 -I).
"""
import argparse
import json
import os
import re
import signal
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.expanduser('~/Library/Caches/MacAndreas/translate')
APPLE_SOURCE = os.path.join(ROOT, 'tools', 'translate', 'translate.swift')
APPLE_KIT = os.path.join(ROOT, 'tools', 'translate', 'translate')
APPLE_BUILT = os.path.join(CACHE, 'bin', 'translate')
APPLE_BUILD = ['/usr/bin/xcrun', '--sdk', 'macosx', 'swiftc', '-O', '-parse-as-library',
               '-target', 'arm64-apple-macos14.0']
MADLAD = os.path.join(ROOT, 'tools', 'madlad', 'madlad')
MADLAD_LANGUAGES = os.path.join(ROOT, 'tools', 'madlad', 'languages.json')

LABEL = {'apple': "Apple's translator", 'madlad': 'MADLAD-400'}
NEEDS = {'apple': 'needs: apple-download', 'madlad': 'needs: madlad-setup'}
CHUNK = {'apple': 1000, 'madlad': 300}
PROGRESS = re.compile(r'translated (\d+) of (\d+)$')
SLOT = re.compile(r'\{\d+\}')

CHILDREN = []


def say(line):
    print(line, flush=True)


def warn(message):
    sys.stderr.write(message.rstrip('\n') + '\n')
    sys.stderr.flush()


def stop(code, line):
    say(line)
    sys.exit(code)


def error(message):
    stop(1, 'error: ' + message)


def write_whole(path, text):
    """text into path: written beside it, then renamed."""
    part = path + '.part'
    with open(part, 'w', encoding='utf-8') as f:
        f.write(text)
    os.replace(part, path)


def read_lines(path, tolerant=False):
    """The {"id", "text", ...} objects of a JSON-lines file. tolerant: lines
    that aren't one (the last, cut short by an interruption) left out."""
    items = []
    with open(path, encoding='utf-8') as f:
        for n, line in enumerate(f, 1):
            if not line.strip():
                continue
            try:
                obj = json.loads(line)
                if not isinstance(obj, dict) or 'id' not in obj or not isinstance(obj.get('text'), str):
                    raise ValueError
            except ValueError:
                if tolerant:
                    continue
                error(f'{path}, line {n}: not {{"id": n, "text": "..."}}')
            items.append(obj)
    return items


def key(i):
    return json.dumps(i, sort_keys=True)


def load_list(path):
    with open(path, encoding='utf-8') as f:
        doc = json.load(f)
    if not isinstance(doc, list) or not all(isinstance(s, str) for s in doc):
        error(f'{path}: not a list of strings')
    return doc


NAMES_JS = '''function run(argv) {
  ObjC.import("Foundation");
  const name = (locale) => {
    const s = $.NSLocale.localeWithLocaleIdentifier(locale).localizedStringForLocaleIdentifier(argv[0]);
    return s.isNil() ? "" : s.js;
  };
  return name("en") + "\\t" + name(argv[0]);
}'''


def madlad_name(code):
    try:
        with open(MADLAD_LANGUAGES, encoding='utf-8') as f:
            by = {row['code'].lower(): row['name'] for row in json.load(f)}
    except (OSError, ValueError, KeyError, TypeError):
        return ''
    c = code.lower()
    while c:
        if c in by:
            return by[c]
        c = c.rpartition('-')[0]
    return ''


def names(code):
    """(English name, the name in itself, capitalised as a title)."""
    english = own = ''
    try:
        r = subprocess.run(['/usr/bin/osascript', '-l', 'JavaScript', '-e', NAMES_JS, code],
                           capture_output=True, text=True, timeout=60)
        parts = r.stdout.rstrip('\n').split('\t')
        if r.returncode == 0 and len(parts) == 2:
            english, own = parts
    except (OSError, subprocess.TimeoutExpired):
        pass
    english = english or madlad_name(code) or code
    own = own or english
    return english, own[:1].upper() + own[1:]


def mtime(path):
    try:
        return os.path.getmtime(path)
    except OSError:
        return None


def apple_tool():
    """Apple's translator: the kit's, else one built from translate.swift
    (rebuilt when the source is newer); None if there is none."""
    source = mtime(APPLE_SOURCE)
    for path in (APPLE_KIT, APPLE_BUILT):
        t = mtime(path)
        if t is not None and os.access(path, os.X_OK) and (source is None or t >= source):
            return path
    if source is None:
        return None
    if subprocess.run(['/usr/bin/xcode-select', '-p'], capture_output=True).returncode != 0:
        warn("Apple's translator: no developer tools to build it with")
        return None
    warn(f"building Apple's translator (tools/translate/translate.swift) into {os.path.dirname(APPLE_BUILT)}")
    os.makedirs(os.path.dirname(APPLE_BUILT), exist_ok=True)
    part = APPLE_BUILT + '.part'
    try:
        r = subprocess.run(APPLE_BUILD + [APPLE_SOURCE, '-o', part], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        ok = r.returncode == 0 and os.path.isfile(part)
        out = r.stdout
    except OSError as e:
        ok, out = False, str(e)
    if not ok:
        warn(out[-3000:])
        warn("Apple's translator could not be built (it needs the macOS 26 SDK)")
        if os.path.exists(part):
            os.remove(part)
        return None
    os.replace(part, APPLE_BUILT)
    return APPLE_BUILT


def madlad_tool():
    return [MADLAD] if os.access(MADLAD, os.X_OK) else ['/bin/sh', MADLAD]


def tool(args):
    path = apple_tool() if args.kind == 'apple' else MADLAD
    if not path or not os.path.isfile(path):
        stop(3, 'unsupported')
    say(path)


def status(cmd, code):
    """(exit status or None, the tool's English name for the language, its
    message)."""
    try:
        r = subprocess.run(cmd + ['--status', '--to', code], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, timeout=300)
    except (OSError, subprocess.TimeoutExpired) as e:
        return None, '', str(e)
    first = (r.stdout.strip().splitlines() or [''])[0].split(None, 2)
    message = (r.stderr.strip().splitlines() or [''])[-1]
    return r.returncode, first[2] if len(first) == 3 else '', message


def choose(code):
    """(kind, command, English name), or the run ends with needs/unsupported."""
    want = (os.environ.get('MACANDREAS_TRANSLATOR') or 'auto').strip().lower()
    if want not in ('auto', 'apple', 'madlad'):
        error(f'MACANDREAS_TRANSLATOR is apple, madlad or auto, not {want!r}')
    if want != 'madlad':
        tool = apple_tool()
        rc, name, message = status([tool], code) if tool else (3, '', '')
        for _ in range(2):
            if rc != 2:
                break
            time.sleep(3)
            rc, name, message = status([tool], code)
        if message:
            warn(message)
        if rc == 0:
            return 'apple', [tool], name
        if rc == 2:
            stop(2, NEEDS['apple'])
        if want == 'apple':
            if rc == 3:
                stop(3, 'unsupported')
            error(f"Apple's translator did not answer ({message or rc})")
    cmd = madlad_tool()
    rc, name, message = status(cmd, code)
    if message:
        warn(message)
    if rc == 0:
        return 'madlad', cmd, name
    if rc == 2:
        stop(2, NEEDS['madlad'])
    if rc == 3:
        stop(3, 'unsupported')
    error(f'MADLAD-400 did not answer ({message or rc})')


_shown = [None]


def progress(n, total):
    if _shown[0] != (n, total):
        _shown[0] = (n, total)
        say(f'translated {n} of {total}')


def run_chunk(kind, cmd, code, chunk, out, done, total):
    """chunk's translations (its order), from one run of the translator."""
    cin, cout = out + '.chunk-in.jsonl', out + '.chunk-out.jsonl'
    write_whole(cin, ''.join(json.dumps({'id': o['id'], 'text': o['text']}, ensure_ascii=False) + '\n'
                             for o in chunk))
    for attempt in range(3):
        if os.path.exists(cout):
            os.remove(cout)
        try:
            proc = subprocess.Popen(cmd + ['--to', code, '--in', cin, '--out', cout], stdin=subprocess.DEVNULL,
                                    stdout=sys.stderr, stderr=subprocess.PIPE, text=True, encoding='utf-8',
                                    errors='replace', bufsize=1)
        except OSError as e:
            error(f'{LABEL[kind]} could not start: {e}')
        CHILDREN.append(proc)
        last = ''
        for line in proc.stderr:
            line = line.strip()
            m = PROGRESS.match(line)
            if m:
                progress(done + min(int(m.group(1)), len(chunk)), total)
            elif line:
                warn(line)
                last = line
        rc = proc.wait()
        CHILDREN.remove(proc)
        if rc != 2 or kind != 'apple':
            break
        time.sleep(3)
    if rc == 2:
        stop(2, NEEDS[kind])
    if rc == 3:
        stop(3, 'unsupported')
    if rc != 0:
        why = last or (f'signal {-rc}' if rc < 0 else f'exit status {rc}')
        error(f'{LABEL[kind]} stopped: {why}')
    got = {key(o['id']): o['text'] for o in read_lines(cout)}
    lost = [o['id'] for o in chunk if key(o['id']) not in got]
    if lost:
        error(f'{LABEL[kind]} gave no translation for {len(lost)} texts (id {lost[0]} first)')
    for p in (cin, cout):
        os.remove(p)
    return [got[key(o['id'])] for o in chunk]


def translate(args):
    try:
        items = read_lines(args.input)
    except OSError as e:
        error(f'cannot read {args.input}: {e.strerror}')
    kind, cmd, english = choose(args.code)
    say(f'== Translating into {english or names(args.code)[0]} with {LABEL[kind]}')

    store = re.sub(r'(\.jsonl)?$', f'.{kind}.jsonl', args.out, count=1)
    source = {key(o['id']): o['text'] for o in items}

    def still_good():
        good = {}
        for path in (args.out, store):
            if os.path.exists(path):
                for o in read_lines(path, tolerant=True):
                    k = key(o['id'])
                    if o.get('by') == kind and o.get('source') == source.get(k):
                        good[k] = o
        return ''.join(json.dumps(o, ensure_ascii=False) + '\n' for o in good.values()), good

    text, kept = still_good()
    write_whole(store, text)

    selected = items[:args.limit] if args.limit else items
    todo = [o for o in selected if key(o['id']) not in kept]
    total = len(selected)
    done = total - len(todo)
    if kept:
        warn(f'{len(kept)} texts translated before; {len(todo)} to go')
    progress(done, total)
    size = CHUNK[kind]
    for start in range(0, len(todo), size):
        chunk = todo[start:start + size]
        got = run_chunk(kind, cmd, args.code, chunk, args.out, done, total)
        lines = ''.join(json.dumps({'id': o['id'], 'text': t, 'source': o['text'], 'by': kind},
                                   ensure_ascii=False) + '\n' for o, t in zip(chunk, got))
        with open(store, 'a', encoding='utf-8') as f:
            f.write(lines)
            f.flush()
            os.fsync(f.fileno())
        done += len(chunk)
        progress(done, total)
    write_whole(args.out, still_good()[0])


def app_input(args):
    strings = load_list(args.strings)
    same = set(load_list(args.same))
    rows = [json.dumps({'id': i, 'text': s}, ensure_ascii=False) + '\n'
            for i, s in enumerate(strings) if s not in same]
    write_whole(args.out, ''.join(rows))
    warn(f'{len(strings)} strings, {len(strings) - len(rows)} kept as they are, {len(rows)} to translate')


def app_output(args):
    strings = load_list(args.strings)
    same = set(load_list(args.same))
    got = {}
    if os.path.exists(args.translations):
        for o in read_lines(args.translations, tolerant=True):
            got[o['id']] = o
    out, translated, alike, english = {}, 0, 0, 0
    for i, s in enumerate(strings):
        if s in same:
            out[s] = s
            continue
        o = got.get(i)
        t = o['text'].strip() if o and o.get('source', s) == s else ''
        if not t or sorted(SLOT.findall(t)) != sorted(SLOT.findall(s)):
            english += 1
            continue
        t = s[:len(s) - len(s.lstrip())] + t + s[len(s.rstrip()):]
        out[s] = t
        alike += t == s
        translated += t != s
    doc = {'language': args.name, 'code': args.code, 'strings': out}
    write_whole(args.out, json.dumps(doc, ensure_ascii=False, indent=1) + '\n')
    say(f'{len(strings)} strings: {translated} translated, {alike} the same as in English, '
        f'{len(same)} kept as they are, {english} not translated')


def on_signal(n, _frame):
    for p in CHILDREN:
        if p.poll() is None:
            p.terminate()
    sys.exit(128 + n)


def main():
    for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        signal.signal(sig, on_signal)
    p = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    sub = p.add_subparsers(dest='command', required=True)
    c = sub.add_parser('names', help='the language\'s English name and its own')
    c.add_argument('code')
    c.set_defaults(run=lambda a: say('\t'.join(names(a.code))))
    c = sub.add_parser('tool', help="the translator's command")
    c.add_argument('kind', choices=['apple', 'madlad'])
    c.set_defaults(run=tool)
    c = sub.add_parser('translate', help='translate JSON lines, resumably')
    c.add_argument('code')
    c.add_argument('input')
    c.add_argument('out')
    c.add_argument('--limit', type=int, default=0, help='only the first N lines')
    c.set_defaults(run=translate)
    c = sub.add_parser('app-input', help="the launcher's words to translate")
    c.add_argument('strings')
    c.add_argument('same')
    c.add_argument('out')
    c.set_defaults(run=app_input)
    c = sub.add_parser('app-output', help='the translations as a launcher language')
    c.add_argument('strings')
    c.add_argument('same')
    c.add_argument('translations')
    c.add_argument('code')
    c.add_argument('name')
    c.add_argument('out')
    c.set_defaults(run=app_output)
    args = p.parse_args()
    try:
        args.run(args)
    except OSError as e:
        error(f'{e.filename or ""}: {e.strerror or e}'.lstrip(': '))
    except ValueError as e:
        error(str(e))


if __name__ == '__main__':
    main()
