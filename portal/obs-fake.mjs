// SPDX-License-Identifier: GPL-3.0-or-later

// A fake obs-websocket 5 server for portal/obs-ws.test.mjs. It is not a test file: the
// test imports it. It speaks the real protocol over a minimal RFC 6455 implementation on node's http upgrade (the `ws` package is not a
// dependency): Hello, Identify with the SHA-256 / base64 proof, requests and request batches matched by requestId, close codes.
// It holds OBS's state (scenes, inputs, scene items with their transforms) and answers the requests "Prepare OBS" uses, with OBS's own error
// codes (601 already exists, 600 not found, 300 missing field, 400/402 bad field ...), so a client that duplicates a source, asks for the wrong
// property or sends a field OBS would refuse fails here as it would in OBS. Every request is logged for the test to read.
import http from 'node:http';
import crypto from 'node:crypto';

const GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
export const b64sha256 = (s) => crypto.createHash('sha256').update(s).digest('base64');

// The unversioned input kinds OBS lists per system (the ones the plan uses, plus a few of the player's own kinds)
export const KINDS = {
  Windows: ['browser_source', 'window_capture', 'game_capture', 'dshow_input', 'image_source', 'color_source', 'text_gdiplus'],
  macOS: ['browser_source', 'window_capture', 'av_capture_input', 'image_source', 'color_source', 'screen_capture'],
  Linux: ['browser_source', 'xcomposite_input', 'v4l2_input', 'image_source', 'color_source', 'pipewire-desktop-capture-source'],
};
const VERSIONED = { av_capture_input: 'av_capture_input_v2', color_source: 'color_source_v3', text_gdiplus: 'text_gdiplus_v3' };
const WINDOW_PROP = { window_capture: 'window', xcomposite_input: 'capture_window' };
const DEVICE_PROP = { dshow_input: 'video_device_id', v4l2_input: 'device_id', av_capture_input: 'device', 'macos-avcapture': 'device' };
const BOUNDS = ['OBS_BOUNDS_NONE', 'OBS_BOUNDS_STRETCH', 'OBS_BOUNDS_SCALE_INNER', 'OBS_BOUNDS_SCALE_OUTER', 'OBS_BOUNDS_SCALE_TO_WIDTH', 'OBS_BOUNDS_SCALE_TO_HEIGHT', 'OBS_BOUNDS_MAX_ONLY'];
export const DEFAULT_DEVICES = [{ itemName: 'Integrated Camera', itemValue: 'Integrated Camera:\\\\?\\usb#vid_0bda&pid_5634#0001' }, { itemName: 'Studio Webcam HD', itemValue: 'Studio Webcam HD:\\\\?\\usb#vid_046d&pid_085b#0002' }];
export const DEFAULT_WINDOWS = [{ itemName: '[obs64.exe]: OBS 30.2', itemValue: 'OBS 30.2:Qt6QWindowIcon:obs64.exe' }, { itemName: '[Tetherwalk.exe]: Tetherwalk', itemValue: 'Tetherwalk:Engine:Tetherwalk.exe' }];

class ObsError extends Error {
  constructor(code, comment) { super(comment); this.code = code; }
}
const need = (d, k) => { if (d?.[k] === undefined) throw new ObsError(300, `Your request is missing the \`${k}\` field.`); return d[k]; };
const needStr = (d, k) => { const v = need(d, k); if (typeof v !== 'string') throw new ObsError(401, `The \`${k}\` field must be a string.`); if (v === '') throw new ObsError(403, `The \`${k}\` field must not be empty.`); return v; };
const needInt = (d, k) => { const v = need(d, k); if (!Number.isInteger(v)) throw new ObsError(401, `The \`${k}\` field must be an integer.`); return v; };
const needBool = (d, k) => { const v = need(d, k); if (typeof v !== 'boolean') throw new ObsError(401, `The \`${k}\` field must be a boolean.`); return v; };

