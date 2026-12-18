#!/usr/bin/env bash
# The machine identity a bench JSON records (ZENIT_BENCH_HOST): architecture, OS version and
# hardware model. Benchmark timings only compare between runs with the same identity, and
# scripts/check_bench_regression.sh refuses two different ones.
set -euo pipefail

os=$(sw_vers -productVersion 2>/dev/null || uname -sr | tr ' ' '-')
model=$(sysctl -n hw.model 2>/dev/null || cat /sys/devices/virtual/dmi/id/product_name 2>/dev/null || echo unknown-model)
printf '%s-%s-%s\n' "$(uname -m)" "$os" "${model// /_}"
