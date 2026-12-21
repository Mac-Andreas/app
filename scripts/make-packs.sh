#!/usr/bin/env bash
set -Eeuo pipefail
trap 'echo "make-packs: stopped at line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")/.."
GAME="${1:?usage: scripts/make-packs.sh <SA folder>}"
OUT="${MACANDREAS_PACKS_OUT:-dist/packs}"
USE="${MACANDREAS_ASI_USE:-work/asi/use}"
EVERY="${MACANDREAS_PACKS_EVERY:-0}"
BOOK=work/asi
[ "$EVERY" = 1 ] && BOOK=work/asi/every
mkdir -p "$BOOK"
REPO=Mac-Andreas/app
CACHE="${MACANDREAS_PACKS_CACHE:-$HOME/Library/Caches/MacAndreas/packs}"
LOCAL="$HOME/Library/Application Support/MacAndreas/packs"
mkdir -p "$CACHE" "$OUT"

if [ -d prebuilt ]; then
  for f in prebuilt/*; do
    [ -f "$f" ] && [ "${f%.md}" = "$f" ] && ! cmp -s "$f" "$CACHE/$(basename "$f")" && cp "$f" "$CACHE/"
  done
fi
[ -d "$LOCAL" ] && find "$LOCAL" -maxdepth 1 -type f \( -iname '*.7z' -o -iname '*.zip' -o -iname '*.rar' \) \
  -exec cp -n {} "$CACHE/" \;
if [ -d "${MACANDREAS_MODS:-}" ]; then
  for f in "$MACANDREAS_MODS"/*; do
    [ -f "$f" ] && ! cmp -s "$f" "$CACHE/$(basename "$f")" && { rm -f "$CACHE/$(basename "$f")"; cp -c "$f" "$CACHE/" 2> /dev/null || cp "$f" "$CACHE/"; }
  done
fi

mkdir -p work/packs
USED="work/packs/.used"
: > "$USED"
unpack() {
  local a="$1" d
  d="work/packs/$(basename "${a%.*}")"
  basename "$d" >> "$USED"
  if [ ! -d "$d" ] || [ "$a" -nt "$d" ] || [ ! -f "$d/.unpacked" ]; then
    [ -d "$d" ] && { chmod -R u+w "$d" 2> /dev/null || true; }
    rm -rf "$d" && mkdir -p "$d"
    tar -xf "$a" -C "$d" 2> /dev/null ||
      { rm -rf "$d" && mkdir -p "$d" && 7zz x -y -plibertycity -o"$d" "$a" > /dev/null 2>&1; } ||
      { rm -rf "$d" && mkdir -p "$d" && unar -q -f -D -p libertycity -o "$d" "$a" > /dev/null; }
    chmod -R u+w "$d" 2> /dev/null || true
    : > "$d/.unpacked"
  fi
  echo "$d"
}

BC7_SIG=""
compress_textures() {
  local pack="$1" src="$2" a="$3" part="${4:-}" dst key said
  PACK_DIR="$src"
  [ "$EVERY" = 1 ] && return 0
  case ",${MACANDREAS_PACKS_UNCOMPRESSED:-}," in *",$pack,"*) return 0 ;; esac
  dst="work/packs/$(basename "${a%.*}")${part:+-$part}.bc7"
  key="$(shasum "$a" | cut -c1-40) $(cat tools/hd/hdart.mm tools/hd/bc7enc.cpp tools/hd/bc7enc.h | shasum | cut -c1-40)${part:+ $part}"
  if [ "$(cat "$dst/.bc7" 2> /dev/null || true)" != "$key" ]; then
    rm -rf "$dst" "$dst.part"
    if [ ! -x work/hd/hdart ] || [ tools/hd/hdart.mm -nt work/hd/hdart ] || [ tools/hd/bc7enc.cpp -nt work/hd/hdart ]; then
      mkdir -p work/hd
      clang++ -std=c++20 -O2 -fobjc-arc -fmodules tools/hd/hdart.mm tools/hd/bc7enc.cpp -o work/hd/hdart \
        -framework VideoToolbox -framework CoreMedia -framework CoreVideo -framework Accelerate \
        -framework ImageIO -framework UniformTypeIdentifiers -framework AppKit ||
        { echo "warning: $pack: the texture tool couldn't be built: its textures installed uncompressed." >&2; return 0; }
    fi
    if ! said=$(work/hd/hdart compress "$src" "$dst.part"); then
      rm -rf "$dst.part"
      echo "warning: $pack: its textures couldn't be compressed: installed uncompressed." >&2
      return 0
    fi
    mv "$dst.part" "$dst"
    echo "$key" > "$dst/.bc7"
    echo "$pack: textures compressed (${said#*: })"
  fi
  BC7_SIG="$BC7_SIG $pack:$key"
  PACK_DIR="$dst"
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
  budget_mb=1280
  case "${MACANDREAS_STREAM_MB:-}" in ''|*[!0-9]*) ;; *) budget_mb=$MACANDREAS_STREAM_MB ;; esac
  [ "$budget_mb" -gt 1280 ] && budget_mb=1280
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
  if [ -n "${TURN_OF:-}" ] && [ -z "${TURN_PACK:-}" ]; then
    TURN_PACK=$1
    case "$1" in ghrain | movies | cjremastered | electrica | mailboxes | wind | roundwheels | qualityobjects | vehicleretex)
      RETIRED_DOWNLOADS+=("$TURN_OF") ;;
    esac
  fi
  case "$1" in ghrain | movies | cjremastered | electrica | mailboxes | wind | roundwheels | qualityobjects | vehicleretex) return 1 ;; esac
  [ "$1" = skygfx ] && return 1
  [ "$EVERY" = 1 ] && return 0
  case ",${MACANDREAS_PACKS_OFF:-}," in *",$1,"*) return 1 ;; esac
  case "$1" in
    interface_*)
      case ",${MACANDREAS_PACKS_ON:-}," in *",$1,"* | *",interface,"*) return 0 ;; *) return 1 ;; esac ;;
    graphics | skins | sounds | faces | aircon | ginput | osa | relit | gh2dfx | ghvariations | ghgangwars | \
    lampposts | nightwindows | lvsign | telescope | church | factorysmoke | pedsrun | \
    sleepsave | carwash | dirtroads | changegear | meleeoverhaul | fairpolice | gangrider | ladders | \
    movehead | rainaudio | rules | pier | windfarm | redlight | surrender | injuredpeds | sidemissions | \
    aimshoulder | opendoor | vehdeform | trailers | livelyphysics | bulletworks | combatfx | birds | mixsets | pedfuncs | vehfuncs | realtraffic | wheeldetach | \
    localdent | glass | ragdoll | \
    ammuweapons | hdprops | animatedac | newaircon | lampinsects | homelessinsects | immerse | \
    cutscenechars | animfix | ufophotos | vsr | lighthouse | busypeds | atmos90s | rosa | \
    properfixes | modelextras | vegmix | truemenu | trueclassic)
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

if is_chosen skygfxext && ! pinned skygfx "$CACHE/skygfx-*.zip"; then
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

cleo_mods=no
case ",${MACANDREAS_PACKS_ON:-}," in *",sleepsave,"* | *",carwash,"* | *",dirtroads,"* | \
  *",changegear,"* | *",meleeoverhaul,"* | *",fairpolice,"* | *",gangrider,"* | *",ladders,"* | \
  *",movehead,"* | *",rainaudio,"* | *",rules,"* | *",pier,"* | *",windfarm,"* | *",redlight,"* | \
  *",surrender,"* | *",injuredpeds,"* | *",sidemissions,"* | *",lampinsects,"* | *",ammuweapons,"* | \
  *",lighthouse,"* | *",busypeds,"* | *",atmos90s,"*) cleo_mods=yes ;;
esac
if { chosen cleo || [ $cleo_mods = yes ]; } && ! pinned cleo "$CACHE/cleo-v[0-9]*.zip"; then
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

if { { chosen cleo && is_chosen cleoplus; } || [ $cleo_mods = yes ]; } &&
   ! pinned cleoplus "$CACHE/cleoplus-*.cleo"; then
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
for p in gh2dfx ghvariations ghgangwars ghblood; do chosen "$p" && GH_ON+=("$p"); done
[ ${#GH_ON[@]} -gt 0 ] && bash scripts/gh-mods.sh "$CACHE" "${GH_ON[@]}"

JD_ON=()
for p in mixsets pedfuncs vehfuncs realtraffic wheeldetach; do
  chosen "$p" && ! ls "$CACHE/juniordjjr-$p-"*.zip > /dev/null 2>&1 && JD_ON+=("$p")
done
mkdir -p work/asi
if [ ${#JD_ON[@]} -gt 0 ] && ! bash scripts/build-juniordjjr.sh "$CACHE" "${JD_ON[@]}" > work/asi/build-juniordjjr.log 2>&1; then
  echo "warning: ${JD_ON[*]}: not in the packs release and couldn't be built (work/asi/build-juniordjjr.log)." >&2
fi

if is_chosen modelextras && ! ls "$CACHE"/modelextras-*.zip > /dev/null 2>&1 &&
   ! bash scripts/build-modelextras.sh "$CACHE" > work/asi/build-modelextras.log 2>&1; then
  echo "warning: ModelExtras: not in the packs release and couldn't be built (work/asi/build-modelextras.log)." >&2
fi

rm -rf "$USE" "$OUT/asi.new"
mkdir -p "$USE" "$OUT/asi.new"
LAST_PACK=""
textures=()
rosa_textures=()
pf_textures=()
OSA_DIR="" OSA_PF_PATCH=""
sfx_dirs=()
sfx_packs=()
vsr_exe=
TEX_SEEN=0
: > "$BOOK"/installed.tsv
: > "$BOOK"/texture-packs.tsv
asi_files() { (cd "$OUT/asi.new" && find . -type f | sed 's|^\./||' | LC_ALL=C sort); }
asi_files > work/asi/asi-before.txt
note_installed() {
  local i
  if [ -n "$LAST_PACK" ]; then
    asi_files | LC_ALL=C comm -13 work/asi/asi-before.txt - | while IFS= read -r f; do
      printf '%s\tasi/%s\n' "$LAST_PACK" "$f"
    done >> "$BOOK"/installed.tsv
    for ((i = TEX_SEEN; i < ${#textures[@]}; i++)); do
      printf '%s\t%s\n' "$LAST_PACK" "${textures[$i]}" >> "$BOOK"/texture-packs.tsv
    done
  fi
  asi_files > work/asi/asi-before.txt
  TEX_SEEN=${#textures[@]}
  LAST_PACK=""
}
own_turn() {
  note_installed
  LAST_PACK=$1
}
asi_plugin() {
  local f
  f=$(find "$2" -type f -iname "$3" | head -1)
  [ -n "$f" ] || { echo "warning: no $3 in $(basename "$2")" >&2; return 1; }
  cp "$f" "$USE/$3"
  cp "$f" "$OUT/asi.new/$3"
  local ini="${f%.*}.ini"
  [ -f "$ini" ] && cp "$ini" "$OUT/asi.new/"
  return 0
}
carried() {
  local f="$CACHE/$1-$(cut -c1-7 "packaging/$1.pin")"
  [ -f "$f.asi" ] && { [ -z "${3:-}" ] || [ -f "$f.ini" ]; } || return 1
  mkdir -p work/asi/built
  cmp -s "$f.asi" "work/asi/built/$2" || cp "$f.asi" "work/asi/built/$2"
  [ -z "${3:-}" ] || cmp -s "$f.ini" "work/asi/built/$3" || cp "$f.ini" "work/asi/built/$3"
}

if chosen framerate; then
  own_turn framerate
  if carried highfpsfixes HighFpsFixes.asi HighFpsFixes.ini ||
     scripts/build-hff.sh work/asi/built > work/asi/build-hff.log 2>&1; then
    cp work/asi/built/HighFpsFixes.asi "$USE"/ && cp work/asi/built/HighFpsFixes.asi "$OUT/asi.new/"
    cp work/asi/built/HighFpsFixes.ini "$OUT/asi.new/"
    echo "High FPS Fixes: $(cut -c1-7 packaging/highfpsfixes.pin)."
  else
    echo "warning: High FPS Fixes couldn't be built from its source (work/asi/build-hff.log): left out." >&2
  fi
fi

if chosen nightsky; then
  own_turn nightsky
  if { [ -z "${MACANDREAS_NIGHTSKY_SRC:-}" ] && carried nightsky NightSky.asi NightSky.ini; } ||
     scripts/build-nightsky.sh work/asi/built > work/asi/build-nightsky.log 2>&1; then
    cp work/asi/built/NightSky.asi "$USE"/ && cp work/asi/built/NightSky.asi "$OUT/asi.new/"
    cp work/asi/built/NightSky.ini "$OUT/asi.new/"
    ns_txd="$CACHE/nightsky-$(cut -c1-7 packaging/nightsky.pin).txd"
    if [ -z "${MACANDREAS_NIGHTSKY_SRC:-}" ] && [ -f "${ns_txd%.txd}.asi" ]; then
      if [ -f "$ns_txd" ]; then cp "$ns_txd" work/asi/built/NightSky.txd; else rm -f work/asi/built/NightSky.txd; fi
    fi
    [ ! -f work/asi/built/NightSky.txd ] || cp work/asi/built/NightSky.txd "$OUT/asi.new/"
  else
    echo "warning: NightSky couldn't be built (work/asi/build-nightsky.log)." >&2
  fi
fi

if chosen rainfx; then
  own_turn rainfx
  if { [ -z "${MACANDREAS_RAINFX_SRC:-}" ] && carried rainfx RainFX.asi RainFX.ini; } ||
     scripts/build-rainfx.sh work/asi/built > work/asi/build-rainfx.log 2>&1; then
    cp work/asi/built/RainFX.asi "$USE"/ && cp work/asi/built/RainFX.asi "$OUT/asi.new/"
    cp work/asi/built/RainFX.ini "$OUT/asi.new/"
  else
    echo "warning: RainFX couldn't be built (work/asi/build-rainfx.log)." >&2
  fi
fi
if chosen photocamera && { [ -f packaging/photocamera.pin ] || [ -n "${MACANDREAS_PHOTOCAMERA_SRC:-}" ]; }; then
  own_turn photocamera
  if { [ -z "${MACANDREAS_PHOTOCAMERA_SRC:-}" ] && carried photocamera EnhancedPhotoCamera.asi EnhancedPhotoCamera.ini; } ||
     scripts/build-photocamera.sh work/asi/built > work/asi/build-photocamera.log 2>&1; then
    cp work/asi/built/EnhancedPhotoCamera.asi "$USE"/ && cp work/asi/built/EnhancedPhotoCamera.asi "$OUT/asi.new/"
    sed 's/^MacKeys=0/MacKeys=1/' work/asi/built/EnhancedPhotoCamera.ini > "$OUT/asi.new/EnhancedPhotoCamera.ini"
  else
    echo "warning: Enhanced Photo Camera couldn't be built (work/asi/build-photocamera.log)." >&2
  fi
fi
if chosen birds3d && { [ -f packaging/birds3d.pin ] || [ -n "${MACANDREAS_BIRDS3D_SRC:-}" ]; }; then
  own_turn birds3d
  if { [ -z "${MACANDREAS_BIRDS3D_SRC:-}" ] && carried birds3d 3DBirds.asi 3DBirds.ini; } ||
     scripts/build-birds3d.sh work/asi/built > work/asi/build-birds3d.log 2>&1; then
    cp work/asi/built/3DBirds.asi "$USE"/ && cp work/asi/built/3DBirds.asi "$OUT/asi.new/"
    cp work/asi/built/3DBirds.ini "$OUT/asi.new/"
  else
    echo "warning: 3D Birds couldn't be built (work/asi/build-birds3d.log)." >&2
  fi
fi
sgx_built=no sgx_put=no
if is_chosen skygfxext; then
  mkdir -p work/asi
  own_turn skygfxext
  if ! ls "$CACHE"/skygfx-*.zip > /dev/null 2>&1; then
    echo "warning: SkyGfx Extended needs SkyGfx's release (its textures and data files), not downloaded (offline?): not installed." >&2
  else
    [ "$(cat work/asi/built/.skygfxext-commit 2> /dev/null)" = "$(tr -d ' \n' < packaging/skygfxext.pin)" ] ||
      echo "SkyGfx Extended: building it from its source (a few minutes, once)."
    if scripts/build-skygfxext.sh work/asi/built > work/asi/build-skygfxext.log 2>&1; then
      sgx_built=yes
    else
      echo "warning: SkyGfx Extended couldn't be built (work/asi/build-skygfxext.log): not installed." >&2
    fi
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
lighthouse-pyramid-fix|lighthouse|PC/Lighthouse & Pyramid Fix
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
  local leave='^$'
  [ "$pack" = lighthouse ] && is_chosen properfixes && is_chosen rosa && leave='pyramid|pir.mide'
  while IFS= read -r c; do
    (cd "$c" && find . -type f) | while IFS= read -r f; do
      echo "$f" | grep -q -i -E "$leave" && ! echo "$f" | grep -q -i -E 'lighthouse|farol' && continue
      mkdir -p "$OUT/asi.new/cleo/$(dirname "$f")"
      cp "$c/$f" "$OUT/asi.new/cleo/$f"
    done
  done < <(find "$m" -type d -iname cleo)
  find "$m" -type f -iname '*.cs' | { grep -v -i '/cleo/' || true; } | while IFS= read -r f; do
    echo "$f" | grep -q -i -E "$leave" && ! echo "$f" | grep -q -i -E 'lighthouse|farol' && continue
    mkdir -p "$OUT/asi.new/cleo" && cp "$f" "$OUT/asi.new/cleo/"
  done
  textures+=("$m")
}
generic_mod() {
  local m="$1" skip="${2:-^$}" f x c base
  while IFS= read -r f; do
    base=$(basename "$f")
    echo "$base" | grep -q -i -E "$skip" && continue
    cp "$f" "$USE/$base" && cp "$f" "$OUT/asi.new/$base"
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
    cp "$f" "$USE/$base" && cp "$f" "$OUT/asi.new/$base"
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
  for p in $(printf '%s\n' "$CLEO_MODS" | cut -d'|' -f2) busypeds atmos90s; do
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
RETIRED_DOWNLOADS=()
for a in "$CACHE"/*; do
  note_installed
  TURN_OF="" TURN_PACK=""
  [ -f "$a" ] || continue
  TURN_OF=$a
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
      vsr_exe=$(find "$(unpack "$a")" -type f -ipath '*(Optional)/gta_sa.exe' | head -1)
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
      chosen "interface" && compress_textures interface "$d" "$a" && d="$PACK_DIR"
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
      is_chosen rosa && { echo "Proper HD Models: not with RoSA Project Evolved: left out"; continue; }
      textures+=("$(unpack "$a")")
      ;;
    *open-sa*)
      if chosen osa; then
        d=$(unpack "$a")
        osa=$(find "$d" -maxdepth 2 -type d -name OSA | head -1)
        textures+=("$osa")
        OSA_DIR=$osa
        OSA_PF_PATCH=$(find "$d" -maxdepth 2 -type d -name 'Proper Fixes + OSA' | head -1)
        if asi_plugin osa "$osa" OSAScripts.asi; then
          [ -f "$osa/OSARadar.rtd" ] && cp "$osa/OSARadar.rtd" "$OUT/asi.new/"
        fi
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
    truemenu*)
      chosen truemenu || chosen trueclassic || continue
      [ "$a" = "$(ls "$CACHE"/truemenu*.rar "$CACHE"/truemenu*.zip "$CACHE"/truemenu*.7z 2> /dev/null | sort -V | tail -1)" ] || continue
      d=$(unpack "$a")
      tm=$(find "$d" -type f -iname TrueMenuSA.txd | head -1)
      [ -n "$tm" ] || { echo "warning: $(basename "$a"): no TrueMenuSA folder in it" >&2; continue; }
      asi_plugin truemenu "$d" TrueMenuSA.asi || continue
      rm -rf "$OUT/asi.new/TrueMenuSA" && mkdir -p "$OUT/asi.new/TrueMenuSA"
      cp -R "$(dirname "$tm")/." "$OUT/asi.new/TrueMenuSA/"
      find "$OUT/asi.new/TrueMenuSA" -type f -iname '*.log' -delete
      if is_chosen trueclassic; then
        tc=$(ls "$CACHE"/true-classic*.rar "$CACHE"/true-classic*.zip "$CACHE"/true-classic*.7z 2> /dev/null | sort -V | tail -1 || true)
        if [ -n "$tc" ]; then
          t=$(unpack "$tc")
          size=2k
          [ "${MACANDREAS_HIRES_DISPLAY:-0}" = 1 ] && [ -n "$(find "$t" -type d -iname '4k main menu' | head -1)" ] && size=4k
          src=$(find "$t" -type d -iname "$size main menu" | head -1)
          src=$(dirname "$(find "${src:-$t/none}" -type f -iname TrueMenuSA.txd 2> /dev/null | head -1)")
          if [ -f "$src/TrueMenuSA.txd" ]; then
            cp "$src/TrueMenuSA.txd" "$OUT/asi.new/TrueMenuSA/"
            [ -f "$src/TrueMenuSA.ini" ] && cp "$src/TrueMenuSA.ini" "$OUT/asi.new/TrueMenuSA/"
            if [ -d "$src/slides" ]; then
              compress_textures trueclassic "$src/slides" "$tc" "$size" || true
              mkdir -p "$OUT/asi.new/TrueMenuSA/slides"
              find "$PACK_DIR" -maxdepth 1 -type f -iname '*.txd' -exec cp {} "$OUT/asi.new/TrueMenuSA/slides/" \;
            fi
            echo "True Classic: its $size set over TrueMenu's."
          else
            echo "warning: $(basename "$tc"): no $size Main Menu/TrueMenuSA in it: TrueMenu's own look" >&2
          fi
        else
          echo "warning: True Classic chosen, its download not here: TrueMenu's own look" >&2
        fi
      fi
      sed -i '' $'s/^MenuFrameRate[[:space:]]*=[^\r]*/MenuFrameRate = 0/' "$OUT/asi.new/TrueMenuSA/TrueMenuSA.ini"
      ;;
    true-classic*)
      :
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
        case "$f" in *.cleo) cp "$src/cleo/$f" "$USE"/ && cp "$src/cleo/$f" "$OUT/asi.new/" ;; esac
      done
      ;;
    skygfx-*)
      chosen skygfxext || continue
      [ $sgx_built = yes ] || continue
      [ "$a" = "$(ls "$CACHE"/skygfx-*.zip | sort -V | tail -1)" ] || continue
      d=$(unpack "$a")
      f=$(find "$d" -type f -iname skygfx.asi | head -1)
      [ -n "$f" ] || { echo "warning: no skygfx.asi in $(basename "$a")" >&2; continue; }
      src=$(dirname "$f")
      cp work/asi/built/SkyGfxExtended.asi "$USE"/ && cp work/asi/built/SkyGfxExtended.asi "$OUT/asi.new/"
      sgx_put=yes
      [ -d "$src/neo" ] && cp -R "$src/neo" "$OUT/asi.new/"
      mkdir -p "$OUT/asi.new/models" "$OUT/asi.new/data"
      [ -d "$src/models" ] && cp "$src"/models/* "$OUT/asi.new/models/"
      [ -f "$src/colorcycle.dat" ] && cp "$src/colorcycle.dat" "$OUT/asi.new/data/"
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
    nightsky-*.asi | nightsky-*.ini | nightsky-*.txd | rainfx-*.asi | rainfx-*.ini | photocamera-*.asi | photocamera-*.ini | birds3d-*.asi | birds3d-*.ini)
      ;;
    *frameratevigilante* | highfpsfixes-* | bloodstains-*)
      continue
      ;;
    cleo-* | arrest-like-in-gta-4* | lighthouse-pyramid-fix*)
      cleo_mod "$a"
      ;;
    github-*.zip)
      pack=$(basename "$a" .zip); pack=${pack#github-}; pack=${pack%%-*}
      chosen "$pack" || continue
      h=$(awk -v p="$pack" '$1 == p { print $2 }' packaging/held-mods.txt 2> /dev/null || true)
      if [ -n "$h" ] && [ -f "$CACHE/github-$pack-$h.zip" ]; then
        [ "$a" = "$CACHE/github-$pack-$h.zip" ] || continue
      else
        [ "$a" = "$(ls "$CACHE/github-$pack-"*.zip | sort -V | tail -1)" ] || continue
      fi
      generic_mod "$(unpack "$a")" 'LimitAdjuster'
      if [ "$pack" = gh2dfx ] && [ -f "$OUT/asi.new/SALodLights.ini" ]; then
        sed -i '' -E -e 's/^(LoadAllBinaryIPLs[[:space:]]*=[[:space:]]*)1/\10/' -e 's/^(PreloadLODs[[:space:]]*=[[:space:]]*)1/\10/' \
          -e 's/^((Neons|LODObjects|GenericObjects|Vegetation|TimedObjects|AllNormalObjects)DrawDistance[[:space:]]*=[[:space:]]*)[0-9.]+/\10.0/' \
          "$OUT/asi.new/SALodLights.ini"
        perl -0pi -e 's/(\[DrawDistanceChanger\]\r?\nEnable\s*=\s*)1/${1}0/' "$OUT/asi.new/SALodLights.ini"
        perl -pi -e 's/^(StaticShadowsIntensity\s*=\s*)[0-9.]+/${1}1.0/' "$OUT/asi.new/SALodLights.ini"
      fi
      if [ "$pack" = ghblood ] && [ "$(basename "$a")" = github-ghblood-1.0.zip ]; then
        if carried bloodstains BloodStains.asi ||
           scripts/build-bloodstains.sh work/asi/built > work/asi/build-bloodstains.log 2>&1; then
          cp work/asi/built/BloodStains.asi "$USE"/ && cp work/asi/built/BloodStains.asi "$OUT/asi.new/"
        else
          echo "warning: BloodStains couldn't be built (work/asi/build-bloodstains.log): as released." >&2
        fi
      fi
      if [ "$pack" = ghblood ] && [ -f "$OUT/asi.new/BloodStains.ini" ]; then
        sed -i '' -e 's/^MaskSize=.*/MaskSize=128/' -e 's/^MaxBloodyPeds=.*/MaxBloodyPeds=12/' "$OUT/asi.new/BloodStains.ini"
      fi
      ;;
    juniordjjr-*.zip)
      pack=$(basename "$a" .zip); pack=${pack#juniordjjr-}; pack=${pack%%-*}
      chosen "$pack" || continue
      [ "$a" = "$(ls "$CACHE/juniordjjr-$pack-"*.zip | sort -V | tail -1)" ] || continue
      d=$(unpack "$a")
      plugin=$(find "$d" -maxdepth 2 -type f -iname '*.asi' | head -1)
      [ -n "$plugin" ] && asi_plugin "$pack" "$(dirname "$plugin")" "$(basename "$plugin")" || true
      ;;
    modelextras-*.zip)
      chosen modelextras || continue
      [ "$a" = "$(ls "$CACHE"/modelextras-*.zip | sort -V | tail -1)" ] || continue
      d=$(unpack "$a")
      asi_plugin modelextras "$d" ModelExtras.asi || continue
      [ -d "$d/ModelExtras" ] && cp -R "$d/ModelExtras" "$OUT/asi.new/"
      [ -f "$OUT/asi.new/ModelExtras.ini" ] && sed -i '' -E \
        -e 's/^(ModLoaderData[[:space:]]*=[[:space:]]*)1/\10/' \
        -e 's/^(EnableLiveReload[[:space:]]*=[[:space:]]*)1/\10/' \
        -e 's/^(FogLightKey[[:space:]]*=[[:space:]]*)0x4A/\10x55/' \
        -e 's/^(RollbackBedToggleKey[[:space:]]*=[[:space:]]*)0x4B/\10x4D/' \
        -e 's/^(SirenLightKey[[:space:]]*=[[:space:]]*)0x4C/\10x4F/' \
        -e 's/^(SpotLightKey[[:space:]]*=[[:space:]]*)0x42/\10x50/' \
        "$OUT/asi.new/ModelExtras.ini"
      ;;
    cleoplus-*.cleo)
      is_chosen cleoplus || cleo_chosen || continue
      chosen cleo || cleo_chosen || continue
      [ "$a" = "$(ls "$CACHE"/cleoplus-*.cleo | sort -V | tail -1)" ] || continue
      cp "$a" "$USE/CLEO+.cleo" && cp "$a" "$OUT/asi.new/CLEO+.cleo"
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
    ragdoll-bullet-physics*)
      chosen ragdoll || continue
      d=$(unpack "$a")
      f=$(find "$d" -type f -iname 'RagDoll_physics.bin' | head -1)
      [ -n "$f" ] || { echo "warning: no RagDoll_physics.bin in $(basename "$a")" >&2; continue; }
      cp "$f" "$USE/RagDoll_physics.asi"
      cp "$f" "$OUT/asi.new/RagDoll_physics.asi"
      find "$d" -type f -iname 'RagDoll_physics.ini' -exec cp {} "$OUT/asi.new/" \;
      [ -f "$OUT/asi.new/RagDoll_physics.ini" ] &&
        sed -i '' -e 's/^iNumSubsteps *= *[0-9]*/iNumSubsteps = 3/' "$OUT/asi.new/RagDoll_physics.ini"
      mkdir -p "$OUT/asi.new/cleo"
      while IFS= read -r c; do
        n=$(basename "$c"); n=${n##*\\}
        case "$n" in *FrameAdjust*) continue ;; esac
        cp "$c" "$OUT/asi.new/cleo/$n"
      done < <(find "$d" -type f -iname '*.cs')
      ;;
    localdent*)
      chosen localdent || continue
      asi_plugin localdent "$(unpack "$a")" LocalDent.asi || continue
      ;;
    dynamic-vehicle-glass*)
      chosen glass || continue
      asi_plugin glass "$(unpack "$a")" DynamicVehicleGlass.asi || continue
      [ -f "$OUT/asi.new/DynamicVehicleGlass.ini" ] &&
        sed -i '' -e 's/^LogLevel *=.*/LogLevel = 0/' "$OUT/asi.new/DynamicVehicleGlass.ini"
      ;;
    plugin-lively-trailers*)
      chosen trailers || continue
      d=$(unpack "$a")
      asi_plugin trailers "$d" Trailers.SA.asi || continue
      textures+=("$(find "$d" -type d -name LivelyTrailers -path '*modloader*' | head -1)")
      ;;
    lively-vehicle-physics*)
      chosen livelyphysics || continue
      asi_plugin livelyphysics "$(unpack "$a")" LivelyVehiclePhysics.asi || continue
      [ -f "$OUT/asi.new/LivelyVehiclePhysics.ini" ] &&
        sed -i '' -e 's/^BreakableGlass *=.*/BreakableGlass=0/' "$OUT/asi.new/LivelyVehiclePhysics.ini"
      ;;
    bulletworks*)
      chosen bulletworks || continue
      d=$(unpack "$a")
      asi_plugin bulletworks "$d" BulletWorks.asi || continue
      for f in bullet_holes.txd bullet_casings.dff bullet_casings.txd; do
        find "$d" -iname "$f" -exec cp {} "$OUT/asi.new/" \;
      done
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
        cp work/asi/built/TheBirdsUpdate.asi "$USE"/ && cp work/asi/built/TheBirdsUpdate.asi "$OUT/asi.new/"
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
    electrica-poles-n-wires*)
      chosen electrica || continue
      textures+=("$(find "$(unpack "$a")" -maxdepth 1 -type d -iname 'ELECTRICA*' | head -1)")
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
    proper-fixes*)
      chosen properfixes || continue
      d=$(unpack "$a")
      asi_plugin properfixes "$d" ProperFixes.asi || continue
      [ "$EVERY" = 1 ] && continue
      is_chosen rosa || { echo "warning: Proper Fixes (for RoSA Evolved) needs RoSA Project Evolved: not installed." >&2; rm -f "$USE/ProperFixes.asi" "$OUT/asi.new/ProperFixes.asi"; continue; }
      [ $sgx_built = yes ] || { echo "warning: Proper Fixes needs SkyGfx Extended (its building pipeline; its plugin stops the game's start to say so): not installed." >&2; rm -f "$USE/ProperFixes.asi" "$OUT/asi.new/ProperFixes.asi"; continue; }
      m=$(dirname "$(find "$d" -type f -name ProperFixes.asi | head -1)")
      pf_textures=("$m")
      for p in "${pf_textures[@]}"; do printf 'properfixes\t%s\n' "$p" >> "$BOOK"/texture-packs.tsv; done
      ;;
    v-vegetation-mix*)
      chosen vegmix || continue
      [ "$EVERY" = 1 ] && continue
      [ $sgx_built = yes ] || { echo "warning: V Vegetation Mix needs SkyGfx Extended (its trees' wind: see-through without it): not installed." >&2; continue; }
      is_chosen properfixes || { echo "warning: V Vegetation Mix needs Proper Fixes (made for its models and their textures): not installed." >&2; continue; }
      d=$(unpack "$a")
      [ -d "$d/V Vegetation Mix/gta3.img" ] || { echo "warning: $(basename "$a"): no V Vegetation Mix/gta3.img in it" >&2; continue; }
      compress_textures vegmix "$d" "$a" && d="$PACK_DIR"
      textures+=("$d/V Vegetation Mix")
      l=$(find "$d" -path '*LOD Veg for Proper Fixes*' -iname LODvegetation.txd | head -1)
      [ -n "$l" ] && textures+=("$(dirname "$(dirname "$l")")")
      ;;
    rosa-project-evolved*)
      chosen rosa || continue
      [ "$EVERY" = 1 ] && continue
      case ",${MACANDREAS_PACKS_UNCOMPRESSED:-}," in
        *",rosa,"*) d=$(unpack "$a") ;;
        *)
          full="work/packs/$(basename "${a%.*}")"
          red="$full.reduced"
          basename "$full" >> "$USED"
          key="$(stat -f '%z %m' "$a") $(shasum scripts/txd-reduce.py | cut -c1-40)"
          d="$full"
          if [ "$(cat "$red/.reduced" 2> /dev/null || true)" != "$key" ]; then
            d=$(unpack "$a")
            rm -rf "${red:?}" "${red:?}.part"
            mkdir -p "$red.part"
            if cp -c -R "$d/modloader" "$red.part/" &&
               find "$red.part" -type f -iname '*.img' -print0 | xargs -0 python3 -I scripts/txd-reduce.py |
                 sed 's|^txd-reduce: .*/|RoSA Project Evolved, reduced: |'; then
              echo "$key" > "$red.part/.reduced"
              mv "$red.part" "$red"
            else
              rm -rf "${red:?}.part"
              echo "warning: RoSA Project Evolved: its textures couldn't be reduced: installed as they come." >&2
            fi
          fi
          if [ -f "$red/.reduced" ]; then
            BC7_SIG="$BC7_SIG rosa:$key"
            d="$red"
            if [ -d "$full" ]; then chmod -R u+w "$full" 2> /dev/null || true; rm -rf "${full:?}"; fi
          elif [ ! -d "$d/modloader" ]; then
            d=$(unpack "$a")
          fi
          ;;
      esac
      r="$d/modloader/RoSA Project Evolved"
      n=0
      for p in "$r"/*Exterior/Files "$r"/*Interior/Files "$r"/*Cutscene/Files; do
        [ -d "$p" ] && rosa_textures+=("$p") && n=$((n + 1))
      done
      [ "$n" = 3 ] || { echo "warning: $(basename "$a"): not RoSA Project Evolved's folders in it" >&2; rosa_textures=(); continue; }
      if is_chosen cjremastered; then
        echo "RoSA Project Evolved: its CJ (Proper Player Retex) left out: Remastered CJ's is the one"
      elif [ -d "$d/modloader/Proper Player Retex" ]; then
        rosa_textures+=("$d/modloader/Proper Player Retex")
      fi
      for p in "${rosa_textures[@]}"; do printf 'rosa\t%s\n' "$p" >> "$BOOK"/texture-packs.tsv; done
      ;;
    round-wheels-for-vehicles*)
      chosen roundwheels || continue
      d=$(unpack "$a")
      m="$d.models"
      rm -rf "${m:?}" && mkdir -p "$m"
      leave='forklift|sanchez'
      is_chosen atmos90s && leave="$leave|bf400|copbike|faggio|fcr900|freeway|nrg500|pcj600|pizzaboy|quad|wayfarer|wheel_[a-z]+[0-9]"
      is_chosen cjremastered && leave="$leave|coach"
      find "$d" -type f -iname '*.dff' | while IFS= read -r f; do
        basename "$f" | grep -q -i -E "^($leave)\.dff$" || cp "$f" "$m/"
      done
      textures+=("$m")
      ;;
    hd-prop-models-collection*)
      chosen hdprops || continue
      d=$(unpack "$a")
      n=0
      while IFS= read -r m; do textures+=("$m"); n=$((n + 1)); done < <(
        find "$d" -type f \( -iname '*.dff' -o -iname '*.txd' \) -exec dirname {} \; | sort -u)
      [ "$n" -gt 0 ] || { echo "warning: $(basename "$a"): no models in it" >&2; continue; }
      ;;
    quality-objects*)
      chosen qualityobjects || continue
      is_chosen rosa && { echo "Quality Objects: not with RoSA Project Evolved (it has all its files): left out"; continue; }
      m=$(dir_of "$a" barrel1.dff) || continue
      p=work/packs/quality-objects-install
      rm -rf "${p:?}" && mkdir -p "$p"
      leave='-'
      is_chosen hdprops && leave='fire_hydrant\.dff|dynhydrent\.txd|woodpanels\.txd'
      find "$m" -maxdepth 1 -type f \( -iname '*.dff' -o -iname '*.txd' \) | while IFS= read -r f; do
        basename "$f" | grep -q -i -E "^($leave)$" || cp -c "$f" "$p/" 2> /dev/null || cp "$f" "$p/"
      done
      g=$(find "$GAME" -maxdepth 2 -ipath '*/models/gta3.img' | head -1)
      if [ -f "$p/cgo_barx.txd" ] && ! python3 -I scripts/txd-merge.py "$p/cgo_barx.txd" "$g:cgo_barx.txd"; then
        echo "warning: Quality Objects: the barrels' textures couldn't be merged: its kb_barrel left out." >&2
        rm -f "$p/cgo_barx.txd" "$p/kb_barrel.dff"
      fi
      textures+=("$p")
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
    busy-pedestrians*)
      chosen busypeds || continue
      m=$(dir_of "$a" PedEventsMod.ifp) || continue
      for c in "$m/Busy Pedestrians/cleo" "$m/Settings/cleo"; do
        [ -d "$c" ] || continue
        (cd "$c" && find . -type f ! -iname '*.txt') | while IFS= read -r f; do
          mkdir -p "$OUT/asi.new/cleo/$(dirname "$f")" && cp "$c/$f" "$OUT/asi.new/cleo/$f"
        done
      done
      for sub in ModelsQ SQ M GM QA; do
        [ -d "$m/Busy Pedestrians/$sub" ] || continue
        cp -cR "$m/Busy Pedestrians/$sub" "$OUT/asi.new/" 2> /dev/null || cp -R "$m/Busy Pedestrians/$sub" "$OUT/asi.new/"
      done
      p=work/packs/busy-pedestrians-lines
      rm -rf "$p" && mkdir -p "$p/data/maps"
      cp "$m/PedEventsMod.ifp" "$p/"
      { printf 'peds\r\n'
        tr -d '\r' < "$m/Busy Pedestrians/Postal Workers/PedIDs.txt" | grep -E '^ *[0-9]+ *,' | sed 's/$/\r/'
        printf 'end\r\n'; } > "$p/data/maps/busypeds.ide"
      printf 'IDE data\\maps\\busypeds.ide\r\n' > "$p/loader.txt"
      textures+=("$m/Busy Pedestrians/Postal Workers" "$m/Animated Movie Theater" "$p")
      ;;
    90s-atmosphere-vehicle-pack*)
      chosen atmos90s || continue
      is_chosen vehfuncs || { echo "warning: 90s Atmosphere Vehicle Pack needs VehFuncs (its cars' moving parts): not installed." >&2; continue; }
      m=$(dir_of "$a" admiral.txt) || continue
      m=$(dirname "$(dirname "$(dirname "$m")")")
      p=work/packs/90s-atmosphere-lines
      rm -rf "$p" && mkdir -p "$p"
      python3 -I scripts/readme-lines.py "$GAME" "$p" "$m" --base "$m/WUYC (+ added tuning parts)" > work/asi/readme-lines-90s.log
      while IFS= read -r f; do textures+=("$f"); done < <(find "$m" -mindepth 1 -maxdepth 1 -type d ! -name '.*' ! -name 'ECG*' | LC_ALL=C sort)
      textures+=("$m/ECG - Enhanced Classic Graphics - Vehicle/HD" "$p")
      if true; then
        while IFS= read -r c; do
          (cd "$c" && find . -type f) | while IFS= read -r f; do
            mkdir -p "$OUT/asi.new/cleo/$(dirname "$f")" && cp "$c/$f" "$OUT/asi.new/cleo/$f"
          done
        done < <(find "$m" -type d -iname cleo ! -path '*/.*')
      fi
      ;;
    *)
      echo "note: $(basename "$a"): no install recipe yet"
      ;;
  esac
