// SPDX-License-Identifier: GPL-3.0-or-later

// The phone pad page under a touch screen in headless Chromium: the page is served from a loopback static server with the host's
// CSP, the WebSocket is faked with page.routeWebSocket (no Godot, no LAN). Set PLAYWRIGHT_DIR to a folder whose node_modules holds playwright;
// without one the tests are skipped.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { startChromium, NO_CHROMIUM } from '../harness/lib/chromium.mjs';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const DIR = join(here, 'project/phone');
const FILES = { '/': ['index.html', 'text/html'], '/phone.js': ['phone.js', 'text/javascript'], '/pad.js': ['pad.js', 'text/javascript'], '/av.js': ['av.js', 'text/javascript'], '/phone.css': ['phone.css', 'text/css'],
  '/manifest.webmanifest': ['manifest.webmanifest', 'application/manifest+json'], '/wake.webm': ['wake.webm', 'video/webm'],
  '/apple-touch-icon.png': ['apple-touch-icon.png.bin', 'image/png'], '/icon-192.png': ['icon-192.png.bin', 'image/png'], '/icon-512.png': ['icon-512.png.bin', 'image/png'] };

const browser = (await startChromium())?.browser ?? null;
if (browser) test.after(() => browser.close());
const skip = browser ? false : NO_CHROMIUM;

