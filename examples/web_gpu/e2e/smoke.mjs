// Run with zig build test-web-gpu, or node smoke.mjs <web-dir> <evidence-dir>.
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { mkdir, readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { extname, join, resolve, sep } from 'node:path';

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT_CORE || '../../../e2e/node_modules/playwright-core');
const [web = 'zig-out/web', out = 'zig-out/web-gpu-e2e'] = process.argv.slice(2);
const root = resolve(web);
const mime = { '.html': 'text/html', '.mjs': 'text/javascript', '.css': 'text/css', '.wasm': 'application/wasm' };
const server = createServer(async (req, res) => {
  try {
    const file = resolve(root, '.' + decodeURIComponent(new URL(req.url, 'http://localhost').pathname));
    if (!file.startsWith(root + sep)) throw new Error('outside web directory');
    const body = await readFile(file);
    res.writeHead(200, { 'content-type': mime[extname(file)] || 'application/octet-stream' });
    res.end(body);
  } catch {
    res.writeHead(404).end();
  }
});
await mkdir(out, { recursive: true });
await new Promise((done) => server.listen(0, '127.0.0.1', done));
const url = `http://127.0.0.1:${server.address().port}/web_gpu/index.html`;
const macChrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const executablePath = process.env.CHROME || (existsSync(macChrome) ? macChrome : undefined);
const timeout = 12_000;
const viewport = { width: 900, height: 700 };
const placeholder = 'Add a note · 输入中文';
const watchdog = setTimeout(() => {
  console.error('Canvas smoke exceeded its 90-second deadline');
  process.exit(1);
}, 90_000).unref();

// Probe the real Wasm stream. Geometry comes from the painted text, scroll clip,
// and thumb, so browser clicks and drags need no DOM hit targets or fixed coordinates.
function installFrameReader() {
  const sizes = [0, 12, 14, 14, 13, 9, 15, 9, 8, 9, 10, 1, 2, 1, 8, 2];
  const decoder = new TextDecoder();
  window.readCanvasFrame = () => {
    const ex = window.__zenit?.exports;
    if (!ex || ex.zw_islands_count() !== 1) return null;
    const memory = ex.memory.buffer;
    const length = ex.zw_island_words_len(0), ptr = ex.zw_island_words_ptr(0);
    const words = new Uint32Array(memory, ptr, length), floats = new Float32Array(memory, ptr, length);
    const strings = new Uint8Array(memory, ex.zw_island_strs_ptr(0), ex.zw_island_strs_len(0));
    const ops = new Set(), texts = [], rects = [], clips = [], arcs = [];
    let hero;
    for (let i = 0; i < length;) {
      const op = words[i], size = op === 16 ? 12 + 2 * words[i + 11] : sizes[op];
      if (!size || i + size > length) throw new Error(`Invalid canvas op ${op} at ${i} of ${length}`);
      ops.add(op);
      const [x, y, w, h] = floats.subarray(i + 1, i + 5);
      if (op === 5) {
        const offset = words[i + 7], count = words[i + 8];
        texts.push({ text: decoder.decode(strings.subarray(offset, offset + count)), x, y });
      }
      if (op === 1 && floats[i + 11] === 0) rects.push({ x, y, w, h, color: words[i + 5] });
      if (op === 10) clips.push({ x, y, w, h });
      if (op === 14) arcs.push({ x, y });
      if (op === 16) hero = { x, y, w, h };
      i += size;
    }
    const list = clips.find(({ h, w }) => Math.abs(h - 196) < 0.1 && w > 100);
    const thumb = list && rects.find(({ x, y, w, h }) => w >= 4 && w <= 6 && h >= 23 && h <= 26 &&
      Math.abs(x + w - (list.x + list.w - 2)) <= 2 && y >= list.y && y + h <= list.y + list.h + 1);
    const first = list && texts.find(({ text, y }) => /^Frame \d+$/.test(text) && y >= list.y + 12 && y <= list.y + list.h);
    const meta = new Uint32Array(memory, ex.zw_frame_meta_ptr(), 13);
    const caret = meta[6] ? Array.from(new Float32Array(memory, meta.byteOffset + 7 * 4, 4)) : null;
    return { length, ops: [...ops], texts, rects, clips, list, thumb, hero, arcs, caret, first: first ? Number(first.text.slice(6)) : null };
  };
}

async function pureCanvas(page) {
  const result = await page.evaluate(() => {
    const z = window.__zenit;
    const root = document.querySelector('#app > [data-zid]');
    const island = root?.querySelector(':scope > canvas');
    return [z.exports.zw_surface_mode(), z.elements.size, z.islands.size, root?.querySelectorAll(':not(canvas)').length, root?.childElementCount, !!island];
  });
  assert.deepEqual(result, [1, 1, 1, 0, 1, true], 'one mirrored host with only the canvas element');
}