function frame(opcode, payload) {
  const len = payload.length;
  let head;
  if (len < 126) head = Buffer.from([0x80 | opcode, len]);
  else if (len < 65536) { head = Buffer.alloc(4); head[0] = 0x80 | opcode; head[1] = 126; head.writeUInt16BE(len, 2); }
  else { head = Buffer.alloc(10); head[0] = 0x80 | opcode; head[1] = 127; head.writeBigUInt64BE(BigInt(len), 2); }
  return Buffer.concat([head, payload]);
}

class Conn {
  constructor(srv, socket, id) {
    this.srv = srv; this.socket = socket; this.id = id; this.buf = Buffer.alloc(0); this.frags = []; this.identified = false; this.ended = false; this.closeCode = null;
    this.messages = 0; // request and batch messages received
    this.hello = null;
    socket.on('data', (d) => { this.buf = Buffer.concat([this.buf, d]); this.pump(); });
    socket.on('close', () => this.end());
    socket.on('error', () => {});
  }

  pump() {
    for (;;) {
      const b = this.buf;
      if (b.length < 2) return;
      const fin = !!(b[0] & 0x80); const op = b[0] & 0x0f; const masked = !!(b[1] & 0x80);
      let len = b[1] & 0x7f; let off = 2;
      if (len === 126) { if (b.length < 4) return; len = b.readUInt16BE(2); off = 4; } else if (len === 127) { if (b.length < 10) return; len = Number(b.readBigUInt64BE(2)); off = 10; }
      const need_ = off + (masked ? 4 : 0) + len;
      if (b.length < need_) return;
      const payload = Buffer.from(b.subarray(off + (masked ? 4 : 0), need_));
      if (masked) { const m = b.subarray(off, off + 4); for (let i = 0; i < payload.length; i++) payload[i] ^= m[i & 3]; }
      this.buf = b.subarray(need_);
      this.onFrame(fin, op, payload);
    }
  }

  onFrame(fin, op, payload) {
    if (op === 8) { this.closeCode = payload.length >= 2 ? payload.readUInt16BE(0) : 1005; this.reply(frame(8, payload.subarray(0, 2))); this.socket.end(); return; }
    if (op === 9) { this.reply(frame(10, payload)); return; }
    if (op === 10) return;
    if (op === 1 || op === 2) this.frags = [payload]; else if (op === 0) this.frags.push(payload);
    if (fin) { const text = Buffer.concat(this.frags).toString('utf8'); this.frags = []; this.onText(text); }
  }

  reply(buf) { if (!this.socket.destroyed && this.socket.writable) this.socket.write(buf); }
  send(msg) { this.reply(frame(1, Buffer.from(JSON.stringify(msg)))); }
  close(code, reason) {
    const r = Buffer.from(reason ?? '');
    const p = Buffer.alloc(2 + r.length); p.writeUInt16BE(code, 0); r.copy(p, 2);
    this.reply(frame(8, p)); this.socket.end();
  }

  end() { this.ended = true; }

  onText(text) {
    let m;
    try { m = JSON.parse(text); } catch { this.close(4002, 'Unable to decode the message.'); return; }
    if (m.op === 1) return this.identify(m.d ?? {});
    if (m.op !== 6 && m.op !== 8) { this.close(4004, 'Unknown opcode.'); return; }
    if (!this.identified) { this.close(4007, 'You attempted to send a non-Identify message while not identified.'); return; }
    this.messages += 1;
    if (this.srv.closeAfter !== null && this.srv.answered >= this.srv.closeAfter) { this.close(1011, 'OBS is going away.'); return; }
    this.srv.answered += 1;
    if (m.op === 6) {
      const d = m.d ?? {};
      if (this.srv.silent.has(d.requestType)) { this.srv.log.push({ conn: this.id, kind: 'request', type: d.requestType, data: d.requestData ?? {}, silent: true }); return; }
      const r = this.srv.run(this.id, 'request', d);
      this.send({ op: 7, d: { requestType: d.requestType, requestId: d.requestId, requestStatus: r.requestStatus, ...(r.responseData ? { responseData: r.responseData } : {}) } });
    } else {
      const d = m.d ?? {};
      const results = [];
      for (const q of d.requests ?? []) {
        const r = this.srv.run(this.id, 'batch', q);
        results.push({ requestType: q.requestType, requestId: q.requestId, requestStatus: r.requestStatus, ...(r.responseData ? { responseData: r.responseData } : {}) });
        if (d.haltOnFailure && !r.requestStatus.result) break;
      }
      this.send({ op: 9, d: { requestId: d.requestId, results } });
    }
  }

