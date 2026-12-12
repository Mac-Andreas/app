#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
GAME="${1:?usage: scripts/asi-learn.sh <SA folder> [your .exe]}"
EXE="${2:-$(python3 -I scripts/exe.py "$GAME" 2> /dev/null || true)}"
GAME="$(cd "$GAME" && pwd)"
jobs=$(( $(sysctl -n hw.perflevel0.physicalcpu 2> /dev/null || sysctl -n hw.ncpu) + 2 ))
jobs=${MACANDREAS_JOBS:-$jobs}
CACHE="${MACANDREAS_PACKS_CACHE:-$HOME/Library/Caches/MacAndreas/packs}"
USER_MODS="$HOME/Library/Application Support/MacAndreas/Mods"
UNLEARNT="$HOME/Library/Application Support/MacAndreas/asi-unlearnt.txt"
mkdir -p work/asi/all work/asi/union-sets dist/packs/asi

sig=$( {
  ls -lT "$CACHE" prebuilt packaging "${MACANDREAS_MODS:-/nonexistent}" work/asi/built 2> /dev/null || true
  [ -d "$USER_MODS" ] && find "$USER_MODS" -type f -exec stat -f '%m %z %N' {} + 2> /dev/null
  shasum scripts/make-packs.sh
} | shasum | cut -c1-40)
if [ "$(cat work/asi/all-dist/.every 2> /dev/null || true)" != "$sig" ] || [ -z "$(ls work/asi/all 2> /dev/null)" ]; then
  echo "== Gathering every plugin MacAndreas has"
  MACANDREAS_PACKS_EVERY=1 MACANDREAS_PACKS_OUT=work/asi/all-dist MACANDREAS_ASI_USE=work/asi/all \
    scripts/make-packs.sh "$GAME" > work/asi/all-packs.log 2>&1 || { tail -5 work/asi/all-packs.log >&2; exit 1; }
  echo "$sig" > work/asi/all-dist/.every
