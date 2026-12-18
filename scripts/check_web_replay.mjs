import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { mkdir, readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { extname, join, resolve, sep } from 'node:path';

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT_CORE || '../e2e/node_modules/playwright-core');
const [web = 'zig-out/web', out = 'zig-out/web-replay', mode] = process.argv.slice(2);
const baseline = mode === '--baseline';
const root = resolve(web);
const mime = { '.html': 'text/html', '.css': 'text/css', '.mjs': 'text/javascript', '.wasm': 'application/wasm' };
const server = createServer(async (req, res) => {
  try {
    const file = resolve(root, '.' + decodeURIComponent(new URL(req.url, 'http://localhost').pathname));
    if (!file.startsWith(root + sep)) throw new Error('outside web directory');
    const body = await readFile(file);
    res.writeHead(200, { 'content-type': mime[extname(file)] || 'application/octet-stream' });
    res.end(body);
  } catch { res.writeHead(404).end(); }
});
await mkdir(out, { recursive: true });
await new Promise((done) => server.listen(0, '127.0.0.1', done));
const origin = `http://127.0.0.1:${server.address().port}`;
const macChrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const executablePath = process.env.CHROME || (existsSync(macChrome) ? macChrome : undefined);
const watchdog = setTimeout(() => {
  console.error('Web replay verification exceeded its 90-second deadline');
  process.exit(1);
}, 90_000).unref();

// Count both direct constructors and derived TypedArray views. Keep timing
// runs separate so constructor/array method interposition cannot skew them.
function installAllocationProbe() {
  window.countViews = (ex, run) => {
    const typed = Object.getPrototypeOf(Uint8Array.prototype);
    const names = ['Uint8Array', 'Uint32Array', 'Float32Array'];
    const originals = names.map((name) => window[name]);
    const subarray = typed.subarray, slice = typed.slice, set = typed.set;
    const stats = { wasmViews: 0, typedArrays: 0, arraySources: 0 };
    for (let i = 0; i < names.length; i++) {
      window[names[i]] = new Proxy(originals[i], { construct(target, args, derived) {
        if (args[0] === ex.memory.buffer) stats.wasmViews++;
        stats.typedArrays++;
        return Reflect.construct(target, args, derived);
      } });
    }
    typed.subarray = function (...args) {
      if (this.buffer === ex.memory.buffer) stats.wasmViews++;
      stats.typedArrays++;
      return subarray.apply(this, args);
    };
    typed.slice = function (...args) {
      stats.typedArrays++;
      return slice.apply(this, args);
    };
    typed.set = function (source, ...args) {
      if (Array.isArray(source)) stats.arraySources++;
      return set.call(this, source, ...args);
    };
    try { run(); } finally {
      for (let i = 0; i < names.length; i++) window[names[i]] = originals[i];
      typed.subarray = subarray; typed.slice = slice; typed.set = set;
    }
    return stats;
  };
}

function measureHost({ dom, baseline }) {
  const z = window.__zenit, ex = z.exports, app = document.querySelector('#app');
  const rounds = 60;
  let framesWithCommands = 0, replays = 0, probe = 0;
  const replay = () => {
    const frames = z.perf.frames;
    // Alternate real layouts and force redraw of the retained island.
    ex.zw_resize(app.clientWidth - (replays & 1), app.clientHeight, devicePixelRatio);
    for (const island of z.islands.values()) island.pending = true;
    z.frameNow();
    framesWithCommands += z.perf.frames - frames;
    replays++;
  };
  const exercise = () => {
    if (dom) app.dispatchEvent(new PointerEvent('pointermove', { clientX: 24, clientY: 34 }));
    replay();
    probe = z.layoutDrift({ tol: 2 }).compared;
  };
  for (let i = 0; i < 10; i++) exercise();
  const before = ex.memory.buffer;
  const allocation = window.countViews(ex, () => { for (let i = 0; i < rounds; i++) exercise(); });
  const stable = before === ex.memory.buffer;
  const timings = [], islands = [];
  for (let i = 0; i < rounds; i++) {
    replay();
    timings.push(z.perf.lastFrameMs);
    islands.push(z.perf.islandMs);
  }
  // Force one buffer replacement from the browser, outside zw_frame. Move the
  // pointer before replay so the hit stack is the first consumer in DOM mode.
  ex.memory.grow(1);
  const growth = window.countViews(ex, exercise);
  const following = window.countViews(ex, exercise);
  let abi = true;
  if (!baseline) {
    const u32 = new Uint32Array(ex.memory.buffer);
    const meta = ex.zw_frame_meta_ptr() >>> 2;
    const at = ex.zw_island_meta(0) >>> 2;
    abi = u32[meta + 1] === (dom ? z.perf.lastCmds : 0) && u32[meta + 4] === 1 &&
      u32[meta + 5] === ex.zw_cursor() && u32[meta + 12] === (dom ? 0 : 1) &&
      u32[at] === ex.zw_island_root(0) && u32[at + 3] === ex.zw_island_words_len(0) &&
      u32[at + 5] === ex.zw_island_strs_len(0) && u32[at + 7] === ex.zw_island_pts_len(0) &&
      ex.zw_cmds_len() === 0 && ex.zw_strs_len() === 0 &&
      ex.zw_island_meta(1) === 0 && ex.zw_island_strs_len(1) === 0 && ex.zw_island_pts_len(1) === 0;
  }
  const summary = (samples) => {
    samples.sort((a, b) => a - b);
    return { p50: +samples[Math.floor(samples.length * 0.5)].toFixed(3), p95: +samples[Math.floor(samples.length * 0.95)].toFixed(3) };
  };
  return { rounds, allocation, stable, growth, following, abi, probe, framesWithCommands, replays, frameMs: summary(timings), islandMs: summary(islands) };
}

