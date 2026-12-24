// SPDX-License-Identifier: GPL-3.0-or-later

import { KEYS, KEEPALIVE_MS, Pad, Sender, layout, hello, credential, backoff, text } from './pad.js';
import { parse, splitAudio, rgbToRgba, ack, Jitter, Screen, W, H } from './av.js';

const $ = (id) => document.getElementById(id);
const T = text(navigator.language);
const isIOS = /iP(hone|ad|od)/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
const KEY_STORE = 'pad.key';

// ---- credentials: the token out of the address bar at once, kept for this tab; the key kept for this phone ----
const hash = new URLSearchParams(location.hash.slice(1));
if (hash.get('t')) { sessionStorage.setItem('pad.token', hash.get('t')); history.replaceState(null, '', '/'); }
const cred = { token: sessionStorage.getItem('pad.token') || '', key: localStorage.getItem(KEY_STORE) || '', code: '' };
const forget = () => { cred.token = ''; cred.key = ''; cred.code = ''; sessionStorage.removeItem('pad.token'); localStorage.removeItem(KEY_STORE); };

let ws = null, live = false, fails = 0, timer = 0, started = false;
const sender = new Sender();
let pad = new Pad({});
let lay = null;
let rate = 44100, ctx = null, fps = Number(localStorage.getItem('pad.fps')) === 30 ? 30 : 60;
const jitter = new Jitter();
const sentAt = new Map(); // input seq -> when the keys left (a picture that carries it gives the key-to-picture time)
let latency = 0, shownAtReport = 0;

// ---- text ----
document.documentElement.lang = navigator.language?.slice(0, 2) || 'en';
$('startGo').textContent = T.play;
$('codeGo').textContent = T.join;
$('startNote').textContent = isIOS && !matchMedia('(display-mode: standalone)').matches && navigator.standalone !== true ? T.note : '';

// ---- layout: the touch pad's rules, recomputed when the phone turns ----
const cssInset = (name) => {
  const d = document.createElement('div');
  d.style.cssText = `position:fixed;visibility:hidden;padding-top:env(safe-area-inset-${name})`;
  document.body.appendChild(d);
  const v = parseFloat(getComputedStyle(d).paddingTop) || 0;
  d.remove();
  return v;
};
function place() {
  const insets = { top: cssInset('top'), right: cssInset('right'), bottom: cssInset('bottom'), left: cssInset('left') };
  lay = layout({ w: innerWidth, h: innerHeight }, insets, 1);
  pad.setRects(lay.rects);
  const p = $('picture');
  Object.assign(p.style, { left: `${lay.picture.x}px`, top: `${lay.picture.y}px`, width: `${lay.picture.w}px`, height: `${lay.picture.h}px` });
  Object.assign($('fps').style, { left: `${lay.picture.x + lay.picture.w - 52}px`, top: `${lay.picture.y + 6}px` });
  for (const el of document.querySelectorAll('#pad [data-key]')) {
    const r = lay.rects[el.dataset.key];
    Object.assign(el.style, { left: `${r.x}px`, top: `${r.y}px`, width: `${r.w}px`, height: `${r.h}px` });
    el.classList.toggle('round', el.dataset.key === 'A' || el.dataset.key === 'B');
  }
}
addEventListener('resize', place);
addEventListener('orientationchange', place);
place();

// ---- start: one tap unlocks fullscreen and the screen-on trick (both need a gesture) ----
$('startGo').addEventListener('click', async () => {
  $('start').hidden = true;
  started = true;
  unlockAudio(); // inside the tap, or the browser keeps the sound locked
  wake();
  if (!isIOS && document.documentElement.requestFullscreen) document.documentElement.requestFullscreen({ navigationUI: 'hide' }).catch(() => {});
  try { await screen.orientation?.lock?.('any'); } catch { /* only in fullscreen, and not everywhere */ }
  begin();
});
// An icon opened from the Home Screen is already an app and has no tap to wait for: it rejoins at once when it remembers this phone
if (cred.key && (matchMedia('(display-mode: standalone)').matches || navigator.standalone === true)) $('startGo').click();

function begin() {
  if (credential(cred)) connect(); else askCode(T.code);
}
function askCode(why) {
  $('joinWhy').textContent = why;
  $('join').hidden = false;
  $('code').focus();
}
$('codeGo').addEventListener('click', () => {
  const c = $('code').value.trim().toUpperCase();
  if (c.length !== 4) return;
  cred.code = c;
  $('join').hidden = true;
  connect();
});

