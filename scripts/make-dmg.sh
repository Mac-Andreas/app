#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
RELEASE_VERSION="" RELEASE_BUILD=""
[ -f RELEASE ] && . ./RELEASE
VERSION="${1:-${RELEASE_VERSION:-$(git describe --tags --match 'v*' --abbrev=0 2> /dev/null || echo v0.0)}}"
VERSION="${VERSION#v}"
[ -z "${1:-}" ] && [ -z "$RELEASE_VERSION" ] && [ -f publish/version.py ] && VERSION="$(python3 publish/version.py current)"
BUILD="${RELEASE_BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
STAGE="dist/dmg"
APP="$STAGE/MacAndreas.app"
C="$APP/Contents"
rm -rf "dist/dmg"
mkdir -p "$C/MacOS" "$C/Resources/project"
if [ -f publish/versions.tsv ]; then grep -v '^#' publish/versions.tsv | cut -f1,2 | tr '\t' ' ' > "$C/Resources/versions.txt"
elif [ -f VERSIONS ]; then cp VERSIONS "$C/Resources/versions.txt"; fi
if [ -f publish/version.py ]; then python3 -I publish/version.py changelog > "$C/Resources/changelog.md"
elif [ -f CHANGELOG.md ]; then cp CHANGELOG.md "$C/Resources/changelog.md"; fi
cp app/whatsnew.json "$C/Resources/whatsnew.json"

echo "Compiling the app"
clang++ -std=c++20 -fobjc-arc -O2 -arch arm64 -mmacosx-version-min=14.0 -Wall \
  app/launcher.mm -framework AppKit -framework QuartzCore -framework IOKit -framework Symbols -o "$C/MacOS/MacAndreas"
sed -e "s/VERSION/$VERSION/" -e "s/BUILD/$BUILD/" app/Info.plist > "$C/Info.plist"

echo "Drawing the icon"
ICONSET="dist/AppIcon.iconset"
rm -rf "dist/AppIcon.iconset"
swift app/make-icon.swift "$ICONSET" app/AppIcon-art.png
iconutil -c icns "$ICONSET" -o "$C/Resources/MacAndreas.icns"
rm -rf "dist/AppIcon.iconset"

echo "Adding the build kit"
for f in CMakeLists.txt swarc.pin README.md LICENSE src manifest patches scripts packaging tools languages catalog; do
  [ -e "$f" ] && cp -R "$f" "$C/Resources/project/"
done
find "$C/Resources/project" -name __pycache__ -type d -prune -exec rm -rf {} +

echo "Building the records tool"
rm -f "$C/Resources/records"
xcrun --sdk macosx swiftc -O -target arm64-apple-macos14.0 app/records.swift -o "$C/Resources/records" > dist/records-build.log 2>&1 ||
  xcrun --sdk macosx swiftc -O -D NO_MLDSA -target arm64-apple-macos14.0 app/records.swift -o "$C/Resources/records" >> dist/records-build.log 2>&1 ||
  { rm -f "$C/Resources/records"; echo "warning: the records tool not built (dist/records-build.log): runs kept unlocked."; }
[ -x "$C/Resources/records" ] && rm -f dist/records-build.log

echo "Building Apple's translator"
TRANSLATE="$C/Resources/project/tools/translate/translate"
rm -f "$TRANSLATE"
if xcrun --sdk macosx swiftc -O -parse-as-library -target arm64-apple-macos14.0 \
  tools/translate/translate.swift -o "$TRANSLATE" > dist/translate-build.log 2>&1; then
  rm -f dist/translate-build.log
else
  rm -f "$TRANSLATE"
  echo "warning: Apple's translator not built (it needs swiftc and the macOS 26 SDK; see dist/translate-build.log):"
  echo "         MacAndreas will translate with MADLAD-400 only."
fi
python3 -I scripts/launcher-strings.py > "$C/Resources/project/languages/_strings.json"
python3 -I scripts/launcher-strings.py --same > "$C/Resources/project/languages/_same.json"

