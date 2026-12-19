#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:?usage: scripts/stamp-app.sh <SA.app>}"
C="$APP/Contents"
OUT="$C/Resources/MacAndreas"
[ -f "$C/MacOS/game" ] || { echo "$APP has no game in it." >&2; exit 1; }

KEY_FILE="$HOME/Library/Application Support/MacAndreas/stamp.key"
if [ ! -s "$KEY_FILE" ]; then
  mkdir -p "$(dirname "$KEY_FILE")"
  (umask 077 && openssl rand -hex 32 > "$KEY_FILE.$$")
  mv -n "$KEY_FILE.$$" "$KEY_FILE"
  rm -f "$KEY_FILE.$$"
fi
KEY=$(tr -d ' \n' < "$KEY_FILE")
[ ${#KEY} -ge 32 ] || { echo "$KEY_FILE isn't a key." >&2; exit 1; }

SOURCES=(src manifest patches scripts tools CMakeLists.txt swarc.pin packaging)
mkdir -p "$OUT"
files=()
commit=""
if [ -e .git ] && git rev-parse --git-dir > /dev/null 2>&1; then
  while IFS= read -r -d '' f; do
    [ -f "$f" ] && files+=("$f")
  done < <(git ls-files -co --exclude-standard -z -- "${SOURCES[@]}" | LC_ALL=C sort -zu)
  commit=$(git rev-parse HEAD 2> /dev/null || true)
fi
: > "$OUT/sources.sha256"
if [ -n "${MACANDREAS_STAMP_SOURCES:-}" ] && [ -f "$MACANDREAS_STAMP_SOURCES" ]; then
  cp "$MACANDREAS_STAMP_SOURCES" "$OUT/sources.sha256.new" && mv "$OUT/sources.sha256.new" "$OUT/sources.sha256"
elif [ ${#files[@]} -gt 0 ]; then
  shasum -a 256 "${files[@]}" > "$OUT/sources.sha256"
fi

sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
body="# SA.app as MacAndreas made it (scripts/stamp-app.sh)."$'\n'
body+="format=1"$'\n'
body+="made=$(date -u +%Y-%m-%dT%H:%M:%SZ)"$'\n'
body+="macandreas=${MACANDREAS_VERSION:-}"$'\n'
body+="built_with=${MACANDREAS_BUILD:-}"$'\n'
body+="kit=${MACANDREAS_KIT_SHA:-}"$'\n'
body+="commit=$commit"$'\n'
body+="sources=$(sha "$OUT/sources.sha256")"$'\n'
body+="game=$(sha "$C/MacOS/game")"$'\n'
body+="script=$(sha "$C/MacOS/SA")"$'\n'
sig=$(printf '%s' "$body" | openssl dgst -sha256 -hmac "$KEY" -r | cut -d' ' -f1)
printf '%ssig=%s\n' "$body" "$sig" > "$OUT/build.stamp"
echo "Stamped $APP ($(grep -c . "$OUT/sources.sha256" || true) sources${MACANDREAS_STAMP_SOURCES:+, as the game had them})."
