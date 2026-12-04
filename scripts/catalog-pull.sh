#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL https://codeload.github.com/Mac-Andreas/mods/tar.gz/refs/heads/main -o "$tmp/mods.tgz"
tar -xzf "$tmp/mods.tgz" -C "$tmp"
src=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -1)
python3 -I "$src/check.py"
rm -rf catalog/mods
cp -R "$src/mods" catalog/mods
for f in README.md check.py; do [ -f "$src/$f" ] && cp "$src/$f" catalog/; done
echo "catalog/: $(ls catalog/mods | wc -l | tr -d ' ') mods, as Mac-Andreas/mods has them."
