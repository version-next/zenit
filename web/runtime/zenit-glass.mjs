// zenit glass executor: replays a glass pass trace on WebGPU.
//
// The trace (src/gpu/metal/glass_trace.zig today; the wasm webgpu recorder in
// P2) lists generic GPU work only — textures, render passes, pipelines named
// by shader entry, samplers, fragment bytes/buffers, draws and copies. This
// executor knows nothing about glass optics: every coefficient arrives as
// uniform bytes computed by zenit's own Zig code, and every shader is the
// WGSL generated from the shared HLSL (scripts/compile_webgpu_ui_shaders.py →
// web/runtime/glass/). See docs/WEB_GLASS_DESIGN.md §5.
//
// Slot convention (zenit HLSL registers): fragment bytes slot k = b<k> space0
// = @group(0) @binding(k); fragment buffer slot k = t<k> space0 = group 0
// binding k; fragment texture slot k = t<k> space1 = group 1 binding k;
// sampler slot k = s<k> space2 = group 2 binding k.

const MTL_FORMAT = { 80: 'bgra8unorm', 70: 'rgba8unorm', 115: 'rgba16float', 10: 'r8unorm', 25: 'r16float', 125: 'rgba32float' };
const BPP = { bgra8unorm: 4, rgba8unorm: 4, rgba16float: 8, r8unorm: 1, r16float: 2, rgba32float: 16 };
const FORMAT = { bgra8_unorm: 'bgra8unorm', rgba8_unorm: 'rgba8unorm', rgba16_float: 'rgba16float', r8_unorm: 'r8unorm' };
const FILTER = { linear: 'linear', nearest: 'nearest' };
const ADDRESS = { clamp_to_edge: 'clamp-to-edge', repeat: 'repeat', mirror_repeat: 'mirror-repeat', clamp_to_border: 'clamp-to-edge' };
const BLEND = { zero: 'zero', one: 'one', src_color: 'src', one_minus_src_color: 'one-minus-src', src_alpha: 'src-alpha', one_minus_src_alpha: 'one-minus-src-alpha', dst_color: 'dst', one_minus_dst_color: 'one-minus-dst', dst_alpha: 'dst-alpha', one_minus_dst_alpha: 'one-minus-dst-alpha', src_alpha_saturated: 'src-alpha-saturated' };
const BLEND_OP = { add: 'add', subtract: 'subtract', reverse_subtract: 'reverse-subtract', min: 'min', max: 'max' };

export class GlassShaders {
  /** @param {GPUDevice} device @param {string} base URL of web/runtime/glass/ */
  static async load(device, base) {
    const manifest = await (await fetch(new URL('manifest.json', base))).json();
    const self = new GlassShaders();
    self.device = device;
    self.entries = new Map();
    for (const e of manifest) {
      const code = await (await fetch(new URL(e.wgsl, base))).text();
      self.entries.set(e.name, { ...e, module: device.createShaderModule({ code, label: e.name }) });
    }
    self.pipelines = new Map();
    self.layouts = new Map(); // bind group layouts by entries (shared across pipelines)
    // Reused across replays like native's offscreen pool: textures by size and
    // format, and one uniform ring (256-byte aligned slices). Slices are staged
    // in a CPU mirror and written in one call per submit (commit).
    self.pool = new Map();
    // Bind groups by the identity of what they bind; views by texture.
    self.groups = new Map();
    self.ringBuffer(4 << 20);
    self.storage = null; // the replay's storage buffers, one pooled buffer
    self.views = new WeakMap();
    self.ids = new WeakMap();
    self.nextId = 1;
    return self;
  }