async function measureGpu(baseline) {
  const { GpuIsland } = await import('../runtime/zenit-gpu.mjs');
  const z = window.__zenit;
  const gpu = new GpuIsland(new OffscreenCanvas(96, 48), z.gpu.device);
  gpu.resize(96, 48, 1);
  const bitmap = new OffscreenCanvas(4, 4);
  const ctx = bitmap.getContext('2d');
  ctx.fillStyle = '#1b86dd'; ctx.fillRect(0, 0, 4, 4);
  gpu.registerImage(1, bitmap);
  const bits = new Float32Array(1), word = new Uint32Array(bits.buffer);
  const f = (n) => { bits[0] = n; return word[0]; };
  const color = 0x037e5aff, text = 'Ω 中', icon = 'M 0 0 L 10 0 L 5 10 Z';
  const enc = new TextEncoder(), textLen = enc.encode(text).length, iconLen = enc.encode(icon).length;
  const strings = enc.encode(text + icon);
  const points = Float32Array.of(4, 0, 0, 10, 0, 10, 10, 0, 10, 3, 0, 10, 5, 0, 10, 10);
  const words = [];
  for (let k = 0; k < 24; k++) {
    const x = f(3 * (k % 16)), y = f(4 * (k % 6)), w = f(12), h = f(12), r = f(2);
    words.push(
      15, k,
      10, x, y, w, h, r, r, r, r, 1,
      12, f(0.8),
      1, x, y, w, h, color, r, r, r, r, 0, r,
      2, x, y, w, h, color, r, r, r, r, r, 0, r, 0,
      3, x, y, w, h, color, r, r, r, r, r, 0, 0, 0,
      4, x, y, w, h, color, 0x331066ff, 1, r, r, r, r, 0,
      16, x, y, w, h, 1, r, r, r, r, 0, 2, color, 0, 0x331066ff, f(1),
      5, x, f(20), color, f(12), 400, 0, 0, textLen,
      6, x, y, w, h, color, 0, 0, f(10), f(10), textLen, iconLen, r, 1, f(1),
      7, x, y, w, h, 1, 0xffffffff, r, f(1),
      8, color, f(1), x, y, 0, 1, 0,
      9, color, f(1), x, y, 9, 1, f(4), 2,
      14, f(20), f(20), f(8), r, 0, f(3), color,
      13, 11,
    );
  }
  const u = Uint32Array.from(words), values = new Float32Array(u.buffer), legacyOrigin = [0, 0];
  const encode = () => baseline ? gpu.encode(u, values, strings, points, legacyOrigin) : gpu.encode(u, values, strings, points, 0, 0);
  try {
    const initialCover = gpu.coverData;
    let first;
    for (let i = 0; i < 12; i++) { first = encode(); gpu.upload(first); }
    const { uniformScratch, colorScratch, coverData, instData, pathData } = gpu;
    let identities = true, uploads = 0, coverWrite = false, instanceWrite = false;
    const queue = gpu.device.queue, write = queue.writeBuffer;
    queue.writeBuffer = function (target, at, source, offset, count) {
      uploads++;
      if (source === coverData) coverWrite = at === first.np * 4 && offset === 0 && count === first.pathCount * 12;
      if (source === instData) instanceWrite = at === 0 && offset === 0 && count === first.ni * 44;
      return write.call(this, target, at, source, offset, count);
    };
    const rounds = 60;
    let allocation, arrayFactories = 0;
    const array = window.Array;
    const methods = ['map', 'filter', 'slice', 'concat', 'flatMap'];
    const originals = methods.map((method) => array.prototype[method]);
    try {
      allocation = window.countViews(z.exports, () => {
        window.Array = new Proxy(array, {
          construct(target, args, derived) { arrayFactories++; return Reflect.construct(target, args, derived); },
          apply(target, receiver, args) { arrayFactories++; return Reflect.apply(target, receiver, args); },
          get(target, name, receiver) {
            if (name === 'from' || name === 'of') return (...args) => { arrayFactories++; return target[name](...args); };
            return Reflect.get(target, name, receiver);
          },
        });
        for (let i = 0; i < methods.length; i++) array.prototype[methods[i]] = function (...args) {
          arrayFactories++;
          return originals[i].apply(this, args);
        };
        try {
          for (let i = 0; i < rounds; i++) {
            const prep = encode();
            identities &&= prep === first && gpu.uniformScratch === uniformScratch && gpu.colorScratch === colorScratch &&
              gpu.coverData === coverData && gpu.instData === instData && gpu.pathData === pathData;
            gpu.upload(prep);
          }
        } finally {
          window.Array = array;
          for (let i = 0; i < methods.length; i++) array.prototype[methods[i]] = originals[i];
        }
      });
    } finally { delete queue.writeBuffer; }
    await queue.onSubmittedWorkDone();
    const start = performance.now();
    for (let i = 0; i < rounds; i++) gpu.upload(encode());
    const encodeUploadMs = +((performance.now() - start) / rounds).toFixed(3);
    await queue.onSubmittedWorkDone();
    const prep = encode();
    gpu.upload(prep);
    gpu.drawPass(prep.draws, gpu.ctx.getCurrentTexture().createView());
    await queue.onSubmittedWorkDone();
    return { rounds, allocation, arrayFactories, identities, grewCover: initialCover !== coverData, coverWrite, instanceWrite, uploads,
      instances: prep.ni, paths: prep.draws.filter((d) => d.kind === 'path').length, segments: prep.segments, encodeUploadMs };
  } finally { gpu.destroy(); }
}

