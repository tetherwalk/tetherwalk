// SPDX-License-Identifier: GPL-3.0-or-later

// Every link inside the player's guide, and every link into one of its headings, resolves.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const root = join(import.meta.dirname, '..');
const read = (p) => readFileSync(join(root, p), 'utf8');
/** GitHub's anchor of a heading. */
const slug = (h) => h.toLowerCase().replace(/[^\p{L}\p{N}_\- ]/gu, '').replace(/ /g, '-');
const anchors = new Set([...read('docs/guide.md').matchAll(/^#{1,6} (.+)$/gm)].map((m) => slug(m[1])));

test('every link in the guide resolves', () => {
  for (const [, target] of read('docs/guide.md').matchAll(/\]\(([^)\s]+)\)/g)) {
    if (/^https?:/.test(target)) continue;
    const [file, anchor] = target.split('#');
    // DISCLAIMER.md sits beside the guide's folder only in the public copy: its source is public/
    if (file) assert.ok(existsSync(join(root, 'docs', file)) || existsSync(join(root, 'public', file.replace('../', ''))), target);
    else assert.ok(anchors.has(anchor), target);
  }
});

test('every link from elsewhere into a heading of the guide resolves', () => {
  for (const p of ['README.md', 'public/README.md', 'public/RELEASE-alpha.md', 'docs/README.md', 'docs/settings.md']) {
    if (!existsSync(join(root, p))) continue; // the public copy has no public/ folder
    for (const [, anchor] of read(p).matchAll(/guide\.md#([^)\s]+)/g)) assert.ok(anchors.has(anchor), `${p}: #${anchor}`);
  }
});
