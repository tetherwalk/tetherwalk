// SPDX-License-Identifier: GPL-3.0-or-later

// Node tests of the phone pad page's logic (portal/project/phone/pad.js, DOM-free): the layout, the D-pad, multi-touch, what is sent and when,
// the credentials, the reconnect delay, the texts. The page itself under a touch screen is portal/phone_page_browser.test.mjs.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { KEYS, KEEPALIVE_MS, dirMask, layout, Pad, Sender, encodeKeys, hello, credential, backoff, TEXT, text } from './project/phone/pad.js';
import { CODES } from './lang.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const inside = (r, s) => r.x >= s.x - 0.01 && r.y >= s.y - 0.01 && r.x + r.w <= s.x + s.w + 0.01 && r.y + r.h <= s.y + s.h + 0.01;
const apart = (a, b) => a.x + a.w <= b.x || b.x + b.w <= a.x || a.y + a.h <= b.y || b.y + b.h <= a.y;
const centre = (r) => [r.x + r.w / 2, r.y + r.h / 2];

test('key bits are the GBA mask', () => {
  assert.deepEqual(Object.values(KEYS).sort((a, b) => a - b), [1, 2, 4, 8, 16, 32, 64, 128, 256, 512]);
});

test('dirMask: dead zone and eight directions', () => {
  assert.equal(dirMask(0.1, 0.1), 0);
  assert.equal(dirMask(1, 0), KEYS.Right);
  assert.equal(dirMask(-1, 0), KEYS.Left);
  assert.equal(dirMask(0, -1), KEYS.Up);
  assert.equal(dirMask(0, 1), KEYS.Down);
  assert.equal(dirMask(1, 1), KEYS.Right | KEYS.Down);
  assert.equal(dirMask(-1, -1), KEYS.Left | KEYS.Up);
  assert.equal(dirMask(1, -1), KEYS.Right | KEYS.Up);
  assert.equal(dirMask(-1, 1), KEYS.Left | KEYS.Down);
});

for (const [name, view, insets] of [
  ['portrait', { w: 390, h: 844 }, { top: 47, bottom: 34 }],
  ['portrait small', { w: 320, h: 568 }, {}],
  ['landscape wide', { w: 1100, h: 500 }, {}],
  ['landscape with notch (overlay)', { w: 844, h: 390 }, { left: 47, right: 47, bottom: 21 }],
]) {
  test(`layout ${name}: every key inside the safe area, none on another`, () => {
    const L = layout(view, insets, 1);
    const names = Object.keys(L.rects);
    assert.deepEqual(names.sort(), ['A', 'B', 'Dpad', 'L', 'R', 'Select', 'Start']);
    for (const n of names) assert.ok(inside(L.rects[n], L.safe), `${n} outside the safe area: ${JSON.stringify(L.rects[n])}`);
    for (let i = 0; i < names.length; i++) for (let j = i + 1; j < names.length; j++) assert.ok(apart(L.rects[names[i]], L.rects[names[j]]), `${names[i]} overlaps ${names[j]}`);
    assert.equal(L.upright, view.h > view.w);
    assert.ok(L.picture.w > 0 && Math.abs(L.picture.w / L.picture.h - 1.5) < 0.01);
  });
}

test('layout: portrait keeps the picture on top and the keys below it', () => {
  const L = layout({ w: 390, h: 844 }, {}, 1);
  assert.ok(L.picture.y + L.picture.h <= L.rects.Dpad.y);
  assert.ok(L.rects.A.x > L.rects.Dpad.x + L.rects.Dpad.w - 1);
});

test('Pad: each finger on its own, the mask is their OR', () => {
  const L = layout({ w: 390, h: 844 }, {}, 1);
  const p = new Pad(L.rects);
  assert.equal(p.press(1, ...centre(L.rects.A)), KEYS.A);
  assert.equal(p.press(2, ...centre(L.rects.B)), KEYS.A | KEYS.B);
  assert.equal(p.press(3, ...centre(L.rects.Start)), KEYS.A | KEYS.B | KEYS.Start);
  assert.equal(p.lift(2), KEYS.A | KEYS.Start);
  assert.equal(p.lift(1), KEYS.Start);
  assert.equal(p.lift(3), 0);
});

