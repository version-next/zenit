// Tiny static server for Web DOM host builds (correct wasm/mjs MIME types).
// Usage: node web/serve.mjs <root> [port]
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { extname, resolve } from 'node:path';
const [root = 'zig-out/web', port = '8765'] = process.argv.slice(2);
const types = { '.html': 'text/html; charset=utf-8', '.mjs': 'text/javascript', '.js': 'text/javascript', '.css': 'text/css', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png' };
createServer(async (req, res) => {
  try {
    let pathname = decodeURIComponent(new URL(req.url, 'http://x').pathname);
    if (pathname.endsWith('/')) pathname += 'index.html';
    const p = resolve(root, '.' + pathname);
    if (!p.startsWith(resolve(root))) throw new Error('outside');
    const body = await readFile(p);
    res.writeHead(200, { 'content-type': types[extname(p)] || 'application/octet-stream', 'cache-control': 'no-store' });
    res.end(body);
  } catch { res.writeHead(404); res.end('not found'); }
}).listen(Number(port), '127.0.0.1', () => console.log(`serving ${resolve(root)} at http://127.0.0.1:${port}/`));
