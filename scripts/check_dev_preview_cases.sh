#!/usr/bin/env bash
# Run the dev_control lifecycle cases with -Ddev-preview=true by name and require each one to
# have run. A filter that matches nothing, a skip, a crash or
# a leak fails the step.
set -euo pipefail
cd "$(dirname "$0")/.."
required=(
  "keepSignal restores at the UI safe point, once per session, and leaves values that no longer fit alone"
  "keepSignal: a restore whose effects dispose another kept signal's scope skips that one safely"
  "keepSignal: a scope disposed after its session ended only frees"
  "keepSignal registration rolls back at every allocation failure"
  "scroll restore resolves one container per key: duplicates are skipped, late mounts and list anchors come back"
  "a snapshot taken while a container is not mounted yet keeps its target"
  "scroll restore waits for late content extent, persists the target, and yields to user scrolling"
  "a list anchor waiting for its row yields to the user who scrolled meanwhile"
)
i=0
for name in "${required[@]}"; do
  i=$((i + 1))
  out=$(zig build test-app -Ddev-preview=true -Dtest-filter="$name" --summary all 2>&1) || { echo "$out" | tail -30; echo "FAILED: $name"; exit 1; }
  line=$(echo "$out" | grep -E "run test [0-9]+ pass" | tail -1 || true)
  # A cached test run prints nothing, and the marker comes from the test itself: when it is
  # absent, run again against a fresh local cache so the case really executes.
  if ! echo "$out" | grep -q "\[dev-preview-case\] C$i ran"; then
    fresh=$(mktemp -d)
    status=0
    out=$(zig build test-app -Ddev-preview=true -Dtest-filter="$name" --summary all --cache-dir "$fresh" 2>&1) || status=$?
    rm -rf "$fresh"
    if [[ $status -ne 0 ]]; then echo "$out" | tail -30; echo "FAILED: $name (exit $status)"; exit 1; fi
    line=$(echo "$out" | grep -E "run test [0-9]+ pass" | tail -1 || true)
  fi
  if ! echo "$out" | grep -q "\[dev-preview-case\] C$i ran" || [[ "$line" == *skip* ]] || [[ "$line" == *fail* ]] || [[ "$line" == *crash* ]] || [[ "$line" == *leak* ]]; then
    echo "$out" | tail -20
    echo "NOT RUN OR NOT CLEAN: $name ($line)"
    exit 1
  fi
  echo "ok: C$i $name"
done
