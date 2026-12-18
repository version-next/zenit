// Chrome acceptance for both surfaces of the same core-only WASM.
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { mkdir, readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { extname, join, resolve, sep } from 'node:path';

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT_CORE || '../../../e2e/node_modules/playwright-core');
const [web = 'zig-out/web', out = 'zig-out/web-core-e2e'] = process.argv.slice(2);
const root = resolve(web);
const contentTypes = { '.html': 'text/html', '.mjs': 'text/javascript', '.css': 'text/css', '.wasm': 'application/wasm' };
const server = createServer(async (request, response) => {
  try {
    const file = resolve(root, '.' + new URL(request.url, 'http://localhost').pathname);
    if (!file.startsWith(root + sep)) throw new Error('outside web directory');
    const bytes = await readFile(file);
    response.writeHead(200, { 'content-type': contentTypes[extname(file)] || 'application/octet-stream' });
    response.end(bytes);
  } catch {
    response.writeHead(404).end();
  }
});
const deadline = setTimeout(() => {
  console.error('Core browser smoke timed out');
  process.exit(1);
}, 60_000).unref();
const macChrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const executablePath = process.env.CHROME || (existsSync(macChrome) ? macChrome : undefined);
await mkdir(out, { recursive: true });
await new Promise(done => server.listen(0, '127.0.0.1', done));
const url = `http://127.0.0.1:${server.address().port}/web_core/index.html`;
let browser;
try {
  browser = await chromium.launch({ executablePath, args: ['--enable-unsafe-webgpu'] });
  const page = await browser.newPage({ viewport: { width: 640, height: 400 }, deviceScaleFactor: 1 });
  const errors = [];
  page.on('pageerror', err => errors.push(String(err)));
  page.on('console', msg => { if (msg.type() === 'error') errors.push(msg.text()); });
  await page.goto(url);
  const button = page.getByRole('button', { name: 'Increment' });
  const count = page.getByTestId('core-count');
  await count.waitFor();
  assert.equal(await count.textContent(), 'Count: 0');
  const rect = await button.boundingBox();
  assert(rect && rect.width === 144 && rect.height === 44, 'button geometry');
  await page.screenshot({ path: join(out, 'dom-initial.png') });
  await button.click();
  await page.waitForFunction(() => document.querySelector('[data-testid="core-count"]')?.textContent === 'Count: 1');
  await page.screenshot({ path: join(out, 'dom-clicked.png') });
  console.log('pure-core DOM PASS: accessible button, layout and reactive pointer update');

  await page.goto(url + '?surface=canvas');
  const canvas = page.locator('#app canvas');
  await canvas.waitFor();
  assert.equal(await page.getByRole('button', { name: 'Increment' }).count(), 0);
  async function waitForCanvasCount(expected) {
    await page.waitForFunction((value) => {
      const ex = window.__zenit?.exports;
      if (!ex || ex.zw_surface_mode() !== 1 || ex.zw_islands_count() !== 1) return false;
      const strings = new Uint8Array(ex.memory.buffer, ex.zw_island_strs_ptr(0), ex.zw_island_strs_len(0));
      return new TextDecoder().decode(strings).includes(`Count: ${value}`);
    }, expected);
  }
  await waitForCanvasCount(0);
  assert.equal(await page.evaluate(() => window.__zenit.gpu.backend), 'webgpu');
  const before = await page.screenshot({ path: join(out, 'canvas-initial.png') });
  const pixel = await page.evaluate(async png => {
    const bitmap = await createImageBitmap(await (await fetch(`data:image/png;base64,${png}`)).blob());
    const ctx = new OffscreenCanvas(bitmap.width, bitmap.height).getContext('2d');
    ctx.drawImage(bitmap, 0, 0);
    bitmap.close();
    return Array.from(ctx.getImageData(42, 90, 1, 1).data);
  }, before.toString('base64'));
  assert.deepEqual(pixel, [32, 95, 84, 255], 'Canvas draws the button in the browser');
  await page.mouse.click(rect.x + rect.width / 2, rect.y + rect.height / 2);
  await waitForCanvasCount(1);
  const after = await page.screenshot({ path: join(out, 'canvas-clicked.png') });
  assert.notDeepEqual(after, before, 'Canvas pixels update after the click');
  assert.deepEqual(errors, []);
  console.log('pure-core Canvas PASS: one Canvas surface, real pixels and reactive pointer update');
} finally {
  clearTimeout(deadline);
  await browser?.close();
  server.close();
}
