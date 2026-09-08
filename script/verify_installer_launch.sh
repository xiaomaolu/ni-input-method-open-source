#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Run a mechanically redirected copy of the WHOLE postinstall, never the real
# installer. All session/registration commands are a rejecting mock, and every
# writable path is under this one disposable fixture directory.
FIXTURE_ROOT="$(mktemp -d /tmp/ni-postinstall-test.XXXXXX)"
trap 'rm -rf "$FIXTURE_ROOT"' EXIT
export FIXTURE_COMMAND="$FIXTURE_ROOT/mock"
export FIXTURE_ACTIONS="$FIXTURE_ROOT/actions.log"
install -m 755 "$PROJECT_ROOT/Tests/Fixtures/installer-command-mock.sh" "$FIXTURE_COMMAND"
mkdir -p "$FIXTURE_ROOT/AIIME.app/Contents/MacOS"
install -m 755 /usr/bin/true "$FIXTURE_ROOT/AIIME.app/Contents/MacOS/AIIME"
sed \
    -e "s|^APP=.*|APP=\"$FIXTURE_ROOT/AIIME.app\"|" \
    -e "s|^LOG_FILE=.*|LOG_FILE=\"$FIXTURE_ROOT/install.log\"|" \
    -e 's|/usr/bin/stat|"$FIXTURE_COMMAND" stat|g' \
    -e 's|/usr/bin/id|"$FIXTURE_COMMAND" id|g' \
    -e 's|/usr/bin/uname|"$FIXTURE_COMMAND" uname|g' \
    -e 's|/usr/bin/lipo|"$FIXTURE_COMMAND" lipo|g' \
    -e 's|/usr/libexec/PlistBuddy|"$FIXTURE_COMMAND" plist|g' \
    -e 's|/usr/bin/dscl|"$FIXTURE_COMMAND" dscl|g' \
    -e 's|/bin/launchctl|"$FIXTURE_COMMAND" launchctl|g' \
    "$PROJECT_ROOT/resources/installer-scripts/postinstall" > "$FIXTURE_ROOT/postinstall"
for scenario in normal registration_failure no_gui bad_identity bad_arch missing_executable; do
    export FIXTURE_SCENARIO="$scenario"
    : > "$FIXTURE_ACTIONS"
    : > "$FIXTURE_ROOT/install.log"
    if [[ "$scenario" == missing_executable ]]; then
        chmod 644 "$FIXTURE_ROOT/AIIME.app/Contents/MacOS/AIIME"
    fi
    status=0
    /bin/sh "$FIXTURE_ROOT/postinstall" || status=$?
    case "$scenario" in
        normal|registration_failure)
            [[ "$status" == 0 ]]
            [[ "$(grep -c '^launchctl ' "$FIXTURE_ACTIONS")" == 1 ]]
            grep -Fq -- '--reconcile-installed-input-source' "$FIXTURE_ACTIONS"
            grep -Fq 'launch_status=deferred_to_system_input_selection' "$FIXTURE_ROOT/install.log"
            if [[ "$scenario" == registration_failure ]]; then
                grep -Fq 'activation_status=needs_attention' "$FIXTURE_ROOT/install.log"
                ! grep -Fq 'Registration policy applied;' "$FIXTURE_ROOT/install.log"
            else
                grep -Fq 'Registration policy applied;' "$FIXTURE_ROOT/install.log"
            fi
            ;;
        no_gui)
            [[ "$status" == 0 ]]
            ! grep -q '^launchctl ' "$FIXTURE_ACTIONS"
            ;;
        *)
            [[ "$status" == 1 ]]
            ! grep -q '^launchctl ' "$FIXTURE_ACTIONS"
            ;;
    esac
    ! grep -Eq 'lsregister|/usr/bin/open|kickstart|--enable-input-source' "$FIXTURE_ACTIONS"
    echo "PASS: postinstall fixture $scenario"
done
echo "PASS: 6 complete mocked postinstall cases; no host registration or launch"
