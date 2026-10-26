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
        printf 'unavailable'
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
        log "[ALREADY SET] $label = performance"
        return 0
    fi
    if [[ ! -w "$path" ]]; then
        log "[FAIL] $label is not writable: $path; use sudo and check the driver/file permissions."
        return 1
    fi
    if ! printf 'performance\n' > "$path"; then
        log "[FAIL] The kernel rejected the write to $label: $path"
        return 1
    fi
    after=$(read_value "$path")
    if [[ "$after" != performance ]]; then
        log "[FAIL] $label read back as $after after writing; another power management program may have overridden it."
        return 1
    fi
    log "[SUCCESS] $label: $before -> $after"
}

inspect_cpu() {
    local mode=$1 policy governor failed=0 passed=0 epp_skipped=0
    local -a policies=("$CPU_SYSFS_ROOT"/cpufreq/policy*)
    if ((${#policies[@]} == 0)); then
        policies=("$CPU_SYSFS_ROOT"/cpu*/cpufreq)
    fi
    log "Action=$mode; Set EPP=$ENABLE_EPP; sysfs=$CPU_SYSFS_ROOT"
    log "System=$(uname -sr); Online CPUs=$(read_value "$CPU_SYSFS_ROOT/online")"
    if ((${#policies[@]} == 0)); then
        log '[FAIL] No CPU frequency scaling interface found; this may be a virtual machine, the driver may not be loaded, or the platform may not support cpufreq.'
        return 1
    fi
    mapfile -d '' -t policies < <(printf '%s\0' "${policies[@]}" | LC_ALL=C sort -zV)
    for policy in "${policies[@]}"; do
        log "========== $policy =========="
        log "Affected CPUs=$(read_value "$policy/affected_cpus"); Driver=$(read_value "$policy/scaling_driver")"
        log "Available governors=$(read_value "$policy/scaling_available_governors")"
        log "Current governor=$(read_value "$policy/scaling_governor")"
        log "Current frequency=$(read_value "$policy/scaling_cur_freq") kHz; Policy min/max=$(read_value "$policy/scaling_min_freq")/$(read_value "$policy/scaling_max_freq") kHz"
        log "Hardware min/max=$(read_value "$policy/cpuinfo_min_freq")/$(read_value "$policy/cpuinfo_max_freq") kHz"
        log "Current EPP=$(read_value "$policy/energy_performance_preference"); Available EPP=$(read_value "$policy/energy_performance_available_preferences")"
        if [[ "$mode" == status ]]; then
            continue
        fi
        governor="$policy/scaling_governor"
        if ! has_option "$policy/scaling_available_governors" performance; then
            log '[FAIL] This policy does not provide the performance governor.'
            ((failed+=1))
        elif set_value "$governor" governor; then
            ((passed+=1))
        else
            ((failed+=1))
        fi
        if [[ "$ENABLE_EPP" == true ]]; then
            if [[ ! -e "$policy/energy_performance_preference" ]]; then
                log '[SKIP] The driver does not provide an EPP interface.'
                ((epp_skipped+=1))
            elif ! has_option "$policy/energy_performance_available_preferences" performance; then
                log '[FAIL] An EPP interface exists, but support for performance could not be confirmed.'
                ((failed+=1))
            elif ! set_value "$policy/energy_performance_preference" EPP; then
                ((failed+=1))
            fi
        fi
    done
    if [[ "$mode" == status ]]; then
        log "[CHECK COMPLETE] ${#policies[@]} frequency scaling policies; the system was not modified."
    else
        log "[SUMMARY] Governors set/already set=$passed; Failed items=$failed; Unsupported EPP skipped=$epp_skipped"
    fi
    log 'Note: performance does not guarantee a fixed maximum frequency; temperature, power consumption, BIOS, Turbo, and idle states still affect the actual frequency.'
    ((failed == 0))
}

usage() {
    printf '%s\n' \
        'Usage: bash set-cpu-performance.sh status' \
        '      sudo bash set-cpu-performance.sh apply [--epp]' \
        'status: read-only inspection; apply: configure immediately and verify by reading back; --epp: also configure supported EPP.'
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
