// SPDX-License-Identifier: GPL-3.0-or-later

// The bug form (bug_report.yml) and the values the app opens it with (portal/project/report_link.gd): every value of its tables is an
// option of the form, and every field it fills is an id of the form. A change in one of the two files without the other turns this red.
import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const REL = join('.github', 'ISSUE_TEMPLATE', 'bug_report.yml');
// the project keeps the public files under public/; the public repository has them at its root
const FORM = [join(ROOT, 'public', REL), join(ROOT, REL)].find(existsSync);
const form = readFileSync(FORM, 'utf8');
const link = readFileSync(join(ROOT, 'portal', 'project', 'report_link.gd'), 'utf8');

// No YAML library in the tree: a reader for the shape this form has (a field per "  - type:", its options one per line)
const fields = new Map(form.split(/^  - type: /m).slice(1).flatMap((block) => {
  const id = /^    id: (\w+)$/m.exec(block)?.[1];
  const options = [...block.matchAll(/^        - (.+)$/gm)].map((m) => m[1].trim());
  return id ? [[id, { type: block.split('\n')[0], options }]] : [];
}));

function table(name) {
  const body = new RegExp(`^const ${name} := \\{(.*)\\}`, 'm').exec(link)?.[1];
  assert.ok(body, `no table ${name} in report_link.gd`);
  return [...body.matchAll(/"[^"]+": "([^"]+)"/g)].map((m) => m[1]);
}

test('bug form: every value the app fills is an option of the form', () => {
  for (const [id, name] of [['device', 'DEVICE_OPTIONS'], ['game', 'GAME_OPTIONS'], ['language', 'LANGUAGE_OPTIONS']]) {
    assert.equal(fields.get(id)?.type, 'dropdown', id);
    const values = table(name);
    assert.ok(values.length > 1, name);
    for (const value of values) assert.ok(fields.get(id).options.includes(value), `${name}: "${value}" is not an option of "${id}"`);
  }
});

test('bug form: the filled fields are ids of the form, and the free boxes are not among them', () => {
  const names = [...(/^const BUG_FIELDS := \[(.*)\]$/m.exec(link)?.[1] ?? '').matchAll(/"(\w+)"/g)].map((m) => m[1]);
  assert.deepEqual(names, ['version', 'device', 'system', 'game', 'language']);
  for (const id of names) assert.ok(fields.has(id), id);
});

test('bug form: how you were playing lists two homes over a virtual network', () => {
  const options = fields.get('mode')?.options ?? [];
  assert.match(options[0], /side by side, each on their own device/);
  assert.match(options[1], /another home.*virtual network \(for example Tailscale/);
});

// Public issue 7: one PC with a window on each of two monitors, and none of the options fitted.
test('bug form: how you were playing lists two windows on one PC, apart from two players in one window', () => {
  const options = fields.get('mode')?.options ?? [];
  assert.ok(options.includes('Two players in one window on one PC'), 'one window');
  assert.ok(options.includes('Two windows on one PC (for example one on each monitor)'), 'two windows');
});
