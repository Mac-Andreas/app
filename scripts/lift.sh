#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
GAME="${1:?usage: scripts/lift.sh <SA folder> [your .exe]}"
EXE="${2:-$(python3 -I scripts/exe.py "$GAME" 2> /dev/null || true)}"
WANT=a5112e9cbbb0d06f271399697abe2a4e76aa8ea94568f51dfea19117518d7521
HAVE=$(shasum -a 256 "$EXE" | cut -d' ' -f1)
if [ "$HAVE" != "$WANT" ]; then
  echo "$(basename "$EXE") isn't 1.0 US (SHA-256 $HAVE, want $WANT)." >&2
  exit 1
fi
if [ -z "${MACANDREAS_LOCKED:-}" ]; then
  mkdir -p work
  if ! mkdir work/.converting 2> /dev/null && [ -f work/.converting/pid ] &&
     kill -0 "$(cat work/.converting/pid)" 2> /dev/null; then
    echo "A conversion is already running here (process $(cat work/.converting/pid))." >&2
    exit 1
  fi
  mkdir -p work/.converting
  echo $$ > work/.converting/pid
  trap 'rm -f work/.converting/pid; rmdir work/.converting 2> /dev/null' EXIT
fi
GHIDRA="${GHIDRA_HEADLESS:-$(brew --prefix ghidra 2>/dev/null)/libexec/support/analyzeHeadless}"
LIFT="${RECOMP_LIFT:-swarc/out/build/release/tools/lifter_x86/recomp_lift}"
mkdir -p work/ghidra symbols generated
if [ ! -s symbols/functions.tsv ] || [ ! -s symbols/jumptables.tsv ]; then
  echo "Ghidra: analysing your .exe (a while, once)"
  "$GHIDRA" work/ghidra game -import "$EXE" -overwrite -scriptPath swarc/tools/ghidra \
    -postScript ExportFunctions.java "$PWD/symbols/functions.tsv" \
    -postScript ExportJumpTables.java "$PWD/symbols/jumptables.tsv" 2>&1 | python3 -u -I scripts/ghidra-log.py work/ghidra.log "your .exe"
else
  echo "Ghidra: its map of your .exe kept from your last build."
fi
awk -F'\t' 'BEGIN{OFS="\t"} NR>1 && $8=="_free" {$6="0"} {print}' symbols/functions.tsv > symbols/functions.tsv.tmp \
  && mv symbols/functions.tsv.tmp symbols/functions.tsv
python3 -I scripts/fill_jumptables.py "$EXE" symbols 00401000:00857000 01556000:01577000
if [ ! -s symbols/exports.tsv ]; then
  python3 -I swarc/tools/pe_symbols.py "$EXE" --out symbols > work/pe_symbols.log 2>&1
fi
DLLS="ogg:10000000 vorbis:10200000 vorbisFile:10400000"
if [ "$(wc -c < "$GAME/vorbisFile.dll")" -lt 20000 ]; then
  echo "vorbisFile.dll here is a launcher's loader, not the game's: put the game's back (vorbisFile_o.dll)." >&2
  exit 1
