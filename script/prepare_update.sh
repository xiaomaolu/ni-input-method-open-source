#!/usr/bin/env bash
set -euo pipefail

# No implicit bypass: an explicit, artifact-bound owner exception is required.
if [[ "$#" -ne 0 && !( "$#" -eq 2 && "$1" == "--authorized-exception" ) ]]; then
    echo "usage: prepare_update.sh [--authorized-exception record.json]" >&2
    exit 1
fi

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLIST="$PROJECT_ROOT/resources/AIIME-Info.plist"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$PLIST")"
BUILD="$(plutil -extract CFBundleVersion raw "$PLIST")"
ACCOUNT="com.bluuemp.inputmethod.aiime"
PACKAGE="$PROJECT_ROOT/dist/NiInputMethod-$VERSION.pkg"
APPCAST="$PROJECT_ROOT/dist/appcast.xml"
TEMPLATE="$PROJECT_ROOT/resources/AppcastTemplate.xml"
SPARKLE_TOOLS="$PROJECT_ROOT/.build/artifacts/sparkle/Sparkle/bin"
SIGN_UPDATE="$SPARKLE_TOOLS/sign_update"
GENERATE_KEYS="$SPARKLE_TOOLS/generate_keys"
PACKAGE_INSPECTION="$(mktemp -d "${TMPDIR:-/tmp}/aiime-update-check.XXXXXX")"

cleanup() {
    if [[ -n "${packaged_info_plist:-}" ]]; then
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
            -u "$(dirname "$(dirname "$packaged_info_plist")")" >/dev/null 2>&1 || true
    fi
    while IFS= read -r menu_copy; do
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
            -u "$menu_copy" >/dev/null 2>&1 || true
    done < <(find "$PACKAGE_INSPECTION" -type d -name 'Ni输入法.app' -prune -print 2>/dev/null)
    rm -rf "$PACKAGE_INSPECTION"
}
trap cleanup EXIT

if [[ ! -f "$PACKAGE" ]]; then
    echo "Missing update package: $PACKAGE" >&2
    echo "Run script/package_release.sh first." >&2
    exit 1
fi
if [[ ! -x "$SIGN_UPDATE" || ! -x "$GENERATE_KEYS" ]]; then
    echo "Sparkle tools are unavailable; run swift package resolve first." >&2
    exit 1
fi

[[ "$(plutil -extract SURequireSignedFeed raw "$PLIST")" == "true" ]]
[[ "$(plutil -extract SUVerifyUpdateBeforeExtraction raw "$PLIST")" \
    == "true" ]]

PACKAGE_SIGNATURE="$(pkgutil --check-signature "$PACKAGE" 2>&1)"
printf '%s\n' "$PACKAGE_SIGNATURE"
grep -Fq 'Developer ID Installer:' <<< "$PACKAGE_SIGNATURE"
xcrun stapler validate "$PACKAGE"

# A standalone AppKit diagnostic cannot prove that WindowServer accepted the
# candidate panel in the real InputMethodKit host. Refuse to prepare an online
# update until this exact packaged build has a successful live-runtime record.
pkgutil --expand-full "$PACKAGE" "$PACKAGE_INSPECTION/package"
packaged_info_plist="$(find "$PACKAGE_INSPECTION/package" -type f \
    -path '*/Library/Input Methods/AIIME.app/Contents/Info.plist' \
    -print -quit)"
if [[ -z "$packaged_info_plist" ]]; then
    echo "Could not find AIIME.app in the update package." >&2
    exit 1
fi
# Before any signing-key access, require exact artifact identity and explicit
# fresh-install/upgrade acceptance. TIS flags and historical PASS logs cannot
# substitute for a human observing the menu and typing in real editors.
swift "$PROJECT_ROOT/script/validate_release_acceptance.swift" \
    "$packaged_info_plist" \
    "$(dirname "$packaged_info_plist")/MacOS/AIIME" "$PACKAGE" \
    "$PROJECT_ROOT/dist/diagnostics/release-acceptance" \
    "$PROJECT_ROOT/dist/diagnostics" "$PLIST" "$@"

expected_public_key="$(plutil -extract SUPublicEDKey raw "$PLIST")"
actual_public_key="$($GENERATE_KEYS --account "$ACCOUNT" -p)"
if [[ "$actual_public_key" != "$expected_public_key" ]]; then
    echo "The Sparkle signing key does not match SUPublicEDKey." >&2
    exit 1
fi

signature_fragment="$($SIGN_UPDATE --account "$ACCOUNT" "$PACKAGE")"
signature="$(printf '%s\n' "$signature_fragment" \
    | sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p')"
length="$(printf '%s\n' "$signature_fragment" \
    | sed -n 's/.*length="\([0-9]*\)".*/\1/p')"
if [[ -z "$signature" || -z "$length" ]]; then
    echo "Could not parse Sparkle signature metadata." >&2
    exit 1
fi

pubdate="$(LC_ALL=C date -R)"
sed \
    -e "s|__VERSION__|$VERSION|g" \
    -e "s|__BUILD__|$BUILD|g" \
    -e "s|__PUBDATE__|$pubdate|g" \
    -e "s|__LENGTH__|$length|g" \
    -e "s|__SIGNATURE__|$signature|g" \
    "$TEMPLATE" > "$APPCAST"

# Show release-specific information in the updater before the user installs.
release_notes="$PROJECT_ROOT/resources/release-notes/$VERSION.html"
if [[ -f "$release_notes" ]]; then
    python3 - "$APPCAST" "$release_notes" <<'PYNOTES'
from pathlib import Path
import sys
feed, notes = map(Path, sys.argv[1:])
text = feed.read_text()
start = text.index("<![CDATA[") + len("<![CDATA[")
end = text.index("]]>", start)
body = notes.read_text().replace("]]>", "]]]]><![CDATA[>")
feed.write_text(text[:start] + "\n" + body + text[end:])
PYNOTES
fi

# Sparkle 2.9 can authenticate the feed as well as the package. Signing the
# completed XML prevents a compromised host from swapping version metadata.
$SIGN_UPDATE --account "$ACCOUNT" "$APPCAST"
$SIGN_UPDATE --account "$ACCOUNT" --verify "$APPCAST"
plutil -lint "$PLIST" >/dev/null

echo "Prepared online update assets:"
echo "  $PACKAGE"
echo "  $APPCAST"
echo "Upload both files to GitHub release v$VERSION."
