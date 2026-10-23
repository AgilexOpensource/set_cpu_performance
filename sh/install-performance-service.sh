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
        '用法：sudo bash sh/install-performance-service.sh [--epp] [--enforce] [--dry-run]' \
        '--epp：启动时也设置支持的 EPP；默认只设置 governor。' \
        '--enforce：启用每 30 秒校正一次的 timer；默认仅开机设置一次。' \
        '--dry-run：只打印将安装的配置，不修改 CPU、不安装服务；不需要 sudo。' \
        '重新安装不带 --enforce 会关闭本工具的定时校正。'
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
    log '[失败] 安装需要 root 权限，请使用 sudo bash sh/install-performance-service.sh。'
    exit 1
fi
if [[ "$DRY_RUN" == false ]] && { [[ ! -d /run/systemd/system ]] || ! command -v systemctl >/dev/null; }; then
    log '[失败] 当前环境未运行 systemd，不能安装开机服务。'
    exit 1
fi
if [[ "$DRY_RUN" == false && -n "${CPU_SYSFS_ROOT:-}" && "$CPU_SYSFS_ROOT" != /sys/devices/system/cpu ]]; then
    log '[失败] 安装不接受模拟 sysfs 路径，请取消 CPU_SYSFS_ROOT 环境变量。'
    exit 1
fi

STAGING=$(mktemp -d)
trap 'rm -rf -- "$STAGING"' EXIT
trap 'log "[失败] 安装在第 $LINENO 行中断。已完成的操作不会自动回滚，请检查上方错误及打印的备份路径。"' ERR
log "安装设置：EPP=$ENABLE_EPP；每30秒校正=$ENFORCE"
bash -n "$PROJECT_ROOT/sh/set-cpu-performance.sh"
if [[ "$DRY_RUN" == false ]]; then
    bash "$PROJECT_ROOT/sh/set-cpu-performance.sh" status
    for manager in power-profiles-daemon.service tlp.service tuned.service cpufrequtils.service ondemand.service; do
        manager_state=$(systemctl is-active "$manager" 2>/dev/null || true)
        log "电源管理服务：$manager = ${manager_state:-未知}"
        if [[ "$manager_state" == active ]]; then
            log "[警告] $manager 正在运行，可能覆盖 governor/EPP；本脚本不会自动禁用它。"
        fi
    done
fi

SOURCE_SERVICE="$PROJECT_ROOT/service/cpu-performance.service"
if [[ "$ENABLE_EPP" == true ]]; then
    SOURCE_SERVICE="$PROJECT_ROOT/service/cpu-performance-epp.service"
fi
log "服务配置来源：$SOURCE_SERVICE"
log "定时器配置来源：$PROJECT_ROOT/service/cpu-performance.timer"
cp -- "$SOURCE_SERVICE" "$STAGING/cpu-performance.service"
cp -- "$PROJECT_ROOT/service/cpu-performance.timer" "$STAGING/cpu-performance.timer"

if [[ "$DRY_RUN" == true ]]; then
    log "[预览] 脚本安装路径：$TARGET_SCRIPT"
    printf '\n=== cpu-performance.service ===\n'
    cat "$STAGING/cpu-performance.service"
    printf '\n=== cpu-performance.timer ===\n'
    cat "$STAGING/cpu-performance.timer"
    log '[预览完成] 未修改 CPU 或 systemd；只创建并清理了临时配置文件。'
    exit 0
fi

BACKUP_SUFFIX="$(date '+%Y%m%d-%H%M%S').$$"
for target in "$TARGET_SCRIPT" "$SERVICE_PATH" "$TIMER_PATH"; do
    if [[ -e "$target" || -L "$target" ]]; then
        cp -a -- "$target" "$target.bak.$BACKUP_SUFFIX"
        log "已备份：$target.bak.$BACKUP_SUFFIX"
    fi
done
install -m 0755 "$PROJECT_ROOT/sh/set-cpu-performance.sh" "$TARGET_SCRIPT"
install -m 0644 "$STAGING/cpu-performance.service" "$SERVICE_PATH"
install -m 0644 "$STAGING/cpu-performance.timer" "$TIMER_PATH"
log "已安装：$TARGET_SCRIPT、$SERVICE_PATH、$TIMER_PATH"
if command -v systemd-analyze >/dev/null; then
    systemd-analyze verify "$SERVICE_PATH" "$TIMER_PATH"
fi
systemctl daemon-reload
systemctl disable --now cpu-performance.timer
systemctl enable cpu-performance.service
log '立即设置 CPU；以下为实际设置及读回日志。'
if ! systemctl restart cpu-performance.service; then
    journalctl -u cpu-performance.service -n 60 --no-pager
    log '[失败] 服务执行失败；开机服务可能已启用，请根据日志处理。定时校正尚未启用。'
    exit 1
fi
journalctl -u cpu-performance.service -n 60 --no-pager
if [[ "$ENFORCE" == true ]]; then
    systemctl enable --now cpu-performance.timer
    systemctl --no-pager list-timers cpu-performance.timer
    log '[提示] 定时校正约每 30 秒执行一次，不是实时锁定；其他程序修改后仍可能短暂偏离 performance。'
else
    log '[提示] 当前仅开机设置一次；定时校正已关闭。'
fi
systemctl show cpu-performance.service -p UnitFileState -p ActiveState -p Result -p ExecMainStatus
bash "$TARGET_SCRIPT" status
log '[完成] 开机自动设置已启用。oneshot 执行后 inactive (dead) 是正常状态，应检查 Result=success、ExecMainStatus=0。'
log '重启验证：sudo reboot；重启后运行 bash /usr/local/sbin/set-cpu-performance.sh status'
log '查看日志：journalctl -b -u cpu-performance.service --no-pager'
