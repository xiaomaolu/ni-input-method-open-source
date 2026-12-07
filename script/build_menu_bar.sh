#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGE="${1:?stage directory required}"
IDENTITY="${2:?signing identity required}"
BUILD_ID="${3:?build identifier required}"
APP="$STAGE/Ni输入法.app"
ARCH_ROOT="$ROOT/.build/ni-menubar-arch"
mkdir -p "$ARCH_ROOT" "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
    swift build --package-path "$ROOT" --configuration release --triple "$arch-apple-macosx14.0" --product NiMenuBar
    BIN="$(swift build --package-path "$ROOT" --configuration release --triple "$arch-apple-macosx14.0" --show-bin-path)/NiMenuBar"
    cp "$BIN" "$ARCH_ROOT/$arch"
    lipo "$ARCH_ROOT/$arch" -verify_arch "$arch"
done
lipo -create "$ARCH_ROOT/arm64" "$ARCH_ROOT/x86_64" -output "$APP/Contents/MacOS/NiMenuBar"
cp "$ROOT/resources/NiMenuBar-Info.plist" "$APP/Contents/Info.plist"
for key in CFBundleShortVersionString CFBundleVersion; do
    plutil -replace "$key" -string "$(plutil -extract "$key" raw "$ROOT/resources/AIIME-Info.plist")" "$APP/Contents/Info.plist"
done
plutil -replace AIIMEBuildIdentifier -string "$BUILD_ID" "$APP/Contents/Info.plist"
cp "$STAGE/AIIME.app/Contents/Resources/AIIMEAppIcon.icns" "$APP/Contents/Resources/"
codesign --force --sign "$IDENTITY" --options runtime --timestamp "$APP"
codesign --verify --deep --strict "$APP"
"$APP/Contents/MacOS/NiMenuBar" --diagnose-status
