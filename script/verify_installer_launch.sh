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
mkdir -p "$FIXTURE_ROOT/AIIME.app/Contents/MacOS" "$FIXTURE_ROOT/Menu.app/Contents/MacOS"
install -m 755 /usr/bin/true "$FIXTURE_ROOT/Menu.app/Contents/MacOS/NiMenuBar"
touch "$FIXTURE_ROOT/agent.plist"
install -m 755 /usr/bin/true "$FIXTURE_ROOT/AIIME.app/Contents/MacOS/AIIME"
sed \
    -e "s|^APP=.*|APP=\"$FIXTURE_ROOT/AIIME.app\"|" \
    -e "s|^MENU_APP=.*|MENU_APP=\"$FIXTURE_ROOT/Menu.app\"|" \
    -e "s|^AGENT=.*|AGENT=\"$FIXTURE_ROOT/agent.plist\"|" \
    -e "s|^LOG_FILE=.*|LOG_FILE=\"$FIXTURE_ROOT/install.log\"|" \
    -e "s|^STATE_FILE=.*|STATE_FILE=\"$FIXTURE_ROOT/upgrade.plist\"|" \
    -e 's|/usr/bin/stat|"$FIXTURE_COMMAND" stat|g' \
    -e 's|/usr/bin/id|"$FIXTURE_COMMAND" id|g' \
    -e 's|/usr/bin/uname|"$FIXTURE_COMMAND" uname|g' \
    -e 's|/usr/bin/codesign|"$FIXTURE_COMMAND" seal|g' \
    -e 's|/usr/bin/lipo|"$FIXTURE_COMMAND" lipo|g' \
    -e 's|/usr/libexec/PlistBuddy|"$FIXTURE_COMMAND" plist|g' \
    -e 's|/usr/bin/dscl|"$FIXTURE_COMMAND" dscl|g' \
    -e 's|/bin/launchctl|"$FIXTURE_COMMAND" launchctl|g' \
    "$PROJECT_ROOT/resources/installer-scripts/postinstall" > "$FIXTURE_ROOT/postinstall"
for scenario in normal companion_failure no_gui bad_seal bad_identity bad_arch missing_companion missing_executable; do
    export FIXTURE_SCENARIO="$scenario"
    : > "$FIXTURE_ACTIONS"
    : > "$FIXTURE_ROOT/install.log"
    if [[ "$scenario" == missing_executable ]]; then
        chmod 644 "$FIXTURE_ROOT/AIIME.app/Contents/MacOS/AIIME"
    fi
    if [[ "$scenario" == missing_companion ]]; then
        chmod 644 "$FIXTURE_ROOT/Menu.app/Contents/MacOS/NiMenuBar"
    else
        chmod 755 "$FIXTURE_ROOT/Menu.app/Contents/MacOS/NiMenuBar"
    fi
    status=0
    /bin/sh "$FIXTURE_ROOT/postinstall" || status=$?
    case "$scenario" in
        normal|companion_failure)
            [[ "$status" == 0 ]]
            [[ "$(grep -c '^launchctl ' "$FIXTURE_ACTIONS")" == 1 ]]
            grep -Fq -- 'launchctl bootstrap gui/501' "$FIXTURE_ACTIONS"
            grep -Fq 'launch_status=deferred_to_system_input_selection' "$FIXTURE_ROOT/install.log"
            if [[ "$scenario" == companion_failure ]]; then
                grep -Fq 'companion_status=needs_attention' "$FIXTURE_ROOT/install.log"
                ! grep -Fq 'companion_status=launch_requested' "$FIXTURE_ROOT/install.log"
            else
                grep -Fq 'companion_status=launch_requested' "$FIXTURE_ROOT/install.log"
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
echo "PASS: 8 complete mocked postinstall cases; no host registration or launch"

# Exercise the real preinstall snapshot block with every side effect redirected.
chmod 755 "$FIXTURE_ROOT/AIIME.app/Contents/MacOS/AIIME"
sed -n '/^# Capture the user/,/^# Stop a previously loaded/p' \
    "$PROJECT_ROOT/resources/installer-scripts/preinstall" | sed '$d' \
    | sed -e "s|^STATE_FILE=.*|STATE_FILE=\"$FIXTURE_ROOT/upgrade.plist\"|" \
        -e "s|/Applications/Ni输入法.app/Contents/MacOS/NiMenuBar|$FIXTURE_ROOT/Menu.app/Contents/MacOS/NiMenuBar|g" \
        -e 's|/usr/sbin/pkgutil|"$FIXTURE_COMMAND" receipt|g' \
        -e 's|/bin/launchctl|"$FIXTURE_COMMAND" launchctl|g' > "$FIXTURE_ROOT/prepare-upgrade"
for scenario in upgrade_enabled upgrade_disabled upgrade_unknown upgrade_stale_enabled upgrade_legacy_enabled upgrade_legacy_disabled; do
    export FIXTURE_SCENARIO="$scenario"
    : > "$FIXTURE_ACTIONS"
    rm -f "$FIXTURE_ROOT/NiInputSourceSnapshot"
    chmod 755 "$FIXTURE_ROOT/Menu.app/Contents/MacOS/NiMenuBar"
    if [[ "$scenario" == upgrade_legacy_* ]]; then
        chmod 644 "$FIXTURE_ROOT/Menu.app/Contents/MacOS/NiMenuBar"
        install -m 755 /usr/bin/true "$FIXTURE_ROOT/NiInputSourceSnapshot"
    fi
    console_uid=501 console_user=fixtureuser /bin/sh "$FIXTURE_ROOT/prepare-upgrade"
    expected=false
    [[ "$scenario" == upgrade_enabled || "$scenario" == upgrade_legacy_enabled ]] && expected=true
    [[ "$(plutil -extract restoreEnabled raw "$FIXTURE_ROOT/upgrade.plist")" == "$expected" ]]
    [[ "$(plutil -extract restoreSelected raw "$FIXTURE_ROOT/upgrade.plist")" == "$expected" ]]
    [[ "$(plutil -extract previousReceiptTime raw "$FIXTURE_ROOT/upgrade.plist")" == 100 ]]
    [[ "$(plutil -extract targetBuild raw "$FIXTURE_ROOT/upgrade.plist")" == '' ]]
    chmod 755 "$FIXTURE_ROOT/Menu.app/Contents/MacOS/NiMenuBar"
    /bin/sh "$FIXTURE_ROOT/postinstall"
    [[ "$(plutil -extract targetBuild raw "$FIXTURE_ROOT/upgrade.plist")" == com.bluuemp.inputmethod.aiime ]]
    echo "PASS: paired pre/post installation snapshot $scenario"
done