function wake() {
  const v = $('wake');
  v.play().catch(() => {
    const c = document.createElement('canvas'); c.width = c.height = 2;
    const g = c.getContext('2d');
    setInterval(() => { g.fillStyle = `#00000${Date.now() % 2}`; g.fillRect(0, 0, 2, 2); }, 1000);
    if (c.captureStream) { v.removeAttribute('src'); v.srcObject = c.captureStream(1); v.play().catch(() => {}); }
  });
}

// ---- the socket ----
function status(msg) { $('status').hidden = !msg; $('status').textContent = msg || ''; }
function whyNot() {
  fetch('/seat', { cache: 'no-store' }).then((r) => r.text()).then((t) => { if (!live) status(t === 'busy' ? T.full : T.lost); }, () => { if (!live) status(T.lost); });
}
function connect() {
  clearTimeout(timer);
  if (ws || !started || !credential(cred)) return;
  const s = new WebSocket(`ws://${location.host}/ws`);
  ws = s;
  s.binaryType = 'arraybuffer';
  let opened = false;
  s.onopen = () => {
    opened = true;
    // one credential per try: the link's token, else the remembered key, else the typed code
    const use = credential(cred);
    s.send(hello({ token: use === 'token' ? cred.token : '', key: use === 'key' ? cred.key : '', code: use === 'code' ? cred.code : '', ua: navigator.userAgent }));
  };
  s.onclose = () => {
    if (ws !== s) return;
    ws = null; live = false;
    release();
    if (!credential(cred)) return;
    // A socket that never opened may be the host saying this seat already has a phone; the browser hides its 503, so ask
    if (opened) status(T.lost); else whyNot();
    fails++;
    timer = setTimeout(() => { if (document.visibilityState === 'visible') connect(); }, backoff(fails));
  };
  s.onmessage = (e) => {
    if (typeof e.data !== 'string') { onBinary(e.data); return; }
    let m; try { m = JSON.parse(e.data); } catch { return; }
    if (m.t === 'welcome') {
      live = true; fails = 0; status('');
      if (m.key) { cred.key = m.key; localStorage.setItem(KEY_STORE, m.key); } // the host remembers this phone: the icon rejoins by itself
      if (m.rate > 0) rate = m.rate;
      sender.reset();
      sentAt.clear();
      screenQ.pending = null;
      jitter.next = 0;
      push(pad.mask());
      sendFps();
      tellAudio();
    } else if (m.t === 'refused') {
      const was = credential(cred);
      if (was === 'token') { cred.token = ''; sessionStorage.removeItem('pad.token'); } else if (was === 'key') { cred.key = ''; localStorage.removeItem(KEY_STORE); } else cred.code = '';
      ws = null; s.onclose = null; s.close();
      if (credential(cred)) connect(); else askCode(m.wait > 0 ? T.wait.replace('%d', m.wait) : T.bad);
    }
  };
}
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'hidden') { release(); return; }
  $('wake').play().catch(() => {});
  if (!ws && started) connect();
});
addEventListener('pagehide', () => { release(); try { ws?.send(JSON.stringify({ t: 'bye' })); } catch { /* closing anyway */ } });
addEventListener('blur', release);

// ---- the pad ----
function paint(mask) {
  for (const el of document.querySelectorAll('#pad [data-key]')) {
    if (el.dataset.key !== 'Dpad') el.classList.toggle('on', !!(mask & KEYS[el.dataset.key]));
  }
  for (const [cls, bit] of [['up', KEYS.Up], ['down', KEYS.Down], ['left', KEYS.Left], ['right', KEYS.Right]]) {
    document.querySelector(`.arm.${cls}`).classList.toggle('on', !!(mask & bit));
  }
}
let shown = 0;
function push(mask) {
  if (mask & ~shown && navigator.vibrate) navigator.vibrate(20); // Android only: Safari has no vibration
  if (mask !== shown) { shown = mask; paint(mask); }
  const msg = sender.change(mask, performance.now());
  if (msg) { sentAt.set(sender.seq, performance.now()); send(msg); }
}
// ---- the picture ----
const cv = $('screen'), g = cv.getContext('2d', { alpha: false }), img = g.createImageData(W, H);
async function inflate(bytes) { // the host's zlib stream (78 9c): the browser's 'deflate', not 'deflate-raw'
  const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('deflate'));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}
const screenQ = new Screen(async (codec, body) => {
  if (codec !== 1) throw new Error('codec');
  if (!rgbToRgba(await inflate(body), img.data)) throw new Error('size');
  g.putImageData(img, 0, 0);
}, (p) => {
  const t = sentAt.get(p.seq);
  if (t !== undefined) { const d = performance.now() - t; latency = latency ? latency * 0.9 + d * 0.1 : d; for (const k of sentAt.keys()) if (k <= p.seq || p.seq - k > 30000) sentAt.delete(k); }
  send(ack(p.no));
});
function onBinary(data) {
  const p = parse(data);
  if (!p) return;
  if (p.kind === 'picture') screenQ.push(p); else onAudio(p);
}

