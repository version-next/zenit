// zenit WebGPU canvas island renderer.
//
// Draws the command stream produced by src/ui/web/canvas_island.zig — zenit's
// own lowered display list (window space) for one node subtree — into a
// <canvas>. Two pipelines:
//   * SDF instances: rounded rect / ellipse fill, stroke, per-side border,
//     gaussian shadow, gradient, alpha-mask textures (text + icons, rasterized
//     into an atlas with Canvas2D) and RGBA images; rounded clip in-shader.
//   * Paths: stencil-then-cover (nonzero / evenodd) for fills; strokes are
//     expanded to triangles on the CPU and covered through the stencil too, so
//     translucent strokes never double-blend.
// 4x MSAA throughout. Coordinates are CSS px; the canvas backing store is
// css * devicePixelRatio.

const OP = { rect: 1, border4: 2, shadow: 3, gradient: 4, text: 5, icon: 6, image: 7, path_fill: 8, path_stroke: 9, push_clip: 10, pop_clip: 11, begin_opacity: 12, end_opacity: 13, arc: 14, mark: 15, multi_gradient: 16 };
import { contourLength, decodeUtf8 } from './zenit-memory.mjs';
const K = { fill: 0, stroke: 1, border4: 2, shadow: 3, gradient: 4, mask: 5, image: 6, ramp: 7 };
const FLOATS = 44; // per instance (11 x vec4)
const SAMPLES = 4;
import { familyStack } from './zenit-dom.mjs';
const FONT = '-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Segoe UI", system-ui, sans-serif';
const MONO = '"SF Mono", Menlo, Consolas, "Liberation Mono", monospace';

