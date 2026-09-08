#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fixture_dir="$(mktemp -d "${TMPDIR:-/tmp}/ni-startup-result-test.XXXXXX")"
trap 'rm -f "$fixture_dir/test.log"; rmdir "$fixture_dir"' EXIT
valid=$'run_id=test-run\nbuild_id=test-build\nlaunch_hidden=false\nhidden_before_empty=false\nidle_preserved=true\nfirst_presentation=true\nstable_surface=true\nfocus_preserved=true\ndismissed=true\nresult=PASS'
check() {
    local text="$1" expected="$2"
    printf '%s\n' "$text" > "$fixture_dir/test.log"
    local actual=FAIL
    if bash "$PROJECT_ROOT/script/validate_startup_result.sh" "$fixture_dir/test.log" test-run test-build false; then actual=PASS; fi
    [[ "$actual" == "$expected" ]]
}
check "$valid" PASS
check "$valid"$'\nresult=FAIL' FAIL
check "$valid"$'\nresult=PASS' FAIL
check "${valid/test-run/old-run}" FAIL
check "${valid/test-build/old-build}" FAIL
check "${valid/first_presentation=true/first_presentation=false}" FAIL
check "${valid/hidden_before_empty=false/hidden_before_empty=true}" FAIL
echo 'PASS: 7 isolated startup-result cases'
