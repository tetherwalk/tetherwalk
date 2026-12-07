// SPDX-License-Identifier: GPL-3.0-or-later

// The launcher icon generator (tools/launcher-icons.mjs): sizes, layers and that the committed PNGs match the SVG sources.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { inflateSync } from 'node:zlib';
import { build, buildExtra, readGrid } from './launcher-icons.mjs';
import { generate } from './emblem-pixels.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const OUT = join(root, 'portal', 'project', 'launcher-icons');

function decode(png) {
  assert.deepEqual([...png.subarray(0, 8)], [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const side = png.readUInt32BE(16);
  assert.equal(png.readUInt32BE(20), side);
  let idat = Buffer.alloc(0);
  for (let o = 8; o < png.length;) {
    const len = png.readUInt32BE(o);
    if (png.toString('latin1', o + 4, o + 8) === 'IDAT') idat = Buffer.concat([idat, png.subarray(o + 8, o + 8 + len)]);
    o += 12 + len;
  }
  const raw = inflateSync(idat);
  const at = (x, y) => [...raw.subarray(y * (side * 4 + 1) + 1 + x * 4, y * (side * 4 + 1) + 1 + x * 4 + 4)];
  return { side, at };
}

const files = build();

test('the four PNGs have the sizes the Android export asks for', () => {
  assert.equal(decode(files['main-192.png']).side, 192);
  for (const n of ['foreground-432.png', 'background-432.png', 'monochrome-432.png']) assert.equal(decode(files[n]).side, 432);
});

test('main icon: transparent chamfered corner, ink tile, paper mark cells', () => {
  const { at } = decode(files['main-192.png']);
  assert.equal(at(0, 0)[3], 0);
  assert.deepEqual(at(96, 16), [0x0c, 0x0e, 0x12, 255]);
  const mark = readGrid(readFileSync(join(root, 'tools/launcher-icons/icon-app.svg'), 'utf8'));
  let paper = 0;
  for (const row of mark.px) for (const c of row) if (c[3] && c[0] === 0xec) paper++;
  assert.ok(paper > 0);
});

test('adaptive layers: background is flat ink, foreground and monochrome keep the mark inside the 264 px safe zone', () => {
  const bg = decode(files['background-432.png']);
  assert.deepEqual(bg.at(0, 0), [0x0c, 0x0e, 0x12, 255]);
  assert.deepEqual(bg.at(431, 431), [0x0c, 0x0e, 0x12, 255]);
  for (const n of ['foreground-432.png', 'monochrome-432.png']) {
    const d = decode(files[n]);
    let lo = 432, hi = -1, drawn = 0;
    for (let y = 0; y < 432; y++) for (let x = 0; x < 432; x++) if (d.at(x, y)[3]) { drawn++; lo = Math.min(lo, x, y); hi = Math.max(hi, x, y); }
    assert.ok(drawn > 0, n);
    assert.ok(lo >= (432 - 264) / 2 && hi < (432 + 264) / 2, `${n} leaves the safe zone: ${lo}..${hi}`);
  }
  const mono = decode(files['monochrome-432.png']);
  for (let y = 0; y < 432; y += 3) for (let x = 0; x < 432; x += 3) {
    const p = mono.at(x, y);
    assert.ok(p[3] === 0 || (p[0] === 255 && p[1] === 255 && p[2] === 255), 'monochrome is one colour');
  }
});

test('the committed PNGs match what the sources draw', () => {
  for (const [name, data] of Object.entries(files)) {
    const p = join(OUT, name);
    assert.ok(existsSync(p), `${name} is missing: run node tools/launcher-icons.mjs`);
    assert.ok(readFileSync(p).equals(data), `${name} is stale: run node tools/launcher-icons.mjs`);
  }
});

test('every Android preset points its four launcher icon options at a generated file', () => {
  const cfg = readFileSync(join(root, 'portal', 'project', 'export_presets.cfg'), 'utf8');
  const want = {
    main_192x192: 'main-192.png',
    adaptive_foreground_432x432: 'foreground-432.png',
    adaptive_background_432x432: 'background-432.png',
    adaptive_monochrome_432x432: 'monochrome-432.png',
  };
  const presets = cfg.split(/\n\[preset\.\d+\]\n/).slice(1).filter((p) => /^platform="Android"$/m.test(p));
  assert.ok(presets.length >= 2, 'the Android presets are found');
  for (const p of presets) {
    for (const [opt, file] of Object.entries(want)) {
      assert.ok(p.includes(`launcher_icons/${opt}="res://launcher-icons/${file}"`), `${opt} -> ${file}`);
      assert.ok(existsSync(join(OUT, file)));
    }
  }
  assert.ok(existsSync(join(OUT, '.gdignore')), 'the folder stays out of the Godot import and the pack');
});

test('the window icon and the phone page icons are the brand mark and match the committed files', () => {
  const extra = buildExtra();
  assert.deepEqual(Object.keys(extra).sort(), ['icon.png', 'phone/apple-touch-icon.png.bin', 'phone/icon-192.png.bin', 'phone/icon-512.png.bin']);
  for (const [name, data] of Object.entries(extra)) {
    const p = join(root, 'portal', 'project', name);
    assert.ok(existsSync(p), `${name} is missing: run node tools/launcher-icons.mjs`);
    assert.ok(readFileSync(p).equals(data), `${name} is stale: run node tools/launcher-icons.mjs`);
  }
});

test('the in-app emblem data (brand_mark.gd) matches mark-links.svg', () => {
  const p = join(root, 'portal', 'project', 'brand_mark.gd');
  assert.ok(readFileSync(p, 'utf8') === generate(), 'brand_mark.gd is stale: run node tools/emblem-pixels.mjs');
});