async function screenshot(page, backend, name, points = []) {
  const image = await page.screenshot({ path: join(out, `${backend}-${name}.png`), scale: 'css' });
  if (!points.length) return;
  return page.evaluate(async ({ png, points }) => {
    const bitmap = await createImageBitmap(await (await fetch(`data:image/png;base64,${png}`)).blob());
    const ctx = new OffscreenCanvas(bitmap.width, bitmap.height).getContext('2d');
    ctx.drawImage(bitmap, 0, 0);
    bitmap.close();
    return points.map(([x, y]) => Array.from(ctx.getImageData(x, y, 1, 1).data));
  }, { png: image.toString('base64'), points });
}

async function waitForText(page, text) {
  await page.waitForFunction((s) => window.readCanvasFrame()?.texts.some((t) => t.text === s), text, { timeout });
}

async function waitForCanvasSize(page, [w, h, dpr]) {
  await page.waitForFunction(([w, h, dpr]) => {
    const canvas = document.querySelector('#app > .z-island > canvas');
    const rect = canvas?.getBoundingClientRect();
    return rect?.width === w && rect.height === h && devicePixelRatio === dpr &&
      canvas.width === Math.round(w * dpr) && canvas.height === Math.round(h * dpr);
  }, [w, h, dpr], { timeout });
}

const errors = [];
function watchPage(page, name) {
  page.on('pageerror', (error) => errors.push(`${name} pageerror: ${error.message}`));
  page.on('crash', () => errors.push(`${name} crashed`));
  page.on('console', (msg) => {
    if (msg.type() === 'error' || /\bpanic\b|error\(gpa\)|memory.*leaked|allocator.*leak/i.test(msg.text())) {
      errors.push(`${name} console: ${msg.text()}`);
    }
  });
}

async function checkFallbackMedia(page) {
  const pixels = await page.evaluate(async () => {
    const { Canvas2dIsland } = await import('../runtime/zenit-canvas2d.mjs');
    const canvas = new OffscreenCanvas(48, 16);
    const renderer = new Canvas2dIsland(canvas);
    renderer.resize(48, 16, 1);
    const source = new OffscreenCanvas(1, 1);
    const g = source.getContext('2d');
    g.fillStyle = '#0055ff'; g.fillRect(0, 0, 1, 1);
    renderer.registerImage(1, source);
    const f = (n) => new Uint32Array(new Float32Array([n]).buffer)[0];
    const words = Uint32Array.of(
      15, 0, // segment marker
      7, f(0), f(0), f(16), f(16), 1, 0xffffffff, f(0), f(1),
      8, 0xff2600ff, f(1), f(16), f(0), 0, 1, 0,
      9, 0x007733ff, f(1), f(32), f(0), 11, 1, f(4), 0,
    );
    const points = Float32Array.of(5, 0, 0, 16, 0, 16, 16, 0, 16, 0, 0, 2, 2, 8, 14, 8);
    renderer.render(words, new Float32Array(words.buffer), new Uint8Array(), points, [0, 0]);
    return [8, 24, 40].map((x) => Array.from(renderer.g.getImageData(x, 8, 1, 1).data));
  });
  assert.deepEqual(pixels, [[0, 85, 255, 255], [255, 38, 0, 255], [0, 119, 51, 255]]);
  console.log('PASS canvas2d image, path fill and stroke replays across a stream marker');
}

