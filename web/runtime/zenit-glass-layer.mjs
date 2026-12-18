// Glass layers (docs/WEB_GLASS_DESIGN.md §5): the glass material of a DOM
// element, drawn into a canvas placed right before the element (a positioned
// sibling; zenit-dom.mjs moves it with the element), so the element's own
// background, border and children paint over the material as on native.
// .z-glass-gpu retires the CSS backdrop-filter tier on the element.
//
// One canvas per element, reused across frames; composite = the glass texture
// region (uv) drawn as a quad at page coordinates, premultiplied.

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

export class GlassLayers {
  constructor(device) {
    this.device = device;
    this.format = navigator.gpu.getPreferredCanvasFormat();
    const module = device.createShaderModule({ code: BLIT });
    const over = { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' };
    this.pipeline = device.createRenderPipeline({ layout: 'auto', vertex: { module, entryPoint: 'vs' },
      fragment: { module, entryPoint: 'fs', targets: [{ format: this.format, blend: { color: over, alpha: over } }] } });
    this.sampler = device.createSampler({ minFilter: 'linear', magFilter: 'linear' });
    this.uniforms = device.createBuffer({ size: 256 * 256, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    this.staged = new Float32Array(256 * 64); // CPU copy of the uniforms, written once per frame
    this.views = new WeakMap();
    this.layers = new Map(); // element -> { canvas, ctx, positioned, used }
  }

  layer(el) {
    let l = this.layers.get(el);
    if (l) return l;
    const canvas = document.createElement('canvas');
    canvas.className = 'z-glass-canvas';
    const ctx = canvas.getContext('webgpu');
    ctx.configure({ device: this.device, format: this.format, alphaMode: 'premultiplied' });
    l = { canvas, ctx, positioned: false, size: '' };
    if (!el._zBase.includes(' z-glass-gpu')) { el._zBase += ' z-glass-gpu'; el.classList.add('z-glass-gpu'); }
    // The element paints over its glass layer: it must be positioned like the canvas.
    if (getComputedStyle(el).position === 'static') { el.style.setProperty('position', 'relative'); l.positioned = true; }
    el.parentNode.insertBefore(canvas, el);
    el._zGlassLayer = canvas;
    this.layers.set(el, l);
    return l;
  }

  /** Start a frame: layers not drawn into by `end` are removed. */
  begin() { this.drawn = new Set(); this.slot = 0; this.enc = this.device.createCommandEncoder(); }

  /**
   * Draw composite `c` ({texture, w, h, uv, tint, radii}) for `el`; `x, y` = page
   * position of the quad (CSS px). Several composites of one element: the first
   * sizes the layer.
   */
  draw(el, c, x, y) {
    if (!el.parentNode) return;
    const dpr = devicePixelRatio, l = this.layer(el);
    if (l.canvas.nextSibling !== el) el.parentNode.insertBefore(l.canvas, el);
    const first = !this.drawn.has(el);
    this.drawn.add(el);
    if (first) {
      x = Math.round(x * dpr) / dpr; y = Math.round(y * dpr) / dpr;
      const size = `${c.w}x${c.h}@${dpr}`;
      if (l.size !== size) {
        l.size = size;
        l.canvas.width = Math.round(c.w * dpr); l.canvas.height = Math.round(c.h * dpr);
        l.canvas.style.width = `${c.w}px`; l.canvas.style.height = `${c.h}px`;
      }
      // Placed in end(): all layers' reads first, then their writes (one layout).
      if (l.left == null) { l.canvas.style.left = '0px'; l.canvas.style.top = '0px'; l.left = 0; l.top = 0; }
      l.view = l.ctx.getCurrentTexture().createView();
      l.load = 'clear'; l.x = x; l.y = y;
    }
    const slot = this.slot++ % 256, off = slot * 256; // uniform offsets: 256-byte aligned
    this.staged.set(c.uv, slot * 64); this.staged.set(c.tint, slot * 64 + 4); this.staged.set(c.radii, slot * 64 + 8);
    this.staged[slot * 64 + 12] = c.w; this.staged[slot * 64 + 13] = c.h; this.staged[slot * 64 + 14] = dpr;
    const pass = this.enc.beginRenderPass({ timestampWrites: this.prof?.tw('layers'), colorAttachments: [{ view: l.view, loadOp: l.load, storeOp: 'store', clearValue: { r: 0, g: 0, b: 0, a: 0 } }] });
    l.load = 'load';
    pass.setPipeline(this.pipeline);
    let view = this.views.get(c.texture);
    if (!view) { view = c.texture.createView(); this.views.set(c.texture, view); }
    pass.setBindGroup(0, this.device.createBindGroup({ layout: this.bgl ||= this.pipeline.getBindGroupLayout(0), entries: [
      { binding: 0, resource: { buffer: this.uniforms, offset: off, size: 64 } }, { binding: 1, resource: view }, { binding: 2, resource: this.sampler }] }));
    // A later composite of the same element lands at its own offset.
    pass.setViewport((x - l.x) * dpr, (y - l.y) * dpr, c.w * dpr, c.h * dpr, 0, 1);
    pass.draw(3);
    pass.end();
  }

  /** Submit the frame's draws; drop layers of elements not drawn this frame. */
  end() {
    if (this.slot) this.device.queue.writeBuffer(this.uniforms, 0, this.staged, 0, Math.min(this.slot, 256) * 64);
    this.device.queue.submit([this.enc.finish()]);
    // Place the canvases: read every origin, then write (no layout per layer).
    const todo = [];
    for (const el of this.drawn) { const l = this.layers.get(el); if (l) todo.push(l); }
    const rects = todo.map((l) => l.canvas.getBoundingClientRect());
    todo.forEach((l, i) => {
      const left = l.x - (rects[i].left - l.left), top = l.y - (rects[i].top - l.top);
      if (Math.abs(left - l.left) > 1e-3) { l.canvas.style.left = `${left}px`; l.left = left; }
      if (Math.abs(top - l.top) > 1e-3) { l.canvas.style.top = `${top}px`; l.top = top; }
    });
    for (const [el, l] of this.layers) if (!this.drawn.has(el)) this.remove(el, l);
  }

  remove(el, l = this.layers.get(el)) {
    if (!l) return;
    l.canvas.remove();
    if (el._zGlassLayer === l.canvas) el._zGlassLayer = null;
    el._zBase = el._zBase.replace(' z-glass-gpu', ''); el.classList.remove('z-glass-gpu');
    if (l.positioned) el.style.removeProperty('position');
    this.layers.delete(el);
  }

  clear() { for (const [el, l] of this.layers) this.remove(el, l); }
}
