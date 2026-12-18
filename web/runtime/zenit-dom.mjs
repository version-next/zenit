// zenit Web DOM host — JS side (M0).
//
// Replays the command buffer produced by src/ui/web/dom_host.zig onto real DOM
// elements, measures text for the wasm layout engine, and forwards input to
// zenit's own Cx handlers. Geometry is authoritative from wasm (every element is
// absolutely positioned at its zenit border box); paint is CSS; text is DOM text.

const SVG_NS = 'http://www.w3.org/2000/svg';
import { setWarp } from './zenit-warp.mjs';
import { decodeUtf8 } from './zenit-memory.mjs';

// FrameMeta and IslandMeta word offsets in src/ui/web/runtime.zig.
const FRAME = { cmds: 0, cmdsLen: 1, strs: 2, strsLen: 3, islands: 4, cursor: 5, caretCount: 6, caret: 7, glass: 11, surface: 12, words: 13 };
const ISLAND = { root: 0, changed: 1, words: 2, wordsLen: 3, strs: 4, strsLen: 5, pts: 6, ptsLen: 7 };

const OP = { create: 1, place: 2, remove: 3, destroy: 4, text: 7, icon: 8, root: 9, island: 11, image: 12, a11y: 14, style: 16, rule: 17, test_id: 18, fade: 19, tag: 20, field: 21, icon_def: 22, scroll: 23, glass: 24, warp: 25 };
// dom_host.zig SemanticTag order.
const TAG_NAMES = ['div', 'button', 'a', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'li', 'nav', 'main', 'dialog', 'p', 'section', 'article', 'form', 'header', 'footer', 'hr', 'span'];
// Native element -> implicit ARIA role (an explicit equal role is redundant).
const IMPLICIT_ROLE = { button: 'button', h1: 'heading', h2: 'heading', h3: 'heading', h4: 'heading', h5: 'heading', h6: 'heading', ul: 'list', li: 'listitem', nav: 'navigation', main: 'main', dialog: 'dialog', p: 'paragraph', section: 'region', article: 'article', form: 'form', header: 'banner', footer: 'contentinfo', hr: 'separator' };
// <a> is a link only with an href (A11yProps.url); without one it is generic, so its
// role=link stays explicit.
const implicitRole = (el) => (el.localName === 'a' ? (el.hasAttribute('href') ? 'link' : '') : IMPLICIT_ROLE[el.localName]);
const TAG_ANCHOR = 9, TAG_TEXT = 1; // indices into TAGS
const TAGS = ['box', 'text', 'image', 'button', 'input', 'scroll', 'list', 'spacer', 'custom', 'anchor'];
const CURSORS = ['', 'default', 'pointer', 'text', 'crosshair', 'move', 'not-allowed', 'grab', 'grabbing',
  'ew-resize', 'ns-resize', 'nwse-resize', 'nesw-resize', 'col-resize', 'row-resize', 'wait', 'progress',
  'help', 'none', 'crosshair', ''];
const WRAP = ['pre', 'pre-wrap', 'pre-wrap', 'pre', 'pre-wrap', 'pre-wrap', 'pre-wrap'];
const ALIGN = ['start', 'center', 'end'];
// KeyboardEvent.code -> zenit KeyCode (macOS virtual key numbering).
const KEYS = {
  KeyA: 0, KeyS: 1, KeyD: 2, KeyF: 3, KeyH: 4, KeyG: 5, KeyZ: 6, KeyX: 7, KeyC: 8, KeyV: 9, KeyB: 11, KeyQ: 12,
  KeyW: 13, KeyE: 14, KeyR: 15, KeyY: 16, KeyT: 17, KeyO: 31, KeyU: 32, KeyI: 34, KeyP: 35, KeyL: 37, KeyJ: 38,
  KeyK: 40, KeyN: 45, KeyM: 46, Digit1: 18, Digit2: 19, Digit3: 20, Digit4: 21, Digit5: 23, Digit6: 22,
  Digit7: 26, Digit8: 28, Digit9: 25, Digit0: 29, Enter: 36, NumpadEnter: 36, Tab: 48, Space: 49, Backspace: 51,
  Escape: 53, Delete: 117, ArrowLeft: 123, ArrowRight: 124, ArrowDown: 125, ArrowUp: 126, ShiftLeft: 56,
  ShiftRight: 60, ControlLeft: 59, ControlRight: 62, AltLeft: 58, AltRight: 61, MetaLeft: 55, MetaRight: 54,
  Slash: 44, Minus: 27, Equal: 24, BracketLeft: 33, BracketRight: 30, Period: 47, Comma: 43, Semicolon: 41,
  Quote: 39, Backslash: 42, Backquote: 50, Home: 115, End: 119, PageUp: 116, PageDown: 121, Insert: 114,
  F1: 122, F2: 120, F3: 99, F4: 118, F5: 96, F6: 97, F7: 98, F8: 100, F9: 101, F10: 109, F11: 103,
};

// system-ui first: on macOS Chrome resolves it through CoreText's system UI cascade
// (SF + .PingFangUITextSC, ideographs 0.992em) exactly like the native renderer;
// -apple-system falls back to plain PingFang SC (1em) and wraps CJK differently.
// "zenit-cjk": CJK at the native UI cascade's metrics (loadCjkFace).
export const FONT_FAMILY = '"zenit-cjk", system-ui, -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Segoe UI", sans-serif';
export const MONO_FAMILY = '"SF Mono", Menlo, Consolas, "Liberation Mono", monospace';

const rgba = (c) => c === 0 ? 'transparent' : `rgba(${c >>> 24},${(c >>> 16) & 255},${(c >>> 8) & 255},${((c & 255) / 255).toFixed(3)})`;
/// Font family names registered by the app (FontRegistry.intern -> id).
export const fontFamilies = new Map();
export const familyStack = (fam, mono) => {
  const name = fam ? fontFamilies.get(fam) : null;
  const base = mono ? MONO_FAMILY : FONT_FAMILY;
  return name ? `"${name}", ${base}` : base;
};
const fontOf = (size, weight, italic, mono, fam = 0) => `${italic ? 'italic ' : ''}${weight} ${size}px ${familyStack(fam, mono)}`;

// Font picker catalog for the web: probe a curated list of families with
// document.fonts.check (synchronous; Local Font Access would need a prompt).
// class: 1 serif 2 sans 3 script 4 display 5 monospace 6 symbolic
const FONT_CANDIDATES = [
  ['SF Pro Text', 2], ['SF Pro Display', 2], ['SF Pro Rounded', 2], ['Helvetica Neue', 2], ['Helvetica', 2], ['Arial', 2], ['Avenir', 2], ['Avenir Next', 2],
  ['Futura', 2], ['Gill Sans', 2], ['Optima', 2], ['Verdana', 2], ['Tahoma', 2], ['Trebuchet MS', 2], ['Segoe UI', 2], ['Roboto', 2], ['Inter', 2], ['Noto Sans', 2],
  ['Open Sans', 2], ['Lato', 2], ['Montserrat', 2], ['Ubuntu', 2], ['Cantarell', 2], ['DejaVu Sans', 2], ['Liberation Sans', 2],
  ['New York', 1], ['Times New Roman', 1], ['Times', 1], ['Georgia', 1], ['Palatino', 1], ['Baskerville', 1], ['Didot', 1], ['Hoefler Text', 1], ['Charter', 1],
  ['Iowan Old Style', 1], ['Cochin', 1], ['Garamond', 1], ['Cambria', 1], ['Noto Serif', 1], ['Lora', 1], ['Merriweather', 1], ['DejaVu Serif', 1],
  ['Zapfino', 3], ['Snell Roundhand', 3], ['Brush Script MT', 3], ['Apple Chancery', 3], ['Savoye LET', 3], ['Comic Sans MS', 3],
  ['Impact', 4], ['Chalkboard', 4], ['Chalkduster', 4], ['Marker Felt', 4], ['Copperplate', 4], ['Papyrus', 4], ['Rockwell', 4], ['American Typewriter', 4],
  ['SF Mono', 5], ['Menlo', 5], ['Monaco', 5], ['Courier New', 5], ['Courier', 5], ['Consolas', 5], ['JetBrains Mono', 5], ['Fira Code', 5], ['Source Code Pro', 5], ['DejaVu Sans Mono', 5],
  ['PingFang SC', 2], ['PingFang TC', 2], ['Hiragino Sans', 2], ['Hiragino Sans GB', 2], ['Songti SC', 1], ['Kaiti SC', 3], ['Heiti SC', 2], ['STHeiti', 2],
  ['Microsoft YaHei', 2], ['SimSun', 1], ['Noto Sans CJK SC', 2], ['Noto Serif CJK SC', 1], ['Apple SD Gothic Neo', 2], ['Malgun Gothic', 2],
  ['Apple Symbols', 6], ['Wingdings', 6], ['Webdings', 6], ['Zapf Dingbats', 6], ['Symbol', 6],
];
let fontCatalogCache = null;
function fontCatalogText() {
  if (fontCatalogCache) return fontCatalogCache;
  const have = (name) => { try { return document.fonts.check(`12px "${name}"`); } catch { return false; } };
  // document.fonts.check reports true for unknown families when nothing needs
  // loading, so confirm with a width probe against two generic fallbacks.
  const c = new OffscreenCanvas(1, 1).getContext('2d');
  const probe = 'mmmmmmmmmmlli 永字八法 0123';
  const widthWith = (stack) => { c.font = `32px ${stack}`; return c.measureText(probe).width; };
  const base = [widthWith('monospace'), widthWith('serif'), widthWith('sans-serif')];
  const installed = ([name]) => have(name) && ['monospace', 'serif', 'sans-serif'].some((g, i) => Math.abs(widthWith(`"${name}", ${g}`) - base[i]) > 0.01);
  fontCatalogCache = FONT_CANDIDATES.filter(installed).map(([n, k]) => `${n}\t${k}`).join('\n');
  return fontCatalogCache;
}

