#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$FIXTURE_ACTIONS"
command="$1"
shift
case "$command" in
    stat) echo fixtureuser ;;
    id)
        if [ "$FIXTURE_SCENARIO" = no_gui ]; then echo 0; else echo 501; fi
        ;;
    uname) echo arm64 ;;
    seal) [ "$FIXTURE_SCENARIO" != bad_seal ] ;;
    lipo) [ "$FIXTURE_SCENARIO" != bad_arch ] ;;
    plist)
        if [ "$FIXTURE_SCENARIO" = bad_identity ]; then echo com.example.unrelated
        elif echo "$*" | grep -Fq "Menu.app"; then echo com.bluuemp.ni.menubar
        else echo com.bluuemp.inputmethod.aiime; fi
        ;;
    dscl) echo 'NFSHomeDirectory: /mock/fixtureuser' ;;
    receipt)
        echo '<?xml version="1.0"?><plist version="1.0"><dict><key>install-time</key><integer>100</integer></dict></plist>'
        ;;
    launchctl)
        if [ "${1:-}" = asuser ] && [ "${FIXTURE_SCENARIO#upgrade_}" != "$FIXTURE_SCENARIO" ]; then
            [ "$2" = 501 ] || exit 98
            if [ "$FIXTURE_SCENARIO" = upgrade_enabled ] || [ "$FIXTURE_SCENARIO" = upgrade_legacy_enabled ]; then
                echo 'installed=true registered=true enabled=true selected=true'
            elif [ "$FIXTURE_SCENARIO" = upgrade_unknown ]; then
                echo 'installed=true registered=true enabled=true selected=false'
                echo 'configured_enabled=unknown'
            elif [ "$FIXTURE_SCENARIO" = upgrade_stale_enabled ]; then
                echo 'installed=true registered=true enabled=true selected=false'
                echo 'configured_enabled=false'
            else
                echo 'installed=true registered=true enabled=false selected=false'
            fi
            exit 0
        fi
        # Reject everything except the one isolated companion bootstrap.
        [ "$#" = 3 ] && [ "$1" = bootstrap ] && [ "$2" = gui/501 ] || exit 98
        [ "$3" = "$(dirname "$FIXTURE_ACTIONS")/agent.plist" ] || exit 98
        [ "$FIXTURE_SCENARIO" != companion_failure ]
        ;;
    *) echo "Unexpected system command: $command" >&2; exit 99 ;;
esac
