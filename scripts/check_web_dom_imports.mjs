import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { basename } from 'node:path';

const [wasm] = process.argv.slice(2);
assert(wasm, 'usage: node scripts/check_web_dom_imports.mjs <app.wasm>');
const module = await WebAssembly.compile(await readFile(wasm));
const envImports = WebAssembly.Module.imports(module).filter(({ module }) => module === 'env');
assert.equal(envImports.length, 0, `unexpected Web DOM wasm imports: ${envImports.map(({ name }) => `env.${name}`).join(', ')}`);
console.log(`${basename(wasm)} imports PASS: 0 env imports`);
