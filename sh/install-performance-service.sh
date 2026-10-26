#!/bin/bash
set -euo pipefail

PROJECT_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
ENABLE_EPP=false
ENFORCE=false
DRY_RUN=false
TARGET_SCRIPT=/usr/local/sbin/set-cpu-performance.sh
SERVICE_PATH=/etc/systemd/system/cpu-performance.service
TIMER_PATH=/etc/systemd/system/cpu-performance.timer

log() {
    printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

usage() {
    printf '%s\n' \
        'Usage: sudo bash sh/install-performance-service.sh [--epp] [--enforce] [--dry-run]' \
        '--epp: Also configure supported EPP at startup; by default, only the governor is configured.' \
        '--enforce: Enable a timer to reapply settings every 30 seconds; by default, settings are applied only once at boot.' \
        '--dry-run: Print the configuration to be installed without modifying the CPU or installing services. No sudo required.' \
        'Reinstalling without --enforce disables periodic enforcement by this tool.'
}

for argument in "$@"; do
    case "$argument" in
        --epp) ENABLE_EPP=true ;;
        --enforce) ENFORCE=true ;;
        --dry-run) DRY_RUN=true ;;
        -h|--help) usage; exit 0 ;;
        *) usage; exit 2 ;;
    esac
done

if [[ "$DRY_RUN" == false ]] && ((EUID != 0)); then
    log '[FAIL] Installation requires root privileges. Use sudo bash sh/install-performance-service.sh.'
    exit 1
fi
if [[ "$DRY_RUN" == false ]] && { [[ ! -d /run/systemd/system ]] || ! command -v systemctl >/dev/null; }; then
    log '[FAIL] systemd is not running in this environment; cannot install the startup service.'
    exit 1
fi
if [[ "$DRY_RUN" == false && -n "${CPU_SYSFS_ROOT:-}" && "$CPU_SYSFS_ROOT" != /sys/devices/system/cpu ]]; then
    log '[FAIL] Installation does not accept a simulated sysfs path. Unset the CPU_SYSFS_ROOT environment variable.'
    exit 1
fi

STAGING=$(mktemp -d)
trap 'rm -rf -- "$STAGING"' EXIT
trap 'log "[FAIL] Installation interrupted at line $LINENO. Completed operations are not automatically rolled back; check the errors above and the printed backup paths."' ERR
log "Installation settings: EPP=$ENABLE_EPP; Enforce every 30 seconds=$ENFORCE"
bash -n "$PROJECT_ROOT/sh/set-cpu-performance.sh"
if [[ "$DRY_RUN" == false ]]; then
    bash "$PROJECT_ROOT/sh/set-cpu-performance.sh" status
    for manager in power-profiles-daemon.service tlp.service tuned.service cpufrequtils.service ondemand.service; do
        manager_state=$(systemctl is-active "$manager" 2>/dev/null || true)
        log "Power management service: $manager = ${manager_state:-unknown}"
        if [[ "$manager_state" == active ]]; then
            log "[WARNING] $manager is running and may override the governor/EPP; this script does not automatically disable it."
        fi
    done
fi

SOURCE_SERVICE="$PROJECT_ROOT/service/cpu-performance.service"
if [[ "$ENABLE_EPP" == true ]]; then
    SOURCE_SERVICE="$PROJECT_ROOT/service/cpu-performance-epp.service"
fi
log "Service configuration source: $SOURCE_SERVICE"
log "Timer configuration source: $PROJECT_ROOT/service/cpu-performance.timer"
cp -- "$SOURCE_SERVICE" "$STAGING/cpu-performance.service"
cp -- "$PROJECT_ROOT/service/cpu-performance.timer" "$STAGING/cpu-performance.timer"

if [[ "$DRY_RUN" == true ]]; then
    log "[PREVIEW] Script installation path: $TARGET_SCRIPT"
    printf '\n=== cpu-performance.service ===\n'
    cat "$STAGING/cpu-performance.service"
    printf '\n=== cpu-performance.timer ===\n'
    cat "$STAGING/cpu-performance.timer"
    log '[PREVIEW COMPLETE] CPU and systemd were not modified; only temporary configuration files were created and removed.'
    exit 0
fi

BACKUP_SUFFIX="$(date '+%Y%m%d-%H%M%S').$$"
for target in "$TARGET_SCRIPT" "$SERVICE_PATH" "$TIMER_PATH"; do
    if [[ -e "$target" || -L "$target" ]]; then
        cp -a -- "$target" "$target.bak.$BACKUP_SUFFIX"
        log "Backed up: $target.bak.$BACKUP_SUFFIX"
    fi
done
install -m 0755 "$PROJECT_ROOT/sh/set-cpu-performance.sh" "$TARGET_SCRIPT"
install -m 0644 "$STAGING/cpu-performance.service" "$SERVICE_PATH"
install -m 0644 "$STAGING/cpu-performance.timer" "$TIMER_PATH"
log "Installed: $TARGET_SCRIPT, $SERVICE_PATH, $TIMER_PATH"
if command -v systemd-analyze >/dev/null; then
    systemd-analyze verify "$SERVICE_PATH" "$TIMER_PATH"
fi
systemctl daemon-reload
systemctl disable --now cpu-performance.timer
systemctl enable cpu-performance.service
log 'Apply CPU settings immediately; the actual changes and read-back logs follow.'
if ! systemctl restart cpu-performance.service; then
    journalctl -u cpu-performance.service -n 60 --no-pager
    log '[FAIL] Service execution failed; the startup service may already be enabled. Resolve the issue using the logs. Periodic enforcement has not been enabled.'
    exit 1
fi
journalctl -u cpu-performance.service -n 60 --no-pager
if [[ "$ENFORCE" == true ]]; then
    systemctl enable --now cpu-performance.timer
    systemctl --no-pager list-timers cpu-performance.timer
    log '[NOTE] Periodic enforcement runs approximately every 30 seconds, not as a real-time lock; settings may briefly differ from performance after another program changes them.'
else
    log '[NOTE] Settings are currently applied only once at boot; periodic enforcement is disabled.'
fi
systemctl show cpu-performance.service -p UnitFileState -p ActiveState -p Result -p ExecMainStatus
bash "$TARGET_SCRIPT" status
log '[DONE] Automatic configuration at boot is enabled. inactive (dead) is normal after oneshot execution; check Result=success and ExecMainStatus=0.'
log 'Reboot verification: sudo reboot; after reboot, run bash /usr/local/sbin/set-cpu-performance.sh status'
log 'View logs: journalctl -b -u cpu-performance.service --no-pager'
