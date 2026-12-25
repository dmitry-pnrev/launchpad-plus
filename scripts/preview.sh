#!/bin/zsh
# Generate public demo media from the app's built-in system-app showcase.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "$PWD/build/preview.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
for lang in en ru; do
    mkdir -p "$tmp/$lang"
    "build/Launchpad Plus.app/Contents/MacOS/Launchpad Plus" --render-screenshots "$tmp/$lang" -interfaceLanguage "$lang"
    ./scripts/media.sh "$tmp/$lang" "$lang"
    swift scripts/make-banner.swift "$lang"
done
