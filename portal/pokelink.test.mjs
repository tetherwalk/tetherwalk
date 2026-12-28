// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of the Pokélink v2 adapter (portal/project/pokelink_feed.gd) and of its WebSocket (obs_server.gd, the
// fake theme test at the end, which runs a headless Godot and is skipped without one). Run by `node --test portal/*.test.mjs` (check.sh).
// The bytes come from portal/pokelink.golden.json, written by check_obs.gd (row pl_golden_bytes_match fails when the encoder's output
// and the file differ; POKELINK_GOLDEN_WRITE=1 rewrites it). This file decodes them with its own protobuf reader and its own field table,
// both written here from the wire format (no Pokélink file is used), and compares the result with the feed stored next to the bytes.
// The field numbers below are facts of the v2 format of `pokelink-web` master 7f9e2f18: this table pins them.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync, mkdtempSync, rmSync, writeFileSync, appendFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { tmpdir } from 'node:os';
import { spawn } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import net from 'node:net';
import { findGodot } from '../harness/lib/platform.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const golden = JSON.parse(readFileSync(join(here, 'pokelink.golden.json'), 'utf8'));
const gdSource = readFileSync(join(here, 'project', 'pokelink_feed.gd'), 'utf8');
const UPSTREAM = '7f9e2f18cab9eed9ef581574fdb9245197f570fc';

// ---- the schema: [field number, kind]. Kinds: u32 (varint), enum, bool, str, msg:<Name>, plus "rep" for repeated fields ----
const SCHEMA = {
  Base: { channel: [1, 'str'], username: [2, 'str'] },
  Party: { channel: [1, 'str'], username: [2, 'str'], party: [3, 'msg:PartyObject', 'rep'] },
  PartyObject: { pokemon: [1, 'msg:Pokemon'], changeId: [2, 'u32'] },
  Badges: { channel: [1, 'str'], username: [2, 'str'], badges: [3, 'msg:Badge', 'rep'] },
  Badge: { id: [1, 'str'], localeName: [2, 'str'], englishName: [3, 'str'], obtained: [4, 'bool'], sprite: [5, 'str'] },
  GraveyardUpdate: { channel: [1, 'str'], username: [2, 'str'], graves: [3, 'msg:Pokemon', 'rep'] },
  PokemonDeath: { channel: [1, 'str'], username: [2, 'str'], pokemon: [3, 'msg:Pokemon'] },
  PokemonRevive: { channel: [1, 'str'], username: [2, 'str'], graveId: [3, 'str'] },
  Pokemon: {
    pid: [1, 'u32'], species: [2, 'u32'], level: [3, 'u32'], hp: [7, 'msg:HP'], status: [12, 'enum'], translations: [13, 'msg:PokemonTranslations'],
    color: [15, 'str'], fallbackSprite: [16, 'str'], fallbackPartySprite: [17, 'str'], nickname: [18, 'str'], heldItem: [19, 'u32'],
    gender: [20, 'enum'], isEgg: [22, 'bool'], nature: [24, 'u32'], isShiny: [25, 'bool'], levelMet: [31, 'u32'], graveyardMeta: [32, 'msg:GraveMeta'], uid: [37, 'str'],
  },
  HP: { max: [1, 'u32'], current: [2, 'u32'] },
  PokemonTranslations: { english: [1, 'msg:TranslationsObject'], locale: [2, 'msg:TranslationsObject'] },
  TranslationsObject: { speciesName: [1, 'str'], status: [2, 'str'], types: [3, 'str', 'rep'], heldItemName: [5, 'str'], locationMetName: [11, 'str'], natureName: [12, 'str'] },
  GraveMeta: { id: [2, 'str'] },
};
const CHANNELS = {
  'client:party:updated': 'Party', 'client:badges:updated': 'Badges', 'client:graveyard:updated': 'GraveyardUpdate',
  'client:party:death': 'PokemonDeath', 'client:party:revive': 'PokemonRevive',
};
const STATUS = { psn: 1, slp: 2, par: 3, frz: 4, brn: 5, tox: 6 }; // StatusEffect; 0 is healthy
const STATUS_WORDS = ['Healthy', 'Poisoned', 'Asleep', 'Paralyzed', 'Frozen', 'Burned', 'Badly Poisoned'];
const GENDER = { male: 0, female: 1, genderless: 2 };

