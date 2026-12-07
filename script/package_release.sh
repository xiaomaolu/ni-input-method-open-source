#!/usr/bin/env bash
set -euo pipefail

APP_NAME="AIIME"
DISPLAY_NAME="Ni输入法"
PACKAGE_IDENTIFIER="com.bluuemp.inputmethod.aiime.pkg"
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bash "$PROJECT_ROOT/script/verify_installer_safety.sh"
bash "$PROJECT_ROOT/script/test_input_source_diagnostics.sh"
VERSION="$(plutil -extract CFBundleShortVersionString raw \
    "$PROJECT_ROOT/resources/AIIME-Info.plist")"
ARTIFACT_SUFFIX="${AIIME_ARTIFACT_SUFFIX:-}"
BUILD_IDENTIFIER="${AIIME_BUILD_IDENTIFIER:-$VERSION${ARTIFACT_SUFFIX:-release}-$(date -u +%Y%m%dT%H%M%SZ)}"
RELEASE_ROOT="$PROJECT_ROOT/dist/release"
WORK_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/aiime-release.XXXXXX")"
STAGE_ROOT="$WORK_ROOT/stage"
PAYLOAD_ROOT="$WORK_ROOT/payload"
DMG_SOURCE="$WORK_ROOT/dmg"
COMPONENT_PACKAGE_PATH="$WORK_ROOT/$APP_NAME-component.pkg"
PACKAGE_PATH="$RELEASE_ROOT/安装 $DISPLAY_NAME.pkg"
UPDATE_PACKAGE_PATH="$PROJECT_ROOT/dist/NiInputMethod-$VERSION$ARTIFACT_SUFFIX.pkg"
DMG_PATH="$PROJECT_ROOT/dist/$DISPLAY_NAME-$VERSION$ARTIFACT_SUFFIX.dmg"
PACKAGE_EXPANSION="$WORK_ROOT/package-inspection"
PRODUCT_EXPANSION="$WORK_ROOT/product-inspection"
DISTRIBUTION_PATH="$WORK_ROOT/Distribution.xml"
STAGED_APP="$STAGE_ROOT/$APP_NAME.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

unregister_release_work_copies() {
    while IFS= read -r staged_copy; do
        "$LSREGISTER" -u "$staged_copy" >/dev/null 2>&1 || true
    done < <(find "$WORK_ROOT" -type d \( -name "$APP_NAME.app" -o -name "Ni输入法.app" \) -prune -print 2>/dev/null)
}

cleanup_release_work() {
    unregister_release_work_copies
    rm -rf "$WORK_ROOT"
}
trap cleanup_release_work EXIT

developer_id_identity="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F '"' '/Developer ID Application:/ { print $2; exit }')"
installer_identity="$(security find-identity -v 2>/dev/null \
    | awk -F '"' '/Developer ID Installer:/ { print $2; exit }')"

if [[ -z "$developer_id_identity" ]]; then
    echo "A Developer ID Application signing identity is required." >&2
    exit 1
fi
if [[ -z "$installer_identity" ]]; then
    echo "A Developer ID Installer signing identity is required." >&2
    exit 1
fi

AIIME_BUILD_CONFIGURATION=release \
AIIME_UNIVERSAL_BUILD=1 \
AIIME_SIGNING_IDENTITY="$developer_id_identity" \
AIIME_STAGE_ROOT="$STAGE_ROOT" \
AIIME_BUILD_IDENTIFIER="$BUILD_IDENTIFIER" \
    "$PROJECT_ROOT/script/build_and_run.sh" --stage-only
bash "$PROJECT_ROOT/script/build_menu_bar.sh" "$STAGE_ROOT" "$developer_id_identity" "$BUILD_IDENTIFIER"
python3 "$PROJECT_ROOT/script/verify_menu_bar_runtime.py" "$STAGE_ROOT/Ni输入法.app"
unregister_release_work_copies

