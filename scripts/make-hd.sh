#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
GAME="${1:?usage: scripts/make-hd.sh <SA folder>}"
OUT=dist/hd
TOOL=work/hd/hdart
CACHE=work/hd/cache
mkdir -p work/hd "$OUT"

if [ ! -x "$TOOL" ] || [ tools/hd/hdart.mm -nt "$TOOL" ] || [ tools/hd/bc7enc.cpp -nt "$TOOL" ]; then
  clang++ -std=c++20 -O2 -fobjc-arc -fmodules tools/hd/hdart.mm tools/hd/bc7enc.cpp -o "$TOOL" \
    -framework VideoToolbox -framework CoreMedia -framework CoreVideo -framework Accelerate \
    -framework ImageIO -framework UniformTypeIdentifiers -framework AppKit
fi

find_file() { find "$GAME/$(dirname "$1")" -maxdepth 1 -iname "$(basename "$1")" 2> /dev/null | head -1; }

txd() {
  local rel="$1" max="${2:-2048}" src
  src=$(find_file "$rel")
  [ -n "$src" ] || return 0
  local dst="$OUT/${src#"$GAME"/}"
  if [ ! -f "$dst" ] || [ "$src" -nt "$dst" ] || [ "$TOOL" -nt "$dst" ]; then
    mkdir -p "$(dirname "$dst")"
    "$TOOL" txd "$src" "$dst" --max "$max" --cache "$CACHE" || {
      echo "warning: $rel left as it is" >&2; rm -f "$dst"; }
  fi
}

ART="${MACANDREAS_HD_ART:-1}"
WORLD="${MACANDREAS_HD_WORLD:-0}"

if [ "$ART" = 1 ]; then
  for f in "$GAME"/models/txd/*.txd "$GAME"/models/txd/*.TXD; do
    [ -f "$f" ] && txd "models/txd/$(basename "$f")"
  done
  for f in fronten1.txd fronten2.txd fronten3.txd fronten_pc.txd hud.txd fonts.txd pcbtns.txd; do
    txd "models/$f"
  done
else
  rm -rf "$OUT/models/txd"
  for f in fronten1.txd fronten2.txd fronten3.txd fronten_pc.txd hud.txd fonts.txd pcbtns.txd; do
    find "$OUT/models" -maxdepth 1 -iname "$f" -delete 2> /dev/null || true
  done
fi

img=$(ls -S "$GAME"/models/*.img "$GAME"/models/*.IMG 2> /dev/null | head -1 || true)
if [ -n "$img" ] && [ "$ART" != 1 ] && [ "$WORLD" != 1 ]; then
  rm -f "$OUT/${img#"$GAME"/}" "$OUT/${img#"$GAME"/}.world"
elif [ -n "$img" ]; then
  dst="$OUT/${img#"$GAME"/}"
  world="$WORLD"
  if [ ! -f "$dst" ] || [ "$img" -nt "$dst" ] || [ "$TOOL" -nt "$dst" ] ||
     [ "$(cat "$dst.world" 2> /dev/null)" != "$world" ]; then
    mkdir -p "$(dirname "$dst")"
    if [ "$world" = 1 ]; then
      echo "HD World Textures: the city's textures, made on this Mac (about 45 minutes the first time)"
      "$TOOL" img "$img" "$dst" radar --max 512 --rest-scale 2 --rest-max 512 --cache "$CACHE"
    else
      "$TOOL" img "$img" "$dst" radar --max 512 --cache "$CACHE"
    fi
    echo "$world" > "$dst.world"
  fi
  python3 -I scripts/modpack.py --relayout "$dst"
fi

loads=$(find_file models/txd/LOADSCS.txd)
if [ -n "$loads" ] && { [ ! -f dist/game.icns ] || [ "$TOOL" -nt dist/game.icns ] ||
                        [ "$0" -nt dist/game.icns ]; }; then
  rm -rf work/hd/game.iconset
  "$TOOL" icon "$loads" title_pc_US 134 282 106 106 work/hd/game.iconset --cache "$CACHE" > /dev/null
  iconutil -c icns work/hd/game.iconset -o dist/game.icns
fi
echo "HD artwork in $OUT."
