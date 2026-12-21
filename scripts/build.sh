#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  echo "usage: scripts/build.sh <SA folder> [--exe <your .exe>] [--fast]" >&2
  exit 2
}
GAME="" EXE="" FAST=OFF
while [ $# -gt 0 ]; do
  case "$1" in
    --exe) [ $# -ge 2 ] || usage; EXE="$2"; shift 2 ;;
    --fast) FAST=ON; shift ;;
    -h|--help) usage ;;
    *) [ -z "$GAME" ] || usage; GAME="$1"; shift ;;
  esac
done
[ -n "$GAME" ] || usage
[ -d "$GAME" ] || { echo "No folder at $GAME." >&2; exit 1; }
GAME="$(cd "$GAME" && pwd)"
EXE="${EXE:-$(python3 -I scripts/exe.py "$GAME" 2> /dev/null || true)}"
[ -f "$EXE" ] || { echo "No .exe of the game in $GAME (give yours with --exe)." >&2; exit 1; }
EXE="$(cd "$(dirname "$EXE")" && pwd)/$(basename "$EXE")"

step() { printf '\n== %s\n' "$*"; }
started=$(date +%s)
awake() { /usr/bin/perl -MTime::HiRes=clock_gettime,CLOCK_UPTIME_RAW -e 'printf "%d", clock_gettime(CLOCK_UPTIME_RAW)' 2> /dev/null; }
started_awake=$(awake)

mkdir -p work
if ! mkdir work/.converting 2> /dev/null; then
  if [ -f work/.converting/pid ] && kill -0 "$(cat work/.converting/pid)" 2> /dev/null; then
    echo "A conversion is already running here (process $(cat work/.converting/pid)): wait for it to finish." >&2
    exit 1
  fi
fi
echo $$ > work/.converting/pid
trap 'rm -f work/.converting/pid; rmdir work/.converting 2> /dev/null' EXIT

step "Checking this Mac"
[ "$(uname -m)" = arm64 ] || { echo "This needs a Mac with Apple silicon." >&2; exit 1; }
xcrun --show-sdk-path > /dev/null 2>&1 || {
  echo "This needs the Xcode Command Line Tools: xcode-select --install" >&2; exit 1; }
command -v brew > /dev/null || { echo "This needs Homebrew: https://brew.sh" >&2; exit 1; }
export PATH="$(brew --prefix)/bin:$PATH" SDKROOT="$(xcrun --show-sdk-path)"
missing=""
for f in cmake ninja sdl3 freetype fontconfig llvm@22 lld xwin sevenzip unar glslang spirv-cross pkg-config ffmpeg ghidra; do
  [ -e "$(brew --prefix)/opt/$f" ] || missing="$missing $f"
done
[ -z "$missing" ] || { echo "Missing:$missing. Install them with: brew install$missing" >&2; exit 1; }
free_gb=$(df -g . | awk 'NR==2 {print $4}')
[ "$free_gb" -ge 10 ] || echo "warning: $free_gb GB free here; the build needs about 10 GB." >&2
mem_gb=$(( $(sysctl -n hw.memsize) / 1073741824 ))
cpus=$(sysctl -n hw.ncpu)
threads=${MACANDREAS_THREADS:-$cpus}
[ "$threads" -ge 1 ] 2> /dev/null || threads=$cpus
[ "$threads" -le "$cpus" ] || threads=$cpus
memory_gb=${MACANDREAS_MEMORY_GB:-$(( mem_gb - 2 ))}
[ "$memory_gb" -ge 1 ] 2> /dev/null || memory_gb=1
jobs=$threads
[ "$jobs" -le $(( memory_gb * 2 )) ] || jobs=$(( memory_gb * 2 ))
jobs=${JOBS:-$jobs}
[ "$jobs" -ge 1 ] || jobs=1
export LIFT_JOBS=$threads
echo "Apple silicon, $mem_gb GB memory, $cpus cores: translating on $threads threads, compiling $jobs files at a time."
[ "${MACANDREAS_PRIORITY:-}" = high ] && echo "High priority: ahead of other apps on every core (Compiler Settings are at their most)."

step "Checking your game"
for d in models data audio anim text; do
  [ -e "$GAME/$d" ] || { echo "$GAME has no $d: not a SA folder." >&2; exit 1; }
done
for d in ogg vorbis vorbisFile; do
  [ -f "$GAME/$d.dll" ] || { echo "$GAME has no $d.dll." >&2; exit 1; }
done
echo "Game data in $GAME, exe $EXE."

for dest in /Applications "$HOME/Applications"; do
  [ ! -d "$dest/SA.app" ] || { scripts/keep-build.sh "$dest/SA.app" clone; break; }
done

step "SwARc: the translator and the macOS runtime"
[ -d swarc/.git ] || git clone https://github.com/JTM-rootstorm/SwARc swarc
if git -C swarc apply --check -R ../patches/swarc.patch 2> /dev/null; then
  echo "SwARc is at the pinned version with this project's changes."
