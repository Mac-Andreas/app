#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
GAME="${1:?usage: scripts/make-app.sh <game folder> <your .exe>}"
EXE="${2:?usage: scripts/make-app.sh <game folder> <your .exe>}"
[ -x out/game ] || { echo "out/game isn't built yet." >&2; exit 1; }
GAME="$(cd "$GAME" && pwd)"
EXE="$(cd "$(dirname "$EXE")" && pwd)/$(basename "$EXE")"
APP="dist/SA.app"
C="$APP/Contents"
rm -rf "$APP"
mkdir -p "$C/MacOS" "$C/Frameworks" "$C/Resources/en.lproj"
RELEASE_BUILD=""
[ -f RELEASE ] && . ./RELEASE
BUILT_WITH="${MACANDREAS_BUILD:-${RELEASE_BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 0)}}"
sed -e "s/BUILD/$BUILT_WITH/" packaging/Info.plist > "$C/Info.plist"
printf 'CFBundleDisplayName = "SA";\nCFBundleName = "SA";\n' > "$C/Resources/en.lproj/InfoPlist.strings"
cp out/game "$C/MacOS/game"

declare -a queue=("$C/MacOS/game")
seen=" "
while [ ${#queue[@]} -gt 0 ]; do
  bin="${queue[0]}"; queue=("${queue[@]:1}")
  while read -r lib; do
    name="${lib#@rpath/}"
    case "$seen" in *" $name "*) continue ;; esac
    seen="$seen$name "
    src=$(find out/swarc -name "$name" -type f -o -name "$name" -type l | head -1)
    [ -n "$src" ] || { echo "$name not found in out/swarc" >&2; exit 1; }
    cp -L "$src" "$C/Frameworks/$name"
    chmod u+w "$C/Frameworks/$name"
    queue+=("$C/Frameworks/$name")
  done < <(otool -L "$bin" | awk 'NR>1 && $1 ~ /^@rpath\// {print $1}')
done

fix_rpaths() {
  local bin="$1" new="$2"
  otool -l "$bin" | awk '/LC_RPATH/{r=1} r && $1=="path"{print $2; r=0}' | while read -r p; do
    case "$p" in /opt/homebrew/*|/usr/local/*) ;; *) install_name_tool -delete_rpath "$p" "$bin" 2>/dev/null || true ;; esac
  done
  install_name_tool -add_rpath "$new" "$bin" 2>/dev/null || true
}
fix_rpaths "$C/MacOS/game" "@executable_path/../Frameworks"
for f in "$C/Frameworks"/*.dylib; do fix_rpaths "$f" "@loader_path"; done

[ "${MACANDREAS_HD_SKIP:-0}" = 1 ] ||
  scripts/make-hd.sh "$GAME" || echo "warning: the HD artwork couldn't be made; the game's own is used." >&2
[ "${MACANDREAS_PACKS_DONE:-}" = 1 ] ||
  scripts/make-packs.sh "$GAME" || echo "warning: the community packs couldn't be installed." >&2
L="$HOME/Library/Application Support/MacAndreas/game-languages"
if ls "$L"/*.json > /dev/null 2>&1; then
  python3 -I scripts/game-text-fix.py "$L"/*.json --game "$GAME" --packs dist/packs ||
    echo "warning: the game's text in other languages couldn't be corrected." >&2
fi
[ -f dist/game.icns ] && cp dist/game.icns "$C/Resources/AppIcon.icns"
for d in hd packs; do
  rm -rf "$C/Resources/$d"
  [ -d "dist/$d" ] || continue
  cp -c -R "dist/$d" "$C/Resources/$d" 2> /dev/null || cp -R "dist/$d" "$C/Resources/$d"
done

G="$C/Resources/game"
rm -rf "$G" && mkdir -p "$G"
clone() { cp -c -R "$1" "$2" 2> /dev/null || cp -R "$1" "$2"; }
for item in anim audio data models movies text ReadMe eax.dll ogg.dll vorbis.dll vorbisFile.dll vorbisHooked.dll \
            stream.ini; do
  src=$(find "$GAME" -maxdepth 1 -iname "$item" | head -1)
  [ -n "$src" ] && clone "$src" "$G/$item"
done
EXE_NAME=$(basename "$EXE")
clone "$EXE" "$G/$EXE_NAME"
echo "Your game's files in the app: $(du -sh "$G" | cut -f1 | tr -d ' ') (APFS clones where the disk allows)."

{
  echo 'GAME_DIR="$D/../Resources/game"'
  printf 'GAME_EXE="$D/../Resources/game/%s"\n' "$EXE_NAME"
  echo 'HD_DIR="$D/../Resources/hd"'
  echo 'PACKS_DIR="$D/../Resources/packs"'
  printf 'BUILT_WITH=%q\n' "$BUILT_WITH"
} > "$C/Resources/game.conf"
cat > "$C/MacOS/SA" <<'SH'
#!/bin/bash
D="$(cd "$(dirname "$0")" && pwd)"
. "$D/../Resources/game.conf"
if pgrep -f "^$D/game " > /dev/null; then
  osascript -e 'tell application id "io.github.mac-andreas.MacAndreas.game" to activate' > /dev/null 2>&1
  exit 0
fi
SETTINGS="$HOME/Library/Application Support/MacAndreas/play.env"
if [ -f "$SETTINGS" ]; then
  set -a
  . "$SETTINGS"
  set +a
fi
if [ -z "${MACANDREAS_FROM_LAUNCHER:-}" ] && [ -n "${MACANDREAS_APP:-}" ] && [ -d "$MACANDREAS_APP" ]; then
  newest=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$MACANDREAS_APP/Contents/Info.plist" 2> /dev/null || echo 0)
  if [ "${newest:-0}" -gt "${BUILT_WITH:-0}" ] 2> /dev/null; then
    open "$MACANDREAS_APP"
    exit 0
  fi
fi
[ "${SA_HD:-1}" != 0 ] && [ -d "${HD_DIR:-}" ] && export SA_HD_DIR="$HD_DIR"
[ -d "${PACKS_DIR:-}" ] && export SA_PACKS_DIR="$PACKS_DIR"
LOGS="$HOME/Library/Logs/MacAndreas"
mkdir -p "$LOGS"
L="${MACANDREAS_LAUNCHER:-}"
if [ -z "$L" ] || [ ! -x "$L" ]; then
  exec "$D/game" --game-dir "$GAME_DIR" --exe "$GAME_EXE" "$@" > "$LOGS/game.log" 2>&1
fi
"$D/game" --game-dir "$GAME_DIR" --exe "$GAME_EXE" "$@" > "$LOGS/game.log" 2>&1 &
G=$!
trap 'kill -TERM $G 2>/dev/null' TERM INT
EVERY="${MACANDREAS_SAVES_EVERY:-30}"
case "$EVERY" in '' | *[!0-9]*) EVERY=30 ;; esac
if [ "$EVERY" -gt 0 ]; then
  ( while kill -0 $G 2>/dev/null; do sleep "$EVERY"; "$L" --sync-saves up >> "$LOGS/saves.log" 2>&1; done ) &
fi
wait $G
rc=$?
"$L" --sync-saves up >> "$LOGS/saves.log" 2>&1
exit $rc
SH
chmod +x "$C/MacOS/SA"

for f in "$C/Frameworks"/*.dylib "$C/MacOS/game"; do codesign --force --sign - "$f" >/dev/null 2>&1; done
MACANDREAS_BUILD="$BUILT_WITH" scripts/stamp-app.sh "$APP"
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "Made $APP ($(du -sh "$APP" | cut -f1 | tr -d ' '))."

for dest in /Applications "$HOME/Applications"; do
  mkdir -p "$dest" 2> /dev/null || continue
  [ -w "$dest" ] || continue
  tmp="$dest/.MacAndreas-install"
  rm -rf "$tmp" && mkdir -p "$tmp"
  if mv "$APP" "$tmp/SA.app" 2> /dev/null || cp -c -R "$APP" "$tmp/SA.app" 2> /dev/null ||
    ditto "$APP" "$tmp/SA.app" 2> /dev/null; then
    [ ! -d "$dest/SA.app" ] || scripts/keep-build.sh "$dest/SA.app" move
    rm -rf "$dest/SA.app"
    mv "$tmp/SA.app" "$dest/SA.app"
    rm -rf "$tmp"
    touch "$dest/SA.app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f \
      "$dest/SA.app" 2> /dev/null || true
    echo "Installed $dest/SA.app."
    break
  fi
done