test('Pad: the finger on the D-pad keeps steering it; other fingers slide from key to key', () => {
  const L = layout({ w: 390, h: 844 }, {}, 1);
  const p = new Pad(L.rects);
  const [dx, dy] = centre(L.rects.Dpad), r = L.rects.Dpad.w / 2;
  assert.equal(p.press(1, dx + r * 0.8, dy), KEYS.Right);
  assert.equal(p.move(1, dx + r * 0.8, dy - r * 0.8), KEYS.Right | KEYS.Up);
  assert.equal(p.move(1, dx, dy), 0); // dead zone
  assert.equal(p.move(1, dx - r * 0.8, dy), KEYS.Left);
  assert.equal(p.move(1, ...centre(L.rects.A)), KEYS.Right, 'the D-pad finger sliding over A keeps steering and does not press A');
  p.move(1, dx - r * 0.8, dy);
  assert.equal(p.press(2, ...centre(L.rects.A)), KEYS.Left | KEYS.A);
  assert.equal(p.move(2, ...centre(L.rects.B)), KEYS.Left | KEYS.B, 'a button finger slides onto the next key');
  assert.equal(p.move(2, 5, 5), KEYS.Left);
  assert.equal(p.press(3, dx, dy - r * 0.8), KEYS.Left, 'a second finger on the pad does not steer it');
  p.lift(3);
  assert.equal(p.lift(2), KEYS.Left);
  assert.equal(p.lift(1), 0);
});

test('Pad: releaseAll lets go of everything', () => {
  const L = layout({ w: 390, h: 844 }, {}, 1);
  const p = new Pad(L.rects);
  p.press(1, ...centre(L.rects.A)); p.press(2, ...centre(L.rects.L));
  assert.equal(p.releaseAll(), 0);
  assert.equal(p.mask(), 0);
  assert.equal(p.press(5, ...centre(L.rects.Dpad)) , 0);
});

test('encodeKeys: [1][lo][hi][seq lo][seq hi], ten bits only', () => {
  assert.deepEqual([...encodeKeys(0x3ff, 0x1234)], [1, 0xff, 0x03, 0x34, 0x12]);
  assert.deepEqual([...encodeKeys(0xffff, 1)], [1, 0xff, 0x03, 1, 0]);
});

test('Sender: sends at once on a change, repeats every KEEPALIVE_MS, nothing in between', () => {
  const s = new Sender();
  assert.equal(s.change(0, 0), null);
  assert.deepEqual([...s.change(KEYS.A, 1000)], [1, 1, 0, 1, 0]);
  assert.equal(s.change(KEYS.A, 1010), null);
  assert.equal(s.tick(1000 + KEEPALIVE_MS - 1), null);
  assert.deepEqual([...s.tick(1000 + KEEPALIVE_MS)], [1, 1, 0, 1, 0], 'the keepalive repeats the held mask');
  assert.equal(s.tick(1000 + KEEPALIVE_MS + 1), null);
  assert.deepEqual([...s.change(0, 1300)], [1, 0, 0, 2, 0]);
  assert.ok(s.tick(1300 + KEEPALIVE_MS), 'silence is never allowed, a released pad still pings');
});

test('Sender: the sequence wraps at 16 bits', () => {
  const s = new Sender();
  s.seq = 0xffff;
  assert.deepEqual([...s.change(1, 0)].slice(3), [0, 0]);
});

test('hello and credential', () => {
  assert.deepEqual(JSON.parse(hello({ token: 't', ua: 'x' })), { t: 'hello', token: 't', code: '', key: '', ua: 'x' });
  assert.equal(JSON.parse(hello({ code: 'ab3d' })).code, 'AB3D');
  assert.equal(credential({ token: 't', key: 'k', code: 'c' }), 'token');
  assert.equal(credential({ token: '', key: 'k', code: 'c' }), 'key');
  assert.equal(credential({ token: '', key: '', code: 'c' }), 'code');
  assert.equal(credential({ token: '', key: '', code: '' }), '');
});

test('backoff: quick, then capped at 3 s', () => {
  assert.deepEqual([0, 1, 2, 3, 4, 5, 50].map(backoff), [400, 800, 1600, 3000, 3000, 3000, 3000]);
});

test('texts: every app language with the same keys; unknown falls back to English', () => {
  const keys = Object.keys(TEXT.en).sort();
  for (const l of CODES) assert.deepEqual(Object.keys(TEXT[l]).sort(), keys, l);
  assert.equal(text('es-ES'), TEXT.es);
  assert.equal(text('pt-PT'), TEXT.pt);
  assert.equal(text('in-ID'), TEXT.id); // old Android's code for Indonesian
  assert.equal(text('ja-JP'), TEXT.en);
  assert.equal(text(undefined), TEXT.en);
});

test('page files: strict CSP friendly (no inline style, no inline script, no outside address)', () => {
  const html = readFileSync(join(here, 'project/phone/index.html'), 'utf8');
  assert.ok(!/\sstyle=/.test(html) && !/<script(?![^>]*\ssrc=)/.test(html) && !/https?:\/\//.test(html));
  const man = JSON.parse(readFileSync(join(here, 'project/phone/manifest.webmanifest'), 'utf8'));
  assert.ok(['fullscreen', 'standalone'].includes(man.display));
  for (const f of ['phone.js', 'pad.js', 'phone.css']) assert.ok(!/https?:\/\//.test(readFileSync(join(here, 'project/phone', f), 'utf8').replace(/\/\/.*$/gm, '')), f);
});
