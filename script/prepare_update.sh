#!/usr/bin/env bash
set -euo pipefail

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
RUNTIME_RECORD_DIRECTORY="$PROJECT_ROOT/dist/diagnostics"
PACKAGE_INSPECTION="$(mktemp -d "${TMPDIR:-/tmp}/aiime-update-check.XXXXXX")"

cleanup() {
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
packaged_build_id="$(plutil -extract AIIMEBuildIdentifier raw \
    "$packaged_info_plist")"
runtime_record=""
runtime_records=(
    "$RUNTIME_RECORD_DIRECTORY"/candidate-window-runtime-*.log
)
# ripgrep may emit matching files in parallel rather than chronological order.
# Walk the timestamped filenames from newest to oldest and accept the newest
# successful record for this exact packaged build.
for ((index=${#runtime_records[@]} - 1; index >= 0; index--)); do
    candidate_record="${runtime_records[$index]}"
    if [[ ! -f "$candidate_record" ]]; then
        continue
    fi
    if rg -q -F "build_id=$packaged_build_id" "$candidate_record" \
        && rg -q '^result=PASS$' "$candidate_record"; then
        runtime_record="$candidate_record"
        break
    fi
done
if [[ -z "$runtime_record" ]]; then
    echo "Missing a successful real InputMethodKit candidate-window check" >&2
    echo "for packaged build: $packaged_build_id" >&2
    echo "Install this package, select Ni输入法, type nihao, then run:" >&2
    echo "  script/verify_candidate_window_runtime.sh --wait 30" >&2
    exit 1
fi
echo "Candidate runtime gate: $runtime_record"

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

# Sparkle 2.9 can authenticate the feed as well as the package. Signing the
# completed XML prevents a compromised host from swapping version metadata.
$SIGN_UPDATE --account "$ACCOUNT" "$APPCAST"
$SIGN_UPDATE --account "$ACCOUNT" --verify "$APPCAST"
plutil -lint "$PLIST" >/dev/null

echo "Prepared online update assets:"
echo "  $PACKAGE"
echo "  $APPCAST"
echo "Upload both files to GitHub release v$VERSION."
