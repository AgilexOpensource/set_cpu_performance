#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

usage() {
    printf '%s\n' \
        '用法：bash sh/read-cpu-status.sh' \
        '只读显示 CPU 驱动、关联核心、governor、当前频率、频率范围及 EPP。' \
        '无需 sudo，不修改 CPU 设置或系统服务。'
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
