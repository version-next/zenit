/// Fixture for scripts/test_storybook_e2e_parallel_contract.sh: no real app, no RPC. Every test appends
/// "<ms> <pid> <name>" to $FIXTURE_TRACE so the contract can check placement and ordering;
/// FIXTURE_FAIL names a test that throws. The preflight waits for the fake app
/// (e2e/fixtures/fake_app.sh) to claim the file-RPC dir, as the real suite's preflight waits for
/// the app's health: the supervisor judges how a ready app quits.
import { appendFileSync, existsSync } from "node:fs";
import { join } from "node:path";
import { test, run } from "../runner";

function step(name: string, ms = 30) {
  return async () => {
    appendFileSync(process.env.FIXTURE_TRACE!, `${Date.now()} ${process.pid} ${name}\n`);
    await new Promise((r) => setTimeout(r, ms));
    if (process.env.FIXTURE_FAIL === name) throw new Error(`fixture failure: ${name}`);
  };
}

async function appReady(): Promise<void> {
  const owner = join(process.env.ZENIT_E2E_FILE_RPC_DIR!, "owner.json");
  for (let i = 0; i < 100 && !existsSync(owner); i++) await new Promise((r) => setTimeout(r, 100));
  if (!existsSync(owner)) throw new Error("app never claimed its RPC dir");
}

test("preflight", async () => {
  await appReady();
  await step("preflight", 5)();
}, { fatal: true });
for (let i = 0; i < 12; i++) test(`work ${i}`, step(`work ${i}`, 20 + i * 10));
test("timing gate", step("timing gate", 50), { serial: "fixture: measures wall time" });
test("invariant", step("invariant", 5), { final: true });

run();
