#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-work/asi/built}"
SRC=work/asi/src
X="$HOME/Library/Caches/MacAndreas/xwin"
LLVM="$(brew --prefix llvm@22 2> /dev/null || brew --prefix llvm)/bin"
LLD="$(brew --prefix lld 2> /dev/null)/bin"
mkdir -p "$SRC" "$OUT" work/asi/fvbuild

fetch() {
  if [ -d "$SRC/$1/.git" ]; then
    git -C "$SRC/$1" fetch -q --depth 1 origin HEAD && git -C "$SRC/$1" reset -q --hard FETCH_HEAD
  else
    git clone -q --depth 1 "$2" "$SRC/$1"
  fi
}
FV_REPO=183475525
fv_url=$(curl -fsSL "https://api.github.com/repositories/$FV_REPO" 2> /dev/null |
         python3 -I -c 'import json,sys; print(json.load(sys.stdin)["clone_url"])' 2> /dev/null || true)
[ -n "$fv_url" ] || [ -d "$SRC/FramerateVigilante/.git" ] || { echo "GitHub didn't answer (offline?)." >&2; exit 1; }
fetch FramerateVigilante "$fv_url"
fetch plugin-sdk https://github.com/DK22Pac/plugin-sdk.git
cp scripts/fv-assembly.hpp "$SRC/plugin-sdk/injector/assembly.hpp"
commit="$(git -C "$SRC/FramerateVigilante" rev-parse --short HEAD)-$(git -C "$SRC/plugin-sdk" rev-parse --short HEAD)"
if [ -f "$OUT/FramerateVigilante.SA.asi" ] && [ "$(cat "$OUT/.fv-commit" 2> /dev/null)" = "$commit" ]; then
  echo "FramerateVigilante $commit: built already."
  exit 0
fi

if [ ! -d "$X/splat/crt/lib/x86" ]; then
  echo "== Downloading Microsoft's C++ runtime and Windows SDK (once, about 0.4 GB)"
  xwin --accept-license --arch x86 --cache-dir "$X/cache" --http-retry 5 splat --output "$X/splat"
fi
S="$X/splat"
V=$(ls -d "$S"/sdk/include/10.* | sort | tail -1)
CFLAGS=(--target=i686-pc-windows-msvc /std:c++latest /O2 /MT /EHsc /Zc:threadSafeInit- /GS- /DNDEBUG /D_NDEBUG /Brepro /DGTASA /DPLUGIN_SGV_10US /DRW /D_DX9_SDK_INSTALLED /D_SILENCE_CXX17_CODECVT_HEADER_DEPRECATION_WARNING
  /D_CRT_SECURE_NO_WARNINGS /D_CRT_NON_CONFORMING_SWPRINTFS /D_LA_SUPPORT '/DGTAGAME_NAME="SA"'
  '/DGTAGAME_ABBR="SA"' '/DGTAGAME_ABBRLOW="sa"' '/DGTAGAME_PROTAGONISTNAME="CJ"' '/DGTAGAME_CITYNAME="SA"'
  -Wno-everything /imsvc "$S/crt/include" /imsvc "$V/ucrt" /imsvc "$V/um" /imsvc "$V/shared"
  "/I$SRC/plugin-sdk" "/I$SRC/plugin-sdk/plugin_sa" "/I$SRC/plugin-sdk/plugin_sa/game_sa" "/I$SRC/plugin-sdk/plugin_sa/game_sa/enums"
  "/I$SRC/plugin-sdk/plugin_sa/game_sa/rw" "/I$SRC/plugin-sdk/shared" "/I$SRC/plugin-sdk/shared/game"
  "/I$SRC/plugin-sdk/shared/dxsdk" "/I$SRC/plugin-sdk/safetyhook" "/FI$PWD/scripts/fv-compat.h")
echo "== Building FramerateVigilante ($commit)"
objs=()
for f in "$SRC/FramerateVigilante/FramerateVigilante/FramerateVigilante.cpp" $(cat scripts/fv-sdk-sources.txt 2> /dev/null); do
  [ -f "$f" ] || f="$SRC/plugin-sdk/$f"
  o="work/asi/fvbuild/$(echo "$f" | tr '/' '_' | sed 's/\.cpp$/.obj/')"
  "$LLVM/clang-cl" "${CFLAGS[@]}" /c "$f" "/Fo$o"
  objs+=("$o")
done
"$LLD/lld-link" /dll /machine:x86 /out:"$OUT/FramerateVigilante.SA.asi" /nologo /incremental:no /Brepro \
  "/libpath:$S/crt/lib/x86" "/libpath:$S/sdk/lib/um/x86" "/libpath:$S/sdk/lib/ucrt/x86" \
  "${objs[@]}" libcmt.lib libvcruntime.lib libucrt.lib kernel32.lib user32.lib
echo "$commit" > "$OUT/.fv-commit"
echo "FramerateVigilante $commit -> $OUT/FramerateVigilante.SA.asi"
