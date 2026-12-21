#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
GAME="${1:?usage: scripts/upscale.sh <SA folder> [<SA.app>]}"
APP="${2:-}"
scripts/make-hd.sh "$GAME"
if [ -n "$APP" ] && [ -d "$APP/Contents/Resources" ]; then
  rm -rf "$APP/Contents/Resources/hd"
  if [ -d dist/hd ]; then
    cp -c -R dist/hd "$APP/Contents/Resources/hd" 2> /dev/null || cp -R dist/hd "$APP/Contents/Resources/hd"
  fi
  echo "In $(basename "$APP"): it plays with them now."
fi
