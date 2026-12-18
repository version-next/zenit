#!/usr/bin/env bash
# Gate this checkout's benchmarks against a base commit's, both measured on this machine.
#
# Absolute timings only compare on one machine. The committed baseline
# (src/bench/baselines/main.json) was recorded on a developer's machine; a GitHub macOS runner
# measured 30-150% slower on unchanged code, so comparing against it there reports every
# benchmark as a regression. CI builds the base commit's benchmarks here instead, runs them
# next to the current ones and gates the difference with scripts/check_bench_regression.sh.
#
# One run per side is not enough on a shared runner: the same code measured 63.7 us and
# 90-96 us for one case in two jobs, and drifted 20-40% within a job. Noise only adds time, so
# each side's estimate is its minimum over rounds: while a case is over the threshold, the base
# and the current tree are measured again, alternately, and each case keeps its lowest min_ns
# per side (up to BENCH_ROUNDS rounds, default 4). A real regression stays over the threshold
# in every round; a slow stretch of the machine does not.
#
# usage: scripts/bench_against_base.sh <base-commit> <current.json> [threshold_pct]
#
# BENCH_CMD is the benchmark command, run in each tree with %OUT% as the JSON path
# (default: zig build bench -- json=%OUT%).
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
BENCH_CMD="${BENCH_CMD:-zig build bench -- json=%OUT%}"
rounds="${BENCH_ROUNDS:-4}"
out="$(dirname "$current")/base.json"
tmp=$(mktemp -d -t zenit_bench_base.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
# A plain export of the base snapshot: nothing is registered in this repository, so an
# interrupted run leaves only the temporary directory behind.
mkdir "$tmp/tree"
git archive "$sha" | tar -x -C "$tmp/tree"
echo "bench base: $sha ($ZENIT_BENCH_HOST)"

# measure <tree> <commit> <json>: one benchmark run; a failed run fails the gate.
measure() {
    local cmd="${BENCH_CMD//%OUT%/$3}"
    if ! (cd "$1" && ZENIT_BENCH_COMMIT="$2" eval "$cmd") >"$tmp/bench.log" 2>&1; then
        tail -20 "$tmp/bench.log" >&2
        echo "ERROR: benchmark run failed in $1" >&2
        exit 2
    fi
}
# keep_best <best.json> <new.json>: each case keeps its lower min_ns. The new run's case set,
# failures and schema are checked by the comparison below, so they replace the old ones.
keep_best() {
    jq --slurpfile old "$1" '($old[0].results | map({(.name | tostring): .min_ns}) | add // {}) as $m
        | .results |= map(($m[.name | tostring]) as $o
            | if ($o | type) == "number" and (.min_ns | type) == "number" and $o < .min_ns then .min_ns = $o else . end)' \
        "$2" >"$tmp/best.json"
    mv "$tmp/best.json" "$1"
}

measure "$tmp/tree" "$sha" "$out"
round=1
while :; do
    rc=0
    BENCH_RERUN_CMD= bash scripts/check_bench_regression.sh "$out" "$current" "$threshold" >"$tmp/verdict.log" 2>&1 || rc=$?
    if [[ $rc -ne 1 || $round -ge $rounds ]]; then
        cat "$tmp/verdict.log"
        [[ $rc -eq 0 ]] && echo "bench gate: passed in round $round of $rounds (per-case minimum over rounds)"
        [[ $rc -eq 1 ]] && echo "bench gate: still over the threshold after $rounds rounds on both trees" >&2
        exit "$rc"
    fi
    grep -F '[over]' "$tmp/verdict.log" || true
    round=$((round + 1))
    echo "bench gate: round $round of $rounds, measuring base and current again"
    measure "$tmp/tree" "$sha" "$tmp/base-again.json"
    keep_best "$out" "$tmp/base-again.json"
    measure "$root" "$(git rev-parse HEAD)" "$tmp/current-again.json"
    keep_best "$current" "$tmp/current-again.json"
done