/// Textures uploaded by the app (zenit_app ImageRenderer.loadTexture): id -> { w, h, bitmap, url }.
export const textures = new Map();
const textureWaiters = new Set();
let nextTexture = 1;

let resetInstalled = null;
/// Atomic rules first seen at runtime (values only known while running).
export const atomSheet = new CSSStyleSheet();
/// Install zenit-reset.css (once per document) before the first frame, so UA
/// defaults never leak into the mirrored tree. Constructable stylesheet: no FOUC.
/// "zenit-cjk" (macOS): the native renderer takes CJK from CoreText's system UI cascade
/// (.PingFangUITextSC: ideographs 12.8988/13 em, punctuation measured at half width).
/// Chrome only uses that cascade when system-ui is the primary font, so CJK gets its own
/// face: PingFang SC scaled by the same ratio (size-adjust), with "halt" half-width
/// punctuation. Registered through the FontFace API so the DOM and canvas measureText
/// both see it before the first frame.
const CJK_RANGE = 'U+3000-303F, U+3400-4DBF, U+4E00-9FFF, U+F900-FAFF, U+FE30-FE4F, U+FF00-FFEF';
const CJK_SIZE_ADJUST = `${(12.898832684824903 / 13 * 100).toFixed(4)}%`;
let cjkLoaded = null;
function loadCjkFace(doc) {
  if (cjkLoaded) return cjkLoaded;
  const faces = [[100, 'Ultralight'], [200, 'Thin'], [300, 'Light'], [400, 'Regular'], [500, 'Medium'], [600, 'Semibold'], [700, 'Semibold'], [800, 'Semibold'], [900, 'Semibold']]
    .map(([w, ps]) => new FontFace('zenit-cjk', `local("PingFangSC-${ps}")`, { weight: String(w), unicodeRange: CJK_RANGE, sizeAdjust: CJK_SIZE_ADJUST }));
  cjkLoaded = Promise.all(faces.map((f) => f.load().then((ff) => { doc.fonts.add(ff); }).catch(() => {})));
  return cjkLoaded;
}

export function installReset(doc = document) {
  loadCjkFace(doc);
  if (!resetInstalled) {
    // reset (zero-specificity :where rules) + build-time atomic classes, then the
    // runtime sheet that receives atoms first seen at runtime (OP.rule).
    const load = (name) => fetch(new URL(name, import.meta.url)).then((r) => (r.ok ? r.text() : ''));
    resetInstalled = Promise.all([load('./zenit-reset.css'), load('./zenit-atoms.css')]).then(([reset, atoms]) => {
      const sheets = [reset, atoms].map((css) => { const sh = new CSSStyleSheet(); sh.replaceSync(css); return sh; });
      doc.adoptedStyleSheets = [...doc.adoptedStyleSheets, ...sheets, atomSheet];
    });
  }
  return resetInstalled;
}

// ---- persistent filesystem (std.Io VFS <-> IndexedDB) ----
// The wasm keeps the whole tree in memory (src/ui/web/vfs.zig). Before zw_init
// the runtime imports every persisted entry; afterwards it pulls the dirty-path
// set after frames (debounced) and on pagehide/hidden, writing one IndexedDB
// record per path: key = absolute path, value = { kind: 1 file | 2 dir, mtime, data }.
const VFS_STORE = 'files';
const VFS_DEBOUNCE_MS = 300;
const VFS_MAX_DELAY_MS = 2000;
const idbDone = (r) => new Promise((res, rej) => { r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error); });
const txDone = (tx) => new Promise((res, rej) => { tx.oncomplete = () => res(); tx.onerror = () => rej(tx.error); tx.onabort = () => rej(tx.error); });
export function defaultStorageName(loc = location) {
  return 'zenit:' + loc.pathname.replace(/index\.html$/, '');
}

async function attachVfs(ex, u8, enc, dec, storage) {
  if (!ex.zw_vfs_take) return null; // built without a filesystem (wasm32-freestanding)
  const name = storage === undefined ? defaultStorageName() : storage;
  let db = null;
  if (name !== null && typeof indexedDB !== 'undefined') {
    try {
      const open = indexedDB.open(name, 1);
      open.onupgradeneeded = () => open.result.createObjectStore(VFS_STORE);
      db = await idbDone(open);
      const store = db.transaction(VFS_STORE, 'readonly').objectStore(VFS_STORE);
      const [keys, values] = await Promise.all([idbDone(store.getAllKeys()), idbDone(store.getAll())]);
      const order = keys.map((_, i) => i).sort((a, b) => (keys[a] < keys[b] ? -1 : keys[a] > keys[b] ? 1 : 0));
      for (const i of order) {
        const v = values[i];
        if (!v || (v.kind !== 1 && v.kind !== 2)) continue;
        const path = enc.encode(String(keys[i]));
        const data = v.kind === 1 && v.data ? new Uint8Array(v.data) : new Uint8Array(0);
        const pp = ex.zw_vfs_alloc(path.length);
        const dp = data.length ? ex.zw_vfs_alloc(data.length) : 0;
        if (!pp || (data.length && !dp)) { console.warn('[zenit] vfs import: out of memory at', keys[i]); break; }
        u8(pp, path.length).set(path);
        if (data.length) u8(dp, data.length).set(data);
        ex.zw_vfs_import(v.kind, pp, path.length, dp, data.length, +v.mtime || 0);
        ex.zw_vfs_free(pp, path.length);
      }
    } catch (e) {
      console.warn('[zenit] IndexedDB unavailable, files stay in memory:', e);
      db = null;
    }
  }
  let timer = 0, firstDirty = 0, pending = Promise.resolve();
  function collect() {
    const n = ex.zw_vfs_take();
    const out = [];
    for (let i = 0; i < n; i++) {
      const dv = new DataView(ex.memory.buffer, ex.zw_vfs_entry(i), 32);
      const kind = dv.getUint32(8, true);
      out.push({
        path: dec.decode(u8(dv.getUint32(0, true), dv.getUint32(4, true))),
        kind,
        data: kind === 1 ? u8(dv.getUint32(12, true), dv.getUint32(16, true)).slice() : null,
        mtime: dv.getFloat64(24, true),
      });
    }
    ex.zw_vfs_release();
    return out;
  }
  // Collects synchronously (the snapshot is the state right now); IndexedDB
  // applies readwrite transactions on one store in creation order.
  function flush() {
    clearTimeout(timer); timer = 0; firstDirty = 0;
    const items = collect();
    if (!db || !items.length) return pending;
    const tx = db.transaction(VFS_STORE, 'readwrite');
    const store = tx.objectStore(VFS_STORE);
    for (const it of items) {
      if (it.kind === 0) store.delete(it.path);
      else store.put(it.kind === 1 ? { kind: 1, mtime: it.mtime, data: it.data } : { kind: 2, mtime: it.mtime }, it.path);
    }
    const done = txDone(tx).catch((e) => console.warn('[zenit] vfs persist failed:', e));
    pending = pending.then(() => done);
    return pending;
  }
  function check() {
    if (!ex.zw_vfs_dirty_count()) return;
    if (!db) { collect(); return; } // memory only: just drain the dirty set
    const now = performance.now();
    if (!firstDirty) firstDirty = now;
    clearTimeout(timer);
    timer = setTimeout(flush, now - firstDirty > VFS_MAX_DELAY_MS ? 0 : VFS_DEBOUNCE_MS);
  }
  addEventListener('pagehide', () => flush());
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') flush(); });
  return { storage: db ? name : null, check, flush };
}