fi
ALL=$(ls work/asi/all/*.asi work/asi/all/*.cleo work/asi/all/*.dll 2> /dev/null | sort -f || true)
UNION=$([ -n "$ALL" ] && python3 -I scripts/asi.py id $ALL || echo none)

PREPARE=${MACANDREAS_ASI_PREPARE:-0}
if [ -z "$ALL" ]; then
  [ "$PREPARE" = 1 ] && { echo "No plugins: the game is built without them."; exit 0; }
  rm -f work/asi/union.txt
  have=$(sed -n 's/^constexpr const char\* kAsiSet = "\(.*\)";/\1/p' generated/asi.inc 2> /dev/null || true)
  if [ "$have" != none ] || [ ! -x out/game ]; then
    MACANDREAS_LOCKED=1 MACANDREAS_ASI_UNION=1 scripts/lift.sh "$GAME" "$EXE" > work/asi-lift.log 2>&1 || { tail -5 work/asi-lift.log >&2; exit 1; }
    caffeinate -i ninja -C out -j"$jobs" game > work/asi-build.log 2>&1 || { grep -m5 error work/asi-build.log >&2; exit 1; }
  fi
  echo none > work/asi/built.id
  echo "The game is built without plugins."
  exit 0
fi

CALLS=$(python3 -I scripts/asi.py cleo-missing work/asi/all-dist/asi/cleo symbols/functions.tsv \
          work/asi/lift/game.manifest 2> /dev/null | tr '\n' ' ' || true)

union_sha() { { grep -v '^#' work/asi/union.txt 2> /dev/null || true; } | shasum -a 256 | cut -c1-16; }
write_union() {
  {
    echo "# asi-union $UNION: the bytes of the game's code each set of plugins changed"
    python3 -I scripts/asi.py bases $ALL | awk -F '\t' '{ print "# plugin " $1 " " $3 }'
    for f in work/asi/union-sets/*.txt; do
      [ -f "$f" ] || continue
      echo "# set $(basename "$f" .txt) $(sed -n '1s/^# names //p' "$f")"
      { grep -v '^#' "$f" || true; } | sed 's/ late$//'
    done
  } > work/asi/union.txt
}
changed=""
if ! grep -q "^# asi-union $UNION" work/asi/union.txt 2> /dev/null; then
  if [ -f generated/asi.inc ] && [ -n "$(ls work/asi/union-sets 2> /dev/null)" ]; then
    was=$(grep -o '{"[^"]*", 0x[0-9A-F]*, [a-z]*, "[0-9a-f]*"}' generated/asi.inc |
          sed -E 's/\{"([^"]*)", 0x([0-9A-F]*), [a-z]*, "([0-9a-f]*)"\}/\1 \2 \3/')
    now=$(python3 -I scripts/asi.py bases $ALL | tr '\t' ' ')
    changed=$( { echo "$was"; echo "$now"; } | sort | uniq -u | awk 'NF {print $1}' | sort -u | tr '\n' ' ')
    case "$changed" in *.cleo* | *.dll*) changed="$changed CLEO.asi" ;; esac
  fi
  if [ -n "$changed" ]; then
    kept=0 dropped=0
    for f in work/asi/union-sets/*.txt; do
      names=" $(sed -n '1s/^# names //p' "$f") "
      stale=no
      for c in $changed; do case "$names" in *" $c "*) stale=yes ;; esac; done
      if [ $stale = yes ]; then rm -f "$f"; dropped=$((dropped + 1)); else kept=$((kept + 1)); fi
    done
    echo "== Plugins changed since the build: $changed($kept sets learnt before kept, $dropped learnt again)"
    write_union
  else
    rm -f work/asi/union.txt work/asi/union-sets/*.txt
    for known in "work/asi/learnt/union-$UNION.txt" "packaging/asi-learnt/union-$UNION.txt" "asi-learnt/union-$UNION.txt"; do
      if [ -s "$known" ]; then
        echo "== The plugins' changes learnt before ($known)"
        cp "$known" work/asi/union.txt
        break
      fi
    done
    if [ ! -s work/asi/union.txt ]; then
      if got=$(python3 -I scripts/asi.py seed work/asi/union-sets packaging/asi-learnt/union-*.txt asi-learnt/union-*.txt \
                 work/asi/learnt/union-*.txt -- $ALL 2> /dev/null) && [ "${got%% *}" -gt 0 ]; then
        changed="${got#* } "
        learn_here=$(echo $changed)
        echo "== The plugins' changes learnt before, for the same plugins: ${got%% *} sets kept; learnt here: ${learn_here:-only all of them together}"
        write_union
      else
        rm -f work/asi/union-sets/*.txt
      fi
    fi
  fi
fi
if [ "$PREPARE" = 1 ]; then
  echo "Every plugin MacAndreas has, gathered: the game is translated with them all from the start."
  exit 0
fi
extra=""
if [ -s "$UNLEARNT" ] && grep -q "^# asi-union $UNION set" "$UNLEARNT"; then
  extra=$(sed -n "1s/^# asi-union $UNION set //p" "$UNLEARNT" | tr ' ' ',')
  if [ -n "$extra" ] && grep -q "^# with the packs it ran with" \
       "work/asi/union-sets/$(printf '%s' "$extra" | tr ',' '\n' | LC_ALL=C sort -f | shasum | cut -c1-16).txt" 2> /dev/null &&
     [ "$(cat work/asi/built.id 2> /dev/null)" = "$UNION $(union_sha)" ]; then
    echo "The game's plugins ($extra) differ from run to run where this build doesn't follow them: left as they are."
    extra=""
  elif [ -n "$extra" ]; then
    echo "== The game ran with plugins whose changes this build hadn't: $extra"
  fi
fi
rm -f "$UNLEARNT"

built_union() {
  grep -q '^constexpr bool kAsiUnion = true;' generated/asi.inc 2> /dev/null &&
    [ "$(sed -n 's/^constexpr const char\* kAsiSet = "\(.*\)";/\1/p' generated/asi.inc 2> /dev/null)" = "$UNION" ]
}
if [ "$(cat work/asi/built.id 2> /dev/null)" = "$UNION $(union_sha)" ] && built_union && [ -x out/game ] && [ -z "$CALLS" ] &&
   [ -z "$extra" ]; then
  echo "The game is built with every plugin already: the chosen ones load as it starts."
  exit 0
fi

progress() {
  tee "$1" | awk '
    /functions translated/ { split($1, a, /[][\/]/); p = int(a[2] * 100 / a[3]); if (p != last) { print; last = p; fflush() } next }
    /^\[[0-9]+\/[0-9]+\]/ || /^(Ghidra: analysing|Lifting$|functions: |instructions: |Done: )/ { print; fflush() }'
}
build() {
  echo "Translating the game with the plugins' changes"
  ( set -o pipefail; MACANDREAS_LOCKED=1 MACANDREAS_ASI_UNION=1 scripts/lift.sh "$GAME" "$EXE" 2>&1 | progress work/asi-lift.log ) ||
    { tail -5 work/asi-lift.log >&2; exit 1; }
  if grep -q '^# set ' work/asi/union.txt 2> /dev/null && ! grep -q "), [1-9][0-9]* sets learnt" work/asi-lift.log; then
    echo "The game was lifted without the plugins' changes learnt: see work/asi-lift.log." >&2
    grep "^asi:" work/asi-lift.log | tail -3 >&2
    exit 1
  fi
  echo "Compiling the game with them"
  ( set -o pipefail; caffeinate -i ninja -C out -j"$jobs" game 2>&1 | progress work/asi-build.log ) ||
    { grep -m5 error work/asi-build.log >&2; exit 1; }
  built_with=$(union_sha)
}
if [ -s work/asi/union.txt ] && [ -z "$(ls work/asi/union-sets 2> /dev/null)" ]; then
  awk '/^# set /{ f = "work/asi/union-sets/" $3 ".txt"; $1 = $2 = $3 = ""; sub(/^ +/, ""); print "# names " $0 > f; next }
       /^#/{ next } f { print >> f }' work/asi/union.txt
fi

complete=no
for known in "work/asi/learnt/union-$UNION.txt" "packaging/asi-learnt/union-$UNION.txt" "asi-learnt/union-$UNION.txt"; do
  [ -s work/asi/union.txt ] && [ -z "$extra" ] && cmp -s work/asi/union.txt "$known" && complete=yes
done

echo "== Building the game with every plugin MacAndreas has (once; a while)"
build
if [ $complete = yes ]; then
  echo "$UNION $(union_sha)" > work/asi/built.id
  echo "The game is built with every plugin ($(grep -c '^# set' work/asi/union.txt) sets learnt before)."
  exit 0
fi

ASI_NAMES=$(for a in $ALL; do case "$a" in (*.asi | *.ASI) basename "$a" ;; esac; done)
APART="skygfx.asi:SkyGfxExtended.asi"
together() {
  local out=("$*") next hit s g m o n
  for g in $APART; do
    g=":$(echo "$g" | tr '[:upper:]' '[:lower:]'):"
    next=()
    for s in "${out[@]}"; do
      hit=()
      for m in $s; do
        case "$g" in *":$(echo "$m" | tr '[:upper:]' '[:lower:]'):"*) hit+=("$m") ;; esac
      done
      if [ ${#hit[@]} -lt 2 ]; then next+=("$s"); continue; fi
      for m in "${hit[@]}"; do
        n=" $s "
        for o in "${hit[@]}"; do [ "$o" = "$m" ] || n=${n/ $o / }; done
        next+=("$(echo $n)")
      done
    done
    out=("${next[@]}")
  done
  printf '%s\n' "${out[@]}" | tr ' ' ','
}
sets=()
first_all=1 n_all=0
if [ -n "$extra" ] && [ -s work/asi/union.txt ]; then
  sets=("$extra")
else
  for n in $ASI_NAMES; do
    case "$n" in CLEO.asi) s1="$n" ;; *) s1="$n,CLEO.asi" ;; esac
    if [ -n "$changed" ]; then
      hit=no
      for c in $changed; do case ",$s1," in *",$c,"*) hit=yes ;; esac; done
      [ $hit = yes ] || continue
    fi
    sets+=("$s1")
  done
  first_all=${#sets[@]}
  while IFS= read -r s; do sets+=("$s"); done < <(together $ASI_NAMES)
  n_all=$(( ${#sets[@]} - first_all ))
  [ -n "$extra" ] && sets+=("$extra")
fi
key() { printf '%s' "$1" | tr ',' '\n' | LC_ALL=C sort -f | shasum | cut -c1-16; }

rm -rf work/asi/learn-dist && mkdir -p work/asi/learn-dist
[ -d work/asi/all-dist/compat ] && cp -cR work/asi/all-dist/compat work/asi/learn-dist/
cp -cR work/asi/all-dist/asi work/asi/learn-dist/
[ -d work/asi/learn-dist/asi/cleo ] && find work/asi/learn-dist/asi/cleo -type f \( -iname '*.cs' -o -iname '*.csa' -o -iname '*.csi' \
  -o -iname '*.cs3' -o -iname '*.cs4' -o -iname '*.cs5' -o -iname '*.cm' \) -delete

learn() {
  local names=$1 packs=${2:-$PWD/work/asi/learn-dist} k f
  k=$(key "$names")
  f="work/asi/union-sets/$k.txt"
  rm -f work/asi/patches.new "work/asi/learn-partial-$k.log"
  SA_BACKGROUND=1 SA_FULLSCREEN=window SA_ASI_LEARN="$PWD/work/asi/patches.new" SA_ASI_ID="$UNION" SA_ASI_ONLY="$names" \
    SA_PACKS_DIR="$packs" SA_HD_DIR="$PWD/dist/hd" \
    timeout -k 10 240 out/game --game-dir "$GAME" --exe "$EXE" > work/asi-learn.log 2>&1 || true
  if [ ! -s work/asi/patches.new ]; then
    cp work/asi-learn.log "work/asi/learn-failed-$k.log"
    echo "warning: the game didn't load its plugins with $names (work/asi/learn-failed-$k.log)." >&2
    return 1
  fi
  grep -q "^asi: learnt" work/asi-learn.log ||
    { cp work/asi-learn.log "work/asi/learn-partial-$k.log"; echo "# partial" >> "$f"
      echo "warning: $names: only its changes up to the menu (the game stopped before 120 frames in a game: learn-partial-$k.log)" >&2; }
  { echo "# names $(echo "$names" | tr ',' ' ')"
    [ "$packs" = "$PWD/dist/packs" ] && echo "# with the packs it ran with"
    grep -v '^#' work/asi/patches.new || true; } > "$f.new"
  if cmp -s "$f.new" "$f"; then rm -f "$f.new"; else mv "$f.new" "$f"; fi
}

partial=""
for f in work/asi/union-sets/*.txt; do
  [ -f "$f" ] && grep -q "^# partial" "$f" || continue
  n=$(sed -n '1s/^# names //p' "$f")
  case "$n" in *" "*" "*) continue ;; esac
  p=${n%% *}; case ",$partial," in *",$p,"*) ;; *) partial="${partial:+$partial,}$p" ;; esac
done
for round in 1 2 3 4; do
  echo "== Learning how the plugins change the game (round $round: ${#sets[@]} sets)"
  echo "Each set: the game started with those plugins, played 120 frames and closed, what they changed noted (up to 4 minutes each)."
  last=""
  together_failed=no
  i=0
  for s in "${sets[@]}"; do
    echo "[$i/${#sets[@]}] plugin sets learnt: now $(echo "$s" | tr ',' ' ')"
    at=$i
    i=$((i + 1))
    if [ "$at" = "$first_all" ] && [ -n "$partial" ] && [ -z "$extra" ]; then
      rest=$(echo $ASI_NAMES | tr ' ' '\n' | grep -v -x -F -f <(echo "$partial" | tr ',' '\n') | paste -sd, - || true)
      rests=()
      [ -n "$rest" ] && while IFS= read -r r; do rests+=("$r"); done < <(together $(echo "$rest" | tr ',' ' '))
      for r in ${rests[@]+"${rests[@]}"}; do learn "$r" || true; done
    fi
    last=ok
    if [ -n "$extra" ] && [ "$s" = "$extra" ]; then learn "$s" "$PWD/dist/packs" || last=failed
    else learn "$s" || last=failed; fi
    [ "$last" = failed ] && [ "$at" -ge "$first_all" ] && [ "$at" -lt $(( first_all + n_all )) ] && together_failed=yes
    if [ -f "work/asi/learn-partial-$(key "$s").log" ] && [[ "$s" != *,*,* ]]; then
      p=${s%%,*}; case ",$partial," in *",$p,"*) ;; *) partial="${partial:+$partial,}$p" ;; esac
    fi
    [ "$last" = ok ] && echo "  $(grep -vc '^#' "work/asi/union-sets/$(key "$s").txt" 2> /dev/null || echo 0) changes learnt"
  done
  echo "[${#sets[@]}/${#sets[@]}] plugin sets learnt"
  if [ "$last" = failed ] || [ "$together_failed" = yes ]; then
    echo "The game didn't start with the plugins together: see work/asi/learn-failed-*.log." >&2
    exit 1
  fi
  write_union
  if [ "$(union_sha)" = "$built_with" ]; then
    echo "$UNION $(union_sha)" > work/asi/built.id
    mkdir -p work/asi/learnt && cp work/asi/union.txt "work/asi/learnt/union-$UNION.txt"
    echo "The game is built with every plugin ($(grep -c '^# set' work/asi/union.txt) sets learnt, $(grep -vc '^#' work/asi/union.txt) changes)."
    exit 0
  fi
  echo "== Building the game with the plugins' changes"
  build
done
echo "The plugins kept changing the game's code: see work/asi-learn.log." >&2
exit 1
