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
        '用法：sudo bash sh/uninstall-performance-service.sh [--dry-run]' \
        '--dry-run：仅打印卸载计划，不执行 systemctl 或删除文件，无需 sudo。' \
        '卸载会停止并禁用定时器和服务，删除安装文件，保留备份及项目源码。' \
        '不会恢复 CPU 当前 governor/EPP，也不会自动还原安装前的同名文件。'
}

stop_unit() {
    local unit=$1 load_state active_state
    if ! load_state=$(systemctl show "$unit" -p LoadState --value); then
        log "[失败] 无法查询 $unit，停止卸载。"
        return 1
    fi
    if [[ "$load_state" == not-found ]]; then
        log "[跳过] $unit 未安装或已卸载。"
        return 0
    fi
    log "停止并禁用：$unit；LoadState=$load_state"
    if ! systemctl disable --now "$unit"; then
        log "[失败] 无法停止或禁用 $unit；不继续删除安装文件。"
        return 1
    fi
    if ! active_state=$(systemctl show "$unit" -p ActiveState --value); then
        log "[失败] 无法确认 $unit 已停止；不继续删除安装文件。"
        return 1
    fi
    case "$active_state" in
        inactive) ;;
        failed) systemctl reset-failed "$unit" || return 1 ;;
        *) log "[失败] $unit 状态为 $active_state，尚未确认停止。"; return 1 ;;
    esac
    log "[成功] $unit 已停止并禁用。"
}

uninstall_files() {
    local target
    log '刷新 systemd 配置并查询已安装单元。'
    systemctl daemon-reload || return 1
    stop_unit cpu-performance.timer || return 1
    stop_unit cpu-performance.service || return 1
    for target in "$TIMER_PATH" "$SERVICE_PATH" "$TARGET_SCRIPT"; do
        if [[ -e "$target" || -L "$target" ]]; then
            if ! rm -f -- "$target"; then
                log "[失败] 无法删除：$target；已完成的操作不会自动回滚。"
                return 1
            fi
            log "[已删除] $target"
        else
            log "[跳过] 文件不存在：$target"
        fi
    done
    systemctl daemon-reload || return 1
    log '[完成] 自动设置与定时校正已卸载。'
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
            log '[失败] 卸载需要 root 权限，请使用 sudo bash sh/uninstall-performance-service.sh。'
            return 1
        fi
        if [[ ! -d /run/systemd/system ]] || ! command -v systemctl >/dev/null; then
            log '[失败] 当前环境未运行 systemd，无法确认服务已停止；不删除文件。'
            return 1
        fi
    fi
    log "卸载设置：预览=$dry_run"
    log '执行顺序：停止并禁用 cpu-performance.timer，然后停止并禁用 cpu-performance.service，再删除文件并重新加载 systemd。'
    for target in "$TIMER_PATH" "$SERVICE_PATH" "$TARGET_SCRIPT"; do
        log "卸载目标：$target"
        for backup in "$target".bak.*; do
            log "[保留备份] $backup"
        done
    done
    log '[提示] 不修改 CPU 当前 governor/EPP，不自动恢复旧备份，不删除项目源码及历史日志。'
    if [[ "$dry_run" == true ]]; then
        log '[预览完成] 未执行 systemctl，未删除任何文件。'
        return 0
    fi
    if ! uninstall_files; then
        log '[失败] 卸载未完成；请处理上方错误后重试。已完成的操作不会自动回滚。'
        return 1
    fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
