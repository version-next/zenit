/// text-motion-surface.test.ts: text that a transform animation magnifies, overshoots or slides
/// must move as one picture of its settled raster: no glyph re-rounds or changes raster on its
/// own, during the animation or when it settles.
///
/// Story textmotion has four lanes (examples/storybook/text_motion/mod.zig): a magnified own
/// scale (1 -> 1.0625), an own scale that overshoots 1 on ease_out_back (0.7 -> 1), a declarative
/// translate-x transition on a group-opacity panel (a capture surface throughout) and the same
/// transition on a node that opens no surface at rest. On a locked 60 Hz clock every frame of a run is
/// captured and explained by the static-texture forward model (static-texture-model.ts): the
/// settled picture resampled through a fitted scale + offset. The score is the worst rms residual
/// over the lane's text, in gray levels; a static texture leaves only 8-bit rounding (<= 0.16).
///
/// Measured (macOS, 2x): before the fix every lane left 10-15 gray for the whole flight (animated
/// raster inside surfaces, a raster scale that followed the current magnification, direct-drawn
/// slides) plus a one-frame 12.6 gray seam where the overshoot settled; after, <= 0.13 everywhere.
///
/// The picture being the same every frame, the surface is rasterized once (frame 0) and its GPU
/// retained texture reused for the rest of the flight: over frames 1..27 (counted from right
/// after frame 0) every lane must show retained misses 0 and a hit per frame (/stats). Measured: before, hits 0 misses 0 (every frame drawn uncached:
/// unpromoted surfaces had no retained id, an ancestor clip projected into the surface changed
/// its fingerprint each frame, the rest origin's ULP noise changed its raster key); after, one
/// raster per lane and hits on every frame.
///
/// Run: ZENIT_E2E_TEST_FILE=e2e/text-motion-surface.test.ts bash scripts/run_storybook_e2e.sh
/// TEXT_MOTION_LANES=magnify,slide limits the lanes; TEXT_MOTION_REPORT_ONLY=1 never fails.
import { mkdirSync } from "node:fs";
import { clickTestId, mouseMove, query, request, screenshot, sleep, stats, tree, waitForServerReady } from "./client";
import { decodePng } from "./png";
import { explain, fit, inkBox, load, type Region } from "./static-texture-model";
import { appendLog, assert, getSessionDir, run, test } from "./runner";

const STEP = 1000 / 60;
const FRAMES = 28;
const MAX_RMS_GRAY = Number(process.env.TEXT_MOTION_MAX_RMS_GRAY ?? "1.5");
const REPORT_ONLY = process.env.TEXT_MOTION_REPORT_ONLY === "1";
const ALL_LANES = ["magnify", "overshoot", "slide", "direct"] as const;
type Lane = (typeof ALL_LANES)[number];
const LANES: Lane[] = (process.env.TEXT_MOTION_LANES?.split(",") as Lane[] | undefined) ?? [...ALL_LANES];

interface Rect { x: number; y: number; w: number; h: number }

async function advance(ms: number): Promise<void> {
  const r: any = await request("POST", "/clock/advance", { ms });
  if (r.error) throw new Error(`advance: ${JSON.stringify(r)}`);
  for (let i = 0; i < 2000 && ((await request("GET", "/stats")) as any).clock_budget_ms > 0; i++) await sleep(5);
}

interface RetainedCounts { hits: number; misses: number }

/// Cumulative retained counters from /stats. Anything but finite non-negative numbers fails: a
/// missing counter turned into NaN, which no comparison rejects (a gate that passes on nothing).
async function retainedCounts(): Promise<RetainedCounts> {
  const s: any = await stats();
  assert(s && !s.error, `/stats: ${JSON.stringify(s)}`);
  const hits = s.retained_hits, misses = s.retained_misses;
  for (const [name, v] of [["retained_hits", hits], ["retained_misses", misses]] as const)
    assert(typeof v === "number" && Number.isFinite(v) && v >= 0, `/stats ${name} must be a finite non-negative number, got ${JSON.stringify(v)}`);
  return { hits, misses };
}

