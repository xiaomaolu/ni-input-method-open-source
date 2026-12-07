#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="AIIME"
DISPLAY_NAME="Ni输入法"
BUNDLE_ID="com.bluuemp.inputmethod.aiime"
INPUT_MODE_ID="$BUNDLE_ID.pinyin"
BUILD_CONFIGURATION="${AIIME_BUILD_CONFIGURATION:-debug}"
UNIVERSAL_BUILD="${AIIME_UNIVERSAL_BUILD:-0}"
BUILD_IDENTIFIER="${AIIME_BUILD_IDENTIFIER:-development}"

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_PATH="${AIIME_BUILD_PATH:-$PROJECT_ROOT/.build}"
UNIVERSAL_APP_BINARY="$BUILD_PATH/aiime-universal/$APP_NAME"
STAGE_ROOT="${AIIME_STAGE_ROOT:-$BUILD_PATH/aiime-stage}"
APP_BUNDLE="$STAGE_ROOT/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_FRAMEWORKS="$APP_CONTENTS/Frameworks"
APP_BINARY="$APP_MACOS/$APP_NAME"
USER_NAME="$(id -un)"
INSTALL_DIRECTORY="/Users/$USER_NAME/Library/Input Methods"
INSTALLED_BUNDLE="$INSTALL_DIRECTORY/$APP_NAME.app"
SYSTEM_INSTALLED_BUNDLE="/Library/Input Methods/$APP_NAME.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
PLIST_TEMPLATE="$PROJECT_ROOT/resources/AIIME-Info.plist"
RESTORE_AIIME_SELECTION=false

resolve_signing_identity() {
    if [[ -n "${AIIME_SIGNING_IDENTITY:-}" ]]; then
        printf '%s\n' "$AIIME_SIGNING_IDENTITY"
        return
    fi

    local identity
    identity="$(security find-identity -v -p codesigning 2>/dev/null \
        | awk -F '"' '/Apple Development:/ { print $2; exit }')"
    printf '%s\n' "${identity:--}"
}

stop_running_input_method() {
    pkill -x "$APP_NAME" >/dev/null 2>&1 || true
}

cleanup_staged_bundle() {
    "$LSREGISTER" -u "$APP_BUNDLE" >/dev/null 2>&1 || true
    rm -rf "$APP_BUNDLE"
}

ensure_single_install_target() {
    if [[ -e "$SYSTEM_INSTALLED_BUNDLE" ]]; then
        echo "Refusing to create a duplicate input method." >&2
        echo "A package-installed copy already exists at:" >&2
        echo "  $SYSTEM_INSTALLED_BUNDLE" >&2
        echo "Use script/package_release.sh for release builds, or remove the" >&2
        echo "system copy before using the per-user development installer." >&2
        exit 1
    fi
}

prepare_input_source_for_rebuild() {
    local current_source
    current_source="$(xcrun swift \
        "$PROJECT_ROOT/script/inspect_input_sources.swift" --current \
        | awk -F= '/^id=/ { print $2; exit }')"

    if [[ "$current_source" == "$INPUT_MODE_ID" ]]; then
        RESTORE_AIIME_SELECTION=true
        xcrun swift "$PROJECT_ROOT/script/inspect_input_sources.swift" \
            --select com.apple.keylayout.ABC >/dev/null
    fi
}

