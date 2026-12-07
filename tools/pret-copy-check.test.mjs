// SPDX-License-Identifier: GPL-3.0-or-later

// Synthetic fixtures only: no pret code lives in this repository.
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { check, normalise, parseAllow } from './pret-copy-check.mjs';

const SCRIPT = fileURLToPath(new URL('./pret-copy-check.mjs', import.meta.url));
const mk = (files) => {
  const d = mkdtempSync(join(tmpdir(), 'pcc-'));
  for (const [f, t] of Object.entries(files)) { mkdirSync(join(d, f, '..'), { recursive: true }); writeFileSync(join(d, f), t); }
  return d;
};
const BLOCK = ['int alpha_function_number_one(void) {', '    int first_local_variable = compute_value(1);', '    int second_local_variable = compute_value(2);',
  '    store_result_somewhere(first_local_variable);', '    store_result_somewhere(second_local_variable);', '    return first_local_variable + second_local_variable;', '}'].join('\n');

test('normalise strips comments and collapses whitespace', () => {
  assert.deepEqual(normalise('  a  =   b; // note\n/* x\n y */ c;\n"//" ;'), ['a = b;', '', 'c;', '"//" ;']);
});

test('a short line shared by both sides is ignored', () => {
  const p = mk({ 'a.c': 'int x = 1;\nreturn 0;\n' }), s = mk({ 'a.c': 'int x = 1;\nreturn 0;\n' });
  const r = check({ patchesDir: p, sources: { s } });
  assert.equal(r.total.lines, 0); assert.equal(r.total.blocks, 0);
});

test('a copied block is detected with file:line on both sides, whatever the whitespace', () => {
  const p = mk({ 'a.c': 'static int mine;\n' + BLOCK.replace(/ {4}/g, '\t') + '\nstatic int other;\n' }), s = mk({ 'src/b.c': '/* hdr */\n\n' + BLOCK + '\n' });
  const r = check({ patchesDir: p, sources: { s } });
  assert.equal(r.total.blocks, 1);
  assert.equal(r.blocks[0].patch, 'a.c:2-8'); assert.equal(r.blocks[0].src, 'src/b.c:3-9');
  assert.equal(r.files['a.c'].blocks, 1); assert.ok(r.total.lines >= 5);
});

test('isolated long matches count as lines but not as a block', () => {
  const L = 'int a_rather_long_shared_statement = 12345;';
  const p = mk({ 'a.c': `${L}\nint unique_one_in_patch_file_only = 1;\n` }), s = mk({ 'b.c': `${L}\nint unique_one_in_source_only = 2;\n` });
  const r = check({ patchesDir: p, sources: { s } });
  assert.equal(r.total.lines, 1); assert.equal(r.total.blocks, 0);
});

test('the allow-list is honoured and needs a reason', () => {
  const allowed = parseAllow('re:^int [a-z_]+ = compute_value\\([0-9]\\);$ | synthetic\n');
  const p = mk({ 'a.c': BLOCK + '\n' }), s = mk({ 'b.c': BLOCK + '\n' });
  const loose = check({ patchesDir: p, sources: { s } });
  const strict = check({ patchesDir: p, sources: { s }, allowed });
  assert.ok(strict.total.lines < loose.total.lines);
  assert.equal(check({ patchesDir: p, sources: { s }, allowed: parseAllow('store_result_somewhere(first_local_variable); | ok\n') }).total.lines, loose.total.lines - 1);
  assert.throws(() => parseAllow('some line without a reason\n'), /needs a reason/);
});

test('a missing source tree is skipped; all missing refuses unless allowed', () => {
  const p = mk({ 'a.c': BLOCK + '\n' }), s = mk({ 'b.c': BLOCK + '\n' });
  const some = check({ patchesDir: p, sources: { s, gone: join(tmpdir(), 'pcc-no-such-dir') } });
  assert.deepEqual(some.skipped, ['gone']); assert.ok(some.log[0].startsWith('SKIP gone'));
  assert.ok(check({ patchesDir: p, sources: { gone: join(tmpdir(), 'pcc-no-such-dir') } }).error);
  assert.equal(check({ patchesDir: p, sources: { gone: join(tmpdir(), 'pcc-no-such-dir') }, allowMissing: true }).total.lines, 0);
});

test('CLI exit codes: 0 clean, 1 above threshold, 2 no source tree', () => {
  const p = mk({ 'a.c': BLOCK + '\n' }), s = mk({ 'b.c': BLOCK + '\n' }), none = join(tmpdir(), 'pcc-no-such-dir'), allow = join(tmpdir(), 'pcc-no-allow');
  const run = (...a) => spawnSync(process.execPath, [SCRIPT, '--patches', p, '--allow', allow, '--quiet', ...a], { encoding: 'utf8', env: { ...process.env, PRET_DIR: none, EXPANSION_DIR: none } });
  assert.equal(run('--source', `emerald=${s}`).status, 1);
  assert.equal(run('--source', `emerald=${s}`, '--max-lines', '99', '--max-blocks', '9').status, 0);
  assert.equal(run().status, 2);
  assert.equal(run('--allow-missing').status, 0);
});
