#!/usr/bin/env bash
# Static fail-closed contract for the required GitHub Actions workflow.
set -euo pipefail

cd "$(dirname "$0")/.."
WORKFLOW=.github/workflows/ci.yml
test -s "$WORKFLOW"

require() {
  if ! grep -Eq -- "$1" "$WORKFLOW"; then
    echo "CI contract missing: $2" >&2
    exit 1
  fi
}

# Gates run on runners without ripgrep, where a missing `rg` failed some gates and silently
# passed others (`rg ... || true` read as "no match"). Scripts search with grep or
# scripts/code_search.sh (git grep, fails closed) instead.
if grep -En '(^|[;&|({[:space:]]|\$\()rg[[:space:]]|["'\'']rg["'\'']' scripts/*.sh scripts/*.py tools/*.py; then
  echo "CI contract: gate scripts must not call ripgrep; use grep or scripts/code_search.sh" >&2
  exit 1
fi

# v1 reverses the archive platform/architecture and cannot install modern releases.
if grep -Eq 'uses: mlugg/setup-zig@v1([[:space:]]|$)' "$WORKFLOW"; then
  echo "CI must use a release-aware Zig installer, not setup-zig v1" >&2
  exit 1
fi
require 'test "\$\(zig version\)" = "0\.17\.0"' 'installed compiler version smoke check'

require '^  push:$' 'push trigger'
require '^  pull_request:$' 'pull-request trigger'
require '^permissions:$' 'explicit least-privilege permissions'
require '^concurrency:$' 'workflow concurrency policy'
require 'cancel-in-progress:.*pull_request' 'main runs must not be auto-cancelled'
require '^  required:$' 'aggregate required job'
require '^    if: always\(\)$' 'aggregate must run after failed/skipped dependencies'

# Every job other than the aggregate gates it: listed in `required`'s needs, its result bound to a
# variable, and that variable asserted to be success. A job added or split off without being wired
# in fails here instead of silently falling out of branch protection.
jobs=$(awk '/^jobs:$/ { in_jobs = 1; next }
            in_jobs && /^[^ #]/ { in_jobs = 0 }
            in_jobs && /^  [A-Za-z0-9_-]+:$/ { sub(/^  /, ""); sub(/:$/, ""); print }' "$WORKFLOW")
for job in required framework-checks framework-tests storybook-e2e windows-build; do
  if ! grep -qxF "$job" <<<"$jobs"; then
    echo "CI contract missing: job $job" >&2
    exit 1
  fi
done
needs=$(grep -E '^    needs: \[.*\]$' "$WORKFLOW" | sed -E 's/^    needs: \[(.*)\]$/\1/' | tr -d ' ' | tr ',' '\n')
while IFS= read -r job; do
  [[ "$job" == required ]] && continue
  if ! grep -qxF "$job" <<<"$needs"; then
    echo "CI contract missing: the required job does not need $job" >&2
    exit 1
  fi
  binding="\${{ needs.${job}.result }}"
  var=$({ grep -F ": ${binding}" "$WORKFLOW" || true; } | sed -nE 's/^ *([A-Z][A-Z0-9_]*): .*/\1/p' | head -1)
  if [[ -z "$var" ]]; then
    echo "CI contract missing: the required job does not bind needs.${job}.result" >&2
    exit 1
  fi
  if ! grep -qF "test \"\$${var}\" = success" "$WORKFLOW"; then
    echo "CI contract missing: fail-closed assertion for $job (\$${var})" >&2
    exit 1
  fi
done <<<"$jobs"
require 'bash scripts/bench_against_base\.sh "\$BENCH_BASE" \.bench-output/current\.json 15' 'benchmarks gated against the base commit measured on the same runner'
require 'BENCH_BASE: \$\{\{ github\.event\.pull_request\.base\.sha \|\| github\.event\.before \}\}' 'bench base is the PR base or the pushed-from commit'
require 'bun e2e/golden_compare\.ts --self-test' 'visual comparator contract test'
require 'bash scripts/test_bench_regression_contract\.sh' 'benchmark comparison contract test'
require 'python3 tools/generate_grapheme_data\.py --check' 'generated Unicode data must be reproducible'
require 'bash scripts/check_icon_architecture\.sh' 'icon provider architecture gate'
require 'zig build gen-icons-lucide' 'Lucide generated module reproducibility gate'
require 'zig build gen-component-index' 'component source index regeneration gate'
require 'git diff --exit-code -- src/ui/devtools/component_index_generated\.zig' 'component source index drift must fail CI'
require 'gen-icons-common' 'common Lucide icon reproducibility gate'
require 'bash scripts/check_version_contract\.sh' 'version/tag/package identity contract'
require 'zig build test-package-consumer' 'downstream package consumer gate'
require 'bash scripts/check_v04_deletions\.sh all' 'architecture migration invariant gate'
require 'bash scripts/check_template_builds\.sh' 'minimal-app template + README example gate'
# This contract itself must run in CI too — else anyone deletes any require-protected
# CI step above and nothing will catch it (guardrail not present isn't a guardrail).
require 'bash scripts/check_ci_contract\.sh' 'the CI contract itself must run in CI'
require 'bash scripts/test_oss_boundary_contract\.sh' 'boundary gate failure handling tests'
# Hosted runners gate the subset without window-server gestures; the full test-native is a
# real-machine gate, so the local aggregate (test-all) must keep running it.
require 'zig build test-native-hosted' 'native macOS ObjC bridge tests (native/macos/tests), hosted subset'
grep -q 'test_all_step.dependOn(test_native_step);' build.zig || { echo "CI contract missing: test-all must run the full test-native (the real-machine gate for what hosted CI leaves out)" >&2; exit 1; }
require 'ZENIT_E2E_TEST_FILE: "e2e/interaction-lifecycle\.test\.ts"' 'interaction lifecycle native E2E'

require 'python3 tools/window_lifetime_gate\.py --self-test' 'lifetime gate must reject incomplete, leaking and hung exits'
require 'zig build window-chrome -Doptimize=Debug' 'lifetime fixture must use DebugAllocator'
require 'python3 tools/window_lifetime_gate\.py \\' 'native window lifetime gate'
require 'ZENIT_E2E_TEST_FILE: "e2e/multi-window-screenshot\.test\.ts"' 'explicit multi-window screenshot E2E'

if grep -Eq "if:.*hashFiles\('src/bench/baselines/main.json'\)" "$WORKFLOW"; then
  echo "benchmark comparison may not silently skip when its baseline is missing" >&2
  exit 1
fi
# A committed baseline was recorded on another machine; CI timings only compare to the base
# commit measured on the same runner.
if grep -Eq 'check_bench_regression\.sh[[:space:]\\]*src/bench/baselines/' "$WORKFLOW" ||
   grep -Eq '^[[:space:]]+src/bench/baselines/[^[:space:]]+\.json[[:space:]]*\\?$' "$WORKFLOW"; then
  echo "CI must not compare benchmark timings against a committed baseline from another machine" >&2
  exit 1
fi

echo "CI fail-closed contract: PASS"
