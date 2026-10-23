#!/bin/bash
set -euo pipefail

PROJECT_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
FIXTURE=$(mktemp -d)
trap 'rm -rf -- "$FIXTURE"' EXIT
export CPU_SYSFS_ROOT="$FIXTURE"

for index in 10 2 11 1 0; do
    policy="$FIXTURE/cpufreq/policy$index"
    mkdir -p "$policy"
    printf 'powersave performance\n' > "$policy/scaling_available_governors"
    printf 'powersave\n' > "$policy/scaling_governor"
done

check_order() {
    sed -n 's/^.*========== \(.*\) ==========.*$/\1/p' "$FIXTURE/output" > "$FIXTURE/actual"
    cmp "$FIXTURE/expected" "$FIXTURE/actual"
}

printf '%s\n' "$FIXTURE"/cpufreq/policy{0,1,2,10,11} > "$FIXTURE/expected"
bash "$PROJECT_ROOT/sh/read-cpu-status.sh" > "$FIXTURE/output"
check_order
for index in 0 1 2 10 11; do
    [[ $(<"$FIXTURE/cpufreq/policy$index/scaling_governor") == powersave ]]
done
bash "$PROJECT_ROOT/sh/set-cpu-performance.sh" apply > "$FIXTURE/output"
check_order
for index in 0 1 2 10 11; do
    [[ $(<"$FIXTURE/cpufreq/policy$index/scaling_governor") == performance ]]
    mkdir -p "$FIXTURE/cpu$index"
    mv "$FIXTURE/cpufreq/policy$index" "$FIXTURE/cpu$index/cpufreq"
    printf 'powersave\n' > "$FIXTURE/cpu$index/cpufreq/scaling_governor"
done

printf '%s\n' "$FIXTURE"/cpu{0,1,2,10,11}/cpufreq > "$FIXTURE/expected"
bash "$PROJECT_ROOT/sh/read-cpu-status.sh" > "$FIXTURE/output"
check_order
bash "$PROJECT_ROOT/sh/set-cpu-performance.sh" apply > "$FIXTURE/output"
check_order
for index in 0 1 2 10 11; do
    [[ $(<"$FIXTURE/cpu$index/cpufreq/scaling_governor") == performance ]]
done
printf 'PASS: read/apply numeric ordering for policy and CPU fallback (0, 1, 2, 10, 11)\n'
