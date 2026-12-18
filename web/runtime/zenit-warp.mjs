// Lens warp of a DOM subtree (StyleExt.content_warp; dom_host.zig Op.warp): the
// native composite (src/render/shaders/composite.metal blend_fragment_main) samples
// the subtree's surface shifted along the contour's normal — `cap` px across the
// rounded ends, `edge` px across the long edges, toward the centre — fading to zero
// from `fade_start` over `fade_width` px inside the contour. Here: the same field
// as an SVG feDisplacementMap on the element (CSS px; 8-bit map, color-interpolation
// sRGB so the map is read as written). Browsers sample the displacement nearest-
// neighbour (native: bilinear), so the displaced rim alone gets a ~1 device px
// blur (masked by the map's B channel); the undisplaced centre stays sharp.
const NS = 'http://www.w3.org/2000/svg';
let defs = null;
const maps = new Map(); // key -> data URL (small LRU)

function ensureDefs() {
  if (defs?.isConnected) return defs;
  const svg = document.createElementNS(NS, 'svg');
  svg.setAttribute('width', '0'); svg.setAttribute('height', '0');
  svg.setAttribute('aria-hidden', 'true');
  svg.style.cssText = 'position:absolute;width:0;height:0;overflow:hidden;pointer-events:none';
  defs = document.createElementNS(NS, 'defs');
  svg.appendChild(defs);
  document.body.appendChild(svg);
  return defs;
}

const smoothstep = (a, b, x) => { const t = Math.min(Math.max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t); };

/** Displacement map: R/G = 0.5 + d / S per channel, d = sample offset (CSS px). */
function warpMap(w, h, radii, cap, edge, fs, fw, dpr, S) {
  const key = [w, h, ...radii, cap, edge, fs, fw, dpr].map((v) => +v.toFixed(3)).join(',');
  let url = maps.get(key);
  if (url) { maps.delete(key); maps.set(key, url); return url; }
  const W = Math.max(1, Math.ceil(w * dpr)), H = Math.max(1, Math.ceil(h * dpr));
  const cv = document.createElement('canvas'); cv.width = W; cv.height = H;
  const g = cv.getContext('2d'), img = g.createImageData(W, H), px = img.data;
  const hx = w / 2, hy = h / 2, ch = Math.max(Math.min(hx, hy), 0.5);
  const fe = fs + Math.max(fw, 0.01);
  for (let y = 0; y < H; y++) {
    const py = (y + 0.5) / dpr - hy;
    for (let x = 0; x < W; x++) {
      const pxl = (x + 0.5) / dpr - hx;
      const rc = pxl < 0 ? (py < 0 ? radii[0] : radii[3]) : (py < 0 ? radii[1] : radii[2]);
      const r = Math.min(rc, ch);
      const qx = Math.abs(pxl) - Math.max(hx, 0.5) + r, qy = Math.abs(py) - Math.max(hy, 0.5) + r;
      const out = Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r;
      const inset = Math.max(-out, 0);
      let dx, dy;
      if (qx > 0 && qy > 0) { const l = Math.hypot(qx, qy); dx = qx / l; dy = qy / l; }
      else if (qx > qy) { dx = 1; dy = 0; } else { dx = 0; dy = 1; }
      if (pxl < 0) dx = -dx;
      if (py < 0) dy = -dy;
      const amount = cap + (edge - cap) * dy * dy;
      const fade = 1 - smoothstep(fs, fe, inset);
      // native: sample = local - dir * amount * fade
      const ox = -dx * amount * fade, oy = -dy * amount * fade;
      const o = (y * W + x) * 4;
      px[o] = Math.round(Math.min(Math.max(0.5 + ox / S, 0), 1) * 255);
      px[o + 1] = Math.round(Math.min(Math.max(0.5 + oy / S, 0), 1) * 255);
      // B: where the field displaces (the soft pass below is masked to it).
      px[o + 2] = Math.round(Math.min(Math.abs(amount) * fade / 1, 1) * 255); px[o + 3] = 255;
    }
  }
  g.putImageData(img, 0, 0);
  url = cv.toDataURL();
  maps.set(key, url);
  if (maps.size > 48) maps.delete(maps.keys().next().value);
  return url;
}

/** Apply (v = [w, h, r_tl, r_tr, r_br, r_bl, cap, edge, fade_start, fade_width]) or clear (v = null). */
export function setWarp(el, id, v) {
  const fid = `zw-warp-${id}`;
  if (!v || !(v[0] > 0 && v[1] > 0)) {
    if (el?._zWarp) { el._zWarp.remove(); el._zWarp = null; el.style.removeProperty('filter'); }
    return;
  }
  if (!el) return;
  const [w, h, r0, r1, r2, r3, cap, edge, fs, fw] = v;
  const S = 2 * Math.max(Math.abs(cap), Math.abs(edge)) + 0.5;
  let f = el._zWarp;
  if (!f) {
    f = document.createElementNS(NS, 'filter');
    f.setAttribute('id', fid);
    f.setAttribute('filterUnits', 'userSpaceOnUse');
    f.setAttribute('primitiveUnits', 'userSpaceOnUse');
    f.setAttribute('color-interpolation-filters', 'sRGB');
    const im = document.createElementNS(NS, 'feImage');
    im.setAttribute('result', 'map'); im.setAttribute('preserveAspectRatio', 'none');
    const dm = document.createElementNS(NS, 'feDisplacementMap');
    dm.setAttribute('in', 'SourceGraphic'); dm.setAttribute('in2', 'map');
    dm.setAttribute('xChannelSelector', 'R'); dm.setAttribute('yChannelSelector', 'G');
    dm.setAttribute('result', 'disp');
    const bl = document.createElementNS(NS, 'feGaussianBlur');
    bl.setAttribute('in', 'disp'); bl.setAttribute('result', 'soft');
    const mk = document.createElementNS(NS, 'feColorMatrix');
    mk.setAttribute('in', 'map'); mk.setAttribute('type', 'matrix'); mk.setAttribute('result', 'mask');
    mk.setAttribute('values', '0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 1 0 0');
    const cin = document.createElementNS(NS, 'feComposite');
    cin.setAttribute('in', 'soft'); cin.setAttribute('in2', 'mask'); cin.setAttribute('operator', 'in'); cin.setAttribute('result', 'rim');
    const cov = document.createElementNS(NS, 'feComposite');
    cov.setAttribute('in', 'rim'); cov.setAttribute('in2', 'disp'); cov.setAttribute('operator', 'over');
    f.append(im, dm, bl, mk, cin, cov);
    f._dm = dm; f._bl = bl;
    ensureDefs().appendChild(f);
    el._zWarp = f;
  }
  for (const n of [f, f.firstChild]) { n.setAttribute('x', '0'); n.setAttribute('y', '0'); n.setAttribute('width', `${w}`); n.setAttribute('height', `${h}`); }
  f.firstChild.setAttribute('href', warpMap(w, h, [r0, r1, r2, r3], cap, edge, fs, fw, devicePixelRatio, S));
  f._dm.setAttribute('scale', `${S}`);
  f._bl.setAttribute('stdDeviation', `${(0.6 / devicePixelRatio).toFixed(3)}`);
  el.style.setProperty('filter', `url(#${fid})`);
}