export async function startZenit({ wasm, container, dark = false, stats = null, renderer = 'webgpu', surface, storage = undefined, layout = new URLSearchParams(globalThis.location?.search || '').get('layout') || 'css',
  // Glass tier: 'webgpu' (zenit's glass pipeline, zenit-glass-live.mjs), 'css' (backdrop-filter only), 'fixture' (P1 traces).
  glass: glassTier = new URLSearchParams(globalThis.location?.search || '').get('glass') || 'webgpu' }) {
  await installReset(container.ownerDocument);
  await loadCjkFace(container.ownerDocument);
  const querySurface = new URLSearchParams(globalThis.location?.search || '').get('surface');
  if (querySurface === 'canvas' || querySurface === 'dom') surface = querySurface;
  const canvasSurface = () => ex.zw_surface_mode?.() === 1;
  // Font families as custom properties: text atoms say font-family:var(--zf-<id>)
  // (--zfm-<id> monospace), so the class is static while stacks stay runtime.
  function setFontVars(id) {
    container.style.setProperty(`--zf-${id}`, familyStack(id, false));
    container.style.setProperty(`--zfm-${id}`, familyStack(id, true));
  }
  setFontVars(0);
  const dec = new TextDecoder();
  const enc = new TextEncoder();
  let ex = null;
  let memBuffer, memU8, memU32, memF32, metaU32, metaF32, hitBufView, caretView;
  function refreshMemory() {
    const buffer = ex.memory.buffer;
    if (buffer === memBuffer) return;
    memBuffer = buffer;
    memU8 = new Uint8Array(buffer);
    memU32 = new Uint32Array(buffer);
    memF32 = new Float32Array(buffer);
    const meta = ex.zw_frame_meta_ptr() >>> 2;
    metaU32 = memU32.subarray(meta, meta + FRAME.words);
    metaF32 = memF32.subarray(meta, meta + FRAME.words);
    caretView = metaF32.subarray(FRAME.caret, FRAME.caret + 4);
    const hit = ex.zw_hit_buf() >>> 2;
    hitBufView = memU32.subarray(hit, hit + 32);
  }
  const u8 = (p, n) => { refreshMemory(); p >>>= 0; return memU8.subarray(p, p + n); };
  const readText = (p, n) => { refreshMemory(); return decodeUtf8(memU8, p >>> 0, n); };
  const measureCtx = new OffscreenCanvas(1, 1).getContext('2d');
  let lastFont = '';
  const measureCache = new Map();
  // macOS: the native renderer measures CJK punctuation at CoreText's half width
  // (0.506em; ideographs come from the system UI cascade, 0.992em). The host renders
  // CJK from "zenit-cjk" (loadCjkFace) with "halt". Canvas measureText has no font features, so the saving of every
  // punctuation mark is measured once through the DOM and subtracted: zenit wraps with
  // the widths the browser renders.
  const haltOn = /Mac/.test(navigator.platform || navigator.userAgent);
  const CJK_PUNCT_RE = /[\u3001-\u3003\u3008-\u3011\u3014-\u301f\uff01-\uff0f\uff1a-\uff1f\uff3b-\uff3d\uff5b-\uff65\u2018\u2019\u201c\u201d]/;
  const haltTables = new Map();
  function haltTable(mono) {
    const stack = familyStack(0, mono);
    let t = haltTables.get(stack);
    if (t) return t;
    t = new Map();
    const probe = document.createElement('span');
    // space-all: Chrome's default text-spacing-trim already narrows *adjacent* punctuation,
    // which would hide the saving in a repeated-character probe.
    probe.style.cssText = `position:absolute;visibility:hidden;white-space:pre;text-spacing-trim:space-all;font:400 100px ${stack};`;
    document.body.appendChild(probe);
    for (let cp = 0x2018; cp <= 0xff65; cp++) {
      const ch = String.fromCharCode(cp);
      if (!CJK_PUNCT_RE.test(ch)) continue;
      probe.textContent = ch.repeat(10);
      probe.style.fontFeatureSettings = 'normal';
      const w0 = probe.getBoundingClientRect().width;
      probe.style.fontFeatureSettings = '"halt"';
      const w1 = probe.getBoundingClientRect().width;
      if (w0 - w1 > 0.5) t.set(ch, (w0 - w1) / 1000);
      if (cp === 0x201d) cp = 0x3000;
    }
    probe.remove();
    haltTables.set(stack, t);
    return t;
  }
  function haltSaving(s, size, mono) {
    const t = haltTable(mono);
    let saved = 0;
    for (const ch of s) { const d = t.get(ch); if (d) saved += d; }
    return saved * size;
  }

  // Minimal WASI preview1 for std paths an app may reach on wasm32-wasi (process
  // args/env, exit): no args, empty environment, exit = a thrown error.
  const wasi = {
    args_sizes_get: (argc, bufSize) => { const v = new DataView(ex.memory.buffer); v.setUint32(argc, 0, true); v.setUint32(bufSize, 0, true); return 0; },
    args_get: () => 0,
    environ_sizes_get: (cnt, bufSize) => { const v = new DataView(ex.memory.buffer); v.setUint32(cnt, 0, true); v.setUint32(bufSize, 0, true); return 0; },
    environ_get: () => 0,
    proc_exit: (code) => { throw new Error(`zenit: wasm proc_exit(${code})`); },
  };
  const imports = {
    wasi_snapshot_preview1: wasi,
    zenit: {
      now_ns: () => BigInt(Math.round(performance.now() * 1e6)),
      real_ns: () => BigInt(Date.now()) * 1000000n,
      panic_msg: (p, n) => console.error('[zenit panic]', dec.decode(u8(p, n))),
      request_frame: () => schedule(),
      font_family: (id, p, n) => { fontFamilies.set(id, dec.decode(u8(p, n))); measureCache.clear(); setFontVars(id); },
      load_encoded_texture: (p, n) => {
        const id = nextTexture++;
        const bytes = new Uint8Array(n); bytes.set(u8(p, n));
        const entry = { w: 0, h: 0, bitmap: null, url: null };
        textures.set(id, entry);
        const blob = new Blob([bytes]);
        createImageBitmap(blob).then((bmp) => {
          entry.bitmap = bmp; entry.w = bmp.width; entry.h = bmp.height;
          entry.url = URL.createObjectURL(blob);
          for (const fn of textureWaiters) fn(id, entry);
          schedule();
        }).catch((e) => console.error('[zenit] image decode failed', e));
        return id;
      },
      font_catalog: (p, cap) => {
        const out = enc.encode(fontCatalogText());
        const n = Math.min(out.length, cap);
        u8(p, n).set(out.subarray(0, n));
        return n;
      },
      utc_offset_minutes: (t) => -new Date(t * 1000).getTimezoneOffset(),
      download_file: (np, nn, mp, mn, p, n) => {
        const name = dec.decode(u8(np, nn)), mime = dec.decode(u8(mp, mn));
        const data = new Uint8Array(n); data.set(u8(p, n));
        const url = URL.createObjectURL(new Blob([data], { type: mime || 'application/octet-stream' }));
        const a = document.createElement('a');
        a.href = url; a.download = name; a.style.display = 'none';
        document.body.appendChild(a); a.click(); a.remove();
        setTimeout(() => URL.revokeObjectURL(url), 30000);
        window.dispatchEvent(new CustomEvent('zenit-download', { detail: { name, mime, size: n } }));
      },
      open_file_picker: (p, n, multiple) => {
        const input = document.createElement('input');
        input.type = 'file'; input.accept = dec.decode(u8(p, n)); input.multiple = !!multiple;
        input.style.display = 'none';
        input.addEventListener('change', () => {
          const r = container.getBoundingClientRect();
          deliverFiles([...input.files], r.width / 2, r.height / 2, '/tmp/picked/').finally(() => input.remove());
        });
        document.body.appendChild(input);
        input.click();
      },
      load_texture: (p, n, w, h) => {
        const id = nextTexture++;
        const data = new Uint8ClampedArray(n); data.set(u8(p, n));
        const entry = { w, h, bitmap: null, url: null };
        textures.set(id, entry);
        createImageBitmap(new ImageData(data, w, h)).then((bmp) => {
          entry.bitmap = bmp;
          const c = new OffscreenCanvas(w, h); c.getContext('2d').drawImage(bmp, 0, 0);
          return c.convertToBlob();
        }).then((blob) => {
          entry.url = URL.createObjectURL(blob);
          for (const fn of textureWaiters) fn(id, entry);
        }).catch((e) => console.error('[zenit] texture upload failed', e));
        return id;
      },
      clipboard_write: (p, n) => { const t = dec.decode(u8(p, n)); navigator.clipboard?.writeText(t).catch(() => {}); },
      console_log: (p, n) => console.log('[zenit]', dec.decode(u8(p, n))),
      random_bytes: (p, n) => { crypto.getRandomValues(u8(p, n)); },
      measure_text: (p, n, size, weight, italic, mono) => measureString(readText(p, n), size, weight, italic, mono),
    },
  };
  function measureString(s, size, weight, italic, mono) {
    {
        const font = fontOf(size, weight, italic, mono);
        const key = font + '\u0000' + s;
        let w = measureCache.get(key);
        if (w === undefined) {
          if (font !== lastFont) { measureCtx.font = font; lastFont = font; }
          w = measureCtx.measureText(s).width;
          if (haltOn && CJK_PUNCT_RE.test(s)) w -= haltSaving(s, size, mono);
          if (measureCache.size > 50000) measureCache.clear();
          measureCache.set(key, w);
        }
        if (measureLog) measureLog.push([s, size, w]);
        return w;
    }
  }
  let measureLog = null;
  const module = typeof wasm === 'string' ? await WebAssembly.compileStreaming(fetch(wasm)) : await WebAssembly.compile(wasm);
  ({ exports: ex } = await WebAssembly.instantiate(module, imports));
  // Load persisted files before the app's first std.Io call (zw_init/mount).
  const vfs = await attachVfs(ex, u8, enc, dec, storage);

  // ---- DOM mirror ----
  const els = new Map();
  let rootEl = null;
  if (getComputedStyle(container).position === 'static') container.style.position = 'relative';
  container.style.overflow = 'hidden';
  container.style.outline = 'none';
  container.dataset.zenitHost = 'dom';
  if (/Mac/.test(navigator.platform || navigator.userAgent)) container.dataset.platform = 'mac';


  // ---- Native form controls (dom_host syncField) ----
  // zenit Input/Textarea are real <input>/<textarea>: the browser owns caret, selection,
  // IME, spellcheck, autofill, undo and the context menu. Edits go back through the
  // node's a11y editable-text contract (zw_field_*), offsets in UTF-8 bytes.
  const u8len = (s) => enc.encode(s).length;
  const byteToU16 = (s, b) => { let n = 0, i = 0; for (const ch of s) { if (n >= b) break; n += u8len(ch); i += ch.length; } return i; };
  const u16ToByte = (s, i) => u8len(s.slice(0, i));
  function fieldSend(f) {
    if (!f.isConnected) return;
    const v = f.value, bytes = enc.encode(v);
    const p = ex.zw_field_buf(bytes.length);
    if (!p && bytes.length) return;
    if (bytes.length) u8(p, bytes.length).set(bytes);
    ex.zw_field_input(f._zId, bytes.length, u16ToByte(v, f.selectionStart ?? 0), u16ToByte(v, f.selectionEnd ?? 0));
    f._zSent = v;
    schedule();
  }
  function fieldSelect(f) {
    if (!f.isConnected || f._zComposing) return;
    const v = f.value;
    ex.zw_field_select(f._zId, u16ToByte(v, f.selectionStart ?? 0), u16ToByte(v, f.selectionEnd ?? 0));
    schedule();
  }
  // Keys zenit acts on even while the browser edits (submit, cancel, focus traversal,
  // list navigation); everything else stays native.
  const FIELD_KEYS = new Set(['Enter', 'Escape', 'Tab', 'ArrowUp', 'ArrowDown']);
  // The browser scrolls an <input>/<textarea>'s text; zenit's Input/Textarea follows, so
  // its overflow fades show on the edges the text actually runs past.
  function fieldScroll(f) {
    if (!f.isConnected) return;
    const multi = f.localName === 'textarea';
    const v = multi ? f.scrollTop : f.scrollLeft;
    if (f._zSl === v) return;
    f._zSl = v;
    ex.zw_field_scroll(f._zId, multi ? 0 : v, multi ? v : 0);
    schedule();
  }
  function makeField(id, multiline) {
    const f = document.createElement(multiline ? 'textarea' : 'input');
    f.className = 'z-field';
    f._zId = id;
    // zenit's Input has no spellchecker (native parity); the browser's squiggles would be
    // the only web-only ink in the control.
    f.spellcheck = false;
    if (!multiline) f.type = 'text';
    f.addEventListener('compositionstart', () => { f._zComposing = true; });
    f.addEventListener('compositionend', () => { f._zComposing = false; fieldSend(f); });
    f.addEventListener('input', (e) => { if (!e.isComposing && !f._zComposing) fieldSend(f); fieldScroll(f); });
    f.addEventListener('select', () => fieldSelect(f));
    f.addEventListener('scroll', () => fieldScroll(f));
    f.addEventListener('keyup', () => { fieldSelect(f); fieldScroll(f); });
    f.addEventListener('mouseup', () => { fieldSelect(f); fieldScroll(f); });
    f.addEventListener('focus', () => { ex.zw_field_focus(id, 1); schedule(); });
    // The browser rewinds an <input> on blur, as zenit does (an unfocused field shows its start).
    f.addEventListener('blur', () => { ex.zw_field_focus(id, 0); schedule(); requestAnimationFrame(() => fieldScroll(f)); });
    f.addEventListener('keydown', (e) => {
      ex.zw_field_key_modality(); // any key (shortcuts too) shows focus-visible, like zenit's key path
      if (e.isComposing || f._zComposing || e.keyCode === 229) return;
      if (!FIELD_KEYS.has(e.key) || (multiline && e.key === 'Enter')) return;
      if (multiline && (e.key === 'ArrowUp' || e.key === 'ArrowDown')) return;
      const code = KEYS[e.code];
      if (code !== undefined) { ex.zw_key(true, code, mods(e)); ex.zw_key(false, code, mods(e)); }
      if (e.key === 'Tab') e.preventDefault(); // zenit owns focus traversal
      schedule();
    });
    return f;
  }
  function syncField(id, wire) {
    const el = els.get(id);
    if (!el) return;
    let f = el._zField;
    if (!wire) {
      if (f) { f.remove(); el._zField = null; el.removeAttribute('data-z-has-field'); el._zEditArea?.removeAttribute('data-z-edit-area'); el._zEditArea = null; el._zFieldHost?.removeAttribute('data-z-field-host'); el._zFieldHost = null; }
      return;
    }
    const [kind, value, ph, s0, s1, flags = '', size, weight, fam, color, phColor, pt, pr, pb, pl, lh, areaId, ax, ay, aw, ah, hostId, zScrollY] = wire.split('\x1f');
    const multiline = kind === '1';
    if (f && (f.localName === 'textarea') !== multiline) { f.remove(); f = null; }
    if (!f) { f = el._zField = makeField(id, multiline); el.setAttribute('data-z-has-field', ''); }
    // Single-line: inside the clipping surface, in the display text's place and under the
    // surface's overflow-fade layer. Multi-line: over the edit area from the root.
    const host = (+hostId && els.get(+hostId)) || el;
    if (el._zFieldHost !== host) { el._zFieldHost?.removeAttribute('data-z-field-host'); if (host !== el) host.setAttribute('data-z-field-host', ''); el._zFieldHost = host; }
    const fade = host._zFade && host._zFade.parentNode === host ? host._zFade : null;
    if (f.parentNode !== host || (fade ? f.nextSibling !== fade : host.lastChild !== f)) host.insertBefore(f, fade);
    const st = f.style;
    if (size) {
      st.fontSize = size + 'px'; st.fontWeight = weight; st.fontFamily = fam; st.color = color;
      st.setProperty('--z-ph', phColor); st.lineHeight = lh + 'px';
      st.padding = `${pt}px ${pr}px ${pb}px ${pl}px`;
      // Cover only the edit area; adornments (icons, prefix/suffix) stay visible.
      st.left = ax + 'px'; st.top = ay + 'px'; st.width = aw + 'px'; st.height = ah + 'px';
    }
    const area = +areaId ? els.get(+areaId) : null;
    if (el._zEditArea !== area) {
      el._zEditArea?.removeAttribute('data-z-edit-area');
      area?.setAttribute('data-z-edit-area', '');
      el._zEditArea = area;
    }
    f.placeholder = ph;
    f.disabled = flags.includes('d');
    f.readOnly = flags.includes('r');
    // zenit -> DOM: programmatic value changes (clear button, reset); never fight the
    // user's typing or an IME composition.
    if (!f._zComposing && f.value !== value && f._zSent !== value) {
      f.value = value;
      f._zSent = value;
    } else if (f._zSent === value && f.value === value) f._zSent = undefined;
    // zenit scrolled the list itself (its thumb dragged): the native field follows.
    if (multiline && zScrollY !== undefined && Math.abs(+zScrollY - f.scrollTop) > 1 && Math.abs(+zScrollY - (f._zSl ?? -1)) > 1) {
      f.scrollTop = +zScrollY;
      f._zSl = f.scrollTop;
    }
    const focused = document.activeElement === f;
    if (!focused) {
      const a = byteToU16(f.value, +s0 || 0), b = byteToU16(f.value, +s1 || 0);
      if (f.selectionStart !== a || f.selectionEnd !== b) { try { f.setSelectionRange(a, b); } catch {} }
    }
    // zenit focus (Tab traversal, autofocus, click on the shell) moves DOM focus.
    if (flags.includes('f') && !focused) f.focus({ preventScroll: true });
    else if (!flags.includes('f') && focused) focusIme();
  }

  // ---- Native scrollers and their rails ----
  // A ScrollArea is an overflow:auto element; its overlay scrollbar (thumbs, tracks) must
  // not scroll with the content, so those children live in a rail: a non-scrolling
  // sibling laid over the scroller's padding box (same coordinates the host writes).
  const scrollers = new Set();
  const railOf = (sc) => {
    if (!sc._zRail) {
      const r = document.createElement('div');
      r.className = 'z-scroll-rail';
      r._zScroller = sc;
      sc._zRail = r;
    }
    return sc._zRail;
  };
  const syncRail = (sc) => {
    const r = sc._zRail;
    if (!r) return;
    if (!sc.isConnected || !sc.parentNode) { r.remove(); return; }
    if (r.previousSibling !== sc) sc.after(r);
    const op = sc.offsetParent;
    if (!op) { r.style.display = 'none'; return; }
    r.style.display = '';
    // Padding box of the scroller in the rail's containing block (the scroller's
    // offsetParent: same parent chain), subpixel exact, that block's own scroll included.
    const a = sc.getBoundingClientRect(), b = op.getBoundingClientRect();
    r.style.left = `${a.left - b.left - op.clientLeft + op.scrollLeft + sc.clientLeft}px`;
    r.style.top = `${a.top - b.top - op.clientTop + op.scrollTop + sc.clientTop}px`;
    r.style.width = `${sc.clientWidth}px`;
    r.style.height = `${sc.clientHeight}px`;
  };
  const dropScroller = (sc) => { scrollers.delete(sc); sc._zRail?.remove(); };

  const warpArgs = new Array(10);
  function apply() {
    const len = metaU32[FRAME.cmdsLen];
    if (len === 0) return 0;
    let c = memU32, fl = memF32;
    const start = metaU32[FRAME.cmds] >>> 2, end = start + len;
    const strBase = metaU32[FRAME.strs], strEnd = strBase + metaU32[FRAME.strsLen];
    const str = (off, n) => decodeUtf8(memU8, strBase + off, n, strEnd);
    const scrolls = [];
    let i = start;
    while (i < end) {
      // Native focus/blur can synchronously call back into wasm and grow memory.
      if (c.byteLength === 0) { refreshMemory(); c = memU32; fl = memF32; }
      switch (c[i]) {
        case OP.create: {
          // A control-flow anchor only marks a position among its siblings (the `before`
          // of later places): a comment node, not an element (no box, no style, not a
          // child of anything's content model). It never receives another op but
          // place / remove / destroy.
          if (c[i + 2] === TAG_ANCHOR) { els.set(c[i + 1], document.createComment('')); i += 3; break; }
          // Text runs are phrasing content (dom_host SemanticTag.initial); every other
          // node starts as a <div> and OP.tag swaps in its semantic element.
          const el = document.createElement(c[i + 2] === TAG_TEXT ? 'span' : 'div');
          el._zBase = el.className = 'z-' + TAGS[c[i + 2]];
          el.dataset.zid = c[i + 1];
          els.set(c[i + 1], el);
          i += 3; break;
        }
        case OP.place: {
          const el = els.get(c[i + 1]);
          let parent = els.get(c[i + 2]);
          if (parent && parent.nodeType !== 1) parent = null; // an anchor holds nothing
          let into = parent;
          // A scroller's non-content children (scrollbar parts) go to its rail.
          if (parent && parent._zContent && c[i + 1] !== parent._zContent) into = railOf(parent);
          const before = c[i + 3] ? els.get(c[i + 3]) : null;
          if (el && into) into.insertBefore(el, before && before.parentNode === into ? before : null);
          // A glass layer travels with its element, right before it (under its background).
          if (el?._zGlassLayer && el.parentNode) el.parentNode.insertBefore(el._zGlassLayer, el);
          i += 4; break;
        }
        case OP.remove: { const el = els.get(c[i + 1]); if (el) { el.remove(); el._zRail?.remove(); el._zGlassLayer?.remove(); } i += 2; break; }
        case OP.destroy: {
          const id = c[i + 1], el = els.get(id);
          if (el) {
            setIsland(id, 0);
            setWarp(el, id, null);
            el.remove(); dropScroller(el); el._zGlassLayer?.remove();
            glass.delete(id); els.delete(id);
          }
          i += 2; break;
        }
        case OP.island: {
          setIsland(c[i + 1], c[i + 2]);
          i += 3; break;
        }
        case OP.glass: {
          // Glass material node (docs/WEB_GLASS_DESIGN.md §5): marked for the glass
          // paint island; .z-glass-gpu (set once its canvas is painted) retires the
          // CSS backdrop-filter tier on it.
          const id = c[i + 1], el = els.get(id);
          if (el && c[i + 2]) { if (!el._zBase.includes(' z-glass')) el._zBase += ' z-glass'; el.classList.add('z-glass'); glass.set(id, el); }
          else { if (el) { el._zBase = el._zBase.replace(' z-glass', ''); el.classList.remove('z-glass'); } glass.delete(id); }
          i += 3; break;
        }
        case OP.warp: {
          // Lens warp of the subtree (StyleExt.content_warp): SVG displacement (zenit-warp.mjs).
          const el = els.get(c[i + 1]);
          if (fl[i + 2] > 0) {
            for (let k = 0; k < 10; k++) warpArgs[k] = fl[i + 2 + k];
            setWarp(el, c[i + 1], warpArgs);
          } else setWarp(el, c[i + 1], null);
          i += 12; break;
        }
        case OP.root: {
          // Swap only the mirrored root; the IME textarea and caret live beside it.
          const next = els.get(c[i + 1]);
          if (rootEl && rootEl !== next && rootEl.parentNode === container) rootEl.remove();
          rootEl = next;
          if (rootEl) container.insertBefore(rootEl, container.firstChild);
          i += 2; break;
        }
        case OP.style: {
          // Atomic classes (build-time zenit-atoms.css + runtime rules) and the
          // per-frame inline set (boundary geometry, transform, opacity).
          const el = els.get(c[i + 1]);
          el.className = el._zBase + (c[i + 3] ? ' ' + str(c[i + 2], c[i + 3]) : '');
          const s = el.style, keys = [];
          if (c[i + 5]) for (const d of str(c[i + 4], c[i + 5]).split(';')) {
            const k = d.indexOf(':');
            if (k <= 0) continue;
            const name = d.slice(0, k);
            s.setProperty(name, d.slice(k + 1));
            keys.push(name);
          }
          if (el._zInline) for (const k of el._zInline) if (!keys.includes(k)) s.removeProperty(k);
          el._zInline = keys;
          i += 6; break;
        }
        case OP.rule: {
          const r = str(c[i + 1], c[i + 2]);
          try { atomSheet.insertRule(r, atomSheet.cssRules.length); } catch (e) { console.warn('[zenit] bad atom rule', r, e); }
          i += 3; break;
        }
        case OP.fade: {
          // overflow_fade overlay: a non-mirrored child above the node's content.
          const el = els.get(c[i + 1]); const bg = str(c[i + 2], c[i + 3]);
          let f = el._zFade;
          if (bg) {
            if (!f) { f = el._zFade = document.createElement('div'); f.className = 'z-fade'; }
            f.style.backgroundImage = bg;
            // A fade belongs to the viewport, not the content: on a native scroller it
            // lives in the non-scrolling rail (same padding box), or it would scroll away.
            (el.dataset.zScroll && el._zRail ? el._zRail : el).appendChild(f);
          } else if (f) { f.remove(); el._zFade = null; }
          i += 4; break;
        }
        case OP.tag: {
          // Swap in the semantic element: same attributes (class, inline style, data-*,
          // aria), same children, same place; runtime bookkeeping (_z*) moves along.
          const id = c[i + 1], name = TAG_NAMES[c[i + 2]] || 'div';
          const old = els.get(id);
          if (old && old.localName !== name) {
            const el = document.createElement(name);
            for (const at of old.attributes) el.setAttribute(at.name, at.value);
            for (const k of Object.keys(old)) if (k.startsWith('_z')) el[k] = old[k];
            if (el._zRail) { el._zRail._zScroller = el; scrollers.delete(old); scrollers.add(el); }
            while (old.firstChild) el.appendChild(old.firstChild);
            if (name === 'button') el.type = 'button';
            if (name === 'dialog') el.setAttribute('open', '');
            if (name === 'form') el.addEventListener('submit', (e) => e.preventDefault());
            if (name !== 'a') el.removeAttribute('href');
            if (el.getAttribute('role') === implicitRole(el)) el.removeAttribute('role');
            old.replaceWith(el);
            els.set(id, el);
            if (rootEl === old) rootEl = el;
            // Tables that hold the element by node id follow the swap.
            const isl = islands.get(id);
            if (isl) isl.el = el;
            if (glass.has(id)) glass.set(id, el);
          }
          i += 3; break;
        }
        case OP.field: {
          syncField(c[i + 1], str(c[i + 2], c[i + 3]));
          i += 4; break;
        }
        case OP.test_id: {
          const el = els.get(c[i + 1]); const t = str(c[i + 2], c[i + 3]);
          if (t) el.dataset.testid = t; else delete el.dataset.testid;
          i += 4; break;
        }
        case OP.text: {
          const id = c[i + 1], el = els.get(id);
          el.textContent = str(c[i + 2], c[i + 3]);
          if (el._zFade) el.appendChild(el._zFade); // textContent dropped the fade overlay
          { const isl = islands.get(id); if (isl && isl.canvas.parentNode !== el) el.insertBefore(isl.canvas, el.firstChild); }
          i += 4; break;
        }
        case OP.a11y: {
          const el = els.get(c[i + 1]);
          const [role, label, desc, value, flags, url] = str(c[i + 2], c[i + 3]).split('\n');
          const set = (k, v) => (v ? el.setAttribute(k, v) : el.removeAttribute(k));
          // A link with a destination is a real <a href>: the browser follows it (new tab,
          // copy link, crawlers). Dragging the link out would fight zenit's pointer handling.
          if (el.localName === 'a') { set('href', url); set('draggable', url ? 'false' : ''); }
          set('role', role === implicitRole(el) ? '' : role); set('aria-label', label); set('aria-description', desc); set('aria-valuetext', value);
          const f = flags || '';
          set('aria-disabled', f.includes('d') ? 'true' : ''); set('aria-hidden', f.includes('h') ? 'true' : '');
          set('aria-selected', f.includes('s') ? 'true' : ''); set('aria-pressed', f.includes('p') ? 'true' : '');
          set('aria-required', f.includes('r') ? 'true' : ''); set('aria-invalid', f.includes('i') ? 'true' : '');
          set('aria-modal', f.includes('m') ? 'true' : '');
          set('aria-checked', f.includes('C') ? 'true' : f.includes('c') ? 'false' : '');
          set('aria-expanded', f.includes('E') ? 'true' : f.includes('e') ? 'false' : '');
          i += 4; break;
        }
        case OP.image: {
          const el = els.get(c[i + 1]); const tex = c[i + 2];
          const s = el.style;
          const set = (entry) => { el.dataset.zImageUrl = entry.url; s.backgroundImage = `url(${entry.url})`; };
          const entry = textures.get(tex);
          if (entry?.url) set(entry);
          else {
            const waiter = (id, e) => { if (id === tex) { set(e); textureWaiters.delete(waiter); } };
            textureWaiters.add(waiter);
          }
          i += 4; break;
        }
        case OP.icon_def: {
          // One <symbol> per glyph (and rep size), drawn in currentColor.
          const sid = `zi-${c[i + 1]}-${c[i + 2]}`;
          if (!document.getElementById(sid)) {
            const stroke = fl[i + 9], fill = c[i + 10];
            const sym = document.createElementNS(SVG_NS, 'symbol');
            sym.id = sid;
            sym.setAttribute('viewBox', `${fl[i + 3]} ${fl[i + 4]} ${fl[i + 5]} ${fl[i + 6]}`);
            sym.innerHTML = `<path d="${str(c[i + 7], c[i + 8])}" fill="${fill ? 'currentColor' : 'none'}" stroke="${stroke > 0 ? 'currentColor' : 'none'}" stroke-width="${stroke}" stroke-linecap="round" stroke-linejoin="round"/>`;
            iconSprite.appendChild(sym);
          }
          i += 11; break;
        }
        case OP.scroll: {
          // Native scroller (overflow:auto): zenit's offset becomes scrollLeft/Top once
          // this batch's layout is in (below), so the browser does not clamp early.
          const el = els.get(c[i + 1]);
          if (el) {
            if (c[i + 2]) {
              const x = fl[i + 3], y = fl[i + 4];
              el.dataset.zScroll = c[i + 2];
              el._zContent = c[i + 5];
              scrollers.add(el);
              const rail = railOf(el);
              // Everything but the content moves, anchors (comment nodes) included: they
              // are the `before` of later places into the rail.
              const content = els.get(el._zContent);
              for (const ch of [...el.childNodes]) if (ch !== content) rail.appendChild(ch);
              scrolls.push([el, x, y]);
            } else {
              delete el.dataset.zScroll;
              el._zContent = 0;
              if (el._zRail) { el.append(...el._zRail.childNodes); dropScroller(el); el._zRail = null; }
            }
          }
          i += 6; break;
        }
        case OP.icon: {
          // 1em x 1em, currentColor: sized by font-size, tinted by color (CSS).
          els.get(c[i + 1]).innerHTML = `<svg class="z-icon" aria-hidden="true"><use href="#zi-${c[i + 2]}-${c[i + 3]}"/></svg>`;
          i += 4; break;
        }
        default:
          throw new Error(`zenit dom: bad opcode ${c[i]} at ${i - start}/${len}`);
      }
    }
    for (const [el, x, y] of scrolls) {
      const moveX = Math.abs(el.scrollLeft - x) > 0.5, moveY = Math.abs(el.scrollTop - y) > 0.5;
      if (moveX) el.scrollLeft = x;
      if (moveY) el.scrollTop = y;
      // The browser reports this write back with a scroll event at its next rendering step,
      // which can land after newer input: a thumb drag's next pointermove is processed first,
      // and replaying the echoed offset then undid it (every other drag step was lost). Remember
      // where the write left the scroller (after clamping) so the echo is dropped.
      if (moveX || moveY) el._zEcho = [el.scrollLeft, el.scrollTop];
    }
    for (const sc of scrollers) syncRail(sc);
    ex.zw_consumed();
    return len;
  }

  // ---- WebGPU canvas islands (one canvas per island, shared GPUDevice) ----
  const islands = new Map(); // root id -> { el, canvas, gpu, pending, size }
  const glass = new Map(); // node id -> element carrying glass material (OP.glass)
  const gpuState = { device: null, failed: false, loading: null };
  // WebGPU first; Canvas2D fallback when WebGPU is unavailable (or forced with
  // startZenit({ renderer: 'canvas2d' })).
  function ensureGpu() {
    if (!gpuState.loading) {
      const useCanvas2d = () => import('./zenit-canvas2d.mjs').then((mod) => {
        gpuState.backend = 'canvas2d';
        gpuState.make = (canvas) => new mod.Canvas2dIsland(canvas);
      });
      gpuState.loading = (renderer === 'canvas2d' ? useCanvas2d() : import('./zenit-gpu.mjs').then(async (mod) => {
        const device = await mod.GpuIsland.requestDevice();
        device.addEventListener('uncapturederror', (e) => console.error('[zenit] WebGPU:', e.error.message));
        gpuState.device = device; gpuState.backend = 'webgpu';
        gpuState.make = (canvas) => new mod.GpuIsland(canvas, device);
      }).catch((err) => {
        console.warn('[zenit] WebGPU unavailable, using Canvas2D islands:', err?.message || err);
        return useCanvas2d();
      })).then(() => {
        for (const isl of islands.values()) attachGpu(isl);
        schedule();
      }).catch((err) => { gpuState.failed = true; console.error('[zenit] canvas islands unavailable:', err); });
    }
  }
  function attachGpu(isl) {
    if (!gpuState.make || isl.gpu) return;
    isl.gpu = gpuState.make(isl.canvas);
    for (const [id, e] of textures) if (e.bitmap) isl.gpu.registerImage(id, e.bitmap);
    isl.pending = true;
  }
  textureWaiters.add((id, e) => { for (const isl of islands.values()) if (isl.gpu) { isl.gpu.registerImage(id, e.bitmap); isl.pending = true; } schedule(); });
  function setIsland(id, on) {
    const old = islands.get(id);
    if (old) {
      old.canvas.remove(); old.el._zBase = old.el._zBase.replace(' ' + old.cls, ''); old.el.classList.remove(old.cls); old.gpu?.destroy?.(); islands.delete(id);
    }
    if (!on) return;
    const el = els.get(id);
    if (!el) return;
    // 1: explicit island (the subtree is the canvas); 2: paint island (the node's own
    // custom paint under its DOM children).
    const cls = on === 2 ? 'z-island-paint' : 'z-island';
    el._zBase += ' ' + cls; el.classList.add(cls);
    // The island paints the root's own box too (DomHost emits no paint atoms for it).
    const canvas = document.createElement('canvas');
    canvas.className = 'z-island-canvas';
    el.insertBefore(canvas, on === 2 ? el.firstChild : null);
    const isl = { id, el, canvas, cls, gpu: null, pending: true, size: '' };
    islands.set(id, isl);
    ensureGpu(); attachGpu(isl);
  }
  // Replayers use a bounded range into the cached views. subarray() would
  // allocate another view each time the command stream's bounds change.
  const islandRange = { wordStart: 0, wordEnd: 0, strStart: 0, strEnd: 0, ptStart: 0, ptEnd: 0 };
  function paintIslands() {
    refreshMemory();
    const n = metaU32[FRAME.islands];
    if (!n) return;
    const cr = container.getBoundingClientRect();
    let words = 0, t0 = performance.now();
    for (let k = 0; k < n; k++) {
      const at = ex.zw_island_meta(k) >>> 2;
      const isl = islands.get(memU32[at + ISLAND.root]);
      if (!isl) continue;
      if (memU32[at + ISLAND.changed]) isl.pending = true;
      if (!isl.gpu) continue;
      const r = isl.el.getBoundingClientRect();
      const size = `${r.width}x${r.height}@${devicePixelRatio}`;
      if (size !== isl.size) { isl.size = size; isl.pending = true; }
      if (!isl.pending) continue;
      isl.pending = false;
      isl.canvas.style.width = r.width + 'px'; isl.canvas.style.height = r.height + 'px';
      isl.gpu.resize(r.width, r.height, devicePixelRatio);
      const len = memU32[at + ISLAND.wordsLen];
      islandRange.wordStart = memU32[at + ISLAND.words] >>> 2;
      islandRange.wordEnd = islandRange.wordStart + len;
      islandRange.strStart = memU32[at + ISLAND.strs];
      islandRange.strEnd = islandRange.strStart + memU32[at + ISLAND.strsLen];
      islandRange.ptStart = memU32[at + ISLAND.pts] >>> 2;
      islandRange.ptEnd = islandRange.ptStart + memU32[at + ISLAND.ptsLen];
      isl.gpu.render(memU32, memF32, memU8, memF32, r.left - cr.left, r.top - cr.top, islandRange);
      words += len;
    }
    if (words) { perf.islandMs = performance.now() - t0; perf.islandWords = words; }
  }

  // ---- files: drag & drop, picker, pasted images -> VFS + native-style drop ----
  async function deliverFiles(files, x, y, dir) {
    if (!files.length || !ex.zw_vfs_import) return;
    const paths = [];
    let n = 0;
    for (const f of files) {
      const data = new Uint8Array(await f.arrayBuffer());
      const name = (f.name || 'pasted.png').replace(/[\/\\\n]/g, '_');
      const path = `${dir}${Date.now()}-${n++}-${name}`;
      const pb = enc.encode(path);
      const pp = ex.zw_vfs_alloc(pb.length), dp = data.length ? ex.zw_vfs_alloc(data.length) : 0;
      if (!pp || (data.length && !dp)) continue;
      u8(pp, pb.length).set(pb);
      if (data.length) u8(dp, data.length).set(data);
      ex.zw_vfs_import(1, pp, pb.length, dp, data.length, Date.now());
      ex.zw_vfs_free(pp, pb.length);
      paths.push(path);
    }
    if (!paths.length) return;
    const lb = enc.encode(paths.join('\n'));
    const lp = ex.zw_vfs_alloc(lb.length);
    u8(lp, lb.length).set(lb);
    { const r = container.getBoundingClientRect(); const [t, zh] = hostTarget({ clientX: x + r.left, clientY: y + r.top }); ex.zw_host_target(t, zh); }
    ex.zw_drop(x, y, lp, lb.length);
    ex.zw_vfs_free(lp, lb.length);
    schedule();
  }
  container.addEventListener('dragover', (e) => {
    if (![...(e.dataTransfer?.types || [])].includes('Files')) return;
    e.preventDefault();
    const [x, y] = local(e); { const [t, zh] = hostTarget(e); ex.zw_host_target(t, zh); } ex.zw_drag_over(1, x, y); schedule();
  });
  container.addEventListener('dragleave', (e) => { const [x, y] = local(e); ex.zw_drag_over(2, x, y); schedule(); });
  container.addEventListener('drop', (e) => {
    const files = [...(e.dataTransfer?.files || [])];
    if (!files.length) return;
    e.preventDefault();
    const [x, y] = local(e);
    deliverFiles(files, x, y, '/tmp/drop/');
  });
  let lastPointer = null;
  container.addEventListener('pointermove', (e) => { lastPointer = local(e); }, { passive: true });

  // ---- glass (WebGPU tier; docs/WEB_GLASS_DESIGN.md §5) ----
  const glassState = { live: null, loading: null, failed: false };
  function paintGlass(flags) {
    // The app may build without the WebGPU glass tier (zenit_web_glass = false).
    if (glassTier !== 'webgpu' || glassState.failed || !ex.zw_glass_changed) return;
    if (glassState.live) {
      if (flags & 1) {
        ex.zw_glass_changed(); // acknowledge the change for legacy readers
        glassState.live.update(ex, els, container, flags, memU8, memU32, memF32);
      }
      return;
    }
    // Not loaded yet: start once wasm has glass, and replay its stream once ready.
    if (!(flags & 2) || glassState.loading) return;
    ensureGpu();
    glassState.loading = gpuState.loading.then(async () => {
      if (gpuState.backend !== 'webgpu') throw new Error('no WebGPU');
      const mod = await import('./zenit-glass-live.mjs');
      glassState.live = await mod.GlassLive.create(gpuState.device, import.meta.url);
      // A luminance reading may flip a glass's light/dark family: frame again.
      glassState.live.onPublish = schedule;
      ex.zw_glass_invalidate(); schedule();
    }).catch((err) => { glassState.failed = true; console.warn('[zenit] WebGPU glass unavailable, CSS tier:', err?.message || err); });
  }

  // ---- frame loop ----
  let raf = 0, timer = 0, inFrame = false;
  const perf = { frames: 0, lastFrameMs: 0, lastCmds: 0, nodes: () => els.size };
  function schedule() {
    if (raf) return;
    if (timer) { clearTimeout(timer); timer = 0; }
    raf = requestAnimationFrame(tick);
  }
  function tick() {
    if (inFrame) { schedule(); return; }
    inFrame = true;
    try { replayFrame(); } finally { inFrame = false; }
  }
  function replayFrame() {
    raf = 0;
    const t0 = performance.now();
    const delay = ex.zw_frame();
    vfs?.check();
    refreshMemory();
    const canvas = metaU32[FRAME.surface] === 1;
    const handoffField = canvas && document.activeElement?.classList.contains('z-field') && container.contains(document.activeElement);
    container.toggleAttribute('data-z-canvas-surface', canvas);
    const n = apply();
    if (handoffField) focusIme();
    paintIslands();
    if (!canvas) paintGlass(metaU32[FRAME.glass]);
    refreshMemory();
    container.style.cursor = CURSORS[metaU32[FRAME.cursor]] || '';
    // A native field draws its own caret; zenit's caret mirror is for zenit-drawn text.
    if (metaU32[FRAME.caretCount] && !document.activeElement?.classList.contains('z-field')) {
      const cr = caretView;
      ime.style.left = cr[0] + 'px'; ime.style.top = cr[1] + 'px'; ime.style.height = Math.max(cr[3], 12) + 'px';
      if (canvas) {
        caretEl.style.display = 'none';
        if (document.activeElement === document.body) focusIme();
      } else Object.assign(caretEl.style, { display: 'block', left: cr[0] + 'px', top: cr[1] + 'px', width: Math.max(cr[2], 1.5) + 'px', height: cr[3] + 'px' });
    } else caretEl.style.display = 'none';
    perf.lastFrameMs = performance.now() - t0;
    if (n) { perf.frames++; perf.lastCmds = n; stats?.(perf); }
    if (delay === 0) schedule();
    else if (delay > 0) timer = setTimeout(schedule, delay);
  }

  // ---- input ----
  // zenit shortcuts are written against macOS (⌘ = super). On other platforms
  // Ctrl plays that role, so it is reported as super there.
  const isMac = /Mac|iPhone|iPad/.test(navigator.platform || navigator.userAgent);
  const mods = (e) => (e.shiftKey ? 1 : 0) | (e.altKey ? 4 : 0) | (isMac ? ((e.ctrlKey ? 2 : 0) | (e.metaKey ? 8 : 0)) : ((e.metaKey ? 2 : 0) | (e.ctrlKey ? 8 : 0)));
  const local = (e) => { const r = container.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
  // Browser hit testing (WEB_HOST_DESIGN §5): CSS boxes + pointer-events (set per node
  // from zenit's hit proxies) + clip/stacking decide what is under the point. The
  // stack of mirrored elements (topmost first) goes to wasm, which only picks the first
  // whose proxy answers the query kind (pointer vs scroll) and dispatches.
  // elementsFromPoint (not e.target) keeps working under pointer capture while dragging.
  // Canvas islands have no DOM inside: below DOM chrome, zenit hit-tests the canvas.
  const hostTarget = (e) => {
    if (canvasSurface()) return [0, 1];
    refreshMemory();
    const buf = hitBufView;
    let n = 0, fallback = 0;
    for (const el of document.elementsFromPoint(e.clientX, e.clientY)) {
      if (!container.contains(el)) break;
      const z = el.closest('[data-zid]');
      if (!z) continue;
      if (z.closest('.z-island')) { fallback = 1; break; }
      if (z === el && n < 32) buf[n++] = +z.dataset.zid;
    }
    return [n, fallback];
  };
  const ptr = (kind, e, button = 0) => { const [x, y] = local(e); const [t, zh] = hostTarget(e); ex.zw_pointer_at(kind, x, y, button, mods(e), t, zh); schedule(); };
  container.addEventListener('pointermove', (e) => ptr(0, e));
  // Keep keyboard focus on the IME textarea: the browser's default mousedown
  // focus change would steal it back from zenit text inputs.
  const isField = (t) => !!(t && t.closest && t.closest('.z-field'));
  container.addEventListener('mousedown', (e) => { if (!isField(e.target)) e.preventDefault(); });
  // The <a href> (A11yProps.url) under a point, if any.
  const linkAt = (e) => {
    for (const el of document.elementsFromPoint(e.clientX, e.clientY)) {
      if (!container.contains(el)) break;
      const a = el.closest('a[href]');
      if (a && container.contains(a)) return a;
      if (el.closest('[data-zid]') === el) break; // the topmost mirrored node decides
    }
    return null;
  };
  let pressedLink = null;
  container.addEventListener('pointerdown', (e) => {
    if (!isField(e.target)) focusIme();
    pressedLink = e.button === 0 ? linkAt(e) : null;
    container.setPointerCapture(e.pointerId);
    ptr(1, e, e.button);
  });
  container.addEventListener('pointerup', (e) => ptr(2, e, e.button));
  // Pointer capture retargets the click to the container, so a link never receives it.
  // Hand it to the <a href> pressed and released on: the browser follows the link
  // (modifier keys, target, download...), zenit has already dispatched its own on_click.
  container.addEventListener('click', (e) => {
    const a = pressedLink;
    pressedLink = null;
    if (!a || e.target !== container || !e.isTrusted || e.button !== 0 || linkAt(e) !== a) return;
    a.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, composed: true, view: window, detail: e.detail,
      clientX: e.clientX, clientY: e.clientY, screenX: e.screenX, screenY: e.screenY,
      ctrlKey: e.ctrlKey, shiftKey: e.shiftKey, altKey: e.altKey, metaKey: e.metaKey, button: 0 }));
  });
  container.addEventListener('pointerleave', () => { ex.zw_pointer(3, 0, 0, 0, 0); schedule(); });
  // Native scrollers (ScrollArea -> overflow:auto, data-z-scroll): the browser scrolls
  // them (momentum, rubber band, scroll chaining, keyboard, a11y) and reports back.
  container.addEventListener('scroll', (e) => {
    const el = e.target;
    if (!el.dataset || !el.dataset.zScroll) return;
    // One echo of zenit's own write (see apply) is dropped; any other position is the browser's
    // or the user's and is reported. The mark is consumed either way, so scrolling back to the
    // written offset later is still reported.
    const echo = el._zEcho;
    el._zEcho = null;
    if (echo && Math.abs(echo[0] - el.scrollLeft) <= 0.5 && Math.abs(echo[1] - el.scrollTop) <= 0.5) return;
    ex.zw_scroll_set(+el.dataset.zid, el.scrollLeft, el.scrollTop); schedule();
  }, { capture: true, passive: true });
  // The scroller a wheel at `t` moves. `rail`: the pointer is over its scrollbar (the
  // rail is a sibling, outside the browser's scroll chain), so the host scrolls it.
  const nativeScroller = (t, dx, dy) => {
    let rail = false;
    for (let el = t; el && el !== container; el = el.parentElement) {
      if (el._zScroller) { el = el._zScroller; rail = true; }
      if (el.classList.contains('z-island')) return null;
      // A native <textarea> scrolls its own text (zenit's list follows via fieldScroll).
      if (el.localName === 'textarea' && el.classList.contains('z-field')) {
        if (dy && el.scrollHeight > el.clientHeight) return { el, rail };
        continue;
      }
      if (el.dataset.zScroll && ((dy && el.scrollHeight > el.clientHeight) || (dx && el.scrollWidth > el.clientWidth))) {
        // zenit's own list under a native field (its rail thumbs): the field is what scrolls.
        const f = el.closest('[data-z-has-field]')?._zField;
        if (f && f.localName === 'textarea') return { el: f, rail: true };
        return { el, rail };
      }
    }
    return null;
  };
  container.addEventListener('wheel', (e) => {
    const k = e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? container.clientHeight : 1;
    const [x, y] = local(e);
    // Trackpad pinch arrives as ctrl+wheel: that is AppKit's magnify gesture.
    if (e.ctrlKey && !e.metaKey) {
      e.preventDefault();
      ex.zw_magnify(Math.max(-0.1, Math.min(0.1, -e.deltaY * k * 0.01)), x, y); schedule(); return;
    }
    const ns = canvasSurface() ? null : nativeScroller(e.target, e.deltaX, e.deltaY);
    if (ns && !ns.rail) return;
    if (ns) { e.preventDefault(); ns.el.scrollBy({ left: e.deltaX * k, top: e.deltaY * k, behavior: 'instant' }); return; }
    // zenit expects natural-scroll deltas like AppKit (content follows fingers). Stop the
    // browser default only when zenit used the wheel (board pan, a zenit-scrolled view);
    // a wheel nothing handles keeps its default.
    const [t, zh] = hostTarget(e);
    if (ex.zw_wheel_at(-e.deltaX * k, -e.deltaY * k, x, y, mods(e), t, zh)) e.preventDefault();
    schedule();
  }, { passive: false });
  const putInput = (str) => {
    const bytes = enc.encode(str);
    const n = Math.min(bytes.length, 1024);
    u8(ex.zw_input_buf(), n).set(bytes.subarray(0, n));
    return n;
  };
  const sendText = (str) => ex.zw_text(putInput(str));
  // IME / text bridge: a hidden textarea owns keyboard focus so the OS input
  // method (Chinese/Japanese/Korean, emoji, dictation) works; it follows zenit's
  // caret so candidate windows open in the right place.
  const ime = document.createElement('textarea');
  ime.setAttribute('aria-hidden', 'true');
  ime.autocapitalize = 'off'; ime.autocomplete = 'off'; ime.spellcheck = false;
  Object.assign(ime.style, { position: 'absolute', left: '0px', top: '0px', width: '2px', height: '20px', opacity: '0', padding: '0', border: '0', resize: 'none', overflow: 'hidden', zIndex: '-1', pointerEvents: 'none', fontSize: '16px' });
  container.appendChild(ime);
  // Icon sprite: <symbol>s referenced by every icon (OP.icon_def / OP.icon).
  const iconSprite = document.createElementNS(SVG_NS, 'svg');
  iconSprite.setAttribute('aria-hidden', 'true');
  iconSprite.style.cssText = 'position:absolute;width:0;height:0;overflow:hidden';
  container.appendChild(iconSprite);
  // zenit draws the caret from Cx.caret_rects (not a node): mirror it.
  const caretEl = document.createElement('div');
  caretEl.className = 'z-caret';
  Object.assign(caretEl.style, { position: 'absolute', display: 'none', background: 'currentColor', color: '#2F5BFF', zIndex: '2147483646', pointerEvents: 'none', animation: 'z-caret-blink 1.06s steps(1) infinite' });
  container.appendChild(caretEl);
  const focusIme = () => ime.focus({ preventScroll: true });
  let composing = false;
  ime.addEventListener('compositionstart', () => { composing = true; });
  ime.addEventListener('compositionupdate', (e) => { const n = putInput(e.data || ''); ex.zw_ime_preedit(n, n); schedule(); });
  ime.addEventListener('compositionend', (e) => { composing = false; ex.zw_ime_commit(putInput(e.data || '')); ime.value = ''; schedule(); });
  ime.addEventListener('input', (e) => {
    if (composing || e.isComposing) return;
    if (ime.value) { sendText(ime.value); ime.value = ''; schedule(); }
  });
  // ⌘V / Ctrl+V: hold the key until the paste event delivers the text, mirror it
  // into wasm, then let zenit handle the shortcut as on desktop.
  let pastePending = null;
  ime.addEventListener('paste', (e) => {
    e.preventDefault();
    const imgs = [...(e.clipboardData?.files || [])].filter((f) => f.type.startsWith('image/'));
    if (imgs.length) {
      const r = container.getBoundingClientRect();
      const [x, y] = lastPointer || [r.width / 2, r.height / 2];
      pastePending = null;
      deliverFiles(imgs, x, y, '/tmp/paste/');
      return;
    }
    const t = e.clipboardData?.getData('text/plain') ?? '';
    ex.zw_clipboard_mirror(putInput(t));
    const m = pastePending ?? 8;
    pastePending = null;
    ex.zw_key(true, KEYS.KeyV, m); ex.zw_key(false, KEYS.KeyV, m);
    schedule();
  });
  const keyTarget = ime;
  keyTarget.addEventListener('keydown', (e) => {
    if (composing || e.isComposing || e.keyCode === 229) return;
    if ((e.metaKey || e.ctrlKey) && e.code === 'KeyV') { pastePending = mods(e); return; }
    const code = KEYS[e.code];
    const consumed = code !== undefined && !!ex.zw_key(true, code, mods(e));
    const printable = e.key.length === 1 && !e.ctrlKey && !e.metaKey;
    // Stop the browser default only for keys zenit actually handled (its shortcuts,
    // focus traversal, editing keys). Everything else stays the browser's: reload,
    // find, print, zoom, devtools... Printable keys must reach the textarea (input
    // event -> zw_text); copy/cut keep their default so the clipboard event fires.
    const clip = (e.metaKey || e.ctrlKey) && (e.code === 'KeyC' || e.code === 'KeyX');
    if (consumed && !printable && !clip) e.preventDefault();
    schedule();
  });
  keyTarget.addEventListener('keyup', (e) => { const code = KEYS[e.code]; if (code !== undefined) ex.zw_key(false, code, mods(e)); schedule(); });
  if (surface === 'canvas' || surface === 'dom') ex.zw_set_surface_mode?.(surface === 'canvas' ? 1 : 0);
  const status = ex.zw_init(container.clientWidth, container.clientHeight, devicePixelRatio, dark);
  if (status !== 0) throw new Error(`zenit dom: zw_init failed (${status})`);
  ex.zw_set_css_layout(layout === 'abs' ? 0 : 1);
  const resize = () => { ex.zw_resize(container.clientWidth, container.clientHeight, devicePixelRatio); schedule(); };
  new ResizeObserver(resize).observe(container);
  // Moving between displays can change the backing scale at the same CSS size.
  const watchDpr = () => {
    matchMedia(`(resolution: ${devicePixelRatio}dppx)`).addEventListener('change', () => { resize(); watchDpr(); }, { once: true });
  };
  watchDpr();
  vfs?.check();
  schedule();
  const files = vfs ? { storage: vfs.storage, flush: () => vfs.flush() } : null;
  // Layout-domain conformance: browser boxes vs zenit's global rects (e2e gate).
  function layoutDrift({ tol = 1, worst = 10 } = {}) {
    const n = ex.zw_layout_probe();
    refreshMemory();
    const w = memU32, fw = memF32;
    const start = ex.zw_layout_probe_ptr() >>> 2;
    const cr = container.getBoundingClientRect();
    let compared = 0, over = 0, maxErr = 0;
    const bad = [];
    for (let k = start, end = start + n; k < end; k += 5) {
      const el = els.get(w[k]);
      if (!el || el.nodeType !== 1 || !el.isConnected || !el.getClientRects().length) continue; // anchor / hidden / island member
      const b = el.getBoundingClientRect();
      // Negative zenit padding is emitted as an inline negative margin (dom_host): zenit's
      // box includes it, the CSS border box does not.
      const st = el.style, ml = Math.min(0, parseFloat(st.marginLeft) || 0), mt = Math.min(0, parseFloat(st.marginTop) || 0);
      const mr = Math.min(0, parseFloat(st.marginRight) || 0), mb = Math.min(0, parseFloat(st.marginBottom) || 0);
      const r = { left: b.left - ml, top: b.top - mt, width: b.width + ml + mr, height: b.height + mt + mb };
      const z = [fw[k + 1], fw[k + 2], fw[k + 3], fw[k + 4]];
      if (z[2] <= 0 && z[3] <= 0) continue;
      const err = Math.max(Math.abs(r.left - cr.left - z[0]), Math.abs(r.top - cr.top - z[1]), Math.abs(r.width - z[2]), Math.abs(r.height - z[3]));
      compared++;
      if (err > maxErr) maxErr = err;
      if (err > tol) { over++; bad.push({ id: w[k], err: +err.toFixed(2), cls: el.className, text: (el.textContent || '').slice(0, 30), dom: [r.left - cr.left, r.top - cr.top, r.width, r.height].map((v) => +v.toFixed(1)), zenit: z.map((v) => +v.toFixed(1)) }); }
    }
    // Root causes: drop mismatches whose DOM parent already mismatches by the same offset.
    const badIds = new Set(bad.map((b) => b.id));
    for (const b of bad) {
      const p = els.get(b.id).parentElement;
      b.parentBad = !!(p && p.dataset.zid && badIds.has(+p.dataset.zid));
      b.parentCss = p ? p.style.cssText.slice(0, 400) : '';
      b.css = els.get(b.id).style.cssText.slice(0, 400);
    }
    bad.sort((a, b) => (a.parentBad - b.parentBad) || (b.err - a.err));
    return { compared, over, maxErr: +maxErr.toFixed(2), worst: bad.slice(0, worst) };
  }

  return { exports: ex, elements: els, perf, schedule, islands, glass, glassLive: () => glassState.live, gpu: gpuState, vfs: files, frameNow: () => { tick(); }, layoutDrift, measure: measureString, logMeasures: (on) => { const l = measureLog; measureLog = on ? [] : null; return l; } };
}
