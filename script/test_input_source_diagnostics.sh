#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COLLECTOR="$PROJECT_ROOT/Sources/NiInputSourceDiagnostics/main.swift"
TRACE="$PROJECT_ROOT/Sources/AIIMEDiagnostics/InputSourceTrace.swift"
CONTEXT="$PROJECT_ROOT/Sources/AIIMEDiagnostics/InputSourceSessionContext.swift"
HEALTH_READER="$PROJECT_ROOT/Sources/AIIMEDiagnostics/InputSourceHealthReader.swift"
bash -n "$PROJECT_ROOT/script/capture_input_source_diagnostics.sh"
bash -n "$PROJECT_ROOT/resources/ObserveInstallation.command"
for value in 61 -1 invalid 001 ''; do
    if bash "$PROJECT_ROOT/script/capture_input_source_diagnostics.sh" "$value" >/dev/null 2>&1; then
        echo "FAIL: invalid duration accepted" >&2; exit 1
    else
        result=$?
        [[ "$result" == 2 ]]
    fi
done
if rg -q 'TIS(Register|Enable|Disable|Select)|/usr/bin/open|killall|pkill|kickstart|/usr/bin/defaults|SecItem|NSPasteboard|SessionCreate|CFPreferencesSet' "$COLLECTOR" "$CONTEXT" "$HEALTH_READER"; then
    echo 'FAIL: collector contains state-changing or private-data APIs' >&2; exit 1
fi
if rg -q 'TIS|Process\(|FileHandle|Data\(contentsOf' <(sed '/^[[:space:]]*\/\//d' "$TRACE"); then
    echo 'FAIL: runtime trace must not query system state, spawn children or perform file IO' >&2; exit 1
fi
grep -Fq 'run(lsregister, ["-dump"]' "$COLLECTOR"
grep -Fq '"pid=,lstart=,comm="' "$COLLECTOR"
grep -Fq '"menu_visibility": "not_verified"' "$COLLECTOR"
grep -Fq '.posixPermissions: 0o600' "$COLLECTOR"
grep -Fq 'SessionGetInfo(callerSecuritySession' "$CONTEXT"
grep -Fq 'Task.detached' "$COLLECTOR"
grep -Fq '"capture_complete": false' "$COLLECTOR"
grep -Fq 'try self.file.write(contentsOf:' "$COLLECTOR"
grep -Fq '"$DIAGNOSTIC_TOOL" --installation' "$PROJECT_ROOT/resources/ObserveInstallation.command"
grep -Fq '记录安装过程.command' "$PROJECT_ROOT/script/stage_diagnostic_tools.sh"
for staging_script in package_release.sh notarize_release.sh; do
    if grep -Eq 'stage_diagnostic_tools|记录安装过程.command|采集诊断日志.command|/诊断工具' "$PROJECT_ROOT/script/$staging_script"; then
        echo 'FAIL: public DMG must not include diagnostic-only extras' >&2; exit 1
    fi
    grep -Fq 'resources/DMG-README.txt' "$PROJECT_ROOT/script/$staging_script"
done
observer_line="$(grep -n 'let observers = ' "$COLLECTOR" | cut -d: -f1)"
baseline_line="$(grep -n 'try await captureRegistration("before")' "$COLLECTOR" | cut -d: -f1)"
[[ "$observer_line" -lt "$baseline_line" ]]
echo 'PASS: diagnostic collector safety and argument checks (no installation or input-source mutation)'