// ---- the sound: chunks scheduled a little ahead (a jitter buffer). No AudioWorklet: it needs a secure context ----
function silentWav() {
  const n = 4410, b = new ArrayBuffer(44 + n * 2), v = new DataView(b);
  const s = (o, t) => { for (let i = 0; i < t.length; i++) v.setUint8(o + i, t.charCodeAt(i)); };
  s(0, 'RIFF'); v.setUint32(4, 36 + n * 2, true); s(8, 'WAVEfmt '); v.setUint32(16, 16, true); v.setUint16(20, 1, true); v.setUint16(22, 1, true);
  v.setUint32(24, 44100, true); v.setUint32(28, 88200, true); v.setUint16(32, 2, true); v.setUint16(34, 16, true); s(36, 'data'); v.setUint32(40, n * 2, true);
  return URL.createObjectURL(new Blob([b], { type: 'audio/wav' }));
}
function unlockAudio() {
  if (ctx) return;
  // iPhone ring/silent switch: Safari 17+ has audioSession; 'playback' makes Web Audio play with the switch on silent
  if (navigator.audioSession) { try { navigator.audioSession.type = 'playback'; } catch { /* ignore */ } }
  const AC = window.AudioContext || window.webkitAudioContext;
  if (!AC) return;
  ctx = new AC({ latencyHint: 'interactive' });
  ctx.onstatechange = tellAudio;
  ctx.resume().then(tellAudio, () => {});
  // older iOS: a playing <audio> element moves the page to the "media playback" category, which ignores the silent switch
  if (isIOS && !navigator.audioSession) {
    const a = new Audio(silentWav());
    a.loop = true; a.setAttribute('playsinline', ''); a.play().catch(() => {});
  }
}
// The host mutes this seat's sound on the computer only while this page is really playing it
function tellAudio() { if (live && ws?.readyState === 1) ws.send(JSON.stringify({ t: 'audio', on: ctx?.state === 'running' })); }
function onAudio(p) {
  if (!ctx || ctx.state !== 'running') return;
  const at = jitter.start(ctx.currentTime, p.frames / rate);
  if (at < 0) return;
  const { l, r } = splitAudio(p.samples);
  const ab = ctx.createBuffer(2, p.frames, rate);
  ab.copyToChannel(l, 0); ab.copyToChannel(r, 1);
  const node = ctx.createBufferSource();
  node.buffer = ab; node.connect(ctx.destination); node.start(at);
}

// ---- the picture rate (60 or 30) ----
function showFps() { $('fps').textContent = `${fps} fps`; }
function sendFps() { if (live && ws?.readyState === 1) ws.send(JSON.stringify({ t: 'cfg', fps })); }
$('fps').addEventListener('click', () => { fps = fps === 60 ? 30 : 60; localStorage.setItem('pad.fps', String(fps)); showFps(); sendFps(); });
showFps();
setInterval(() => {
  if (!live || ws?.readyState !== 1) return;
  ws.send(JSON.stringify({ t: 'stats', shown: screenQ.shown, skipped: screenQ.skipped, underruns: jitter.underruns, dropped: jitter.dropped, latency_ms: Math.round(latency * 10) / 10 }));
}, 5000);
globalThis.padAv = { screenQ, jitter, get ctxState() { return ctx?.state || 'none'; }, get latency() { return latency; } }; // read by the browser test

function send(b) { if (live && ws?.readyState === 1) ws.send(b); }
function release() { pad.releaseAll(); push(0); }
const padEl = $('pad');
const down = (e) => { e.preventDefault(); padEl.setPointerCapture?.(e.pointerId); push(pad.press(e.pointerId, e.clientX, e.clientY)); };
padEl.addEventListener('pointerdown', down);
padEl.addEventListener('pointermove', (e) => { if (pad.fingers.has(e.pointerId)) push(pad.move(e.pointerId, e.clientX, e.clientY)); });
for (const ev of ['pointerup', 'pointercancel', 'lostpointercapture']) padEl.addEventListener(ev, (e) => { if (pad.fingers.has(e.pointerId)) push(pad.lift(e.pointerId)); });
document.addEventListener('contextmenu', (e) => e.preventDefault());
setInterval(() => { const m = sender.tick(performance.now()); if (m) send(m); }, KEEPALIVE_MS / 2);
setInterval(() => { if (live && ws?.readyState === 1) ws.send(JSON.stringify({ t: 'ping', c: performance.now() })); }, 2000);
