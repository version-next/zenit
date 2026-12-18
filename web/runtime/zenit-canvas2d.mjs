// zenit canvas island — Canvas2D fallback renderer.
//
// Same command stream and interface as zenit-gpu.mjs (GpuIsland): used when
// WebGPU is unavailable (older browsers, GPU-less environments). Quality is
// close (Canvas2D does rounded rects, ellipses, gaussian shadows, gradients,
// text, Path2D); performance is lower for very large boards.

const OP = { rect: 1, border4: 2, shadow: 3, gradient: 4, text: 5, icon: 6, image: 7, path_fill: 8, path_stroke: 9, push_clip: 10, pop_clip: 11, begin_opacity: 12, end_opacity: 13, arc: 14, mark: 15, multi_gradient: 16 };
import { familyStack } from './zenit-dom.mjs';
import { contourLength, decodeUtf8 } from './zenit-memory.mjs';

const LINE_JOINS = ['miter', 'bevel', 'round'];

const css = (c, a = 1) => `rgba(${c >>> 24},${(c >>> 16) & 255},${(c >>> 8) & 255},${(((c & 255) / 255) * a).toFixed(4)})`;

function shapePath(g, radii, x, y, w, h, tl, tr, br, bl, ellipse, inset = 0) {
  w = Math.max(0, w); h = Math.max(0, h);
  g.beginPath();
  if (ellipse) { g.ellipse(x + w / 2, y + h / 2, w / 2, h / 2, 0, 0, Math.PI * 2); return; }
  const m = Math.min(w, h) / 2;
  radii[0] = Math.max(0, Math.min(tl - inset, m));
  radii[1] = Math.max(0, Math.min(tr - inset, m));
  radii[2] = Math.max(0, Math.min(br - inset, m));
  radii[3] = Math.max(0, Math.min(bl - inset, m));
  if (radii[0] === 0 && radii[1] === 0 && radii[2] === 0 && radii[3] === 0) g.rect(x, y, w, h);
  else g.roundRect(x, y, w, h, radii);
}

function makeGradient(g, x, y, w, h, dir) {
  if (dir === 0) return g.createLinearGradient(x, y, x + w, y);
  if (dir === 2) return g.createLinearGradient(x, y, x + w, y + h);
  if (dir === 3) return g.createRadialGradient(x + w / 2, y + h / 2, 0, x + w / 2, y + h / 2, Math.max(w, h) / 2);
  if (dir === 4) return g.createConicGradient(Math.PI, x + w / 2, y + h / 2);
  return g.createLinearGradient(x, y, x, y + h);
}

export class Canvas2dIsland {
  constructor(canvas) {
    this.canvas = canvas;
    this.g = canvas.getContext('2d');
    this.images = new Map();
    this.radii = [0, 0, 0, 0];
    this.alphaStack = [];
  }
  static async requestDevice() { return null; }
  registerImage(id, bitmap) { this.images.set(id, bitmap); }
  destroy() { this.images.clear(); }
  resize(cssW, cssH, dpr) {
    const w = Math.max(1, Math.round(cssW * dpr)), h = Math.max(1, Math.round(cssH * dpr));
    if (this.canvas.width !== w) this.canvas.width = w;
    if (this.canvas.height !== h) this.canvas.height = h;
    this.dpr = dpr; this.cssW = cssW; this.cssH = cssH;
  }

