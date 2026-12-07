#!/usr/bin/env bash
set -euo pipefail

# Static checks only: never execute installer scripts or mutate a real source.
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
POSTINSTALL="$PROJECT_ROOT/resources/installer-scripts/postinstall"
PREINSTALL="$PROJECT_ROOT/resources/installer-scripts/preinstall"
MAIN="$PROJECT_ROOT/Sources/AIIME/main.swift"
PACKAGE_SCRIPT="$PROJECT_ROOT/script/package_release.sh"
BUILD_SCRIPT="$PROJECT_ROOT/script/build_and_run.sh"
SETTINGS_REPAIR="$PROJECT_ROOT/Sources/AIIME/Settings/DiagnosticsSettingsModel.swift"

# Cover the user-facing repair entrypoint, not just the package installer.
if rg -q 'kickstart|"-j"|waitUntilExit|readDataToEndOfFile|Ni输入法运行正常|核心输入功能正常' "$SETTINGS_REPAIR"; then
    echo "FAIL: Settings repair must not restart/hide the IME or overstate readiness" >&2
    exit 1
fi
grep -Fq 'arguments: ["--refresh-input-source"]' "$SETTINGS_REPAIR"
grep -Fq 'guard launch.succeeded else' "$SETTINGS_REPAIR"
grep -Fq 'DiagnosticCommandRunner.run' "$SETTINGS_REPAIR"
if rg -q 'keyCode=|rimeKey=' "$PROJECT_ROOT/Sources/AIIME/InputController.swift"; then
    echo "FAIL: input events must not log reconstructable keystrokes" >&2
    exit 1
fi
if rg -q 'AIIMEKeychain\.read|SecItemCopyMatching' "$PROJECT_ROOT/Sources/AIIME/InputController.swift"; then
    echo "FAIL: input callbacks must not synchronously query keychain items" >&2
    exit 1
fi

sh -n "$PREINSTALL"
sh -n "$POSTINSTALL"
active_script="$(sed '/^[[:space:]]*#/d' "$POSTINSTALL")"

if rg -q -- '--diagnose-(engine|session|candidate-window|candidate-startup|settings|updater|bundle)([[:space:]]|$)' <<< "$active_script"; then
    echo "FAIL: recipient installation must not run application self-tests" >&2
    exit 1
fi
if rg -q '/usr/bin/open.*(-j|--hide)' <<< "$active_script"; then
    echo "FAIL: installer must not hide the input method" >&2
    exit 1
fi
if rg -q 'kickstart|pkill|--register-input-source-bundle|--ensure-input-source-registration|--enable-input-source|--reconcile-installed-input-source' <<< "$active_script"; then
    echo "FAIL: postinstall must not force background registration or restarts" >&2
    exit 1
fi
[[ "$(grep -c '/bin/launchctl bootstrap' <<< "$active_script")" == 1 ]]
grep -Fq '/bin/launchctl bootstrap "gui/$console_uid" "$AGENT"' <<< "$active_script"
grep -Fq 'companion_status=needs_attention' <<< "$active_script"
grep -Fq 'AGENT="/Library/LaunchAgents/com.bluuemp.inputmethod.aiime.registration.plist"' <<< "$active_script"
# Settings must share the real IMK lifecycle. No early settings event loop.
[[ "$(grep -c 'application.run()' "$MAIN")" == 1 ]]
! rg -q 'TISSelectInputSource|TISEnableInputSource|TISRegisterInputSource' "$PROJECT_ROOT/Sources/NiMenuBar/main.swift"
# Upgrade refresh must preserve the existing enabled source.
refresh_command="$(sed -n '/if CommandLine.arguments.contains("--refresh-input-source") {/,/Legacy explicit registration command/p' "$MAIN")"
! rg -q 'TISDisableInputSource' <<< "$refresh_command"
# Preference migrations must follow, not precede, all registration-only exits.
defaults_line="$(grep -n '^AIIMEPreferences.registerDefaults()' "$MAIN" | cut -d: -f1)"
diagnostic_line="$(grep -n '^if CommandLine.arguments.contains("--diagnose-input-source-registration")' "$MAIN" | cut -d: -f1)"
[[ "$defaults_line" -gt "$diagnostic_line" ]]
preinstall_active="$(sed '/^[[:space:]]*#/d' "$PREINSTALL")"
grep -Fq '/bin/launchctl bootout "$agent_target" || {' <<< "$preinstall_active"
grep -Fq 'while /usr/bin/pgrep -x AIIME' <<< "$preinstall_active"
if rg -q -- '--initial-install|--pkg-info|--pkgs' <<< "$active_script"; then
    echo "FAIL: receipt heuristics must not override existing inactive input sources" >&2
    exit 1