// ---- the reader ----
const hex = (h) => Uint8Array.from(h.match(/../g) ?? [], (x) => parseInt(x, 16));
function readVarint(b, i) {
  let v = 0n; let shift = 0n;
  for (;;) {
    if (i >= b.length || shift > 63n) throw new Error('truncated varint');
    const c = b[i++];
    v |= BigInt(c & 0x7f) << shift;
    shift += 7n;
    if (c < 0x80) return [v, i];
  }
}
// -> [{ field, wire, value }]: value a BigInt for varints, the bytes for length-delimited, a number for fixed 64/32
function fields(b) {
  const out = [];
  let i = 0;
  while (i < b.length) {
    const [key, j] = readVarint(b, i); i = j;
    const field = Number(key >> 3n); const wire = Number(key & 7n);
    if (wire === 0) { const [v, k] = readVarint(b, i); out.push({ field, wire, value: v }); i = k; }
    else if (wire === 2) {
      const [n, k] = readVarint(b, i); const end = k + Number(n);
      if (end > b.length) throw new Error('truncated length-delimited field');
      out.push({ field, wire, value: b.subarray(k, end) }); i = end;
    } else if (wire === 1) { out.push({ field, wire, value: new DataView(b.buffer, b.byteOffset + i, 8).getFloat64(0, true) }); i += 8; }
    else if (wire === 5) { out.push({ field, wire, value: new DataView(b.buffer, b.byteOffset + i, 4).getFloat32(0, true) }); i += 4; }
    else throw new Error(`wire type ${wire}`);
  }
  return out;
}
// Decode by the schema; a field number the schema does not know, or the wrong wire type, throws (strict: nothing slips through)
function decode(name, b) {
  const byNum = new Map(Object.entries(SCHEMA[name]).map(([k, [n, kind, rep]]) => [n, { k, kind, rep }]));
  const out = {};
  for (const { field, wire, value } of fields(b)) {
    const f = byNum.get(field);
    if (!f) throw new Error(`${name}: unknown field ${field}`);
    let v;
    if (f.kind === 'str') { assert.equal(wire, 2, `${name}.${f.k} wire`); v = new TextDecoder('utf-8', { fatal: true }).decode(value); }
    else if (f.kind.startsWith('msg:')) { assert.equal(wire, 2, `${name}.${f.k} wire`); v = decode(f.kind.slice(4), value); }
    else { assert.equal(wire, 0, `${name}.${f.k} wire`); v = f.kind === 'bool' ? value !== 0n : Number(value); }
    if (f.rep) (out[f.k] ??= []).push(v);
    else { assert.ok(!(f.k in out), `${name}.${f.k} written twice`); out[f.k] = v; }
  }
  return out;
}
// The page's way: Base first (the first two fields), then the message the channel names
function decodeMessage(b) {
  const base = decode('Base', b.subarray(0, firstTwoLength(b)));
  const type = CHANNELS[base.channel];
  assert.ok(type, `unknown channel ${base.channel}`);
  return { base, type, msg: decode(type, b) };
}
function firstTwoLength(b) {
  const f = fields(b);
  assert.ok(f.length >= 2 && f[0].field === 1 && f[1].field === 2, 'starts with Base channel and username');
  let i = 0;
  for (let n = 0; n < 2; n++) { const [, j] = readVarint(b, i); const [len, k] = readVarint(b, j); i = k + Number(len); }
  return i;
}

