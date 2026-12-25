#!/bin/zsh
# Generate public demo media from the app's built-in system-app showcase.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "$PWD/build/preview.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
"build/Launchpad Plus.app/Contents/MacOS/Launchpad Plus" --render-screenshots "$tmp"
./scripts/media.sh "$tmp"