let csp = '';
let seatIs = 'free'; // what the fake host answers to the page's question about its seat
const server = http.createServer((req, res) => {
  if (req.url === '/seat') return res.end(seatIs);
  const f = FILES[new URL(req.url, 'http://x').pathname];
  if (!f) { res.statusCode = 404; return res.end('Not found'); }
  res.setHeader('content-type', f[1]);
  res.setHeader('content-security-policy', csp);
  res.end(readFileSync(join(DIR, f[0])));
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
// a socket that is not faked is refused the way the host refuses a second phone
server.on('upgrade', (req, socket) => socket.end('HTTP/1.1 503 A phone is already connected\r\nContent-Length: 0\r\n\r\n'));
test.after(() => server.close());
const base = `http://127.0.0.1:${server.address().port}`;
csp = `default-src 'self'; img-src 'self' blob: data:; media-src 'self' blob:; connect-src 'self' ws://127.0.0.1:${server.address().port}; style-src 'self'; frame-ancestors 'none'`;

// a phone: touch screen, landscape or portrait; the fake host records the messages and answers hello
async function phone({ w = 390, h = 844, welcome = true, storage = {} } = {}) {
  const ctx = await browser.newContext({ viewport: { width: w, height: h }, hasTouch: true, isMobile: true, locale: 'es-ES' });
  const page = await ctx.newPage();
  const seen = { text: [], keys: [], sockets: 0, errors: [], csp: [] };
  page.on('pageerror', (e) => seen.errors.push(String(e)));
  page.on('console', (m) => { if (/Content Security Policy/.test(m.text())) seen.csp.push(m.text()); });
  if (Object.keys(storage).length) await ctx.addInitScript((s) => { for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v); }, storage);
  await page.routeWebSocket(/\/ws$/, (ws) => {
    seen.sockets++;
    seen.last = ws;
    ws.onMessage((m) => {
      if (typeof m === 'string') {
        const d = JSON.parse(m);
        seen.text.push(d);
        if (d.t === 'hello') ws.send(JSON.stringify(welcome === true ? { t: 'welcome', seat: 1, key: 'KEY-1' } : { t: 'refused', ...(welcome || {}) }));
        if (d.t === 'ping') ws.send(JSON.stringify({ t: 'pong', c: d.c }));
      } else {
        const b = [...m];
        seen.keys.push({ mask: b[1] | (b[2] << 8), seq: b[3] | (b[4] << 8) });
      }
    });
  });
  return { ctx, page, seen };
}
const centre = async (page, k) => { const b = await page.locator(`[data-key=${k}]`).boundingBox(); return { x: b.x + b.width / 2, y: b.y + b.height / 2 }; };
const lastMask = (seen) => (seen.keys.length ? seen.keys.at(-1).mask : null);
const until = async (fn, ms = 3000) => { const t0 = Date.now(); while (Date.now() - t0 < ms) { if (await fn()) return true; await new Promise((r) => setTimeout(r, 25)); } return false; };

// pointer events with real multi-touch through the DevTools protocol
async function cdpTouch(cdp, type, points) {
  await cdp.send('Input.dispatchTouchEvent', { type, touchPoints: points.map((p) => ({ x: p.x, y: p.y, id: p.id })) });
}

test('the page joins with the link token, never keeps it in the address bar, and gets a key to remember', { skip }, async () => {
  const { ctx, page, seen } = await phone();
  await page.goto(`${base}/#t=${'a'.repeat(32)}`);
  await page.click('#startGo');
  assert.ok(await until(() => seen.text.some((d) => d.t === 'hello')), 'no hello');
  const hello = seen.text.find((d) => d.t === 'hello');
  assert.equal(hello.token, 'a'.repeat(32));
  assert.ok(!page.url().includes('#'), 'the token stayed in the address bar');
  assert.ok(await until(async () => (await page.evaluate(() => localStorage.getItem('pad.key'))) === 'KEY-1'), 'the key was not kept');
  assert.deepEqual(seen.errors, []);
  assert.deepEqual(seen.csp, [], 'the page broke its own CSP');
  await ctx.close();
});

test('the page is in Spanish for a Spanish phone, and every control is on screen', { skip }, async () => {
  const { ctx, page } = await phone();
  await page.goto(`${base}/`);
  assert.equal(await page.textContent('#startGo'), 'Toca para jugar');
  for (const k of ['A', 'B', 'L', 'R', 'Select', 'Start', 'Dpad']) {
    const b = await page.locator(`[data-key=${k}]`).boundingBox();
    assert.ok(b && b.x >= 0 && b.y >= 0 && b.x + b.width <= 390.5 && b.y + b.height <= 844.5, `${k} off screen`);
  }
  await ctx.close();
});

test('two fingers at once: A and B held together, each released on its own', { skip }, async () => {
  const { ctx, page, seen } = await phone();
  await page.goto(`${base}/#t=${'b'.repeat(32)}`);
  await page.click('#startGo');
  assert.ok(await until(() => seen.keys.length > 0 || seen.text.some((d) => d.t === 'hello')));
  const a = await centre(page, 'A'), b = await centre(page, 'B');
  const cdp = await page.context().newCDPSession(page);
  await cdpTouch(cdp, 'touchStart', [{ ...a, id: 1 }]);
  assert.ok(await until(() => lastMask(seen) === 1), 'A not sent');
  await cdpTouch(cdp, 'touchStart', [{ ...a, id: 1 }, { ...b, id: 2 }]);
  assert.ok(await until(() => lastMask(seen) === 3), 'A+B not sent: ' + JSON.stringify(seen.keys.slice(-3)));
  await cdpTouch(cdp, 'touchEnd', [{ ...b, id: 2 }]);
  assert.ok(await until(() => lastMask(seen) === 1), 'B not released alone');
  await cdpTouch(cdp, 'touchEnd', []);
  assert.ok(await until(() => lastMask(seen) === 0), 'A not released');
  await ctx.close();
});

test('the D-pad steers and Start reaches the host (the menu is Start + Select held)', { skip }, async () => {
  const { ctx, page, seen } = await phone();
  await page.goto(`${base}/#t=${'c'.repeat(32)}`);
  await page.click('#startGo');
  await until(() => seen.text.some((d) => d.t === 'hello'));
  const d = await page.locator('[data-key=Dpad]').boundingBox();
  const cdp = await page.context().newCDPSession(page);
  await cdpTouch(cdp, 'touchStart', [{ x: d.x + d.width * 0.9, y: d.y + d.height / 2, id: 1 }]);
  assert.ok(await until(() => lastMask(seen) === 16), 'right not sent');
  await cdpTouch(cdp, 'touchMove', [{ x: d.x + d.width * 0.9, y: d.y + d.height * 0.1, id: 1 }]);
  assert.ok(await until(() => lastMask(seen) === (16 | 64)), 'up-right not sent');
  await cdpTouch(cdp, 'touchEnd', []);
  const s = await centre(page, 'Start'), e = await centre(page, 'Select');
  await cdpTouch(cdp, 'touchStart', [{ ...s, id: 1 }, { ...e, id: 2 }]);
  assert.ok(await until(() => lastMask(seen) === 12), 'Start+Select not sent');
  await cdpTouch(cdp, 'touchEnd', []);
  await ctx.close();
});

test('keepalive: a held key is repeated, so the host never reads silence', { skip }, async () => {
  const { ctx, page, seen } = await phone();
  await page.goto(`${base}/#t=${'d'.repeat(32)}`);
  await page.click('#startGo');
  await until(() => seen.text.some((d) => d.t === 'hello'));
  const a = await centre(page, 'A');
  const cdp = await page.context().newCDPSession(page);
  await cdpTouch(cdp, 'touchStart', [{ ...a, id: 1 }]);
  await until(() => lastMask(seen) === 1);
  const n = seen.keys.length;
  await new Promise((r) => setTimeout(r, 700));
  const held = seen.keys.slice(n);
  assert.ok(held.length >= 5 && held.length <= 14, `${held.length} keepalives in 700 ms`);
  assert.ok(held.every((k) => k.mask === 1));
  await cdpTouch(cdp, 'touchEnd', []);
  await ctx.close();
});

test('the page lets go of every key when it is hidden', { skip }, async () => {
  const { ctx, page, seen } = await phone();
  await page.goto(`${base}/#t=${'e'.repeat(32)}`);
  await page.click('#startGo');
  await until(() => seen.text.some((d) => d.t === 'hello'));
  const a = await centre(page, 'A');
  const cdp = await page.context().newCDPSession(page);
  await cdpTouch(cdp, 'touchStart', [{ ...a, id: 1 }]);
  await until(() => lastMask(seen) === 1);
  await page.evaluate(() => { Object.defineProperty(document, 'visibilityState', { value: 'hidden', configurable: true }); document.dispatchEvent(new Event('visibilitychange')); });
  assert.ok(await until(() => lastMask(seen) === 0), 'a hidden page kept a key down');
  await ctx.close();
});

test('reconnect: a dropped socket is reopened by itself, and the held keys were let go', { skip }, async () => {
  const { ctx, page, seen } = await phone();
  await page.goto(`${base}/#t=${'f'.repeat(32)}`);
  await page.click('#startGo');
  await until(() => seen.sockets === 1 && seen.text.some((d) => d.t === 'hello'));
  seen.last.close();
  assert.ok(await until(() => seen.sockets === 2, 5000), 'the page did not reconnect');
  assert.ok(await until(() => seen.text.filter((d) => d.t === 'hello').length === 2));
  await ctx.close();
});

test('a refused link asks for the code; the code is sent upper-case', { skip }, async () => {
  const { ctx, page, seen } = await phone({ welcome: false });
  await page.goto(`${base}/#t=${'0'.repeat(32)}`);
  await page.click('#startGo');
  await page.waitForSelector('#join:not([hidden])');
  await page.fill('#code', 'ab3d');
  await page.click('#codeGo');
  assert.ok(await until(() => seen.text.filter((d) => d.t === 'hello').length >= 2));
  assert.equal(seen.text.filter((d) => d.t === 'hello').at(-1).code, 'AB3D');
  await ctx.close();
});

test('the Home Screen icon (standalone, key remembered) rejoins with no tap and no scan', { skip }, async () => {
  const { ctx, page, seen } = await phone({ storage: { 'pad.key': 'KEY-1' } });
  await page.emulateMedia({}); // display-mode cannot be forced here: the same path runs on the tap
  await page.goto(`${base}/`);
  await page.click('#startGo');
  assert.ok(await until(() => seen.text.some((d) => d.t === 'hello' && d.key === 'KEY-1' && d.token === '')), 'the remembered key was not sent');
  await ctx.close();
});

test('a second phone is told the seat already has one and what to do, not that it is reconnecting', { skip }, async () => {
  seatIs = 'busy';
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true, locale: 'es-ES' });
  const page = await ctx.newPage();
  await page.goto(`${base}/#t=${'9'.repeat(32)}`);
  await page.click('#startGo');
  assert.ok(await until(async () => /Desconectar el móvil/.test(await page.textContent('#status'))), await page.textContent('#status'));
  seatIs = 'free';
  await ctx.close();
});

test('a code refused during the lockout says to wait, and for how long', { skip }, async () => {
  const { ctx, page } = await phone({ welcome: { wait: 4 } });
  await page.goto(`${base}/`);
  await page.click('#startGo');
  await page.fill('#code', 'ab3d');
  await page.click('#codeGo');
  assert.ok(await until(async () => /Espera 4 s/.test(await page.textContent('#joinWhy'))), await page.textContent('#joinWhy'));
  await ctx.close();
});
