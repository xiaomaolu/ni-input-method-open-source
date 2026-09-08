#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGED_APP="$PROJECT_ROOT/.build/aiime-stage/AIIME.app"
PREVIEW_APP="$PROJECT_ROOT/.build/local-model-preview/Ni Local Models Preview.app"
test -x "$STAGED_APP/Contents/MacOS/AIIME"
swift build --package-path "$PROJECT_ROOT" --product AIIME
pkill -f '/Ni Local Models Preview[.]app/Contents/MacOS/AIIME' >/dev/null 2>&1 || true
mkdir -p "$(dirname "$PREVIEW_APP")"
ditto "$STAGED_APP" "$PREVIEW_APP"
cp "$(swift build --package-path "$PROJECT_ROOT" --show-bin-path)/AIIME" "$PREVIEW_APP/Contents/MacOS/AIIME"
PLIST="$PREVIEW_APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string com.bluuemp.ni.localmodels.preview "$PLIST"
plutil -replace CFBundleName -string 'Ni Local Models Preview' "$PLIST"
plutil -replace CFBundleDisplayName -string 'Ni 本地模型测试' "$PLIST"
for key in TISInputSourceID ComponentInputModeDict InputMethodConnectionName \
    InputMethodServerControllerClass InputMethodServerDataSourceClass \
    InputMethodServerDelegateClass InputMethodSessionController; do
    plutil -remove "$key" "$PLIST" 2>/dev/null || true
done
codesign --force --sign - "$PREVIEW_APP"
# Allow a specific settings page to be previewed without changing the live IME.
if [ "$#" -eq 0 ]; then
    set -- --show-local-models
fi
open -n "$PREVIEW_APP" --args --show-settings "$@"
