#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ARCHIVE="${1:?usage: scripts/build-birds.sh <archive> [OUT_DIR]}"
OUT="${2:-work/asi/built}"
SUM=$(shasum -a 256 "$ARCHIVE" scripts/build-birds.sh | shasum -a 256 | cut -c1-16)
if [ -f "$OUT/TheBirdsUpdate.asi" ] && [ "$(cat "$OUT/.birds-sum" 2> /dev/null)" = "$SUM" ]; then
  echo "The Birds Update: built already."
  exit 0
fi
W=work/asi/birdsbuild
rm -rf "$W" && mkdir -p "$W/x" "$OUT"
7zz x -y -o"$W/x" "$ARCHIVE" > /dev/null
SRC=$(find "$W/x" -type f -name dllmain.cpp -path '*source*' | head -1)
SRC=$(dirname "$SRC")
python3 -I - "$SRC/Commands.cpp" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p, encoding='latin1').read()
head = 'void __declspec(naked) Command_0876()\n{'
i = s.index(head)
body_start = s.index('\t{', s.index('__asm mov thread, ecx', i))
body_end = s.index('\tASM_EPILOG();', body_start)
body = s[body_start:body_end]
new = ('static void __cdecl Command_0876_Body(CRunningScript* thread)\n{\n' + body + '}\n\n'
       '// The script interpreter jumps here with the script in ebp; back at 004719F9.\n'
       'void __declspec(naked) Command_0876()\n{\n'
       '\t__asm {\n\t\tmov ecx, ebp\n\t\tmov ebp, [esp+8]\n\t\tpush ecx\n'
       '\t\tcall Command_0876_Body\n\t\tadd esp, 4\n\t\tmov eax, 0x4719F9\n\t\tjmp eax\n\t}\n}\n')
end = s.index('}', s.index('jmp eax', body_end)) + 1
s = s[:i] + new + s[end:]
open(p, 'w', encoding='latin1').write(s)
PY
X="$HOME/Library/Caches/MacAndreas/xwin/splat"
[ -d "$X/crt/lib/x86" ] || { echo "xwin's C runtime is missing: run scripts/build-fv.sh first" >&2; exit 1; }
V=$(ls -d "$X"/sdk/include/10.* | sort | tail -1)
LLVM="$(brew --prefix llvm@22 2> /dev/null || brew --prefix llvm)/bin"
LLD="$(brew --prefix lld 2> /dev/null)/bin"
incs=()
while IFS= read -r d; do incs+=("/I$d"); done < <(find "$SRC" -type d -not -path '*Old CBirds*')
objs=()
while IFS= read -r f; do
  o="$W/$(basename "${f%.cpp}").obj"
  "$LLVM/clang-cl" --target=i686-pc-windows-msvc /std:c++17 /O2 /MT /EHsc /Zc:threadSafeInit- /GS- /DNDEBUG /Brepro \
    /D_CRT_SECURE_NO_WARNINGS -Wno-everything /imsvc "$X/crt/include" /imsvc "$V/ucrt" /imsvc "$V/um" \
    /imsvc "$V/shared" "${incs[@]}" /c "$f" "/Fo$o"
  objs+=("$o")
done < <(find "$SRC" -name '*.cpp' -not -path '*Old CBirds*')
"$LLD/lld-link" /dll /machine:x86 /out:"$OUT/TheBirdsUpdate.asi" /nologo /incremental:no /Brepro \
  "/libpath:$X/crt/lib/x86" "/libpath:$X/sdk/lib/um/x86" "/libpath:$X/sdk/lib/ucrt/x86" \
  "${objs[@]}" libcmt.lib libvcruntime.lib libucrt.lib kernel32.lib user32.lib
echo "$SUM" > "$OUT/.birds-sum"
echo "The Birds Update -> $OUT/TheBirdsUpdate.asi"
