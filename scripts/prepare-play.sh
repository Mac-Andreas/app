#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
GAME="${1:?usage: scripts/prepare-play.sh <SA folder> [your .exe]}"
EXE="${2:-$(python3 -I scripts/exe.py "$GAME" 2> /dev/null || true)}"
while pgrep -f "scripts/asi-learn.sh" > /dev/null; do
  echo "== Waiting for the game build already running…"
  sleep 20
done
echo "== Installing the enhancements you chose…"
scripts/make-packs.sh "$GAME"
scripts/asi-learn.sh "$GAME" "$EXE"
echo "== Making SA.app again…"
MACANDREAS_PACKS_DONE=1 scripts/make-app.sh "$GAME" "$EXE"