# Static panel diagnostics cannot catch application-level hidden launches.
# Check the actual staged controller in an isolated LaunchServices app too.
bash "$PROJECT_ROOT/script/verify_candidate_startup.sh" "$STAGED_APP"

# Older build scripts left discoverable app bundles under dist/. Unregister
# those generated copies before removing them so LaunchServices cannot retain a
# second path for the same TIS identity.
while IFS= read -r old_staged_copy; do
    "$LSREGISTER" -u "$old_staged_copy" >/dev/null 2>&1 || true
done < <(find "$RELEASE_ROOT" "$PROJECT_ROOT/dist/$APP_NAME.app" \
    -type d -name "$APP_NAME.app" -prune -print 2>/dev/null)

rm -rf "$RELEASE_ROOT"
rm -rf "$PROJECT_ROOT/dist/$APP_NAME.app"
rm -f "$UPDATE_PACKAGE_PATH"
mkdir -p \
    "$RELEASE_ROOT" \
    "$PAYLOAD_ROOT/Library/Input Methods" \
    "$PAYLOAD_ROOT/Library/LaunchAgents" \
    "$PAYLOAD_ROOT/Applications" \
    "$DMG_SOURCE"

# Build a complete destination-root payload. The explicit component policy
# disables Installer's bundle-ID-based relocation, which otherwise places a
# migrated input method under AIIME.localized/AIIME.app where TIS cannot see it.
ditto --norsrc "$STAGED_APP" \
    "$PAYLOAD_ROOT/Library/Input Methods/$APP_NAME.app"
ditto --norsrc "$STAGE_ROOT/Ni输入法.app" "$PAYLOAD_ROOT/Applications/Ni输入法.app"
install -m 644 \
    "$PROJECT_ROOT/resources/com.bluuemp.inputmethod.aiime.registration.plist" \
    "$PAYLOAD_ROOT/Library/LaunchAgents/com.bluuemp.inputmethod.aiime.registration.plist"
unregister_release_work_copies

# Snapshot the pre-upgrade state even when the old release has no companion.
INSTALLER_SCRIPTS="$WORK_ROOT/installer-scripts"
mkdir -p "$INSTALLER_SCRIPTS"
cp "$PROJECT_ROOT/resources/installer-scripts/"* "$INSTALLER_SCRIPTS/"
install -m 755 "$STAGE_ROOT/Ni输入法.app/Contents/MacOS/NiMenuBar" "$INSTALLER_SCRIPTS/NiInputSourceSnapshot"
# A bundle executable's signature binds bundle resources. Re-sign this
# standalone copy so Installer Scripts can be notarized independently.
codesign --force --sign "$developer_id_identity" --identifier com.bluuemp.ni.snapshot \
    --options runtime --timestamp "$INSTALLER_SCRIPTS/NiInputSourceSnapshot"
codesign --verify --strict "$INSTALLER_SCRIPTS/NiInputSourceSnapshot"

pkgbuild \
    --root "$PAYLOAD_ROOT" \
    --component-plist "$PROJECT_ROOT/resources/AIIME-component.plist" \
    --install-location "/" \
    --scripts "$INSTALLER_SCRIPTS" \
    --identifier "$PACKAGE_IDENTIFIER" \
    --version "$VERSION" \
    "$COMPONENT_PACKAGE_PATH"

# Refuse to publish a package unless its expanded payload and Installer
# metadata both point to the one valid system input-method location.
pkgutil --expand-full "$COMPONENT_PACKAGE_PATH" "$PACKAGE_EXPANSION"
PACKAGE_INFO="$PACKAGE_EXPANSION/PackageInfo"
cmp "$PROJECT_ROOT/resources/installer-scripts/postinstall" \
    "$PACKAGE_EXPANSION/Scripts/postinstall"
cmp "$PROJECT_ROOT/resources/installer-scripts/preinstall" \
    "$PACKAGE_EXPANSION/Scripts/preinstall"
EXPECTED_PAYLOAD="$PACKAGE_EXPANSION/Payload/Library/Input Methods/$APP_NAME.app"
EXPECTED_REGISTRATION_AGENT="$PACKAGE_EXPANSION/Payload/Library/LaunchAgents/com.bluuemp.inputmethod.aiime.registration.plist"

