#!/usr/bin/env bash
set -Eeuo pipefail
trap 'echo "make-packs: stopped at line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")/.."
GAME="${1:?usage: scripts/make-packs.sh <SA folder>}"
OUT=dist/packs
REPO=Mac-Andreas/app
CACHE="${MACANDREAS_PACKS_CACHE:-$HOME/Library/Caches/MacAndreas/packs}"
LOCAL="$HOME/Library/Application Support/MacAndreas/packs"
mkdir -p "$CACHE" "$OUT"

if [ -d prebuilt ]; then
  find prebuilt -type f ! -name '*.md' -exec cp -n {} "$CACHE/" \;
fi
[ -d "$LOCAL" ] && find "$LOCAL" -maxdepth 1 -type f \( -iname '*.7z' -o -iname '*.zip' -o -iname '*.rar' \) \
  -exec cp -n {} "$CACHE/" \;
if [ -d "${MACANDREAS_MODS:-}" ]; then
  for f in "$MACANDREAS_MODS"/*; do
    [ -f "$f" ] && [ ! -e "$CACHE/$(basename "$f")" ] && { cp -c "$f" "$CACHE/" 2> /dev/null || cp "$f" "$CACHE/"; }
  done
fi

unpack() {
  local a="$1" d
  d="work/packs/$(basename "${a%.*}")"
  if [ ! -d "$d" ] || [ "$a" -nt "$d" ]; then
    rm -rf "$d" && mkdir -p "$d"
    tar -xf "$a" -C "$d" 2> /dev/null || 7zz x -y -plibertycity -o"$d" "$a" > /dev/null 2>&1 ||
      unar -q -f -p libertycity -o "$d" "$a" > /dev/null
  fi
  echo "$d"
}

main10=abeeba49669359c57b7ef2888c7263117f488cea
img10=169310f78b8a77e6d6fc65e682a68f2a2f6c5f63
have=$(shasum -a 1 "$GAME/data/script/main.scm" 2> /dev/null | cut -c1-40 || true)
rm -rf "$OUT/compat"
if [ -n "$have" ] && [ "$have" != "$main10" ]; then
  src=""
  if [ -f "$CACHE/sa-1.0-scripts.zip" ]; then
    src=$(unpack "$CACHE/sa-1.0-scripts.zip")/data/script
  else
    for d in "$HOME/Library/Application Support/MacAndreas/DowngradeRepo/files" "$LOCAL"; do
      [ -f "$d/main.scm" ] && src="$d" && break
    done
  fi
  if [ -n "$src" ] && [ "$(shasum -a 1 "$src/main.scm" | cut -c1-40)" = "$main10" ] &&
     [ "$(shasum -a 1 "$src/script.img" | cut -c1-40)" = "$img10" ]; then
    mkdir -p "$OUT/compat/data/script"
    cp "$src/main.scm" "$src/script.img" "$OUT/compat/data/script/"
    echo "Compatibility: the 1.0 mission scripts (this copy's are another version's)."
  else
    echo "warning: this copy's mission scripts aren't 1.0's and no 1.0 copy was found: saves from 1.0 won't load." >&2
  fi
fi

if [ -f "$GAME/stream.ini" ]; then
  mkdir -p "$OUT/compat"
  ram_mb=$(( $(sysctl -n hw.memsize 2> /dev/null || echo 8589934592) / 1048576 ))
  budget_mb=4096
  [ "$ram_mb" -le 8192 ] && budget_mb=2048
  case "${MACANDREAS_STREAM_MB:-}" in ''|*[!0-9]*) ;; *) budget_mb=$MACANDREAS_STREAM_MB ;; esac
  [ "$budget_mb" -gt 4096 ] && budget_mb=4096
  [ "$budget_mb" -lt 256 ] && budget_mb=256
  cars=$(( 12 + (budget_mb - 1024) / 256 ))
  [ "$cars" -lt 12 ] && cars=12
  [ "$cars" -gt 22 ] && cars=22
  ini_mb=$budget_mb
  [ "$ini_mb" -gt 1920 ] && ini_mb=1920
  awk -v kb=$(( ini_mb * 1024 )) -v cars=$cars \
    '{ if ($1 == "memory" || $1 == "devkit_memory") print $1 "\t\t" kb; else if ($1 == "vehicles") print $1 "\t\t" cars; else print }' \
    "$GAME/stream.ini" > "$OUT/compat/stream.ini"
  echo "Streaming budget: $budget_mb MB (of $ram_mb MB), $cars car models."
fi

chosen() {
  is_chosen "$1" || return 1
  [ -n "${LAST_PACK:-}" ] || LAST_PACK=$1
  return 0
}
is_chosen() {
  case ",${MACANDREAS_PACKS_OFF:-}," in *",$1,"*) return 1 ;; esac
  case "$1" in
    interface_*)
      case ",${MACANDREAS_PACKS_ON:-}," in *",$1,"* | *",interface,"*) return 0 ;; *) return 1 ;; esac ;;
    graphics | skins | sounds | faces | aircon | ginput | osa | relit | skygfx | vegetation | gh2dfx | ghrain | ghvariations | ghgangwars | \
    movies | lampposts | nightwindows | lvsign | telescope | church | factorysmoke | pedsrun | \
    sleepsave | carwash | dirtroads | changegear | meleeoverhaul | fairpolice | gangrider | ladders | \
    movehead | rainaudio | rules | pier | windfarm | redlight | surrender | injuredpeds | sidemissions | \
    aimshoulder | opendoor | vehdeform | trailers | combatfx | birds | mixsets | pedfuncs | vehfuncs | realtraffic | \
    mailboxes | ammuweapons | hdprops | animatedac | newaircon | lampinsects | homelessinsects | immerse | \
    cutscenechars | animfix | ufophotos | vsr | cjremastered)
      [ "$1" = osa ] && [ "${MACANDREAS_OSA:-0}" = 1 ] && return 0
      case ",${MACANDREAS_PACKS_ON:-}," in *",$1,"*) return 0 ;; *) return 1 ;; esac ;;
  esac
  return 0
}

pinned() {
  case ",${MACANDREAS_PACKS_PINNED:-}," in *",$1,"*) ls $2 > /dev/null 2>&1 ;; *) return 1 ;; esac
}
if chosen silentpatch && ! pinned silentpatch "$CACHE/silentpatchsa-*.zip"; then
  sp=$(curl -fsSL "https://api.github.com/repos/CookiePLMonster/SilentPatch/releases?per_page=20" 2> /dev/null |
       python3 -I -c 'import json,sys
for r in json.load(sys.stdin):
    if r["tag_name"].endswith("-SA") and not r["prerelease"] and not r["draft"]:
        print(r["tag_name"]); break' 2> /dev/null || true)
  if [ -n "$sp" ] && [ ! -f "$CACHE/silentpatchsa-$sp.zip" ]; then
    if curl -fsSL -o "$CACHE/.silentpatchsa.zip" \
         "https://github.com/CookiePLMonster/SilentPatch/releases/download/$sp/SilentPatchSA.zip"; then
      rm -f "$CACHE"/silentpatchsa-*.zip
      mv "$CACHE/.silentpatchsa.zip" "$CACHE/silentpatchsa-$sp.zip"
      echo "SilentPatch $sp downloaded."
    fi
  fi
fi

if chosen skygfx && ! pinned skygfx "$CACHE/skygfx-*.zip"; then
  sg=$(curl -fsSL "https://api.github.com/repos/aap/skygfx/releases?per_page=10" 2> /dev/null |
       python3 -I -c 'import json,sys
for r in json.load(sys.stdin):
    if r["draft"] or r["prerelease"]: continue
    for a in r["assets"]:
        if "SA" in a["name"] and a["name"].endswith(".zip"):
            print(r["tag_name"], a["browser_download_url"]); sys.exit()' 2> /dev/null || true)
  tag=${sg%% *}; url=${sg#* }
  if [ -n "$sg" ] && [ ! -f "$CACHE/skygfx-$tag.zip" ] && curl -fsSL -o "$CACHE/.skygfx.zip" "$url"; then
    rm -f "$CACHE"/skygfx-*.zip
    mv "$CACHE/.skygfx.zip" "$CACHE/skygfx-$tag.zip"
    echo "SkyGfx $tag downloaded."
  fi
fi

if chosen cleo || case ",${MACANDREAS_PACKS_ON:-}," in *",sleepsave,"* | *",carwash,"* | *",dirtroads,"* | \
     *",changegear,"* | *",meleeoverhaul,"* | *",fairpolice,"* | *",gangrider,"* | *",ladders,"* | \
     *",movehead,"* | *",rainaudio,"* | *",rules,"* | *",pier,"* | *",windfarm,"* | *",redlight,"* | \
     *",surrender,"* | *",injuredpeds,"* | *",sidemissions,"* | *",lampinsects,"* | *",ammuweapons,"*) true ;; *) false ;; esac &&
   ! pinned cleo "$CACHE/cleo-v[0-9]*.zip"; then
  cl=$(curl -fsSL "https://api.github.com/repos/cleolibrary/CLEO5/releases?per_page=10" 2> /dev/null |
       python3 -I -c 'import json,re,sys
for r in json.load(sys.stdin):
    if r["draft"] or r["prerelease"]: continue
    for a in r["assets"]:
        if re.fullmatch(r"SA\.CLEO-v[0-9.]+\.zip", a["name"]):
            print(r["tag_name"], a["browser_download_url"]); sys.exit()' 2> /dev/null || true)
  tag=${cl%% *}; url=${cl#* }
  if [ -n "$cl" ] && [ ! -f "$CACHE/cleo-$tag.zip" ] && curl -fsSL -o "$CACHE/.cleo.zip" "$url"; then
    rm -f "$CACHE"/cleo-v[0-9]*.zip
    mv "$CACHE/.cleo.zip" "$CACHE/cleo-$tag.zip"
    echo "CLEO $tag downloaded."
  fi
fi

if chosen cleo && is_chosen cleoplus && ! pinned cleoplus "$CACHE/cleoplus-*.cleo"; then
  cp_tag=$(curl -fsSL "https://api.github.com/repos/JuniorDjjr/CLEOPlus/releases?per_page=5" 2> /dev/null |
           python3 -I -c 'import json,sys
for r in json.load(sys.stdin):
    if not r["draft"] and not r["prerelease"]:
        print(r["tag_name"]); break' 2> /dev/null || true)
  if [ -n "$cp_tag" ] && [ ! -f "$CACHE/cleoplus-$cp_tag.cleo" ] &&
     curl -fsSL -o "$CACHE/.cleoplus.cleo" "https://github.com/JuniorDjjr/CLEOPlus/releases/download/$cp_tag/CLEO%2B.cleo"; then
    rm -f "$CACHE"/cleoplus-*.cleo
    mv "$CACHE/.cleoplus.cleo" "$CACHE/cleoplus-$cp_tag.cleo"
    echo "CLEO+ $cp_tag downloaded."
  fi
fi

GH_ON=()
for p in gh2dfx ghrain ghvariations ghgangwars; do chosen "$p" && GH_ON+=("$p"); done
[ ${#GH_ON[@]} -gt 0 ] && bash scripts/gh-mods.sh "$CACHE" "${GH_ON[@]}"

JD_ON=()
for p in mixsets pedfuncs vehfuncs realtraffic; do
  chosen "$p" && ! ls "$CACHE/juniordjjr-$p-"*.zip > /dev/null 2>&1 && JD_ON+=("$p")
done
mkdir -p work/asi
if [ ${#JD_ON[@]} -gt 0 ] && ! scripts/build-juniordjjr.sh "$CACHE" "${JD_ON[@]}" > work/asi/build-juniordjjr.log 2>&1; then
  echo "warning: ${JD_ON[*]}: not in the packs release and couldn't be built (work/asi/build-juniordjjr.log)." >&2
fi

rm -rf work/asi/use "$OUT/asi.new"
mkdir -p work/asi/use "$OUT/asi.new"
LAST_PACK=""
textures=()
sfx_dirs=()
sfx_packs=()
TEX_SEEN=0
: > work/asi/installed.tsv
: > work/asi/texture-packs.tsv
asi_files() { (cd "$OUT/asi.new" && find . -type f | sed 's|^\./||' | LC_ALL=C sort); }
asi_files > work/asi/asi-before.txt
note_installed() {
  local i
  if [ -n "$LAST_PACK" ]; then
    asi_files | LC_ALL=C comm -13 work/asi/asi-before.txt - | while IFS= read -r f; do
      printf '%s\tasi/%s\n' "$LAST_PACK" "$f"
    done >> work/asi/installed.tsv
    for ((i = TEX_SEEN; i < ${#textures[@]}; i++)); do
      printf '%s\t%s\n' "$LAST_PACK" "${textures[$i]}" >> work/asi/texture-packs.tsv
    done
  fi
  asi_files > work/asi/asi-before.txt
  TEX_SEEN=${#textures[@]}
  LAST_PACK=""
}
asi_plugin() {
  local f
  f=$(find "$2" -type f -iname "$3" | head -1)
  [ -n "$f" ] || { echo "warning: no $3 in $(basename "$2")" >&2; return 1; }
  cp "$f" "work/asi/use/$3"
  cp "$f" "$OUT/asi.new/$3"
  local ini="${f%.*}.ini"
  [ -f "$ini" ] && cp "$ini" "$OUT/asi.new/"
  return 0
}

fv_built=no
if chosen framerate; then
  if scripts/build-fv.sh work/asi/built > work/asi/build-fv.log 2>&1; then
    cp work/asi/built/FramerateVigilante.SA.asi work/asi/use/
    cp work/asi/built/FramerateVigilante.SA.asi "$OUT/asi.new/"
    fv_built=yes
    echo "FramerateVigilante $(cat work/asi/built/.fv-commit), built from its source."
  elif fv=$(ls "$CACHE"/frameratevigilante-*.asi 2> /dev/null | sort -V | tail -1) && [ -n "$fv" ]; then
    cp "$fv" work/asi/use/FramerateVigilante.SA.asi
    cp "$fv" "$OUT/asi.new/FramerateVigilante.SA.asi"
    fv_built=yes
    echo "FramerateVigilante: the build MacAndreas carries ($(basename "$fv"))."
  else
    echo "warning: FramerateVigilante couldn't be built from its source (work/asi/build-fv.log): using the downloaded one." >&2
  fi
fi

CLEO_MODS="cleo-sleep-to-save|sleepsave|.
cleo-car-wash|carwash|EN/Car Wash
cleo-cars-on-dirt-roads|dirtroads|Cars On Dirt Roads
cleo-change-gear-anim|changegear|Change Gear Anim
cleo-combat-melee-overhaul|meleeoverhaul|Combat improvement and Melee overhaul
cleo-fair-police|fairpolice|Fair Police
cleo-gang-rider|gangrider|.
cleo-ladders|ladders|Ladders - Subir escadas
cleo-player-move-head|movehead|Player Move Head
cleo-rain-audio-fix|rainaudio|Rain Audio Fix
cleo-rules-mod|rules|Rules Mod
cleo-santa-maria-pier|pier|Santa Maria Pier Extended
cleo-wind-farm|windfarm|Wind Farm
cleo-star-for-red|redlight|Star For Red
arrest-like-in-gta-4|surrender|ArrestGTAIV
cleo-injured-peds|injuredpeds|Anim de ferimento
cleo-side-missions-vcs-lcs|sidemissions|VCS&LCS Side Missions
lamppost-insects|lampinsects|Lamppost Insects
ammunation-3d-weapons|ammuweapons|."
cleo_mod() {
  local base entry pack dir d m c f
  base=$(basename "$1"); base=${base%.*}
  entry=$(printf '%s\n' "$CLEO_MODS" | grep "^$base|" | head -1 || true)
  [ -n "$entry" ] || { echo "note: $base: no install recipe yet"; return 0; }
  pack=$(echo "$entry" | cut -d'|' -f2); dir=$(echo "$entry" | cut -d'|' -f3)
  chosen "$pack" || return 0
  if ls "$CACHE"/gist-"$pack"-*.cs > /dev/null 2>&1; then return 0; fi
  d=$(unpack "$1"); m="$d/$dir"
  [ -d "$m" ] || m=$(find "$d" -mindepth 2 -maxdepth 3 -type d -name "$(basename "$dir")" | head -1)
  [ -n "$m" ] && [ -d "$m" ] || { echo "warning: $base: no folder $dir in it" >&2; return 0; }
  while IFS= read -r c; do
    (cd "$c" && find . -type f) | while IFS= read -r f; do
      mkdir -p "$OUT/asi.new/cleo/$(dirname "$f")"
      cp "$c/$f" "$OUT/asi.new/cleo/$f"
    done
  done < <(find "$m" -type d -iname cleo)
  find "$m" -type f -iname '*.cs' | { grep -v -i '/cleo/' || true; } | while IFS= read -r f; do cp "$f" "$OUT/asi.new/cleo/"; done
  textures+=("$m")
}
generic_mod() {
  local m="$1" skip="${2:-^$}" f x c base
  while IFS= read -r f; do
    base=$(basename "$f")
    echo "$base" | grep -q -i -E "$skip" && continue
    cp "$f" "work/asi/use/$base" && cp "$f" "$OUT/asi.new/$base"
    for x in "$(dirname "$f")"/*; do
      [ -f "$x" ] || continue
      case "$(basename "$x" | tr '[:upper:]' '[:lower:]')" in
        *.asi | *.dll | *.exe | *.txt | *.htm | *.html | *.md | *.url | *.png | *.jpg) continue ;;
      esac
      echo "$(basename "$x")" | grep -q -i -E "$skip" && continue
      cp "$x" "$OUT/asi.new/"
    done
  done < <(find "$m" -type f -iname '*.asi')
  while IFS= read -r f; do
    base=$(basename "$f")
    cp "$f" "work/asi/use/$base" && cp "$f" "$OUT/asi.new/$base"
    mkdir -p "$OUT/asi.new/cleo" && cp "$f" "$OUT/asi.new/cleo/$base"
  done < <(find "$m" -type f -iname '*.cleo')
  while IFS= read -r c; do
    (cd "$c" && find . -type f ! -iname '*.cleo') | while IFS= read -r f; do
      mkdir -p "$OUT/asi.new/cleo/$(dirname "$f")"
      cp "$c/$f" "$OUT/asi.new/cleo/$f"
    done
  done < <(find "$m" -type d -iname cleo)
  find "$m" -type f -iname '*.cs' | { grep -v -i '/cleo/' || true; } | while IFS= read -r f; do
    mkdir -p "$OUT/asi.new/cleo" && cp "$f" "$OUT/asi.new/cleo/"
  done
  textures+=("$m")
}
cleo_chosen() {
  local p
  for p in $(printf '%s\n' "$CLEO_MODS" | cut -d'|' -f2); do
    case ",${MACANDREAS_PACKS_ON:-}," in *",$p,"*) return 0 ;; esac
  done
  return 1
}
dir_of() {
  local f
  f=$(find "$(unpack "$1")" -iname "$2" | head -1)
  [ -n "$f" ] && dirname "$f" && return 0
  echo "warning: $(basename "$1"): no $2 in it" >&2
  return 1
}
for a in "$CACHE"/*; do
  note_installed
  [ -f "$a" ] || continue
  case "$(basename "$a" | tr '[:upper:]' '[:lower:]')" in
    gist-*.cs)
      pack=$(basename "$a" .cs); pack=${pack#gist-}; pack=${pack%-*}
      chosen "$pack" || continue
      mkdir -p "$OUT/asi.new/cleo"
      cp "$a" "$OUT/asi.new/cleo/$pack.cs"
      if [ "$pack" = rules ]; then cp packaging/Rules.ini "$OUT/asi.new/cleo/Rules.ini"; fi
      ;;
    *sfx-pack*)
      chosen sounds || continue
      src=$(find "$(unpack "$a")" -type d -name GENRL -path '*Uncompressed SFX Pack/GENRL' | head -1)
      [ -n "$src" ] || { echo "warning: $(basename "$a"): no Uncompressed SFX Pack/GENRL in it" >&2; continue; }
      sfx_dirs+=("$(dirname "$src")")
      sfx_packs+=(sounds)
      ;;
    vehicle-sound-revamped*)
      chosen vsr || continue
      src=$(find "$(unpack "$a")" -type d -name GENRL -path '*SAVSR/GENRL' | head -1)
      [ -n "$src" ] || { echo "warning: $(basename "$a"): no SAVSR/GENRL in it" >&2; continue; }
      sfx_dirs+=("$(dirname "$src")")
      sfx_packs+=(vsr)
      ;;
    ufo-photos-xbox*)
      chosen ufophotos || continue
      src=$(dir_of "$a" ufo_bar.txd) || continue
      p=work/packs/ufo-photos-xbox-files
      rm -rf "$p" && mkdir -p "$p"
      find "$src" -maxdepth 1 -type f -iname '*.txd' -exec cp {} "$p/" \;
      dff=$(find "$(unpack "$a")" -ipath '*restored pictures model/ufo_photos.dff' | head -1)
      [ -n "$dff" ] && cp "$dff" "$p/"
      textures+=("$p")
      ;;
    remastered-cj-insanity*)
      chosen cjremastered || continue
      m=$(dir_of "$a" shopping.dat) || continue
      textures+=("$(dirname "$m")")
      ;;
    *appropriate-interface*)
      d=$(unpack "$a")
      for part in menus hud map; do
        chosen "interface" && chosen "interface_$part" || continue
        p="work/packs/appropriate-interface-$part"
        rm -rf "$p" && mkdir -p "$p"
        (cd "$d" && find . -type f) | while read -r f; do
          n=$(basename "$f" | tr '[:upper:]' '[:lower:]')
          case "$n" in
            radar[0-9]*.txd) k=map ;;
            hud.txd) k=hud ;;
            *) k=menus ;;
          esac
          [ "$k" = "$part" ] || continue
          mkdir -p "$p/$(dirname "$f")"
          cp -c "$d/$f" "$p/$f" 2> /dev/null || cp "$d/$f" "$p/$f"
        done
        textures+=("$p")
      done
      ;;
    *sa-1.0-scripts*)
      ;;
    *proper-hd-models*)
      chosen graphics || continue
      textures+=("$(unpack "$a")")
      ;;
    *open-sa*)
      if chosen osa; then
        d=$(unpack "$a")
        textures+=("$(find "$d" -maxdepth 2 -type d -name OSA | head -1)")
      fi
      ;;
    *hd-kondicioner*|*hd-aircon*)
      chosen aircon || continue
      d=$(unpack "$a")
      textures+=("$(dirname "$(find "$d" -name loader.txt | head -1)")")
      ;;
    *facial-anim-fix*)
      chosen faces || continue
      d=$(unpack "$a")
      textures+=("$(dirname "$(find "$d" -iname ped.ifp | head -1)")")
      ;;
    *relit-sa*)
      chosen relit || continue
      d=$(unpack "$a")
      textures+=("$(find "$d" -maxdepth 2 -type d -iname 'reLIT - *' | head -1)")
      ;;
    *hd-skins-pack*)
      chosen skins || continue
      d=$(unpack "$a")
      textures+=("$(find "$d" -type d -name skins | head -1)")
      ;;
    silentpatchsa-*)
      chosen silentpatch || continue
      [ "$a" = "$(ls "$CACHE"/silentpatchsa-*.zip | sort -V | tail -1)" ] || continue
      asi_plugin silentpatch "$(unpack "$a")" SilentPatchSA.asi || true
      ;;
    *ginputsa*)
      chosen ginput || continue
      d=$(unpack "$a")
      plugin=$(find "$d" -type f -iname GInputSA.asi -path '*Original*' | head -1)
      asi_plugin ginput "$(dirname "${plugin:-$d/x}")" GInputSA.asi || asi_plugin ginput "$d" GInputSA.asi || true
      mkdir -p "$OUT/asi.new/models"
      find "$(dirname "${plugin:-$d/x}")" -path '*models/*' -iname '*.txd' -exec cp {} "$OUT/asi.new/models/" \;
      ;;
    cleo-v[0-9]*)
      chosen cleo || cleo_chosen || continue
      [ "$a" = "$(ls "$CACHE"/cleo-v[0-9]*.zip | sort -V | tail -1)" ] || continue
      d=$(unpack "$a")
      asi_plugin cleo "$d" CLEO.asi || continue
      src=$(dirname "$(find "$d" -type f -iname CLEO.asi | head -1)")
      mkdir -p "$OUT/asi.new/cleo/cleo_plugins"
      (cd "$src/cleo" && find . -type f) | while read -r f; do
        mkdir -p "$OUT/asi.new/cleo/$(dirname "$f")"
        cp "$src/cleo/$f" "$OUT/asi.new/cleo/$f"
        case "$f" in *.cleo) cp "$src/cleo/$f" work/asi/use/ && cp "$src/cleo/$f" "$OUT/asi.new/" ;; esac
      done
      ;;
    skygfx-*)
      chosen skygfx || continue
      [ "$a" = "$(ls "$CACHE"/skygfx-*.zip | sort -V | tail -1)" ] || continue
      d=$(unpack "$a")
      asi_plugin skygfx "$d" skygfx.asi || continue
      src=$(dirname "$(find "$d" -type f -iname skygfx.asi | head -1)")
      [ -d "$src/neo" ] && cp -R "$src/neo" "$OUT/asi.new/"
      mkdir -p "$OUT/asi.new/models" "$OUT/asi.new/data"
      [ -d "$src/models" ] && cp "$src"/models/* "$OUT/asi.new/models/"
      [ -f "$src/colorcycle.dat" ] && cp "$src/colorcycle.dat" "$OUT/asi.new/data/"
      ;;
    *rastitelnost-iz-definitive-edition* | *de-vegetation*)
      chosen vegetation || continue
      d=$(unpack "$a")
      v=$(find "$d" -type d -iname "*DE_Vegetation*" | head -1)
      textures+=("${v:-$d}")
      ;;
    multilanguages-project-*)
      lang="${MACANDREAS_LANGUAGE:-american}"
      rm -rf "$OUT/lang"
      [ "$lang" = american ] && continue
      d="work/packs/multilanguages"
      if [ ! -f "$d/text/$lang.gxt" ]; then
        rm -rf "$d" && mkdir -p "$d/zip"
        7zz x -y -plibertycity -o"$d/zip" "$a" > /dev/null
        sfx=$(find "$d/zip" -iname "*.exe" | head -1)
        python3 -I -c 'import sys
d=open(sys.argv[1],"rb").read(); i=d.find(b"Rar!\x1a\x07\x01\x00")
open(sys.argv[2],"wb").write(d[i:] if i >= 0 else b"")' "$sfx" "$d/lang.rar"
        unar -q -f -o "$d" "$d/lang.rar" > /dev/null 2>&1 || true
        found=$(find "$d" -path '*text/russian.gxt' | head -1)
        [ -n "$found" ] && mv "$(dirname "$(dirname "$found")")"/{text,models,data} "$d/" 2> /dev/null
      fi
      if [ -f "$d/text/$lang.gxt" ]; then
        mkdir -p "$OUT/lang/text" "$OUT/lang/models" "$OUT/lang/data"
        cp "$d/text/$lang.gxt" "$OUT/lang/text/american.gxt"
        cp "$d/models/fonts.txd" "$OUT/lang/models/"
        cp "$d/data/fonts.dat" "$OUT/lang/data/"
        echo "Language: $lang."
      else
        echo "warning: the language pack couldn't be opened: English stays." >&2
      fi
      ;;
    *frameratevigilante*)
      chosen framerate || continue
      [ "$fv_built" = yes ] && continue
      asi_plugin framerate "$(unpack "$a")" FramerateVigilante.SA.asi || true
      ;;
    cleo-* | arrest-like-in-gta-4*)
      cleo_mod "$a"
      ;;
    github-*.zip)
      pack=$(basename "$a" .zip); pack=${pack#github-}; pack=${pack%%-*}
      chosen "$pack" || continue
      [ "$a" = "$(ls "$CACHE/github-$pack-"*.zip | sort -V | tail -1)" ] || continue
      generic_mod "$(unpack "$a")" 'LimitAdjuster'
      ;;
    juniordjjr-*.zip)
      pack=$(basename "$a" .zip); pack=${pack#juniordjjr-}; pack=${pack%%-*}
      chosen "$pack" || continue
      [ "$a" = "$(ls "$CACHE/juniordjjr-$pack-"*.zip | sort -V | tail -1)" ] || continue
      d=$(unpack "$a")
      plugin=$(find "$d" -maxdepth 2 -type f -iname '*.asi' | head -1)
      [ -n "$plugin" ] && asi_plugin "$pack" "$(dirname "$plugin")" "$(basename "$plugin")" || true
      ;;
    cleoplus-*.cleo)
      is_chosen cleoplus || continue
      chosen cleo || cleo_chosen || continue
      [ "$a" = "$(ls "$CACHE"/cleoplus-*.cleo | sort -V | tail -1)" ] || continue
      cp "$a" "work/asi/use/CLEO+.cleo" && cp "$a" "$OUT/asi.new/CLEO+.cleo"
      mkdir -p "$OUT/asi.new/cleo" && cp "$a" "$OUT/asi.new/cleo/CLEO+.cleo"
      ;;
    plugin-aim-over-shoulder*)
      chosen aimshoulder || continue
      d=$(unpack "$a")
      asi_plugin aimshoulder "$d" imCamAim.SA.asi || continue
      find "$d" -iname aimingSets.dat -exec cp {} "$OUT/asi.new/" \;
      ;;
    plugin-open-door-anim*)
      chosen opendoor || continue
      asi_plugin opendoor "$(unpack "$a")" OpenDoorAnim.asi || true
      ;;
    plugin-vehdeform*)
      chosen vehdeform || continue
      d=$(unpack "$a")
      inner=$(find "$d" -iname 'VehDeform*.7z' | head -1)
      [ -n "$inner" ] && [ ! -d "$d/inner" ] && 7zz x -y -p123 -o"$d/inner" "$inner" > /dev/null
      asi_plugin vehdeform "$d" VehDeform.SA.asi || continue
      find "$d" -iname 'VehDeform_CFG.ini' -exec cp {} "$OUT/asi.new/" \;
      ;;
    plugin-lively-trailers*)
      chosen trailers || continue
      d=$(unpack "$a")
      asi_plugin trailers "$d" Trailers.SA.asi || continue
      textures+=("$(find "$d" -type d -name LivelyTrailers -path '*modloader*' | head -1)")
      ;;
    plugin-combat-fx-upgrade*)
      chosen combatfx || continue
      d=$(unpack "$a")
      asi_plugin combatfx "$d" EnhanceFX.asi || continue
      asi_plugin combatfx "$d" EffectLoader.asi || continue
      [ -d "$d/models" ] && mkdir -p "$OUT/asi.new/models" && cp -R "$d/models/." "$OUT/asi.new/models/"
      [ -d "$d/imfx" ] && cp -R "$d/imfx" "$OUT/asi.new/"
      ;;
    plugin-birds-update*)
      chosen birds || continue
      if scripts/build-birds.sh "$a" work/asi/built > work/asi/build-birds.log 2>&1; then
        cp work/asi/built/TheBirdsUpdate.asi work/asi/use/ && cp work/asi/built/TheBirdsUpdate.asi "$OUT/asi.new/"
        d=$(unpack "$a")
        src=$(find "$d" -maxdepth 2 -type d -name TheBirdsUpdate | head -1)
        for sub in data models; do [ -d "$src/$sub" ] && cp -R "$src/$sub" "$OUT/asi.new/"; done
      else
        echo "warning: The Birds Update couldn't be built (work/asi/build-birds.log)." >&2
      fi
      ;;
    sa-hd-movies*)
      chosen movies || continue
      textures+=("$(dirname "$(find "$(unpack "$a")" -type d -name movies | head -1)")")
      ;;
    missing-lampposts-fix*)
      chosen lampposts || continue
      textures+=("$(dirname "$(find "$(unpack "$a")" -iname loader.txt | head -1)")")
      ;;
    ls-downtown-night-windows*)
      chosen nightwindows || continue
      textures+=("$(find "$(unpack "$a")" -maxdepth 1 -type d -name Night | head -1)")
      ;;
    welcome-las-venturas-sign*)
      chosen lvsign || continue
      textures+=("$(find "$(unpack "$a")" -maxdepth 1 -type d -name 'Welcome Las Venturas' | head -1)")
      ;;
    sade-big-ear-telescope*)
      chosen telescope || continue
      textures+=("$(dirname "$(find "$(unpack "$a")" -iname des_bigtelescope.dff | head -1)")")
      ;;
    ls-lit-church*)
      chosen church || continue
      textures+=("$(find "$(unpack "$a")" -maxdepth 1 -type d -name 'LS Lit Church' | head -1)")
      ;;
    smoke-in-factory-pipes*)
      chosen factorysmoke || continue
      textures+=("$(dirname "$(find "$(unpack "$a")" -iname tubsmoke.ipl | head -1)")")
      ;;
    sa-peds-run-fix*)
      chosen pedsrun || continue
      textures+=("$(dirname "$(find "$(unpack "$a")" -iname animgrp.dat -path '*classic*' | head -1)")")
      ;;
    restored-mailboxes*)
      chosen mailboxes || continue
      m=$(dir_of "$a" ganghouse1_lax.txd) || continue
      full=$(find "$(unpack "$a")" -maxdepth 2 -type d -name 'Full ver' | head -1)
      [ -n "$full" ] || { echo "warning: $(basename "$a"): no Full ver in it" >&2; continue; }
      textures+=("$full" "$m")
      ;;
    ammunation-3d-weapons*)
      chosen ammuweapons || continue
      d=$(unpack "$a")
      g=$(find "$d" -type d -iname gta_int | head -1)
      [ -n "$g" ] && mkdir -p "$d/models" && mv "$g" "$d/models/gta_int.img"
      cleo_mod "$a"
      ;;
    hd-prop-models-collection*)
      chosen hdprops || continue
      m=$(dir_of "$a" fire_hydrant.dff) || continue
      textures+=("$m")
      ;;
    animatedac*)
      chosen animatedac || continue
      m=$(dir_of "$a" gen_roofbit2.dff) || continue
      textures+=("$m")
      ;;
    new-air-conditioners*)
      chosen newaircon || continue
      src=$(dir_of "$a" nt_aircon1_01.ifp) || continue
      p=work/packs/new-air-conditioners-lines
      rm -rf "$p" && mkdir -p "$p/gta3.img" "$p/data/maps"
      cp "$src"/* "$p/gta3.img/"
      python3 -I -c 'import os, sys
sys.path.insert(0, "scripts")
from modpack import map_sections, norm
game, mod = sys.argv[1:3]
orig = {os.path.relpath(os.path.join(r, f), game).lower(): os.path.join(r, f)
        for r, _, fs in os.walk(os.path.join(game, "data", "maps")) for f in fs}
for r, _, fs in os.walk(mod):
    for f in fs:
        if not f.lower().endswith(".ide"):
            continue
        p = os.path.join(r, f)
        o = orig.get(os.path.relpath(p, mod).lower())
        have = {n: {norm(l) for l in ls} for n, ls in (map_sections(o) if o else [])}
        for n, ls in map_sections(p):
            new = [l for l in ls if norm(l) not in have.get(n, set())]
            if new:
                sys.stdout.write("\r\n".join([n] + new + ["end", ""]))' "$GAME" "$(unpack "$a")" > "$p/data/maps/new_aircons.ide"
      printf 'IDE data\\maps\\new_aircons.ide\r\n' > "$p/loader.txt"
      textures+=("$p")
      ;;
    lamppost-insects*)
      cleo_mod "$a"
      ;;
    homeless-insects*)
      chosen homelessinsects || continue
      m=$(dir_of "$a" wmotr1.dff) || continue
      textures+=("$m")
      ;;
    project-immerse-yourself*)
      chosen immerse || continue
      m=$(dir_of "$a" stadtplaza_lae2.dff) || continue
      textures+=("$m")
      ;;
    remastered-cutscene-characters*)
      chosen cutscenechars || continue
      m=$(dir_of "$a" cesar.dff) || continue
      mkdir -p "$m/models/cutscene.img"
      find "$m" -maxdepth 1 -type f -iname 'cs*' -exec mv {} "$m/models/cutscene.img/" \;
      textures+=("$m")
      ;;
    animation-fix*)
      chosen animfix || continue
      f=$(find "$(unpack "$a")" -path '*/Animation Fix/anim/ped.ifp' ! -path '*(manual installation)*' | head -1)
      [ -n "$f" ] || { echo "warning: $(basename "$a"): no Animation Fix folder in it" >&2; continue; }
      textures+=("$(dirname "$(dirname "$f")")")
      ;;
    wind-project* | busy-pedestrians* | 90s-atmosphere-vehicle-pack*)
      echo "note: $(basename "$a"): not installed yet (scripts/make-packs.sh says why)"
      ;;
    *)
      echo "note: $(basename "$a"): no install recipe yet"
      ;;
  esac