MODS="$C/Resources/mods"
mkdir -p "$MODS"
bundled() {
  local n="$1" p
  while read -r p; do
    case "$p" in ''|'#'*) continue ;; esac
    case "$p" in private:*) [ "${MACANDREAS_PUBLIC:-0}" = 1 ] && continue; p=${p#private:} ;; esac
    case "$n" in $p) return 0 ;; esac
  done < packaging/bundled-mods.txt
  return 1
}
for src in prebuilt "$HOME/Library/Caches/MacAndreas/packs" "$HOME/Library/Application Support/MacAndreas/packs"; do
  [ -d "$src" ] || continue
  for f in "$src"/*; do
    [ -f "$f" ] && bundled "$(basename "$f")" || continue
    [ -e "$MODS/$(basename "$f")" ] || cp -c "$f" "$MODS/" 2> /dev/null || cp "$f" "$MODS/"
  done
done
mkdir -p "$C/Resources/project/asi-learnt"
for f in work/asi/learnt/*.txt; do [ -f "$f" ] && cp "$f" "$C/Resources/project/asi-learnt/"; done
if [ -s work/asi/patches.txt ]; then
  id=$(sed -n 's/^# asi \([0-9a-f]*\).*/\1/p' work/asi/patches.txt | head -1)
  [ -n "$id" ] && cp work/asi/patches.txt "$C/Resources/project/asi-learnt/$id.txt"
fi
for p in nightsky:NightSky rainfx:RainFX; do
  f="prebuilt/${p%%:*}-$(cut -c1-7 "packaging/${p%%:*}.pin").asi"
  [ -f "work/asi/built/${p#*:}.asi" ] && ! cmp -s "$f" "work/asi/built/${p#*:}.asi" &&
    echo "warning: $f isn't this Mac's build of ${p#*:} (work/asi/built): the learnt changes are for another." >&2
done
if [ -d work/asi/all ]; then
  union=$(python3 -I scripts/asi.py id $(ls work/asi/all/*.asi work/asi/all/*.cleo work/asi/all/*.dll 2> /dev/null | sort -f) 2> /dev/null || true)
  [ -n "$union" ] && [ -s "packaging/asi-learnt/union-$union.txt" ] ||
    echo "warning: packaging/asi-learnt has no learnt changes for this Mac's plugins (union ${union:-none}): copy work/asi/learnt/union-$union.txt there." >&2
fi
echo "Mods in the app: $(ls "$MODS" | wc -l | tr -d ' ') archives, $(du -sh "$MODS" | cut -f1)."

codesign --force --deep --sign - "$APP"
ln -s /Applications "$STAGE/Applications"
DMG="dist/MacAndreas-$VERSION.dmg"
rm -f "$DMG"
again() { local n; for n in 1 2 3 4; do "$@" && return 0; sleep $(( n * 3 )); done; "$@"; }

if [ -n "${CI:-}" ] || [ "${MACANDREAS_DMG_LAYOUT:-0}" = 1 ]; then
  mkdir -p "$STAGE/.background"
  swift app/dmg-background.swift "dist/dmg-bg.png" 1
  swift app/dmg-background.swift "dist/dmg-bg@2x.png" 2
  tiffutil -cathidpicheck "dist/dmg-bg.png" "dist/dmg-bg@2x.png" -out "$STAGE/.background/background.tiff" > /dev/null
  rm -f "dist/dmg-bg.png" "dist/dmg-bg@2x.png"
  RW="dist/MacAndreas-rw.dmg"
  rm -f "$RW"
  again hdiutil create -quiet -ov -volname "MacAndreas" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size 200m "$RW"
  MP=$(again hdiutil attach -readwrite -noverify -noautoopen "$RW" | sed -n 's|^/dev/[^[:space:]]*[[:space:]]*Apple_HFS[[:space:]]*||p' | head -1)
  laid=0
  if [ -n "$MP" ] && [ "$(basename "$MP")" = "MacAndreas" ]; then
    if osascript <<'APPLESCRIPT'
tell application "Finder"
  tell disk "MacAndreas"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    try
      set pathbar visible of container window to false
    end try
    set the bounds of container window to {200, 120, 860, 548}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 128
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "MacAndreas.app" of container window to {165, 190}
    set position of item "Applications" of container window to {495, 190}
    set extension hidden of item "MacAndreas.app" of container window to true
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
APPLESCRIPT
    then laid=1; fi
    chflags hidden "$MP/.background" 2> /dev/null || true
    sync
  else
    echo "(Another volume named MacAndreas is mounted: the .dmg gets no layout.)"
  fi
  [ -z "$MP" ] || again hdiutil detach -quiet "$MP" || hdiutil detach -quiet -force "$MP" || true
  again hdiutil convert -quiet -ov "$RW" -format UDZO -o "$DMG"
  rm -f "$RW"
  [ "$laid" = 1 ] && echo "The .dmg window: drag MacAndreas to Applications." || echo "(No Finder layout: a plain .dmg.)"
else
  again hdiutil create -quiet -ov -volname "MacAndreas" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
fi
echo "Made $DMG ($(du -h "$DMG" | cut -f1)) and $APP."
