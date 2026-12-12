#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-work/asi/built}"
PIN=""
[ ! -f packaging/birds3d.pin ] || PIN=$(tr -d ' \n' < packaging/birds3d.pin)
W=work/asi/birds3dbuild
mkdir -p "$OUT" "$W"
if [ -n "${MACANDREAS_BIRDS3D_SRC:-}" ]; then
  SRC="$MACANDREAS_BIRDS3D_SRC"
  SUM=$(cat "$SRC"/src/*.cpp "$SRC"/3DBirds.ini scripts/build-birds3d.sh | shasum -a 256 | cut -c1-16)
else
  SRC="$W/src-$PIN"
  SUM="$PIN-$(shasum -a 256 scripts/build-birds3d.sh | cut -c1-8)"
fi
if [ -f "$OUT/3DBirds.asi" ] && [ "$(cat "$OUT/.birds3d-sum" 2> /dev/null)" = "$SUM" ]; then
  echo "3D Birds: built already."
  exit 0
fi
if [ -z "${MACANDREAS_BIRDS3D_SRC:-}" ] && [ ! -f "$SRC/src/main.cpp" ]; then
  rm -rf "${SRC:?}" && mkdir -p "$SRC"
  curl -fsSL "https://codeload.github.com/xyranaut/3DBirds-SA/tar.gz/$PIN" | tar -xz -C "$SRC" --strip-components 1 ||
    { echo "3D Birds's source couldn't be downloaded (offline?)." >&2; exit 1; }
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
"$LLD/lld-link" /dll /machine:x86 /out:"$OUT/3DBirds.asi" /nologo /incremental:no /Brepro \
  "/libpath:$X/crt/lib/x86" "/libpath:$X/sdk/lib/um/x86" "/libpath:$X/sdk/lib/ucrt/x86" \
  "${objs[@]}" libcmt.lib libvcruntime.lib libucrt.lib kernel32.lib user32.lib
cp "$SRC/3DBirds.ini" "$OUT/3DBirds.ini"
echo "$SUM" > "$OUT/.birds3d-sum"
echo "3D Birds -> $OUT/3DBirds.asi"
