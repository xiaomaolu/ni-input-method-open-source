#!/usr/bin/env bash
set -euo pipefail

# Compile the production adapter against fake TIS operations. This does not
# import Carbon, register an app, or touch the user's enabled input sources.
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
probe_dir="$(mktemp -d "${TMPDIR:-/tmp}/ni-enable-regression.XXXXXX")"
trap 'rm -f "$probe_dir/probe.swift"; rmdir "$probe_dir"' EXIT
{
    cat "$PROJECT_ROOT/Tests/Fixtures/InputSourceEnablementProbe.swift"
    sed -n '/^private func enableInputSource(/,/^private func waitForInputMethodRegistration(/p' \
        "$PROJECT_ROOT/Sources/AIIME/main.swift" | sed '$d'
} > "$probe_dir/probe.swift"
grep -q '^private func enableInputSource(' "$probe_dir/probe.swift"
grep -q '^private func enablePrimaryInputMode(' "$probe_dir/probe.swift"
swift "$probe_dir/probe.swift"
