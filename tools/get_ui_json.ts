#!/usr/bin/env bun
/**
 * One-shot CLI to dump the live UI of any running `-Dtest-mode=true` Zenit app
 * as a `ui-tree/v1` JSON document (ready for `.pen` reconstruction or `libs/ui-tree`).
 *
 * Usage:
 *   bun run tools/get_ui_json.ts [--root <test_id>] [--all] [--no-flatten] [--out <file.json>] [--rpc-dir <dir>]
 */
import { resolve } from "node:path";
import { getUIJson, waitForServerReady } from "../e2e/client.ts";

const args = process.argv.slice(2);
let root: string | undefined;
let visibleOnly = true;
let flatten = true;
let outPath: string | undefined;

for (let i = 0; i < args.length; i++) {
  const arg = args[i];
  if (arg === "--root" && i + 1 < args.length) {
    root = args[++i];
  } else if (arg === "--all") {
    visibleOnly = false;
  } else if (arg === "--no-flatten") {
    flatten = false;
  } else if ((arg === "--out" || arg === "-o") && i + 1 < args.length) {
    outPath = resolve(args[++i]);
  } else if (arg === "--rpc-dir" && i + 1 < args.length) {
    process.env.ZENIT_E2E_FILE_RPC_DIR = args[++i];
  } else if (arg === "--help" || arg === "-h") {
    console.log(
      "Usage: bun run tools/get_ui_json.ts [--root <test_id>] [--all] [--no-flatten] [--out <file.json>] [--rpc-dir <dir>]",
    );
    process.exit(0);
  } else {
    console.error(`Unknown argument: ${arg}`);
    process.exit(2);
  }
}

await waitForServerReady();

if (outPath) {
  const res = await getUIJson({ root, visibleOnly, flatten, path: outPath });
  console.error(
    `Wrote ${res.bytes} bytes to ${res.path} (nodes=${res.stats.nodes}, autoLayout=${res.stats.autoLayout}, texts=${res.stats.texts}, vectors=${res.stats.vectors})`,
  );
} else {
  const doc = await getUIJson({ root, visibleOnly, flatten });
  process.stdout.write(JSON.stringify(doc, null, 2) + "\n");
}
