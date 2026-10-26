#!/bin/bash
set -euo pipefail

PROJECT_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
FIXTURE=$(mktemp -d)
trap 'rm -rf -- "$FIXTURE"' EXIT
export CPU_SYSFS_ROOT="$FIXTURE"
SCRIPT="$PROJECT_ROOT/sh/read-cpu-status.sh"
POLICY="$FIXTURE/cpufreq/policy0"

mkdir -p "$POLICY"
printf 'powersave\n' > "$POLICY/scaling_governor"
printf 'balance_power\n' > "$POLICY/energy_performance_preference"
printf 'test_driver\n' > "$POLICY/scaling_driver"
printf '1800000\n' > "$POLICY/scaling_cur_freq"
bash "$SCRIPT" > "$FIXTURE/output"
grep -q 'Driver=test_driver' "$FIXTURE/output"
grep -q 'Current governor=powersave' "$FIXTURE/output"
grep -q 'Current frequency=1800000 kHz' "$FIXTURE/output"
grep -q 'Current EPP=balance_power' "$FIXTURE/output"
[[ $(<"$POLICY/scaling_governor") == powersave ]]
[[ $(<"$POLICY/energy_performance_preference") == balance_power ]]
if bash "$SCRIPT" apply > "$FIXTURE/output" 2>&1; then
    printf 'FAIL: read-only entry must reject apply\n'; exit 1
fi
[[ $(<"$POLICY/scaling_governor") == powersave ]]
bash "$SCRIPT" --help > "$FIXTURE/output"
rm -r "$FIXTURE/cpufreq"
if bash "$SCRIPT" > "$FIXTURE/output"; then
    printf 'FAIL: missing cpufreq must fail\n'; exit 1
fi
printf 'PASS: CPU status output, no writes, reject apply, help, missing cpufreq\n'