  identify(d) {
    if (this.identified) { this.close(4008, 'Already identified.'); return; }
    if (typeof d.rpcVersion !== 'number') { this.close(4005, 'Missing rpcVersion.'); return; }
    if (d.rpcVersion > this.srv.rpcVersion) { this.close(4010, 'Unsupported rpcVersion.'); return; }
    if (this.hello?.authentication) {
      const expect = b64sha256(b64sha256(this.srv.password + this.hello.authentication.salt) + this.hello.authentication.challenge);
      if (d.authentication !== expect) { this.close(4009, 'Authentication failed.'); this.srv.authFailures += 1; return; }
    }
    this.identified = true;
    this.srv.identifies += 1;
    this.srv.starts.push(this.srv.state()); // the state each identified session found: starts[k + 1] is the state after session k (race-free, unlike a snapshot on close)
    this.send({ op: 2, d: { negotiatedRpcVersion: Math.min(d.rpcVersion, this.srv.rpcVersion) } });
  }
}

export class FakeObs {
  // o: password, version, rpcVersion, hello (false: says nothing, like the old v4 plugin), os, kinds, canvas {w, h}, devices, windows, cameraSize {w, h} | null,
  // closeAfter (close the socket after that many answered messages), silent (request types never answered), failures [{type, code, comment}]
  constructor(o = {}) {
    this.password = o.password ?? '';
    this.version = o.version ?? '5.5.2';
    this.rpcVersion = o.rpcVersion ?? 1;
    this.sayHello = o.hello !== false;
    this.os = o.os ?? 'Windows';
    this.kinds = o.kinds ?? KINDS[this.os];
    this.canvas = o.canvas ?? { w: 1920, h: 1080 };
    this.devices = o.devices ?? DEFAULT_DEVICES;
    this.windows = o.windows ?? DEFAULT_WINDOWS;
    this.cameraSize = o.cameraSize === undefined ? { w: 1920, h: 1080 } : o.cameraSize;
    this.closeAfter = o.closeAfter ?? null;
    this.silent = new Set(o.silent ?? []);
    this.failures = (o.failures ?? []).map((f) => ({ ...f }));
    this.scenes = new Map(); this.inputs = new Map();
    this.program = null; this.nextId = 1;
    this.log = []; this.starts = []; this.conns = [];
    this.identifies = 0; this.authFailures = 0; this.answered = 0;
    this.addScene('Scene');
    this.program = 'Scene';
    this.server = http.createServer((req, res) => { res.statusCode = 426; res.end('WebSocket only'); });
    this.server.on('upgrade', (req, socket) => this.upgrade(req, socket));
  }

  async start() {
    await new Promise((r) => this.server.listen(0, '127.0.0.1', r));
    this.port = this.server.address().port;
    return this;
  }

  async stop() {
    for (const c of this.conns) c.socket.destroy();
    await new Promise((r) => this.server.close(r));
  }