const TYPE_WORDS = ['Normal', 'Fighting', 'Flying', 'Poison', 'Ground', 'Rock', 'Bug', 'Ghost', 'Steel', '???', 'Fire', 'Water', 'Grass', 'Electric', 'Psychic', 'Ice', 'Dragon', 'Dark'];
const NATURE_WORDS = ['Hardy', 'Lonely', 'Brave', 'Adamant', 'Naughty', 'Bold', 'Docile', 'Relaxed', 'Impish', 'Lax', 'Timid', 'Hasty', 'Serious', 'Jolly', 'Naive', 'Modest', 'Mild', 'Quiet', 'Bashful', 'Rash', 'Calm', 'Gentle', 'Sassy', 'Careful', 'Quirky'];
// ---- our expectations, worked out here from the feed (not from the GDScript) ----
function fnv1a(s) {
  let h = 0x811c9dc5;
  for (const c of new TextEncoder().encode(s)) h = Math.imul(h ^ c, 0x01000193) >>> 0;
  return h;
}
const realPid = (pid) => Number.isInteger(pid) && pid > 0 && pid <= 0xffffffff;
const keyPid = (pid, uid) => (realPid(pid) ? pid : (fnv1a(uid) | 0x80000000) >>> 0);
function graveIds(feed, side) {
  const seen = {};
  return feed.graveyard.filter((g) => g.side === side).map((g) => {
    const id = realPid(g.pid) ? `${side}-${g.pid}` : `${side}-${g.species}-${g.level}-${g.area}`;
    seen[id] = (seen[id] ?? 0) + 1;
    return { ...g, id: seen[id] === 1 ? id : `${id}-${seen[id]}` };
  });
}
function expectPokemon(e, uid, tints, grave) {
  const st = STATUS[e.status?.[0]] ?? 0;
  const egg = e.egg === true; // an egg says "Egg", with no types, no nature, no item name and the themes' egg picture
  if (egg) e = { ...e, name: 'Egg', type_ids: [], nature_id: e.nature_id, item_name: '' };
  const icon = egg ? 'https://assets.pokelink.xyz/assets/sprites/egg.png' : `$POKELINK_HOST/icon/${e.species}.png`;
  const tr = { speciesName: e.name, status: STATUS_WORDS[st], ...(grave && e.area ? { locationMetName: e.area } : {}) };
  // Feed API v1.1: English type/nature words are a fixed table by id; the locale ones are the ROM's, the English ones when it has none
  const ids = (e.type_ids ?? []).filter((t) => t !== 9 && t >= 0 && t < TYPE_WORDS.length);
  const en = { ...tr }, lo = { ...tr };
  if (ids.length) { en.types = ids.map((t) => TYPE_WORDS[t]); lo.types = ids.map((t, i) => (e.types?.[i] ? e.types[i] : TYPE_WORDS[t])); }
  const nat = !egg && Number.isInteger(e.nature_id) && e.nature_id >= 0 && e.nature_id < NATURE_WORDS.length ? e.nature_id : -1;
  if (nat >= 0) { en.natureName = NATURE_WORDS[nat]; lo.natureName = e.nature || NATURE_WORDS[nat]; }
  if (e.item_name) { en.heldItemName = e.item_name; lo.heldItemName = e.item_name; }
  const out = {
    pid: keyPid(e.pid, uid), species: e.species, level: e.level, hp: { max: e.max ?? 0, current: e.hp ?? 0 }, status: st,
    translations: { english: en, locale: lo }, fallbackSprite: icon,
    fallbackPartySprite: icon, heldItem: e.held_item, isEgg: e.egg === true, isShiny: e.shiny === true, uid,
  };
  if (!egg && tints[String(e.species)]) out.color = tints[String(e.species)];
  if (e.nick) out.nickname = e.nick;
  if (e.gender in GENDER) out.gender = GENDER[e.gender];
  if (nat >= 0) out.nature = nat;
  if (grave) { out.levelMet = e.level; out.graveyardMeta = { id: uid }; }
  return out;
}
const { feed } = golden;
const decoded = golden.messages.map((m) => ({ ...m, ...decodeMessage(hex(m.hex)) }));
const find = (user, type) => decoded.find((d) => d.base.username === user && d.type === type)?.msg;

