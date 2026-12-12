#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
CACHE="${1:-$HOME/Library/Caches/MacAndreas/packs}"
mkdir -p "$CACHE" && CACHE=$(cd "$CACHE" && pwd)
W=work/asi/me
X="$HOME/Library/Caches/MacAndreas/xwin/splat"
LLVM="$(brew --prefix llvm@22 2> /dev/null || brew --prefix llvm)/bin"
LLD="$(brew --prefix lld 2> /dev/null)/bin"
JOBS="${JOBS:-4}"
mkdir -p "$W"
[ -d "$X/crt/lib/x86" ] || { echo "xwin's C runtime is missing: run scripts/build-fv.sh first" >&2; exit 1; }
V=$(ls -d "$X"/sdk/include/10.* | sort | tail -1)

read -r REPO COMMIT VER SDK_COMMIT < <(grep -v '^#' packaging/modelextras.pin | grep . | head -1)
KIT=$(cat scripts/build-modelextras.sh scripts/fv-assembly.hpp scripts/juniordjjr-compat.h | shasum | cut -c1-12)
if [ -n "${MACANDREAS_MODELEXTRAS_SRC:-}" ]; then
  SRC="$MACANDREAS_MODELEXTRAS_SRC"
  COMMIT=$( { find "$SRC/src" "$SRC/include" -type f -print0 | xargs -0 cat; echo "$KIT"; } | shasum | cut -c1-40)
fi
NAME="modelextras-$VER-${COMMIT:0:7}"
if [ -f "$CACHE/$NAME.zip" ] && [ "$(cat "$W/kit" 2> /dev/null)" = "$KIT $SDK_COMMIT" ]; then
  echo "ModelExtras $VER (${COMMIT:0:7}): built already."
  exit 0
fi

if [ -z "${MACANDREAS_MODELEXTRAS_SRC:-}" ]; then
  SRC="$W/src-${COMMIT:0:12}"
  if [ ! -f "$SRC/.fetched" ]; then
    rm -rf "${SRC:?}" && mkdir -p "$SRC"
    curl -fsSL "https://codeload.github.com/$REPO/tar.gz/$COMMIT" | tar -xz -C "$SRC" --strip-components 1 ||
      { echo "ModelExtras's source couldn't be downloaded (offline?)." >&2; exit 1; }
    : > "$SRC/.fetched"
  fi
fi
B="$W/build"
rm -rf "$B" && mkdir -p "$B" && cp -R "$SRC/src" "$SRC/include" "$SRC/resource" "$SRC/LICENSE" "$B/"
python3 -I - "$B/src/gui/studio.cpp" <<'EOF'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
old = 'void Studio::Init() {\n'
new = ('void Studio::Init() {\n'
       '    return;  // MacAndreas (scripts/build-modelextras.sh): Studio, its editor, never starts\n')
if s.count(old) != 1:
    sys.exit(f'build-modelextras: {p}: "{old.strip()}" found {s.count(old)} times, not once')
open(p, 'w', encoding='utf-8').write(s.replace(old, new))
EOF

SDK="$W/sdk-${SDK_COMMIT:0:12}"
if [ "$(git -C "$SDK" rev-parse HEAD 2> /dev/null)" != "$SDK_COMMIT" ]; then
  rm -rf "$SDK" && mkdir -p "$SDK"
  git -C "$SDK" init -q
  git -C "$SDK" fetch -q --depth 1 https://github.com/DK22Pac/plugin-sdk.git "$SDK_COMMIT"
  git -C "$SDK" checkout -q FETCH_HEAD
fi
git -C "$SDK" reset -q --hard && git -C "$SDK" clean -q -fdx
cp scripts/fv-assembly.hpp "$SDK/injector/assembly.hpp"

common() {
  printf '%s\n' --target=i686-pc-windows-msvc /std:c++latest /Brepro /O2 /MT /EHsc /Zc:threadSafeInit- /GS- /utf-8 \
    /DNDEBUG /DGTASA /DPLUGIN_SGV_10US /DRW /D_CRT_SECURE_NO_WARNINGS /D_CRT_NON_CONFORMING_SWPRINTFS \
    /D_SILENCE_CXX17_CODECVT_HEADER_DEPRECATION_WARNING -Wno-everything \
    "/imsvc $X/crt/include" "/imsvc $V/ucrt" "/imsvc $V/um" "/imsvc $V/shared" "/FI$PWD/scripts/juniordjjr-compat.h"
  local d
  for d in "" plugin_sa plugin_sa/game_sa plugin_sa/game_sa/enums plugin_sa/game_sa/meta plugin_sa/game_sa/rw \
           shared shared/game injector safetyhook; do
    [ -d "$SDK/$d" ] && printf '%s\n' "/I$PWD/$SDK${d:+/$d}"
  done
  return 0
}
{ common; printf '%s\n' /D_DX9_SDK_INSTALLED "/I$PWD/$SDK/shared/dxsdk"; } > "$W/sdk.flags"
{ common
  printf '%s\n' /DMODELEXTRAS_DEV /DNOMINMAX /DWIN32_LEAN_AND_MEAN /D_USE_MATH_DEFINES \
    /DIMGUI_DISABLE_DEBUG_TOOLS /DIMGUI_DISABLE_DEMO_WINDOWS /DIMGUI_DISABLE_DEFAULT_SHELL_FUNCTIONS \
    /DIMGUI_DISABLE_DEFAULT_FONT_BITMAP /DIMGUI_USE_BGRA_PACKED_COLOR /DIMGUI_IMPL_WIN32_DISABLE_GAMEPAD \
    /DIMGUI_DISABLE_WIN32_DEFAULT_IME_FUNCTIONS /DIMGUI_DISABLE_OBSOLETE_FUNCTIONS /DIMGUI_DISABLE_OBSOLETE_KEYIO \
    /DIMGUI_DEFINE_MATH_OPERATORS \
    "/I$PWD/$B" "/I$PWD/$B/include" "/I$PWD/$B/include/imgui" "/I$PWD/$B/src" "/I$PWD/$B/src/features" \
    "/FI$PWD/$B/src/pch.h"; } > "$W/me.flags"

