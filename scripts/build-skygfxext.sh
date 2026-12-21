#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-work/asi/built}"
PIN=$(tr -d ' \n' < packaging/skygfxext.pin)
SRC=work/asi/src
D="$SRC/skygfxext"
W=work/asi/skygfxextbuild
X="$HOME/Library/Caches/MacAndreas/xwin"
LLVM="$(brew --prefix llvm@22 2> /dev/null || brew --prefix llvm)/bin"
LLD="$(brew --prefix lld 2> /dev/null)/bin"
mkdir -p "$SRC" "$OUT" "$W"
STAMP="$PIN-$(shasum -a 256 scripts/build-skygfxext.sh | cut -c1-8)"
if [ -f "$OUT/SkyGfxExtended.asi" ] && [ "$(cat "$OUT/.skygfxext-commit" 2> /dev/null)" = "$STAMP" ]; then
  echo "SkyGfx Extended: built already."
  exit 0
fi

if [ ! -d "$D/.git" ]; then
  git clone -q https://github.com/JuniorDjjr/skygfx.git "$D" ||
    { echo "SkyGfx Extended's source couldn't be downloaded (offline?)." >&2; exit 1; }
fi
git -C "$D" cat-file -e "$PIN^{commit}" 2> /dev/null || git -C "$D" fetch -q origin
git -C "$D" checkout -q --force "$PIN"
git -C "$D" submodule update --init -q
perl -pi -e 's/^(#define WRAPPER\s+)__declspec\(naked\)/${1}__declspec(noinline) __attribute__((weak))/;
  s/^#define EAXJMP\(a\).*$/#define EAXJMP(a) { __asm__ volatile("movl \$" #a ", %eax; jmp *%eax"); }/' \
  "$D/src/MemoryMgr.h"
perl -pi -e 's/\b(cmp\s+)\[(ecx\+[48])\], 0/${1}dword ptr [$2], 0/; s/\b(fstp\s+)\[esp-4\]/${1}dword ptr [esp-4]/;
  s/(\b(?:int|float) )default( = 0\))/${1}def$2/; s/\breturn default;/return def;/;
  s/\breturn std::stoi\(s\);/{ char* e; long v = strtol(s.c_str(), &e, 10); return e == s.c_str() ? def : int(v); }/;
  s/\breturn std::stof\(s\);/{ char* e; float v = strtof(s.c_str(), &e); return e == s.c_str() ? def : v; }/' "$D/src/main.cpp"
perl -ni -e 'print unless /^static float &CWeather__UnderWaterness = /' "$D/src/postfx.cpp"
perl -0pi -e 's/\n(CSprite__RenderBufferedOneXLUSprite_Rotate_Aspect)(\(float x, [^)]*\))\n\{\n\t_asm mov \[currentLight\], esi\n\t_asm mov \[stkp\], ebp\n/\nCSprite__FogSpriteBody$2;\n__declspec(naked) void $1() { __asm { mov dword ptr [currentLight], esi } __asm { lea eax, [esp-4] } __asm { mov dword ptr [stkp], eax } __asm { jmp CSprite__FogSpriteBody } }\nvoid\nCSprite__FogSpriteBody$2\n{\n/' "$D/src/main.cpp"
[ "$(grep -c 'noinline) __attribute__((weak))' "$D/src/MemoryMgr.h")" -ge 1 ] && [ "$(grep -c 'jmp CSprite__FogSpriteBody' "$D/src/main.cpp")" = 1 ] && ! grep -q '_asm mov \[stkp\], ebp' "$D/src/main.cpp" && [ "$(grep -c 'dword ptr \[ecx+' "$D/src/main.cpp")" -ge 2 ] &&
  [ "$(grep -c 'def = 0' "$D/src/main.cpp")" -ge 2 ] && ! grep -q 'std::sto[if](' "$D/src/main.cpp" && ! grep -q '^static float &CWeather__UnderWaterness' "$D/src/postfx.cpp" ||
  { echo "SkyGfx Extended: its source isn't as this build knows it (scripts/build-skygfxext.sh's edits)." >&2; exit 1; }