done
note_installed
if [ ${#sfx_dirs[@]} -eq 0 ]; then
  rm -rf "$OUT/sounds"
else
  sig=$( { printf '%s\n' "${sfx_dirs[@]}"; ls -l "$CACHE"/*sfx-pack* "$CACHE"/vehicle-sound-revamped* scripts/sfxpack.py 2> /dev/null || true; } |
         shasum | cut -c1-40)
  if [ "$(cat "$OUT/sounds/.made" 2> /dev/null || true)" != "$sig" ]; then
    rm -rf "$OUT/sounds"
    python3 -I scripts/sfxpack.py "$GAME" "${sfx_dirs[@]}" "$OUT/sounds"
    echo "$sig" > "$OUT/sounds/.made"
  fi
  for p in "${sfx_packs[@]}"; do printf '%s\tsounds\n' "$p" >> work/asi/installed.tsv; done
fi
USER_MODS="$HOME/Library/Application Support/MacAndreas/Mods"
USER_MODS_OFF="|${MACANDREAS_USER_MODS_OFF:-}|"
: > "$OUT/user-mods.tsv.new"
if [ "${MACANDREAS_USER_MODS:-1}" != 0 ] && [ -d "$USER_MODS" ]; then
  for m in "$USER_MODS"/*; do
    [ -e "$m" ] || continue
    name=$(basename "$m")
    case "$USER_MODS_OFF" in
      *"|$name|"*) echo "Your mod (off): $name"; continue ;;
    esac
    if [ -d "$m" ]; then
      stamp=$(find "$m" -type f -exec stat -f %m {} + 2> /dev/null | sort -n | tail -1)
    else
      stamp=$(stat -f %m "$m")
    fi
    case "$(echo "$m" | tr '[:upper:]' '[:lower:]')" in
      *.zip | *.7z | *.rar) m=$(unpack "$m") ;;
    esac
    [ -d "$m" ] || continue
    echo "Your mod: $name"
    generic_mod "$m"
    printf '%s\t%s\n' "$name" "${stamp:-0}" >> "$OUT/user-mods.tsv.new"
  done
fi
mv "$OUT/user-mods.tsv.new" "$OUT/user-mods.tsv"

for f in "$OUT"/asi/*.asi "$OUT"/asi/*.cleo "$OUT"/asi/*.dll; do
  [ -f "$f" ] && [ ! -e "$OUT/asi.new/$(basename "$f")" ] && cp "$f" "$OUT/asi.new/"
done
true
rm -rf "$OUT/asi" && mv "$OUT/asi.new" "$OUT/asi"
if [ ${#textures[@]} -eq 0 ]; then
  rm -rf "$OUT/textures"
else
  stamp="$OUT/textures/.made"
  HD_IMG=$(ls -S dist/hd/models/*.img 2> /dev/null | head -1 || true)
  sig=$( { printf '%s\n' "${textures[@]}"; ls -l "$CACHE" $HD_IMG scripts/modpack.py 2> /dev/null; } | shasum | cut -c1-40)
  if [ "$(cat "$stamp" 2> /dev/null || true)" != "$sig" ]; then
    rm -rf "$OUT/textures"
    base=()
    [ -n "$HD_IMG" ] && base=(--img-base "$HD_IMG")
    python3 -I scripts/modpack.py "$GAME" "$OUT/textures" "${textures[@]}" ${base[@]+"${base[@]}"} --owners work/asi/textures-owners.tsv |
      grep -v '^modpack: left out'
    mkdir -p "$OUT/textures" && mv work/asi/textures-owners.tsv "$OUT/textures/.owners"
    echo "$sig" > "$stamp"
  fi
fi
{
  cat work/asi/installed.tsv
  if [ -f "$OUT/textures/.owners" ]; then
    awk -F'\t' 'NR == FNR { p[$2] = $1; next } ($1 in p) { print p[$1] "\ttextures/" $2 }' \
      work/asi/texture-packs.tsv "$OUT/textures/.owners"
  fi
} | LC_ALL=C sort -u > "$OUT/installed.tsv"
{
  printf 'off=%s;on=%s' "${MACANDREAS_PACKS_OFF:-}" "${MACANDREAS_PACKS_ON:-}"
  [ "${MACANDREAS_LANGUAGE:-american}" = american ] || printf ';lang=%s' "$MACANDREAS_LANGUAGE"
  [ -z "${MACANDREAS_MODS_SIG:-}" ] || printf ';mods=%s' "$MACANDREAS_MODS_SIG"
} > "$OUT/.choice"
echo "Packs in $OUT."