async function exercise(browser, backend) {
  const page = await browser.newPage({ viewport, deviceScaleFactor: 2 });
  page.setDefaultTimeout(timeout);
  watchPage(page, backend);
  await page.addInitScript(installFrameReader);
  const cdp = await page.context().newCDPSession(page);
  const frame = () => page.evaluate(() => window.readCanvasFrame());
  const shot = (name, points) => screenshot(page, backend, name, points);
  try {
    await page.goto(backend === 'canvas2d' ? `${url}?renderer=canvas2d` : url);
    await page.waitForFunction(() => window.__zenit?.perf.islandWords > 0, null, { timeout });
    assert.equal(await page.evaluate(() => window.__zenit.gpu.backend), backend);
    await pureCanvas(page);
    assert.equal(await page.evaluate(() => window.__zenit.perf.lastCmds), 8, 'mount emitted create, root, and explicit island only');
    await waitForCanvasSize(page, [900, 700, 2]);

    const initial = await frame();
    assert(initial.length > 100);
    for (const op of [1, 2, 3, 4, 5, 6, 10, 11, 12, 13, 14, 16]) assert(initial.ops.includes(op), `missing live canvas op ${op}`);
    const { x, y, w, h } = initial.hero;
    assert(initial.arcs.length === 2 && initial.arcs.every((p) => p.x > x && p.x < x + w && p.y > y && p.y < y + h), 'opacity layer arcs stay inside the hero');
    const pixels = await shot('01-initial', [[x + w * 0.45, y + h * 0.75], [x + w * 0.9, y + h * 0.75]]);
    assert(initial.first === 1 && initial.thumb, JSON.stringify({ clips: initial.clips, first: initial.first, sampleText: initial.texts.slice(0, 15), smallRects: initial.rects.filter(({ w }) => w < 12).slice(0, 8) }));
    assert(pixels.every(([r, g, b, a]) => g > r + 20 && b > r + 20 && a === 255), JSON.stringify(pixels));
    assert(pixels[1][1] > pixels[0][1] + 18, `visible gradient: ${JSON.stringify(pixels)}`);
    console.log(`PASS ${backend} root-only mirror, ${initial.length} draw words, gradient pixels ${JSON.stringify(pixels)}`);
    if (backend === 'canvas2d') await checkFallbackMedia(page);

    const button = initial.texts.find(({ text }) => text === '+1');
    assert(button, 'painted +1 label');
    await page.mouse.click(button.x + 5, button.y - 5);
    for (const text of ['Count 1', 'Double 2', 'Odd']) await waitForText(page, text);
    assert(!(await frame()).texts.some(({ text }) => text === 'Even'));
    await pureCanvas(page);
    await shot('02-counter');
    console.log(`PASS ${backend} pointer hit testing updates Signal, Memo and v.show`);

    const input = initial.texts.find(({ text }) => text === placeholder);
    assert(input, 'painted Input placeholder');
    await page.mouse.click(input.x + 8, input.y - 5);
    await page.keyboard.type('hi ');
    await waitForText(page, 'Note: hi ');
    await cdp.send('Input.imeSetComposition', { text: 'ni', selectionStart: 2, selectionEnd: 2 });
    await page.waitForFunction((y) => window.readCanvasFrame()?.texts.some((t) => Math.abs(t.y - y) < 2 && t.text.endsWith('ni')), input.y, { timeout });
    const preedit = await frame();
    assert(preedit.caret, 'W.Input published candidate geometry during preedit');
    const legacyCaret = await page.evaluate(() => {
      const ex = window.__zenit.exports;
      return ex.zw_caret() ? Array.from(new Float32Array(ex.memory.buffer, ex.zw_caret_ptr(), 4)) : null;
    });
    assert.deepEqual(preedit.caret, legacyCaret, 'FrameMeta agrees with the legacy caret ABI');
    assert(await page.evaluate(([x, y, , h]) => {
      const elem = document.activeElement;
      return elem.matches('textarea[aria-hidden="true"]') && Math.abs(parseFloat(elem.style.left) - x) < 0.1 &&
        Math.abs(parseFloat(elem.style.top) - y) < 0.1 && Math.abs(parseFloat(elem.style.height) - Math.max(h, 12)) < 0.1 &&
        [...document.querySelectorAll('.z-caret')].every((el) => getComputedStyle(el).display === 'none');
    }, preedit.caret), 'the hidden IME follows the drawn caret');
    assert(preedit.rects.some((r) => Math.abs(r.x - preedit.caret[0]) < 1 && Math.abs(r.y - preedit.caret[1]) < 1 && r.w === 1 && Math.abs(r.h - preedit.caret[3]) < 0.1), 'the caret is in the display list');
    await shot('03-preedit');
    await cdp.send('Input.insertText', { text: '你好' });
    await waitForText(page, 'Note: hi 你好');
    await page.keyboard.press('Shift+ArrowLeft');
    await page.waitForFunction(() => {
      const { caret, rects } = window.readCanvasFrame();
      return caret && rects.some((r) => Math.abs(r.x - caret[0]) < 2 && Math.abs(r.y - caret[1]) < 4 && r.w >= 8 && r.w <= 24 && r.h >= 12 && r.h <= 24);
    }, null, { timeout });
    await shot('04-selection');
    console.log(`PASS ${backend} keyboard, CJK preedit/commit, canvas selection and positioned IME`);

    const { list } = initial;
    await page.mouse.move(list.x + 40, list.y + 45);
    await page.mouse.wheel(0, 210);
    await page.waitForFunction(() => window.readCanvasFrame()?.first > 4, null, { timeout });
    const wheel = await frame();
    await shot('05-wheel');
    assert(wheel.thumb && wheel.thumb.y > initial.thumb.y, 'wheel moves the drawn thumb');
    const thumb = wheel.thumb;
    const tx = thumb.x + thumb.w / 2, ty = thumb.y + thumb.h / 2;
    await page.mouse.move(tx, ty);
    await page.mouse.down();
    await page.mouse.move(tx, ty + 66, { steps: 8 });
    await page.waitForFunction(({ top, first }) => {
      const f = window.readCanvasFrame();
      return f?.thumb && Math.abs(f.thumb.y - top - 66) < 3 && f.first > first + 30;
    }, { top: thumb.y, first: wheel.first }, { timeout });
    const dragged = await frame();
    await shot('06-drag');
    await page.mouse.up();
    await pureCanvas(page);
    console.log(`PASS ${backend} ScrollArea wheel and thumb drag (first visible frame ${initial.first} → ${wheel.first} → ${dragged.first})`);

    await page.setViewportSize({ width: 640, height: 560 });
    await waitForCanvasSize(page, [640, 560, 2]);
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: 640, height: 560, deviceScaleFactor: 1.5, mobile: false });
    await waitForCanvasSize(page, [640, 560, 1.5]);
    await shot('07-resized');
    console.log(`PASS ${backend} viewport and DPR resize (900×700@2 → 640×560@2 → 640×560@1.5)`);

    // Swap surfaces with a focused, populated Input and a scrolled list. The
    // native field resumes editing, then the same Zenit state resumes canvas input.
    await page.evaluate(() => window.__zenit.exports.zw_set_surface_mode(0));
    const field = page.locator('#app input.z-field');
    await field.waitFor({ state: 'visible' });
    assert.equal(await field.inputValue(), 'hi 你好');
    assert.equal(await page.locator('#app [data-zid]').filter({ hasText: /^Frame 200$/ }).count(), 1);
    await field.focus();
    await field.evaluate((el) => el.setSelectionRange(el.value.length, el.value.length));
    await page.keyboard.type('!');
    await page.getByText('Note: hi 你好!', { exact: true }).waitFor();
    await page.evaluate(() => {
      const z = window.__zenit;
      const nativeField = document.activeElement;
      nativeField.addEventListener('blur', () => {
        window.grewOnBlur = true;
        z.exports.memory.grow(1);
        z.frameNow(); // reenter during DOM replay while the old views are detached
      }, { once: true });
      z.exports.zw_set_surface_mode(1);
    });
    await waitForText(page, 'Note: hi 你好!');
    await pureCanvas(page);
    await page.keyboard.type('?');
    await waitForText(page, 'Note: hi 你好!?');
    assert.equal((await frame()).first, dragged.first, 'switch preserves ScrollArea position');
    assert(await page.evaluate(() => window.grewOnBlur), 'surface switch exercised native blur reentry and memory growth');
    console.log(`PASS ${backend} live Canvas → DOM → Canvas preserves input, focus and scroll through blur reentry and memory growth`);
  } catch (error) {
    const latest = await frame().catch(() => null);
    if (latest) console.error(`${backend} last frame`, { texts: latest.texts.slice(0, 22), caret: latest.caret, thumb: latest.thumb, first: latest.first });
    throw error;
  } finally {
    await page.close();
  }
}