[ -d "$SRC/plugin-sdk/.git" ] || git clone -q --depth 1 https://github.com/DK22Pac/plugin-sdk.git "$SRC/plugin-sdk"

if [ ! -d "$X/splat/crt/lib/x86" ]; then
  echo "== Downloading Microsoft's C++ runtime and Windows SDK (once, about 0.4 GB)"
  xwin --accept-license --arch x86 --cache-dir "$X/cache" --http-retry 5 splat --output "$X/splat"
fi
S="$X/splat"
V=$(ls -d "$S"/sdk/include/10.* | sort | tail -1)
CFLAGS=(--target=i686-pc-windows-msvc /std:c++17 /O2 /Oy /MT /EHsc /Zc:threadSafeInit- /GS- /DNDEBUG /Brepro
  /clang:-fno-strict-return
  /D_CRT_SECURE_NO_WARNINGS /DWIN32 /D_WINDOWS /D_USRDLL /D_MBCS /DNOASM -Wno-everything
  /imsvc "$S/crt/include" /imsvc "$V/ucrt" /imsvc "$V/um" /imsvc "$V/shared"
  "/I$W/include" "/I$D/external/injector/include" "/I$D/external" "/I$D/resources" "/I$D/shaders" "/I$D/src"
  "/I$SRC/plugin-sdk/plugin_sa/game_sa/rw")
echo "== Building SkyGfx Extended (${PIN:0:7})"
mkdir -p "$W/include"
iconv -f UTF-16 -t UTF-8 "$D/resources/resource.h" | sed '1s/^\xEF\xBB\xBF//' > "$W/include/resource.h"
cp "$W/include/resource.h" "$D/resources/macandreas-resource.h"
iconv -f UTF-16 -t UTF-8 "$D/resources/Resource.rc" | sed -e '1s/^\xEF\xBB\xBF//' -e 's/"resource\.h"/"macandreas-resource.h"/' -e 's|\\\\|/|g' \
  > "$D/resources/macandreas-Resource.rc"
objs=()
for f in "$D"/src/*.cpp; do
  o="$W/$(basename "${f%.cpp}").obj"
  "$LLVM/clang-cl" "${CFLAGS[@]}" /c "$f" "/Fo$o"
  objs+=("$o")
done
"$LLVM/llvm-rc" /nologo /I "$W/include" /I "$D/resources" /I "$V/um" /I "$V/shared" /FO "$W/Resource.res" \
  "$D/resources/macandreas-Resource.rc"
"$LLD/lld-link" /dll /machine:x86 /out:"$OUT/SkyGfxExtended.asi" /nologo /incremental:no /Brepro \
  "/libpath:$S/crt/lib/x86" "/libpath:$S/sdk/lib/um/x86" "/libpath:$S/sdk/lib/ucrt/x86" \
  "${objs[@]}" "$W/Resource.res" libcmt.lib libvcruntime.lib libucrt.lib kernel32.lib user32.lib gdi32.lib \
  advapi32.lib d3d9.lib
inlined=$("$LLVM/llvm-objdump" -d --no-show-raw-insn "$OUT/SkyGfxExtended.asi" | python3 -I -c '
import re, sys
L = sys.stdin.read().splitlines()
bad = 0
for i, l in enumerate(L[1:-1], 1):
    if re.search(r"movl\s+\$0x[0-9a-f]+, %eax(\s|$)", l) and re.search(r"jmpl\s+\*%eax", L[i + 1]):
        p = L[i - 1].strip()
        bad += not (p.endswith(">:") or re.search(r"\b(retl|jmpl?|int3|nop|ud2)\b", p))
print(bad)')
[ "$inlined" = 0 ] || { echo "SkyGfx Extended: $inlined of its jump stubs not on their own: not used." >&2; rm -f "$OUT/SkyGfxExtended.asi"; exit 1; }
echo "$STAMP" > "$OUT/.skygfxext-commit"
echo "SkyGfx Extended ${PIN:0:7} -> $OUT/SkyGfxExtended.asi"
