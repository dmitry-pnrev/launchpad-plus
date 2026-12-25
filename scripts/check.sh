#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
plutil -lint Resources/Info.plist
mkdir -p .build/plus-tests
swiftc -module-cache-path "$PWD/.build/plus-tests" Sources/Launchpad/InterfaceLanguage.swift Sources/Launchpad/LegacyImport.swift tests/main.swift -o .build/check-import
.build/check-import
app="build/Launchpad Plus.app"
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == io.github.dmitry-pnrev.LaunchpadPlus ]]
archs=$(lipo -archs "$app/Contents/MacOS/Launchpad Plus")
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || { echo "Unexpected architectures: $archs" >&2; exit 1; }
codesign --verify --strict "$app"
cmp LICENSE "$app/Contents/Resources/LICENSE"
