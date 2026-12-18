#!/usr/bin/env bash
# Build (ReleaseFast) and run the ash/aviation GPU layer demo.
#   examples/point_cloud/run.sh [--particles=100000|500000|1500000] [--hz=10|20|30]
#                               [--map] [--spin] [--half-res] [--width=W --height=H]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
zig build point-cloud -Doptimize=ReleaseFast
exec "$ROOT/zig-out/Ash Tracker (GPU Layer).app/Contents/MacOS/point_cloud" "$@"
