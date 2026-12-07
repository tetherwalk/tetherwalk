// SPDX-License-Identifier: GPL-3.0-or-later

export const W = 240;
export const H = 160;
export const RAW = W * H * 3;
export const AUDIO_LEAD = 0.08; // seconds of sound queued ahead after an underrun (the jitter room)
export const AUDIO_MAX = 0.2; // more than this queued: chunks are dropped until the queue is back to the lead (the clocks drift)

// A binary message from the host -> {kind: 'picture', codec, seq, no, body} | {kind: 'audio', frames, samples} | null
export function parse(buf) {
  const u = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
  if (u.length >= 9 && u[0] === 1) {
    const v = new DataView(u.buffer, u.byteOffset, u.byteLength);
    return { kind: 'picture', codec: u[1], seq: v.getUint16(2, true), no: v.getUint32(4, true), body: u.subarray(8) };
  }
  if (u.length >= 5 && u[0] === 3) {
    const frames = (u.length - 1) >> 2; // a stereo pair is 4 bytes
    return { kind: 'audio', frames, samples: u.subarray(1, 1 + frames * 4) };
  }
  return null;
}

// s16 little-endian stereo pairs -> two Float32Arrays in -1..1 (alignment-proof: a DataView, the payload sits at an odd offset)
export function splitAudio(samples) {
  const frames = samples.length >> 2;
  const v = new DataView(samples.buffer, samples.byteOffset, frames * 4);
  const l = new Float32Array(frames), r = new Float32Array(frames);
  for (let i = 0; i < frames; i++) { l[i] = v.getInt16(i * 4, true) / 32768; r[i] = v.getInt16(i * 4 + 2, true) / 32768; }
  return { l, r };
}

// RGB triples -> RGBA (alpha 255) into out (a Uint8ClampedArray of W*H*4); false when the picture is not the size of the screen
export function rgbToRgba(raw, out) {
  if (raw.length !== RAW) return false;
  for (let i = 0, j = 0; i < raw.length; i += 3, j += 4) { out[j] = raw[i]; out[j + 1] = raw[i + 1]; out[j + 2] = raw[i + 2]; out[j + 3] = 255; }
  return true;
}

// The ack: [2][frame no u32]
export function ack(no) {
  const b = new Uint8Array(5);
  b[0] = 2;
  new DataView(b.buffer).setUint32(1, no >>> 0, true);
  return b;
}

// Where to start the next chunk. now: the audio clock (seconds); dur: the chunk's length. start(now, dur) -> the start time, or -1 when the
// chunk is dropped (too much sound is queued).
export class Jitter {
  constructor(lead = AUDIO_LEAD, max = AUDIO_MAX) {
    this.lead = lead; this.max = max;
    this.next = 0; this.draining = false;
    this.underruns = 0; this.dropped = 0; this.chunks = 0;
  }
  start(now, dur) {
    if (this.next < now) { if (this.next > 0) this.underruns++; this.next = now + this.lead; }
    const queued = this.next - now;
    if (queued > this.max) this.draining = true;
    if (this.draining) {
      if (queued > this.lead) { this.dropped++; return -1; }
      this.draining = false;
    }
    const at = this.next;
    this.next += dur;
    this.chunks++;
    return at;
  }
}

// Keeps only the newest picture while one is still being decoded; the ack goes out after the draw. draw(codec, body) -> Promise.
export class Screen {
  constructor(draw, sendAck) { this.draw = draw; this.sendAck = sendAck; this.busy = false; this.pending = null; this.shown = 0; this.skipped = 0; this.lastSeq = 0; }
  push(p) {
    if (this.busy) { if (this.pending) this.skipped++; this.pending = p; return; }
    this.run(p);
  }
  async run(p) {
    this.busy = true;
    try {
      await this.draw(p.codec, p.body);
      this.shown++;
      this.lastSeq = p.seq;
    } catch { /* a broken picture is skipped: the next one replaces it (still acked, or the host would wait for it for ever) */ }
    this.sendAck(p);
    this.busy = false;
    const n = this.pending;
    this.pending = null;
    if (n) this.run(n);
  }
}