# Merely expanding or inspecting an app bundle can make LaunchServices index
# the temporary payload. Remove that record immediately; otherwise IMK can
# later resolve this bundle identifier to a launch-disabled temp path.
"$LSREGISTER" -u "$EXPECTED_PAYLOAD" >/dev/null 2>&1 || true

grep -Fq 'install-location="/"' "$PACKAGE_INFO"
# PackageKit must preserve the installed IME directory, including its file ID.
# A normal payload creates it on fresh installs and updates its files in place.
python3 - "$PACKAGE_INFO" <<'PYXML'
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
for bundle in root.iter("bundle"):
    if bundle.get("id") == "com.bluuemp.inputmethod.aiime" or "Library/Input Methods/" in bundle.get("path", ""):
        sys.exit("The input method must not be a PackageKit replacement bundle")
PYXML
if ! grep -Fq '<strict-identifier/>' "$PACKAGE_INFO"; then
    echo "Package verification failed: strict bundle-ID matching is enabled." >&2
    exit 1
fi
if find "$PACKAGE_EXPANSION/Payload" -type d -name '*.localized' | grep -q .; then
    echo "Package verification failed: payload contains a relocated directory." >&2
    exit 1
fi
test -x "$EXPECTED_PAYLOAD/Contents/MacOS/$APP_NAME"
test -x "$EXPECTED_PAYLOAD/Contents/Helpers/NiLocalModelHost"
test -x "$EXPECTED_PAYLOAD/Contents/Helpers/LocalAI/llama-server"
test -x "$EXPECTED_PAYLOAD/Contents/Helpers/LocalAI/NiOpusRuntime"
test -f "$EXPECTED_PAYLOAD/Contents/Helpers/LocalAI/libonnxruntime.1.32.0.dylib"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/OPUS-NOTICES.txt"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/PLaMo-LICENSE.txt"
codesign --verify --strict "$EXPECTED_PAYLOAD/Contents/Helpers/LocalAI/NiOpusRuntime"
codesign --verify --strict "$EXPECTED_PAYLOAD/Contents/Helpers/LocalAI/libonnxruntime.1.32.0.dylib"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/LocalModels-LICENSE.txt"
codesign --verify --strict "$EXPECTED_PAYLOAD/Contents/Helpers/NiLocalModelHost"
codesign --verify --strict "$EXPECTED_PAYLOAD/Contents/Helpers/LocalAI/llama-server"
test -f "$EXPECTED_REGISTRATION_AGENT"
plutil -lint "$EXPECTED_REGISTRATION_AGENT"
[[ "$(plutil -extract Label raw "$EXPECTED_REGISTRATION_AGENT")" \
    == "com.bluuemp.inputmethod.aiime.registration" ]]
[[ "$(plutil -extract ProgramArguments.0 raw "$EXPECTED_REGISTRATION_AGENT")" \
    == "/Applications/Ni输入法.app/Contents/MacOS/NiMenuBar" ]]
[[ "$(plutil -extract ProgramArguments.1 raw "$EXPECTED_REGISTRATION_AGENT")" \
    == "--login" ]]
EXPECTED_MENU="$PACKAGE_EXPANSION/Payload/Applications/Ni输入法.app"
test -x "$EXPECTED_MENU/Contents/MacOS/NiMenuBar"
codesign --verify --deep --strict "$EXPECTED_MENU"
[[ "$(plutil -extract CFBundleIdentifier raw "$EXPECTED_MENU/Contents/Info.plist")" == "com.bluuemp.ni.menubar" ]]
! plutil -extract TISInputSourceID raw "$EXPECTED_MENU/Contents/Info.plist" >/dev/null 2>&1
for arch in arm64 x86_64; do
    lipo "$EXPECTED_MENU/Contents/MacOS/NiMenuBar" -verify_arch "$arch"
