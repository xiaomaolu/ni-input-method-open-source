#!/usr/bin/env bash
set -euo pipefail
# Build only a standalone CLI. Do not stage/register/launch the IME.
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CAPTURE_SECONDS="${1-15}"
case "$CAPTURE_SECONDS" in
    ''|*[!0-9]*) echo 'Usage: bash script/capture_input_source_diagnostics.sh [seconds: 0...60]' >&2; exit 2 ;;
esac
if [[ "$#" -gt 1 || ${#CAPTURE_SECONDS} -gt 2 ]] || (( 10#$CAPTURE_SECONDS > 60 )); then
    echo 'Expected one duration between 0 and 60 seconds.' >&2
    exit 2
fi
swift build --package-path "$PROJECT_ROOT" --product NiInputSourceDiagnostics
BIN_PATH="$(swift build --package-path "$PROJECT_ROOT" --show-bin-path)"
exec "$BIN_PATH/NiInputSourceDiagnostics" "$CAPTURE_SECONDS"