fi
MODARGS=()
for m in $DLLS; do
  name=${m%%:*}; base=${m##*:}
  mkdir -p "symbols/$name"
  if [ ! -s "symbols/$name/functions.tsv" ]; then
    "$GHIDRA" work/ghidra "dll_$name" -import "$GAME/$name.dll" -overwrite -scriptPath swarc/tools/ghidra \
      -postScript ExportFunctions.java "$PWD/symbols/$name/functions.tsv" \
      -postScript ExportJumpTables.java "$PWD/symbols/$name/jumptables.tsv" 2>&1 |
      python3 -u -I scripts/ghidra-log.py "work/ghidra-$name.log" "$name.dll"
  fi
  [ -s "symbols/$name/exports.tsv" ] || python3 -I swarc/tools/pe_symbols.py "$GAME/$name.dll" --out "symbols/$name" > /dev/null
  MODARGS+=(--module "$GAME/$name.dll" --symbols "symbols/$name" --base "$base")
done
LIFT_EXE="$EXE"
LIFT_MANIFEST=manifest/game.manifest
ASI_SHA=""
ASIS=()
ASI_INC=""
ASI_DIR=work/asi/use
ASI_PATCHES=work/asi/patches.txt
if [ "${MACANDREAS_ASI_UNION:-0}" = 1 ]; then ASI_DIR=work/asi/all; ASI_PATCHES=work/asi/union.txt; fi
ASI_BASES=$(python3 -I scripts/asi.py bases --update $(ls "$ASI_DIR"/*.dll "$ASI_DIR"/*.asi "$ASI_DIR"/*.cleo 2> /dev/null))
for a in $( { ls "$ASI_DIR"/*.dll 2> /dev/null | sort -f
             ls "$ASI_DIR"/*.asi 2> /dev/null | sort -f | awk '{ if (tolower($0) ~ /\/modloader\.asi$/) print; else rest[n++] = $0 }
                                                               END { for (i = 0; i < n; i++) print rest[i] }'
             ls "$ASI_DIR"/*.cleo 2> /dev/null | sort -f; } ); do
  name=$(basename "$a")
  case "$name" in *.asi | *.ASI) load=true ;; *) load=false ;; esac
  sym="symbols/asi/${name%.*}-$(shasum -a 256 "$a" | cut -c1-12)"
  if [ ! -s "$sym/functions.tsv" ]; then
    mkdir -p "$sym"
    echo "Ghidra: analysing $name"
    "$GHIDRA" work/ghidra "asi_$(echo "${name%.*}" | tr -c 'A-Za-z0-9._\n-' '_')" -import "$a" -overwrite -scriptPath swarc/tools/ghidra \
      -postScript ExportFunctions.java "$PWD/$sym/functions.tsv" \
      -postScript ExportJumpTables.java "$PWD/$sym/jumptables.tsv" 2>&1 | python3 -u -I scripts/ghidra-log.py work/ghidra-asi.log "$name"
  fi
  awk -F'\t' 'BEGIN{OFS="\t"} NR>1 && $8 ~ /^(thunk_)?FUN_/ {$6="0"} {print}' "$sym/functions.tsv" > "$sym/functions.tsv.tmp" \
    && mv "$sym/functions.tsv.tmp" "$sym/functions.tsv"
  python3 -I scripts/jumptables-fill.py "$a" "$sym"
  [ -s "$sym/exports.tsv" ] || python3 -I swarc/tools/pe_symbols.py "$a" --out "$sym" > /dev/null
  hex=$(printf '%s\n' "$ASI_BASES" | awk -F'\t' -v n="$name" '$1 == n {print $2}')
  [ -n "$hex" ] || { echo "lift.sh: no base for $name (scripts/asi.py bases)" >&2; exit 1; }
  [ "$sym/text.manifest" -nt scripts/asi-text.py ] || python3 -I scripts/asi-text.py "$a" "$sym/text.manifest" "$sym"
  man="$sym/text.manifest"
  own="manifest/asi/$(basename "$sym").manifest"
  if [ -f "$own" ]; then
    { cat "$sym/text.manifest"; echo; cat "$own"; } > "$sym/lift.manifest.new"
    if cmp -s "$sym/lift.manifest.new" "$sym/lift.manifest"; then rm "$sym/lift.manifest.new"; else mv "$sym/lift.manifest.new" "$sym/lift.manifest"; fi
    man="$sym/lift.manifest"
  fi
  MODARGS+=(--module "$a" --symbols "$sym" --manifest "$man" --base "$hex")
  ASIS+=("$a:$hex")
  ASI_INC="$ASI_INC    {\"$name\", 0x$hex, $load, \"$(shasum -a 256 "$a" | cut -c1-16)\"},
"
done
if [ ${#ASIS[@]} -gt 0 ]; then
  [ -s symbols/instructions.txt ] || "$GHIDRA" work/ghidra game -process "$(basename "$EXE")" -noanalysis -readOnly \
    -scriptPath scripts/ghidra -postScript ExportInstructions.java "$PWD/symbols/instructions.txt" > work/ghidra-instr.log 2>&1
  CLEO_DIR="$PWD/dist/packs/asi/cleo"
  [ "${MACANDREAS_ASI_UNION:-0}" = 1 ] && CLEO_DIR="$PWD/work/asi/all-dist/asi/cleo"
  rm -f work/asi/lift/cover.inc
  if ls generated/gen_00*.cpp > /dev/null 2>&1; then
    cat generated/gen_00*.cpp generated/gen_01*.cpp 2> /dev/null | grep -v "(a plugin's)" |
      sed -n 's/^  { \/\/ \(0[01][0-9A-F]\{6\}\) .*/\1/p' | LC_ALL=C sort -u > symbols/instructions-lifted.txt
  fi
  if MACANDREAS_CLEO_DIR="$CLEO_DIR" python3 -I scripts/asi.py prepare "$EXE" "$ASI_PATCHES" symbols/instructions.txt manifest/game.manifest \
       work/asi/lift "${ASIS[@]}"; then
    LIFT_EXE=work/asi/lift/game.exe
    LIFT_MANIFEST=work/asi/lift/game.manifest
    if [ "${MACANDREAS_ASI_UNION:-0}" != 1 ] && [ "$(sed -n 's/^# asi \([0-9a-f]*\).*/\1/p' work/asi/patches.txt 2> /dev/null | head -1)" = \
         "$(python3 -I scripts/asi.py id "${ASIS[@]%:*}")" ]; then
      ASI_SHA=$(grep -v '^#' work/asi/patches.txt | sed 's/ late$//' | shasum -a 256 | cut -d' ' -f1)
    fi
  else
    echo "The plugins' changes are for another set of them: lifting without (run scripts/asi-learn.sh)." >&2
  fi
fi
mkdir -p work/lift
python3 -I scripts/exe-patch.py "$LIFT_EXE" manifest/exe-patch.manifest work/lift/game.exe generated/patches.inc
LIFT_EXE=work/lift/game.exe
ASI_SET=none
if [ ${#ASIS[@]} -gt 0 ]; then ASI_SET=$(python3 -I scripts/asi.py id "${ASIS[@]%:*}"); fi
lift_inputs() {
  {
    shasum -a 256 "$LIFT_EXE" "$LIFT_MANIFEST" "$LIFT"
    find symbols -type f -name '*.tsv' -print0 | sort -z | xargs -0 shasum -a 256
    for a in "${MODARGS[@]}"; do [ -f "$a" ] && shasum -a 256 "$a"; done
    echo "args: --file-span 8000 --x87-host $X87_HOST ${MODARGS[*]}"
  } 2> /dev/null | shasum -a 256 | cut -d' ' -f1
}
X87_HOST="${MACANDREAS_X87_HOST:-single}"
STAMP=$(lift_inputs)
if [ -s generated/table.cpp ] && [ "$(cat generated/.lift-inputs 2> /dev/null)" = "$STAMP" ]; then
  echo "Lifting: nothing new to translate since the last build (its C++ kept)."
else
  echo "Lifting"
  "$LIFT" --exe "$LIFT_EXE" --symbols symbols --out generated --manifest "$LIFT_MANIFEST" --file-span 8000 \
    --jobs "${LIFT_JOBS:-0}" --x87-host "$X87_HOST" "${MODARGS[@]}"
  echo "$STAMP" > generated/.lift-inputs
  LIFTED_NOW=1
fi
if [ "${LIFTED_NOW:-0}" = 1 ] || [ ! -f generated/slow.cmake ]; then
  python3 -I scripts/slow-files.py generated "${MACANDREAS_SLOW_LEVEL:--O1}"
fi
printf '// The ASI plugins lifted with the game (scripts/lift.sh), their bases,\n// whether the game loads them at its start (else a plugin does: CLEO its\n// .cleo plugins) and their files\x27 SHA-256 (the first 16 digits); the SHA-256\n// of their changes to its code it was lifted with (src/asi.cpp); whether it\n// is one build of them all, the chosen ones loaded as it starts.\n#pragma once\n#include <cstdint>\nconstexpr struct {\n  const char* name;\n  uint32_t base;\n  bool load;\n  const char* sha;\n} kAsiPlugins[] = {\n%s    {nullptr, 0, false, nullptr},\n};\nconstexpr const char* kAsiPatchesSha = "%s";\n// The set: names and contents (scripts/asi.py id).\nconstexpr const char* kAsiSet = "%s";\nconstexpr bool kAsiUnion = %s;\n' "$ASI_INC" "$ASI_SHA" "$ASI_SET" "$([ "${MACANDREAS_ASI_UNION:-0}" = 1 ] && echo true || echo false)" > generated/asi.inc
if [ -f work/asi/lift/cover.inc ] && [ "${MACANDREAS_ASI_UNION:-0}" = 1 ]; then
  cmp -s work/asi/lift/cover.inc generated/asi-cover.inc || cp work/asi/lift/cover.inc generated/asi-cover.inc
else
  printf '#pragma once\nconstexpr struct {\n  uint32_t va, n;\n  const char* bytes;\n} kAsiVariants[] = {{0, 0, nullptr}};\nconstexpr uint32_t kAsiLive[] = {0};\nconstexpr struct {\n  uint32_t va, n;\n} kAsiLeftOut[] = {{0, 0}};\n' > generated/asi-cover.inc.new
  cmp -s generated/asi-cover.inc.new generated/asi-cover.inc && rm generated/asi-cover.inc.new || mv generated/asi-cover.inc.new generated/asi-cover.inc
fi
echo "Done: $(ls generated | wc -l | tr -d ' ') files in generated/."