  ringBuffer(size) {
    this.ring?.destroy();
    this.ring = this.device.createBuffer({ label: 'glass-uniform-ring', size, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    this.mirror = new Uint8Array(size);
    this.ringAt = 0; this.dirtyLo = Infinity; this.dirtyHi = 0;
    this.groups.clear();
  }

  /** Room for `bytes` of uniform slices without wrapping inside one replay. */
  reserve(bytes) {
    if (bytes > this.ring.size) this.ringBuffer(Math.ceil(bytes * 1.5 / 65536) * 65536);
    else if (this.ringAt + bytes > this.ring.size) { this.commit(); this.ringAt = 0; }
  }

  /** Write the staged uniform slices (before submitting what reads them). */
  commit() {
    if (this.dirtyHi <= this.dirtyLo) return;
    this.device.queue.writeBuffer(this.ring, this.dirtyLo, this.mirror, this.dirtyLo, this.dirtyHi - this.dirtyLo);
    this.dirtyLo = Infinity; this.dirtyHi = 0;
  }

  id(o) { let i = this.ids.get(o); if (!i) { i = this.nextId++; this.ids.set(o, i); } return i; }

  view(t) { let v = this.views.get(t); if (!v) { v = t.createView(); this.views.set(t, v); } return v; }

  acquire(w, h, format, label) {
    const k = `${w}x${h}:${format}`;
    const free = this.pool.get(k);
    if (free?.length) return free.pop();
    return this.device.createTexture({ label, size: [w, h], format,
      usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC });
  }

  /** Return a texture from acquire() (or a replay's textures) for reuse. */
  release(t) {
    const k = `${t.width}x${t.height}:${t.format}`;
    if (!this.pool.has(k)) this.pool.set(k, []);
    const free = this.pool.get(k);
    if (free.length < 8) free.push(t); else t.destroy();
  }

  /** Stage a ring slice holding `data` (Uint8Array), zero-padded to `size`; returns its offset. */
  uniform(data, size) {
    if (this.ringAt + Math.max(size, data.byteLength) > this.ring.size) throw new Error('glass: uniform ring overrun (reserve)');
    const off = this.ringAt, n = Math.min(data.byteLength, size);
    this.mirror.set(n === data.byteLength ? data : data.subarray(0, n), off);
    if (n < size) this.mirror.fill(0, off + n, off + size);
    this.ringAt = Math.ceil((off + size) / 256) * 256;
    if (off < this.dirtyLo) this.dirtyLo = off;
    if (off + size > this.dirtyHi) this.dirtyHi = off + size;
    return off;
  }

  /** The trace's storage buffers packed into one pooled buffer (256-aligned). */
  storageBuffers(trace, blob) {
    if (!trace.buffers.length) return [];
    let size = 0;
    const at = trace.buffers.map((b) => { const o = size; size = Math.ceil((o + Math.max(16, b.len)) / 256) * 256; return o; });
    if (!this.storage || this.storage.size < size) {
      this.storage?.destroy();
      this.storage = this.device.createBuffer({ label: 'glass-storage', size: Math.max(size, 65536), usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST });
    }
    const src = new Uint8Array(blob);
    const data = new Uint8Array(size);
    trace.buffers.forEach((b, i) => data.set(src.subarray(b.off, b.off + b.len), at[i]));
    this.device.queue.writeBuffer(this.storage, 0, data);
    return trace.buffers.map((b, i) => ({ buffer: this.storage, base: at[i], len: b.len }));
  }

  layout(entries) {
    const key = JSON.stringify(entries);
    let l = this.layouts.get(key);
    if (!l) { l = { gpu: this.device.createBindGroupLayout({ entries }), id: this.layouts.size + 1 }; this.layouts.set(key, l); }
    return l;
  }

  entry(name) {
    const e = this.entries.get(name);
    if (!e) throw new Error(`glass: no WGSL for shader entry ${name}`);
    return e;
  }

  /** Pipeline for a trace pipeline record (vertex/fragment entry, format, blend). */
  pipeline(p) {
    const key = JSON.stringify(p);
    let pl = this.pipelines.get(key);
    if (pl) return pl;
    const vs = this.entry(p.vertex), fs = this.entry(p.fragment);
    const target = { format: FORMAT[p.format] };
    if (!target.format) throw new Error(`glass: pipeline format ${p.format}`);
    if (p.blend) target.blend = {
      color: { srcFactor: BLEND[p.blend.src_rgb], dstFactor: BLEND[p.blend.dst_rgb], operation: BLEND_OP[p.blend.op_rgb] },
      alpha: { srcFactor: BLEND[p.blend.src_a], dstFactor: BLEND[p.blend.dst_a], operation: BLEND_OP[p.blend.op_a] },
    };
    // Explicit layouts (zenit's slot convention: group 0 bytes/buffers, 1 textures,
    // 2 samplers), uniforms with dynamic offsets into the ring: bind groups are
    // then a function of the bound objects and are cached across draws and replays.
    const groups = [[], [], []];
    for (const b of fs.bindings.concat(vs.bindings)) {
      const g = groups[b.group];
      if (!g || g.some((x) => x.binding === b.binding)) continue;
      const kind = b.kind_name;
      if (kind !== 'uniform' && kind !== 'storage' && kind !== 'texture' && kind !== 'sampler') continue;
      g.push({ binding: b.binding, kind, size: kind === 'uniform' ? Math.max(16, Math.ceil(b.min_size / 16) * 16) : 0 });
    }
    for (const g of groups) g.sort((x, y) => x.binding - y.binding);
    const vis = GPUShaderStage.FRAGMENT | GPUShaderStage.VERTEX;
    const layouts = groups.map((g) => this.layout(g.map((b) => ({ binding: b.binding, visibility: vis,
      ...(b.kind === 'uniform' ? { buffer: { type: 'uniform', hasDynamicOffset: true, minBindingSize: b.size } }
        : b.kind === 'storage' ? { buffer: { type: 'read-only-storage' } }
        : b.kind === 'texture' ? { texture: { sampleType: 'float' } } : { sampler: { type: 'filtering' } }) }))));
    pl = {
      gpu: this.device.createRenderPipeline({
        label: `${p.fragment}/${p.format}`, layout: this.device.createPipelineLayout({ bindGroupLayouts: layouts.map((l) => l.gpu) }),
        vertex: { module: vs.module, entryPoint: p.vertex },
        fragment: { module: fs.module, entryPoint: p.fragment, targets: [target] },
        primitive: { topology: 'triangle-list' },
      }),
      groups, layouts,
      uniformBytes: groups[0].reduce((n, b) => n + (b.kind === 'uniform' ? Math.ceil(b.size / 256) * 256 : 0), 0),
    };
    this.pipelines.set(key, pl);
    return pl;
  }
}

/**
 * Replays one trace. `snapshot(i)` resolves to the ArrayBuffer of native
 * snapshot i (used for seed copies, and for comparison when `compare` is on).
 */
// hooks.glass(e) runs before each glass's work, hooks.composite(c) after its
// result is copied (the host paints the backdrop up to the glass, and draws the
// result into the frame for later glass); both after the stream so far is submitted.
// skipSpans / cached / spans (zenit-glass-memo.mjs): glass ordinals whose span is not replayed;
// their cached composites stand in for it (hooks still run, in order).
export async function replayTrace(shaders, trace, blob, snapshot, { compare = false, frame = null, hooks = null, prof = null, skipSpans = null, cached = null, spans = null } = {}) {
  const device = shaders.device;
  const textures = new Map();
  const tex = (id) => {
    let t = textures.get(id);
    if (t) return t;
    const d = trace.textures[id];
    // The frame texture (wasm stream): the host's backdrop, owned by the caller.
    if (d.frame && frame) { t = { desc: d, format: frame.format, gpu: frame, frame: true }; textures.set(id, t); return t; }
    const format = d.format || MTL_FORMAT[d.mtl_format];
    if (!format) throw new Error(`glass: texture ${id} format ${d.mtl_format}`);
    t = { desc: d, format, gpu: shaders.acquire(d.w, d.h, format, `t${id}`) };
    textures.set(id, t);
    return t;
  };
  const samplers = trace.samplers.map((s) => {
    const d = { minFilter: FILTER[s.min], magFilter: FILTER[s.mag], mipmapFilter: FILTER[s.mip], addressModeU: ADDRESS[s.u], addressModeV: ADDRESS[s.v] };
    const k = JSON.stringify(d);
    shaders.samplers ||= new Map();
    let x = shaders.samplers.get(k);
    if (!x) { x = device.createSampler(d); shaders.samplers.set(k, x); }
    return x;
  });
  const buffers = shaders.storageBuffers(trace, blob);
  const blobBytes = new Uint8Array(blob);
  // Uniform room for the whole replay: it may be one submit.
  { let n = 0; for (const e of trace.events) if (e.op === 'bytes') n += Math.ceil(Math.max(e.len, 16) / 256) * 256 + 2048; shaders.reserve(n); }
  const snapAfter = new Map(trace.snapshots.map((s, i) => [s.after, { ...s, index: i }]));

  // Passes without an `end` in the trace kept drawing the frame natively
  // (the restored main pass): they are not part of the glass work.
  const ended = new Set();
  { let open = null; for (const e of trace.events) { if (e.op === 'pass') open = e.id; else if (e.op === 'end' && open != null) { ended.add(open); open = null; } } }

  // Pass folding (same pixels, fewer render passes): a pass that draws nothing and whose
  // target is next used by a pass that loads it is folded into that pass (its clear
  // becomes the next pass's loadOp). Each render pass carries a fixed cost on the GPU.
  const fold = foldEmptyPasses(trace.events, ended, compare ? snapAfter : null);
  shaders.folded = fold.dropped.size;

  const results = [];
  // Each glass result as drawn into the frame: pool textures are reused by the
  // next glass, so the composite's texture is copied at its point in the stream.
  const composites = [];
  let enc = device.createCommandEncoder();
  let pass = null, skip = false, pl = null, owner = null;
  const scratch = [];
  let bytes = [], texs = [], smps = [], bufs = [], bound = [null, null, null];
  // A glass inside an offscreen layer announces itself (and composites) while the
  // layer's pass is open: encoder-level work then suspends the pass, and the next
  // pass-level op resumes it (load) with its state.
  let suspended = null, vp = null, sc = null;
  const suspend = () => { if (pass && !suspended) { pass.end(); suspended = pass.target; pass = null; } };
  const resume = () => {
    if (!suspended) return;
    const t = suspended; suspended = null;
    pass = enc.beginRenderPass({ colorAttachments: [{ view: shaders.view(t.gpu), loadOp: 'load', storeOp: 'store' }] });
    pass.target = t;
    bound = [null, null, null];
    if (pl) pass.setPipeline(pl.gpu);
    if (vp) pass.setViewport(vp.x, vp.y, vp.w, vp.h, 0, 1);
    if (sc) pass.setScissorRect(sc.x, sc.y, sc.w, sc.h);
  };
  const flush = async () => { suspend(); shaders.commit(); device.queue.submit([enc.finish()]); enc = device.createCommandEncoder(); };
  const readback = async (t) => {
    const bpp = BPP[t.format], row = Math.ceil(t.desc.w * bpp / 256) * 256;
    const buf = device.createBuffer({ size: row * t.desc.h, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    enc.copyTextureToBuffer({ texture: t.gpu }, { buffer: buf, bytesPerRow: row }, [t.desc.w, t.desc.h]);
    await flush();
    await buf.mapAsync(GPUMapMode.READ);
    const src = new Uint8Array(buf.getMappedRange()), out = new Uint8Array(t.desc.w * t.desc.h * bpp);
    for (let y = 0; y < t.desc.h; y++) out.set(src.subarray(y * row, y * row + t.desc.w * bpp), y * t.desc.w * bpp);
    buf.unmap(); buf.destroy();
    return out;
  };
  const check = async (eventIndex, t) => {
    const s = snapAfter.get(eventIndex);
    if (!s || !compare) return;
    const mine = await readback(t);
    const theirs = new Uint8Array(await snapshot(s.index));
    results.push({ event: eventIndex, snapshot: s.index, tex: s.tex, format: t.format, w: t.desc.w, h: t.desc.h, ...diff(t.format, mine, theirs, t.desc.w) });
  };

  let ordinal = -1;
  // Debug (shaders.debugUninit): reads of textures this replay never wrote.
  const written = new Set(), uninit = shaders.debugUninit ? [] : null;
  const noteRead = (t, what, i) => { if (uninit && t != null && !written.has(t) && !trace.textures[t]?.frame) uninit.push(`${what} t${t} @${i} ord${ordinal}`); };
  for (let i = 0; i < trace.events.length; i++) {
    const e = trace.events[i];
    if (uninit) {
      if (e.op === 'tex' && !skip) noteRead(e.t, 'tex', i);
      else if (e.op === 'copy') { noteRead(e.src, 'copy-src', i); written.add(e.dst); }
      else if (e.op === 'composite') noteRead(e.t, 'composite', i);
      else if (e.op === 'pass') { if (e.load !== 'clear' && ended.has(e.id) && !fold.clearOf.has(i)) noteRead(e.target, 'load', i); written.add(e.target); }
    }
    switch (e.op) {
      case 'glass':
        owner = e.owner;
        ordinal++;
        if (hooks?.glass) { suspend(); if (hooks.split) await flush(); hooks.glass(e, enc); }
        if (skipSpans?.has(ordinal)) {
          for (const c of cached.get(ordinal) || []) {
            composites.push({ ...c, owner, ordinal, cached: true });
            if (hooks?.composite) hooks.composite(composites[composites.length - 1], enc);
          }
          i = spans[ordinal].i1 - 1;
          // Resume where the next glass is announced: in no pass, or (`inFrame`) inside one
          // the host draws, which may be the pass this glass was announced in.
          pass = null; suspended = null; skip = !!spans[ordinal].inFrame;
        }
        break;
      case 'warn': break;
      case 'composite': {
        suspend();
        const src = tex(e.t);
        const copy = shaders.acquire(src.desc.w, src.desc.h, src.format, `composite${composites.length}`);
        enc.copyTextureToTexture({ texture: src.gpu }, { texture: copy }, [src.desc.w, src.desc.h]);
        composites.push({ ...e, owner, ordinal, texture: copy });
        if (hooks?.composite) { if (hooks.split) await flush(); hooks.composite(composites[composites.length - 1], enc); }
        break;
      }
      case 'copy': {
        suspend();
        const dst = tex(e.dst);
        if (e.seed) {
          // The source is the frame (main render target): load what native copied.
          const s = snapAfter.get(i);
          if (!s) throw new Error(`glass: seed copy ${i} has no snapshot`);
          const data = await snapshot(s.index);
          // Queue writes run at once, encoded passes at submit: submit what reads
          // the pooled texture before overwriting it.
          await flush();
          device.queue.writeTexture({ texture: dst.gpu }, data, { bytesPerRow: dst.desc.w * BPP[dst.format] }, [dst.desc.w, dst.desc.h]);
        } else {
          if (e.clear) clearTexture(enc, dst);
          const src = tex(e.src);
          if (src === dst) {
            // Metal copies within one texture (gutter edge extension); WebGPU does not:
            // through a scratch texture.
            const tmp = shaders.acquire(e.w, e.h, dst.format, 'copy-scratch');
            enc.copyTextureToTexture({ texture: src.gpu, origin: [e.sx, e.sy] }, { texture: tmp }, [e.w, e.h]);
            enc.copyTextureToTexture({ texture: tmp }, { texture: dst.gpu, origin: [e.dx, e.dy] }, [e.w, e.h]);
            scratch.push(tmp);
          } else enc.copyTextureToTexture({ texture: src.gpu, origin: [e.sx, e.sy] }, { texture: dst.gpu, origin: [e.dx, e.dy] }, [e.w, e.h]);
          await check(i, dst);
        }
        break;
      }
      case 'pass': {
        // Unended passes kept drawing the native frame; frame-target passes are the
        // host's own drawing (it paints the backdrop and places composites itself).
        skip = !ended.has(e.id) || !!tex(e.target).frame || fold.dropped.has(i);
        if (skip) break;
        suspended = null; vp = null; sc = null;
        const t = tex(e.target);
        const load = fold.clearOf.get(i) || (e.load === 'clear' ? e.clear : null);
        pass = enc.beginRenderPass({ timestampWrites: prof?.tw('glass'), colorAttachments: [{ view: shaders.view(t.gpu), loadOp: load ? 'clear' : 'load', storeOp: 'store',
          clearValue: load ? { r: load[0], g: load[1], b: load[2], a: load[3] } : undefined }] });
        pass.target = t;
        pl = null; bytes = []; texs = []; smps = []; bufs = []; bound = [null, null, null];
        break;
      }
      case 'end':
        if (skip) { skip = false; break; }
        if (suspended) { const t = suspended; suspended = null; await check(i, t); break; }
        // Every `end` closes the pass its `pass` opened: run, skipped (host) or suspended.
        if (!pass) throw new Error(`glass: end at event ${i} (glass ${ordinal}) closes no pass`);
        pass.end();
        { const t = pass.target; pass = null; await check(i, t); }
        break;
      default:
        if (skip) break;
        if (e.op === 'viewport') vp = e; else if (e.op === 'scissor') sc = e;
        if (e.op === 'pipeline' || e.op === 'viewport' || e.op === 'scissor' || e.op === 'draw') {
          if (e.op === 'draw' && !pl) continue;
          resume();
        }
        if (e.op === 'pipeline') {
          // Work outside the glass set (e.g. an offscreen layer's image composite) has no
          // WGSL here: its draws are skipped; the glass result is placed by `composite`.
          try { pl = shaders.pipeline(trace.pipelines[e.p]); pass.setPipeline(pl.gpu); }
          catch (x) { pl = null; shaders.warned ||= new Set(); if (!shaders.warned.has(x.message)) { shaders.warned.add(x.message); console.warn('[zenit]', x.message); } }
        }
        else if (e.op === 'viewport') pass.setViewport(e.x, e.y, e.w, e.h, 0, 1);
        else if (e.op === 'scissor') pass.setScissorRect(e.x, e.y, e.w, e.h);
        else if (e.op === 'bytes') bytes[e.slot] = blobBytes.subarray(e.off, e.off + e.len);
        else if (e.op === 'tex') texs[e.slot] = e.t;
        else if (e.op === 'sampler') smps[e.slot] = e.s;
        else if (e.op === 'buffer') bufs[e.slot] = { b: e.b, offset: e.offset };
        else if (e.op === 'draw') {
          if (!pl || shaders.debugNoDraw) continue;
          bindGroups(device, pass, pl, bytes, texs, smps, bufs, tex, samplers, buffers, shaders, bound);
          pass.draw(e.vc, e.ic, e.fv, e.fi);
        } else throw new Error(`glass: unknown trace op ${e.op}`);
    }
  }
  await flush();
  if (uninit?.length) console.warn('[zenit glass] uninitialized reads:', uninit.slice(0, 12).join(' | '));
  for (const t of scratch) shaders.release(t);
  return { results, textures, composites };
}

/**
 * Empty passes to drop (event index of their `pass`), and the clear colour folded into
 * the pass that next uses the target (event index -> rgba). See replayTrace.
 */
function foldEmptyPasses(events, ended, snapAfter) {
  const dropped = new Set(), clearOf = new Map();
  const passes = []; // { i, id, target, load, clear, draws, end }
  let cur = null;
  for (let i = 0; i < events.length; i++) {
    const e = events[i];
    if (e.op === 'pass') { cur = { i, id: e.id, target: e.target, load: e.load, clear: e.clear, draws: 0, end: -1 }; passes.push(cur); }
    else if (e.op === 'end' && cur) { cur.end = i; cur = null; }
    else if (e.op === 'draw' && cur) cur.draws++;
  }
  const touches = (e, t) => (e.op === 'copy' && (e.src === t || e.dst === t)) || (e.op === 'tex' && e.t === t) || (e.op === 'composite' && e.t === t) || (e.op === 'pass' && e.target === t);
  for (const p of passes) {
    if (p.draws || p.end < 0 || !ended.has(p.id) || snapAfter?.has(p.end)) continue;
    for (let j = p.end + 1; j < events.length; j++) {
      const e = events[j];
      if (!touches(e, p.target)) continue;
      if (e.op === 'pass' && e.target === p.target && e.load === 'load' && ended.has(e.id) && !clearOf.has(j)) {
        dropped.add(p.i);
        const prior = clearOf.get(p.i);
        if (p.load === 'clear') clearOf.set(j, p.clear);
        else if (prior) clearOf.set(j, prior);
      }
      break;
    }
  }
  return { dropped, clearOf };
}

function bindGroups(device, pass, pl, bytes, texs, smps, bufs, tex, samplers, buffers, shaders, bound) {
  for (let g = 0; g < 3; g++) {
    const bs = pl.groups[g];
    if (!bs.length) continue;
    const layout = pl.layouts[g];
    let key = `${layout.id}`, dyn = null;
    for (const b of bs) {
      if (b.kind === 'uniform') {
        const data = bytes[b.binding];
        if (!data) throw new Error(`glass: no fragment bytes for slot ${b.binding}`);
        (dyn ||= []).push(shaders.uniform(data, b.size));
        key += `|u${shaders.id(shaders.ring)}`;
      } else if (b.kind === 'storage') {
        const r = bufs[b.binding];
        if (!r) throw new Error(`glass: no fragment buffer for slot ${b.binding}`);
        key += `|s${shaders.id(buffers[r.b].buffer)}@${buffers[r.b].base + r.offset}+${buffers[r.b].len - r.offset}`;
      } else if (b.kind === 'texture') {
        const id = texs[b.binding];
        if (id == null) throw new Error(`glass: no texture for slot ${b.binding}`);
        key += `|t${shaders.id(tex(id).gpu)}`;
      } else {
        const id = smps[b.binding];
        if (id == null) throw new Error(`glass: no sampler for slot ${b.binding}`);
        key += `|p${shaders.id(samplers[id])}`;
      }
    }
    let bg = shaders.groups.get(key);
    if (!bg) {
      const entries = bs.map((b) => {
        if (b.kind === 'uniform') return { binding: b.binding, resource: { buffer: shaders.ring, offset: 0, size: b.size } };
        if (b.kind === 'storage') { const r = bufs[b.binding], s = buffers[r.b]; return { binding: b.binding, resource: { buffer: s.buffer, offset: s.base + r.offset, size: Math.max(16, Math.ceil((s.len - r.offset) / 16) * 16) } }; }
        if (b.kind === 'texture') return { binding: b.binding, resource: shaders.view(tex(texs[b.binding]).gpu) };
        return { binding: b.binding, resource: samplers[smps[b.binding]] };
      });
      // Textures come and go (pool overflow, resizes): bound the cache.
      if (shaders.groups.size > 4096) shaders.groups.clear();
      bg = device.createBindGroup({ layout: layout.gpu, entries });
      shaders.groups.set(key, bg);
    }
    if (dyn) pass.setBindGroup(g, bg, dyn);
    else if (bound[g] !== bg) { pass.setBindGroup(g, bg); bound[g] = bg; }
  }
}

function clearTexture(enc, t) {
  enc.beginRenderPass({ colorAttachments: [{ view: t.gpu.createView(), loadOp: 'clear', storeOp: 'store', clearValue: { r: 0, g: 0, b: 0, a: 0 } }] }).end();
}

function half(h) {
  const s = h & 0x8000 ? -1 : 1, e = (h >> 10) & 0x1f, m = h & 0x3ff;
  if (e === 0) return s * m * 2 ** -24;
  if (e === 31) return m ? NaN : s * Infinity;
  return s * (1 + m / 1024) * 2 ** (e - 15);
}

/** Per-channel difference in 1/255 units of the encoded value. */
export function diff(format, a, b, w = 0) {
  let max = 0, sum = 0, over1 = 0, n = 0;
  const where = [];
  if (format === 'rgba16float') {
    const x = new Uint16Array(a.buffer, a.byteOffset, a.byteLength / 2), y = new Uint16Array(b.buffer, b.byteOffset, b.byteLength / 2);
    for (let i = 0; i < x.length; i++) {
      const d = Math.abs(half(x[i]) - half(y[i])) * 255;
      if (d > max) max = d; sum += d; if (d > 1) over1++; n++;
    }
  } else {
    for (let i = 0; i < a.length; i++) {
      const d = Math.abs(a[i] - b[i]);
      if (d > max) max = d; sum += d; n++;
      if (d > 1) { over1++; if (where.length < 8) where.push([(i >> 2) % w, Math.floor((i >> 2) / w), i & 3, a[i], b[i]]); }
    }
  }
  return { max: +max.toFixed(3), mean: +(sum / n).toFixed(4), over1, where };
}
