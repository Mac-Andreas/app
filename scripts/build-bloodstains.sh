#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-work/asi/built}"
PIN=$(tr -d ' \n' < packaging/bloodstains.pin)
W=work/asi/bloodbuild
read -r _ _ _ SDK_COMMIT < <(grep -v '^#' packaging/modelextras.pin | grep . | head -1)
SDK="work/asi/me/sdk-${SDK_COMMIT:0:12}"
SUM="$PIN-$(cat scripts/build-bloodstains.sh scripts/bloodstains-patch.py | shasum -a 256 | cut -c1-8)"
mkdir -p "$OUT" "$W"
if [ -f "$OUT/BloodStains.asi" ] && [ "$(cat "$OUT/.blood-sum" 2> /dev/null)" = "$SUM" ]; then
  echo "BloodStains: built already."
  exit 0
fi
[ -f "$SDK.lib" ] || { echo "plugin-sdk's library is missing: run scripts/build-modelextras.sh first" >&2; exit 1; }
[ -s "$W/$PIN.tar.gz" ] || curl -fsSL "https://codeload.github.com/qhmedhazem/BloodStains/tar.gz/$PIN" -o "$W/$PIN.tar.gz" ||
  { rm -f "$W/$PIN.tar.gz"; echo "BloodStains' source couldn't be downloaded (offline?)." >&2; exit 1; }
SRC="$W/src"
rm -rf "${SRC:?}" "$W/obj" && mkdir -p "$SRC" "$W/obj"
tar -xzf "$W/$PIN.tar.gz" -C "$SRC" --strip-components 1
python3 -I scripts/bloodstains-patch.py "$SRC"
X="$HOME/Library/Caches/MacAndreas/xwin/splat"
[ -d "$X/crt/lib/x86" ] || { echo "xwin's C runtime is missing: run scripts/build-fv.sh first" >&2; exit 1; }
V=$(ls -d "$X"/sdk/include/10.* | sort | tail -1)
LLVM="$(brew --prefix llvm@22 2> /dev/null || brew --prefix llvm)/bin"
LLD="$(brew --prefix lld@22 2> /dev/null || brew --prefix lld)/bin"
inc=("/I$SDK")
for d in plugin_sa plugin_sa/game_sa plugin_sa/game_sa/enums plugin_sa/game_sa/rw shared shared/game injector safetyhook; do
  inc+=("/I$SDK/$d")
done
cc() {
  local f=$1 o=$2; shift 2
  "$LLVM/clang-cl" --target=i686-pc-windows-msvc /std:c++latest /O2 /MT /EHsc /GS- /Zc:threadSafeInit- /Brepro /utf-8 \
    /DNDEBUG /DGTASA /DPLUGIN_SGV_10US /DRW /D_CRT_SECURE_NO_WARNINGS /D_CRT_NON_CONFORMING_SWPRINTFS -Wno-everything \
    /imsvc "$X/crt/include" /imsvc "$V/ucrt" /imsvc "$V/um" /imsvc "$V/shared" "/FI$PWD/scripts/juniordjjr-compat.h" \
    "${inc[@]}" "$@" /c "$f" "/Fo$o"
}
cc "$SRC/src/main.cpp" "$W/obj/main.obj"
cc "$SDK/safetyhook/safetyhook.cpp" "$W/obj/safetyhook.obj"
cc "$SDK/safetyhook/Zydis.c" "$W/obj/zydis.obj" /TC /std:c11
"$LLD/lld-link" /dll /machine:x86 "/out:$OUT/BloodStains.asi" /nologo /incremental:no /Brepro /opt:ref /opt:noicf \
  "/libpath:$X/crt/lib/x86" "/libpath:$X/sdk/lib/um/x86" "/libpath:$X/sdk/lib/ucrt/x86" \
  "$W"/obj/*.obj "$SDK.lib" libcmt.lib libvcruntime.lib libucrt.lib libcpmt.lib kernel32.lib user32.lib d3d9.lib
tr -d '\r' < "$SRC/BloodStains.ini" | sed -e 's/^MaskSize=.*/MaskSize=128/' -e 's/^MaxBloodyPeds=.*/MaxBloodyPeds=12/' > "$OUT/BloodStains.ini"
echo "$SUM" > "$OUT/.blood-sum"
echo "BloodStains ${PIN:0:7} -> $OUT/BloodStains.asi"
