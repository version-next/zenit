#!/usr/bin/env bash
# Stand-in for a test-mode app under scripts/run_storybook_e2e.sh, for the supervisor's contract
# tests. It follows the real app's protocol: install the SIGTERM handler, then claim the file-RPC
# dir by publishing owner.json with its pid (what zenit_app's runtime does before the harness
# serves), then idle until SIGTERM and exit 0.
#
# Behaviour switches (environment):
#   FAKE_APP_EXIT_AT_START=<rc>  exit with <rc> before claiming the dir (a crash at launch)
#   FAKE_APP_ONLY_PORT=<port>    apply FAKE_APP_EXIT_AT_START only when ZENIT_E2E_PORT is <port>
#   FAKE_APP_NO_CLAIM=1          never claim the dir (an app that never becomes ready)
#   FAKE_APP_QUIT_STATUS=<rc>    exit with <rc> on SIGTERM (a teardown crash), default 0
#   FAKE_APP_QUIT=hang           ignore SIGTERM (a teardown that never finishes)
#   FAKE_APP_TERM_LINE=<text>    print <text> to stderr on SIGTERM (an exit-time report)
#   FAKE_APP_PRINT_MODE=1        print ZENIT_E2E_BACKGROUND (or "unset") at start
if [[ -n "${FAKE_APP_EXIT_AT_START:-}" ]] &&
  [[ -z "${FAKE_APP_ONLY_PORT:-}" || "${ZENIT_E2E_PORT:-}" == "$FAKE_APP_ONLY_PORT" ]]; then
  exit "$FAKE_APP_EXIT_AT_START"
fi
if [[ "${FAKE_APP_QUIT:-}" == hang ]]; then
  trap '' TERM
else
  trap '[[ -n "${FAKE_APP_TERM_LINE:-}" ]] && printf "%s\n" "$FAKE_APP_TERM_LINE" >&2; exit "${FAKE_APP_QUIT_STATUS:-0}"' TERM
fi
if [[ "${FAKE_APP_PRINT_MODE:-}" == 1 ]]; then printf '%s\n' "${ZENIT_E2E_BACKGROUND-unset}"; fi
if [[ "${FAKE_APP_NO_CLAIM:-}" != 1 ]]; then
  printf '{"pid":"%s","claimed_at_ns":"0"}' "$$" >"$ZENIT_E2E_FILE_RPC_DIR/owner.json.tmp"
  mv "$ZENIT_E2E_FILE_RPC_DIR/owner.json.tmp" "$ZENIT_E2E_FILE_RPC_DIR/owner.json"
fi
while true; do sleep 0.1 & wait "$!"; done
