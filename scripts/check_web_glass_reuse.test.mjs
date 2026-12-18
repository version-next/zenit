// Glass reuse contract (web/runtime/zenit-glass-memo.mjs spans, zenit-glass.mjs executor):
// whichever glass spans are reused, the executor resumes in the pass state the stream has
// at the next glass event. Replays every subset of reusable spans on a device that
// enforces WebGPU's pass rules (one open pass per encoder, no encoder work inside it).
import assert from 'node:assert/strict';
import { replayTrace } from '../web/runtime/zenit-glass.mjs';
import { glassSpans } from '../web/runtime/zenit-glass-memo.mjs';

const FRAME = 0;
const textures = (n) => Array.from({ length: n }, (_, id) => ({ id, w: 8, h: 8, format: id === FRAME ? 'bgra8unorm' : 'rgba16float', frame: id === FRAME }));
let passId = 0;
const pass = (target, load = 'load') => ({ op: 'pass', id: ++passId, target, load, clear: [0, 0, 0, 0] });
const end = () => ({ op: 'end' });
const glass = (owner) => ({ op: 'glass', owner, rect: [0, 0, 8, 8] });
const capture = (dst) => ({ op: 'copy', src: FRAME, sx: 0, sy: 0, w: 8, h: 8, dst, dx: 0, dy: 0, clear: false, render: false, seed: false });
const composite = (t) => ({ op: 'composite', t, w: 8, h: 8, uv: [0, 0, 1, 1], tint: [1, 1, 1, 1], radii: [0, 0, 0, 0], transform: [1, 0, 0, 1, 0, 0], rotate: 0, scale: 1, offscreen: 0, premultiplied: true, world: [0, 0, 8, 8] });
// A glass with work, as the encoder records it: it ends the pass it was announced in,
// captures the frame, and composites in the restored frame pass (left open).
const work = (owner, t) => [glass(owner), end(), pass(t, 'clear'), end(), capture(t), pass(FRAME), composite(t)];

function device(log) {
  let open = null;
  const encoder = () => ({
    beginRenderPass(d) {
      assert.equal(open, null, 'beginRenderPass while a pass is open');
      const p = { end() { assert.equal(open, p, 'end of a pass that is not open'); open = null; }, setPipeline() {}, setViewport() {}, setScissorRect() {}, setBindGroup() {}, draw() {} };
      open = p;
      log.push(`pass ${d.colorAttachments[0].view.label}`);
      return p;
    },
    copyTextureToTexture() { assert.equal(open, null, 'copy while a pass is open'); },
    finish() { assert.equal(open, null, 'finish while a pass is open'); return {}; },
  });
  return { createCommandEncoder: encoder, queue: { submit() {} } };
}

// One update the way GlassLive.run drives it: spans, then the replay with the host's hooks.
async function update(events, textureCount, reuse, memo) {
  const trace = { textures: textures(textureCount), samplers: [], pipelines: [], buffers: [], snapshots: [], events };
  const ended = new Set();
  { let o = null; for (const e of events) { if (e.op === 'pass') o = e.id; else if (e.op === 'end' && o != null) { ended.add(o); o = null; } } }
  const spans = glassSpans(trace, new Uint8Array(0), FRAME, () => -1, null, [0, 0, 8, 8], 1, ended, '', String, false);
  const skipSpans = new Set(), cached = new Map();
  for (const sp of spans) if (reuse.has(sp.ordinal)) {
    assert(sp.reusable, `span ${sp.ordinal} is reusable`);
    skipSpans.add(sp.ordinal); cached.set(sp.ordinal, memo.get(sp.ordinal));
  }
  const log = [];
  const dev = device(log);
  const shaders = { device: dev, storageBuffers: () => [], reserve() {}, commit() {}, acquire: (w, h, format, label) => ({ label }), release() {}, view: (t) => t };
  // The host clears the frame and lays the backdrop before each glass: encoder-level work.
  const hooks = { glass: (e, enc) => enc.beginRenderPass({ colorAttachments: [{ view: { label: 'host' } }] }).end(), composite() {} };
  const { composites } = await replayTrace(shaders, trace, new ArrayBuffer(0), null, { frame: { label: 'frame' }, hooks, skipSpans, cached, spans });
  return { spans, composites, passes: log.filter((l) => l !== 'pass host').length };
}

async function everySubset(name, events, textureCount, expect) {
  const full = await update(events, textureCount, new Set(), new Map());
  expect.spans?.(full.spans);
  const memo = new Map(full.spans.map((sp) => [sp.ordinal, full.composites.filter((c) => c.ordinal === sp.ordinal)]));
  const reusable = full.spans.filter((sp) => sp.reusable).map((sp) => sp.ordinal);
  for (let mask = 0; mask < 1 << reusable.length; mask++) {
    const reuse = new Set(reusable.filter((_, b) => mask & (1 << b)));
    const what = `${name}, reusing [${[...reuse]}]`;
    const got = await update(events, textureCount, reuse, memo).catch((x) => assert.fail(`${what}: ${x.message}`));
    // The same composites in the same order, cached where the span was reused; only the
    // recomputed spans' passes run.
    assert.deepEqual(got.composites.map((c) => [c.owner, !!c.cached]), full.composites.map((c) => [c.owner, reuse.has(c.ordinal)]), what);
    assert.equal(got.passes, expect.passes(reuse), `${what}: passes run`);
  }
  return 1 << reusable.length;
}

let replays = 0;

// Glass 11 and 12 yield no work (e.g. zero width): they are announced in the frame pass
// that holds glass 10's composite, and leave it open for glass 13.
replays += await everySubset('workless glass between two glass', [
  pass(FRAME), ...work(10, 1), glass(11), glass(12), ...work(13, 2), end(),
], 3, {
  spans: (spans) => assert.deepEqual(spans.map((s) => [s.owner, s.reusable, s.inFrame]), [[10, true, true], [11, true, true], [12, true, true], [13, true, false]]),
  passes: (reuse) => (reuse.has(0) ? 0 : 1) + (reuse.has(3) ? 0 : 1),
});

// The first glass of the frame yields no work: the pass it leaves open began before any span.
replays += await everySubset('workless glass first', [
  pass(FRAME), glass(11), ...work(13, 1), end(),
], 2, {
  spans: (spans) => assert.deepEqual(spans.map((s) => [s.owner, s.reusable, s.inFrame]), [[11, true, true], [13, true, false]]),
  passes: (reuse) => (reuse.has(1) ? 0 : 1),
});

// The last glass yields no work: its span holds the end of the frame pass.
replays += await everySubset('workless glass last', [
  pass(FRAME), ...work(10, 1), glass(11), end(),
], 2, {
  spans: (spans) => assert.deepEqual(spans.map((s) => [s.owner, s.reusable, s.inFrame]), [[10, true, true], [11, true, false]]),
  passes: (reuse) => (reuse.has(0) ? 0 : 1),
});

// Inside a pass the executor runs (an offscreen layer), no span is reused: skipping one
// would lose the layer's pass state.
replays += await everySubset('workless glass in an offscreen layer', [
  pass(FRAME), end(), pass(1, 'clear'), glass(11), glass(12), end(), pass(FRAME), end(),
], 2, {
  spans: (spans) => assert.deepEqual(spans.map((s) => [s.owner, s.reusable]), [[11, false], [12, false]]),
  passes: () => 1,
});

console.log(`PASS glass reuse resumes in the stream's pass state (${replays} replays over 4 stream shapes)`);