test('the field table in pokelink_feed.gd is the one pinned here, and names the upstream commit', () => {
  assert.ok(gdSource.includes(UPSTREAM), 'upstream commit in the adapter');
  assert.equal(golden.upstream, `pokelink-web ${UPSTREAM}`);
  const block = gdSource.match(/const FIELDS := (\{[\s\S]*?\n\})/);
  assert.ok(block, 'FIELDS block');
  const gd = JSON.parse(block[1].replace(/,(\s*[}\]])/g, '$1'));
  const pinned = Object.fromEntries(Object.entries(SCHEMA).map(([m, fs]) => [m, Object.fromEntries(Object.entries(fs).map(([k, [n]]) => [k, n]))]));
  assert.deepEqual(gd, pinned);
  for (const [ch, type] of Object.entries(CHANNELS)) assert.ok(gdSource.includes(`"${ch}"`), `channel ${ch} (${type})`);
  assert.match(gdSource, /const STATUS := \{"": 0, "psn": 1, "slp": 2, "par": 3, "frz": 4, "brn": 5, "tox": 6\}/);
  assert.match(gdSource, /const GENDER := \{"male": 0, "female": 1, "genderless": 2\}/);
});

test('the reader itself: varints, a negative int, double and float', () => {
  assert.deepEqual(fields(hex('089601')), [{ field: 1, wire: 0, value: 150n }]);
  assert.equal(fields(hex('08ffffffffffffffffff01'))[0].value, (1n << 64n) - 1n);
  assert.equal(fields(hex('31000000000000f83f'))[0].value, 1.5);
  assert.equal(fields(hex('a5020000c03f'))[0].field, 36);
  assert.equal(fields(hex('a5020000c03f'))[0].value, 1.5);
  assert.throws(() => decode('HP', hex('1801')), /unknown field 3/);
});

test('both players: six messages, Base first, users P1 and P2', () => {
  assert.deepEqual(decoded.map((d) => `${d.base.username} ${d.type}`), [
    'P1 Party', 'P1 Badges', 'P1 GraveyardUpdate', 'P2 Party', 'P2 Badges', 'P2 GraveyardUpdate']);
  for (const d of decoded) {
    assert.equal(d.base.channel, d.channel);
    assert.equal(d.msg.channel, d.channel);
    assert.equal(d.msg.username, d.user);
  }
});

for (const [side, user] of [['me', 'P1'], ['partner', 'P2']]) {
  test(`${user}: the party reads back equal to the feed (six slots)`, () => {
    const party = find(user, 'Party').party;
    assert.equal(party.length, 6);
    const want = feed[side].party;
    want.forEach((e, i) => {
      const uid = realPid(e.pid) ? String(e.pid) : `slot${i}-${e.species}`;
      assert.deepEqual(party[i].pokemon, expectPokemon(e, uid, feed.tints, false), `slot ${i}`);
    });
    for (let i = want.length; i < 6; i++) assert.deepEqual(party[i], {}, `empty slot ${i}`);
  });

  test(`${user}: badges follow the mask`, () => {
    const badges = find(user, 'Badges').badges;
    assert.equal(badges.length, 8);
    badges.forEach((b, i) => {
      const want = { id: String(i + 1), localeName: `Badge ${i + 1}`, englishName: `Badge ${i + 1}`, sprite: `$POKELINK_HOST/badge/${i + 1}.png` };
      want.obtained = (feed[side].badge_mask & (1 << i)) !== 0; // written even when false: the decoder sees the same either way
      assert.deepEqual(b, want);
    });
  });

  test(`${user}: the graves read back equal to the feed, with unique ids`, () => {
    const graves = find(user, 'GraveyardUpdate').graves ?? [];
    const want = graveIds(feed, side);
    assert.equal(graves.length, want.length);
    want.forEach((g, i) => assert.deepEqual(graves[i], expectPokemon(g, g.id, feed.tints, true), `grave ${i}`));
    assert.equal(new Set(graves.map((g) => g.graveyardMeta.id)).size, graves.length);
  });
}

test('pid 0 (a partner on an older build): the key is slot plus species, never 0, and distinct per slot', () => {
  const p = find('P2', 'Party').party.filter((s) => s.pokemon).map((s) => s.pokemon);
  assert.ok(feed.partner.party.every((e) => e.pid === 0), 'the fixture partner has no personality');
  assert.deepEqual(p.map((x) => x.uid), feed.partner.party.map((e, i) => `slot${i}-${e.species}`));
  for (const x of p) {
    assert.ok(x.pid >= 0x80000000, 'fallback bit');
    assert.equal(x.pid, (fnv1a(x.uid) | 0x80000000) >>> 0);
    assert.ok(!('gender' in x), 'unknown gender is left out, not sent as male');
    assert.equal(x.heldItem, 0, 'no item is 0, written');
  }
  assert.equal(new Set(p.map((x) => x.pid)).size, p.length);
  const graves = find('P2', 'GraveyardUpdate').graves;
  assert.deepEqual(graves.map((g) => g.uid), ['partner-12-5-Route 102', 'partner-12-5-Route 102-2']);
  assert.ok(graves.every((g) => g.pid === ((fnv1a(g.uid) | 0x80000000) >>> 0)));
});

