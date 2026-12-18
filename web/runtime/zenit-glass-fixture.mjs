// P1 glass fixtures (docs/WEB_GLASS_DESIGN.md §8): paint the storybook's glass
// with native pass traces replayed on WebGPU, in place of the CSS
// backdrop-filter tier, to validate the DOM side of the glass paint island —
// canvas placement under the node's DOM children, device-pixel alignment,
// colour and alpha — before wasm produces the trace itself (P2).
//
// Each traced glass ends in a `composite` event: the glass texture region
// (uv) drawn as a quad at window logical coordinates (transform). The quad is
// mapped from the native window to this page through the story panel rect,
// matched to the DOM element that carries the CSS glass, and drawn into a
// canvas inside that element (z-index -1 under its children). The element's
// CSS glass (backdrop-filter, veil, clip-path) is switched off.
//
// Usage: storybook/index.html?glass=fixture, with zig-out/glass-trace (from
// scripts/glass_trace.sh) reachable at ../glass-trace/.
import { GlassShaders, replayTrace } from './zenit-glass.mjs';

const BLIT = /* wgsl */ `
struct U { uv: vec4f, tint: vec4f, radii: vec4f, size: vec2f, dpr: f32, _p: f32 };
@group(0) @binding(0) var<uniform> u: U;
@group(0) @binding(1) var tex: texture_2d<f32>;
@group(0) @binding(2) var smp: sampler;
struct V { @builtin(position) pos: vec4f, @location(0) t: vec2f };
@vertex fn vs(@builtin(vertex_index) i: u32) -> V {
  let c = vec2f(f32((i << 1u) & 2u), f32(i & 2u));
  var o: V; o.pos = vec4f(c.x * 2.0 - 1.0, 1.0 - c.y * 2.0, 0.0, 1.0); o.t = c; return o;
}
fn sdRound(p: vec2f, half: vec2f, r4: vec4f) -> f32 {
  var r = select(r4.x, r4.y, p.x > 0.0);
  if (p.y > 0.0) { r = select(r4.w, r4.z, p.x > 0.0); }
  r = min(r, min(half.x, half.y));
  let q = abs(p) - half + vec2f(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, vec2f(0.0))) - r;
}
@fragment fn fs(v: V) -> @location(0) vec4f {
  let uv = mix(u.uv.xy, u.uv.zw, v.t);
  var c = textureSampleLevel(tex, smp, uv, 0.0) * u.tint;
  if (max(max(u.radii.x, u.radii.y), max(u.radii.z, u.radii.w)) > 0.0) {
    let p = (v.t - 0.5) * u.size;
    let d = sdRound(p, u.size * 0.5, u.radii) * u.dpr;
    c *= clamp(0.5 - d, 0.0, 1.0);
  }
  return c;
}`;

