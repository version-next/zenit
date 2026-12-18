#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

TEST_DIR="$(mktemp -d /tmp/zenit-bench-contract.XXXXXX)"
trap 'rm -rf -- "$TEST_DIR"' EXIT

write_result() {
    local path="$1" min_ns="$2"
    jq -n --argjson min_ns "$min_ns" '{results:[{
        name:"probe",
        median_ns:$min_ns,
        p95_ns:$min_ns,
        min_ns:$min_ns,
        mean_ns:$min_ns,
        samples:1,
        iters_per_sample:1
    }]}' >"$path"
}

write_result "$TEST_DIR/baseline.json" 100
write_result "$TEST_DIR/current-noise.json" 150
write_result "$TEST_DIR/current-regression.json" 10000

NOISE_FLOOR_NS=200 bash scripts/check_bench_regression.sh \
    "$TEST_DIR/baseline.json" "$TEST_DIR/current-noise.json" 15 >/dev/null

if NOISE_FLOOR_NS=200 bash scripts/check_bench_regression.sh \
    "$TEST_DIR/baseline.json" "$TEST_DIR/current-regression.json" 15 >/dev/null 2>&1; then
    echo "benchmark contract accepted a 100ns -> 10us regression below the old baseline floor" >&2
    exit 1
fi

# -- case-set contract --
# write_set <path> <name>=<min_ns>...  (min_ns may be any JSON literal, e.g. null)
write_set() {
    local path="$1"; shift
    local items=() pair
    for pair in "$@"; do
        items+=("{\"name\":\"${pair%%=*}\",\"median_ns\":1,\"p95_ns\":1,\"min_ns\":${pair#*=},\"mean_ns\":1,\"samples\":1,\"iters_per_sample\":1}")
    done
    local joined
    joined=$(IFS=,; echo "${items[*]}")
    jq ".results = [$joined]" <<<'{}' >"$path"
}

# expect_exit <code> <label> <baseline> <current> [env assignments...]
expect_exit() {
    local want="$1" label="$2" base="$3" curr="$4"; shift 4
    local got=0
    env NOISE_FLOOR_NS=200 BENCH_RERUN_CMD= "$@" \
        bash scripts/check_bench_regression.sh "$base" "$curr" 15 >/dev/null 2>&1 || got=$?
    if [[ "$got" -ne "$want" ]]; then
        echo "benchmark contract '$label': expected exit $want, got $got" >&2
        exit 1
    fi
}

write_set "$TEST_DIR/pair.json" a=1000 b=1000
write_set "$TEST_DIR/only-a.json" a=1000
write_set "$TEST_DIR/a-renamed.json" a=1000 c=1000
write_set "$TEST_DIR/a-plus-new.json" a=1000 b=1000 c=1000
write_set "$TEST_DIR/dup-a.json" a=1000 a=1000
write_set "$TEST_DIR/null-b.json" a=1000 b=null
write_set "$TEST_DIR/string-b.json" a=1000 b='"1000"'
jq '.failures = [{"name":"b","error":"OutOfMemory"}]' "$TEST_DIR/pair.json" >"$TEST_DIR/failed-b.json"
jq '.failures = []' "$TEST_DIR/pair.json" >"$TEST_DIR/no-failures.json"

expect_exit 0 "identical case set" "$TEST_DIR/pair.json" "$TEST_DIR/pair.json"
expect_exit 0 "empty failures list" "$TEST_DIR/pair.json" "$TEST_DIR/no-failures.json"
expect_exit 0 "new case in current is allowed" "$TEST_DIR/pair.json" "$TEST_DIR/a-plus-new.json"
expect_exit 2 "baseline case missing from current" "$TEST_DIR/pair.json" "$TEST_DIR/only-a.json"
expect_exit 2 "rename does not cancel out" "$TEST_DIR/pair.json" "$TEST_DIR/a-renamed.json"
expect_exit 0 "explicit retirement" "$TEST_DIR/pair.json" "$TEST_DIR/only-a.json" BENCH_ALLOW_MISSING=b
expect_exit 0 "retirement list is comma separated" "$TEST_DIR/pair.json" "$TEST_DIR/only-a.json" BENCH_ALLOW_MISSING=x,b
expect_exit 2 "retiring a different case does not cover b" "$TEST_DIR/pair.json" "$TEST_DIR/only-a.json" BENCH_ALLOW_MISSING=bb
expect_exit 2 "duplicate name in current" "$TEST_DIR/pair.json" "$TEST_DIR/dup-a.json"
expect_exit 2 "duplicate name in baseline" "$TEST_DIR/dup-a.json" "$TEST_DIR/pair.json"
expect_exit 2 "null min_ns is a schema error" "$TEST_DIR/pair.json" "$TEST_DIR/null-b.json"
expect_exit 2 "string min_ns is a schema error" "$TEST_DIR/pair.json" "$TEST_DIR/string-b.json"
expect_exit 2 "runner-reported failure" "$TEST_DIR/pair.json" "$TEST_DIR/failed-b.json"