const SHADER = /* wgsl */ `
struct U { size: vec2f, dpr: f32, _p: f32 };
@group(0) @binding(0) var<uniform> u: U;
@group(0) @binding(1) var samp: sampler;
@group(0) @binding(2) var tex: texture_2d<f32>;

struct I {
  @location(0) rect: vec4f, @location(1) radii: vec4f, @location(2) color: vec4f, @location(3) color2: vec4f,
  @location(4) params: vec4f, @location(5) extra: vec4f, @location(6) clip: vec4f, @location(7) clipr: vec4f,
  @location(8) uv: vec4f, @location(9) geom: vec4f, @location(10) _r: vec4f,
};
struct V {
  @builtin(position) pos: vec4f, @location(0) p: vec2f,
  @location(1) @interpolate(flat) rect: vec4f, @location(2) @interpolate(flat) radii: vec4f,
  @location(3) @interpolate(flat) color: vec4f, @location(4) @interpolate(flat) color2: vec4f,
  @location(5) @interpolate(flat) params: vec4f, @location(6) @interpolate(flat) extra: vec4f,
  @location(7) @interpolate(flat) clip: vec4f, @location(8) @interpolate(flat) clipr: vec4f,
  @location(9) @interpolate(flat) uv: vec4f, @location(10) @interpolate(flat) geom: vec4f,
};

@vertex fn vs(@builtin(vertex_index) vi: u32, i: I) -> V {
  var corners = array<vec2f, 6>(vec2f(0,0), vec2f(1,0), vec2f(0,1), vec2f(0,1), vec2f(1,0), vec2f(1,1));
  let c = corners[vi];
  // geom = expanded draw bounds (shadow blur etc.)
  let p = i.geom.xy + c * i.geom.zw;
  var o: V;
  o.pos = vec4f(p.x / u.size.x * 2.0 - 1.0, 1.0 - p.y / u.size.y * 2.0, 0.0, 1.0);
  o.p = p; o.rect = i.rect; o.radii = i.radii; o.color = i.color; o.color2 = i.color2;
  o.params = i.params; o.extra = i.extra; o.clip = i.clip; o.clipr = i.clipr; o.uv = i.uv; o.geom = i.geom;
  return o;
}

fn sdRound(p: vec2f, half: vec2f, r4: vec4f) -> f32 {
  // r4 = TL, TR, BR, BL (y down)
  var r = select(r4.x, r4.y, p.x > 0.0);
  if (p.y > 0.0) { r = select(r4.w, r4.z, p.x > 0.0); }
  r = min(r, min(half.x, half.y));
  let q = abs(p) - half + vec2f(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, vec2f(0.0))) - r;
}
fn sdEllipse(p: vec2f, half: vec2f) -> f32 {
  let h = max(half, vec2f(0.0001));
  let k = length(p / h);
  return (k - 1.0) * min(h.x, h.y);
}
fn sdShape(p: vec2f, rect: vec4f, r4: vec4f, ellipse: bool) -> f32 {
  let half = rect.zw * 0.5;
  let q = p - (rect.xy + half);
  if (ellipse) { return sdEllipse(q, half); }
  return sdRound(q, half, r4);
}
fn aa(d: f32) -> f32 { return clamp(0.5 - d * u.dpr, 0.0, 1.0); }
fn erf(x: f32) -> f32 {
  let s = sign(x); let a = abs(x);
  let t = 1.0 / (1.0 + 0.3275911 * a);
  let y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-a * a);
  return s * y;
}

@fragment fn fs(v: V) -> @location(0) vec4f {
  let kind = u32(v.params.x + 0.5);
  let ellipse = v.params.z > 0.5;
  var col = v.color;
  var cov = 1.0;
  let d = sdShape(v.p, v.rect, v.radii, ellipse);
  switch kind {
    case 0u: { cov = aa(d); }
    case 1u: { cov = aa(d) * (1.0 - aa(d + v.params.y)); }
    case 2u: {
      let inner = vec4f(v.rect.x + v.extra.w, v.rect.y + v.extra.x, v.rect.z - v.extra.y - v.extra.w, v.rect.w - v.extra.x - v.extra.z);
      let ir = max(v.radii - vec4f(max(v.extra.x, v.extra.w), max(v.extra.x, v.extra.y), max(v.extra.z, v.extra.y), max(v.extra.z, v.extra.w)), vec4f(0.0));
      cov = aa(d) * (1.0 - aa(sdShape(v.p, inner, ir, false)));
    }
    case 3u: {
      let sigma = max(v.params.y * 0.5, 0.01);
      cov = 0.5 - 0.5 * erf(d / (sigma * 1.41421356));
      // Hollow under the body, like native shadow_rect and CSS box-shadow (extra = the
      // unshifted, unspread shape).
      if (v.extra.z > 0.0) { cov *= 1.0 - aa(sdShape(v.p, v.extra, v.radii, ellipse)); }
    }
    case 4u: {
      let rel = (v.p - v.rect.xy) / max(v.rect.zw, vec2f(0.0001));
      let dir = u32(v.params.w + 0.5);
      var t = rel.y;
      if (dir == 0u) { t = rel.x; }
      else if (dir == 2u) { t = (rel.x + rel.y) * 0.5; }
      else if (dir == 3u) { t = length(rel - vec2f(0.5)) * 2.0; }
      else if (dir == 4u) { let q = rel - vec2f(0.5); t = (atan2(q.y, q.x) / 6.2831853) + 0.5; }
      col = mix(v.color, v.color2, clamp(t, 0.0, 1.0));
      cov = aa(d);
    }
    case 5u: {
      let rel = (v.p - v.rect.xy) / max(v.rect.zw, vec2f(0.0001));
      let a = textureSampleLevel(tex, samp, mix(v.uv.xy, v.uv.zw, rel), 0.0).a;
      cov = a;
    }
    case 7u: {
      // Multi-stop gradient: t as for two stops, color from the stop ramp (256 x 1).
      let rel = (v.p - v.rect.xy) / max(v.rect.zw, vec2f(0.0001));
      let dir = u32(v.params.w + 0.5);
      var t = rel.y;
      if (dir == 0u) { t = rel.x; }
      else if (dir == 2u) { t = (rel.x + rel.y) * 0.5; }
      else if (dir == 3u) { t = length(rel - vec2f(0.5)) * 2.0; }
      else if (dir == 4u) { let q = rel - vec2f(0.5); t = (atan2(q.y, q.x) / 6.2831853) + 0.5; }
      col = textureSampleLevel(tex, samp, vec2f((clamp(t, 0.0, 1.0) * 255.0 + 0.5) / 256.0, 0.5), 0.0);
      cov = aa(d);
    }
    default: {
      let rel = (v.p - v.rect.xy) / max(v.rect.zw, vec2f(0.0001));
      let s = textureSampleLevel(tex, samp, mix(v.uv.xy, v.uv.zw, rel), 0.0);
      col = vec4f(s.rgb * v.color.rgb, s.a * v.color.a);
      cov = aa(d);
    }
  }
  if (v.clipr.y > 0.5) {
    cov = cov * aa(sdShape(v.p, v.clip, vec4f(v.clipr.x), v.clipr.z > 0.5));
  }
  let a = col.a * cov * v.clipr.w;
  return vec4f(col.rgb * a, a);
}

// ── paths ──
struct PV { @builtin(position) pos: vec4f };
@vertex fn pvs(@location(0) p: vec2f) -> PV {
  var o: PV; o.pos = vec4f(p.x / u.size.x * 2.0 - 1.0, 1.0 - p.y / u.size.y * 2.0, 0.0, 1.0); return o;
}
@group(1) @binding(0) var<uniform> pc: vec4f;
@fragment fn pfs() -> @location(0) vec4f { return vec4f(pc.rgb * pc.a, pc.a); }
@fragment fn pstencil() {}
`;

function write4(dst, at, x, y, z, w) {
  dst[at] = x; dst[at + 1] = y; dst[at + 2] = z; dst[at + 3] = w;
}

function writeRgba(dst, at, color, alpha = 1) {
  write4(dst, at, (color >>> 24) / 255, ((color >>> 16) & 255) / 255, ((color >>> 8) & 255) / 255, ((color & 255) / 255) * alpha);
}

class Atlas {
  constructor(device, size = 2048) {
    this.device = device; this.size = size;
    this.canvas = new OffscreenCanvas(size, size);
    this.ctx = this.canvas.getContext('2d', { willReadFrequently: false });
    this.texture = device.createTexture({ size: [size, size], format: 'rgba8unorm', usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.RENDER_ATTACHMENT });
    this.reset();
  }
  reset() { this.map = new Map(); this.x = 1; this.y = 1; this.row = 0; this.dirty = true; this.ctx.clearRect(0, 0, this.size, this.size); this.generation = (this.generation || 0) + 1; }
  alloc(w, h) {
    w = Math.ceil(w) + 2; h = Math.ceil(h) + 2;
    if (w > this.size || h > this.size) return null;
    if (this.x + w > this.size) { this.x = 1; this.y += this.row; this.row = 0; }
    if (this.y + h > this.size) return null;
    const r = { x: this.x, y: this.y, w: w - 2, h: h - 2 };
    this.x += w; this.row = Math.max(this.row, h);
    return r;
  }
  upload() {
    if (!this.dirty) return;
    this.device.queue.copyExternalImageToTexture({ source: this.canvas }, { texture: this.texture }, { width: this.size, height: this.size });
    this.dirty = false;
  }
}

