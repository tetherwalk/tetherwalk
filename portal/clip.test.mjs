// SPDX-License-Identifier: GPL-3.0-or-later

// "Save a clip": portal/project/tests/check_clip.gd runs in Godot (no ROM, no window) and leaves GIF files beside the pictures they
// must show; they are read back here by a GIF decoder of this test's own, pixel by pixel. Skips without Godot or the built extension.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('clip');
test.after(() => scratch.cleanup());
const BIN = join(PROJECT, 'bin');
const built = existsSync(BIN) && readdirSync(BIN).some((f) => /mgba_godot.*\.(so|dll|dylib)$/.test(f));
const skip = !existsSync(GODOT) ? 'no Godot' : !built ? 'the portal extension is not built (sh portal/build.sh)' : false;

// The image data of one frame: LZW codes packed low bit first, in sub-blocks already joined
function unlzw(data, minSize, pixels) {
  const out = new Uint8Array(pixels);
  const prefix = new Int32Array(4096), suffix = new Uint8Array(4096), first = new Uint8Array(4096), stack = new Uint8Array(4097);
  const clear = 1 << minSize, eoi = clear + 1;
  let size = minSize + 1, next = eoi + 1, prev = -1, held = 0, count = 0, at = 0, n = 0;
  for (let i = 0; i < clear; i++) { suffix[i] = first[i] = i; prefix[i] = -1; }
  for (;;) {
    while (count < size) {
      assert.ok(at < data.length, 'the image data ends before its end code');
      held |= data[at++] << count;
      count += 8;
    }
    const code = held & ((1 << size) - 1);
    held >>>= size;
    count -= size;
    if (code === clear) { size = minSize + 1; next = eoi + 1; prev = -1; continue; }
    if (code === eoi) break;
    assert.ok(code < next || (code === next && prev >= 0), `code ${code} is not in the table (${next})`);
    if (prev >= 0 && next < 4096) {
      prefix[next] = prev;
      suffix[next] = first[code === next ? prev : code];
      first[next] = first[prev];
      next++;
      if (next === 1 << size && size < 12) size++;
    }
    let depth = 0;
    for (let c = code; c >= 0; c = prefix[c]) stack[depth++] = suffix[c];
    while (depth) out[n++] = stack[--depth];
    prev = code;
  }
  assert.equal(n, pixels, 'pixels in the frame');
  assert.equal(at, data.length, 'bytes after the end code');
  return out;
}

// Every frame as a viewer composes it (frames are left in place under the next one)
function decodeGif(b) {
  assert.equal(b.toString('latin1', 0, 6), 'GIF89a');
  const width = b.readUInt16LE(6), height = b.readUInt16LE(8);
  let at = 13;
  if (b[10] & 0x80) at += 3 << ((b[10] & 7) + 1);
  const canvas = Buffer.alloc(width * height * 3);
  const frames = [], delays = [];
  let loop = null, gce = null;
  const blocks = () => {
    const parts = [];
    while (b[at]) { parts.push(b.subarray(at + 1, at + 1 + b[at])); at += 1 + b[at]; }
    at++;
    return Buffer.concat(parts);
  };
  for (;;) {
    const kind = b[at++];
    if (kind === 0x3b) break;
    if (kind === 0x21) {
      const label = b[at++];
      if (label === 0xf9) {
        gce = { disposal: (b[at + 1] >> 2) & 7, transparent: b[at + 1] & 1 ? b[at + 4] : -1, delay: b.readUInt16LE(at + 2) };
        at += 6;
      } else if (label === 0xff) {
        const data = blocks();
        if (data.toString('latin1', 0, 11) === 'NETSCAPE2.0') loop = data.readUInt16LE(12);
      } else blocks();
      continue;
    }
    assert.equal(kind, 0x2c, `block at ${at - 1}`);
    const x = b.readUInt16LE(at), y = b.readUInt16LE(at + 2), w = b.readUInt16LE(at + 4), h = b.readUInt16LE(at + 6), flags = b[at + 8];
    at += 9;
    assert.ok(x + w <= width && y + h <= height, 'a frame inside the picture');
    assert.ok(flags & 0x80, 'a palette of its own');
    const palette = b.subarray(at, at + (3 << ((flags & 7) + 1)));
    at += palette.length;
    const minSize = b[at++];
    const idx = unlzw(blocks(), minSize, w * h);
    assert.equal(gce.disposal, 1);
    for (let j = 0; j < h; j++) {
      for (let i = 0; i < w; i++) {
        const c = idx[j * w + i];
        if (c === gce.transparent) continue;
        assert.ok(c * 3 < palette.length, 'a colour of the palette');
        palette.copy(canvas, ((y + j) * width + x + i) * 3, c * 3, c * 3 + 3);
      }
    }
    frames.push(Buffer.from(canvas));
    delays.push(gce.delay);
  }
  assert.equal(at, b.length, 'nothing after the trailer');
  return { width, height, frames, delays, loop };
}

test('the clip: the ring, the GIF read back pixel by pixel, the save (check_clip.gd)', { skip, timeout: 240000 }, async (t) => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_clip.gd'], { encoding: 'utf8', timeout: 200000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('CLP '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2000));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.length > 35, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  const dir = lines.find((l) => l.startsWith('CLP dir=')).slice(8).trim();
  const cases = lines.filter((l) => l.startsWith('CLP case=')).map((l) => {
    const [name, ...n] = l.slice(9).trim().split(' ');
    return { name, w: +n[0], h: +n[1], scale: +n[2], count: +n[3] };
  });
  assert.equal(cases.length, 4);
  for (const c of cases) {
    await t.test(c.name, () => {
      const gif = decodeGif(readFileSync(join(dir, `${c.name}.gif`)));
      const raw = readFileSync(join(dir, `${c.name}.rgb`));
      assert.deepEqual([gif.width, gif.height, gif.frames.length, gif.loop], [c.w * c.scale, c.h * c.scale, c.count, 0]);
      assert.deepEqual([...new Set(gif.delays)], [5]);
      const size = c.w * c.h * 3;
      for (let f = 0; f < c.count; f++) {
        const want = raw.subarray(f * size, (f + 1) * size);
        const got = gif.frames[f];
        const reduced = c.name === 'many' && f === 1;
        const colours = new Set();
        let worst = 0;
        for (let y = 0; y < gif.height; y++) {
          for (let x = 0; x < gif.width; x++) {
            const g = (y * gif.width + x) * 3, s = (Math.floor(y / c.scale) * c.w + Math.floor(x / c.scale)) * 3;
            for (let k = 0; k < 3; k++) worst = Math.max(worst, Math.abs(got[g + k] - want[s + k]));
            if (reduced) colours.add(got.readUIntBE(g, 3));
          }
        }
        if (reduced) {
          assert.ok(colours.size <= 256 && colours.size > 64, `${colours.size} colours`);
          assert.ok(worst > 0 && worst <= 66, `reduced colours stay close (${worst})`);
        } else assert.equal(worst, 0, `frame ${f} differs`);
      }
    });
  }
  const ffmpeg = spawnSync('ffmpeg', ['-v', 'error', '-i', join(dir, 'plain.gif'), '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-fps_mode', 'passthrough', '-'], { maxBuffer: 1 << 26 });
  if (ffmpeg.error) t.diagnostic('no ffmpeg: only the test\'s own GIF reader was used');
  else {
    assert.equal(ffmpeg.status, 0, String(ffmpeg.stderr));
    assert.ok(ffmpeg.stdout.equals(Buffer.concat(decodeGif(readFileSync(join(dir, 'plain.gif'))).frames)), 'ffmpeg shows the same pictures');
  }
});
