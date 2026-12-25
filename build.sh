#!/bin/zsh
# Local universal build. No upload, installation or signing identity discovery.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
    ""|--install|--dmg) ;;
    *) echo "Usage: ./build.sh [--install|--dmg]" >&2; exit 2 ;;
esac

APP="build/Launchpad Plus.app"
export MACOSX_DEPLOYMENT_TARGET=26.0
mkdir -p build .build/plus-clang .build/local-cache/swift
export CLANG_MODULE_CACHE_PATH="$PWD/.build/plus-clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/local-cache/swift"
STAGE=$(mktemp -d "$PWD/build/plus.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
CONTENTS="$STAGE/Launchpad Plus.app/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
for arch in arm64 x86_64; do
    args=(-c release --arch "$arch" --cache-path "$PWD/.build/local-cache/swiftpm")
    swift build "${args[@]}"
    bin=$(swift build "${args[@]}" --show-bin-path)
    cp "$bin/Launchpad" "$STAGE/$arch"
done
lipo -create "$STAGE/arm64" "$STAGE/x86_64" -output "$CONTENTS/MacOS/Launchpad Plus"
archs=$(lipo -archs "$CONTENTS/MacOS/Launchpad Plus")
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || { echo "Unexpected architectures: $archs" >&2; exit 1; }
cp Resources/Info.plist "$CONTENTS/"
cp LICENSE "$CONTENTS/Resources/"
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" scripts/make-icon.swift "$STAGE/AppIcon.iconset"
iconutil -c icns "$STAGE/AppIcon.iconset" -o "$CONTENTS/Resources/AppIcon.icns"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$STAGE/Launchpad Plus.app"
else
    codesign --force --sign - "$STAGE/Launchpad Plus.app"
fi
codesign --verify --strict "$STAGE/Launchpad Plus.app"
rm -rf "$APP"
mv "$STAGE/Launchpad Plus.app" "$APP"
echo "Built $APP"
case "${1:-}" in
--install)
    if [[ -e "/Applications/Launchpad Plus.app" ]]; then
        echo "Close Launchpad Plus and replace its app in Applications using Finder." >&2
        exit 1
    fi
    ditto "$APP" "/Applications/Launchpad Plus.app"
    open "/Applications/Launchpad Plus.app"
    ;;
--dmg)
    version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
    dmg="build/Launchpad-Plus-$version.dmg"
    mkdir "$STAGE/disk"
    ditto "$APP" "$STAGE/disk/Launchpad Plus.app"
    ln -s /Applications "$STAGE/disk/Applications"
    hdiutil create -volname "Launchpad Plus" -srcfolder "$STAGE/disk" -format UDZO "$dmg"
    if [[ -n "${SIGN_IDENTITY:-}" ]]; then
        codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg"
    fi
    shasum -a 256 "$dmg"
    ;;
esac