else
  changed=$(git -C swarc diff --name-only HEAD | sort -u)
  ours=$( { git -C swarc apply --numstat ../patches/swarc.patch
            [ ! -f swarc/.git/macandreas.patch ] || git -C swarc apply --numstat .git/macandreas.patch; } 2> /dev/null |
          cut -f3 | sort -u)
  [ -z "$(comm -23 <(printf '%s\n' "$changed") <(printf '%s\n' "$ours"))" ] || {
    echo "swarc/ has changes of its own; move it aside and run this again." >&2; exit 1; }
  made=$(comm -12 <(git -C swarc ls-files --others --exclude-standard | sort -u) <(printf '%s\n' "$ours"))
  mkdir -p work
  printf '%s\n' "$ours" | tr '\n' '\0' | xargs -0 python3 -I scripts/keep-times.py save swarc work/swarc-times.tsv
  if [ -n "$changed$made" ]; then
    echo "SwARc has an earlier version of this project's changes: updating them."
    git -C swarc diff HEAD > work/swarc-earlier.diff
    git -C swarc reset -q --hard
    printf '%s\n' "$made" | while IFS= read -r f; do [ -z "$f" ] || rm -f "swarc/$f"; done
  fi
  git -C swarc fetch -q origin
  git -C swarc checkout -q "$(cut -d' ' -f2 swarc.pin)"
  git -C swarc apply ../patches/swarc.patch
  cp patches/swarc.patch swarc/.git/macandreas.patch
  python3 -I scripts/keep-times.py restore swarc work/swarc-times.tsv && rm -f work/swarc-times.tsv
fi
mkdir -p work
(cd swarc && cmake --preset release -U 'FFMPEG*' -U 'pkgcfg_lib_FFMPEG*' -U '__pkg_config_*' &&
  ninja -C out/build/release recomp_lift) > work/swarc-build.log 2>&1 || {
  echo "Building SwARc's lifter failed: see work/swarc-build.log." >&2; exit 1; }

step "Gathering every plugin MacAndreas has"
MACANDREAS_LOCKED=1 MACANDREAS_ASI_PREPARE=1 scripts/asi-learn.sh "$GAME" "$EXE"
union=0
[ -n "$(ls work/asi/all 2> /dev/null)" ] && [ -d work/asi/all-dist ] && union=1

step "Translating the game to C++ (Ghidra's analysis takes a while, the first time)"
MACANDREAS_LOCKED=1 MACANDREAS_ASI_UNION=$union scripts/lift.sh "$GAME" "$EXE"

step "Compiling for Apple silicon (hours the first time; later, only what changed)"
scripts/build-spatialsound.sh > work/spatialsound-build.log 2>&1 ||
  echo "SpatialSound couldn't be built (work/spatialsound-build.log): the game is built without it." >&2
libraries=$(for f in sdl3 freetype fontconfig glslang spirv-cross ffmpeg; do
  echo "$f $(readlink "$(brew --prefix)/opt/$f")"
done)
if [ -f out/CMakeCache.txt ]; then
  if [ "$libraries" != "$(cat out/.libraries 2> /dev/null)" ]; then
    stale=$(ninja -C out -t deps 2> /dev/null | awk -v brew="$(brew --prefix)/" '
      /^[^ ]/ { file = $1; sub(/:$/, "", file); told = 0; next }
      !told && index($0, brew) { print "out/" file; told = 1 }')
    if [ -n "$stale" ]; then
      echo "The supporting tools were updated: $(echo "$stale" | wc -l | tr -d ' ') files are compiled again with them."
      echo "$stale" | tr '\n' '\0' | xargs -0 rm -f
    fi
    cmake -Wno-dev -Wno-deprecated -U 'FFMPEG*' -U 'pkgcfg_lib_FFMPEG*' -U '__pkg_config_*' out > /dev/null
  fi
  cmake -Wno-dev -Wno-deprecated -DMACANDREAS_FAST_BUILD="$FAST" out > /dev/null
else
  cmake -Wno-dev -Wno-deprecated -B out -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo -DMACANDREAS_FAST_BUILD="$FAST" > /dev/null
fi
echo "$libraries" > out/.libraries
caffeinate -i ninja -C out -j"$jobs" game

step "Putting the app together"
MACANDREAS_HD_SKIP=1 scripts/make-app.sh "$GAME" "$EXE"

if [ -n "$(ls work/asi/use/*.asi 2> /dev/null)" ] || [ "$union" = 1 ]; then
  step "Building the game with SilentPatch and the other plugins"
  before=$(stat -f %m out/game)
  MACANDREAS_LOCKED=1 scripts/asi-learn.sh "$GAME" "$EXE"
  [ "$(stat -f %m out/game)" = "$before" ] || MACANDREAS_HD_SKIP=1 scripts/make-app.sh "$GAME" "$EXE"
fi

mins=$(( ($(date +%s) - started) / 60 ))
now_awake=$(awake)
if [ -n "$started_awake" ] && [ -n "$now_awake" ] && [ $(( mins - (now_awake - started_awake) / 60 )) -ge 1 ]; then
  slept=$(( mins - (now_awake - started_awake) / 60 ))
  mins=$(( (now_awake - started_awake) / 60 ))
  printf '\nDone in %d min (the Mac slept %d h %d min of it): open "SA" in Applications to play.\n' "$mins" $(( slept / 60 )) $(( slept % 60 ))
else
  printf '\nDone in %d min: open "SA" in Applications to play.\n' "$mins"
fi
