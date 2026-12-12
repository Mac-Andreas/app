#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "error: $*"; exit 1; }
trap 'echo "error: game-language.sh stopped at line $LINENO"' ERR

[ $# -eq 2 ] || fail "usage: scripts/game-language.sh <code> <game folder>"
CODE="$1" GAME="$2"
case "$CODE" in
  '' | *[!A-Za-z0-9-]* | -*) fail "not a language code: $CODE" ;;
esac
LIMIT="${MACANDREAS_TRANSLATE_LIMIT:-0}"
case "$LIMIT" in '' | *[!0-9]*) fail "MACANDREAS_TRANSLATE_LIMIT is a number, not $LIMIT" ;; esac
WORK="$HOME/Library/Caches/MacAndreas/translate/$CODE"
OUT_DIR="$HOME/Library/Application Support/MacAndreas/game-languages"
OUT="$OUT_DIR/$CODE.json"

echo "== Reading the game's text"
[ -d "$GAME" ] || fail "no game folder at $GAME"
GXT="$GAME/text/american.gxt"
if [ ! -f "$GXT" ]; then
  GXT=$(find "$GAME" -maxdepth 2 -ipath '*/text/american.gxt' -type f 2> /dev/null | head -1)
  [ -n "$GXT" ] || fail "the game's text (text/american.gxt) is not in $GAME"
fi
mkdir -p "$WORK" "$OUT_DIR"
said=$(python3 -I scripts/gxt.py strings "$GXT" "$WORK/strings.jsonl" 2>&1) || fail "$(printf '%s\n' "$said" | tail -1)"
echo "$said" >&2

rc=0
python3 -I scripts/translator.py translate "$CODE" "$WORK/strings.jsonl" "$WORK/translations.jsonl" \
  --limit "$LIMIT" || rc=$?
[ "$rc" -eq 0 ] || exit "$rc"

echo "== Making the game's text"
NAME=$(python3 -I scripts/translator.py names "$CODE" | cut -f2)
said=$(python3 -I scripts/gxt.py language "$GXT" "$WORK/translations.jsonl" "$CODE" "$NAME" "$OUT" 2>&1) ||
  fail "$(printf '%s\n' "$said" | tail -1)"
echo "$said"
python3 -I scripts/game-text-fix.py "$OUT" --game "$GAME" --packs dist/packs || true
echo "== Finished: $CODE.json"
