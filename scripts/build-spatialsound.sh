#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
PIN=$(tr -d ' \n' < packaging/spatialsound.pin)
W=work/spatialsound
OUT="$W/out"
mkdir -p "$W"
if [ -n "${MACANDREAS_SPATIALSOUND_SRC:-}" ]; then
  SRC="$MACANDREAS_SPATIALSOUND_SRC"
  SUM=$(cat "$SRC"/CMakeLists.txt "$SRC"/include/*.h "$SRC"/src/* scripts/build-spatialsound.sh | shasum -a 256 | cut -c1-16)
else
  SRC="$W/src-$PIN"
  SUM="$PIN-$(shasum -a 256 scripts/build-spatialsound.sh | cut -c1-8)"
fi
if [ -f "$OUT/lib/libspatialsound.a" ] && [ "$(cat "$OUT/.sum" 2> /dev/null)" = "$SUM" ]; then
  echo "SpatialSound: built already."
  exit 0
fi
if [ -z "${MACANDREAS_SPATIALSOUND_SRC:-}" ] && [ ! -f "$SRC/CMakeLists.txt" ]; then
  rm -rf "$SRC" && mkdir -p "$SRC"
  curl -fsSL "https://codeload.github.com/xyranaut/SpatialSound-SA/tar.gz/$PIN" | tar -xz -C "$SRC" --strip-components 1 ||
    { echo "SpatialSound's source couldn't be downloaded (offline?)." >&2; exit 1; }
fi
rm -rf "$W/build" "$OUT"
cmake -S "$SRC" -B "$W/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DSPATIALSOUND_TESTS=OFF > /dev/null
ninja -C "$W/build" spatialsound > /dev/null
cmake --install "$W/build" --prefix "$OUT" > /dev/null
echo "$SUM" > "$OUT/.sum"
echo "SpatialSound -> $OUT"