  render(W, F, strs, pts, ox, oy, range) {
    if (typeof ox !== 'number') { oy = ox[1]; ox = ox[0]; } // legacy [x, y] origin
    const { g, radii, alphaStack } = this;
    const start = range?.wordStart ?? 0, end = range?.wordEnd ?? W.length;
    const strStart = range?.strStart ?? 0, strEnd = range?.strEnd ?? strs.length;
    const ptStart = range?.ptStart ?? 0, ptEnd = range?.ptEnd ?? pts.length;
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.clearRect(0, 0, this.canvas.width, this.canvas.height);
    g.setTransform(this.dpr, 0, 0, this.dpr, -ox * this.dpr, -oy * this.dpr);
    let alpha = 1;
    let opacityDepth = 0, clipDepth = 0;
    let i = start;
    while (i < end) {
      const op = W[i];
      switch (op) {
        case OP.rect: {
          const x = F[i + 1], y = F[i + 2], w = F[i + 3], h = F[i + 4];
          const tl = F[i + 6], tr = F[i + 7], br = F[i + 8], bl = F[i + 9];
          const ellipse = W[i + 10] === 1, sw = F[i + 11];
          if (sw > 0) {
            // zenit strokes sit inside the box.
            shapePath(g, radii, x + sw / 2, y + sw / 2, w - sw, h - sw, tl, tr, br, bl, ellipse, sw / 2);
            g.lineWidth = sw; g.strokeStyle = css(W[i + 5], alpha); g.stroke();
          } else {
            shapePath(g, radii, x, y, w, h, tl, tr, br, bl, ellipse);
            g.fillStyle = css(W[i + 5], alpha); g.fill();
          }
          i += 12; break;
        }
        case OP.border4: {
          const x = F[i + 1], y = F[i + 2], w = F[i + 3], h = F[i + 4];
          const tl = F[i + 6], tr = F[i + 7], br = F[i + 8], bl = F[i + 9];
          const t = F[i + 10], rt = F[i + 11], b = F[i + 12], l = F[i + 13];
          g.save();
          shapePath(g, radii, x, y, w, h, tl, tr, br, bl, false);
          g.clip();
          g.beginPath();
          g.rect(x, y, w, h);
          if (w > l + rt && h > t + b) {
            const inset = Math.max(t, rt, b, l);
            radii[0] = Math.max(0, tl - inset); radii[1] = Math.max(0, tr - inset);
            radii[2] = Math.max(0, br - inset); radii[3] = Math.max(0, bl - inset);
            g.roundRect(x + l, y + t, w - l - rt, h - t - b, radii);
          }
          g.fillStyle = css(W[i + 5], alpha); g.fill('evenodd');
          g.restore();
          i += 14; break;
        }
        case OP.shadow: {
          const blur = F[i + 10], sx = F[i + 11], sy = F[i + 12], sp = F[i + 13];
          const x = F[i + 1] - sp, y = F[i + 2] - sp, w = F[i + 3] + 2 * sp, h = F[i + 4] + 2 * sp;
          const tl = F[i + 6], tr = F[i + 7], br = F[i + 8], bl = F[i + 9];
          // Draw the shape far off-canvas and keep only its shadow.
          const far = 100000;
          g.save();
          // Hollow under the body (native shadow_rect, CSS box-shadow): clip to outside it.
          shapePath(g, radii, F[i + 1], F[i + 2], F[i + 3], F[i + 4], tl, tr, br, bl, false);
          g.rect(-1e6, -1e6, 2e6, 2e6);
          g.clip('evenodd');
          g.shadowColor = css(W[i + 5], alpha);
          g.shadowBlur = blur * this.dpr;
          g.shadowOffsetX = (sx + far) * this.dpr; g.shadowOffsetY = sy * this.dpr;
          shapePath(g, radii, x - far, y, w, h, tl, tr, br, bl, false);
          g.fillStyle = '#000'; g.fill();
          g.restore();
          i += 14; break;
        }
        case OP.gradient: {
          const x = F[i + 1], y = F[i + 2], w = F[i + 3], h = F[i + 4];
          if (!(w > 0 && h > 0)) { i += 13; break; }
          const grad = makeGradient(g, x, y, w, h, W[i + 7]);
          grad.addColorStop(0, css(W[i + 5], alpha)); grad.addColorStop(1, css(W[i + 6], alpha));
          shapePath(g, radii, x, y, w, h, F[i + 8], F[i + 9], F[i + 10], F[i + 11], W[i + 12] === 1);
          g.fillStyle = grad; g.fill();
          i += 13; break;
        }
        case OP.mark: i += 2; break;
        case OP.multi_gradient: {
          const x = F[i + 1], y = F[i + 2], w = F[i + 3], h = F[i + 4];
          const dir = W[i + 5], n = W[i + 11];
          if (!(w > 0 && h > 0)) { i += 12 + 2 * n; break; }
          const grad = makeGradient(g, x, y, w, h, dir);
          for (let k = 0; k < n; k++) grad.addColorStop(Math.min(1, Math.max(0, F[i + 13 + 2 * k])), css(W[i + 12 + 2 * k], alpha));
          shapePath(g, radii, x, y, w, h, F[i + 6], F[i + 7], F[i + 8], F[i + 9], W[i + 10] === 1);
          g.fillStyle = grad; g.fill();
          i += 12 + 2 * n; break;
        }
        case OP.text: {
          const text = decodeUtf8(strs, strStart + W[i + 7], W[i + 8], strEnd);
          const flags = W[i + 6];
          g.font = `${flags & 1 ? 'italic ' : ''}${W[i + 5]} ${F[i + 4]}px ${familyStack(flags >>> 16, flags & 2)}`;
          g.textBaseline = 'alphabetic';
          g.fillStyle = css(W[i + 3], alpha);
          g.fillText(text, F[i + 1], F[i + 2]);
          i += 9; break;
        }
        case OP.icon: {
          const d = decodeUtf8(strs, strStart + W[i + 10], W[i + 11], strEnd);
          const x = F[i + 1], y = F[i + 2], w = F[i + 3], h = F[i + 4];
          const vx = F[i + 6], vy = F[i + 7], vw = F[i + 8], vh = F[i + 9];
          const stroke = F[i + 12], fill = W[i + 13], op2 = F[i + 14];
          g.save();
          g.translate(x, y); g.scale(w / vw, h / vh); g.translate(-vx, -vy);
          const p = new Path2D(d);
          const col = css(W[i + 5], alpha * op2);
          if (fill) { g.fillStyle = col; g.fill(p); }
          if (stroke > 0) { g.strokeStyle = col; g.lineWidth = stroke; g.lineCap = 'round'; g.lineJoin = 'round'; g.stroke(p); }
          g.restore();
          i += 15; break;
        }
        case OP.image: {
          const bmp = this.images.get(W[i + 5]);
          if (bmp) {
            const x = F[i + 1], y = F[i + 2], w = F[i + 3], h = F[i + 4], r = F[i + 7];
            g.save();
            if (r > 0) { shapePath(g, radii, x, y, w, h, r, r, r, r, false); g.clip(); }
            g.globalAlpha = alpha * F[i + 8];
            g.drawImage(bmp, x, y, w, h);
            g.restore();
          }
          i += 9; break;
        }
        case OP.path_fill:
        case OP.path_stroke: {
          const px = F[i + 3], py = F[i + 4], off = ptStart + W[i + 5], contours = W[i + 6];
          g.beginPath();
          let k = off;
          for (let ci = 0; ci < contours; ci++) {
            const n = contourLength(pts, k++, ptEnd);
            for (let j = 0; j < n; j++) {
              const x = pts[k + 2 * j] + px, y = pts[k + 2 * j + 1] + py;
              if (j === 0) g.moveTo(x, y); else g.lineTo(x, y);
            }
            k += 2 * n;
          }
          const col = css(W[i + 1], alpha * F[i + 2]);
          if (op === OP.path_fill) { g.fillStyle = col; g.fill(W[i + 7] === 0 ? 'evenodd' : 'nonzero'); i += 8; }
          else {
            g.strokeStyle = col; g.lineWidth = F[i + 7];
            g.lineJoin = LINE_JOINS[W[i + 8]] || 'miter'; g.lineCap = 'round';
            g.stroke(); i += 9;
          }
          break;
        }
        case OP.push_clip: {
          const x = F[i + 1], y = F[i + 2], w = F[i + 3], h = F[i + 4];
          const shape = W[i + 9];
          g.save(); clipDepth++;
          if (shape === 1) shapePath(g, radii, x, y, w, h, F[i + 5], F[i + 6], F[i + 7], F[i + 8], false);
          else shapePath(g, radii, x, y, w, h, 0, 0, 0, 0, shape === 2);
          g.clip();
          i += 10; break;
        }
        case OP.pop_clip: if (clipDepth > 0) { g.restore(); clipDepth--; } i += 1; break;
        case OP.begin_opacity: alphaStack[opacityDepth++] = alpha; alpha *= F[i + 1]; i += 2; break;
        case OP.end_opacity: alpha = opacityDepth ? alphaStack[--opacityDepth] : 1; i += 1; break;
        case OP.arc: {
          const x = F[i + 1], y = F[i + 2], outer = F[i + 3], width = F[i + 4];
          const start = F[i + 5], end = F[i + 6];
          if (outer > 0 && width > 0 && start !== end) {
            const inner = Math.max(0, outer - width);
            g.beginPath();
            g.arc(x, y, outer, start, end, end < start);
            if (inner > 0) g.arc(x, y, inner, end, start, end > start);
            else g.lineTo(x, y);
            g.closePath();
            g.fillStyle = css(W[i + 7], alpha); g.fill();
          }
          i += 8; break;
        }
        default: throw new Error(`zenit canvas2d: bad island opcode ${op} at ${i - start}/${end - start}`);
      }
    }
    while (clipDepth-- > 0) g.restore();
  }
}