build_input_method() {
    "$PROJECT_ROOT/script/bootstrap_librime.sh"
    bash "$PROJECT_ROOT/script/bootstrap_local_runtime.sh"
    bash "$PROJECT_ROOT/script/bootstrap_opus_runtime.sh"
    swift test --package-path "$PROJECT_ROOT" --scratch-path "$BUILD_PATH"
    swift build \
        --package-path "$PROJECT_ROOT" \
        --scratch-path "$BUILD_PATH" \
        --configuration "$BUILD_CONFIGURATION" \
        --product AIIMERimeSmokeTest
    local smoke_binary
    smoke_binary="$(swift build \
        --package-path "$PROJECT_ROOT" \
        --scratch-path "$BUILD_PATH" \
        --configuration "$BUILD_CONFIGURATION" \
        --show-bin-path)/AIIMERimeSmokeTest"
    local smoke_user_data="$BUILD_PATH/rime-smoke-user"
    rm -rf "$smoke_user_data"
    mkdir -p "$smoke_user_data"
    DYLD_LIBRARY_PATH="$PROJECT_ROOT/Vendor/librime/lib:$PROJECT_ROOT/Vendor/librime/lib/rime-plugins" \
        "$smoke_binary" "$PROJECT_ROOT/resources/rime" "$smoke_user_data"
    if [[ "$UNIVERSAL_BUILD" == "1" ]]; then
        local arm_triple="arm64-apple-macosx14.0"
        local intel_triple="x86_64-apple-macosx14.0"
        local arm_binary intel_binary
        local arch_build_root="$BUILD_PATH/aiime-arch-build"
        mkdir -p "$arch_build_root"

        # SwiftPM's combined `--arch arm64 --arch x86_64` path can leave its
        # SwiftBuild service waiting forever before starting a compiler task.
        # Build each target triple deterministically, then merge the products.
        swift build \
            --package-path "$PROJECT_ROOT" \
            --scratch-path "$BUILD_PATH" \
            --configuration "$BUILD_CONFIGURATION" \
            --triple "$arm_triple" \
            --product "$APP_NAME"
        arm_binary="$(swift build \
            --package-path "$PROJECT_ROOT" \
            --scratch-path "$BUILD_PATH" \
            --configuration "$BUILD_CONFIGURATION" \
            --triple "$arm_triple" \
            --show-bin-path)/$APP_NAME"
        # Xcode's SwiftBuild may report the same product path for both triples.
        # Preserve the first executable before building the second one.
        cp "$arm_binary" "$arch_build_root/$APP_NAME-arm64"
        lipo "$arch_build_root/$APP_NAME-arm64" -verify_arch arm64

        swift build \
            --package-path "$PROJECT_ROOT" \
            --scratch-path "$BUILD_PATH" \
            --configuration "$BUILD_CONFIGURATION" \
            --triple "$intel_triple" \
            --product "$APP_NAME"
        intel_binary="$(swift build \
            --package-path "$PROJECT_ROOT" \
            --scratch-path "$BUILD_PATH" \
            --configuration "$BUILD_CONFIGURATION" \
            --triple "$intel_triple" \
            --show-bin-path)/$APP_NAME"
        cp "$intel_binary" "$arch_build_root/$APP_NAME-x86_64"
        lipo "$arch_build_root/$APP_NAME-x86_64" -verify_arch x86_64

        mkdir -p "$(dirname "$UNIVERSAL_APP_BINARY")"
        lipo -create "$arch_build_root/$APP_NAME-arm64" "$arch_build_root/$APP_NAME-x86_64" \
            -output "$UNIVERSAL_APP_BINARY"
        lipo "$UNIVERSAL_APP_BINARY" -verify_arch arm64
        lipo "$UNIVERSAL_APP_BINARY" -verify_arch x86_64
    else
        swift build \
            --package-path "$PROJECT_ROOT" \
            --scratch-path "$BUILD_PATH" \
            --configuration "$BUILD_CONFIGURATION" \
            --product "$APP_NAME"
    fi
}

