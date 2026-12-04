#!/usr/bin/env bash
set -uo pipefail
CACHE="$1"; shift
mkdir -p "$CACHE"

pinned() {
  case ",${MACANDREAS_PACKS_PINNED:-}," in *",$1,"*) ls "$CACHE/github-$1-"*.zip > /dev/null 2>&1 ;; *) return 1 ;; esac
}

gh_mod() {
  local got ver url auth=()
  if pinned "$1"; then echo "$1: kept at the version it was reverted to."; return 0; fi
  [ -n "${GH_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $GH_TOKEN")
  got=$(curl -fsSL ${auth[@]+"${auth[@]}"} "https://api.github.com/repos/$2/releases?per_page=100" 2> /dev/null |
        python3 -I -c 'import json,re,sys
asset, tagre = re.compile(sys.argv[1]), re.compile(sys.argv[2] if len(sys.argv) > 2 else ".")
best = None
for r in json.load(sys.stdin):
    if r["draft"] or r["prerelease"] or not tagre.search(r["tag_name"]): continue
    for a in r["assets"]:
        if not asset.search(a["name"]): continue
        m = re.search(r"v?([0-9]+(?:\.[0-9]+)+)", a["name"])
        t = re.fullmatch(r"v?([0-9]+(?:\.[0-9]+)*)", r["tag_name"])
        ver = m.group(1) if m else t.group(1) if t else a["updated_at"][:10]
        key = [int(x) for x in re.findall(r"[0-9]+", ver)]
        if best is None or key > best[0]: best = (key, ver, a["browser_download_url"])
if best: print(best[1], best[2])' "$3" "${4:-.}" 2> /dev/null || true)
  [ -n "$got" ] || { echo "$1: no release found on GitHub (offline?): keeping what's cached."; return 0; }
  ver=${got%% *}; url=${got#* }
  if [ ! -f "$CACHE/github-$1-$ver.zip" ]; then
    if curl -fsSL -o "$CACHE/.github-$1.zip" "$url"; then
      rm -f "$CACHE/github-$1-"*.zip
      mv "$CACHE/.github-$1.zip" "$CACHE/github-$1-$ver.zip"
      echo "$1 $ver downloaded from GitHub."
    else
      rm -f "$CACHE/.github-$1.zip"
      echo "$1: download failed: keeping what's cached."
    fi
  fi
}

PACKS=("$@")
want() { [ ${#PACKS[@]} -eq 0 ] && return 0; local p; for p in ${PACKS[@]+"${PACKS[@]}"}; do [ "$p" = "$1" ] && return 0; done; return 1; }
want gh2dfx       && gh_mod gh2dfx ThirteenAG/III.VC.SA.IV.Project2DFX '^SA\.Project2DFX\.zip$' 'sa$'
want ghrain       && gh_mod ghrain ThirteenAG/FusionRainDroplets 'SA\.FusionRainDroplets\.zip$' 'sa$'
want ghvariations && gh_mod ghvariations ViperJohnGR/ModelVariations '^ModelVariations.*\.zip$'
want ghgangwars   && gh_mod ghgangwars CookiePLMonster/ExGangWars '^ExGangWars\.zip$'
exit 0
