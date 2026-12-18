import { readFile, rm } from "node:fs/promises";
import { join } from "node:path";
import {
  clickTestId,
  getUIJson,
  sleep,
  waitFor,
  waitForServerReady,
  type UINode,
} from "./client";
import { assert, appendLog, getSessionDir, run, test } from "./runner";

function collectNodes(node: UINode, out: UINode[] = []): UINode[] {
  out.push(node);
  for (const child of node.children ?? []) collectNodes(child, out);
  return out;
}

test("getUIJson: captures live window as ui-tree/v1 with flex layout, text, vectors, and file export", async () => {
  await waitForServerReady();

  const doc = await getUIJson();
  assert(doc.schema === "ui-tree/v1", `unexpected schema: ${doc.schema}`);
  assert(doc.version === 1, `unexpected version: ${doc.version}`);
  assert(doc.root.kind === "frame", `expected frame root, got ${doc.root.kind}`);
  assert(doc.root.box.w > 100 && doc.root.box.h > 100, `unexpected root box: ${JSON.stringify(doc.root.box)}`);
  assert((doc.stats?.nodes ?? 0) > 10, `expected >10 nodes, got ${JSON.stringify(doc.stats)}`);
  assert((doc.stats?.autoLayout ?? 0) > 0, `expected autoLayout containers, got ${JSON.stringify(doc.stats)}`);

  const all = collectNodes(doc.root);
  const texts = all.filter((n) => n.kind === "text");
  assert(texts.length > 0, "expected visible text nodes in live Storybook UI");
  for (const t of texts) {
    assert(typeof t.text?.content === "string" && t.text.content.length > 0, `empty text node ${t.id}`);
    assert(typeof t.text?.style.font.family === "string" && t.text.style.font.family.length > 0, `missing font family on ${t.id}`);
    assert(typeof t.text?.style.lineHeight === "number" && t.text.style.lineHeight > 0, `invalid lineHeight on ${t.id}`);
  }
  const vectors = all.filter((n) => n.kind === "vector");
  for (const v of vectors) {
    assert(v.vector?.svg.startsWith("<svg"), `invalid vector svg on ${v.id}`);
  }

  // Scoped root + path export
  const outPath = join(getSessionDir(), "storybook-ui-tree.json");
  const saved = await getUIJson({ path: outPath });
  assert(saved.ok === true, `file export failed: ${JSON.stringify(saved)}`);
  assert(saved.bytes > 500, `expected >500 bytes written, got ${saved.bytes}`);
  const parsed = JSON.parse(await readFile(outPath, "utf8"));
  assert(parsed.schema === "ui-tree/v1", "written file schema mismatch");
  await rm(outPath, { force: true });

  // Unknown root test_id fails explicitly
  let failed = false;
  try {
    await getUIJson({ root: "definitely.nonexistent.test.id" });
  } catch {
    failed = true;
  }
  assert(failed, "unknown root test_id must reject with an error");

  appendLog(`ui_json stats: ${JSON.stringify(doc.stats)}`);
});

test("getUIJson: reflects live interactive UI state (opening Modal overlay)", async () => {
  await waitForServerReady();

  await clickTestId("nav.modal");
  await sleep(150);

  const before = await getUIJson();
  const hasModalTrigger = collectNodes(before.root).some(
    (n) => n.source?.testid?.includes("modal") || n.text?.content.includes("Modal"),
  );
  assert(hasModalTrigger, "expected Modal story content in ui-tree/v1 after navigation");

  // Open a modal dialog if the story exposes a trigger button
  const openTrigger = collectNodes(before.root).find(
    (n) => n.source?.testid && /open|basic|trigger/i.test(n.source.testid),
  );
  if (openTrigger?.source?.testid) {
    await clickTestId(openTrigger.source.testid);
    const after = await waitFor(async () => {
      const snap = await getUIJson();
      const nodes = collectNodes(snap.root);
      return nodes.length > collectNodes(before.root).length ? snap : null;
    });
    assert(after.schema === "ui-tree/v1", "open-modal snapshot must be valid ui-tree/v1");
    appendLog(`modal opened: nodes ${collectNodes(before.root).length} -> ${collectNodes(after.root).length}`);
  }
});

run();
