#!/bin/bash
set -euo pipefail

PROJECT_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
FIXTURE=$(mktemp -d)
trap 'rm -rf -- "$FIXTURE"' EXIT
source "$PROJECT_ROOT/sh/uninstall-performance-service.sh"
TARGET_SCRIPT="$FIXTURE/set-cpu-performance.sh"
SERVICE_PATH="$FIXTURE/cpu-performance.service"
TIMER_PATH="$FIXTURE/cpu-performance.timer"
CALLS="$FIXTURE/calls"
MISSING=false
FAIL_UNIT=''
ACTIVE_STATE=inactive

systemctl() {
    printf '%s\n' "$*" >> "$CALLS"
    case "$1" in
        show)
            if [[ "$4" == LoadState ]]; then
                if [[ "$MISSING" == true ]]; then printf 'not-found\n'; else printf 'loaded\n'; fi
            else
                printf '%s\n' "$ACTIVE_STATE"
            fi
            ;;
        disable) [[ "$3" != "$FAIL_UNIT" ]] ;;
        daemon-reload) return 0 ;;
        *) printf 'FAIL: unexpected systemctl command\n' >&2; return 1 ;;
    esac
}

touch "$TARGET_SCRIPT" "$SERVICE_PATH" "$TIMER_PATH" "$TARGET_SCRIPT.bak.test" "$SERVICE_PATH.bak.test"
main --dry-run > "$FIXTURE/output"
[[ ! -e "$CALLS" && -e "$TARGET_SCRIPT" && -e "$SERVICE_PATH" && -e "$TIMER_PATH" ]]
main --help > "$FIXTURE/output"
if main --unknown > "$FIXTURE/output" 2>&1; then
    printf 'FAIL: unknown argument must fail\n'; exit 1
fi

FAIL_UNIT=cpu-performance.timer
if uninstall_files > "$FIXTURE/output"; then
    printf 'FAIL: stop failure must fail uninstall\n'; exit 1
fi
[[ -e "$TARGET_SCRIPT" && -e "$SERVICE_PATH" && -e "$TIMER_PATH" ]]
FAIL_UNIT=cpu-performance.service
if uninstall_files > "$FIXTURE/output"; then
    printf 'FAIL: service stop failure must fail uninstall\n'; exit 1
fi
[[ -e "$TARGET_SCRIPT" && -e "$SERVICE_PATH" && -e "$TIMER_PATH" ]]
FAIL_UNIT=''
ACTIVE_STATE=active
if uninstall_files > "$FIXTURE/output"; then
    printf 'FAIL: still-active unit must prevent deletion\n'; exit 1
fi
[[ -e "$TARGET_SCRIPT" && -e "$SERVICE_PATH" && -e "$TIMER_PATH" ]]
ACTIVE_STATE=inactive
printf '' > "$CALLS"
uninstall_files > "$FIXTURE/output"
[[ ! -e "$TARGET_SCRIPT" && ! -e "$SERVICE_PATH" && ! -e "$TIMER_PATH" ]]
[[ -e "$TARGET_SCRIPT.bak.test" && -e "$SERVICE_PATH.bak.test" ]]
printf '%s\n' 'disable --now cpu-performance.timer' 'disable --now cpu-performance.service' > "$FIXTURE/expected"
sed -n '/^disable /p' "$CALLS" > "$FIXTURE/actual"
cmp "$FIXTURE/expected" "$FIXTURE/actual"
MISSING=true
uninstall_files > "$FIXTURE/output"
grep -q 'not installed or has already been uninstalled' "$FIXTURE/output"
printf 'PASS: uninstall dry-run, arguments, timer-first order, stop failure safety, deletion, backup preservation, repeated uninstall\n'