stage_bundle() {
    local build_binary
    if [[ "$UNIVERSAL_BUILD" == "1" ]]; then
        build_binary="$UNIVERSAL_APP_BINARY"
    else
        build_binary="$(swift build \
            --package-path "$PROJECT_ROOT" \
            --scratch-path "$BUILD_PATH" \
            --configuration "$BUILD_CONFIGURATION" \
            --show-bin-path)/$APP_NAME"
    fi

    cleanup_staged_bundle
    mkdir -p "$APP_MACOS" "$APP_RESOURCES" "$APP_FRAMEWORKS"
    local local_runtime="$APP_CONTENTS/Helpers/LocalAI"
    mkdir -p "$local_runtime"
    local runtime_source="$PROJECT_ROOT/.build/ni-local-runtime/b12405"
    cp "$runtime_source/llama-server" "$local_runtime/llama-server"
    cp "$runtime_source/LICENSE" "$APP_RESOURCES/LocalRuntime-LICENSE.txt"
    cp "$PROJECT_ROOT/resources/LocalModels-LICENSE.txt" "$APP_RESOURCES/LocalModels-LICENSE.txt"
    cp "$PROJECT_ROOT/resources/PLaMo-LICENSE.txt" "$APP_RESOURCES/PLaMo-LICENSE.txt"
    cp "$PROJECT_ROOT/resources/OPUS-NOTICES.txt" "$APP_RESOURCES/OPUS-NOTICES.txt"
    cp "$PROJECT_ROOT/.build/opus-runtime/bin/NiOpusRuntime" "$local_runtime/NiOpusRuntime"
    cp -P "$PROJECT_ROOT/.build/opus-runtime/bin/"*.dylib "$local_runtime/"
    # Keep aliases to versioned dylibs intact for dyld. Upstream's dylibs use
    # relative rpaths, so the complete dependency set stays inside Helpers.
    cp -P "$runtime_source/"*.dylib "$local_runtime/"
    xcrun clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -Os \
        "$PROJECT_ROOT/Sources/NiLocalModelHost/main.c" \
        -o "$APP_CONTENTS/Helpers/NiLocalModelHost"
    cp "$build_binary" "$APP_BINARY"
    if [[ "$UNIVERSAL_BUILD" == "1" ]]; then
        lipo "$APP_BINARY" -verify_arch arm64
        lipo "$APP_BINARY" -verify_arch x86_64
    fi
    cp "$PROJECT_ROOT/Vendor/librime/lib/librime.1.17.0.dylib" \
        "$APP_FRAMEWORKS/librime.1.dylib"
    cp "$PROJECT_ROOT/Vendor/librime/lib/rime-plugins/librime-octagram.dylib" "$APP_FRAMEWORKS/"
    local sparkle_framework
    sparkle_framework="$BUILD_PATH/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
    if [[ ! -d "$sparkle_framework" ]]; then
        echo "Sparkle.framework was not resolved by SwiftPM." >&2
        exit 1
    fi
    # Sparkle is a versioned framework. ditto preserves the symlinks required
    # by dyld and by Sparkle's own code-signing validation.
    ditto "$sparkle_framework" "$APP_FRAMEWORKS/Sparkle.framework"
    cp "$PLIST_TEMPLATE" "$APP_CONTENTS/Info.plist"
    plutil -replace AIIMEBuildIdentifier -string "$BUILD_IDENTIFIER" \
        "$APP_CONTENTS/Info.plist"
    xcrun swift "$PROJECT_ROOT/script/generate_icons.swift" \
        "$APP_RESOURCES"
    ditto "$PROJECT_ROOT/resources/en.lproj" \
        "$APP_RESOURCES/en.lproj"
    ditto "$PROJECT_ROOT/resources/zh-Hans.lproj" \
        "$APP_RESOURCES/zh-Hans.lproj"
    cp "$PROJECT_ROOT/resources/LocalTranslationDictionary.json" \
        "$APP_RESOURCES/LocalTranslationDictionary.json"
    cp "$PROJECT_ROOT/resources/LocalTranslationGlossary.tsv" \
        "$APP_RESOURCES/LocalTranslationGlossary.tsv"
    cp "$PROJECT_ROOT/resources/CC-CEDICT-NOTICE.txt" \
        "$APP_RESOURCES/CC-CEDICT-NOTICE.txt"
    ditto "$PROJECT_ROOT/resources/rime" "$APP_RESOURCES/RimeData"
    chmod +x "$APP_BINARY" "$APP_FRAMEWORKS/librime.1.dylib"
    plutil -lint "$APP_CONTENTS/Info.plist"
    local signing_identity
    signing_identity="$(resolve_signing_identity)"
    echo "Signing with: $signing_identity"
    local -a signing_options=(
        --force
        --sign "$signing_identity"
        --identifier "$BUNDLE_ID"
        --entitlements "$PROJECT_ROOT/resources/AIIME.entitlements"
    )
    if [[ "$signing_identity" == "Developer ID Application:"* ]]; then
        signing_options+=(--options runtime --timestamp)
    fi
    local -a nested_signing_options=(--force --sign "$signing_identity")
    if [[ "$signing_identity" == "Developer ID Application:"* ]]; then
        nested_signing_options+=(--options runtime --timestamp)
    fi
    while IFS= read -r library; do
        codesign "${nested_signing_options[@]}" "$library"
    done < <(find "$local_runtime" -type f -name '*.dylib')
    codesign "${nested_signing_options[@]}" "$local_runtime/llama-server"
    codesign "${nested_signing_options[@]}" "$local_runtime/NiOpusRuntime"
    codesign "${nested_signing_options[@]}" "$APP_CONTENTS/Helpers/NiLocalModelHost"
    codesign "${nested_signing_options[@]}" \
        "$APP_FRAMEWORKS/librime.1.dylib"
    codesign "${nested_signing_options[@]}" "$APP_FRAMEWORKS/librime-octagram.dylib"
    local sparkle_version="$APP_FRAMEWORKS/Sparkle.framework/Versions/B"
    codesign "${nested_signing_options[@]}" \
        "$sparkle_version/XPCServices/Installer.xpc"
    codesign "${nested_signing_options[@]}" \
        --preserve-metadata=entitlements \
        "$sparkle_version/XPCServices/Downloader.xpc"
    codesign "${nested_signing_options[@]}" \
        "$sparkle_version/Autoupdate"
    codesign "${nested_signing_options[@]}" \
        "$sparkle_version/Updater.app"
    codesign "${nested_signing_options[@]}" \
        "$APP_FRAMEWORKS/Sparkle.framework"
    codesign "${signing_options[@]}" "$APP_BUNDLE"
    codesign --verify --deep --strict "$APP_BUNDLE"

    local plist="$APP_CONTENTS/Info.plist"
    local root_source_id mode_source_id connection_name app_icon menu_icon
    local controller_class data_source_class delegate_class session_controller
    local app_icon_name app_icon_path
    root_source_id="$(plutil -extract TISInputSourceID raw "$plist")"
    mode_source_id="$(/usr/libexec/PlistBuddy -c \
        "Print :ComponentInputModeDict:tsInputModeListKey:$INPUT_MODE_ID:TISInputSourceID" \
        "$plist")"
    connection_name="$(plutil -extract InputMethodConnectionName raw "$plist")"
    controller_class="$(plutil -extract InputMethodServerControllerClass raw "$plist")"
    data_source_class="$(plutil -extract InputMethodServerDataSourceClass raw "$plist")"
    delegate_class="$(plutil -extract InputMethodServerDelegateClass raw "$plist")"
    session_controller="$(plutil -extract InputMethodSessionController raw "$plist")"
    app_icon="$(plutil -extract CFBundleIconFile raw "$plist")"
    app_icon_name="$(plutil -extract CFBundleIconName raw "$plist")"
    menu_icon="$(plutil -extract tsInputMethodIconFileKey raw "$plist")"
    [[ "$root_source_id" == "$BUNDLE_ID" ]]
    [[ "$mode_source_id" == "$INPUT_MODE_ID" ]]
    [[ "$connection_name" == "${BUNDLE_ID}_Connection" ]]
    [[ "$controller_class" == "AIIMEInputController" ]]
    [[ "$data_source_class" == "$controller_class" ]]
    [[ "$delegate_class" == "$controller_class" ]]
    [[ "$session_controller" == "$controller_class" ]]
    app_icon_path="$APP_RESOURCES/$app_icon"
    if [[ ! -f "$app_icon_path" ]]; then
        app_icon_path="$app_icon_path.icns"
    fi
    test -f "$app_icon_path"
    [[ "$app_icon_name" == "AIIMEAppIcon" ]]
    test -f "$APP_RESOURCES/Assets.car"
    test -f "$APP_RESOURCES/en.lproj/InfoPlist.strings"
    test -f "$APP_RESOURCES/zh-Hans.lproj/InfoPlist.strings"
    test -f "$APP_RESOURCES/LocalTranslationDictionary.json"
    test -f "$APP_RESOURCES/LocalTranslationGlossary.tsv"
    test -f "$APP_RESOURCES/CC-CEDICT-NOTICE.txt"
    test -f "$APP_FRAMEWORKS/Sparkle.framework/Versions/B/Sparkle"
    test -f "$APP_RESOURCES/RimeData/candidate_regression.tsv"
    test -f "$APP_RESOURCES/RimeData/ni_pinyin.dict.yaml"
    test -f "$APP_RESOURCES/RimeData/ni_supplement.dict.yaml"
    test -f "$APP_RESOURCES/RimeData/ni_modern.dict.yaml"
    test -f "$APP_RESOURCES/RimeData/essay-zh-hans.txt"
    test -f "$APP_RESOURCES/RimeData/NOTICE.modern-language-data.md"
    test -f "$APP_RESOURCES/RimeData/NOTICE.curated-supplement.md"
    test -f "$APP_RESOURCES/RimeData/LICENSE.ni-modern-CC-BY-4.0"
    test -f "$APP_RESOURCES/RimeData/LICENSE.essay-simp-LGPL-3.0"
    test -f "$APP_RESOURCES/RimeData/aiime_pinyin_precise.schema.yaml"
    test -f "$APP_RESOURCES/RimeData/aiime_pinyin_broad.schema.yaml"
    test -f "$APP_RESOURCES/RimeData/aiime_double_pinyin_flypy.schema.yaml"
    test -f "$APP_RESOURCES/RimeData/aiime_double_pinyin_ziranma.schema.yaml"
    for schema_file in "$PROJECT_ROOT"/resources/rime/*.schema.yaml; do
        test -f "$APP_RESOURCES/RimeData/$(basename "$schema_file")"
    done
    test -f "$APP_RESOURCES/RimeData/LICENSE.rime-double-pinyin"
    [[ "$(plutil -extract LSHasLocalizedDisplayName raw "$plist")" \
        == "true" ]]
    [[ "$(plutil -extract CFBundleDisplayName raw "$plist")" \
        == "$DISPLAY_NAME" ]]
    [[ "$(plutil -extract AIIMEBuildIdentifier raw "$plist")" \
        == "$BUILD_IDENTIFIER" ]]
    [[ "$(/usr/libexec/PlistBuddy \
        -c "Print :$INPUT_MODE_ID" \
        "$APP_RESOURCES/zh-Hans.lproj/InfoPlist.strings")" \
        == "$DISPLAY_NAME" ]]
    [[ "$(plutil -extract LSUIElement raw "$plist")" == "true" ]]
    ! plutil -extract LSBackgroundOnly raw "$plist" >/dev/null 2>&1
    [[ "$(plutil -extract CFBundleDevelopmentRegion raw "$plist")" \
        == "zh-Hans" ]]
    [[ "$(plutil -extract SUFeedURL raw "$plist")" == https://* ]]
    [[ -n "$(plutil -extract SUPublicEDKey raw "$plist")" ]]
    [[ "$(plutil -extract SURequireSignedFeed raw "$plist")" == "true" ]]
    [[ "$(plutil -extract SUVerifyUpdateBeforeExtraction raw "$plist")" \
        == "true" ]]
    test ! -e "$APP_RESOURCES/InfoPlist.strings"
    test -f "$APP_RESOURCES/$menu_icon"
    [[ "$(sips -g hasAlpha "$app_icon_path" 2>/dev/null \
        | awk '/hasAlpha:/ { print $2 }')" == "yes" ]]
    [[ "$(sips -g hasAlpha "$APP_RESOURCES/$menu_icon" 2>/dev/null \
        | awk '/hasAlpha:/ { print $2 }')" == "yes" ]]
    bash "$PROJECT_ROOT/script/run_isolated_app_diagnostics.sh" "$APP_BUNDLE" \
        --diagnose-bundle --diagnose-session --diagnose-personal-completion --diagnose-candidate-window \
        --diagnose-settings --diagnose-updater
    local linked_libraries
    linked_libraries="$(otool -L "$APP_BINARY")"
    [[ "$linked_libraries" == *'@rpath/Sparkle.framework/Versions/B/Sparkle'* ]]
}

install_bundle() {
    mkdir -p "$INSTALL_DIRECTORY"
    "$LSREGISTER" -u "$INSTALLED_BUNDLE" >/dev/null 2>&1 || true
    # Mirror the staged bundle in place. --delete removes stale resources that
    # would otherwise invalidate the newly copied code signature.
    mkdir -p "$INSTALLED_BUNDLE"
    /usr/bin/rsync -a --delete "$APP_BUNDLE/" "$INSTALLED_BUNDLE/"
    "$LSREGISTER" -f "$INSTALLED_BUNDLE" >/dev/null 2>&1 || true
    xcrun swift "$PROJECT_ROOT/script/inspect_input_sources.swift" \
        --register "$INSTALLED_BUNDLE" "$BUNDLE_ID"
    xcrun swift "$PROJECT_ROOT/script/inspect_input_sources.swift" \
        "$INPUT_MODE_ID"
}

launch_input_method() {
    /usr/bin/open -n "$INSTALLED_BUNDLE"

    # Re-publish after the process has opened its InputMethodKit endpoint.
    # During development LaunchServices and TIS notice the replaced signed
    # bundle asynchronously, so wait for that invalidation before registering
    # the fresh mode one final time.
    sleep 3
    xcrun swift "$PROJECT_ROOT/script/inspect_input_sources.swift" \
        --register "$INSTALLED_BUNDLE" "$INPUT_MODE_ID"

    if [[ "$RESTORE_AIIME_SELECTION" == true &&
        "${AIIME_ALLOW_PROGRAMMATIC_SOURCE_SELECTION:-0}" == "1" ]]; then
        xcrun swift "$PROJECT_ROOT/script/inspect_input_sources.swift" \
            --select "$INPUT_MODE_ID" >/dev/null
    elif [[ "$RESTORE_AIIME_SELECTION" == true ]]; then
        echo "Build installed. Select Ni输入法 once from the macOS input menu."
        echo "Automatic TIS selection is intentionally disabled because macOS 26+"
        echo "can route the first session as raw ASCII after programmatic selection."
    fi
}

verify_input_method() {
    sleep 2
    codesign --verify --deep --strict "$INSTALLED_BUNDLE"
    test -f "$INSTALLED_BUNDLE/Contents/Frameworks/librime.1.dylib"
    test -f "$INSTALLED_BUNDLE/Contents/Resources/RimeData/aiime_pinyin.schema.yaml"
    test -f "$INSTALLED_BUNDLE/Contents/Resources/RimeData/aiime_pinyin_precise.schema.yaml"
    test -f "$INSTALLED_BUNDLE/Contents/Resources/RimeData/aiime_pinyin_broad.schema.yaml"
    plutil -extract InputMethodServerControllerClass raw \
        "$INSTALLED_BUNDLE/Contents/Info.plist"
    pgrep -x "$APP_NAME" >/dev/null
    xcrun swift "$PROJECT_ROOT/script/inspect_input_sources.swift" \
        "$INPUT_MODE_ID"
    echo "$DISPLAY_NAME is installed and running from: $INSTALLED_BUNDLE"
}

# Fail before staging or running preference-mutating diagnostics when a system
# copy exists. This per-user developer workflow is not a PKG installation test.
if [[ "$MODE" != "--stage-only" && "$MODE" != "stage-only" ]]; then
    ensure_single_install_target
    echo "verification_scope=development_user_installation"
    echo "package_install_validation=not_performed"
    echo "menu_switch_validation=not_performed"
    echo "physical_keyboard_validation=not_performed"
fi

build_input_method
stage_bundle

if [[ "$MODE" == "--stage-only" || "$MODE" == "stage-only" ]]; then
    echo "$DISPLAY_NAME bundle staged at: $APP_BUNDLE"
    exit 0
fi

trap cleanup_staged_bundle EXIT
prepare_input_source_for_rebuild
stop_running_input_method
install_bundle
cleanup_staged_bundle

case "$MODE" in
    run)
        launch_input_method
        ;;
    --debug|debug)
        lldb -- "$INSTALLED_BUNDLE/Contents/MacOS/$APP_NAME"
        ;;
    --logs|logs)
        launch_input_method
        /usr/bin/log stream --info --style compact \
            --predicate "process == \"$APP_NAME\""
        ;;
    --telemetry|telemetry)
        launch_input_method
        /usr/bin/log stream --info --style compact \
            --predicate "subsystem == \"$BUNDLE_ID\""
        ;;
    --verify|verify)
        launch_input_method
        verify_input_method
        ;;
    *)
        echo "usage: $0 [run|--debug|--logs|--telemetry|--verify|--stage-only]" >&2
        exit 2
        ;;
esac
