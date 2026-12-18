import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { basename } from 'node:path';
import { gzipSync } from 'node:zlib';

const files = process.argv.slice(2);
assert.equal(files.length, 3, 'expected the pure-core, DOM, and Canvas WASM binaries');
console.log('WASM bytes (gzip level 9)');
for (const file of files) {
  const wasm = await readFile(file);
  assert(wasm.length && WebAssembly.validate(wasm), `invalid wasm: ${file}`);
  console.log(`${basename(file)} raw=${wasm.length} gzip=${gzipSync(wasm, { level: 9 }).length}`);
}
