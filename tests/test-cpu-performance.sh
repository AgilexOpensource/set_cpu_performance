#!/bin/bash
set -euo pipefail

PROJECT_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
FIXTURE=$(mktemp -d)
trap 'rm -rf -- "$FIXTURE"' EXIT
export CPU_SYSFS_ROOT="$FIXTURE"
SCRIPT="$PROJECT_ROOT/sh/set-cpu-performance.sh"

mkdir -p "$FIXTURE/cpufreq/policy0"
POLICY="$FIXTURE/cpufreq/policy0"
printf 'powersave performance\n' > "$POLICY/scaling_available_governors"
printf 'powersave\n' > "$POLICY/scaling_governor"
printf 'balance_power performance\n' > "$POLICY/energy_performance_available_preferences"
printf 'balance_power\n' > "$POLICY/energy_performance_preference"

bash "$SCRIPT" status > "$FIXTURE/output"
[[ $(<"$POLICY/scaling_governor") == powersave ]]
bash "$SCRIPT" apply --epp > "$FIXTURE/output"
[[ $(<"$POLICY/scaling_governor") == performance ]]
[[ $(<"$POLICY/energy_performance_preference") == performance ]]
bash "$SCRIPT" apply --epp > "$FIXTURE/output"
grep -q 'ALREADY SET' "$FIXTURE/output"
printf 'powersave\n' > "$POLICY/scaling_available_governors"
if bash "$SCRIPT" apply > "$FIXTURE/output"; then
    printf 'FAIL: unsupported governor must fail\n'; exit 1
fi
grep -q 'Failed items=1' "$FIXTURE/output"
printf 'powersave performance\n' > "$POLICY/scaling_available_governors"
rm "$POLICY/energy_performance_preference"
bash "$SCRIPT" apply --epp > "$FIXTURE/output"
grep -q 'Unsupported EPP skipped=1' "$FIXTURE/output"
mkdir -p "$FIXTURE/cpu0"
mv "$POLICY" "$FIXTURE/cpu0/cpufreq"
bash "$SCRIPT" apply > "$FIXTURE/output"
rm -r "$FIXTURE/cpu0"
if bash "$SCRIPT" apply > "$FIXTURE/output"; then
    printf 'FAIL: missing cpufreq must fail\n'; exit 1
fi
if bash "$SCRIPT" apply --unknown > "$FIXTURE/output"; then
    printf 'FAIL: unknown argument must fail\n'; exit 1
fi
printf 'PASS: status, apply, EPP, idempotence, unsupported governor, fallback, missing cpufreq, arguments\n'