  upgrade(req, socket) {
    const key = req.headers['sec-websocket-key'];
    if (!key || req.headers.upgrade?.toLowerCase() !== 'websocket') { socket.end('HTTP/1.1 400 Bad Request\r\n\r\n'); return; }
    const asked = (req.headers['sec-websocket-protocol'] ?? '').split(',').map((s) => s.trim());
    const head = ['HTTP/1.1 101 Switching Protocols', 'Upgrade: websocket', 'Connection: Upgrade', `Sec-WebSocket-Accept: ${crypto.createHash('sha1').update(key + GUID).digest('base64')}`];
    if (asked.includes('obswebsocket.json')) head.push('Sec-WebSocket-Protocol: obswebsocket.json');
    socket.write(head.join('\r\n') + '\r\n\r\n');
    const conn = new Conn(this, socket, this.conns.length);
    this.conns.push(conn);
    if (!this.sayHello) return;
    conn.hello = { obsWebSocketVersion: this.version, rpcVersion: this.rpcVersion };
    if (this.password) conn.hello.authentication = { challenge: crypto.randomBytes(24).toString('base64'), salt: crypto.randomBytes(24).toString('base64') };
    conn.send({ op: 0, d: conn.hello });
  }

  // ---- state the test seeds and reads ----
  addScene(name) { this.scenes.set(name, { items: [] }); }
  addInput(name, kind, settings = {}, scene = null, enabled = true) {
    this.inputs.set(name, { kind, settings: { ...settings } });
    return scene ? this.addItem(scene, name, enabled) : null;
  }
  addItem(scene, source, enabled = true) {
    const id = this.nextId++;
    this.scenes.get(scene).items.push({ id, source, enabled, transform: this.defaultTransform() });
    return id;
  }
  defaultTransform() {
    return { positionX: 0, positionY: 0, rotation: 0, scaleX: 1, scaleY: 1, alignment: 5, boundsType: 'OBS_BOUNDS_NONE', boundsAlignment: 0, boundsWidth: 1, boundsHeight: 1,
      cropLeft: 0, cropRight: 0, cropTop: 0, cropBottom: 0, cropToBounds: false };
  }
  state() {
    const scenes = {}; for (const [n, s] of this.scenes) scenes[n] = s.items;
    const inputs = {}; for (const [n, i] of this.inputs) inputs[n] = i;
    return JSON.parse(JSON.stringify({ scenes, inputs }));
  }
  names() { return [...this.inputs.keys()]; }

  // ---- requests ----
  run(conn, kind, q) {
    const type = q.requestType;
    this.log.push({ conn, kind, type, data: q.requestData ?? {} });
    const forced = this.failures.find((f) => f.type === type && (f.times ?? Infinity) > 0);
    if (forced) { if (forced.times) forced.times -= 1; return { requestStatus: { result: false, code: forced.code, comment: forced.comment ?? 'forced failure' } }; }
    try {
      const data = this.handle(type, q.requestData ?? {});
      return { requestStatus: { result: true, code: 100 }, responseData: data };
    } catch (e) {
      if (!(e instanceof ObsError)) throw e;
      return { requestStatus: { result: false, code: e.code, comment: e.message } };
    }
  }

