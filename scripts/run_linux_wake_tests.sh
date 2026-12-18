#!/usr/bin/env bash
# Unit tests of the Linux event-loop wake (src/platform/linux/wake.zig: process-wide eventfd behind
# platform.Window.postEmptyEvent, which Inbox.notify and MultiWindowApp.wakeFromAnyThread use).
# On Linux they run natively. Elsewhere a static musl test binary is cross-compiled and run in a
# throwaway container without network (ZENIT_LINUX_TEST_IMAGE, default alpine:3.20).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/src/platform/linux/wake.zig"
if [[ "$(uname -s)" == Linux ]]; then
  exec zig test "$src"
fi
case "$(uname -m)" in
  arm64 | aarch64) target=aarch64-linux-musl ;;
  *) target=x86_64-linux-musl ;;
esac
out=$(mktemp -d "${TMPDIR:-/tmp}/zenit-linux-wake.XXXXXX")
trap 'rm -rf "$out"' EXIT
zig test "$src" -target "$target" --test-no-exec -femit-bin="$out/wake-test"
docker run --rm --network none -v "$out:/t:ro" "${ZENIT_LINUX_TEST_IMAGE:-alpine:3.20}" /t/wake-test
