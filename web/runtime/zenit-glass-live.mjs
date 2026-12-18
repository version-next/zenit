// Live web glass (docs/WEB_GLASS_DESIGN.md §5, P2): wasm runs zenit's glass
// pipeline on the record GPU backend (src/ui/web/glass.zig) and hands over the
// stream when it changes; this replays it (zenit-glass.mjs) against the frame
// texture and draws each composite into its element's glass layer
// (zenit-glass-layer.mjs).
//
// The frame texture is the backdrop, built as native builds its render target:
// before glass k, the frame's items up to it (a canvas-island stream with
// Op.mark per glass, drawn by the island renderer); after glass k, its result.
//
// perf (ms, per update): parse = wasm->JS copy + JSON, backdrop = island encode
// + upload, replay = stream encode incl. backdrop segments, draw = glass layers.
import { GlassShaders, replayTrace } from './zenit-glass.mjs';
import { GlassLayers } from './zenit-glass-layer.mjs';
import { GpuIsland } from './zenit-gpu.mjs';
import { decodeGlassStream } from './zenit-glass-stream.mjs';
import { glassSpans } from './zenit-glass-memo.mjs';


// GPU time per category from pass timestamps (timestamp-query), summed per update.
class GpuProf {
  constructor(device, n = 2048) {
    this.device = device; this.n = n;
    this.qs = device.createQuerySet({ type: 'timestamp', count: n });
    this.resolve = device.createBuffer({ size: n * 8, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC });
    this.busy = false;
  }
  begin() { this.i = 0; this.cats = []; }
  tw(cat) {
    if (this.i + 2 > this.n) return undefined;
    const t = { querySet: this.qs, beginningOfPassWriteIndex: this.i, endOfPassWriteIndex: this.i + 1 };
    this.cats.push(cat); this.i += 2;
    return t;
  }
  /** Resolves to { category: ms } for the passes since begin(). */
  end() {
    if (!this.i || this.busy) return Promise.resolve(null);
    const n = this.i, cats = this.cats;
    const read = this.device.createBuffer({ size: n * 8, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const enc = this.device.createCommandEncoder();
    enc.resolveQuerySet(this.qs, 0, n, this.resolve, 0);
    enc.copyBufferToBuffer(this.resolve, 0, read, 0, n * 8);
    this.device.queue.submit([enc.finish()]);
    this.busy = true;
    return read.mapAsync(GPUMapMode.READ).then(() => {
      const t = new BigUint64Array(read.getMappedRange());
      const out = {};
      cats.forEach((c, k) => { const d = Number(t[2 * k + 1] - t[2 * k]) / 1e6; if (d >= 0 && d < 1000) out[c] = (out[c] || 0) + d; });
      read.unmap(); read.destroy();
      this.busy = false;
      return out;
    });
  }
}

// Axis-aligned composites, placed by their window rect (`world`: offscreen layers
// included). Rotated / skewed glass is not placed yet (CSS tier).
const placeable = (c) => { const t = c.transform; return t[1] === 0 && t[2] === 0 && !c.rotate && c.world && c.world[2] > 0 && c.world[3] > 0; };

// Premultiplied "over" of a texture region into the frame (segments, composites).
const OVER = /* wgsl */ `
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
  var c = textureSampleLevel(tex, smp, mix(u.uv.xy, u.uv.zw, v.t), 0.0) * u.tint;
  if (max(max(u.radii.x, u.radii.y), max(u.radii.z, u.radii.w)) > 0.0) {
    let d = sdRound((v.t - 0.5) * u.size, u.size * 0.5, u.radii) * u.dpr;
    c *= clamp(0.5 - d, 0.0, 1.0);
  }
  return c;
}`;

function unionRect(a, b) { return a ? [Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.max(a[2], b[2]), Math.max(a[3], b[3])] : b.slice(); }

// sRGB byte -> linear.
const LIN = new Float64Array(256).map((_, v) => { v /= 255; return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; });

export class GlassLive {
  static async create(device, base) {
    const g = new GlassLive();
    g.device = device;
    g.shaders = await GlassShaders.load(device, new URL('./glass/', base));
    g.layers = new GlassLayers(device);
    g.prof = device.features.has('timestamp-query') ? new GpuProf(device) : null;
    g.layers.prof = g.prof;
    g.backdrop = new GpuIsland(null, device, { format: 'bgra8unorm' });
    const module = device.createShaderModule({ code: OVER });
    const over = { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' };
    g.over = device.createRenderPipeline({ layout: 'auto', vertex: { module, entryPoint: 'vs' },
      fragment: { module, entryPoint: 'fs', targets: [{ format: 'bgra8unorm', blend: { color: over, alpha: over } }] } });
    g.overUniforms = device.createBuffer({ size: 1024 * 256, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    g.sampler = device.createSampler({ minFilter: 'linear', magFilter: 'linear' });
    g.frame = null;
    g.segment = null;
    g.busy = false;
    // Ablation switches for the perf gate (e2e/glass-perf.mjs GLASS_DEBUG). `?glassmemo=0`
    // turns per-glass reuse off (full replay every update), for A/B checks.
    g.debug = {};
    if (new URLSearchParams(globalThis.location?.search || '').get('glassmemo') === '0') g.debug.noMemo = true;
    g.perf = { updates: 0, parseMs: 0, backdropMs: 0, replayMs: 0, drawMs: 0, bytes: 0, glass: 0, passes: 0, segments: 0 };
    return g;
  }

  textures(w, h) {
    if (!this.frame || this.frame.width !== w || this.frame.height !== h) {
      this.frame?.destroy();
      const usage = GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_SRC | GPUTextureUsage.COPY_DST;
      this.frame = this.device.createTexture({ label: 'glass-frame', size: [w, h], format: 'bgra8unorm', usage });
      this.frameView = this.frame.createView();
    }
  }

  /** Called after each zw_frame/apply: replays the stream if wasm says it changed. */
  update(ex, els, container, flags, memU8, memU32, memF32) {
    if (!(flags & 1)) return;
    if (!(flags & 2)) { this.layers.clear(); return; }
    // Async replay and benchmark history own snapshots. Copy the exact ranges
    // directly from the host's cached views before the next wasm frame.
    const t0 = performance.now();
    const streamAt = ex.zw_glass_words_ptr() >>> 2, namesAt = ex.zw_glass_strs_ptr() >>> 0;
    const blobAt = ex.zw_glass_blob_ptr() >>> 0, wordsAt = ex.zw_glass_backdrop_words_ptr() >>> 2;
    const strsAt = ex.zw_glass_backdrop_strs_ptr() >>> 0, ptsAt = ex.zw_glass_backdrop_pts_ptr() >>> 2;
    const stream = memU32.slice(streamAt, streamAt + ex.zw_glass_words_len());
    const names = memU8.slice(namesAt, namesAt + ex.zw_glass_strs_len());
    const blob = memU8.slice(blobAt, blobAt + ex.zw_glass_blob_len()).buffer;
    const words = memU32.slice(wordsAt, wordsAt + ex.zw_glass_backdrop_words_len());
    const floats = new Float32Array(words.buffer);
    const strs = memU8.slice(strsAt, strsAt + ex.zw_glass_backdrop_strs_len());
    const pts = memF32.slice(ptsAt, ptsAt + ex.zw_glass_backdrop_pts_len());
    this.prev = this.last;
    this.next = this.last = { stream, names, blob, words, floats, strs, pts, t0, els, container, ex };
    if (!this.busy) this.run();
  }

  /** Premultiplied over of `tex`'s `uv` region into the frame at device-pixel rect `r`. */
  overFrame(enc, tex, uv, r, tint = [1, 1, 1, 1], radii = [0, 0, 0, 0], dpr = 1) {
    const off = (this.slot++ % 1024) * 256; // one submit per update: slots must not repeat in it
    this.device.queue.writeBuffer(this.overUniforms, off, new Float32Array([...uv, ...tint, ...radii, r[2] / dpr, r[3] / dpr, dpr, 0]));
    const pass = enc.beginRenderPass({ timestampWrites: this.prof?.tw('backdrop'), colorAttachments: [{ view: this.frameView, loadOp: 'load', storeOp: 'store' }] });
    pass.setPipeline(this.over);
    pass.setBindGroup(0, this.device.createBindGroup({ layout: this.overLayout ||= this.over.getBindGroupLayout(0), entries: [
      { binding: 0, resource: { buffer: this.overUniforms, offset: off, size: 64 } }, { binding: 1, resource: this.shaders.view(tex) }, { binding: 2, resource: this.sampler }] }));
    // The viewport may extend past the frame: clip it, keeping the uv mapping.
    const W = this.frame.width, H = this.frame.height;
    const x0 = Math.max(0, r[0]), y0 = Math.max(0, r[1]), x1 = Math.min(W, r[0] + r[2]), y1 = Math.min(H, r[1] + r[3]);
    if (x1 <= x0 || y1 <= y0) { pass.end(); return; }
    const u = (x) => uv[0] + (uv[2] - uv[0]) * (x - r[0]) / r[2], v = (y) => uv[1] + (uv[3] - uv[1]) * (y - r[1]) / r[3];
    if (x0 !== r[0] || y0 !== r[1] || x1 !== r[0] + r[2] || y1 !== r[1] + r[3])
      this.device.queue.writeBuffer(this.overUniforms, off, new Float32Array([u(x0), v(y0), u(x1), v(y1)]));
    pass.setViewport(x0, y0, x1 - x0, y1 - y0, 0, 1);
    pass.draw(3);
    pass.end();
  }

  // Backdrop luminance (native AppRenderer.pollBackdropLuminance): each glass's
  // 64x64 staging read back asynchronously, averaged over the glass's own rect
  // and its group members' rects. Resolves to [node, linear, sRGB] rows.
  readLuminance(slots, textures) {
    if (!slots.length) return Promise.resolve(null);
    const enc = this.device.createCommandEncoder();
    const reads = [];
    for (const s of slots) {
      const t = textures.get(s.t);
      if (!t || !s.w || !s.h) continue;
      const row = Math.ceil(s.w * 4 / 256) * 256;
      const buf = this.device.createBuffer({ size: row * s.h, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
      enc.copyTextureToBuffer({ texture: t.gpu }, { buffer: buf, bytesPerRow: row }, [s.w, s.h]);
      reads.push({ s, buf, row });
    }
    this.device.queue.submit([enc.finish()]);
    return Promise.all(reads.map(async ({ s, buf, row }) => {
      await buf.mapAsync(GPUMapMode.READ);
      const px = new Uint8Array(buf.getMappedRange());
      const lin = LIN;
      const out = s.regions.map(([node, u0, v0, u1, v1]) => {
        const x0 = Math.floor(Math.min(Math.max(u0 * s.w, 0), s.w - 1)), y0 = Math.floor(Math.min(Math.max(v0 * s.h, 0), s.h - 1));
        const x1 = Math.max(x0 + 1, Math.ceil(Math.min(Math.max(u1 * s.w, 0), s.w))), y1 = Math.max(y0 + 1, Math.ceil(Math.min(Math.max(v1 * s.h, 0), s.h)));
        let sum = 0, sumS = 0, n = 0;
        for (let y = y0; y < y1; y++) for (let x = x0; x < x1; x++) {
          const i = y * row + x * 4; // BGRA
          sum += 0.2126 * lin[px[i + 2]] + 0.7152 * lin[px[i + 1]] + 0.0722 * lin[px[i]];
          sumS += (0.2126 * px[i + 2] + 0.7152 * px[i + 1] + 0.0722 * px[i]) / 255;
          n++;
        }
        return [node, sum / Math.max(n, 1), sumS / Math.max(n, 1)];
      });
      buf.unmap(); buf.destroy();
      return { slot: s, regions: out };
    }));
  }

  /**
   * Sustained cost of one update (perf gate): the last update's whole work
   * (backdrop, glass passes, layers, luminance readback) issued `n` times back
   * to back, then the GPU drained. ms per update = the slower of CPU and GPU;
   * cpuMs = the issuing alone.
   */
  async bench(n = 30) {
    if (!this.last || this.busy) return null;
    const dev = this.device;
    await dev.queue.onSubmittedWorkDone();
    const t0 = performance.now();
    let cpu = 0;
    // Full updates (a repeated stream would be reused whole).
    const memoWas = this.debug.noMemo;
    this.debug.noMemo = true;
    for (let i = 0; i < n; i++) {
      const c0 = performance.now();
      this.next = { ...this.last, t0: c0 };
      await this.run();
      cpu += performance.now() - c0;
    }
    this.debug.noMemo = memoWas;
    await dev.queue.onSubmittedWorkDone();
    return { n, msPerUpdate: +((performance.now() - t0) / n).toFixed(3), cpuMs: +(cpu / n).toFixed(3) };
  }

  /**
   * Animation-like sustained cost: the last two real updates (e.g. two frames of a drag)
   * replayed alternately `n` times with per-glass reuse on, so only the glass that differ
   * between them are recomputed. Same timing as bench().
   */
  async benchPair(n = 30) {
    if (!this.last || !this.prev || this.busy) return null;
    const dev = this.device;
    await dev.queue.onSubmittedWorkDone();
    const t0 = performance.now();
    let cpu = 0, reused = 0;
    for (let i = 0; i < n; i++) {
      const c0 = performance.now();
      const src = i % 2 ? this.last : this.prev;
      this.next = { ...src, t0: c0 };
      const keep = this.last;
      await this.run();
      this.last = keep;
      cpu += performance.now() - c0;
      reused += this.perf.reused || 0;
    }
    await dev.queue.onSubmittedWorkDone();
    return { n, msPerUpdate: +((performance.now() - t0) / n).toFixed(3), cpuMs: +(cpu / n).toFixed(3), reusedPerUpdate: +(reused / n).toFixed(1) };
  }

  /** No replay running, no luminance reading in flight (tests wait for this). */
  idle() { return !this.busy && !this.next && !this.lumPending; }

  publishLuminance(ex, regions) {
    if (!regions || !regions.length) return;
    const n = Math.min(regions.length, 288);
    const buffer = ex.memory.buffer;
    if (buffer !== this.lumBuffer) {
      this.lumBuffer = buffer;
      const at = ex.zw_glass_lum_buf() >>> 0;
      this.lumU32 = new Uint32Array(buffer, at, 288 * 3);
      this.lumF32 = new Float32Array(buffer, at, 288 * 3);
    }
    for (let i = 0; i < n; i++) {
      const r = regions[i];
      this.lumU32[i * 3] = r[0]; this.lumF32[i * 3 + 1] = r[1]; this.lumF32[i * 3 + 2] = r[2];
    }
    ex.zw_glass_lum_publish(n);
    this.onPublish?.();
  }

  async run() {
    this.busy = true;
    try {
      while (this.next) {
        const { stream, names, blob, words, floats, strs, pts, t0, els, container, ex } = this.next;
        this.next = null;
        const doc = decodeGlassStream(stream, names);
        const p = this.perf;
        p.updates++; p.bytes = stream.byteLength + names.byteLength + blob.byteLength + words.byteLength + strs.byteLength + pts.byteLength;
        const t1 = performance.now();
        p.parseMs = t1 - t0;
        this.prof?.begin();
        const fd = doc.stream.textures.find((t) => t.frame);
        if (!fd) { this.layers.clear(); continue; }
        this.textures(fd.w, fd.h);
        const dpr = doc.scale;
        this.slot = 0;

        // Backdrop: only where glass reads the frame — the union of the stream's
        // copies out of it (capture regions), in device pixels.
        let bx0 = Infinity, by0 = Infinity, bx1 = -Infinity, by1 = -Infinity;
        for (const e of doc.stream.events) if (e.op === 'copy' && e.src === fd.id) {
          bx0 = Math.min(bx0, e.sx); by0 = Math.min(by0, e.sy); bx1 = Math.max(bx1, e.sx + e.w); by1 = Math.max(by1, e.sy + e.h);
        }
        if (!(bx1 > bx0 && by1 > by0)) { bx0 = 0; by0 = 0; bx1 = 1; by1 = 1; }
        bx0 = Math.max(0, Math.floor(bx0)); by0 = Math.max(0, Math.floor(by0));
        bx1 = Math.min(fd.w, Math.ceil(bx1)); by1 = Math.min(fd.h, Math.ceil(by1));
        const box = [bx0, by0, bx1 - bx0, by1 - by0];
        p.backdropPx = box[2] * box[3];
        // Encode the island stream once (origin = the box); draw its segments as glass come.
        const bd = this.backdrop;
        bd.resize(box[2] / dpr, box[3] / dpr, dpr);
        if (!this.segment || this.segment.width !== bd.w || this.segment.height !== bd.h) {
          this.segment?.destroy();
          this.segment = this.device.createTexture({ label: 'glass-backdrop-segment', size: [bd.w, bd.h], format: 'bgra8unorm',
            usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING });
        }
        const prep = bd.encode(words, floats, strs, pts, box[0] / dpr, box[1] / dpr);
        bd.upload(prep);
        const bySeg = new Map();
        for (const d of prep.draws) { if (!bySeg.has(d.seg)) bySeg.set(d.seg, []); bySeg.get(d.seg).push(d); }
        p.segments = prep.segments;
        const t2 = performance.now();
        p.backdropMs = t2 - t1;
        let drawn = 0; // segments drawn into the frame
        // Glass k samples segments 0..k (Op.mark k precedes the k-th glass item).
        const rows = doc.glass, used = new Set();
        const markOf = (owner) => { for (let k = 0; k < rows.length; k++) if (!used.has(k) && rows[k][0] === owner) { used.add(k); return k; } return -1; };

        // Per-glass reuse (zenit-glass-memo.mjs): unchanged glass keep last update's result.
        const ended = new Set();
        { let o = null; for (const e of doc.stream.events) { if (e.op === 'pass') o = e.id; else if (e.op === 'end' && o != null) { ended.add(o); o = null; } } }
        const usedK = new Set();
        const rowsOf = (owner) => { for (let k = 0; k < rows.length; k++) if (!usedK.has(k) && rows[k][0] === owner) { usedK.add(k); return k; } return -1; };
        const texIdent = (t) => (typeof t === 'string' ? t : `i${this.shaders.id(t)}`);
        const globals = `${fd.w}x${fd.h}@${dpr}|${box}|${bd.atlas?.generation ?? 0}`;
        const spans = glassSpans(doc.stream, new Uint8Array(blob), fd.id, rowsOf, prep, box, dpr, ended, globals, texIdent, !this.debug.noMemo);
        const occ = new Map();
        for (const sp of spans) { const c = occ.get(sp.owner) || 0; occ.set(sp.owner, c + 1); sp.memoId = `${sp.owner}#${c}`; }
        const lumOwners = new Set((doc.lum || []).map((l) => l.regions[0]?.[0]));
        this.memo ||= new Map();
        const skipSpans = new Set(), cached = new Map();
        if (!this.debug.noMemo) for (const sp of spans) {
          const m = this.memo.get(sp.memoId);
          if (m && !m.lum) m.lum = this.lumByKey?.get(m.key) || null;
          if (sp.reusable && m && m.key === sp.key && (m.lum || !lumOwners.has(sp.owner)) && !this.debug.noReuse?.includes(sp.ordinal)) { skipSpans.add(sp.ordinal); cached.set(sp.ordinal, m.comps); }
        }
        p.reused = skipSpans.size;
        // Segment s only matters where glass k >= s read the frame: need[s] = the
        // union of those capture regions (device px), so each segment is laid
        // into the frame there only.
        const need = new Array(prep.segments + 1).fill(null);
        {
          // Reused glass read nothing this update.
          const cap = [];
          for (const sp of spans) if (sp.k >= 0 && !skipSpans.has(sp.ordinal)) for (const c of sp.caps) cap[sp.k] = unionRect(cap[sp.k], c);
          let acc = null;
          for (let s = prep.segments; s >= 0; s--) { if (cap[s]) acc = unionRect(acc, cap[s]); need[s] = acc; }
        }
        // Everything below encodes into the replay's command encoder: one submit.
        const segView = this.shaders.view(this.segment);
        const drawSegments = (upto, enc) => {
          if (this.debug.noBackdrop) return;
          for (; drawn <= upto && drawn < prep.segments; drawn++) {
            const ds = bySeg.get(drawn);
            if (!ds) continue;
            const n = need[drawn];
            if (!n) continue;
            const x0 = Math.max(n[0], box[0]), y0 = Math.max(n[1], box[1]), x1 = Math.min(n[2], box[0] + bd.w), y1 = Math.min(n[3], box[1] + bd.h);
            if (x1 <= x0 || y1 <= y0) continue;
            bd.drawPass(ds, segView, 'clear', enc, this.prof?.tw('backdrop'));
            this.overFrame(enc, this.segment, [(x0 - box[0]) / bd.w, (y0 - box[1]) / bd.h, (x1 - box[0]) / bd.w, (y1 - box[1]) / bd.h], [x0, y0, x1 - x0, y1 - y0]);
          }
        };
        let cleared = false;
        const clearFrame = (enc) => {
          if (cleared) return;
          cleared = true;
          enc.beginRenderPass({ colorAttachments: [{ view: this.frameView, loadOp: 'clear', storeOp: 'store', clearValue: { r: 0, g: 0, b: 0, a: 0 } }] }).end();
        };
        const hooks = { split: !!this.debug.split,
          glass: (e, enc) => {
            clearFrame(enc); const k = markOf(e.owner); if (k >= 0) drawSegments(k, enc);
            // Debug (debug.capture = k): the whole frame as glass k will read it.
            if (this.debug.capture === k) {
              const t = this.device.createTexture({ size: [fd.w, fd.h], format: 'bgra8unorm', usage: GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC });
              enc.copyTextureToTexture({ texture: this.frame }, { texture: t }, [fd.w, fd.h]);
              (this.captures ||= []).push({ owner: e.owner, k, rect: e.rect, x: 0, y: 0, w: fd.w, h: fd.h, t });
            }
          },
          composite: (c, enc) => {
            if (!placeable(c)) return;
            const r = c.world;
            this.overFrame(enc, c.texture, c.uv, [r[0] * dpr, r[1] * dpr, r[2] * dpr, r[3] * dpr], c.tint, c.radii, dpr);
          },
        };
        const { composites, textures } = await replayTrace(this.shaders, doc.stream, blob, null, { frame: this.frame, hooks, prof: this.prof, skipSpans, cached, spans });
        // Memo for the next update: reused entries carry over, fresh reusable spans replace.
        const nextMemo = new Map(), skippedOwners = new Set();
        for (const sp of spans) {
          if (skipSpans.has(sp.ordinal)) { nextMemo.set(sp.memoId, this.memo.get(sp.memoId)); skippedOwners.add(sp.owner); continue; }
          // An unchanged glass recomputed (its luminance reading had not arrived yet) keeps the
          // previous reading: readings arrive asynchronously, after the next update may start.
          const old = this.memo.get(sp.memoId);
          if (sp.reusable && !this.debug.noMemo) nextMemo.set(sp.memoId, { key: sp.key, owner: sp.owner, lum: old && old.key === sp.key ? old.lum : null, comps: composites.filter((c) => c.ordinal === sp.ordinal) });
        }
        const kept = new Set();
        for (const m of nextMemo.values()) for (const c of m.comps) kept.add(c.texture);
        for (const m of this.memo.values()) for (const c of m.comps) if (!kept.has(c.texture)) this.shaders.release(c.texture);
        this.memo = nextMemo;
        if (this.lumByKey) { const live = new Set([...nextMemo.values()].map((m) => m.key)); for (const k of this.lumByKey.keys()) if (!live.has(k)) this.lumByKey.delete(k); }
        // Luminance in slot order: reused glass publish their cached reading.
        const slots = doc.lum || [];
        const fresh = this.readLuminance(slots.filter((l) => !skippedOwners.has(l.regions[0]?.[0])), textures);
        for (const t of textures.values()) if (!t.frame) this.shaders.release(t.gpu);
        this.lumPending = (this.lumPending || 0) + 1;
        const memoNow = nextMemo;
        fresh.then((got) => {
          const bySlot = new Map((got || []).map((r) => [r.slot, r.regions]));
          const out = [];
          for (const l of slots) {
            const owner = l.regions[0]?.[0];
            let regions = bySlot.get(l);
            const m = [...memoNow.values()].find((x) => x.owner === owner);
            if (regions) {
              if (m && !m.lum) m.lum = regions;
              // By key too: the entry object may already have been replaced by a newer update.
              if (m) (this.lumByKey ||= new Map()).set(m.key, regions);
            }
            else if (m?.lum) regions = m.lum;
            if (regions) out.push(...regions);
          }
          this.publishLuminance(ex, out);
        }).finally(() => { this.lumPending--; });
        const t3 = performance.now();
        p.replayMs = t3 - t2;
        p.passes = doc.stream.events.reduce((n, e) => n + (e.op === 'pass'), 0);

        const hostOf = new Map(rows.map(([node, host]) => [node, host]));
        const cr = container.getBoundingClientRect();
        this.layers.begin();
        let n = 0;
        for (const c of this.debug.noLayers ? [] : composites) {
          if (!placeable(c)) continue;
          const el = els.get(hostOf.get(c.owner));
          // A pending replay can outlive its DOM projection during a surface swap.
          if (!el?.classList.contains('z-glass')) continue;
          this.layers.draw(el, { ...c, w: c.world[2], h: c.world[3] }, cr.left + c.world[0], cr.top + c.world[1]);
          n++;
        }
        this.layers.end();
        for (const c of composites) if (!kept.has(c.texture)) this.shaders.release(c.texture);
        p.drawMs = performance.now() - t3;
        p.glass = n;
        this.prof?.end().then((ms) => {
          if (!ms) return;
          p.gpu = ms;
          p.gpuSum ||= {};
          for (const k in ms) p.gpuSum[k] = (p.gpuSum[k] || 0) + ms[k];
          p.gpuSamples = (p.gpuSamples || 0) + 1;
        });
        // Submission to GPU completion for this update's work (an upper bound of GPU time).
        const tg = performance.now();
        this.device.queue.onSubmittedWorkDone().then(() => { p.gpuMs = performance.now() - tg; p.gpuTotalMs = (p.gpuTotalMs || 0) + p.gpuMs; });
        p.cpuTotalMs = (p.cpuTotalMs || 0) + (performance.now() - t0);
      }
    } catch (x) {
      console.error('[zenit] glass replay failed:', x);
    } finally {
      this.busy = false;
    }
  }
}