let browser;
try {
  browser = await chromium.launch({ executablePath, channel: executablePath ? undefined : 'chromium', headless: true,
    args: ['--enable-unsafe-webgpu', '--enable-gpu', ...(process.platform === 'darwin' ? ['--use-angle=metal'] : [])] });
  await exercise(browser, 'webgpu');
  await exercise(browser, 'canvas2d');
  const page = await browser.newPage({ viewport });
  watchPage(page, 'surface override');
  await page.goto(`${url}?surface=dom&renderer=canvas2d`);
  await page.locator('#app input.z-field').waitFor();
  assert.equal(await page.evaluate(() => window.__zenit.exports.zw_surface_mode()), 0);
  assert(await page.getByText('Frame 200', { exact: true }).count());
  await page.route('**/web_gpu/option.html*', (route) => route.fulfill({ contentType: 'text/html', body: `
    <!doctype html><link rel="icon" href="data:,"><main id="app" style="position:fixed;inset:0"></main>
    <script type="module">
      import { startZenit } from '../runtime/zenit-dom.mjs';
      window.__zenit = await startZenit({ wasm: './web-gpu-demo.wasm', container: document.querySelector('#app'),
        storage: null, surface: 'dom', renderer: 'canvas2d' });
    </script>` }));
  await page.goto(new URL('option.html', url).href);
  await page.locator('#app input.z-field').waitFor();
  assert.equal(await page.evaluate(() => window.__zenit.exports.zw_surface_mode()), 0);
  await page.goto(new URL('option.html?surface=canvas', url).href);
  await page.waitForFunction(() => window.__zenit?.perf.islandWords > 0, null, { timeout });
  await pureCanvas(page);
  await page.close();
  console.log('PASS surface option overrides the Zig declaration and ?surface overrides both');
} finally {
  await browser?.close();
  await new Promise((done) => server.close(done));
  clearTimeout(watchdog);
  assert.deepEqual(errors, [], 'browser errors');
}
console.log('ALL PASS (0 console/page errors)');
