#!/usr/bin/env bash
set -uo pipefail
app="${1:?usage: scripts/keep-build.sh <SA.app> [clone|move]}"
mode="${2:-clone}"
stamp="$app/Contents/Resources/MacAndreas/build.stamp"
[ -f "$stamp" ] || exit 0
made=$(sed -n 's/^made=//p' "$stamp" | tr -d ':-')
[ -n "$made" ] || exit 0
keep="$HOME/Library/Application Support/MacAndreas/Builds"
mkdir -p "$keep"
dst="$keep/SA-$made.app"
if [ ! -e "$dst" ]; then
  if [ "$mode" = move ]; then
    mv "$app" "$dst"
  else
    rm -rf "$dst.part"
    if cp -c -R "$app" "$dst.part" 2> /dev/null; then mv "$dst.part" "$dst"; else rm -rf "$dst.part"; fi
  fi
  [ -e "$dst" ] && echo "Kept the game built $(sed -n 's/^made=//p' "$dst/Contents/Resources/MacAndreas/build.stamp") to play."
fi
ls -d "$keep"/SA-*.app 2> /dev/null | sort -r | tail -n +3 | while IFS= read -r old; do
  pgrep -f "$old/Contents/MacOS" > /dev/null 2>&1 && continue
  rm -rf "$old"
done
exit 0