  scene(name) { const s = this.scenes.get(name); if (!s) throw new ObsError(600, `No scene was found by the name of \`${name}\`.`); return s; }
  input(name) { const i = this.inputs.get(name); if (!i) throw new ObsError(600, `No input was found by the name of \`${name}\`.`); return i; }
  item(d) {
    const s = this.scene(needStr(d, 'sceneName')); const id = needInt(d, 'sceneItemId');
    const it = s.items.find((x) => x.id === id);
    if (!it) throw new ObsError(600, `No scene items were found in scene \`${d.sceneName}\` with the ID \`${id}\`.`);
    return { s, it };
  }
  sourceSize(name) {
    const i = this.inputs.get(name);
    if (!i) return { w: 0, h: 0 };
    if (i.kind === 'browser_source') return { w: i.settings.width ?? 800, h: i.settings.height ?? 600 };
    if (DEVICE_PROP[i.kind]) return i.settings[DEVICE_PROP[i.kind]] && this.cameraSize ? this.cameraSize : { w: 0, h: 0 };
    if (WINDOW_PROP[i.kind]) return i.settings[WINDOW_PROP[i.kind]] ? { w: 1280, h: 720 } : { w: 0, h: 0 };
    return { w: 0, h: 0 };
  }
  transformOut(it) {
    const sz = this.sourceSize(it.source);
    return { ...it.transform, sourceWidth: sz.w, sourceHeight: sz.h, width: it.transform.boundsWidth, height: it.transform.boundsHeight };
  }
  itemOut(s, it, i) {
    return { sceneItemId: it.id, sceneItemIndex: i, sourceName: it.source, sourceType: 'OBS_SOURCE_TYPE_INPUT', inputKind: this.inputs.get(it.source)?.kind ?? null, sceneItemEnabled: it.enabled, sceneItemLocked: false };
  }

