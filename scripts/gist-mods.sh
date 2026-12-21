#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
KIT=$PWD
CACHE="$HOME/Library/Caches/MacAndreas/packs"
WORK="$HOME/Library/Caches/MacAndreas/gist"
GTA3SC_REF=e9b4c3035c77b013f57af8595bc76b777acf73f6
LIBRARY_REF=4ea6da3c50e25a4607df826dd1114b290549cfde
CXX=${CXX:-clang++}
MODS='
fairpolice|b8c2123032a21b99f8dccf583030d9d1|d685d624c36b9d112195d55b18854200815346cc||48855d69b9062d4b66e2627356810a4b0065cceb06e35405defbb822de7dc349
rules|731b8641ba4e9688d87402464b2765d2|bfd6be03f14c697bb54951fbe7ed910034bfc8cc|-O|9136c02be315623f665b2f10194ad0e21f73658309702a73a79e085876194e5b
'
FLAGS=(--config=gtasa --guesser --cs -fbreak-continue -fno-entity-tracking)
say() { printf '%s\n' "$*"; }
fail() { printf '%s\n' "$*" >&2; exit 1; }
[ $# -gt 0 ] || fail "usage: scripts/gist-mods.sh <pack> ..."
for t in curl tar python3 "$CXX"; do command -v "$t" > /dev/null || fail "$t isn't installed (the Xcode Command Line Tools have it)."; done
mkdir -p "$CACHE" "$WORK"/{dl,gen,gists}

G3="$WORK/gta3sc-$GTA3SC_REF"
if [ ! -x "$G3/bin/gta3sc" ]; then
  say "Building the compiler (gta3sc, once)…"
  rm -rf "$G3" && mkdir -p "$G3"/{src,obj,bin}
  curl -fsSL "https://codeload.github.com/thelink2012/gta3sc/tar.gz/$GTA3SC_REF" -o "$WORK/dl/gta3sc.tar.gz" ||
    fail "GitHub didn't answer (offline?): try again."
  tar -xzf "$WORK/dl/gta3sc.tar.gz" -C "$G3/src" --strip-components=1
  S="$G3/src"
  INC=(-I"$S/src" -I"$S/deps" -I"$S/deps/rapidxml" -I"$S/deps/cppformat" -I"$S/deps/optional/include"
       -I"$S/deps/expected/include" -I"$S/deps/any/include" -I"$S/deps/variant/include")
  pids=()
  for f in "$S"/src/*.cpp "$S/deps/cppformat/cppformat/format.cc"; do
    "$CXX" -std=gnu++17 -O2 -DNDEBUG -w "${INC[@]}" -c "$f" -o "$G3/obj/$(basename "$f").o" & pids+=($!)
  done
  for p in "${pids[@]}"; do wait "$p" || fail "The compiler didn't build."; done
  "$CXX" "$G3"/obj/*.o -o "$G3/bin/gta3sc.new" && cp -R "$S/config" "$G3/bin/config" && mv "$G3/bin/gta3sc.new" "$G3/bin/gta3sc"
fi

if [ ! -s "$WORK/gen/$LIBRARY_REF/sb-commands.xml" ]; then
  say "Reading the CLEO commands (Sanny Builder's library)…"
  mkdir -p "$WORK/dl/library" "$WORK/gen/$LIBRARY_REF"
  for f in sa.json enums.json; do
    curl -fsSL "https://raw.githubusercontent.com/sannybuilder/library/$LIBRARY_REF/sa/$f" -o "$WORK/dl/library/$f" ||
      fail "GitHub didn't answer (offline?): try again."
  done
  python3 -I "$KIT/scripts/sb2gta3sc.py" "$WORK/dl/library/sa.json" "$WORK/dl/library/enums.json" "$G3/bin/config" \
    "$WORK/gen/$LIBRARY_REF" > /dev/null
fi

for want in "$@"; do
  line=$(printf '%s\n' "$MODS" | grep "^$want|" || true)
  [ -n "$line" ] || fail "$want: no source MacAndreas recompiles."
  IFS='|' read -r pack gist rev flags sha <<< "$line"
  say "Downloading ${pack}'s source (Junior_Djjr's gist)…"
  d="$WORK/gists/$pack" && rm -rf "$d" && mkdir -p "$d"
  curl -fsSL -H 'Accept: application/vnd.github+json' "https://api.github.com/gists/$gist/$rev" -o "$d/gist.json" ||
    fail "GitHub didn't answer (offline, or its limit for now): try again later."
  python3 -I -c '
import json, sys
g = json.load(open(sys.argv[1], encoding="utf-8"))
f = [f for f in g["files"].values() if f["filename"].lower().endswith(".sc")]
if len(f) != 1 or f[0].get("truncated"):
    sys.exit("its gist isn'"'"'t one script")
open(sys.argv[2], "w", encoding="utf-8", newline="").write(f[0]["content"])' "$d/gist.json" "$d/source.sc"
  say "Recompiling ${pack}…"
  "$G3/bin/gta3sc" compile "$d/source.sc" "${FLAGS[@]}" $flags --add-config="$WORK/gen/$LIBRARY_REF/sb-commands.xml" \
    --add-config="$WORK/gen/$LIBRARY_REF/sb-constants.xml" -o "$d/out.cs" > "$d/compile.log" 2>&1 ||
    fail "$pack didn't compile: $(tail -1 "$d/compile.log")"
  [ "$(shasum -a 256 "$d/out.cs" | cut -d' ' -f1)" = "$sha" ] ||
    fail "$pack compiled, but not as its author's build: not installed."
  rm -f "$CACHE"/gist-"$pack"-*.cs
  mv "$d/out.cs" "$CACHE/gist-$pack-${rev:0:7}.cs"
  say "$pack: recompiled from its source, the same as its author's build."
done
