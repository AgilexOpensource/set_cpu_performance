#!/bin/bash
set -uo pipefail
shopt -s nullglob

CPU_SYSFS_ROOT=${CPU_SYSFS_ROOT:-/sys/devices/system/cpu}
ENABLE_EPP=false

log() {
    printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

read_value() {
    local value
    if [[ -r "$1" ]] && value=$(<"$1") && [[ -n "$value" ]]; then
        printf '%s' "$value"
    else
        printf '不可用'
    fi
}

has_option() {
    local options
    [[ -r "$1" ]] || return 1
    options=$(<"$1")
    [[ " ${options//$'\n'/ } " == *" $2 "* ]]
}

set_value() {
    local path=$1 label=$2 before after
    before=$(read_value "$path")
    if [[ "$before" == performance ]]; then
        log "[已符合] $label = performance"
        return 0
    fi
    if [[ ! -w "$path" ]]; then
        log "[失败] $label 不可写：$path；请使用 sudo，并检查驱动/文件权限。"
        return 1
    fi
    if ! printf 'performance\n' > "$path"; then
        log "[失败] $label 写入被内核拒绝：$path"
        return 1
    fi
    after=$(read_value "$path")
    if [[ "$after" != performance ]]; then
        log "[失败] $label 写入后读回为 $after，可能被其他电源管理程序覆盖。"
        return 1
    fi
    log "[成功] $label：$before -> $after"
}

inspect_cpu() {
    local mode=$1 policy governor failed=0 passed=0 epp_skipped=0
    local -a policies=("$CPU_SYSFS_ROOT"/cpufreq/policy*)
    if ((${#policies[@]} == 0)); then
        policies=("$CPU_SYSFS_ROOT"/cpu*/cpufreq)
    fi
    log "操作=$mode；EPP设置=$ENABLE_EPP；sysfs=$CPU_SYSFS_ROOT"
    log "系统=$(uname -sr)；在线CPU=$(read_value "$CPU_SYSFS_ROOT/online")"
    if ((${#policies[@]} == 0)); then
        log '[失败] 未发现 CPU 调频接口，可能处于虚拟机、驱动未加载或平台不支持 cpufreq。'
        return 1
    fi
    mapfile -d '' -t policies < <(printf '%s\0' "${policies[@]}" | LC_ALL=C sort -zV)
    for policy in "${policies[@]}"; do
        log "========== $policy =========="
        log "关联CPU=$(read_value "$policy/affected_cpus")；驱动=$(read_value "$policy/scaling_driver")"
        log "可用governor=$(read_value "$policy/scaling_available_governors")"
        log "当前governor=$(read_value "$policy/scaling_governor")"
        log "当前频率=$(read_value "$policy/scaling_cur_freq") kHz；策略最小/最大=$(read_value "$policy/scaling_min_freq")/$(read_value "$policy/scaling_max_freq") kHz"
        log "硬件最小/最大=$(read_value "$policy/cpuinfo_min_freq")/$(read_value "$policy/cpuinfo_max_freq") kHz"
        log "当前EPP=$(read_value "$policy/energy_performance_preference")；可用EPP=$(read_value "$policy/energy_performance_available_preferences")"
        if [[ "$mode" == status ]]; then
            continue
        fi
        governor="$policy/scaling_governor"
        if ! has_option "$policy/scaling_available_governors" performance; then
            log '[失败] 此策略未提供 performance governor。'
            ((failed+=1))
        elif set_value "$governor" governor; then
            ((passed+=1))
        else
            ((failed+=1))
        fi
        if [[ "$ENABLE_EPP" == true ]]; then
            if [[ ! -e "$policy/energy_performance_preference" ]]; then
                log '[跳过] 驱动不提供 EPP 接口。'
                ((epp_skipped+=1))
            elif ! has_option "$policy/energy_performance_available_preferences" performance; then
                log '[失败] EPP 接口存在，但未确认支持 performance。'
                ((failed+=1))
            elif ! set_value "$policy/energy_performance_preference" EPP; then
                ((failed+=1))
            fi
        fi
    done
    if [[ "$mode" == status ]]; then
        log "[检查完成] 共 ${#policies[@]} 个调频策略；未修改系统。"
    else
        log "[汇总] governor成功/已符合=$passed；失败项=$failed；EPP不支持跳过=$epp_skipped"
    fi
    log '注意：performance 不保证固定最高频率；温度、功耗、BIOS、Turbo及空闲状态仍会影响实际频率。'
    ((failed == 0))
}

usage() {
    printf '%s\n' \
        '用法：bash set-cpu-performance.sh status' \
        '      sudo bash set-cpu-performance.sh apply [--epp]' \
        'status：只读检查；apply：立即设置并读回验证；--epp：同时设置支持的 EPP。'
}

main() {
    local action=${1:-status}
    if (($# > 0)); then shift; fi
    while (($# > 0)); do
        case "$1" in
            --epp) ENABLE_EPP=true ;;
            *) usage; return 2 ;;
        esac
        shift
    done
    case "$action" in
        status|apply) inspect_cpu "$action" ;;
        -h|--help|help) usage ;;
        *) usage; return 2 ;;
    esac
}

main "$@"
