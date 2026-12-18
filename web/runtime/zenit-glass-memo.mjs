// Per-glass reuse across updates (same pixels, less GPU): a glass whose inputs are
// unchanged since the previous update keeps its composite and luminance; its whole
// pass chain (capture, blur banks, glass, composite) is skipped.
//
// A glass's work is its span of the stream: from its `glass` event to the next
// glass (or the end). Its key covers everything that span reads:
//   - the span's events, with texture ids renumbered by first use (ids shift when
//     an earlier glass allocates differently), pipelines / samplers by descriptor,
//     uniform bytes and storage buffers by content;
//   - the backdrop under its capture regions: every island instance / path of
//     segments 0..k whose bounds meet a capture rect, plus the keys of earlier
//     glass whose composite lands there (they are drawn into the frame first);
//   - globals: frame size, scale, island box and atlas generation.
// A span that reads a texture an earlier span wrote (other than the frame), or
// whose glass sits inside a pass the executor runs (offscreen layer), is never
// skipped, nor is the earlier span it depends on.

const ID_FIELDS = { pass: ['target'], tex: ['t'], copy: ['src', 'dst'], composite: ['t'] };

class Hash {
  constructor() { this.a = 0x811c9dc5 | 0; this.b = 0x9e3779b9 | 0; this.f = new Float32Array(1); this.u = new Uint32Array(this.f.buffer); }
  u32(x) { this.a = Math.imul(this.a ^ (x >>> 0), 0x01000193); this.b = Math.imul(this.b ^ ((x >>> 0) + 0x7f4a7c15), 0x85ebca6b); this.b ^= this.b >>> 13; return this; }
  num(x) { this.f[0] = x; return this.u32(this.u[0]); }
  str(s) { for (let i = 0; i < s.length; i++) this.u32(s.charCodeAt(i)); return this.u32(s.length); }
  bytes(b) { const n = b.length >> 2, w = new Uint32Array(b.buffer, b.byteOffset, n); for (let i = 0; i < n; i++) this.u32(w[i]); for (let i = n << 2; i < b.length; i++) this.u32(b[i]); return this.u32(b.length); }
  done() { return `${(this.a >>> 0).toString(36)}.${(this.b >>> 0).toString(36)}`; }
}

const meets = (r, x0, y0, x1, y1) => r[0] < x1 && r[2] > x0 && r[1] < y1 && r[3] > y0;

/**
 * Spans and keys for one update.
 *  doc: decodeGlassStream(...).stream; blob: Uint8Array of the stream's bytes;
 *  frameId: the frame texture id; markOf(owner, ordinal) -> island segment k;
 *  prep: GpuIsland.encode result (draws, inst, pv); box: island origin/size (device px);
 *  dpr; ended: Set of pass ids the executor runs; globals: extra key material.
 * Returns [{ i0, i1, owner, ordinal, k, key, reusable, caps: [[x0,y0,x1,y1]...], world }].
 */
