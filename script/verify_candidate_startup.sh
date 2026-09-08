#!/usr/bin/env bash
set -euo pipefail

# Exercise the production candidate controller through LaunchServices without
# registering a second input method or touching the user's active IMK session.
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_APP="${1:?usage: verify_candidate_startup.sh /absolute/path/to/AIIME.app}"
test -x "$SOURCE_APP/Contents/MacOS/AIIME"
WORK_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/ni-candidate-startup.XXXXXX")"
TEST_APP="$WORK_ROOT/Ni Candidate Startup Check.app"
mkdir -p "$PROJECT_ROOT/.build/candidate-startup-check"
LOG_ROOT="$(mktemp -d "$PROJECT_ROOT/.build/candidate-startup-check/run.XXXXXX")"
BUILD_ID="$(plutil -extract AIIMEBuildIdentifier raw "$SOURCE_APP/Contents/Info.plist")"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
cleanup() {
    "$LSREGISTER" -u "$TEST_APP" >/dev/null 2>&1 || true
    rm -rf "$WORK_ROOT"
}
trap cleanup EXIT
mkdir -p "$LOG_ROOT"

POSTINSTALL="$PROJECT_ROOT/resources/installer-scripts/postinstall"
sh -n "$POSTINSTALL"
# Ignore comments; reject the old hidden-launch option on any executable path.
if sed '/^[[:space:]]*#/d' "$POSTINSTALL" | rg '/usr/bin/open.*(-j|--hide)'; then
    echo "FAIL: installer hides the input method" >&2
    exit 1
fi
rg -q 'launch_status=deferred_to_system_input_selection' "$POSTINSTALL"
if sed '/^[[:space:]]*#/d' "$POSTINSTALL" | rg -q '/usr/bin/open|start_input_method'; then
    echo "FAIL: installer prelaunches Ni before PackageKit final registration" >&2
    exit 1
fi

ditto "$SOURCE_APP" "$TEST_APP"
PLIST="$TEST_APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string com.bluuemp.ni.candidate-startup-check "$PLIST"
plutil -replace CFBundleName -string 'Ni Candidate Startup Check' "$PLIST"
plutil -replace CFBundleDisplayName -string 'Ni Candidate Startup Check' "$PLIST"
for key in TISInputSourceID ComponentInputModeDict InputMethodConnectionName \
    InputMethodServerControllerClass InputMethodServerDataSourceClass \
    InputMethodServerDelegateClass InputMethodSessionController; do
    plutil -remove "$key" "$PLIST" 2>/dev/null || true
done
codesign --force --sign - "$TEST_APP"

for mode in background hidden; do
    run_id="$(uuidgen)"
    flags=(-W -n -g)
    expected_hidden=false
    if [[ "$mode" == hidden ]]; then
        flags+=(-j)
        expected_hidden=true
    fi
    /usr/bin/open "${flags[@]}" \
        --stdout "$LOG_ROOT/$mode.log" --stderr "$LOG_ROOT/$mode.stderr.log" \
        "$TEST_APP" --args --diagnose-candidate-startup --diagnostic-run-id "$run_id"
    cat "$LOG_ROOT/$mode.log"
    bash "$PROJECT_ROOT/script/validate_startup_result.sh" \
        "$LOG_ROOT/$mode.log" "$run_id" "$BUILD_ID" "$expected_hidden"
done
echo "check_logs=$LOG_ROOT"
echo "PASS: installer launch flags, first presentation, legacy hidden launch, focus, ownership and dismissal"