export class GpuIsland {
  static async requestDevice() {
    if (!navigator.gpu) throw new Error('WebGPU unavailable');
    const adapter = await navigator.gpu.requestAdapter();
    if (!adapter) throw new Error('WebGPU adapter unavailable');
    // timestamp-query: GPU timing for the glass perf gate (zenit-glass-live.mjs).
    return adapter.requestDevice({ requiredFeatures: adapter.features.has('timestamp-query') ? ['timestamp-query'] : [] });
  }
  static async create(canvas) {
    return new GpuIsland(canvas, await GpuIsland.requestDevice());
  }
  destroy() {
    this.msaa?.destroy(); this.stencil?.destroy(); this.instBuf?.destroy(); this.pathBuf?.destroy();
    this.ubuf.destroy();
    this.atlas.texture.destroy();
    for (const c of this.colorBufs) c.b.destroy();
    for (const { texture } of this.images.values()) texture.destroy();
    for (const { texture } of this.ramps?.values() ?? []) texture.destroy();
    this.ctx?.unconfigure();
  }

  // canvas null: an offscreen renderer drawing into given textures (the glass
  // backdrop, zenit-glass-live.mjs) in `format`.
  constructor(canvas, device, { format } = {}) {
    this.canvas = canvas; this.device = device;
    this.format = format || navigator.gpu.getPreferredCanvasFormat();
    this.ctx = canvas ? canvas.getContext('webgpu') : null;
    this.ctx?.configure({ device, format: this.format, alphaMode: 'premultiplied' });
    this.atlas = new Atlas(device);
    this.images = new Map(); // texture_id -> { texture, bind }
    const module = device.createShaderModule({ code: SHADER });
    this.ubuf = device.createBuffer({ size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    this.sampler = device.createSampler({ magFilter: 'linear', minFilter: 'linear' });
    const blend = { color: { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' }, alpha: { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' } };
    const attrs = [];
    for (let i = 0; i < 11; i++) attrs.push({ shaderLocation: i, offset: i * 16, format: 'float32x4' });
    this.bgl0 = device.createBindGroupLayout({ entries: [
      { binding: 0, visibility: GPUShaderStage.VERTEX | GPUShaderStage.FRAGMENT, buffer: {} },
      { binding: 1, visibility: GPUShaderStage.FRAGMENT, sampler: {} },
      { binding: 2, visibility: GPUShaderStage.FRAGMENT, texture: {} },
    ] });
    this.bgl1 = device.createBindGroupLayout({ entries: [{ binding: 0, visibility: GPUShaderStage.FRAGMENT, buffer: {} }] });
    const stencilOff = { format: 'stencil8', stencilFront: { compare: 'always', passOp: 'keep' }, stencilBack: { compare: 'always', passOp: 'keep' } };
    const ms = { count: SAMPLES };
    this.instPipe = device.createRenderPipeline({
      layout: device.createPipelineLayout({ bindGroupLayouts: [this.bgl0] }),
      vertex: { module, entryPoint: 'vs', buffers: [{ arrayStride: FLOATS * 4, stepMode: 'instance', attributes: attrs }] },
      fragment: { module, entryPoint: 'fs', targets: [{ format: this.format, blend }] },
      primitive: { topology: 'triangle-list' }, depthStencil: stencilOff, multisample: ms,
    });
    const playout = device.createPipelineLayout({ bindGroupLayouts: [this.bgl0, this.bgl1] });
    const pbuf = [{ arrayStride: 8, attributes: [{ shaderLocation: 0, offset: 0, format: 'float32x2' }] }];
    const mk = (front, back, entry, writeMask, compare = 'always') => device.createRenderPipeline({
      layout: playout,
      vertex: { module, entryPoint: 'pvs', buffers: pbuf },
      fragment: entry === 'pstencil' ? { module, entryPoint: 'pstencil', targets: [{ format: this.format, writeMask: 0 }] } : { module, entryPoint: entry, targets: [{ format: this.format, blend, writeMask }] },
      primitive: { topology: 'triangle-list', cullMode: 'none' },
      depthStencil: { format: 'stencil8', stencilFront: { compare, passOp: front, failOp: 'keep' }, stencilBack: { compare, passOp: back, failOp: 'keep' }, stencilReadMask: 0xff, stencilWriteMask: 0xff },
      multisample: ms,
    });
    this.stencilNonzero = mk('increment-wrap', 'decrement-wrap', 'pstencil', 0);
    this.stencilEvenodd = mk('invert', 'invert', 'pstencil', 0);
    this.stencilStroke = mk('replace', 'replace', 'pstencil', 0);
    this.cover = mk('zero', 'zero', 'pfs', GPUColorWrite.ALL, 'not-equal');
    this.instData = new Float32Array(FLOATS * 1024);
    this.pathData = new Float32Array(2 * 8192);
    this.uniformScratch = new Float32Array(4);
    this.colorScratch = new Float32Array(4);
    this.coverData = new Float32Array(12 * 16);
    this.rampData = new Uint8Array(256 * 4);
    this.draws = [];
    this.drawPool = [];
    this.clipStack = [];
    this.opStack = [];
    this.prepared = { draws: this.draws };
    this.instBuf = null; this.pathBuf = null;
    this.colorBufs = [];
    this.pathColorEntries = [{ binding: 0, resource: { buffer: null } }];
  }

  // A multi-stop gradient's colors as a 256 x 1 texture (cached by stops).
  ramp(key, n, W, F, at) {
    this.ramps ||= new Map();
    let r = this.ramps.get(key);
    if (r) return r;
    const px = this.rampData;
    for (let x = 0; x < 256; x++) {
      const t = x / 255;
      let j = 0;
      while (j < n - 1 && F[at + 2 * (j + 1) + 1] < t) j++;
      const a0 = at + 2 * j, a1 = at + 2 * Math.min(j + 1, n - 1);
      const c0 = W[a0], p0 = F[a0 + 1], c1 = W[a1], p1 = F[a1 + 1];
      const f = p1 > p0 ? Math.min(1, Math.max(0, (t - p0) / (p1 - p0))) : (t >= p1 ? 1 : 0);
      for (let ch = 0; ch < 4; ch++) {
        const a = (c0 >>> (24 - 8 * ch)) & 255, b = (c1 >>> (24 - 8 * ch)) & 255;
        px[x * 4 + ch] = Math.round(a + (b - a) * f);
      }
    }
    const size = { width: 256, height: 1 };
    const texture = this.device.createTexture({ size, format: 'rgba8unorm', usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST });
    this.device.queue.writeTexture({ texture }, px, { bytesPerRow: 1024 }, size);
    r = { texture, bind: null };
    this.ramps.set(key, r);
    return r;
  }

  registerImage(id, bitmap) {
    const t = this.device.createTexture({ size: [bitmap.width, bitmap.height], format: 'rgba8unorm', usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.RENDER_ATTACHMENT });
    this.device.queue.copyExternalImageToTexture({ source: bitmap }, { texture: t }, [bitmap.width, bitmap.height]);
    this.images.set(id, { texture: t, bind: null });
  }

  resize(cssW, cssH, dpr) {
    const w = Math.max(1, Math.round(cssW * dpr)), h = Math.max(1, Math.round(cssH * dpr));
    if (this.w === w && this.h === h && this.dpr === dpr) return;
    this.w = w; this.h = h; this.dpr = dpr; this.cssW = cssW; this.cssH = cssH;
    if (this.canvas) { this.canvas.width = w; this.canvas.height = h; }
    this.msaa?.destroy(); this.stencil?.destroy();
    this.msaa = this.device.createTexture({ size: [w, h], format: this.format, sampleCount: SAMPLES, usage: GPUTextureUsage.RENDER_ATTACHMENT });
    this.stencil = this.device.createTexture({ size: [w, h], format: 'stencil8', sampleCount: SAMPLES, usage: GPUTextureUsage.RENDER_ATTACHMENT });
  }

  // ── text / icon rasterization into the atlas ──
  glyphRun(text, size, weight, flags) {
    const dpr = this.dpr;
    const font = `${flags & 1 ? 'italic ' : ''}${weight} ${size * dpr}px ${familyStack(flags >>> 16, flags & 2)}`;
    const key = 't' + font + '\0' + text;
    let e = this.atlas.map.get(key);
    if (e) return e;
    const c = this.atlas.ctx;
    c.font = font;
    const m = c.measureText(text);
    const asc = Math.ceil(Math.max(m.actualBoundingBoxAscent, m.fontBoundingBoxAscent ?? 0)) + 1;
    const desc = Math.ceil(Math.max(m.actualBoundingBoxDescent, m.fontBoundingBoxDescent ?? 0)) + 1;
    const left = Math.ceil(Math.max(0, m.actualBoundingBoxLeft)) + 1;
    const wpx = Math.ceil(Math.max(m.width, m.actualBoundingBoxRight) + left) + 1;
    const r = this.atlas.alloc(wpx, asc + desc);
    if (!r) { this.atlasFull = true; return null; }
    c.save(); c.beginPath(); c.rect(r.x, r.y, r.w, r.h); c.clip();
    c.fillStyle = '#fff'; c.textBaseline = 'alphabetic';
    c.fillText(text, r.x + left, r.y + asc);
    c.restore();
    this.atlas.dirty = true;
    const s = this.atlas.size;
    e = { u0: r.x / s, v0: r.y / s, u1: (r.x + r.w) / s, v1: (r.y + r.h) / s, dx: -left / dpr, dy: -asc / dpr, w: r.w / dpr, h: r.h / dpr };
    this.atlas.map.set(key, e);
    return e;
  }

  iconMask(d, vx, vy, vw, vh, wCss, hCss, stroke, fill) {
    const dpr = this.dpr;
    const key = `i${d}|${vx},${vy},${vw},${vh}|${wCss}|${hCss}|${stroke}|${fill}|${dpr}`;
    let e = this.atlas.map.get(key);
    if (e) return e;
    const W = Math.max(1, Math.ceil(wCss * dpr)), H = Math.max(1, Math.ceil(hCss * dpr));
    const r = this.atlas.alloc(W, H);
    if (!r) { this.atlasFull = true; return null; }
    const c = this.atlas.ctx;
    c.save(); c.beginPath(); c.rect(r.x, r.y, r.w, r.h); c.clip();
    c.translate(r.x, r.y); c.scale(W / vw, H / vh); c.translate(-vx, -vy);
    const p = new Path2D(d);
    c.fillStyle = '#fff'; c.strokeStyle = '#fff';
    if (fill) c.fill(p);
    if (stroke > 0) { c.lineWidth = stroke; c.lineCap = 'round'; c.lineJoin = 'round'; c.stroke(p); }
    c.restore();
    this.atlas.dirty = true;
    const s = this.atlas.size;
    e = { u0: r.x / s, v0: r.y / s, u1: (r.x + r.w) / s, v1: (r.y + r.h) / s };
    this.atlas.map.set(key, e);
    return e;
  }

  // ── frame ──
  /// words: Uint32Array, f32: Float32Array view of the same bytes, strs: Uint8Array, pts: Float32Array
  render(words, f32, strs, pts, ox, oy, range) {
    if (!this.w) return;
    const p = this.encode(words, f32, strs, pts, ox, oy, range);
    this.upload(p);
    this.drawPass(p.draws, this.ctx.getCurrentTexture().createView(), 'clear');
  }

  // Draw batches of a stream; Op.mark k starts segment k + 1 (segment 0 is
  // everything before the first mark): batches never span segments.
  // The atlas only grows: when this stream's text / icons no longer fit, it starts over
  // and the stream is encoded again (once; a single stream larger than the atlas keeps
  // what fits). Without this, long sessions lost their text once the atlas filled.
  // The prepared buffers and batches are borrowed until the next encode.
  encode(words, f32, strs, pts, ox, oy, range) {
    this.atlasFull = false;
    let p = this.encodeOnce(words, f32, strs, pts, ox, oy, range);
    if (this.atlasFull) {
      this.atlas.reset();
      this.atlasFull = false;
      p = this.encodeOnce(words, f32, strs, pts, ox, oy, range);
    }
    return p;
  }

  encodeOnce(W, F, strs, pts, ox, oy, range) {
    if (typeof ox !== 'number') { oy = ox[1]; ox = ox[0]; } // legacy [x, y] origin
    const start = range?.wordStart ?? 0, end = range?.wordEnd ?? W.length;
    const strStart = range?.strStart ?? 0, strEnd = range?.strEnd ?? strs.length;
    const ptStart = range?.ptStart ?? 0, ptEnd = range?.ptEnd ?? pts.length;
    let inst = this.instData, ni = 0;
    let pv = this.pathData, np = 0;
    const { draws, drawPool, clipStack, opStack } = this;
    let nd = 0, pathCount = 0, clipDepth = 0, opacityDepth = 0;
    let cur = null; // current instance batch {first,count,tex}
    let clip = null; // {x,y,w,h,r,ellipse}
    let alpha = 1;
    let seg = 0;
    const nextDraw = (kind, first) => {
      const d = drawPool[nd] ?? (drawPool[nd] = {});
      d.kind = kind; d.first = first; d.seg = seg;
      draws[nd++] = d;
      return d;
    };
    const pushPathDraw = (first, count, rule, color, a, x, y, w, h) => {
      cur = null;
      const d = nextDraw('path', first);
      d.count = count; d.rule = rule; d.color = color; d.alpha = a;
      d.x = x; d.y = y; d.w = w; d.h = h;
      d.clipX = clip?.x ?? 0; d.clipY = clip?.y ?? 0;
      d.clipW = clip?.w ?? this.cssW; d.clipH = clip?.h ?? this.cssH;
      pathCount++;
    };
    const pushInst = (tex) => {
      if (!cur || cur.tex !== tex) {
        cur = nextDraw('inst', ni);
        cur.tex = tex; cur.count = 0;
      }
      if ((ni + 1) * FLOATS > inst.length) { const n = new Float32Array(inst.length * 2); n.set(inst); inst = this.instData = n; }
      const o = ni * FLOATS; ni++; cur.count++;
      inst.fill(0, o, o + FLOATS);
      if (clip) {
        write4(inst, o + 24, clip.x, clip.y, clip.w, clip.h);
        inst[o + 28] = clip.r; inst[o + 29] = 1; inst[o + 30] = clip.ellipse ? 1 : 0;
      }
      inst[o + 31] = alpha;
      return o;
    };
    const setRect = (o, x, y, w, h, pad = 1) => {
      write4(inst, o, x - ox, y - oy, w, h);
      write4(inst, o + 36, x - ox - pad, y - oy - pad, w + 2 * pad, h + 2 * pad);
    };
    const pushPath = (x, y) => {
      if (np + 2 > pv.length) { const n = new Float32Array(pv.length * 2); n.set(pv); pv = this.pathData = n; }
      pv[np++] = x - ox; pv[np++] = y - oy;
    };
    const disk = (x, y, hw) => {
      const N = 8;
      for (let a = 0; a < N; a++) {
        const t0 = a / N * Math.PI * 2, t1 = (a + 1) / N * Math.PI * 2;
        pushPath(x, y); pushPath(x + Math.cos(t0) * hw, y + Math.sin(t0) * hw); pushPath(x + Math.cos(t1) * hw, y + Math.sin(t1) * hw);
      }
    };
    let i = start;
    while (i < end) {
      const op = W[i];
      switch (op) {
        case OP.rect: {
          const o = pushInst('atlas');
          setRect(o, F[i + 1], F[i + 2], F[i + 3], F[i + 4]);
          write4(inst, o + 4, F[i + 6], F[i + 7], F[i + 8], F[i + 9]);
          writeRgba(inst, o + 8, W[i + 5]);
          const sw = F[i + 11];
          inst[o + 16] = sw > 0 ? K.stroke : K.fill; inst[o + 17] = sw; inst[o + 18] = W[i + 10] === 1 ? 1 : 0;
          i += 12; break;
        }
        case OP.border4: {
          const o = pushInst('atlas');
          setRect(o, F[i + 1], F[i + 2], F[i + 3], F[i + 4]);
          write4(inst, o + 4, F[i + 6], F[i + 7], F[i + 8], F[i + 9]);
          writeRgba(inst, o + 8, W[i + 5]);
          inst[o + 16] = K.border4;
          write4(inst, o + 20, F[i + 10], F[i + 11], F[i + 12], F[i + 13]);
          i += 14; break;
        }
        case OP.shadow: {
          const o = pushInst('atlas');
          const blur = F[i + 10], sx = F[i + 11], sy = F[i + 12], sp = F[i + 13];
          const x = F[i + 1] + sx - sp, y = F[i + 2] + sy - sp, w = F[i + 3] + 2 * sp, h = F[i + 4] + 2 * sp;
          setRect(o, x, y, w, h, blur * 1.5 + 2);
          write4(inst, o + 4, F[i + 6], F[i + 7], F[i + 8], F[i + 9]);
          writeRgba(inst, o + 8, W[i + 5]);
          inst[o + 16] = K.shadow; inst[o + 17] = blur;
          write4(inst, o + 20, F[i + 1] - ox, F[i + 2] - oy, F[i + 3], F[i + 4]); // body (hollowed)
          i += 14; break;
        }
        case OP.gradient: {
          const o = pushInst('atlas');
          setRect(o, F[i + 1], F[i + 2], F[i + 3], F[i + 4]);
          writeRgba(inst, o + 8, W[i + 5]); writeRgba(inst, o + 12, W[i + 6]);
          write4(inst, o + 4, F[i + 8], F[i + 9], F[i + 10], F[i + 11]);
          inst[o + 16] = K.gradient; inst[o + 18] = W[i + 12] === 1 ? 1 : 0; inst[o + 19] = W[i + 7];
          i += 13; break;
        }
        case OP.multi_gradient: {
          const n = W[i + 11];
          let key = '';
          for (let k = 0; k < n; k++) key += W[i + 12 + 2 * k] + ':' + F[i + 13 + 2 * k] + ';';
          const o = pushInst(this.ramp(key, n, W, F, i + 12));
          setRect(o, F[i + 1], F[i + 2], F[i + 3], F[i + 4]);
          write4(inst, o + 4, F[i + 6], F[i + 7], F[i + 8], F[i + 9]);
          write4(inst, o + 8, 1, 1, 1, 1);
          inst[o + 16] = K.ramp; inst[o + 18] = W[i + 10] === 1 ? 1 : 0; inst[o + 19] = W[i + 5];
          i += 12 + 2 * n; break;
        }
        case OP.text: {
          const text = decodeUtf8(strs, strStart + W[i + 7], W[i + 8], strEnd);
          const e = this.glyphRun(text, F[i + 4], W[i + 5], W[i + 6]);
          if (e) {
            const o = pushInst('atlas');
            setRect(o, F[i + 1] + e.dx, F[i + 2] + e.dy, e.w, e.h, 0);
            writeRgba(inst, o + 8, W[i + 3]);
            inst[o + 16] = K.mask; write4(inst, o + 32, e.u0, e.v0, e.u1, e.v1);
          }
          i += 9; break;
        }
        case OP.icon: {
          const d = decodeUtf8(strs, strStart + W[i + 10], W[i + 11], strEnd);
          const e = this.iconMask(d, F[i + 6], F[i + 7], F[i + 8], F[i + 9], F[i + 3], F[i + 4], F[i + 12], W[i + 13]);
          if (e) {
            const o = pushInst('atlas');
            setRect(o, F[i + 1], F[i + 2], F[i + 3], F[i + 4], 0);
            writeRgba(inst, o + 8, W[i + 5], F[i + 14]);
            inst[o + 16] = K.mask; write4(inst, o + 32, e.u0, e.v0, e.u1, e.v1);
          }
          i += 15; break;
        }
        case OP.image: {
          const img = this.images.get(W[i + 5]);
          if (img) {
            const o = pushInst(img);
            setRect(o, F[i + 1], F[i + 2], F[i + 3], F[i + 4]);
            const r = F[i + 7]; write4(inst, o + 4, r, r, r, r);
            writeRgba(inst, o + 8, W[i + 6], F[i + 8]);
            inst[o + 16] = K.image; write4(inst, o + 32, 0, 0, 1, 1);
          }
          i += 9; break;
        }
        case OP.path_fill:
        case OP.path_stroke: {
          const color = W[i + 1], a = ((color & 255) / 255) * (F[i + 2] * alpha);
          const px = F[i + 3], py = F[i + 4];
          const off = ptStart + W[i + 5], contours = W[i + 6];
          const first = np / 2;
          let k = off;
          let minx = Infinity, miny = Infinity, maxx = -Infinity, maxy = -Infinity;
          if (op === OP.path_fill) {
            for (let ci = 0; ci < contours; ci++) {
              const n = contourLength(pts, k++, ptEnd);
              if (n >= 3) {
                const x0 = pts[k] + px, y0 = pts[k + 1] + py;
                for (let j = 1; j + 1 < n; j++) {
                  const x1 = pts[k + 2 * j] + px, y1 = pts[k + 2 * j + 1] + py, x2 = pts[k + 2 * j + 2] + px, y2 = pts[k + 2 * j + 3] + py;
                  pushPath(x0, y0); pushPath(x1, y1); pushPath(x2, y2);
                  minx = Math.min(minx, x0, x1, x2); miny = Math.min(miny, y0, y1, y2);
                  maxx = Math.max(maxx, x0, x1, x2); maxy = Math.max(maxy, y0, y1, y2);
                }
              }
              k += 2 * n;
            }
          } else {
            const hw = F[i + 7] * 0.5;
            for (let ci = 0; ci < contours; ci++) {
              const n = contourLength(pts, k++, ptEnd);
              for (let j = 0; j + 1 < n; j++) {
                const ax = pts[k + 2 * j] + px, ay = pts[k + 2 * j + 1] + py, bx = pts[k + 2 * j + 2] + px, by = pts[k + 2 * j + 3] + py;
                const dx = bx - ax, dy = by - ay, length = Math.hypot(dx, dy) || 1;
                const nx = -dy / length * hw, ny = dx / length * hw;
                pushPath(ax + nx, ay + ny); pushPath(bx + nx, by + ny); pushPath(ax - nx, ay - ny);
                pushPath(ax - nx, ay - ny); pushPath(bx + nx, by + ny); pushPath(bx - nx, by - ny);
                minx = Math.min(minx, ax - hw, bx - hw); miny = Math.min(miny, ay - hw, by - hw);
                maxx = Math.max(maxx, ax + hw, bx + hw); maxy = Math.max(maxy, ay + hw, by + hw);
                if (j > 0 && hw * this.dpr > 1.5) disk(ax, ay, hw);
              }
              k += 2 * n;
            }
          }
          const count = np / 2 - first;
          if (count > 0 && a > 0) {
            const rule = op === OP.path_stroke ? 'stroke' : (W[i + 7] === 0 ? 'evenodd' : 'nonzero');
            pushPathDraw(first, count, rule, color, a, minx - ox - 1, miny - oy - 1, maxx - minx + 2, maxy - miny + 2);
          }
          i += op === OP.path_stroke ? 9 : 8; break;
        }
        case OP.push_clip: {
          const x = F[i + 1], y = F[i + 2], w = F[i + 3], h = F[i + 4];
          const shape = W[i + 9];
          const nc = clipStack[clipDepth] ?? (clipStack[clipDepth] = {});
          clipDepth++;
          nc.x = x - ox; nc.y = y - oy; nc.w = w; nc.h = h;
          nc.r = shape === 1 ? Math.max(F[i + 5], F[i + 6], F[i + 7], F[i + 8]) : 0;
          nc.ellipse = shape === 2;
          if (clip) { // intersect bounds; keep innermost radius
            const x0 = Math.max(nc.x, clip.x), y0 = Math.max(nc.y, clip.y);
            const x1 = Math.min(nc.x + nc.w, clip.x + clip.w), y1 = Math.min(nc.y + nc.h, clip.y + clip.h);
            nc.x = x0; nc.y = y0; nc.w = Math.max(0, x1 - x0); nc.h = Math.max(0, y1 - y0); nc.r ||= clip.r;
          }
          clip = nc;
          i += 10; break;
        }
        case OP.pop_clip: if (clipDepth) clipDepth--; clip = clipDepth ? clipStack[clipDepth - 1] : null; i += 1; break;
        case OP.mark: cur = null; seg = W[i + 1] + 1; i += 2; break;
        case OP.begin_opacity: opStack[opacityDepth++] = alpha; alpha *= F[i + 1]; i += 2; break;
        case OP.end_opacity: alpha = opacityDepth ? opStack[--opacityDepth] : 1; i += 1; break;
        case OP.arc: {
          // cx cy r width a0 a1 color: stroked arc, outer edge at r (inner r - width),
          // butt caps (same as the Canvas2D island and the native arc item).
          const cx = F[i + 1], cy = F[i + 2], ro = F[i + 3], wd = F[i + 4], a0 = F[i + 5], a1 = F[i + 6];
          const ri = Math.max(0, ro - wd);
          const color = W[i + 7], a = ((color & 255) / 255) * alpha;
          const sweep = a1 - a0;
          const n = Math.max(2, Math.ceil(Math.abs(sweep) / (Math.PI / 48)));
          const first = np / 2;
          for (let j = 0; j < n; j++) {
            const t0 = a0 + sweep * j / n, t1 = a0 + sweep * (j + 1) / n;
            const o0x = cx + Math.cos(t0) * ro, o0y = cy + Math.sin(t0) * ro, o1x = cx + Math.cos(t1) * ro, o1y = cy + Math.sin(t1) * ro;
            const i0x = cx + Math.cos(t0) * ri, i0y = cy + Math.sin(t0) * ri, i1x = cx + Math.cos(t1) * ri, i1y = cy + Math.sin(t1) * ri;
            pushPath(o0x, o0y); pushPath(o1x, o1y); pushPath(i0x, i0y);
            pushPath(i0x, i0y); pushPath(o1x, o1y); pushPath(i1x, i1y);
          }
          const count = np / 2 - first;
          if (count > 0 && a > 0 && wd > 0) {
            pushPathDraw(first, count, 'stroke', color, a, cx - ro - ox - 1, cy - ro - oy - 1, 2 * ro + 2, 2 * ro + 2);
          }
          i += 8; break;
        }
        default: throw new Error(`zenit gpu: bad island opcode ${op} at ${i - start}/${end - start}`);
      }
    }
    draws.length = nd;
    const prep = this.prepared;
    prep.inst = inst; prep.ni = ni; prep.pv = pv; prep.np = np;
    prep.segments = seg + 1; prep.pathCount = pathCount;
    return prep;
  }

  bindFor(tex) {
    if (tex === 'atlas') {
      if (!this.atlasBind || this.atlasBindGen !== this.atlas.generation) {
        this.atlasBind = this.device.createBindGroup({ layout: this.bgl0, entries: [{ binding: 0, resource: { buffer: this.ubuf } }, { binding: 1, resource: this.sampler }, { binding: 2, resource: this.atlas.texture.createView() }] });
        this.atlasBindGen = this.atlas.generation;
      }
      return this.atlasBind;
    }
    if (!tex.bind) tex.bind = this.device.createBindGroup({ layout: this.bgl0, entries: [{ binding: 0, resource: { buffer: this.ubuf } }, { binding: 1, resource: this.sampler }, { binding: 2, resource: tex.texture.createView() }] });
    return tex.bind;
  }

  // Upload a stream's instances, path vertices and path colors (once per encode).
  upload({ draws, inst, ni, pv, np, pathCount }) {
    const dev = this.device, queue = dev.queue;
    this.atlas.upload();
    write4(this.uniformScratch, 0, this.cssW, this.cssH, this.dpr, 0);
    queue.writeBuffer(this.ubuf, 0, this.uniformScratch);
    const instBytes = Math.max(16, ni * FLOATS * 4);
    if (!this.instBuf || this.instBuf.size < instBytes) {
      this.instBuf?.destroy();
      this.instBuf = dev.createBuffer({ size: instBytes * 2, usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST });
    }
    if (ni) queue.writeBuffer(this.instBuf, 0, inst, 0, ni * FLOATS);

    const coverCount = pathCount * 12;
    if (coverCount > this.coverData.length) this.coverData = new Float32Array(Math.max(coverCount, this.coverData.length * 2));
    const covers = this.coverData;
    const pathBytes = Math.max(16, (np + coverCount) * 4);
    if (!this.pathBuf || this.pathBuf.size < pathBytes) {
      this.pathBuf?.destroy();
      this.pathBuf = dev.createBuffer({ size: pathBytes * 2, usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST });
    }
    if (np) queue.writeBuffer(this.pathBuf, 0, pv, 0, np);

    // Cover quads share the path vertex buffer, after the tessellated vertices.
    // writeBuffer takes a byte destination offset and element counts for typed sources.
    let j = 0;
    for (const d of draws) {
      if (d.kind !== 'path') continue;
      let colorBuf = this.colorBufs[j];
      if (!colorBuf) {
        const b = dev.createBuffer({ size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
        this.pathColorEntries[0].resource.buffer = b;
        colorBuf = this.colorBufs[j] = { b, g: dev.createBindGroup({ layout: this.bgl1, entries: this.pathColorEntries }) };
      }
      writeRgba(this.colorScratch, 0, d.color);
      this.colorScratch[3] = d.alpha;
      queue.writeBuffer(colorBuf.b, 0, this.colorScratch);
      const x = d.x, y = d.y, right = x + d.w, bottom = y + d.h, at = j * 12;
      write4(covers, at, x, y, right, y);
      write4(covers, at + 4, x, bottom, x, bottom);
      write4(covers, at + 8, right, y, right, bottom);
      d.cover = np / 2 + j * 6; d.cb = colorBuf.g;
      j++;
    }
    if (coverCount) queue.writeBuffer(this.pathBuf, np * 4, covers, 0, coverCount);
  }

  // One MSAA pass of `draws` resolved into `target` (a view of this renderer's size).
  drawPass(draws, target, loadOp = 'clear', encoder = null, timestampWrites = undefined) {
    const dev = this.device;
    const enc = encoder || dev.createCommandEncoder();
    const pass = enc.beginRenderPass({
      timestampWrites,
      colorAttachments: [{ view: this.msaa.createView(), resolveTarget: target, loadOp, clearValue: { r: 0, g: 0, b: 0, a: 0 }, storeOp: 'discard' }],
      depthStencilAttachment: { view: this.stencil.createView(), stencilLoadOp: 'clear', stencilClearValue: 0, stencilStoreOp: 'discard' },
    });
    const dpr = this.dpr;
    for (const d of draws) {
      if (d.kind === 'inst') {
        pass.setPipeline(this.instPipe);
        pass.setScissorRect(0, 0, this.w, this.h);
        pass.setBindGroup(0, this.bindFor(d.tex));
        pass.setVertexBuffer(0, this.instBuf);
        pass.draw(6, d.count, 0, d.first);
      } else {
        const x = Math.max(0, Math.floor(d.clipX * dpr)), y = Math.max(0, Math.floor(d.clipY * dpr));
        const right = Math.min(this.w, Math.ceil((d.clipX + d.clipW) * dpr)), bottom = Math.min(this.h, Math.ceil((d.clipY + d.clipH) * dpr));
        if (right <= x || bottom <= y) continue;
        pass.setScissorRect(x, y, right - x, bottom - y);
        pass.setBindGroup(0, this.bindFor('atlas'));
        pass.setBindGroup(1, d.cb);
        pass.setVertexBuffer(0, this.pathBuf);
        pass.setStencilReference(1);
        pass.setPipeline(d.rule === 'evenodd' ? this.stencilEvenodd : d.rule === 'nonzero' ? this.stencilNonzero : this.stencilStroke);
        pass.draw(d.count, 1, d.first, 0);
        pass.setStencilReference(0);
        pass.setPipeline(this.cover);
        pass.draw(6, 1, d.cover, 0);
      }
    }
    pass.end();
    if (!encoder) dev.queue.submit([enc.finish()]);
  }
}
