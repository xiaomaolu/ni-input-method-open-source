#!/usr/bin/env bash
set -euo pipefail
SOURCE_APP="${1:?Expected source application bundle}"
shift
[[ -f "$SOURCE_APP/Contents/Info.plist" && "$#" -gt 0 ]]
for diagnostic in "$@"; do
    case "$diagnostic" in
        --diagnose-bundle|--diagnose-engine|--diagnose-session|--diagnose-candidate-window|--diagnose-settings|--diagnose-updater|--diagnose-input-source-health|--diagnose-personal-completion) ;;
        *) echo "Not an isolated component diagnostic: $diagnostic" >&2; exit 2 ;;
    esac
done
WORK_ROOT="$(mktemp -d /tmp/ni-isolated-components.XXXXXX)"
ISOLATED_APP="$WORK_ROOT/Ni Component Check.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
cleanup() {
    "$LSREGISTER" -u "$ISOLATED_APP" >/dev/null 2>&1 || true
    case "$WORK_ROOT" in /tmp/ni-isolated-components.*) rm -rf "$WORK_ROOT" ;; esac
}
trap cleanup EXIT
ditto "$SOURCE_APP" "$ISOLATED_APP"
ISOLATED_ID="com.bluuemp.ni.component-check.$(uuidgen | tr '[:upper:]' '[:lower:]')"
INFO_PLIST="$ISOLATED_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ISOLATED_ID" "$INFO_PLIST"
for key in TISInputSourceID ComponentInputModeDict InputMethodConnectionName; do
    /usr/libexec/PlistBuddy -c "Delete :$key" "$INFO_PLIST" >/dev/null 2>&1 || true
done
codesign --force --sign - "$ISOLATED_APP"
EXECUTABLE="$(plutil -extract CFBundleExecutable raw "$INFO_PLIST")"
printf 'diagnostic_preferences_identity=%s\n' "$ISOLATED_ID"
printf '%s\n' 'diagnostic_scope=isolated_components_not_installed_input_method'
for diagnostic in "$@"; do
    "$ISOLATED_APP/Contents/MacOS/$EXECUTABLE" "$diagnostic"
done
