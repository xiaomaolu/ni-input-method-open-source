#!/usr/bin/env bash
set -euo pipefail
log_file="${1:?log file}"; run_id="${2:?run id}"; build_id="${3:?build id}"; hidden="${4:?hidden state}"
[[ -f "$log_file" ]]
expect_field() {
    local key="$1" value="$2"
    [[ "$(grep -c "^$key=" "$log_file")" == 1 ]] && grep -Fxq "$key=$value" "$log_file"
}
expect_field run_id "$run_id"
expect_field build_id "$build_id"
expect_field launch_hidden "$hidden"
expect_field hidden_before_empty "$hidden"
expect_field result PASS
for key in idle_preserved first_presentation stable_surface focus_preserved dismissed; do
    expect_field "$key" true
done
