#!/usr/bin/env bash
# Record the full feature tour: test-mode build + harness-driven interactions +
# macOS screencapture, cropped to the demo window.
#   examples/point_cloud/tour/record_tour.sh [out-dir]
# Needs Screen Recording permission for the terminal. Do not touch the mouse
# over the demo window while it runs (~2 minutes).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="${1:-$ROOT/zig-out/point_cloud_tour}"
mkdir -p "$OUT"
cd "$ROOT"
zig build point-cloud -Doptimize=ReleaseFast -Dtest-mode=true
export ZENIT_E2E_FILE_RPC_DIR="$OUT/rpc"
rm -rf "$ZENIT_E2E_FILE_RPC_DIR"; mkdir -p "$ZENIT_E2E_FILE_RPC_DIR"
BIN="$ROOT/zig-out/Ash Tracker (GPU Layer).app/Contents/MacOS/point_cloud"
"$BIN" --particles=1500000 --hz=20 >"$OUT/app.log" 2>&1 &
PID=$!
trap 'kill $PID 2>/dev/null || true' EXIT
bun "$ROOT/examples/point_cloud/tour/tour.ts" "$PID" "$OUT"