export function glassSpans(doc, blob, frameId, rowsOf, prep, box, dpr, ended, globals, texIdent, withKeys = true) {
  const ev = doc.events;
  const starts = [];
  for (let i = 0; i < ev.length; i++) if (ev[i].op === 'glass') starts.push(i);
  // The pass a glass event sits in: frame passes are skipped by the executor; any
  // other (an offscreen layer) is real work outside the glass's own chain.
  // The pass enclosing event i (index of its `pass` event, or -1).
  const enclosing = (i) => { for (let j = i - 1; j >= 0; j--) { if (ev[j].op === 'end') return -1; if (ev[j].op === 'pass') return j; } return -1; };
  const real = (j) => j >= 0 && !doc.textures[ev[j].target]?.frame && ended.has(ev[j].id);
  const spans = [];
  for (let n = 0; n < starts.length; n++) {
    const i0 = starts[n];
    let i1 = n + 1 < starts.length ? starts[n + 1] : ev.length;
    let reusable = !real(enclosing(i0));
    // Skipping the span, the executor resumes at the next glass event, in the pass the stream
    // has open there (`inFrame`: one the host draws, which the executor skips to its `end`).
    // Usually that pass begins inside the span: a glass's composite sits in the frame pass
    // that also announces the next glass (pass(frame), composite_k, ..., glass_k+1, end).
    // A glass that yields no work (zero-sized, clipped away) leaves the pass it was
    // announced in open, and the next glass is announced in that same pass
    // (pass(frame), ..., glass_k, glass_k+1, end): it begins before the span and is still
    // open after it. A real pass open there (offscreen layer) would lose its begin, so such
    // a span is never skipped.
    let inFrame = false;
    if (i1 < ev.length) {
      const j = enclosing(i1);
      if (j >= 0) { if (real(j)) reusable = false; else inFrame = true; }
    }
    spans.push({ i0, i1, inFrame, owner: ev[i0].owner, ordinal: n, k: rowsOf(ev[i0].owner, n), reusable, caps: [], world: null, key: null });
  }
  // Writers / readers per texture, by span (frame excluded).
  const lastWriter = new Map();
  for (const s of spans) {
    for (let i = s.i0; i < s.i1; i++) {
      const e = ev[i];
      const reads = e.op === 'tex' ? [e.t] : e.op === 'copy' ? [e.src] : e.op === 'composite' ? [e.t] : [];
      for (const t of reads) {
        if (t === frameId) continue;
        const w = lastWriter.get(t);
        if (w && w !== s) { w.reusable = false; s.reusable = false; }
      }
      const writes = e.op === 'pass' ? [e.target] : e.op === 'copy' ? [e.dst] : [];
      for (const t of writes) if (t !== frameId) lastWriter.set(t, s);
      if (e.op === 'copy' && e.src === frameId) s.caps.push([e.sx, e.sy, e.sx + e.w, e.sy + e.h]);
      if (e.op === 'composite' && e.world) {
        const r = e.world, x0 = r[0] * dpr, y0 = r[1] * dpr, x1 = (r[0] + r[2]) * dpr, y1 = (r[1] + r[3]) * dpr;
        s.world = s.world ? [Math.min(s.world[0], x0), Math.min(s.world[1], y0), Math.max(s.world[2], x1), Math.max(s.world[3], y1)] : [x0, y0, x1, y1];
      }
    }
  }
  if (!withKeys) return spans;
  // Island instances / paths by segment, with bounds in device px (frame space).
  const FL = 44, inst = prep.inst, items = [];
  for (const d of prep.draws) {
    if (d.kind === 'inst') {
      const tid = texIdent(d.tex);
      for (let q = d.first; q < d.first + d.count; q++) {
        const o = q * FL;
        const gx = inst[o + 36], gy = inst[o + 37], gw = inst[o + 38], gh = inst[o + 39];
        items.push({ seg: d.seg, r: [box[0] + gx * dpr, box[1] + gy * dpr, box[0] + (gx + gw) * dpr, box[1] + (gy + gh) * dpr], o, tid });
      }
    } else if (d.kind === 'path') {
      items.push({ seg: d.seg, r: [box[0] + d.x * dpr, box[1] + d.y * dpr, box[0] + (d.x + d.w) * dpr, box[1] + (d.y + d.h) * dpr], path: d });
    }
  }
  // Descriptor hashes (by record id, which shifts between updates) as numbers.
  const descHash = (str) => { let x = 0x811c9dc5 | 0; for (let k = 0; k < str.length; k++) x = Math.imul(x ^ str.charCodeAt(k), 0x01000193); return x >>> 0; };
  const pipeH = new Map(), sampH = new Map(), fmtH = new Map();
  const pipeHash = (p) => { let v = pipeH.get(p); if (v == null) { const x = doc.pipelines[p]; v = descHash(x ? `${x.vertex}|${x.fragment}|${x.format}|${JSON.stringify(x.blend)}` : `?${p}`); pipeH.set(p, v); } return v; };
  const sampHash = (sm) => { let v = sampH.get(sm); if (v == null) { const x = doc.samplers[sm]; v = descHash(x ? `${x.min}|${x.mag}|${x.mip}|${x.u}|${x.v}` : `?${sm}`); sampH.set(sm, v); } return v; };
  const fmtHash = (f) => { let v = fmtH.get(f); if (v == null) { v = descHash(String(f)); fmtH.set(f, v); } return v; };
  const opH = new Map();
  const opHash = (op) => { let v = opH.get(op); if (v == null) { v = descHash(op); opH.set(op, v); } return v; };
  const instU = new Uint32Array(inst.buffer, inst.byteOffset, inst.length);
  const pvU = new Uint32Array(prep.pv.buffer, prep.pv.byteOffset, prep.pv.length);
  const globalsH = descHash(globals);
  for (const s of spans) {
    const h = new Hash().u32(globalsH);
    const local = new Map();
    const tid = (t) => {
      if (t === frameId) return h.u32(0xF);
      let v = local.get(t); if (v == null) { v = local.size + 1; local.set(t, v); }
      const d = doc.textures[t];
      return h.u32(v + 16).u32(d.w).u32(d.h).u32(fmtHash(d.format));
    };
    // Work the executor skips (frame passes: the host's own drawing; unended passes) is not
    // part of the glass: e.g. the frame pass's image batch binds one instance buffer for the
    // whole frame, which would tie every glass to every other.
    let hostPass = false;
    for (let i = s.i0; i < s.i1; i++) {
      const e = ev[i];
      if (e.op === 'pass') hostPass = !!doc.textures[e.target]?.frame || !ended.has(e.id);
      if (hostPass && e.op !== 'composite' && e.op !== 'glass' && e.op !== 'pass' && e.op !== 'end') continue;
      if (e.op === 'end') hostPass = false;
      h.u32(opHash(e.op));
      const ids = ID_FIELDS[e.op];
      // Field order is fixed per op (decodeGlassStream), so values alone suffice.
      for (const f in e) {
        if (f === 'op' || f === 'owner' || f === 'id') continue;
        const v = e[f];
        if (ids && ids.includes(f)) { tid(v); continue; }
        if (e.op === 'pipeline' && f === 'p') { h.u32(pipeHash(v)); continue; }
        if (e.op === 'sampler' && f === 's') { h.u32(sampHash(v)); continue; }
        if (e.op === 'buffer' && f === 'b') { const b = doc.buffers[v]; h.bytes(blob.subarray(b.off, b.off + b.len)); continue; }
        if (e.op === 'bytes' && f === 'off') { h.bytes(blob.subarray(e.off, e.off + e.len)); continue; }
        if (typeof v === 'number') h.num(v);
        else if (Array.isArray(v)) for (let k = 0; k < v.length; k++) h.num(+v[k]);
        else if (typeof v === 'boolean') h.u32(v ? 1 : 2);
        else if (v != null) h.u32(descHash(String(v)));
      }
    }
    // Backdrop under the capture regions.
    for (const it of items) {
      if (it.seg > s.k) continue;
      const r = it.r;
      let hit = false;
      for (const c of s.caps) if (r[0] < c[2] && r[2] > c[0] && r[1] < c[3] && r[3] > c[1]) { hit = true; break; }
      if (!hit) continue;
      h.u32(it.seg);
      // A path's clip is its scissor (instances carry theirs in the instance data).
      if (it.path) {
        const d = it.path, c = d.color;
        h.u32(descHash(d.rule)).num((c >>> 24) / 255).num(((c >>> 16) & 255) / 255).num(((c >>> 8) & 255) / 255).num(d.alpha);
        h.num(d.clipX).num(d.clipY).num(d.clipW).num(d.clipH);
        for (let q = 2 * d.first; q < 2 * (d.first + d.count); q++) h.u32(pvU[q]);
      }
      else { h.u32(descHash(it.tid)); for (let q = it.o; q < it.o + FL; q++) h.u32(instU[q]); }
    }
    // Earlier glass drawn into the frame under the capture regions.
    for (const t of spans) {
      if (t === s) break;
      if (t.world && s.caps.some((c) => meets(t.world, c[0], c[1], c[2], c[3]))) h.u32(descHash(t.key));
    }
    s.key = h.done();
  }
  return spans;
}
