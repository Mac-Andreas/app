#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
CACHE="${1:-$HOME/Library/Caches/MacAndreas/packs}"
[ $# -gt 0 ] && shift
mkdir -p "$CACHE" && CACHE=$(cd "$CACHE" && pwd)
W=work/asi/jd
X="$HOME/Library/Caches/MacAndreas/xwin/splat"
LLVM="$(brew --prefix llvm@22 2> /dev/null || brew --prefix llvm)/bin"
LLD="$(brew --prefix lld 2> /dev/null)/bin"
JOBS="${JOBS:-4}"
mkdir -p "$CACHE" "$W/src" "$W/sdk" "$W/obj"
[ -d "$X/crt/lib/x86" ] || { echo "xwin's C runtime is missing: run scripts/build-fv.sh first" >&2; exit 1; }
V=$(ls -d "$X"/sdk/include/10.* | sort | tail -1)

fetch_at() {
  local d="$1"
  if [ "$(git -C "$d" rev-parse HEAD 2> /dev/null)" != "$3" ]; then
    rm -rf "$d" && mkdir -p "$d"
    git -C "$d" init -q
    git -C "$d" fetch -q --depth 1 "https://github.com/$2.git" "$3"
    git -C "$d" checkout -q FETCH_HEAD
  fi
  git -C "$d" reset -q --hard && git -C "$d" clean -q -fdx
}

KIT=$(cat scripts/build-juniordjjr.sh scripts/fv-assembly.hpp scripts/juniordjjr-compat.h \
        scripts/juniordjjr-compat.py packaging/MixSets.ini packaging/RealTrafficFix.ini 2> /dev/null | shasum | cut -c1-12)

compile() {
  local flags="$1" list="$2"
  [ -s "$list" ] || return 0
  xargs -P "$JOBS" -L 1 bash -c 'out=$("$0" @"$1" /c "$2" "/Fo$3" 2>&1) || { echo "$out" >&2; echo "FAILED: $2" >&2; exit 255; }' \
    "$LLVM/clang-cl" "$flags" < "$list"
}

sdk_src() {
  fetch_at "$W/sdk/${1:0:12}" DK22Pac/plugin-sdk "$1"
  cp scripts/fv-assembly.hpp "$W/sdk/${1:0:12}/injector/assembly.hpp"
}

sdk_lib() {
  local c="$1" s="$W/sdk/${1:0:12}" lib="$W/sdk/${1:0:12}.lib" list f o
  local kit
  kit=$( { cat scripts/fv-assembly.hpp scripts/juniordjjr-compat.h; declare -f flags_for sdk_std; } | shasum | cut -c1-12)
  if [ -f "$lib" ] && [ "$(cat "$lib.kit" 2> /dev/null)" = "$kit" ]; then echo "$lib"; return 0; fi
  sdk_src "$c" >&2
  flags_for "$s" "$(sdk_std "$s" c++17)" > "$W/sdk/${1:0:12}.flags"
  list="$W/sdk/${1:0:12}.list"; : > "$list"
  rm -rf "$W/obj/sdk-${1:0:12}" && mkdir -p "$W/obj/sdk-${1:0:12}"
  while IFS= read -r f; do
    o="$W/obj/sdk-${1:0:12}/$(echo "${f#"$s"/}" | tr '/' '_' | sed 's/\.cpp$/.obj/')"
    printf '%s %s\n' "$f" "$o" >> "$list"
  done < <(find "$s/plugin_sa" "$s/shared" -name '*.cpp' | sort)
  echo "== plugin-sdk ${1:0:7}: $(wc -l < "$list" | tr -d ' ') files…" >&2
  compile "$W/sdk/${1:0:12}.flags" "$list"
  rm -f "$lib"
  "$LLVM/llvm-lib" /nologo "/out:$lib" "$W/obj/sdk-${1:0:12}"/*.obj
  echo "$kit" > "$lib.kit"
  echo "$lib"
}

sdk_std() {
  if grep -q '\bconcept\b' "$1/injector/injector.hpp" 2> /dev/null; then echo c++latest; else echo "$2"; fi
}

flags_for() {
  local s="$1" d
  printf '%s\n' --target=i686-pc-windows-msvc "/std:$2" /Brepro /O2 /MT /EHsc /Zc:threadSafeInit- /GS- /DNDEBUG /D_NDEBUG \
    /DGTASA /DPLUGIN_SGV_10US /DRW /D_CRT_SECURE_NO_WARNINGS /D_CRT_NON_CONFORMING_SWPRINTFS /D_LA_SUPPORT \
    /D_USING_V110_SDK71_ '"/DGTAGAME_NAME=\"SA\""' '"/DGTAGAME_ABBR=\"SA\""' '"/DGTAGAME_ABBRLOW=\"sa\""' \
    '"/DGTAGAME_PROTAGONISTNAME=\"CJ\""' '"/DGTAGAME_CITYNAME=\"SA\""' -Wno-everything \
    "/imsvc $X/crt/include" "/imsvc $V/ucrt" "/imsvc $V/um" "/imsvc $V/shared" "/FI$PWD/scripts/juniordjjr-compat.h"
  for d in "" plugin_sa plugin_sa/game_sa plugin_sa/game_sa/enums plugin_sa/game_sa/rw shared shared/game shared/dxsdk safetyhook; do
    [ -d "$s/$d" ] && printf '%s\n' "/I$PWD/$s${d:+/$d}"
  done
  return 0
}

build() {
  local pack="$1" repo="$2" commit="$3" ver="$4" sdk="$5" plugin="$6"
  local name="juniordjjr-$pack-$ver-${commit:0:7}" src="$W/src/$pack" lib proj dir list f o std objs SDK
  if [ -f "$CACHE/$name.zip" ] && [ "$(cat "$W/$pack.kit" 2> /dev/null)" = "$KIT $sdk" ]; then
    echo "$pack $ver (${commit:0:7}): built already."
    return 0
  fi
  SDK="$W/sdk/${sdk:0:12}"
  [ -f "$SDK/LICENSE" ] && [ "$(git -C "$SDK" rev-parse HEAD 2> /dev/null)" = "$sdk" ] || sdk_src "$sdk"
  fetch_at "$src" "$repo" "$commit"
  { grep -rlE '^[[:space:]]*#[[:space:]]*include[[:space:]]*["<][^">]*\\' "$src" --include='*.cpp' --include='*.h' --include='*.hpp' ||
      true; } | while IFS= read -r f; do
      LC_ALL=C sed -E -i '' '/^[[:space:]]*#[[:space:]]*include/ s#\\#/#g' "$f"
    done
  find "$src" \( -name '*.cpp' -o -name '*.h' -o -name '*.hpp' \) -print0 |
    while IFS= read -r -d '' f; do
      case "$(head -c 2 "$f" | xxd -p)" in
        fffe | feff) iconv -f UTF-16 -t UTF-8 "$f" > "$f.utf8" && mv "$f.utf8" "$f" ;;
      esac
    done
  python3 -I scripts/juniordjjr-compat.py "$pack" "$src"
  proj=$(find "$src" -name '*.vcxproj' | head -1)
  dir=$(dirname "$proj")
  std=c++17
  grep -q 'stdcpplatest' "$proj" && std=c++latest
  grep -q 'stdcpp20' "$proj" && std=c++20
  std=$(sdk_std "$SDK" "$std")
  { flags_for "$SDK" "$std"; printf '%s\n' "/I$PWD/$dir"; } > "$W/$pack.flags"
  list="$W/$pack.list"; : > "$list"
  rm -rf "$W/obj/$pack" && mkdir -p "$W/obj/$pack"
  objs=()
  while IFS= read -r f; do
    f="$dir/$(echo "$f" | tr '\\' '/')"
    o="$W/obj/$pack/$(basename "${f%.cpp}").obj"
    printf '%s %s\n' "$f" "$o" >> "$list"
    objs+=("$o")
  done < <(sed -n 's/.*<ClCompile Include="\([^"]*\.cpp\)".*/\1/p' "$proj")
  echo "== $pack $ver (${commit:0:7}, plugin-sdk ${sdk:0:7}): ${#objs[@]} files…"
  compile "$W/$pack.flags" "$list"
  lib=$(sdk_lib "$sdk")
  mkdir -p "$W/out/$pack"
  "$LLD/lld-link" /dll /machine:x86 "/out:$W/out/$pack/$plugin" /nologo /incremental:no /Brepro \
    "/libpath:$X/crt/lib/x86" "/libpath:$X/sdk/lib/um/x86" "/libpath:$X/sdk/lib/ucrt/x86" \
    "${objs[@]}" "$lib" libcmt.lib libvcruntime.lib libucrt.lib kernel32.lib user32.lib
  rm -rf "$W/zip/$pack" && mkdir -p "$W/zip/$pack"
  cp "$W/out/$pack/$plugin" "$W/zip/$pack/"
  cp "$src/LICENSE" "$W/zip/$pack/LICENSE.txt"
  cp "$SDK/LICENSE" "$W/zip/$pack/plugin-sdk LICENSE.txt"
  f=$(find "$src" -path '*IniReader/LICENSE.txt' | head -1)
  [ -z "$f" ] || cp "$f" "$W/zip/$pack/IniReader LICENSE.txt"
  [ "$pack" = mixsets ] && cp packaging/MixSets.ini "$W/zip/$pack/MixSets.ini"
  [ "$pack" = realtraffic ] && cp packaging/RealTrafficFix.ini "$W/zip/$pack/RealTrafficFix.ini"
  {
    echo "$plugin: built by MacAndreas (scripts/build-juniordjjr.sh) for translation with the game."
    echo "Source: https://github.com/$repo at $commit (version $ver)"
    echo "plugin-sdk: https://github.com/DK22Pac/plugin-sdk at $sdk"
    echo "Kit: $KIT"
  } > "$W/zip/$pack/SOURCE.txt"
  rm -f "$CACHE/.$name.zip"
  (cd "$W/zip/$pack" && zip -q -X -r "$CACHE/.$name.zip" .)
  rm -f "$CACHE/juniordjjr-$pack-"*.zip
  mv "$CACHE/.$name.zip" "$CACHE/$name.zip"
  echo "$KIT $sdk" > "$W/$pack.kit"
  echo "$pack $ver -> $CACHE/$name.zip ($(stat -f %z "$W/out/$pack/$plugin") bytes)"
}

PACKS=("$@")
while IFS=$'\t' read -r pack repo commit ver sdk plugin shipped; do
  case "$pack" in '' | '#'*) continue ;; esac
  if [ ${#PACKS[@]} -gt 0 ]; then
    want=no
    for p in "${PACKS[@]}"; do [ "$p" = "$pack" ] && want=yes; done
    [ "$want" = yes ] || continue
  else
    [ "$shipped" = yes ] || continue
  fi
  build "$pack" "$repo" "$commit" "$ver" "$sdk" "$plugin" < /dev/null
done < packaging/juniordjjr.pin