  handle(type, d) {
    switch (type) {
      case 'GetVersion': return { obsVersion: '30.2.3', obsWebSocketVersion: this.version, rpcVersion: this.rpcVersion, availableRequests: [], platform: this.os.toLowerCase() };
      case 'GetVideoSettings': return { baseWidth: this.canvas.w, baseHeight: this.canvas.h, outputWidth: this.canvas.w, outputHeight: this.canvas.h, fpsNumerator: 30, fpsDenominator: 1 };
      case 'GetInputKindList': return { inputKinds: d.unversioned === true ? [...this.kinds] : this.kinds.map((k) => VERSIONED[k] ?? k) };
      case 'GetSceneList': return { currentProgramSceneName: this.program, currentPreviewSceneName: null, scenes: [...this.scenes.keys()].map((n, i) => ({ sceneName: n, sceneIndex: i })) };
      case 'GetCurrentProgramScene': return { currentProgramSceneName: this.program, sceneName: this.program };
      case 'GetInputList': return { inputs: [...this.inputs].map(([n, i]) => ({ inputName: n, inputKind: VERSIONED[i.kind] ?? i.kind, unversionedInputKind: i.kind, inputUuid: `uuid-${n}` })) };
      case 'GetSceneItemList': return { sceneItems: this.scene(needStr(d, 'sceneName')).items.map((it, i) => this.itemOut(null, it, i)) };
      case 'CreateScene': {
        const n = needStr(d, 'sceneName');
        if (this.scenes.has(n)) throw new ObsError(601, 'A scene already exists by that name.');
        this.addScene(n);
        return { sceneUuid: `uuid-${n}` };
      }
      case 'CreateInput': {
        const scene = needStr(d, 'sceneName'); const name = needStr(d, 'inputName'); const kind = needStr(d, 'inputKind');
        this.scene(scene);
        if (!this.kinds.includes(kind)) throw new ObsError(605, 'Input kind not found.');
        if (this.inputs.has(name)) throw new ObsError(601, 'An input already exists by that name.');
        if (d.inputSettings !== undefined && (typeof d.inputSettings !== 'object' || d.inputSettings === null)) throw new ObsError(401, 'inputSettings must be an object.');
        const enabled = d.sceneItemEnabled === undefined ? true : needBool(d, 'sceneItemEnabled');
        const id = this.addInput(name, kind, d.inputSettings ?? {}, scene, enabled);
        return { inputUuid: `uuid-${name}`, sceneItemId: id };
      }
      case 'RemoveInput': {
        const n = needStr(d, 'inputName'); this.input(n);
        this.inputs.delete(n);
        for (const s of this.scenes.values()) s.items = s.items.filter((it) => it.source !== n);
        return undefined;
      }
      case 'GetInputSettings': { const i = this.input(needStr(d, 'inputName')); return { inputSettings: { ...i.settings }, inputKind: i.kind }; }
      case 'SetInputSettings': {
        const i = this.input(needStr(d, 'inputName'));
        const s = need(d, 'inputSettings');
        if (typeof s !== 'object' || s === null) throw new ObsError(401, 'inputSettings must be an object.');
        const overlay = d.overlay === undefined ? true : needBool(d, 'overlay');
        i.settings = overlay ? { ...i.settings, ...s } : { ...s };
        return undefined;
      }
      case 'GetInputPropertiesListPropertyItems': {
        const i = this.input(needStr(d, 'inputName')); const prop = needStr(d, 'propertyName');
        if (WINDOW_PROP[i.kind] === prop) return { propertyItems: this.windows.map((w) => ({ ...w, itemEnabled: true })) };
        if (DEVICE_PROP[i.kind] === prop) return { propertyItems: this.devices.map((w) => ({ ...w, itemEnabled: true })) };
        throw new ObsError(600, `Unable to find a property by the name of \`${prop}\` in input kind \`${i.kind}\`.`);
      }
      case 'CreateSceneItem': {
        const s = this.scene(needStr(d, 'sceneName')); const src = needStr(d, 'sourceName');
        this.input(src);
        const enabled = d.sceneItemEnabled === undefined ? true : needBool(d, 'sceneItemEnabled');
        void s;
        return { sceneItemId: this.addItem(d.sceneName, src, enabled) };
      }
      case 'GetSceneItemTransform': { const { it } = this.item(d); return { sceneItemTransform: this.transformOut(it) }; }
      case 'SetSceneItemTransform': {
        const { it } = this.item(d); const t = need(d, 'sceneItemTransform');
        if (typeof t !== 'object' || t === null) throw new ObsError(401, 'sceneItemTransform must be an object.');
        const next = { ...it.transform };
        const num = (k, lo, hi) => { if (t[k] === undefined) return; if (typeof t[k] !== 'number' || !Number.isFinite(t[k])) throw new ObsError(401, `${k} must be a number.`); if (t[k] < lo || t[k] > hi) throw new ObsError(402, `${k} is out of range.`); next[k] = t[k]; };
        const int = (k, lo, hi) => { if (t[k] === undefined) return; if (!Number.isInteger(t[k])) throw new ObsError(401, `${k} must be an integer.`); if (t[k] < lo || t[k] > hi) throw new ObsError(402, `${k} is out of range.`); next[k] = t[k]; };
        num('positionX', -90001, 90001); num('positionY', -90001, 90001); num('rotation', -360, 360); num('scaleX', -1e4, 1e4); num('scaleY', -1e4, 1e4);
        int('alignment', 0, 15); int('boundsAlignment', 0, 15); num('boundsWidth', 1, 13000); num('boundsHeight', 1, 13000);
        int('cropLeft', 0, 100000); int('cropRight', 0, 100000); int('cropTop', 0, 100000); int('cropBottom', 0, 100000);
        if (t.boundsType !== undefined) { if (!BOUNDS.includes(t.boundsType)) throw new ObsError(400, 'Invalid boundsType.'); next.boundsType = t.boundsType; }
        if (t.cropToBounds !== undefined) { if (typeof t.cropToBounds !== 'boolean') throw new ObsError(401, 'cropToBounds must be a boolean.'); next.cropToBounds = t.cropToBounds; }
        it.transform = next;
        return undefined;
      }
      case 'SetSceneItemEnabled': { const { it } = this.item(d); it.enabled = needBool(d, 'sceneItemEnabled'); return undefined; }
      case 'SetSceneItemIndex': {
        const { s, it } = this.item(d); const to = needInt(d, 'sceneItemIndex');
        if (to < 0 || to >= s.items.length) throw new ObsError(402, 'sceneItemIndex is out of range.');
        s.items.splice(s.items.indexOf(it), 1); s.items.splice(to, 0, it);
        return undefined;
      }
      default: throw new ObsError(204, `Unknown request type: ${type}`);
    }
  }
}