done
lipo "$EXPECTED_PAYLOAD/Contents/MacOS/$APP_NAME" -verify_arch arm64
lipo "$EXPECTED_PAYLOAD/Contents/MacOS/$APP_NAME" -verify_arch x86_64
lipo "$EXPECTED_PAYLOAD/Contents/Frameworks/librime.1.dylib" -verify_arch arm64
lipo "$EXPECTED_PAYLOAD/Contents/Frameworks/librime.1.dylib" -verify_arch x86_64
test -f "$EXPECTED_PAYLOAD/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/Assets.car"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/AIIMEAppIcon.icns"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/AIIMEInputLogo.pdf"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/LocalTranslationGlossary.tsv"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/CC-CEDICT-NOTICE.txt"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/candidate_regression.tsv"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/ni_pinyin.dict.yaml"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/ni_supplement.dict.yaml"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/ni_modern.dict.yaml"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/essay-zh-hans.txt"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/NOTICE.modern-language-data.md"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/NOTICE.curated-supplement.md"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/LICENSE.ni-modern-CC-BY-4.0"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/LICENSE.essay-simp-LGPL-3.0"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/aiime_pinyin_precise.schema.yaml"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/RimeData/aiime_pinyin_broad.schema.yaml"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/en.lproj/InfoPlist.strings"
test -f "$EXPECTED_PAYLOAD/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
test ! -e "$EXPECTED_PAYLOAD/Contents/Resources/InfoPlist.strings"
[[ "$(plutil -extract CFBundleIconName raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" == "AIIMEAppIcon" ]]
[[ "$(plutil -extract CFBundleDisplayName raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" == "$DISPLAY_NAME" ]]
[[ "$(plutil -extract AIIMEBuildIdentifier raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" == "$BUILD_IDENTIFIER" ]]
[[ "$(plutil -extract CFBundleVersion raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" == "$(plutil -extract CFBundleVersion raw \
    "$PROJECT_ROOT/resources/AIIME-Info.plist")" ]]
