/// static-texture-model.ts: the forward model of "content composited as one static texture".
///
/// A frame of an animation that only moves or scales a picture is that picture, resampled
/// bilinearly through a scale + offset, faded by an opacity over a background level:
/// frame(X) = alpha * settled((X - b) / k) + c. Fitting k and b (alpha and c in closed form) and
/// scoring the rms residual in gray levels measures what the model cannot explain: glyphs that
/// move, re-round or change raster on their own. 8-bit rounding of a true static texture leaves
/// <= 0.16 gray (popover-text-seam.test.ts, macOS and Windows 11).
///
/// Shared by popover-text-seam.test.ts and text-motion-surface.test.ts.
import { decodePng } from "./png";

export interface Img { w: number; h: number; a: Float64Array }
export interface Region { x0: number; y0: number; x1: number; y1: number }

export function load(path: string): Img {
  const png = decodePng(path);
  const a = new Float64Array(png.width * png.height);
  for (let i = 0; i < a.length; i++) {
    const j = i * png.channels;
    a[i] = 0.299 * png.pixels[j] + 0.587 * png.pixels[j + 1] + 0.114 * png.pixels[j + 2];
  }
  return { w: png.width, h: png.height, a };
}

export function sample(img: Img, x: number, y: number): number {
  const cx = Math.min(Math.max(x, 0), img.w - 1.001), cy = Math.min(Math.max(y, 0), img.h - 1.001);
  const x0 = Math.floor(cx), y0 = Math.floor(cy), fx = cx - x0, fy = cy - y0;
  const i = y0 * img.w + x0;
  const top = img.a[i] * (1 - fx) + img.a[i + 1] * fx;
  const bot = img.a[i + img.w] * (1 - fx) + img.a[i + img.w + 1] * fx;
  return top * (1 - fy) + bot * fy;
}

export function medianIn(img: Img, r: Region): number {
  const v: number[] = [];
  for (let y = r.y0; y < r.y1; y += 2) for (let x = r.x0; x < r.x1; x += 2) v.push(img.a[y * img.w + x]);
  v.sort((p, q) => p - q);
  return v[v.length >> 1];
}

/// Bounding box of the ink (pixels at least `contrast` gray darker than the region's median)
/// inside `within`, padded by `pad` device px; null when there is none.
export function inkBox(img: Img, within: Region, pad: number, contrast = 60): Region | null {
  const bg = medianIn(img, within);
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (let y = within.y0; y < within.y1; y++) for (let x = within.x0; x < within.x1; x++) {
    if (bg - img.a[y * img.w + x] < contrast) continue;
    x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x + 1); y1 = Math.max(y1, y + 1);
  }
  if (!Number.isFinite(x0)) return null;
  return { x0: x0 - pad, y0: y0 - pad, x1: x1 + pad, y1: y1 + pad };
}

/// The model over frame region r with p = [k, bx, by]. Returns the sse, the fitted alpha and the
/// rms residual in gray levels.
export function explain(frame: Img, settled: Img, r: Region, p: number[]) {
  const [k, bx, by] = p;
  let n = 0, ss = 0, sf = 0, sss = 0, ssf = 0, sff = 0;
  for (let y = r.y0; y < r.y1; y++) for (let x = r.x0; x < r.x1; x++) {
    const s = sample(settled, (x - bx) / k, (y - by) / k), f = frame.a[y * frame.w + x];
    n++; ss += s; sf += f; sss += s * s; ssf += s * f; sff += f * f;
  }
  const vs = sss - ss * ss / n, cv = ssf - ss * sf / n, vf = sff - sf * sf / n;
  const alpha = vs > 0 ? cv / vs : 0;
  const sse = Math.max(0, vf - alpha * cv);
  return { sse, alpha, rms: Math.sqrt(sse / n) };
}

export function nelderMead(f: (p: number[]) => number, x0: number[], steps: number[], iters = 400): number[] {
  const n = x0.length;
  let simplex = [x0.slice(), ...steps.map((s, i) => { const p = x0.slice(); p[i] += s; return p; })];
  let vals = simplex.map(f);
  for (let it = 0; it < iters; it++) {
    const order = vals.map((_, i) => i).sort((a, b) => vals[a] - vals[b]);
    simplex = order.map((i) => simplex[i]); vals = order.map((i) => vals[i]);
    const c = new Array(n).fill(0);
    for (let i = 0; i < n; i++) for (let j = 0; j < n; j++) c[j] += simplex[i][j] / n;
    const at = (t: number) => c.map((cj, j) => cj + t * (simplex[n][j] - cj));
    const xr = at(-1), fr = f(xr);
    if (fr < vals[0]) {
      const xe = at(-2), fe = f(xe);
      if (fe < fr) { simplex[n] = xe; vals[n] = fe; } else { simplex[n] = xr; vals[n] = fr; }
    } else if (fr < vals[n - 1]) {
      simplex[n] = xr; vals[n] = fr;
    } else {
      const xc = at(0.5), fc = f(xc);
      if (fc < vals[n]) { simplex[n] = xc; vals[n] = fc; }
      else for (let i = 1; i <= n; i++) { simplex[i] = simplex[i].map((v, j) => simplex[0][j] + 0.5 * (v - simplex[0][j])); vals[i] = f(simplex[i]); }
    }
    if (Math.abs(vals[n] - vals[0]) <= 1e-10 * Math.max(1, Math.abs(vals[0]))) break;
  }
  return simplex[vals.indexOf(Math.min(...vals))];
}

export function fit(frame: Img, settled: Img, r: Region, init: number[]) {
  const cost = (q: number[]) => explain(frame, settled, r, q).sse;
  const coarse = nelderMead(cost, init, [0.004, 1.5, 1.5]);
  const fine = nelderMead(cost, coarse, [0.0005, 0.2, 0.2]);
  return { p: fine, ...explain(frame, settled, r, fine) };
}