# -- host contract: timings from two machines never compare --
jq '.host = "arm64-27.2.1-Mac16,5"' "$TEST_DIR/pair.json" >"$TEST_DIR/host-dev.json"
jq '.host = "arm64-26.7.3-VirtualMac2,1"' "$TEST_DIR/pair.json" >"$TEST_DIR/host-runner.json"
jq '.host = "unknown"' "$TEST_DIR/pair.json" >"$TEST_DIR/host-unknown.json"
expect_exit 0 "same host" "$TEST_DIR/host-dev.json" "$TEST_DIR/host-dev.json"
expect_exit 2 "different hosts" "$TEST_DIR/host-dev.json" "$TEST_DIR/host-runner.json"
expect_exit 0 "an unrecorded host is not a mismatch" "$TEST_DIR/host-unknown.json" "$TEST_DIR/host-runner.json"

# -- same-machine A/B (bench_against_base.sh): per-case minimum over alternating rounds --
# A fixture repository whose "benchmark" pops the next value of its side's sequence; the base
# tree is told from the current one by a file only the second commit has.
AB="$TEST_DIR/ab"
mkdir -p "$AB/repo/scripts"
cp scripts/bench_against_base.sh scripts/bench_host.sh scripts/check_bench_regression.sh "$AB/repo/scripts/"
cat >"$AB/emit.sh" <<'EMIT'
#!/usr/bin/env bash
set -euo pipefail
side=base; [[ -f current_marker ]] && side=current
seq="$AB_DIR/$side.seq"
value=$(head -1 "$seq"); sed -i.bak 1d "$seq"
[[ "$value" == fail ]] && exit 1
printf '{"results":[{"name":"probe","median_ns":%s,"p95_ns":%s,"min_ns":%s,"mean_ns":%s,"samples":1,"iters_per_sample":1}]}\n' \
    "$value" "$value" "$value" "$value" >"$1"
EMIT
git -C "$AB/repo" init -q
git -C "$AB/repo" -c user.name=t -c user.email=t@example.invalid add -A
git -C "$AB/repo" -c user.name=t -c user.email=t@example.invalid commit -q -m base
touch "$AB/repo/current_marker"
git -C "$AB/repo" -c user.name=t -c user.email=t@example.invalid add -A
git -C "$AB/repo" -c user.name=t -c user.email=t@example.invalid commit -q -m current

# expect_ab <code> <label> <first current value> <base values...> -- <later current values...>
expect_ab() {
    local want="$1" label="$2" first="$3"; shift 3
    : >"$AB/base.seq"; : >"$AB/current.seq"
    local target="$AB/base.seq" v
    for v in "$@"; do
        if [[ "$v" == -- ]]; then target="$AB/current.seq"; else echo "$v" >>"$target"; fi
    done
    write_set "$AB/current.json" probe="$first"
    local got=0
    (cd "$AB/repo" && AB_DIR="$AB" BENCH_CMD="bash $AB/emit.sh %OUT%" NOISE_FLOOR_NS=200 ZENIT_BENCH_HOST=fixture \
        bash scripts/bench_against_base.sh HEAD^ "$AB/current.json" 15) >"$AB/out.log" 2>&1 || got=$?
    if [[ "$got" -ne "$want" ]]; then
        echo "benchmark A/B contract '$label': expected exit $want, got $got" >&2
        cat "$AB/out.log" >&2
        exit 1
    fi
}
expect_ab 0 "within the threshold on the first round" 1100 1000 --
expect_ab 0 "a slow first current run clears on the next round" 1500 1000 1300 -- 1050
expect_ab 0 "a fast later base run does not hide that current also got faster" 1500 1400 1000 -- 1100
expect_ab 1 "a regression stays over the threshold in every round" 1500 1000 1100 1050 1000 -- 1400 1450 1500
expect_ab 1 "one lucky base run cannot be offset by noise on current" 1500 1000 1200 1200 1200 -- 1300 1250 1200
expect_ab 2 "a failed benchmark run fails the gate" 1500 1000 fail --
[[ $(wc -l <"$AB/base.seq") -eq 0 ]] || { echo "benchmark A/B contract: unexpected base runs left" >&2; exit 1; }

echo "benchmark noise-floor regression contract: PASS"
echo "benchmark case-set contract: PASS"
echo "benchmark host contract: PASS"
echo "benchmark same-machine A/B contract: PASS"