compile() {
  local flags="$1" list="$2" keep="$3"
  [ -s "$list" ] || return 0
  rm -f "$flags.failed"
  xargs -P "$JOBS" -L 1 bash -c 'out=$("$0" @"$1" /c "$3" "/Fo$4" 2>&1) || { echo "$out" >&2; echo "FAILED: $3" >&2;
      if [ "$2" = yes ]; then echo "$3" >> "$1.failed"; exit 0; fi; exit 255; }' \
    "$LLVM/clang-cl" "$flags" "$keep" < "$list"
}

LIB="$W/sdk-${SDK_COMMIT:0:12}.lib"
if [ ! -f "$LIB" ] || [ "$(cat "$LIB.kit" 2> /dev/null)" != "$KIT" ]; then
  rm -rf "$W/obj-sdk" && mkdir -p "$W/obj-sdk"
  : > "$W/sdk.list"
  while IFS= read -r f; do
    printf '%s %s\n' "$f" "$W/obj-sdk/$(echo "${f#"$SDK"/}" | tr '/' '_' | sed 's/\.cpp$/.obj/')" >> "$W/sdk.list"
  done < <(find "$SDK/plugin_sa" "$SDK/shared" -name '*.cpp' | LC_ALL=C sort)
  echo "== plugin-sdk ${SDK_COMMIT:0:7}: $(wc -l < "$W/sdk.list" | tr -d ' ') files"
  compile "$W/sdk.flags" "$W/sdk.list" yes
  [ ! -s "$W/sdk.flags.failed" ] || echo "plugin-sdk: $(wc -l < "$W/sdk.flags.failed" | tr -d ' ') files left out (above)"
  rm -f "$LIB"
  "$LLVM/llvm-lib" /nologo "/out:$LIB" "$W/obj-sdk"/*.obj
  echo "$KIT" > "$LIB.kit"
fi

rm -rf "$W/obj" && mkdir -p "$W/obj"
: > "$W/me.list"
objs=()
while IFS= read -r f; do
  o="$W/obj/$(echo "${f#"$B"/src/}" | tr '/' '_' | sed 's/\.cpp$/.obj/')"
  printf '%s %s\n' "$f" "$o" >> "$W/me.list"
  objs+=("$o")
done < <(find "$B/src" -name '*.cpp' | LC_ALL=C sort)
echo "== ModelExtras $VER (${COMMIT:0:7}, plugin-sdk ${SDK_COMMIT:0:7}): ${#objs[@]} files"
compile "$W/me.flags" "$W/me.list" no
mkdir -p "$W/out"
if ! "$LLD/lld-link" /dll /machine:x86 "/out:$W/out/ModelExtras.asi" /nologo /incremental:no /Brepro \
     "/libpath:$X/crt/lib/x86" "/libpath:$X/sdk/lib/um/x86" "/libpath:$X/sdk/lib/ucrt/x86" \
     "${objs[@]}" "$LIB" libcmt.lib libvcruntime.lib libucrt.lib kernel32.lib user32.lib gdi32.lib d3d9.lib dwmapi.lib; then
  [ ! -s "$W/sdk.flags.failed" ] || { echo "(plugin-sdk's files left out:"; cat "$W/sdk.flags.failed"; echo ")"; } >&2
  exit 1
fi

Z="$W/zip"
rm -rf "$Z" && mkdir -p "$Z"
cp "$W/out/ModelExtras.asi" "$Z/"
cp "$B/resource/dist/ModelExtras.ini" "$Z/"
cp -R "$B/resource/dist/ModelExtras" "$Z/"
cp "$B/LICENSE" "$Z/LICENSE.txt"
cp "$SDK/LICENSE" "$Z/plugin-sdk LICENSE.txt"
cp "$B/include/imgui/LICENSE.txt" "$Z/Dear ImGui LICENSE.txt"
{
  echo "ModelExtras's parts with their own licences (their notices as in their headers):"
  echo
  echo "== nlohmann/json (include/nlohmann/json.hpp)"; sed -n '1,8p' "$B/include/nlohmann/json.hpp"
  echo; echo "== AixLog (include/AixLog/AixLog.hpp)"; sed -n '1,25p' "$B/include/AixLog/AixLog.hpp"
  echo; echo "== CIniReader (include/ini/ini_parser.hpp)"; sed -n '1,25p' "$B/include/ini/ini_parser.hpp"
} > "$Z/Other licences.txt"
{
  echo "ModelExtras.asi: built by MacAndreas (scripts/build-modelextras.sh) for translation with the game."
  echo "Source: https://github.com/$REPO at $COMMIT (version $VER)"
  echo "plugin-sdk: https://github.com/DK22Pac/plugin-sdk at $SDK_COMMIT"
  echo "Changed in the build's copy: Studio (its editor) never starts."
  echo "Kit: $KIT"
} > "$Z/SOURCE.txt"
rm -f "$CACHE/.$NAME.zip"
(cd "$Z" && zip -q -X -r "$CACHE/.$NAME.zip" .)
rm -f "$CACHE"/modelextras-*.zip
mv "$CACHE/.$NAME.zip" "$CACHE/$NAME.zip"
echo "$KIT $SDK_COMMIT" > "$W/kit"
echo "ModelExtras $VER -> $CACHE/$NAME.zip ($(stat -f %z "$W/out/ModelExtras.asi") bytes)"
