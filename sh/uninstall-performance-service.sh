#!/bin/bash
set -euo pipefail
shopt -s nullglob

TARGET_SCRIPT=/usr/local/sbin/set-cpu-performance.sh
SERVICE_PATH=/etc/systemd/system/cpu-performance.service
TIMER_PATH=/etc/systemd/system/cpu-performance.timer

log() {
    printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

usage() {
    printf '%s\n' \
        'Usage: sudo bash sh/uninstall-performance-service.sh [--dry-run]' \
        '--dry-run: Print the uninstall plan only; do not run systemctl or delete files. No sudo required.' \
        'Uninstall stops and disables the timer and service, removes installed files, and preserves backups and project source.' \
        'It does not restore the current CPU governor/EPP or automatically restore pre-existing files with the same names.'
}

stop_unit() {
    local unit=$1 load_state active_state
    if ! load_state=$(systemctl show "$unit" -p LoadState --value); then
        log "[FAIL] Cannot query $unit; aborting uninstall."
        return 1
    fi
    if [[ "$load_state" == not-found ]]; then
        log "[SKIP] $unit is not installed or has already been uninstalled."
        return 0
    fi
    log "Stop and disable: $unit; LoadState=$load_state"
    if ! systemctl disable --now "$unit"; then
        log "[FAIL] Cannot stop or disable $unit; installed files will not be removed."
        return 1
    fi
    if ! active_state=$(systemctl show "$unit" -p ActiveState --value); then
        log "[FAIL] Cannot confirm that $unit has stopped; installed files will not be removed."
        return 1
    fi
    case "$active_state" in
        inactive) ;;
        failed) systemctl reset-failed "$unit" || return 1 ;;
        *) log "[FAIL] $unit is $active_state; it has not been confirmed stopped."; return 1 ;;
    esac
    log "[SUCCESS] $unit has been stopped and disabled."
}

uninstall_files() {
    local target
    log 'Reload systemd configuration and query installed units.'
    systemctl daemon-reload || return 1
    stop_unit cpu-performance.timer || return 1
    stop_unit cpu-performance.service || return 1
    for target in "$TIMER_PATH" "$SERVICE_PATH" "$TARGET_SCRIPT"; do
        if [[ -e "$target" || -L "$target" ]]; then
            if ! rm -f -- "$target"; then
                log "[FAIL] Cannot remove: $target; completed operations are not automatically rolled back."
                return 1
            fi
            log "[REMOVED] $target"
        else
            log "[SKIP] File does not exist: $target"
        fi
    done
    systemctl daemon-reload || return 1
    log '[DONE] Automatic configuration and periodic enforcement have been uninstalled.'
}

main() {
    local dry_run=false argument target backup
    for argument in "$@"; do
        case "$argument" in
            --dry-run) dry_run=true ;;
            -h|--help) usage; return 0 ;;
            *) usage >&2; return 2 ;;
        esac
    done
    if [[ "$dry_run" == false ]]; then
        if ((EUID != 0)); then
            log '[FAIL] Uninstall requires root privileges. Use sudo bash sh/uninstall-performance-service.sh.'
            return 1
        fi
        if [[ ! -d /run/systemd/system ]] || ! command -v systemctl >/dev/null; then
            log '[FAIL] systemd is not running in this environment; cannot confirm that services have stopped. No files will be removed.'
            return 1
        fi
    fi
    log "Uninstall settings: dry-run=$dry_run"
    log 'Execution order: stop and disable cpu-performance.timer, then cpu-performance.service, then remove files and reload systemd.'
    for target in "$TIMER_PATH" "$SERVICE_PATH" "$TARGET_SCRIPT"; do
        log "Uninstall target: $target"
        for backup in "$target".bak.*; do
            log "[BACKUP PRESERVED] $backup"
        done
    done
    log '[NOTE] The current CPU governor/EPP is unchanged; old backups are not automatically restored; project source and historical logs are preserved.'
    if [[ "$dry_run" == true ]]; then
        log '[PREVIEW COMPLETE] No systemctl commands were run and no files were removed.'
        return 0
    fi
    if ! uninstall_files; then
        log '[FAIL] Uninstall is incomplete; resolve the errors above and retry. Completed operations are not automatically rolled back.'
        return 1
    fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