test('a real personality is kept as pid and as the uid', () => {
  const p = find('P1', 'Party').party[0].pokemon;
  assert.equal(p.pid, 3735928559);
  assert.equal(p.uid, '3735928559');
  assert.equal(p.gender, GENDER.female);
  assert.equal(p.heldItem, 13);
});

test('PokemonDeath and PokemonRevive', () => {
  const d = decodeMessage(hex(golden.death));
  assert.equal(d.type, 'PokemonDeath');
  assert.equal(d.base.username, 'P1');
  const g = graveIds(feed, 'me')[0];
  assert.deepEqual(d.msg.pokemon, expectPokemon(g, g.id, feed.tints, true));
  const r = decodeMessage(hex(golden.revive));
  assert.deepEqual(r.msg, { channel: 'client:party:revive', username: 'P1', graveId: g.id });
});

test('no room code and no typed names in the default bytes', () => {
  const all = Buffer.from([...golden.messages.map((m) => m.hex), golden.death, golden.revive].join(''), 'hex').toString('latin1');
  assert.ok(!all.includes('ABCD1234'));
  assert.ok(!all.includes('You') && !all.includes('Partner'));
});

// ---- The fake theme test. A headless Godot (check_pokelink_ws.gd) serves the golden feed with the Pokélink switch on; this file
// is the theme: a raw socket (so it sets its own Origin), the WebSocket upgrade, the v2 handshake, then it decodes what arrives. ----
const GODOT = findGodot();
const THEME_ORIGIN = 'https://assets.pokelink.xyz';
const HANDSHAKE = JSON.stringify({ handshake: { version: 2, client: 'WebSource', dataType: 'Protobuf', gzip: false } });

async function startGodot() {
  const dir = mkdtempSync(join(tmpdir(), 'plws-'));
  const cmd = join(dir, 'cmd.txt');
  writeFileSync(cmd, '');
  const p = spawn(GODOT, ['--headless', '--path', join(here, 'project'), '--script', 'res://tests/check_pokelink_ws.gd', '--',
    `--golden=${join(here, 'pokelink.golden.json')}`, `--cmd=${cmd}`],
  { windowsHide: true, env: { ...process.env, XDG_DATA_HOME: join(dir, 'data'), APPDATA: join(dir, 'data') } });
  let out = '';
  const waiters = [];
  const wake = () => { for (const w of [...waiters]) w(); };
  p.stdout.setEncoding('utf8');
  p.stdout.on('data', (d) => { out += d; wake(); });
  p.stderr.on('data', (d) => { out += d; wake(); });
  let exited = false;
  p.on('exit', () => { exited = true; wake(); });
  const waitOut = (re, ms = 60_000) => new Promise((res, rej) => {
    const t = setTimeout(() => { done(); rej(new Error(`timed out waiting for ${re} in:\n${out}`)); }, ms);
    const check = () => {
      const m = re.exec(out);
      if (m) { done(); res(m); } else if (exited) { done(); rej(new Error(`Godot exited before ${re}:\n${out}`)); }
    };
    const done = () => { clearTimeout(t); waiters.splice(waiters.indexOf(check), 1); };
    waiters.push(check);
    check();
  });
  // A Godot that never says "ready" (or exits) used to be left running: this function threw before the caller's try/finally existed,
  // so nothing stopped it (saw one hang for 55 min). Kill it, with SIGKILL as the fallback, before the error leaves.
  const startTimeoutMs = Number(process.env.PLWS_START_TIMEOUT_MS) || 60_000;
  let port;
  try {
    port = Number((await waitOut(/PLWS ready (\d+)/, startTimeoutMs))[1]);
  } catch (e) {
    p.kill('SIGKILL');
    rmSync(dir, { recursive: true, force: true });
    throw e;
  }
  let sent = 0;
  return {
    port,
    // one command; resolves when the script has run it
    async send(line) {
      appendFileSync(cmd, `${line}\n`);
      sent += 1;
      const n = sent;
      await waitOut(new RegExp(`(?:PLWS did [^\\n]*\\n[\\s\\S]*){${n}}`));
    },
    sendNoWait(line) { appendFileSync(cmd, `${line}\n`); sent += 1; },
    out: () => out,
    async stop() {
      if (!exited) { appendFileSync(cmd, 'quit\n'); await waitOut(/PLWS done/, 10_000).catch(() => p.kill()); }
      if (!exited) await new Promise((r) => { p.once('exit', r); setTimeout(() => { p.kill('SIGKILL'); r(); }, 5000); });
      rmSync(dir, { recursive: true, force: true });
    },
  };
}

