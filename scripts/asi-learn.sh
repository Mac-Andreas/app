#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
GAME="${1:?usage: scripts/asi-learn.sh <SA folder> [your .exe]}"
EXE="${2:-$(python3 -I scripts/exe.py "$GAME" 2> /dev/null || true)}"
GAME="$(cd "$GAME" && pwd)"
jobs=$(( $(sysctl -n hw.perflevel0.physicalcpu 2> /dev/null || sysctl -n hw.ncpu) + 2 ))
mkdir -p work/asi/use dist/packs/asi
ASIS=$(ls work/asi/use/*.asi work/asi/use/*.cleo work/asi/use/*.dll 2> /dev/null | sort -f || true)
ID=$([ -n "$ASIS" ] && python3 -I scripts/asi.py id $ASIS || echo none)
CALLS=$(python3 -I scripts/asi.py cleo-missing dist/packs/asi/cleo symbols/functions.tsv \
          work/asi/lift/game.manifest 2> /dev/null | tr '\n' ' ' || true)
if [ "$(cat work/asi/built.id 2> /dev/null)" = "$ID" ] && [ -x out/game ] && [ -z "$CALLS" ]; then
  echo "The game is built with these plugins already."
  exit 0
fi

build() {
  MACANDREAS_LOCKED=1 scripts/lift.sh "$GAME" "$EXE" > work/asi-lift.log 2>&1 || { tail -5 work/asi-lift.log >&2; exit 1; }
  caffeinate -i ninja -C out -j"$jobs" game > work/asi-build.log 2>&1 || { grep -m5 error work/asi-build.log >&2; exit 1; }
}

want=""
for a in $ASIS; do want="$want$(basename "$a") "; done
have=$(sed -n 's/^constexpr const char\* kAsiSet = "\(.*\)";/\1/p' generated/asi.inc 2> /dev/null || true)
if [ "$ID" != "$have" ] || [ -n "$CALLS" ]; then
  [ -n "$CALLS" ] && echo "== CLEO scripts call the game at $CALLS: built again with those…"
  echo "== Building the game with ${want:-no plugins}(a few minutes, once)…"
  for f in dist/packs/asi/*.asi dist/packs/asi/*.cleo dist/packs/asi/*.dll; do [ -f "$f" ] && rm -f "$f"; done
  for a in $ASIS; do cp "$a" dist/packs/asi/; done
  build
fi
if [ -z "$ASIS" ]; then
  rm -f work/asi/patches.txt
  echo none > work/asi/built.id
  echo "The game is built without plugins."
  exit 0
fi
for a in $ASIS; do cp "$a" dist/packs/asi/; done

if ! grep -q "^# asi $ID" work/asi/patches.txt 2> /dev/null; then
  for known in "asi-learnt/$ID.txt" "work/asi/learnt/$ID.txt"; do
    if [ -s "$known" ]; then
      echo "== Building the game with the plugins' changes learnt before ($known)…"
      cp "$known" work/asi/patches.txt
      build
      break
    fi
  done
fi

for round in 1 2 3 4; do
  rm -f work/asi/patches.new
  echo "== Learning how the plugins change the game (round $round)…"
  SA_FULLSCREEN=window SA_ASI_LEARN="$PWD/work/asi/patches.new" SA_ASI_ID="$ID" \
    SA_PACKS_DIR="$PWD/dist/packs" SA_HD_DIR="$PWD/dist/hd" \
    timeout 180 out/game --game-dir "$GAME" --exe "$EXE" > work/asi-learn.log 2>&1 || true
  if [ ! -s work/asi/patches.new ]; then
    echo "The game didn't reach its first frames with the plugins: see work/asi-learn.log." >&2
    tail -5 work/asi-learn.log >&2
    exit 1
  fi
  if [ -s work/asi/patches.txt ] && cmp -s <(grep -v '^#' work/asi/patches.new) <(grep -v '^#' work/asi/patches.txt) &&
     grep -q "kAsiPatchesSha = \"$(grep -v '^#' work/asi/patches.txt | sed 's/ late$//' | shasum -a 256 | cut -d' ' -f1)\"" generated/asi.inc; then
    echo "$ID" > work/asi/built.id
    mkdir -p work/asi/learnt && cp work/asi/patches.txt "work/asi/learnt/$ID.txt"
    echo "The game is built with the plugins' changes ($(grep -vc '^#' work/asi/patches.txt) places)."
    exit 0
  fi
  mv work/asi/patches.new work/asi/patches.txt
  echo "== Building the game with the plugins' $(grep -vc '^#' work/asi/patches.txt) changes…"
  build
done
echo "The plugins kept changing the game's code: see work/asi-learn.log." >&2
exit 1
