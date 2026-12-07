// SPDX-License-Identifier: GPL-3.0-or-later

// End to end: the real page in headless Chromium against a real PhoneServer run by Godot (check_phone.gd with PHONE_SERVE_SECONDS),
// which streams synthetic pictures and sound. Asserts pixels on the canvas and the audio chunks the page scheduled; no screenshots are taken.
// Needs Godot and a folder with playwright (PLAYWRIGHT_DIR); without them the test is skipped. Godot is spawned directly: run this file under
// the same lock as every other Godot run (flock ~/.cache/tetherwalk-godot.lock node --test portal/phone_av_browser.test.mjs).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { findGodot, ownPorts } from '../harness/lib/platform.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const GODOT = findGodot();

async function startBrowser() {
  const require = createRequire(import.meta.url);
  for (const dir of [process.env.PLAYWRIGHT_DIR, null].filter((d) => d !== undefined)) {
    try { return await (dir ? createRequire(join(dir, 'package.json')) : require)('playwright').chromium.launch(); } catch { /* next */ }
  }
  return null;
}
const browser = GODOT && existsSync(GODOT) ? await startBrowser() : null;
if (browser) test.after(() => browser.close());
const skip = browser ? false : 'no Godot or no headless Chromium (set GODOT and PLAYWRIGHT_DIR)';

const until = async (fn, ms = 8000) => { const t0 = Date.now(); while (Date.now() - t0 < ms) { if (await fn()) return true; await new Promise((r) => setTimeout(r, 40)); } return false; };

// the host: Godot's check_phone.gd in serve mode
function host(seconds) {
  const out = { url: null, lines: [], log: '' };
  const child = spawn(GODOT, ['--headless', '--path', join(here, 'project'), '--script', 'res://tests/check_phone.gd'],
    { windowsHide: true, env: { ...process.env, ...ownPorts(), PHONE_SERVE_SECONDS: String(seconds), COOP_PORTAL_LANG: 'en' } });
  let buf = '';
  child.stdout.on('data', (d) => {
    buf += d; out.log += d;
    let i;
    while ((i = buf.indexOf('\n')) >= 0) {
      const l = buf.slice(0, i); buf = buf.slice(i + 1);
      out.lines.push(l);
      const m = /PHONE serve url=(\S+)/.exec(l);
      if (m) out.url = m[1];
    }
  });
  child.stderr.on('data', (d) => { out.log += d; });
  out.stop = () => new Promise((r) => { if (child.exitCode !== null) return r(); child.once('exit', r); child.kill(); });
  return out;
}

test('the page draws the host\'s pictures, plays its sound, acks, and switches to 30 fps', { skip, timeout: 90000 }, async () => {
  const h = host(40);
  try {
    assert.ok(await until(() => h.url, 40000), `no host address:\n${h.log.slice(-800)}`);
    const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true });
    const page = await ctx.newPage();
    const errors = [], csp = [];
    page.on('pageerror', (e) => errors.push(String(e)));
    page.on('console', (m) => { if (/Content Security Policy/.test(m.text())) csp.push(m.text()); });
    await page.goto(h.url);
    await page.click('#startGo');

    // pictures: the canvas holds the host's picture, exactly (a tile colour and the white sprite), and it moves
    assert.ok(await until(async () => (await page.evaluate(() => globalThis.padAv?.screenQ.shown ?? 0)) > 20), 'fewer than 20 pictures drawn');
    const grab = () => page.evaluate(() => {
      const c = document.getElementById('screen'), d = c.getContext('2d').getImageData(0, 0, 240, 160).data;
      const px = (x, y) => [d[(y * 240 + x) * 4], d[(y * 240 + x) * 4 + 1], d[(y * 240 + x) * 4 + 2], d[(y * 240 + x) * 4 + 3]];
      let sprite = -1;
      for (let x = 0; x < 240; x++) if (px(x, 62)[0] === 232 && px(x, 62)[1] === 232) { sprite = x; break; }
      return { w: c.width, h: c.height, corner: px(4, 4), sprite, shown: globalThis.padAv.screenQ.shown };
    });
    const a = await grab();
    assert.equal(a.w, 240); assert.equal(a.h, 160);
    assert.deepEqual(a.corner, [24, 80, 40, 255]); // palette 0 tile of the host's synthetic screen
    assert.ok(a.sprite >= 100 && a.sprite < 140, `sprite at ${a.sprite}`);
    assert.ok(await until(async () => (await grab()).sprite !== a.sprite), 'the picture never changed');

    // sound: the page unlocked its audio, told the host, and scheduled chunks
    assert.ok(await until(async () => (await page.evaluate(() => globalThis.padAv.ctxState)) === 'running'), 'the audio context never ran');
    assert.ok(await until(async () => (await page.evaluate(() => globalThis.padAv.jitter.chunks)) > 30), 'fewer than 30 sound chunks played');
    assert.ok(await until(() => h.lines.some((l) => /sound=true/.test(l))), 'the host never heard the page unlocked its sound');
    // once running, the queue holds steady: after the start-up (the audio clock of a headless browser moves in jumps) few chunks are dropped
    const snap = () => page.evaluate(() => ({ chunks: globalThis.padAv.jitter.chunks, dropped: globalThis.padAv.jitter.dropped, under: globalThis.padAv.jitter.underruns }));
    const j0 = await snap();
    await new Promise((r) => setTimeout(r, 1500));
    const j1 = await snap();
    console.log(`# sound over 1.5 s: ${j1.chunks - j0.chunks} chunks scheduled, ${j1.dropped - j0.dropped} dropped, ${j1.under - j0.under} underruns`);
    assert.ok(j1.chunks - j0.chunks > 60, `only ${j1.chunks - j0.chunks} chunks in 1.5 s`);
    assert.ok(j1.dropped - j0.dropped <= (j1.chunks - j0.chunks) * 0.2, `dropped ${j1.dropped - j0.dropped}`);

    // latency: a key press comes back in a picture
    const box = await page.locator('[data-key=A]').boundingBox();
    const cdp = await ctx.newCDPSession(page);
    const pt = [{ x: box.x + box.width / 2, y: box.y + box.height / 2, id: 1 }];
    for (let i = 0; i < 8; i++) {
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt });
      await new Promise((r) => setTimeout(r, 120));
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
      await new Promise((r) => setTimeout(r, 120));
    }
    const lat = await page.evaluate(() => globalThis.padAv.latency);
    console.log(`# page-measured key-to-picture latency (smoothed): ${lat.toFixed(1)} ms`);
    assert.ok(lat > 0 && lat < 250, `latency ${lat}`);

    // the fps button halves the picture rate
    const rate = async () => { const s0 = (await grab()).shown; await new Promise((r) => setTimeout(r, 1000)); return (await grab()).shown - s0; };
    const r60 = await rate();
    await page.click('#fps');
    assert.ok(await until(() => h.lines.slice(-3).some((l) => /fps=30/.test(l))), 'the host never switched to 30 fps');
    const r30 = await rate();
    console.log(`# pictures drawn per second: ${r60} at 60, ${r30} at 30`);
    assert.ok(r30 < r60 * 0.75 && r30 > 10, `${r60} -> ${r30}`);

    // the host sees the page's own line (counters), and the page never broke its CSP
    assert.ok(await until(() => h.lines.some((l) => /page=\{[^}]*"shown"/.test(l)), 9000), 'no stats line from the page');
    assert.deepEqual(errors, []);
    assert.deepEqual(csp, []);
    const last = h.lines.filter((l) => /serve stats/.test(l)).at(-1);
    console.log(`# ${last}`);
    await ctx.close();
  } finally {
    await h.stop();
  }
});
