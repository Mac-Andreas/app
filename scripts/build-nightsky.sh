#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-work/asi/built}"
PIN=$(tr -d ' \n' < packaging/nightsky.pin)
W=work/asi/nightskybuild
mkdir -p "$OUT" "$W"
if [ -n "${MACANDREAS_NIGHTSKY_SRC:-}" ]; then
  SRC="$MACANDREAS_NIGHTSKY_SRC"
  SUM=$(cat "$SRC"/src/*.cpp "$SRC"/src/*.h "$SRC"/src/*.inc "$SRC"/NightSky.ini $(ls "$SRC"/NightSky.txd 2> /dev/null) \
    scripts/build-nightsky.sh | shasum -a 256 | cut -c1-16)
else
  SRC="$W/src-$PIN"
  SUM="$PIN-$(shasum -a 256 scripts/build-nightsky.sh | cut -c1-8)"
fi
if [ -f "$OUT/NightSky.asi" ] && [ "$(cat "$OUT/.nightsky-sum" 2> /dev/null)" = "$SUM" ]; then
  echo "NightSky: built already."
  exit 0
fi
if [ -z "${MACANDREAS_NIGHTSKY_SRC:-}" ] && [ ! -f "$SRC/src/main.cpp" ]; then
  rm -rf "$SRC" && mkdir -p "$SRC"
  curl -fsSL "https://codeload.github.com/xyranaut/NightSky-SA/tar.gz/$PIN" | tar -xz -C "$SRC" --strip-components 1 ||
    { echo "NightSky's source couldn't be downloaded (offline?)." >&2; exit 1; }
fi
X="$HOME/Library/Caches/MacAndreas/xwin/splat"
[ -d "$X/crt/lib/x86" ] || { echo "xwin's C runtime is missing: run scripts/build-fv.sh first" >&2; exit 1; }
V=$(ls -d "$X"/sdk/include/10.* | sort | tail -1)
LLVM="$(brew --prefix llvm@22 2> /dev/null || brew --prefix llvm)/bin"
LLD="$(brew --prefix lld 2> /dev/null)/bin"
objs=()
for f in "$SRC"/src/*.cpp; do
  o="$W/$(basename "${f%.cpp}").obj"
  "$LLVM/clang-cl" --target=i686-pc-windows-msvc /std:c++17 /O2 /MT /EHsc /GS- /DNDEBUG /Brepro -Wno-everything \
    /imsvc "$X/crt/include" /imsvc "$V/ucrt" /imsvc "$V/um" /imsvc "$V/shared" /c "$f" "/Fo$o"
  objs+=("$o")
done
"$LLD/lld-link" /dll /machine:x86 /out:"$OUT/NightSky.asi" /nologo /incremental:no /Brepro \
  "/libpath:$X/crt/lib/x86" "/libpath:$X/sdk/lib/um/x86" "/libpath:$X/sdk/lib/ucrt/x86" \
  "${objs[@]}" libcmt.lib libvcruntime.lib libucrt.lib kernel32.lib
cp "$SRC/NightSky.ini" "$OUT/NightSky.ini"
rm -f "$OUT/NightSky.txd"
[ ! -f "$SRC/NightSky.txd" ] || cp "$SRC/NightSky.txd" "$OUT/NightSky.txd"
echo "$SUM" > "$OUT/.nightsky-sum"
echo "NightSky -> $OUT/NightSky.asi"
