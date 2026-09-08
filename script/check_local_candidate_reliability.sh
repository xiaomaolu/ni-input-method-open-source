#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODEL_SOURCE="${1:?Expected an installed model directory containing model.gguf and manifest.json}"
MODEL_ID="${2:-qwen35-08b-q4}"
case "$MODEL_ID" in qwen35-08b-q4|qwen3-06b-q8) ;; *) exit 2 ;; esac
test -f "$MODEL_SOURCE/model.gguf"
test -f "$MODEL_SOURCE/manifest.json"
swift build --package-path "$PROJECT_ROOT" --product NiLocalModelSmokeTest
CHECK_ROOT="$(mktemp -d /tmp/ni-candidate-check.XXXXXX)"
cleanup() {
    case "$CHECK_ROOT" in /tmp/ni-candidate-check.*) rm -rf "$CHECK_ROOT" ;; esac
}
trap cleanup EXIT
mkdir "$CHECK_ROOT/$MODEL_ID"
# Clone the fixture on APFS. No runtime.lock or preferences are shared with
# the installed input method or the settings preview.
cp -c "$MODEL_SOURCE/model.gguf" "$CHECK_ROOT/$MODEL_ID/model.gguf"
cp "$MODEL_SOURCE/manifest.json" "$CHECK_ROOT/$MODEL_ID/manifest.json"
BIN_DIRECTORY="$(swift build --package-path "$PROJECT_ROOT" --show-bin-path)"
"$BIN_DIRECTORY/NiLocalModelSmokeTest" \
    "$PROJECT_ROOT/.build/aiime-stage/AIIME.app/Contents/Helpers/LocalAI" \
    "$PROJECT_ROOT/.build/aiime-stage/AIIME.app/Contents/Helpers/NiLocalModelHost" \
    "$MODEL_ID" "$CHECK_ROOT" --candidate-check
