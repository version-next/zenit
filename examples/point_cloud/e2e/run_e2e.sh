#!/usr/bin/env bash
# GPU layer e2e: real window, real Metal frames, pixel assertions on clip / z-order / resize.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="${1:-$ROOT/zig-out/point_cloud_e2e}"
mkdir -p "$OUT"
cd "$ROOT"
zig build point-cloud -Doptimize=ReleaseFast
BIN="$ROOT/zig-out/Ash Tracker (GPU Layer).app/Contents/MacOS/point_cloud"
"$BIN" --particles=100000 --selftest="$OUT" >"$OUT/run.log" 2>&1 &
PID=$!
for _ in $(seq 1 60); do kill -0 "$PID" 2>/dev/null || break; sleep 1; done
kill "$PID" 2>/dev/null || true
wait "$PID" 2>/dev/null || true
python3 -I "$ROOT/examples/point_cloud/e2e/check_layer.py" "$OUT"