export async function installGlassFixtures(zenit, { base = new URL('../glass-trace/', import.meta.url), interval = 300 } = {}) {
  const adapter = await navigator.gpu?.requestAdapter();
  if (!adapter) { console.warn('[glass-fixture] no WebGPU'); return; }
  const device = await adapter.requestDevice();
  device.addEventListener('uncapturederror', (e) => console.error('[glass-fixture]', e.error.message));
  const shaders = await GlassShaders.load(device, new URL('./glass/', import.meta.url));
  const format = navigator.gpu.getPreferredCanvasFormat();
  const module = device.createShaderModule({ code: BLIT });
  const blit = device.createRenderPipeline({ layout: 'auto', vertex: { module, entryPoint: 'vs' },
    fragment: { module, entryPoint: 'fs', targets: [{ format, blend: { color: { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' }, alpha: { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' } } }] } });
  const sampler = device.createSampler({ minFilter: 'linear', magFilter: 'linear' });
  let rects = {};
  try { rects = await (await fetch(new URL('rects.json', base))).json(); } catch {}

  let current = null, applied = [];
  const state = { story: null, glass: 0, unmatched: [], matches: [], done: false };
  zenit.glassFixture = state;

  const clear = () => {
    for (const a of applied) {
      a.canvas.remove();
      if (a.el._zGlassLayer === a.canvas) a.el._zGlassLayer = null;
      a.el._zBase = a.el._zBase.replace(' z-glass-gpu', ''); a.el.classList.remove('z-glass-gpu');
      if (a.positioned) a.el.style.removeProperty('position');
    }
    applied = [];
  };

  async function apply(story, panel) {
    clear();
    state.story = story; state.glass = 0; state.unmatched = []; state.matches = []; state.done = false;
    const native = rects[story];
    if (!native) { state.done = true; return; }
    let trace, blob;
    try {
      trace = await (await fetch(new URL(`${story}/trace.json`, base))).json();
      blob = await (await fetch(new URL(`${story}/blob.bin`, base))).arrayBuffer();
    } catch { state.done = true; return; }
    const snapshot = async (i) => (await fetch(new URL(`${story}/${trace.snapshots[i].file}`, base))).arrayBuffer();
    const { composites } = await replayTrace(shaders, trace, blob, snapshot);
    if (current !== story) return;
    const pr = panel.getBoundingClientRect();
    // Glass material elements (DomHost Op.glass).
    const candidates = [...zenit.glass.values()].filter((el) => el.isConnected);
    const dpr = devicePixelRatio;
    for (const e of composites) {
      if (e.offscreen) continue;
      const t = e.transform;
      if (t[0] !== 1 || t[1] !== 0 || t[2] !== 0 || t[3] !== 1 || e.rotate) { state.unmatched.push({ owner: 'transformed' }); continue; }
      // Native window logical -> page: through the story panel for glass inside it,
      // as is for the storybook's own chrome (same window size); snap to device pixels.
      const cx = t[4] + e.w / 2, cy = t[5] + e.h / 2;
      const inPanel = cx >= native.x && cx <= native.x + native.w && cy >= native.y && cy <= native.y + native.h;
      const x = Math.round((inPanel ? t[4] - native.x + pr.left : t[4]) * dpr) / dpr;
      const y = Math.round((inPanel ? t[5] - native.y + pr.top : t[5]) * dpr) / dpr;
      const quad = { x, y, w: e.w, h: e.h };
      const el = bestMatch(candidates, quad);
      if (!el) { state.unmatched.push(quad); continue; }
      if (el._zGlassLayer) { state.unmatched.push({ ...quad, dup: el.dataset.zid }); continue; }
      const er = el.getBoundingClientRect();
      state.matches.push({ quad, el: [er.left, er.top, er.width, er.height], zid: el.dataset.zid });
      const canvas = document.createElement('canvas');
      canvas.className = 'z-glass-canvas';
      Object.assign(canvas.style, { left: '0px', top: '0px', width: `${e.w}px`, height: `${e.h}px` });
      canvas.width = Math.round(e.w * dpr); canvas.height = Math.round(e.h * dpr);
      let positioned = false;
      if (!el._zBase.includes(' z-glass-gpu')) { el._zBase += ' z-glass-gpu'; el.classList.add('z-glass-gpu'); }
      // The element paints over its glass layer: it must be positioned like the canvas.
      if (getComputedStyle(el).position === 'static') { el.style.setProperty('position', 'relative'); positioned = true; }
      el.parentNode.insertBefore(canvas, el);
      el._zGlassLayer = canvas;
      const origin = canvas.getBoundingClientRect();
      canvas.style.left = `${x - origin.left}px`; canvas.style.top = `${y - origin.top}px`;
      const ctx = canvas.getContext('webgpu');
      ctx.configure({ device, format, alphaMode: 'premultiplied' });
      const ub = device.createBuffer({ size: 64, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
      device.queue.writeBuffer(ub, 0, new Float32Array([...e.uv, ...e.tint, ...e.radii, e.w, e.h, dpr, 0]));
      const enc = device.createCommandEncoder();
      const pass = enc.beginRenderPass({ colorAttachments: [{ view: ctx.getCurrentTexture().createView(), loadOp: 'clear', storeOp: 'store', clearValue: { r: 0, g: 0, b: 0, a: 0 } }] });
      pass.setPipeline(blit);
      pass.setBindGroup(0, device.createBindGroup({ layout: blit.getBindGroupLayout(0), entries: [
        { binding: 0, resource: { buffer: ub } }, { binding: 1, resource: e.texture.createView() }, { binding: 2, resource: sampler }] }));
      pass.draw(3);
      pass.end();
      device.queue.submit([enc.finish()]);
      applied.push({ el, canvas, positioned });
      state.glass++;
    }
    await device.queue.onSubmittedWorkDone();
    state.done = true;
  }

  setInterval(() => {
    const panel = document.querySelector('[data-testid^="story."]');
    const story = panel?.dataset.testid.slice(6) || null;
    if (story === current) return;
    current = story;
    clear();
    if (story) setTimeout(() => { if (current === story) apply(story, panel).catch((x) => console.error('[glass-fixture]', x)); }, 600);
  }, interval);
}

// The glass element for a composite quad. The quad is the node box plus a
// one-pixel fringe, or plus a group's shadow/overflow pad: the glass element
// is the largest one the quad (nearly) contains.
function bestMatch(els, q) {
  // Among the elements the quad (nearly) contains, the one whose box is centred
  // like the quad (fringe and pad are about symmetric); larger wins a tie.
  let best = null, bestScore = Infinity;
  const qx = q.x + q.w / 2, qy = q.y + q.h / 2;
  for (const el of els) {
    const r = el.getBoundingClientRect();
    const area = r.width * r.height;
    if (area <= 0) continue;
    const ix = Math.max(0, Math.min(r.right, q.x + q.w) - Math.max(r.left, q.x));
    const iy = Math.max(0, Math.min(r.bottom, q.y + q.h) - Math.max(r.top, q.y));
    if (ix * iy < 0.9 * area) continue;
    const score = Math.hypot(r.left + r.width / 2 - qx, r.top + r.height / 2 - qy) - 1e-6 * area;
    if (score < bestScore) { bestScore = score; best = el; }
  }
  return best;
}
