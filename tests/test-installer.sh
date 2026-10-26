#!/bin/bash
set -euo pipefail

PROJECT_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
FIXTURE=$(mktemp -d)
trap 'rm -rf -- "$FIXTURE"' EXIT

bash "$PROJECT_ROOT/sh/install-performance-service.sh" --dry-run > "$FIXTURE/default"
grep -q '^ExecStart=/usr/local/sbin/set-cpu-performance.sh apply$' "$FIXTURE/default"
grep -q '^RemainAfterExit=no$' "$FIXTURE/default"
grep -q '^OnUnitInactiveSec=30s$' "$FIXTURE/default"
awk '/^=== cpu-performance.service ===$/{capture=1;next} /^=== cpu-performance.timer ===$/{capture=0} capture {print}' "$FIXTURE/default" > "$FIXTURE/default.service"
cat "$PROJECT_ROOT/service/cpu-performance.service" > "$FIXTURE/expected.service"
printf '\n' >> "$FIXTURE/expected.service"
cmp "$FIXTURE/expected.service" "$FIXTURE/default.service"
bash "$PROJECT_ROOT/sh/install-performance-service.sh" --dry-run --epp --enforce > "$FIXTURE/enforce"
grep -q '^ExecStart=/usr/local/sbin/set-cpu-performance.sh apply --epp$' "$FIXTURE/enforce"
grep -q 'Enforce every 30 seconds=true' "$FIXTURE/enforce"
if bash "$PROJECT_ROOT/sh/install-performance-service.sh" --unknown > "$FIXTURE/invalid"; then
    printf 'FAIL: installer must reject unknown arguments\n'; exit 1
fi
if command -v systemd-analyze >/dev/null; then
    awk '/^=== cpu-performance.service ===$/{capture=1;next} /^=== cpu-performance.timer ===$/{capture=0} capture {if ($0 ~ /^ExecStart=/) print "ExecStart=/bin/true"; else print}' "$FIXTURE/enforce" > "$FIXTURE/cpu-performance.service"
    awk '/^=== cpu-performance.timer ===$/{capture=1;next} /^\[.*PREVIEW COMPLETE/{capture=0} capture {print}' "$FIXTURE/enforce" > "$FIXTURE/cpu-performance.timer"
    systemd-analyze verify "$FIXTURE/cpu-performance.service" "$FIXTURE/cpu-performance.timer"
    printf 'PASS: generated systemd service and timer syntax (ExecStart substituted for offline check)\n'
else
    printf 'SKIP: systemd-analyze is unavailable\n'
fi
printf 'PASS: installer dry-run, EPP/enforce flags, oneshot reactivation, invalid arguments\n'