done
TURN_OF=""
note_installed
if [ $sgx_built = yes ] && [ $sgx_put = no ]; then
  echo "warning: SkyGfx Extended: SkyGfx's release has no skygfx.asi and its files: not installed." >&2
fi
if [ ${#pf_textures[@]} -gt 0 ] && [ ${#rosa_textures[@]} -eq 0 ]; then
  echo "warning: Proper Fixes (for RoSA Evolved) needs RoSA Project Evolved, not here: not installed." >&2
  pf_textures=()
  rm -f "$USE/ProperFixes.asi" "$OUT/asi.new/ProperFixes.asi"
fi
if [ ${#pf_textures[@]} -gt 0 ] && [ -n "$OSA_PF_PATCH" ]; then
  t=()
  for p in ${textures[@]+"${textures[@]}"}; do
    t+=("$p")
    [ "$p" = "$OSA_DIR" ] && t+=("$OSA_PF_PATCH")
  done
  textures=("${t[@]}")
  printf 'osa\t%s\n' "$OSA_PF_PATCH" >> "$BOOK"/texture-packs.tsv
fi
textures=(${rosa_textures[@]+"${rosa_textures[@]}"} ${pf_textures[@]+"${pf_textures[@]}"} ${textures[@]+"${textures[@]}"})
dirs_of() { awk -F'\t' -v p="$1" '$1 == p { print $2 }' "$BOOK"/texture-packs.tsv; }
put_after() {
  local t=() p
  for p in "${textures[@]}"; do
    t+=("$p")
    [ "$p" = "$1" ] && t+=("$2")
  done
  textures=("${t[@]}")
}
MERGED=work/packs/merged
rm -rf "${MERGED:?}"
lt=$(dirs_of trailers | head -1)
if [ -n "$lt" ] && [ ${#pf_textures[@]} -gt 0 ] &&
   python3 -I scripts/modmerge.py maps "$GAME" "$MERGED/trailers" "${pf_textures[@]}" -- "$lt"; then
  put_after "$lt" "$MERGED/trailers"
  printf 'trailers\t%s\n' "$MERGED/trailers" >> "$BOOK"/texture-packs.tsv
fi
im=$(dirs_of immerse | head -1)
if [ -n "$im" ]; then
  targets=()
  while IFS= read -r d; do targets+=("$d"); done < <(dirs_of osa)
  targets+=(${pf_textures[@]+"${pf_textures[@]}"})
  if [ ${#targets[@]} -gt 0 ] &&
     python3 -I scripts/modmerge.py recolour "$GAME" "$MERGED/immerse" "$im" -- "${targets[@]}"; then
    put_after "$im" "$MERGED/immerse"
    printf 'immerse\t%s\n' "$MERGED/immerse" >> "$BOOK"/texture-packs.tsv
  fi
fi
af=$(dirs_of animfix | head -1)
fa=$(dirs_of faces | head -1)
if [ -n "$af" ] && [ -n "$fa" ] && python3 -I scripts/modmerge.py anims "$GAME" "$MERGED/anims" "$af" -- "$fa"; then
  put_after "$fa" "$MERGED/anims"
  printf 'faces\t%s\n' "$MERGED/anims" >> "$BOOK"/texture-packs.tsv
fi
hi=$(dirs_of homelessinsects | head -1)
sk=$(dirs_of skins | head -1)
if [ -n "$hi" ] && [ -n "$sk" ] && python3 -I scripts/modmerge.py effects "$MERGED/insects" "$hi" -- "$sk"; then
  put_after "$hi" "$MERGED/insects"
  printf 'homelessinsects\t%s\n' "$MERGED/insects" >> "$BOOK"/texture-packs.tsv
fi
if [ ${#sfx_dirs[@]} -eq 0 ] || [ "$EVERY" = 1 ]; then
  rm -rf "$OUT/sounds"
else
  sig=$( { printf '%s\n' "${sfx_dirs[@]}"; ls -l "$CACHE"/*sfx-pack* "$CACHE"/vehicle-sound-revamped* scripts/sfxpack.py 2> /dev/null || true; } |
         shasum | cut -c1-40)
  if [ "$(cat "$OUT/sounds/.made" 2> /dev/null || true)" != "$sig" ]; then
    rm -rf "$OUT/sounds"
    python3 -I scripts/sfxpack.py "$GAME" "${sfx_dirs[@]}" "$OUT/sounds"
    echo "$sig" > "$OUT/sounds/.made"
  fi
  rm -f "$OUT/sounds/vehicle-audio.bin"
  if [ -n "$vsr_exe" ]; then
    python3 -I scripts/vehicle-audio.py "$vsr_exe" "$OUT/sounds/vehicle-audio.bin" ||
      echo "warning: Vehicle Sound Revamped: its vehicles keep the game's own choice of engine sounds." >&2
  fi
  for p in "${sfx_packs[@]}"; do printf '%s\tsounds\n' "$p" >> "$BOOK"/installed.tsv; done
fi
USER_MODS="$GAME/modloader"
USER_MODS_OLD="$HOME/Library/Application Support/MacAndreas/Mods"
USER_MODS_OFF="|${MACANDREAS_USER_MODS_OFF:-}|"
[ "$EVERY" = 1 ] && USER_MODS_OFF="||"
: > "$OUT/user-mods.tsv.new"
if [ "${MACANDREAS_USER_MODS:-1}" != 0 ] && { [ -d "$USER_MODS" ] || [ -d "$USER_MODS_OLD" ]; }; then
  for m in "$USER_MODS"/* "$USER_MODS_OLD"/*; do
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

rm -rf "$OUT/asi" && mv "$OUT/asi.new" "$OUT/asi"
if [ ${#textures[@]} -eq 0 ] || [ "$EVERY" = 1 ]; then
  rm -rf "$OUT/textures"
else
  stamp="$OUT/textures/.made"
  HD_IMG=$(ls -S dist/hd/models/*.img 2> /dev/null | head -1 || true)
  TXD_DEFER="osa ufophotos hdprops trailers"
  order=()
  if [ ${#rosa_textures[@]} -gt 0 ]; then
    for p in "${rosa_textures[@]}"; do order+=(--prefer-dir "$p"); done
    order+=(--keep-tex ufo_pics1 --keep-tex ufo_pics2)
    while IFS=$'\t' read -r pk dir; do
      case " $TXD_DEFER " in *" $pk "*) order+=(--defer-dir "$dir") ;; esac
    done < "$BOOK"/texture-packs.tsv
  fi
  choices_tsv="$BOOK/file-choices.tsv"
  printf '%s' "${MACANDREAS_FILE_CHOICES:-}" | tr '|' '\n' | while IFS='=' read -r path pack; do
    [ -n "$path" ] && [ -n "$pack" ] || continue
    dirs_of "$pack" | while IFS= read -r dir; do printf '%s\t%s\n' "$path" "$dir"; done
  done > "$choices_tsv"
  favour=${MACANDREAS_FAVOUR:-balanced}
  case "$favour" in quality|performance) ;; *) favour=balanced ;; esac
  sig=$( { printf '%s\n' "${textures[@]}" "$BC7_SIG" "$TXD_DEFER" ufo_pics "$favour"; cat "$choices_tsv"; ls -l "$CACHE" $HD_IMG scripts/modpack.py scripts/modmerge.py 2> /dev/null; } | shasum | cut -c1-40)
  if [ "$(cat "$stamp" 2> /dev/null || true)" != "$sig" ]; then
    rm -rf "$OUT/textures"
    base=()
    [ -n "$HD_IMG" ] && base=(--img-base "$HD_IMG")
    python3 -I scripts/modpack.py "$GAME" "$OUT/textures" "${textures[@]}" ${base[@]+"${base[@]}"} ${order[@]+"${order[@]}"} \
      --choices "$choices_tsv" --favour "$favour" \
      --owners work/asi/textures-owners.tsv --replaced work/asi/textures-replaced.tsv |
      grep -v '^modpack: left out'
    mkdir -p "$OUT/textures" && mv work/asi/textures-owners.tsv "$OUT/textures/.owners"
    [ -f work/asi/textures-replaced.tsv ] && mv work/asi/textures-replaced.tsv "$OUT/textures/.replaced"
    echo "$sig" > "$stamp"
  fi
fi
{
  cat "$BOOK"/installed.tsv
  if [ -f "$OUT/textures/.owners" ]; then
    awk -F'\t' 'NR == FNR { p[$2] = $1; next } ($1 in p) { print p[$1] "\ttextures/" $2 }' \
      "$BOOK"/texture-packs.tsv "$OUT/textures/.owners"
  fi
} | LC_ALL=C sort -u > "$OUT/installed.tsv"
if [ -f "$OUT/textures/.replaced" ]; then
  python3 -I -c '
import sys
packs = {}
for line in open(sys.argv[1], encoding="utf-8"):
    p = line.rstrip("\n").split("\t")
    if len(p) == 2:
        packs[p[1]] = p[0]
out = open(sys.argv[3], "w", encoding="utf-8")
for line in open(sys.argv[2], encoding="utf-8"):
    c = line.rstrip("\n").split("\t")
    for i in range(2, len(c), 2):
        c[i] = packs.get(c[i], c[i].rstrip("/").split("/")[-1])
    out.write("\t".join(c) + "\n")
' "$BOOK"/texture-packs.tsv "$OUT/textures/.replaced" "$OUT/replaced.tsv"
fi
{
  printf 'off=%s;on=%s' "${MACANDREAS_PACKS_OFF:-}" "${MACANDREAS_PACKS_ON:-}"
  [ "${MACANDREAS_LANGUAGE:-american}" = american ] || printf ';lang=%s' "$MACANDREAS_LANGUAGE"
  [ -z "${MACANDREAS_MODS_SIG:-}" ] || printf ';mods=%s' "$MACANDREAS_MODS_SIG"
  [ -z "${MACANDREAS_PACKS_UNCOMPRESSED:-}" ] || printf ';raw=%s' "$MACANDREAS_PACKS_UNCOMPRESSED"
  case "${MACANDREAS_FAVOUR:-}" in quality|performance) printf ';favour=%s' "$MACANDREAS_FAVOUR" ;; esac
  [ -z "${MACANDREAS_FILES_SIG:-}" ] || printf ';files=%s' "$MACANDREAS_FILES_SIG"
} > "$OUT/.choice"
prune_unpacked() {
  local e base
  for e in work/packs/*; do
    [ -d "$e" ] || continue
    base=$(basename "$e")
    base=${base%.bc7}; base=${base%.reduced}; base=${base%.models}
    grep -qxF "$base" "$USED" && continue
    [ -f "work/packs/$base/.unpacked" ] || [ -f "$e/.unpacked" ] || [ "$base" != "$(basename "$e")" ] || continue
    chmod -R u+w "$e" 2> /dev/null || true
    rm -rf "${e:?}"
  done
}
retired_downloads() {
  local f
  for f in ${RETIRED_DOWNLOADS[@]+"${RETIRED_DOWNLOADS[@]}"}; do
    case "$f" in "$CACHE"/skygfx-*) continue ;; esac
    case "$f" in "$CACHE"/*) rm -f "$f" && echo "Deleted $(basename "$f") (a mod MacAndreas no longer has)." ;; esac
  done
}
if [ "$EVERY" != 1 ] && [ -z "${MACANDREAS_PACKS_OUT:-}" ]; then retired_downloads; prune_unpacked; fi
echo "Packs in $OUT."
