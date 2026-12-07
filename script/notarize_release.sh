#!/usr/bin/env bash
set -euo pipefail

DISPLAY_NAME="Ni输入法"
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(plutil -extract CFBundleShortVersionString raw \
    "$PROJECT_ROOT/resources/AIIME-Info.plist")"
ARTIFACT_SUFFIX="${AIIME_ARTIFACT_SUFFIX:-}"
PROFILE="${AIIME_NOTARY_PROFILE:-NiInputMethodNotary}"
UPDATE_PACKAGE="$PROJECT_ROOT/dist/NiInputMethod-$VERSION$ARTIFACT_SUFFIX.pkg"
LOCALIZED_PACKAGE="$PROJECT_ROOT/dist/release/安装 $DISPLAY_NAME.pkg"
DMG_PATH="$PROJECT_ROOT/dist/$DISPLAY_NAME-$VERSION$ARTIFACT_SUFFIX.dmg"
WORK_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/ni-notarization.XXXXXX")"
DMG_SOURCE="$WORK_ROOT/dmg"
NOTARIZED_DMG="$WORK_ROOT/$DISPLAY_NAME-$VERSION$ARTIFACT_SUFFIX.dmg"

cleanup() {
    if [[ -n "${WORK_ROOT:-}" && -d "$WORK_ROOT" ]]; then
        rm -rf "$WORK_ROOT"
    fi
}
trap cleanup EXIT

developer_id_identity="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F '"' '/Developer ID Application:/ { print $2; exit }')"
installer_identity="$(security find-identity -v 2>/dev/null \
    | awk -F '"' '/Developer ID Installer:/ { print $2; exit }')"

if [[ -z "$developer_id_identity" || -z "$installer_identity" ]]; then
    echo "Developer ID Application and Installer identities are required." >&2
    exit 1
fi
if [[ ! -f "$UPDATE_PACKAGE" ]]; then
    echo "Missing update package: $UPDATE_PACKAGE" >&2
    echo "Run script/package_release.sh first." >&2
    exit 1
fi

PACKAGE_SIGNATURE="$(pkgutil --check-signature "$UPDATE_PACKAGE" 2>&1)"
printf '%s\n' "$PACKAGE_SIGNATURE"
grep -Fq 'Developer ID Installer:' <<< "$PACKAGE_SIGNATURE"

submit_and_wait() {
    local artifact="$1"
    local label="$2"
    local response status submission_id

    echo "Submitting $label to Apple notarization..."
    response="$(xcrun notarytool submit "$artifact" \
        --keychain-profile "$PROFILE" \
        --wait \
        --timeout 30m \
        --output-format json)"
    printf '%s\n' "$response"
    status="$(printf '%s' "$response" | plutil -extract status raw -o - -)"
    submission_id="$(printf '%s' "$response" | plutil -extract id raw -o - -)"

    if [[ "$status" != "Accepted" ]]; then
        echo "$label notarization failed with status: $status" >&2
        xcrun notarytool log "$submission_id" \
            --keychain-profile "$PROFILE" || true
        exit 1
    fi
}

# The PKG is distributed directly by Sparkle, so it receives its own ticket.
if ! xcrun stapler validate "$UPDATE_PACKAGE" >/dev/null 2>&1; then
    submit_and_wait "$UPDATE_PACKAGE" "update package"
    xcrun stapler staple "$UPDATE_PACKAGE"
fi
xcrun stapler validate -v "$UPDATE_PACKAGE"
cp "$UPDATE_PACKAGE" "$LOCALIZED_PACKAGE"

# Rebuild the user-facing DMG around the stapled PKG, then notarize and staple
# the outermost container for first-time installation.
mkdir -p "$DMG_SOURCE"
cp "$LOCALIZED_PACKAGE" "$DMG_SOURCE/"
cp "$PROJECT_ROOT/resources/DMG-README.txt" \
    "$DMG_SOURCE/安装说明.txt"
# Keep the notarized image identical in layout to the clean release image.
hdiutil create \
    -size "$(( $(du -sm "$DMG_SOURCE" | cut -f1) + 64 ))m" -fs HFS+ \
    -volname "$DISPLAY_NAME $VERSION$ARTIFACT_SUFFIX" \
    -srcfolder "$DMG_SOURCE" \
    -format UDZO \
    -ov \
    "$NOTARIZED_DMG"
codesign --force --sign "$developer_id_identity" --timestamp "$NOTARIZED_DMG"
codesign --verify --strict --verbose=2 "$NOTARIZED_DMG"
submit_and_wait "$NOTARIZED_DMG" "disk image"
xcrun stapler staple "$NOTARIZED_DMG"
xcrun stapler validate -v "$NOTARIZED_DMG"
hdiutil verify "$NOTARIZED_DMG"
mv "$NOTARIZED_DMG" "$DMG_PATH"

echo "Notarized release assets are ready:"
echo "  $UPDATE_PACKAGE"
echo "  $LOCALIZED_PACKAGE"
echo "  $DMG_PATH"