// A client frame: FIN, masked (a page always masks), 7- or 16-bit length
function clientFrame(op, payload, { masked = true } = {}) {
  const len = payload.length;
  const head = len < 126 ? Buffer.from([0x80 | op, (masked ? 0x80 : 0) | len]) : Buffer.from([0x80 | op, (masked ? 0x80 : 0) | 126, len >> 8, len & 255]);
  if (!masked) return Buffer.concat([head, payload]);
  const mask = randomBytes(4);
  return Buffer.concat([head, mask, Buffer.from(payload.map((b, i) => b ^ mask[i % 4]))]);
}

// Open the socket as a theme does. Resolves with the response head; on a 101 the frames that follow land in c.frames ({op, data, t}).
function connect(port, { origin = THEME_ORIGIN, host = `127.0.0.1:${port}` } = {}) {
  return new Promise((resolve, reject) => {
    const sock = net.connect(port, '127.0.0.1');
    const key = randomBytes(16).toString('base64');
    const c = { sock, key, frames: [], closed: false, status: 0, headers: {}, waiters: [] };
    const wake = () => { for (const w of [...c.waiters]) w(); };
    let buf = Buffer.alloc(0);
    let head = true;
    const parse = () => {
      if (head) {
        const end = buf.indexOf('\r\n\r\n');
        if (end < 0) return;
        const lines = buf.subarray(0, end).toString('latin1').split('\r\n');
        c.status = Number(lines[0].split(' ')[1]);
        for (const l of lines.slice(1)) { const i = l.indexOf(':'); c.headers[l.slice(0, i).trim().toLowerCase()] = l.slice(i + 1).trim(); }
        buf = buf.subarray(end + 4);
        head = false;
        if (c.status !== 101) buf = Buffer.alloc(0); // the refusal's body
        resolve(c);
      }
      for (;;) {
        if (buf.length < 2) return;
        assert.equal(buf[1] & 0x80, 0, 'server frames are never masked');
        let n = buf[1] & 0x7f; let i = 2;
        if (n === 126) { if (buf.length < 4) return; n = buf.readUInt16BE(2); i = 4; }
        else if (n === 127) { if (buf.length < 10) return; n = Number(buf.readBigUInt64BE(2)); i = 10; }
        if (buf.length < i + n) return;
        c.frames.push({ fin: (buf[0] & 0x80) !== 0, op: buf[0] & 0x0f, data: buf.subarray(i, i + n), t: performance.now() });
        buf = buf.subarray(i + n);
        wake();
      }
    };
    sock.on('data', (d) => { buf = Buffer.concat([buf, d]); parse(); });
    sock.on('close', () => { c.closed = true; if (head) resolve(c); wake(); });
    sock.on('error', (e) => { if (head) reject(e); });
    sock.write(`GET / HTTP/1.1\r\nHost: ${host}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: ${key}\r\n`
      + `Sec-WebSocket-Version: 13\r\n${origin === null ? '' : `Origin: ${origin}\r\n`}\r\n`);
    c.text = (s) => sock.write(clientFrame(1, Buffer.from(s)));
    c.raw = (b) => sock.write(b);
    // wait until pred(c) holds, or the socket closed (then the caller's asserts tell what was missing)
    c.until = (pred, ms = 5000) => new Promise((res) => {
      const t = setTimeout(() => { done(); res(false); }, ms);
      const check = () => { if (pred(c)) { done(); res(true); } else if (c.closed) { done(); res(pred(c)); } };
      const done = () => { clearTimeout(t); c.waiters.splice(c.waiters.indexOf(check), 1); };
      c.waiters.push(check);
      check();
    });
    c.binary = () => c.frames.filter((f) => f.op === 2).map((f) => ({ ...decodeMessage(new Uint8Array(f.data)), t: f.t, bytes: f.data }));
    c.closeCode = () => { const f = c.frames.find((x) => x.op === 8); return f && f.data.length >= 2 ? f.data.readUInt16BE(0) : null; };
    c.end = () => sock.destroy();
  });
}
const label = (m) => `${m.base.username} ${m.type}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

test('fake theme: the WebSocket on a headless Godot', { skip: !existsSync(GODOT) && `no Godot at ${GODOT}` }, async (t) => {
  const g = await startGodot();
  try {
    const theme = await connect(g.port);
    await t.test('upgrade: 101 with the RFC 6455 accept key', () => {
      assert.equal(theme.status, 101, g.out());
      assert.equal(theme.headers['sec-websocket-accept'], createHash('sha1').update(`${theme.key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`).digest('base64'));
      assert.equal(theme.headers.upgrade.toLowerCase(), 'websocket');
    });

    await t.test('the v2 handshake gets Base then Party for P1 and P2, equal to the feed', async () => {
      theme.text(HANDSHAKE);
      assert.ok(await theme.until((c) => c.binary().length >= 6), `six messages, got ${theme.binary().map(label)}\n${g.out()}`);
      const got = theme.binary();
      assert.deepEqual(got.map(label), ['P1 Party', 'P1 Badges', 'P1 GraveyardUpdate', 'P2 Party', 'P2 Badges', 'P2 GraveyardUpdate']);
      assert.ok(theme.frames.every((f) => f.fin), 'one whole frame per message');
      for (const user of ['P1', 'P2']) {
        const party = got.find((m) => label(m) === `${user} Party`).msg.party;
        const want = find(user, 'Party').party;
        assert.equal(party.length, 6);
        party.forEach((slot, i) => {
          assert.deepEqual(slot.pokemon, want[i].pokemon, `${user} slot ${i}`);
          assert.equal(slot.changeId, 1, `${user} slot ${i}: the first Party carries change 1`);
        });
        // Badges and the graveyard carry no counter: the very bytes of the golden file
        for (const type of ['Badges', 'GraveyardUpdate']) {
          const gold = golden.messages.find((m) => m.user === user && CHANNELS[m.channel] === type).hex;
          assert.equal(got.find((m) => label(m) === `${user} ${type}`).bytes.toString('hex'), gold, `${user} ${type}`);
        }
      }
    });

    await t.test('a feed change pushes a new Party, then the death before the graveyard, and nothing for P2', async () => {
      const before = theme.binary().length;
      await g.send('change');
      assert.ok(await theme.until((c) => c.binary().length >= before + 3), g.out());
      await sleep(400);
      const fresh = theme.binary().slice(before);
      assert.deepEqual(fresh.map(label), ['P1 Party', 'P1 PokemonDeath', 'P1 GraveyardUpdate']);
      const slot0 = fresh[0].msg.party[0];
      assert.equal(slot0.pokemon.hp.current, Math.max(1, feed.me.party[0].hp - 7));
      assert.equal(slot0.changeId, 2);
      assert.equal(fresh[1].msg.pokemon.uid, 'me-4242');
      assert.deepEqual(fresh[2].msg.graves.map((x) => x.uid), ['me-77', 'me-4242']);
    });

    await t.test('pushes are at most four a second however fast the feed changes', async () => {
      const before = theme.binary().length;
      for (const hp of [3, 4, 5, 6, 7, 8, 9, 10]) { g.sendNoWait(`hp ${hp}`); await sleep(30); }
      await sleep(900);
      const parties = theme.binary().slice(before).filter((m) => label(m) === 'P1 Party');
      assert.ok(parties.length >= 1 && parties.length < 8, `${parties.length} pushes for 8 changes`);
      assert.equal(parties.at(-1).msg.party[0].pokemon.hp.current, 10, 'the last value arrives');
      for (let i = 1; i < parties.length; i++) assert.ok(parties[i].t - parties[i - 1].t >= 230, `gap ${parties[i].t - parties[i - 1].t} ms`);
    });

    await t.test('a local theme file (Origin null) and a second source get the current state', async () => {
      const local = await connect(g.port, { origin: 'null' });
      assert.equal(local.status, 101);
      local.text(HANDSHAKE);
      assert.ok(await local.until((c) => c.binary().length >= 6));
      assert.equal(local.binary()[0].msg.party[0].pokemon.hp.current, 10);
      local.end();
    });

    await t.test('ping gets a pong; an unmasked frame closes with 1002', async () => {
      theme.raw(clientFrame(9, Buffer.from('hi')));
      assert.ok(await theme.until((c) => c.frames.some((f) => f.op === 10 && f.data.toString() === 'hi')), 'pong');
      const bad = await connect(g.port);
      bad.raw(clientFrame(1, Buffer.from(HANDSHAKE), { masked: false }));
      assert.ok(await bad.until((c) => c.closed));
      assert.equal(bad.closeCode(), 1002);
      assert.equal(bad.binary().length, 0);
    });

    await t.test('refused: a foreign Origin, no Origin, a foreign Host', async () => {
      for (const [opts, code] of [[{ origin: 'https://evil.example' }, 403], [{ origin: null }, 403], [{ origin: 'http://127.0.0.1' }, 403],
        [{ host: `evil.example:${g.port}` }, 403]]) {
        const c = await connect(g.port, opts);
        assert.equal(c.status, code, JSON.stringify(opts));
        assert.ok(await c.until((x) => x.closed));
        assert.equal(c.frames.length, 0);
      }
    });

    await t.test('refused: a handshake version other than 2', async () => {
      const c = await connect(g.port);
      assert.equal(c.status, 101);
      c.text(JSON.stringify({ handshake: { version: 3, client: 'WebSource', dataType: 'Protobuf', gzip: false } }));
      assert.ok(await c.until((x) => x.closed));
      assert.equal(c.closeCode(), 1008);
      assert.equal(c.binary().length, 0);
      assert.match(g.out(), /refused: version 3$/m);
    });

    await t.test('two teams past species 251: a theme gets the National Dex numbers, and an egg does not say what is inside', async () => {
      await g.send('hoenn');
      const c = await connect(g.port);
      c.text(HANDSHAKE);
      // the newest Party of a user: the first one after the handshake may still hold the old team
      const team = (user) => (c.binary().findLast((m) => m.type === 'Party' && m.base.username === user)?.msg.party ?? []).filter((p) => p.pokemon).map((p) => p.pokemon);
      // Torchic, Gardevoir; Mudkip (an egg), Shedinja: the themes name their pictures by these numbers
      const want = { P1: [255, 282], P2: [258, 292] }, species = () => ({ P1: team('P1').map((p) => p.species), P2: team('P2').map((p) => p.species) });
      // waited for by number, not by size: the old team of P2 has two as well
      await c.until(() => JSON.stringify(species()) === JSON.stringify(want));
      assert.deepEqual(species(), want);
      assert.equal(team('P1')[0].fallbackSprite, '$POKELINK_HOST/icon/280.png'); // our own icons keep the game's number
      const egg = team('P2')[0];
      assert.equal(egg.translations.english.speciesName, 'Egg');
      assert.equal(egg.translations.locale.speciesName, 'Egg');
      assert.equal(egg.translations.english.types, undefined);
      assert.equal(egg.fallbackPartySprite, 'https://assets.pokelink.xyz/assets/sprites/egg.png');
      assert.equal(egg.nickname, undefined);
      c.end();
    });

    await t.test('refused: the switch off closes the live socket and answers 404', async () => {
      await g.send('off');
      assert.ok(await theme.until((c) => c.closed));
      assert.equal(theme.closeCode(), 1001);
      const c = await connect(g.port);
      assert.equal(c.status, 404);
      assert.ok(await c.until((x) => x.closed));
    });
  } finally {
    await g.stop();
  }
});
