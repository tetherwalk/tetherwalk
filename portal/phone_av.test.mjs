// SPDX-License-Identifier: GPL-3.0-or-later

// Node tests of the phone page's picture and sound logic (portal/project/phone/av.js, DOM-free): message parsing, the s16 split, the RGB
// expansion, the ack, the jitter buffer and the one-picture-at-a-time screen.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { deflateSync, inflateSync } from 'node:zlib';
import { W, H, RAW, parse, splitAudio, rgbToRgba, ack, Jitter, Screen, AUDIO_LEAD, AUDIO_MAX } from './project/phone/av.js';

const picture = (seq, no, body) => {
  const b = new Uint8Array(8 + body.length);
  const v = new DataView(b.buffer);
  b[0] = 1; b[1] = 1; v.setUint16(2, seq, true); v.setUint32(4, no, true); b.set(body, 8);
  return b;
};

test('parse: a picture message', () => {
  const p = parse(picture(513, 70000, Uint8Array.of(7, 8, 9)));
  assert.equal(p.kind, 'picture');
  assert.equal(p.codec, 1); assert.equal(p.seq, 513); assert.equal(p.no, 70000);
  assert.deepEqual([...p.body], [7, 8, 9]);
});

test('parse: sound, an ArrayBuffer, junk', () => {
  const a = parse(Uint8Array.of(3, 1, 0, 2, 0, 9, 9, 9, 9, 7).buffer); // 2 stereo pairs + 1 stray byte
  assert.equal(a.kind, 'audio'); assert.equal(a.frames, 2); assert.equal(a.samples.length, 8);
  assert.equal(parse(Uint8Array.of(9, 9, 9, 9, 9, 9)), null);
  assert.equal(parse(Uint8Array.of(1, 1, 0)), null);
  assert.equal(parse(Uint8Array.of(3)), null);
});

test('splitAudio: s16 little-endian, odd byte offset', () => {
  const buf = new Uint8Array(1 + 8);
  const v = new DataView(buf.buffer);
  v.setInt16(1, 16384, true); v.setInt16(3, -32768, true); v.setInt16(5, 32767, true); v.setInt16(7, 0, true);
  const { l, r } = splitAudio(buf.subarray(1));
  assert.equal(l.length, 2);
  assert.equal(l[0], 0.5); assert.equal(r[0], -1); assert.ok(Math.abs(l[1] - 32767 / 32768) < 1e-9); assert.equal(r[1], 0);
});

test('zlib picture roundtrip through parse + inflate + rgbToRgba', () => {
  const raw = new Uint8Array(RAW);
  for (let i = 0; i < RAW; i++) raw[i] = (i * 31) & 255;
  const z = deflateSync(raw);
  assert.equal(z[0], 0x78); // the browser's 'deflate' (zlib), not 'deflate-raw'
  const p = parse(picture(1, 2, z));
  const out = new Uint8ClampedArray(W * H * 4);
  assert.ok(rgbToRgba(new Uint8Array(inflateSync(p.body)), out));
  assert.deepEqual([out[0], out[1], out[2], out[3]], [raw[0], raw[1], raw[2], 255]);
  const k = W * H - 1;
  assert.deepEqual([out[k * 4], out[k * 4 + 1], out[k * 4 + 2], out[k * 4 + 3]], [raw[k * 3], raw[k * 3 + 1], raw[k * 3 + 2], 255]);
  assert.equal(rgbToRgba(new Uint8Array(10), out), false);
});

test('ack: [2][frame no u32 le]', () => {
  assert.deepEqual([...ack(0x01020304)], [2, 4, 3, 2, 1]);
  assert.deepEqual([...ack(0xFFFFFFFF)], [2, 255, 255, 255, 255]);
});

test('Jitter: steady stream, first chunk, no underruns', () => {
  const j = new Jitter();
  const dur = 735 / 44100;
  let now = 1;
  const at0 = j.start(now, dur);
  assert.ok(Math.abs(at0 - (now + AUDIO_LEAD)) < 1e-9);
  for (let i = 0; i < 100; i++) { now += dur; const at = j.start(now, dur); assert.ok(at >= now); }
  assert.equal(j.underruns, 0); assert.equal(j.dropped, 0); assert.equal(j.chunks, 101);
});

test('Jitter: an underrun restarts with the lead', () => {
  const j = new Jitter();
  j.start(1, 0.016);
  const at = j.start(2, 0.016); // a whole second late
  assert.equal(j.underruns, 1);
  assert.ok(Math.abs(at - (2 + AUDIO_LEAD)) < 1e-9);
});

test('Jitter: too much queued -> drops until back to the lead (a fast host clock)', () => {
  const j = new Jitter();
  let now = 1, dropped = 0, played = 0;
  for (let i = 0; i < 400; i++) { // the host sends 5 % faster than the page plays
    const at = j.start(now, 0.016);
    if (at < 0) dropped++; else played++;
    now += 0.016 / 1.05;
  }
  assert.ok(dropped > 0 && played > 300);
  assert.ok(j.next - now <= AUDIO_MAX + 0.02, `queued ${j.next - now}`);
});

test('Screen: draws one at a time, keeps only the newest, acks each draw', async () => {
  const drawn = [], acks = [];
  let release;
  const gate = () => new Promise((r) => { release = r; });
  const s = new Screen(async (codec, body) => { await gate(); drawn.push(body[0]); }, (p) => acks.push(p.no));
  const mk = (no) => ({ codec: 1, seq: no, no, body: Uint8Array.of(no) });
  s.push(mk(1)); s.push(mk(2)); s.push(mk(3)); // 2 is replaced by 3 while 1 is decoding
  assert.equal(s.skipped, 1);
  release(); await new Promise((r) => setImmediate(r));
  release(); await new Promise((r) => setImmediate(r));
  assert.deepEqual(drawn, [1, 3]);
  assert.deepEqual(acks, [1, 3]);
  assert.equal(s.shown, 2); assert.equal(s.lastSeq, 3);
});

test('Screen: a broken picture is still acked and the next one is drawn', async () => {
  const acks = [], drawn = [];
  const s = new Screen(async (c, b) => { if (b[0] === 1) throw new Error('bad'); drawn.push(b[0]); }, (p) => acks.push(p.no));
  s.push({ codec: 1, seq: 0, no: 1, body: Uint8Array.of(1) });
  s.push({ codec: 1, seq: 0, no: 2, body: Uint8Array.of(2) });
  await new Promise((r) => setImmediate(r)); await new Promise((r) => setImmediate(r));
  assert.deepEqual(acks, [1, 2]); assert.deepEqual(drawn, [2]); assert.equal(s.shown, 1);
});
