#!/usr/bin/env bash
# Stand-in for the TypeScript runner (ZENIT_E2E_BUN) in the supervisor's contract tests. Like the
# real suite's preflight, it first waits until the app is ready (owner.json in the file-RPC dir),
# then "runs" for FAKE_RUNNER_SECONDS (whole seconds, default 0) and exits with FAKE_RUNNER_STATUS (default 0).
# FAKE_RUNNER_NO_WAIT=1 skips the readiness wait (a suite that never talks to the app).
if [[ "${FAKE_RUNNER_NO_WAIT:-}" != 1 ]]; then
  for _ in $(seq 1 100); do
    [[ -s "$ZENIT_E2E_FILE_RPC_DIR/owner.json" ]] && break
    sleep 0.1
  done
  [[ -s "$ZENIT_E2E_FILE_RPC_DIR/owner.json" ]] || { echo "fake runner: app never became ready" >&2; exit 1; }
fi
[[ "${FAKE_RUNNER_SECONDS:-0}" =~ ^[0-9]+$ ]] || { echo "fake runner: FAKE_RUNNER_SECONDS must be whole seconds" >&2; exit 2; }
# Short sleeps: when the supervisor kills this runner, no long-lived child keeps its output open.
deadline=$(( SECONDS + ${FAKE_RUNNER_SECONDS:-0} ))
while (( SECONDS < deadline )); do sleep 0.1; done
exit "${FAKE_RUNNER_STATUS:-0}"
