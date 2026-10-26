#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

usage() {
    printf '%s\n' \
        'Usage: bash sh/read-cpu-status.sh' \
        'Display the CPU driver, affected cores, governor, current frequency, frequency ranges, and EPP without modifying them.' \
        'No sudo required; CPU settings and system services are not modified.'
}

if (($# > 0)); then
    if (($# == 1)) && [[ "$1" == -h || "$1" == --help ]]; then
        usage
        exit 0
    fi
    usage >&2
    exit 2
fi

exec bash "$SCRIPT_DIR/set-cpu-performance.sh" status