[[ "$(plutil -extract LSHasLocalizedDisplayName raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" == "true" ]]
[[ "$(plutil -extract LSUIElement raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" == "true" ]]
! plutil -extract LSBackgroundOnly raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist" >/dev/null 2>&1
[[ "$(plutil -extract CFBundleDevelopmentRegion raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" == "zh-Hans" ]]
[[ "$(plutil -extract SUFeedURL raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" == https://* ]]
[[ -n "$(plutil -extract SUPublicEDKey raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" ]]
[[ "$(plutil -extract SURequireSignedFeed raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" == "true" ]]
[[ "$(plutil -extract SUVerifyUpdateBeforeExtraction raw \
    "$EXPECTED_PAYLOAD/Contents/Info.plist")" == "true" ]]
[[ "$(/usr/libexec/PlistBuddy \
    -c 'Print :com.bluuemp.inputmethod.aiime.pinyin' \
    "$EXPECTED_PAYLOAD/Contents/Resources/zh-Hans.lproj/InfoPlist.strings")" \
    == "$DISPLAY_NAME" ]]
ASSET_CATALOG_INFO="$WORK_ROOT/asset-catalog-info.json"
/usr/bin/xcrun assetutil --info \
    "$EXPECTED_PAYLOAD/Contents/Resources/Assets.car" \
    > "$ASSET_CATALOG_INFO"
grep -Fq '"Name" : "AIIMEAppIcon"' "$ASSET_CATALOG_INFO"
codesign --verify --deep --strict "$EXPECTED_PAYLOAD"
bash "$PROJECT_ROOT/script/run_isolated_app_diagnostics.sh" "$EXPECTED_PAYLOAD" \
    --diagnose-engine --diagnose-session --diagnose-personal-completion --diagnose-settings --diagnose-updater --diagnose-input-source-health
BINARY_STRINGS="$WORK_ROOT/$APP_NAME-binary.strings"
strings "$EXPECTED_PAYLOAD/Contents/MacOS/$APP_NAME" > "$BINARY_STRINGS"
grep -Fq 'handleEvent:client:' "$BINARY_STRINGS"
grep -Fq 'inputText:key:modifiers:client:' "$BINARY_STRINGS"
grep -Fq 'inputText:client:' "$BINARY_STRINGS"
grep -Fq 'didCommandBySelector:client:' "$BINARY_STRINGS"
grep -Fq 'AIIMEInputSession' "$BINARY_STRINGS"
grep -Fq -- '--register-input-source-bundle' "$BINARY_STRINGS"
grep -Fq -- '--reconcile-installed-input-source' "$BINARY_STRINGS"
grep -Fq -- '--ensure-input-source-registration' "$BINARY_STRINGS"
grep -Fq -- '--diagnose-input-source-registration' "$BINARY_STRINGS"
echo "Verified package destination: /Library/Input Methods/$APP_NAME.app"

"$LSREGISTER" -u "$EXPECTED_PAYLOAD" >/dev/null 2>&1 || true
rm -rf "$PACKAGE_EXPANSION"
unregister_release_work_copies

# postinstall starts only the separate menu companion; PackageKit registers
# the IME. Never switch input sources or end the user's login session.
sed "s/__VERSION__/$VERSION/g" \
    "$PROJECT_ROOT/resources/AIIME-Distribution.xml" \
    > "$DISTRIBUTION_PATH"
productbuild \
    --sign "$installer_identity" \
    --distribution "$DISTRIBUTION_PATH" \
    --package-path "$WORK_ROOT" \
    "$PACKAGE_PATH"

PACKAGE_SIGNATURE="$(pkgutil --check-signature "$PACKAGE_PATH" 2>&1)"
printf '%s\n' "$PACKAGE_SIGNATURE"
grep -Fq 'Developer ID Installer:' <<< "$PACKAGE_SIGNATURE"

# Verify the user-visible product package cannot request a logout, restart, or
# shutdown and still embeds the already-verified component package.
pkgutil --expand "$PACKAGE_PATH" "$PRODUCT_EXPANSION"
if grep -Eq \
    'onConclusionScript|RequireLogout|RequireRestart|RequireShutdown' \
    "$PRODUCT_EXPANSION/Distribution"; then
    echo "Package verification failed: installer requests a session-ending action." >&2
    exit 1
fi
test -d "$PRODUCT_EXPANSION/$APP_NAME-component.pkg"
rm -rf "$PRODUCT_EXPANSION"

# Sparkle installs a flat package directly. Keep the localized package name in
# the DMG, and publish this byte-identical ASCII-named copy as the update asset.
cp "$PACKAGE_PATH" "$UPDATE_PACKAGE_PATH"

cp "$PACKAGE_PATH" "$DMG_SOURCE/"
cp "$PROJECT_ROOT/resources/DMG-README.txt" \
    "$DMG_SOURCE/安装说明.txt"
# Public images contain only the installer and concise instructions.
# Diagnostic tools remain available separately from the source repository.

rm -f "$DMG_PATH"
hdiutil create \
    -size "$(( $(du -sm "$DMG_SOURCE" | cut -f1) + 64 ))m" -fs HFS+ \
    -volname "$DISPLAY_NAME $VERSION$ARTIFACT_SUFFIX" \
    -srcfolder "$DMG_SOURCE" \
    -format UDZO \
    -ov \
    "$DMG_PATH"

codesign --force --sign "$developer_id_identity" --timestamp "$DMG_PATH"
codesign --verify --verbose=2 "$DMG_PATH"
hdiutil verify "$DMG_PATH"
unregister_release_work_copies

echo "Release image created at: $DMG_PATH"
echo "Sparkle update package created at: $UPDATE_PACKAGE_PATH"
echo "The app, installer package, and DMG are Developer ID signed."
echo "Before publishing, install this exact build and run:"
echo "  script/verify_candidate_window_runtime.sh --wait 30"
echo "Run script/notarize_release.sh before preparing or publishing update assets."
