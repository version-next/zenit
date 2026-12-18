#!/usr/bin/env bash
# Gate this checkout's benchmarks against a base commit's, both measured on this machine.
#
# Absolute timings only compare on one machine. The committed baseline
# (src/bench/baselines/main.json) was recorded on a developer's machine; a GitHub macOS runner
# measured 30-150% slower on unchanged code, so comparing against it there reports every
# benchmark as a regression. CI builds the base commit's benchmarks here instead, runs them
# next to the current ones and gates the difference with scripts/check_bench_regression.sh
# (suspects are re-run on the current tree before a regression is reported).
#
# usage: scripts/bench_against_base.sh <base-commit> <current.json> [threshold_pct]
#
# The base is fetched when the checkout lacks it (shallow CI clones). An empty or all-zero base
# (the first push of a branch) uses HEAD^. A base that still cannot be resolved, or whose
# benchmarks do not build, fails the gate. The base results are written next to current.json
# as base.json.
set -euo pipefail

base="${1-}"
current="${2:?current.json required}"
threshold="${3:-15}"
root=$(git rev-parse --show-toplevel)
current=$(cd "$(dirname "$current")" && pwd)/$(basename "$current")
cd "$root"

have() { git rev-parse --verify -q "$1^{commit}" >/dev/null; }
if [[ -z "$base" || "$base" =~ ^0+$ ]]; then
    have HEAD^ || git fetch -q --no-tags --deepen=1 origin "$(git rev-parse HEAD)" || true
    base=HEAD^
elif ! have "$base"; then
    git fetch -q --no-tags --depth=1 origin "$base" || true
fi
if ! have "$base"; then
    echo "ERROR: bench base '$base' is not reachable from this checkout" >&2
    exit 2
fi
sha=$(git rev-parse "$base^{commit}")
if [[ "$sha" == "$(git rev-parse HEAD)" ]]; then
    echo "ERROR: bench base is the current commit ($sha); nothing to compare" >&2
    exit 2
fi

export ZENIT_BENCH_HOST="${ZENIT_BENCH_HOST:-$(bash scripts/bench_host.sh)}"
out="$(dirname "$current")/base.json"
tmp=$(mktemp -d -t zenit_bench_base.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
# A plain export of the base snapshot: nothing is registered in this repository, so an
# interrupted run leaves only the temporary directory behind.
mkdir "$tmp/tree"
git archive "$sha" | tar -x -C "$tmp/tree"
echo "bench base: $sha ($ZENIT_BENCH_HOST)"
(cd "$tmp/tree" && ZENIT_BENCH_COMMIT="$sha" zig build bench -- json="$out")

BENCH_RERUN_CMD="${BENCH_RERUN_CMD:-zig build bench -- json=%OUT%}" \
    bash scripts/check_bench_regression.sh "$out" "$current" "$threshold"
