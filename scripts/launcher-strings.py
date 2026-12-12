#!/usr/bin/env python3
"""The launcher's words, for its translations (languages/<code>.json).

Every string literal in app/launcher.mm that reads as words for the player
(and the catalogue's mods' words: catalog/mods/*.json's about, status and
missing; their titles and authors are names)
(a space in it, or a capitalised word; not a path, a link, a key, a pattern),
adjacent literals joined as the compiler joins them. printf's placeholders
(%@, %d, %ld, %.0f...) become {1}, {2}... in order: a translation puts them
where its language needs them. The launcher translates as text is set
(Tr(): whole strings, then these patterns, then sentence by sentence).

  python3 -I scripts/launcher-strings.py              the list, as JSON
  python3 -I scripts/launcher-strings.py --check      which languages miss which
  python3 -I scripts/launcher-strings.py --same       the strings every language
                                                      keeps as they are, as JSON

scripts/make-dmg.sh puts the list and --same's in the app's kit, as
languages/_strings.json and languages/_same.json (lists, not languages: the
launcher takes only files with a "language"), for scripts/app-language.sh.
--same reads only languages/, so it works in the kit too.
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "app", "launcher.mm")
CATALOG = os.path.join(ROOT, "catalog", "mods")
LANGUAGES = os.path.join(ROOT, "languages")

PRINTF = re.compile(r"%(?:\d+\$)?[-+#0]*\d*(?:\.\d+)?(?:hh|h|ll|l|z|t|j|L)?[@dDiuUxXoOfFeEgGcCsSp]")
NOT_WORDS = [
    re.compile(r"^(https?|file)://"),
    re.compile(r"^[~/.]"),
    re.compile(r"^[A-Z0-9_]+(=.*)?$"),
    re.compile(r"^[a-z][A-Za-z0-9_.+-]*$"),
    re.compile(r"[\\^$|\[\]]"),
    re.compile(r"^-[A-Za-z]"),
    re.compile(r"^[A-Za-z0-9_.-]+\.(json|tsv|txt|ini|zip|7z|rar|asi|cs|dll|exe|app|dmg|plist|log|sh|py|mm|cpp|dylib|cleo|img|dat)$", re.I),
    re.compile(r"^[A-Za-z]+[A-Z][A-Za-z]*$"),
    re.compile(r"^[A-Za-z]+\.[A-Za-z0-9_.]*$"),
    re.compile(r"^[^A-Za-z]*$"),
]


def literals(text):
    """The source's string literals (adjacent ones joined), comments left out."""
    out, i, n = [], 0, len(text)
    current = None
    while i < n:
        c = text[i]
        if text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        if c == "'":
            j = i + 1
            while j < n and text[j] != "'":
                j += 2 if text[j] == "\\" else 1
            i = j + 1
            continue
        if c == '"' or (c == "@" and i + 1 < n and text[i + 1] == '"'):
            before = text[max(0, i - 6):i]
            internal = before == "CFSTR(" or before.endswith("NSLog(")
            j = i + (2 if c == "@" else 1)
            buf = []
            while j < n and text[j] != '"':
                if text[j] == "\\" and j + 1 < n:
                    buf.append({"n": "\n", "t": "\t", '"': '"', "\\": "\\"}.get(text[j + 1], "\\" + text[j + 1]))
                    j += 2
                else:
                    buf.append(text[j])
                    j += 1
            s = "".join(buf)
            current = s if current is None else current + s
            i = j + 1
            k = i
            while k < n and text[k] in " \t\r\n":
                k += 1
            if not (k < n and (text[k] == '"' or text.startswith('@"', k))):
                if not internal:
                    out.append(current)
                current = None
            continue
        i += 1
    return out


def is_words(s):
    t = s.strip()
    if len(t) < 2 or s.endswith("\n"):
        return False
    if " " not in t and (re.search(r"[/\\,]|:.", t) or re.search(r"\d", t)):
        return False
    if any(p.search(t) for p in NOT_WORDS):
        return bool(re.fullmatch(r"[A-Z][a-z]+[a-z.…!?]*", t))
    return bool(re.search(r"[A-Za-z]{2}", t)) and (" " in t or t[0].isupper())


def template(s):
    """printf's placeholders as {1}, {2}... in order."""
    k = 0

    def number(m):
        nonlocal k
        if m.group(0) == "%%":
            return "%"
        k += 1
        return "{%d}" % k

    return re.sub(r"%%|" + PRINTF.pattern, number, s)


def names(text):
    """Names, kept as they are in every language: who made the mods (an
    Extra's second field), the credits' names and authors. (The mods' own
    names are translated: their words; brands kept.)"""
    out = set()
    for block in re.finditer(r"const Extra k\w+\[\] = \{(.*?)\n\};", text, re.S):
        for m in re.finditer(r'^\s*\{@"((?:[^"\\]|\\.)*)",\s*@"((?:[^"\\]|\\.)*)"', block.group(1), re.M):
            out.add(m.group(2))
    for m in re.finditer(r'creditName:@"((?:[^"\\]|\\.)*)"[^;]*?by:@"((?:[^"\\]|\\.)*)"', text, re.S):
        out.update(m.groups())
    return out


def catalog():
    """The catalogue's mods, in id order."""
    mods = []
    for f in sorted(os.listdir(CATALOG)) if os.path.isdir(CATALOG) else []:
        if f.endswith(".json"):
            try:
                mods.append(json.load(open(os.path.join(CATALOG, f), encoding="utf-8")))
            except ValueError:
                pass
    return mods


def strings():
    seen, out = set(), []
    text = open(SOURCE, encoding="utf-8").read()
    keep = names(text)
    mods = catalog()
    for m in mods:
        keep.update(v for v in (m.get("author"),) if isinstance(v, str))
    said = [m[k] for m in mods for k in ("title", "about", "status", "missing") if isinstance(m.get(k), str)]
    for s in literals(text) + said:
        if not is_words(s) or s in keep:
            continue
        t = template(s)
        if not re.search(r"[A-Za-z]{2}", re.sub(r"\{\d+\}", "", t)):
            continue
        if t not in seen:
            seen.add(t)
            out.append(t)
    return out


def translations():
    """Each language's file (languages/<code>.json) but English's variants
    (only what they spell otherwise) and the lists (_strings.json...)."""
    for f in sorted(os.listdir(LANGUAGES)) if os.path.isdir(LANGUAGES) else []:
        if f.endswith(".json") and not f.startswith(("en-", "_")):
            yield f, json.load(open(os.path.join(LANGUAGES, f), encoding="utf-8"))


def same():
    """The strings every language has as they are in English (names, brands,
    formats): sorted."""
    common = None
    for _, have in translations():
        kept = {k for k, v in have.get("strings", {}).items() if k == v}
        common = kept if common is None else common & kept
    return sorted(common or ())


if __name__ == "__main__":
    if "--same" in sys.argv:
        json.dump(same(), sys.stdout, ensure_ascii=False, indent=1)
        print()
        sys.exit(0)
    words = strings()
    if "--check" in sys.argv:
        for f, have in translations():
            missing = [w for w in words if w not in have.get("strings", {})]
            print(f"{f}: {len(words) - len(missing)} of {len(words)}" + (f", missing e.g. {missing[0]!r}" if missing else ""))
        sys.exit(0)
    json.dump(words, sys.stdout, ensure_ascii=False, indent=1)
    print()