const errors = [];
let browser;
try {
  browser = await chromium.launch({ executablePath, channel: executablePath ? undefined : 'chromium', headless: true,
    args: ['--enable-unsafe-webgpu', '--enable-gpu', ...(process.platform === 'darwin' ? ['--use-angle=metal'] : [])] });
  for (const [demo, backend] of [['dom', 'webgpu'], ['dom', 'canvas2d'], ['gpu', 'webgpu'], ['gpu', 'canvas2d']]) {
    const name = `${demo}-${backend}`;
    const page = await browser.newPage({ viewport: { width: 900, height: 700 }, deviceScaleFactor: 2 });
    page.on('pageerror', (e) => errors.push(`${name}: ${e.message}`));
    page.on('crash', () => errors.push(`${name}: crashed`));
    page.on('console', (m) => {
      if (m.type() === 'error' || /\bpanic\b|error\(gpa\)|memory.*leaked|allocator.*leak/i.test(m.text())) errors.push(`${name}: ${m.text()}`);
    });
    await page.addInitScript(installAllocationProbe);
    await page.goto(`${origin}/web_${demo}/index.html?renderer=${backend}`);
    await page.waitForFunction((b) => window.__zenit?.gpu.backend === b && window.__zenit.perf.islandWords > 0, backend, { timeout: 15_000 });
    const image = await page.locator('#app').screenshot({ path: join(out, `${name}.png`), animations: 'disabled', scale: 'css' });
    if (demo === 'dom') {
      const pixels = await page.evaluate(async (png) => {
        const bitmap = await createImageBitmap(await (await fetch(`data:image/png;base64,${png}`)).blob());
        const ctx = new OffscreenCanvas(bitmap.width, bitmap.height).getContext('2d');
        ctx.drawImage(bitmap, 0, 0);
        bitmap.close();
        const rect = document.querySelector('.z-island canvas').getBoundingClientRect();
        return Array.from(ctx.getImageData(Math.floor(rect.left + 45), Math.floor(rect.top + 45), 1, 1).data);
      }, image.toString('base64'));
      assert.deepEqual(pixels, [255, 226, 122, 255], `${name}: visible yellow board rectangle`);
      console.log(`PASS ${name} island pixel ${JSON.stringify(pixels)}`);
    }
    const host = await page.evaluate(measureHost, { dom: demo === 'dom', baseline });
    console.log(`${name} ${JSON.stringify(host)}`);
    assert(host.stable && host.abi && host.probe > 0 && host.replays === 132);
    if (demo === 'dom') assert(host.framesWithCommands >= host.rounds, 'DOM replay emitted real patches');
    if (!baseline) {
      assert.equal(host.allocation.typedArrays, 0, `${name}: steady-state frames`);
      assert.equal(host.growth.wasmViews, 7, `${name}: refresh only the cached views`);
      assert.equal(host.following.typedArrays, 0, `${name}: reuse views after growth`);
    }
    if (demo === 'gpu' && backend === 'webgpu') {
      const gpu = await page.evaluate(measureGpu, baseline);
      console.log(`multi-op encode/upload ${JSON.stringify(gpu)}`);
      assert.deepEqual([gpu.instances, gpu.paths, gpu.segments], [192, 72, 25]);
      assert.equal(gpu.uploads, gpu.rounds * (gpu.paths + 4));
      if (!baseline) {
        assert(gpu.identities && gpu.grewCover && gpu.coverWrite && gpu.instanceWrite, 'scratch identity, growth and upload ranges');
        assert.deepEqual(gpu.allocation, { wasmViews: 0, typedArrays: 0, arraySources: 0 });
        assert.equal(gpu.arrayFactories, 0, 'encode/upload array factories');
      }
    }
    await page.close();
  }
} finally {
  await browser?.close();
  await new Promise((done) => server.close(done));
  clearTimeout(watchdog);
  assert.deepEqual(errors, [], 'Chrome console/page errors');
}
console.log('ALL PASS (0 console/page errors)');
