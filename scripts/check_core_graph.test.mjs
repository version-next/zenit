import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const checker = resolve(process.argv[2]);
const directory = mkdtempSync(join(tmpdir(), 'zenit-core-graph-'));
const root = join(directory, 'root.zig');
const dependency = join(directory, 'dependency.zig');
const leaf = join(directory, 'leaf.zig');
const args = ['--source', root, '--source', dependency, '--import', 'core'];

function run(extraArgs = [], expectedError) {
  const result = spawnSync(checker, [...args, ...extraArgs], { encoding: 'utf8', timeout: 10_000 });
  assert.ifError(result.error);
  assert.equal(result.signal, null);
  if (expectedError) {
    assert.notEqual(result.status, 0, result.stderr);
    assert.match(result.stderr, expectedError);
    assert.doesNotMatch(result.stderr, /module graph PASS/);
  } else {
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, /module graph PASS/);
  }
}

try {
  writeFileSync(root, 'const dep = @import("dependency.zig");');
  writeFileSync(dependency, 'const leaf = @import("leaf.zig");');
  writeFileSync(leaf, '// @import("components/mod.zig")\nconst str = "@import(\\"devtools\\")";');
  run();
  for (const name of ['ui_libs', 'zenit_icons', 'zenit_system_icons', 'zenit_piece_tree', 'devtools']) {
    run(['--import', name], /forbidden named import/);
  }
  for (const source of ['components/mod.zig', 'piece_tree.zig', 'devtools/source_link.zig']) {
    writeFileSync(leaf, `const forbidden = @import("${source}");`);
    run([], /leaf\.zig imports/);
  }
  writeFileSync(leaf, 'const missing = @import("missing.zig");');
  run([], /FileNotFound/);
  console.log('pure-core graph guard rejects forbidden modules, transitive source imports and missing files');
} finally {
  rmSync(directory, { recursive: true, force: true });
}
