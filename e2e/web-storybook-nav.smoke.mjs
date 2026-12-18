// web-storybook-nav.smoke.mjs: every story of the browser Storybook mounts.
//
// Loads zig-out/web/storybook in Chrome (1100x1000, the native window), opens every
// story through the sidebar like a user (wheel-scrolls the nav list, clicks
// nav.<key>) and fails on:
//   - a page error or console error (a wasm trap surfaces as a page error);
//   - a story panel (story.<key>) that never appears;
//   - a wasm stack pointer that is not back at its base between events (a trap
//     leaves it unwound, and every later call into the instance traps too);
//   - a peak wasm stack above half of the reserve (build.zig web_stack_size).
// The stack sits first in linear memory and starts zeroed, so its lowest non-zero
// byte after the run is the high-water mark.
//
// Usage: PLAYWRIGHT_CORE=<path> node e2e/web-storybook-nav.smoke.mjs [web root] [key,key]
// Gate: zig build test-web-storybook
import { createServer } from 'node:http';
import { existsSync, readFileSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { extname, resolve } from 'node:path';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const pw = require(process.env.PLAYWRIGHT_CORE || './node_modules/playwright-core');
const [root = 'zig-out/web', only = ''] = process.argv.slice(2);
const main = readFileSync(new URL('../examples/storybook/main.zig', import.meta.url), 'utf8');
const all = [...main.matchAll(/\.key = "([a-z0-9_]+)"/g)].map((m) => m[1]);
const keys = only ? only.split(',') : all;

const types = { '.html': 'text/html', '.mjs': 'text/javascript', '.css': 'text/css', '.wasm': 'application/wasm' };
const server = createServer(async (req, res) => {
  try {
    const p = resolve(root, '.' + decodeURIComponent(new URL(req.url, 'http://x').pathname));
    if (!p.startsWith(resolve(root))) throw new Error('outside');
    const body = await readFile(p);
    res.writeHead(200, { 'content-type': types[extname(p)] || 'application/octet-stream' });
    res.end(body);
  } catch { res.writeHead(404); res.end(); }
}).listen(0, '127.0.0.1');
await new Promise((r) => server.once('listening', r));

const watchdog = setTimeout(() => {
  console.error('Storybook navigation smoke exceeded its 10-minute deadline');
  process.exit(1);
}, 600_000).unref();
const macChrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const executablePath = process.env.CHROME || (existsSync(macChrome) ? macChrome : undefined);
const browser = await pw.chromium.launch({ executablePath, channel: executablePath ? undefined : 'chromium', headless: true,
  args: ['--enable-unsafe-webgpu', '--enable-gpu', ...(process.platform === 'darwin' ? ['--use-angle=metal'] : [])] });
const page = await browser.newPage({ viewport: { width: 1100, height: 1000 }, deviceScaleFactor: 2 });
const errors = [];
page.on('console', (m) => { if (m.type() === 'error') errors.push(`[console] ${m.text()}`); });
page.on('pageerror', (e) => errors.push(`[pageerror] ${e.message}\n${e.stack || ''}`));
page.on('crash', () => errors.push('[crash] page crashed'));

let failures = 0;
const fail = (msg) => { console.log(`FAIL ${msg}`); failures++; };
const rectOf = (sel) => page.evaluate((sel) => {
  const el = document.querySelector(sel);
  if (!el) return null;
  const r = el.getBoundingClientRect();
  return { x: r.x, y: r.y, w: r.width, h: r.height };
}, sel);
const stackPointer = () => page.evaluate(() => window.__zenit.exports.__stack_pointer.value);

try {
  await page.goto(`http://127.0.0.1:${server.address().port}/storybook/index.html`);
  await page.waitForFunction(() => window.__zenit && window.__zenit.perf.frames > 0, null, { timeout: 30000 });
  await page.waitForTimeout(500);
  // Between events nothing runs in wasm: the stack pointer is at its base, the top of the reserve.
  const base = await stackPointer();
  let seen = errors.length;
  let mounted = 0;
  for (const k of keys) {
    await page.mouse.move(1, 1);
    for (let i = 0; i < 3; i++) await page.keyboard.press('Escape');
    // Bring nav.<key> into the sidebar's visible band with the wheel, then click it.
    let r = null;
    for (let step = 0; step < 40; step++) {
      r = await rectOf(`[data-testid="nav.${k}"]`);
      if (!r) break;
      if (r.y > 190 && r.y + r.h < 960) break;
      await page.mouse.move(200, 600);
      await page.mouse.wheel(0, Math.max(-600, Math.min(600, r.y - 500)));
      await page.waitForTimeout(120);
    }
    if (!r) { fail(`${k}: nav.${k} is not in the sidebar`); continue; }
    await page.mouse.click(r.x + Math.min(40, r.w / 2), r.y + r.h / 2);
    await page.mouse.move(-1, -1);
    const panel = await page.waitForSelector(`[data-testid="story.${k}"]`, { state: 'attached', timeout: 5000 }).catch(() => null);
    // Two frames past the mount: effects and deferred work of the new story have run.
    await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
    const sp = await stackPointer();
    const fresh = errors.slice(seen);
    seen = errors.length;
    if (!panel) fail(`${k}: story.${k} did not mount`);
    if (sp !== base) fail(`${k}: wasm stack pointer ${sp} is not back at its base ${base}${sp <= 0 ? ' (stack overflow)' : ''}`);
    if (fresh.length) fail(`${k}: ${fresh.length} page error(s); first: ${fresh[0].split('\n').slice(0, 12).join('\n     ')}`);
    if (panel && sp === base && !fresh.length) mounted++;
  }
  const lowest = await page.evaluate((base) => {
    const m = new Uint8Array(window.__zenit.exports.memory.buffer, 0, base);
    let i = 0;
    while (i < base && m[i] === 0) i++;
    return i;
  }, base);
  const peak = base - lowest;
  const mib = (n) => (n / 1048576).toFixed(2);
  console.log(`stories mounted: ${mounted}/${keys.length}; page errors: ${errors.length}`);
  console.log(`wasm stack: peak ${mib(peak)} MiB of ${mib(base)} MiB (${(100 * peak / base).toFixed(1)}%)`);
  if (peak > base / 2) fail(`peak wasm stack ${mib(peak)} MiB is above half of the ${mib(base)} MiB reserve; raise web_stack_size in build.zig or shrink the deepest view`);
} catch (err) {
  fail(`smoke aborted: ${err.message}${errors.length ? `\n     first page error: ${errors[0]}` : ''}`);
} finally {
  clearTimeout(watchdog);
  await browser.close();
  server.close();
}
console.log(failures ? `web storybook navigation: ${failures} failure(s)` : 'web storybook navigation: OK');
process.exit(failures ? 1 : 0);
