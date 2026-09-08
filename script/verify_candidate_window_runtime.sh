#!/usr/bin/env bash
set -euo pipefail

APP_NAME="AIIME"
BUNDLE_ID="com.bluuemp.inputmethod.aiime"
INPUT_MODE_ID="$BUNDLE_ID.pinyin"
INSTALLED_APP="/Library/Input Methods/$APP_NAME.app"
INSTALLED_BINARY="$INSTALLED_APP/Contents/MacOS/$APP_NAME"
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RECORD_DIRECTORY="$PROJECT_ROOT/dist/diagnostics"
WAIT_SECONDS=0

usage() {
    echo "usage: $0 [--wait seconds]" >&2
}

if [[ $# -gt 0 ]]; then
    if [[ "${1:-}" != "--wait" || $# -ne 2 || ! "${2:-}" =~ ^[0-9]+$ ]]; then
        usage
        exit 2
    fi
    [[ "$2" -le 60 ]] || { usage; exit 2; }
    WAIT_SECONDS="$2"
fi

mkdir -p "$RECORD_DIRECTORY"
timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
record_path="$RECORD_DIRECTORY/candidate-window-runtime-$timestamp-$(uuidgen).log"
exec > >(tee "$record_path") 2>&1

echo "check=candidate_window_runtime"
echo "check_scope=process_identity_and_candidate_panel_logs"
echo "menu_switch_validation=not_performed"
echo "physical_keyboard_validation=not_performed"
echo "checked_at=$timestamp"
echo "checked_epoch=$(date +%s)"
echo "installed_app=$INSTALLED_APP"

result="PASS"
mark_failure() {
    result="FAIL"
    echo "failure=$1"
}

if [[ ! -x "$INSTALLED_BINARY" ]]; then
    mark_failure "canonical installed input method is missing"
    echo "result=$result"
    echo "record=$record_path"
    exit 1
fi

version="$(plutil -extract CFBundleShortVersionString raw \
    "$INSTALLED_APP/Contents/Info.plist" 2>/dev/null || echo unknown)"
bundle_build="$(plutil -extract CFBundleVersion raw \
    "$INSTALLED_APP/Contents/Info.plist" 2>/dev/null || echo unknown)"
build_id="$(plutil -extract AIIMEBuildIdentifier raw \
    "$INSTALLED_APP/Contents/Info.plist" 2>/dev/null || echo missing)"
binary_sha256="$(shasum -a 256 "$INSTALLED_BINARY" | awk '{print $1}')"
echo "version=$version"
echo "bundle_build=$bundle_build"
echo "build_id=$build_id"
echo "binary_sha256=$binary_sha256"

if ! codesign --verify --deep --strict "$INSTALLED_APP" >/dev/null 2>&1; then
    mark_failure "installed application signature is invalid"
fi

runtime_pid=""
for candidate_pid in $(pgrep -x "$APP_NAME" 2>/dev/null || true); do
    command_path="$(ps -p "$candidate_pid" -o comm= 2>/dev/null || true)"
    if [[ "$command_path" == "$INSTALLED_BINARY"* ]]; then
        runtime_pid="$candidate_pid"
    fi
done

if [[ -z "$runtime_pid" ]]; then
    mark_failure "canonical input-method process is not running"
    echo "result=$result"
    echo "record=$record_path"
    exit 1
fi

echo "runtime_pid=$runtime_pid"
runtime_started="$(ps -p "$runtime_pid" -o lstart= | xargs)"
echo "runtime_started=$runtime_started"

binary_modified_epoch="$(stat -f '%m' "$INSTALLED_BINARY")"
runtime_started_epoch="$(LC_ALL=C date -j -f '%a %b %e %T %Y' \
    "$runtime_started" '+%s' 2>/dev/null || echo 0)"
if [[ "$runtime_started_epoch" -gt 0 \
    && "$runtime_started_epoch" -lt "$binary_modified_epoch" ]]; then
    mark_failure "running process predates the installed binary"
fi

selected_sources="$(defaults read com.apple.HIToolbox \
    AppleSelectedInputSources 2>/dev/null || true)"
if [[ "$selected_sources" != *"$INPUT_MODE_ID"* ]]; then
    mark_failure "Ni input mode is not currently selected"
fi

read_lifecycle_logs() {
    /usr/bin/log show --style compact --last 12h --info --debug \
        --predicate "processIdentifier == $runtime_pid && subsystem == \"$BUNDLE_ID\" && category == \"Lifecycle\"" \
        2>/dev/null || true
}

read_candidate_logs() {
    /usr/bin/log show --style compact --last 12h --info --debug \
        --predicate "processIdentifier == $runtime_pid && subsystem == \"$BUNDLE_ID\" && category == \"CandidateWindow\"" \
        2>/dev/null || true
}

lifecycle_logs="$(read_lifecycle_logs)"
runtime_start_event="$(printf '%s\n' "$lifecycle_logs" \
    | rg 'Input method server started' | tail -n 1 || true)"
echo "runtime_start_event=${runtime_start_event:-missing}"
if [[ -z "$runtime_start_event" ]]; then
    mark_failure "runtime build identity telemetry is missing"
elif [[ "$runtime_start_event" != *"build=$build_id"* ]]; then
    mark_failure "running process build does not match installed build_id"
fi

deadline=$((SECONDS + WAIT_SECONDS))
candidate_logs=""
presentation_event=""
while true; do
    candidate_logs="$(read_candidate_logs)"
    presentation_event="$(printf '%s\n' "$candidate_logs" \
        | rg 'Candidate panel presentation (ready|failed)' \
        | tail -n 1 || true)"
    if [[ -n "$presentation_event" || "$SECONDS" -ge "$deadline" ]]; then
        break
    fi
    sleep 1
done

echo "candidate_surface_event=$(printf '%s\n' "$candidate_logs" \
    | rg 'Candidate surface prepared' | tail -n 1 || true)"
echo "candidate_presentation_event=${presentation_event:-missing}"

if [[ -z "$presentation_event" ]]; then
    mark_failure "candidate presentation was not exercised; select Ni and type nihao"
elif [[ "$presentation_event" =~ Candidate\ panel\ presentation\ ready.*visible=true.*window=([1-9][0-9]*) ]]; then
    echo "candidate_window_number=${BASH_REMATCH[1]}"
else
    mark_failure "candidate panel did not become a visible WindowServer window"
fi

echo "result=$result"
echo "record=$record_path"
if [[ "$result" != "PASS" ]]; then
    exit 1
fi
