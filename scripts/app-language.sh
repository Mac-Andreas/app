#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "error: $*"; exit 1; }
trap 'echo "error: app-language.sh stopped at line $LINENO"' ERR

[ $# -eq 1 ] || fail "usage: scripts/app-language.sh <code>"
CODE="$1"
case "$CODE" in
  '' | *[!A-Za-z0-9-]* | -*) fail "not a language code: $CODE" ;;
esac
LIMIT="${MACANDREAS_TRANSLATE_LIMIT:-0}"
case "$LIMIT" in '' | *[!0-9]*) fail "MACANDREAS_TRANSLATE_LIMIT is a number, not $LIMIT" ;; esac
WORK="$HOME/Library/Caches/MacAndreas/translate/app-$CODE"
OUT_DIR="$HOME/Library/Application Support/MacAndreas/languages"
OUT="$OUT_DIR/$CODE.json"

echo "== Reading MacAndreas's text"
mkdir -p "$WORK" "$OUT_DIR"
STRINGS=languages/_strings.json SAME=languages/_same.json
if [ ! -f "$STRINGS" ]; then
  [ -f app/launcher.mm ] || fail "MacAndreas's word list (languages/_strings.json) is missing"
  python3 -I scripts/launcher-strings.py > "$WORK/_strings.json" || fail "scripts/launcher-strings.py failed"
  STRINGS="$WORK/_strings.json"
fi
if [ ! -f "$SAME" ]; then
  python3 -I scripts/launcher-strings.py --same > "$WORK/_same.json" || fail "scripts/launcher-strings.py --same failed"
  SAME="$WORK/_same.json"
fi
said=$(python3 -I scripts/translator.py app-input "$STRINGS" "$SAME" "$WORK/strings.jsonl" 2>&1) ||
  fail "$(printf '%s\n' "$said" | tail -1)"
echo "$said" >&2

rc=0
python3 -I scripts/translator.py translate "$CODE" "$WORK/strings.jsonl" "$WORK/translations.jsonl" \
  --limit "$LIMIT" || rc=$?
[ "$rc" -eq 0 ] || exit "$rc"

echo "== Making MacAndreas's text"
NAME=$(python3 -I scripts/translator.py names "$CODE" | cut -f2)
said=$(python3 -I scripts/translator.py app-output "$STRINGS" "$SAME" "$WORK/translations.jsonl" \
  "$CODE" "$NAME" "$OUT" 2>&1) || fail "$(printf '%s\n' "$said" | tail -1)"
echo "$said"
echo "== Finished: $CODE.json"
