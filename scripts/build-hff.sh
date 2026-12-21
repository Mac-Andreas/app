#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-work/asi/built}"
PIN=$(tr -d ' \n' < packaging/highfpsfixes.pin)
W=work/asi/hffbuild
SUM="$PIN-$(cat scripts/build-hff.sh scripts/hff-patch.py scripts/hff-gateways.cpp | shasum -a 256 | cut -c1-8)"
mkdir -p "$OUT" "$W"
cp packaging/HighFpsFixes.ini "$OUT/HighFpsFixes.ini"
if [ -f "$OUT/HighFpsFixes.asi" ] && [ "$(cat "$OUT/.hff-sum" 2> /dev/null)" = "$SUM" ]; then
  echo "High FPS Fixes: built already."
  exit 0
fi
[ -s "$W/$PIN.tar.gz" ] || curl -fsSL "https://codeload.github.com/sonochiwa/sa-high-fps-fixes/tar.gz/$PIN" -o "$W/$PIN.tar.gz" ||
  { rm -f "$W/$PIN.tar.gz"; echo "High FPS Fixes' source couldn't be downloaded (offline?)." >&2; exit 1; }
SRC="$W/src"
rm -rf "${SRC:?}" "$W/obj" && mkdir -p "$SRC" "$W/obj"
tar -xzf "$W/$PIN.tar.gz" -C "$SRC" --strip-components 1
python3 -I scripts/hff-patch.py "$SRC"
X="$HOME/Library/Caches/MacAndreas/xwin/splat"
[ -d "$X/crt/lib/x86" ] || { echo "xwin's C runtime is missing: run scripts/build-fv.sh first" >&2; exit 1; }
V=$(ls -d "$X"/sdk/include/10.* | sort | tail -1)
LLVM="$(brew --prefix llvm@22 2> /dev/null || brew --prefix llvm)/bin"
LLD="$(brew --prefix lld@22 2> /dev/null || brew --prefix lld)/bin"
export LLVM X V SRC W
compile() {
  f=$1 o="$W/obj/$(echo "${f#"$SRC"/}" | tr '/' '_').obj"
  "$LLVM/clang-cl" --target=i686-pc-windows-msvc /std:c++17 /O2 /Oi /Gy /MT /EHsc /GS- /Zc:threadSafeInit- /Brepro \
    /DWIN32 /DUNICODE /D_UNICODE /DNDEBUG /D_WINDOWS /D_USRDLL /D_CRT_SECURE_NO_WARNINGS /DWIN32_LEAN_AND_MEAN /DNOMINMAX -Wno-everything \
    /imsvc "$X/crt/include" /imsvc "$V/ucrt" /imsvc "$V/um" /imsvc "$V/shared" "/I$SRC/src" "/I$SRC/vendor/minhook/include" \
    /c "$f" "/Fo$o"
}
export -f compile
{ find "$SRC/src" -name '*.cpp'; echo scripts/hff-gateways.cpp; } | xargs -P 4 -I{} bash -c 'compile "$1"' _ {}
"$LLD/lld-link" /dll /machine:x86 /out:"$OUT/HighFpsFixes.asi" /nologo /incremental:no /Brepro /opt:ref /opt:noicf \
  "/libpath:$X/crt/lib/x86" "/libpath:$X/sdk/lib/um/x86" "/libpath:$X/sdk/lib/ucrt/x86" \
  "$W"/obj/*.obj libcmt.lib libvcruntime.lib libucrt.lib libcpmt.lib kernel32.lib user32.lib
echo "$SUM" > "$OUT/.hff-sum"
echo "High FPS Fixes ${PIN:0:7} -> $OUT/HighFpsFixes.asi"