async function measureLane(lane: Lane, dir: string, scale: number) {
  await request("POST", "/clock", { step_ms: 0 });
  await clickTestId("story.textmotion.reset"); await mouseMove(-10, -10); await sleep(600);
  const laneNode = (await query(`story.textmotion.${lane}.lane`))[0];
  assert(laneNode, `${lane} lane must mount`);
  const rect = laneNode.rect as Rect;
  const within: Region = {
    x0: Math.round(rect.x * scale), y0: Math.round(rect.y * scale),
    x1: Math.round((rect.x + rect.w) * scale), y1: Math.round((rect.y + rect.h) * scale),
  };

  const lock: any = await request("POST", "/clock", { step_ms: STEP, locked: true });
  assert(!lock.error, `clock lock: ${JSON.stringify(lock)}`);
  await advance(STEP * 4);
  await clickTestId(`story.textmotion.${lane}.run`);
  await mouseMove(-10, -10);
  const frames: string[] = [];
  let cache: RetainedCounts | null = null;
  for (let i = 0; i < FRAMES; i++) {
    await advance(STEP);
    // Frame 0 rasterizes the surface; count what frames 1..FRAMES-1 cost.
    if (i === 0) cache = await retainedCounts();
    const p = `${dir}/${lane}-${String(i).padStart(2, "0")}.png`;
    await screenshot(p); frames.push(p);
  }
  const after = await retainedCounts();
  const flight = { hits: after.hits - cache!.hits, misses: after.misses - cache!.misses };
  await advance(800);
  const settledPath = `${dir}/${lane}-settled.png`;
  await screenshot(settledPath);
  await request("POST", "/clock", { step_ms: 0 });

  const pad = Math.round(4 * scale);
  const settled = load(settledPath);
  const sb = inkBox(settled, within, 0);
  assert(sb !== null, `${lane}: no settled text in the lane`);
  let worst = 0, worstId = "", sum = 0, measured = 0;
  let kMin = Infinity, kMax = -Infinity, bMin = Infinity, bMax = -Infinity;
  let prev: number[] | null = null;
  const rows: string[] = [];
  for (const path of frames) {
    const frame = load(path);
    const fb = inkBox(frame, within, 0);
    const id = path.slice(-6, -4);
    if (!fb) { rows.push(`${id} no ink`); continue; }
    const r: Region = { x0: fb.x0 - pad, y0: fb.y0 - pad, x1: fb.x1 + pad, y1: fb.y1 + pad };
    // Start from the ink boxes (centres and width ratio) or the previous frame's fit, whichever
    // the model already explains better: a slide moves several px per frame, more than the
    // fit's basin around the previous answer on periodic text.
    const k0 = (fb.x1 - fb.x0) / (sb!.x1 - sb!.x0);
    const boxes = [k0, (fb.x0 + fb.x1) / 2 - k0 * (sb!.x0 + sb!.x1) / 2, (fb.y0 + fb.y1) / 2 - k0 * (sb!.y0 + sb!.y1) / 2];
    const guess = prev && explain(frame, settled, r, prev).sse < explain(frame, settled, r, boxes).sse ? prev : boxes;
    const m = fit(frame, settled, r, guess);
    prev = m.p;
    worst = Math.max(worst, m.rms);
    if (m.rms === worst) worstId = id;
    sum += m.rms; measured++;
    kMin = Math.min(kMin, m.p[0]); kMax = Math.max(kMax, m.p[0]);
    bMin = Math.min(bMin, m.p[1]); bMax = Math.max(bMax, m.p[1]);
    rows.push(`${id} k=${m.p[0].toFixed(4)} b=(${m.p[1].toFixed(2)},${m.p[2].toFixed(2)}) alpha=${m.alpha.toFixed(3)} rms=${m.rms.toFixed(2)} gray`);
  }
  const mean = measured > 0 ? sum / measured : 0;
  const line = `  ${lane}: frames=${measured} worst rms=${worst.toFixed(2)} gray (frame ${worstId}) mean=${mean.toFixed(2)} k=[${kMin.toFixed(3)},${kMax.toFixed(3)}] bx=[${bMin.toFixed(1)},${bMax.toFixed(1)}] (limit ${MAX_RMS_GRAY})`;
  const cacheLine = `  ${lane}: retained hits=${flight.hits} misses=${flight.misses} over frames 1..${FRAMES - 1}`;
  appendLog(line);
  appendLog(cacheLine);
  console.log(cacheLine);
  for (const row of rows) appendLog(`    ${row}`);
  console.log(line);
  // Every lane stays visible for the whole run: a frame without its text is a failure, not a skip.
  assert(measured === FRAMES, `${lane}: only ${measured} of ${FRAMES} frames show the text`);
  // The run must really have moved the text (a frozen lane would explain itself perfectly).
  const moved = lane === "slide" || lane === "direct" ? bMax - bMin > 20 * scale : kMax - kMin > 0.03;
  assert(moved, `${lane}: the text did not move (k=[${kMin}, ${kMax}] bx=[${bMin}, ${bMax}])`);
  return { worst, flight };
}

test("text motion: magnified, overshooting and sliding text moves as one picture", async () => {
  await waitForServerReady(60000);
  await clickTestId("nav.textmotion");
  await mouseMove(-10, -10);
  await sleep(800);
  const dir = `${getSessionDir()}/text-motion-surface`;
  mkdirSync(dir, { recursive: true });
  const root = await tree();
  const probe = `${dir}/probe.png`;
  await screenshot(probe);
  const scale = decodePng(probe).width / root.rect.w;
  const failures: string[] = [];
  for (const lane of LANES) {
    const { worst, flight } = await measureLane(lane, dir, scale);
    if (worst > MAX_RMS_GRAY) failures.push(`${lane}: text departs from a static-texture composite (rms ${worst.toFixed(2)} gray > ${MAX_RMS_GRAY})`);
    // The surface holds one picture for the whole flight: rasterized on frame 0, then reused.
    if (flight.misses !== 0 || flight.hits < FRAMES - 1) failures.push(`${lane}: the surface re-rasterized during the flight (retained hits=${flight.hits} misses=${flight.misses})`);
  }
  if (REPORT_ONLY) { for (const f of failures) console.log(`  (report only) ${f}`); return; }
  assert(failures.length === 0, failures.join("; "));
});

await run();