fi
grep -Fq 'activation_status=manual_enable_required' "$MAIN"
grep -Fq 'launch_status=deferred_to_system_input_selection' <<< "$active_script"
grep -Fq 'bundle_registration_owner=packagekit' <<< "$active_script"
if rg -q 'lsregister|LSREGISTER|/usr/bin/open|start_input_method|registered_aiime_paths' <<< "$active_script"; then
    echo "FAIL: postinstall must not race final PackageKit registration or prelaunch the IME" >&2
    exit 1
fi
grep -Fq 'verification_scope=development_user_installation' "$BUILD_SCRIPT"
grep -Fq 'package_install_validation=not_performed' "$BUILD_SCRIPT"
# The duplicate-install guard must run before stage diagnostics can mutate
# standard preferences; the function declaration alone does not satisfy this.
preflight_line="$(grep -n '^    ensure_single_install_target$' "$BUILD_SCRIPT" | cut -d: -f1)"
build_line="$(grep -n '^build_input_method$' "$BUILD_SCRIPT" | cut -d: -f1)"
[[ "$preflight_line" -lt "$build_line" ]]
for scope in check_scope=payload_and_menu_companion \
    menu_switch_validation=not_performed physical_keyboard_validation=not_performed; do
    grep -Fq "$scope" <<< "$active_script"
done
if rg -q 'registration completed successfully|input_source=ready' <<< "$active_script"; then
    echo "FAIL: registration flags must not claim end-to-end readiness" >&2
    exit 1
fi

# Prevent the safety change from silently dropping pre-distribution coverage.
for diagnostic in --diagnose-engine --diagnose-session; do
    grep -Fq -- "$diagnostic" "$PACKAGE_SCRIPT"
done
grep -Fq -- '--diagnose-session' "$BUILD_SCRIPT"
grep -Fq 'enable_action=requested' "$MAIN"
grep -Fq 'was_enabled=' "$MAIN"
registration_diagnostic="$(sed -n '/if CommandLine.arguments.contains("--diagnose-input-source") {/,/if CommandLine.arguments.contains("--diagnose-input-source-registration") {/p' "$MAIN")"
for scope in input_source=registered_and_enabled \
    menu_switch_validation=not_performed physical_keyboard_validation=not_performed; do
    grep -Fq "$scope" <<< "$registration_diagnostic"
done
if grep -Fq 'input_source=ready' <<< "$registration_diagnostic"; then
    echo "FAIL: TIS diagnostic overstates its validation scope" >&2
    exit 1
fi
bash "$PROJECT_ROOT/script/verify_installer_launch.sh"
bash "$PROJECT_ROOT/script/verify_installer_enable.sh"
gate_line="$(grep -n '^swift .*validate_release_acceptance.swift' "$PROJECT_ROOT/script/prepare_update.sh" | cut -d: -f1)"
key_line="$(grep -n '^actual_public_key=' "$PROJECT_ROOT/script/prepare_update.sh" | cut -d: -f1)"
[[ "$gate_line" -lt "$key_line" ]]
bash "$PROJECT_ROOT/script/test_startup_result.sh"
swift "$PROJECT_ROOT/script/test_release_acceptance.swift" "$PROJECT_ROOT"
echo "PASS: installer safety checks (static constraints, mocked launch and enable; no installation or menu verification)"
