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
    lipo) [ "$FIXTURE_SCENARIO" != bad_arch ] ;;
    plist)
        if [ "$FIXTURE_SCENARIO" = bad_identity ]; then echo com.example.unrelated
        else echo com.bluuemp.inputmethod.aiime; fi
        ;;
    dscl) echo 'NFSHomeDirectory: /mock/fixtureuser' ;;
    launchctl)
        # Do not execute any supplied command, even on successful fixtures.
        [ "$1" = asuser ] && [ "$2" = 501 ] || exit 98
        [ "$3" = /usr/bin/sudo ] && [ "$4" = -H ] || exit 98
        [ "$5" = -u ] && [ "$6" = fixtureuser ] || exit 98
        [ "$7" = /usr/bin/env ] || exit 98
        [ "$8" = HOME=/mock/fixtureuser ] || exit 98
        [ "$9" = USER=fixtureuser ] || exit 98
        shift 9
        [ "$1" = LOGNAME=fixtureuser ] || exit 98
        [ "$3" = --reconcile-installed-input-source ] && [ "$#" = 3 ] || exit 98
        [ "$FIXTURE_SCENARIO" != registration_failure ]
        ;;
    *) echo "Unexpected system command: $command" >&2; exit 99 ;;
esac
