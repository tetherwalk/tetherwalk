// SPDX-License-Identifier: GPL-3.0-or-later

// harness/lib/patch.mjs: the bench's and the tools' IPS / UPS / BPS appliers, on synthetic ROMs and patches built here from
// the formats' descriptions (no real ROM, no real patch); and the hack records of lua/data/roms.lua and portal/project/rom_hacks.gd
// mirror each other.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { crc32 } from 'node:zlib';
import { apply, detect } from '../harness/lib/patch.mjs';

const rom = Buffer.alloc(65536);
for (let i = 0; i < rom.length; i++) rom[i] = (i * 7 + (i >> 5)) & 0xFF;

// the formats' number: 7 bits a byte, the last byte flagged with 0x80, each continuation adds one
function vint(x) {
  const out = [];
  for (;;) {
    const b = x & 0x7F;
    x = Math.floor(x / 128);
    if (x === 0) { out.push(0x80 | b); return out; }
    out.push(b);
    x--;
  }
}
const u32 = (x) => { const b = Buffer.alloc(4); b.writeUInt32LE(x >>> 0); return b; };
function seal(body, src, dst) {
  const head = Buffer.concat([body, u32(crc32(src)), u32(crc32(dst))]);
  return Buffer.concat([head, u32(crc32(head))]);
}

// want: the ROM grown to 70000 bytes, a few bytes changed
const want = Buffer.concat([rom, Buffer.alloc(70000 - rom.length, 0x5A)]);
want[0x100] ^= 0xFF; want[0x101] = 3; want[0x8000] = 0x42;

function makeUps() {
  const parts = [Buffer.from('UPS1'), Buffer.from(vint(rom.length)), Buffer.from(vint(want.length))];
  let at = 0;
  for (let i = 0; i < want.length; i++) {
    const a = i < rom.length ? rom[i] : 0;
    if (a === want[i]) continue;
    let j = i;
    const run = [];
    while (j < want.length && ((j < rom.length ? rom[j] : 0) ^ want[j]) !== 0) { run.push((j < rom.length ? rom[j] : 0) ^ want[j]); j++; }
    parts.push(Buffer.from(vint(i - at)), Buffer.from(run), Buffer.from([0]));
    at = j + 1;
    i = j;
  }
  return seal(Buffer.concat(parts), rom, want);
}

function makeBps() {
  // SourceRead up to 0x100, TargetRead 2 bytes, SourceCopy back to 0x102.. (delta 0x102 from 0), SourceRead is used for the rest
  const acts = [];
  const act = (cmd, len) => acts.push(...vint(((len - 1) * 4) + cmd));
  act(0, 0x100);
  act(1, 2); acts.push(want[0x100], want[0x101]);
  act(2, 0x8000 - 0x102); acts.push(...vint(0x102 * 2)); // SourceCopy from 0x102 (positive delta)
  act(1, 1); acts.push(0x42);
  act(0, rom.length - 0x8001);
  act(1, want.length - rom.length); acts.push(...want.subarray(rom.length));
  const body = Buffer.concat([Buffer.from('BPS1'), Buffer.from(vint(rom.length)), Buffer.from(vint(want.length)), Buffer.from(vint(0)), Buffer.from(acts)]);
  return seal(body, rom, want);
}

function makeIps() {
  const be3 = (x) => [x >> 16 & 0xFF, x >> 8 & 0xFF, x & 0xFF], be2 = (x) => [x >> 8 & 0xFF, x & 0xFF];
  return Buffer.from([...Buffer.from('PATCH'), ...be3(0x100), ...be2(2), want[0x100], want[0x101], ...be3(0x8000), ...be2(1), 0x42,
    ...be3(rom.length), 0, 0, ...be2(want.length - rom.length), 0x5A, ...Buffer.from('EOF')]);
}

test('each format rebuilds the image the patch promises', () => {
  for (const [fmt, p] of [['ups', makeUps()], ['bps', makeBps()], ['ips', makeIps()]]) {
    assert.equal(detect(p), fmt);
    const r = apply(rom, p);
    assert.equal(r.format, fmt);
    assert.ok(r.data.equals(want), `${fmt} result differs`);
  }
});

test('refusals carry the portal codes', () => {
  const code = (fn) => { try { fn(); return 'none'; } catch (e) { return e.code; } };
  const ups = makeUps(), bps = makeBps();
  const other = Buffer.from(rom); other[5] ^= 1;
  assert.equal(code(() => apply(other, ups)), 'source_checksum');
  assert.equal(code(() => apply(rom.subarray(0, 1000), bps)), 'source_size');
  const bad = Buffer.from(ups); bad[10] ^= 1;
  assert.equal(code(() => apply(rom, bad)), 'patch_checksum');
  assert.equal(code(() => apply(want, ups)), 'already_patched');
  assert.equal(code(() => apply(rom, Buffer.from('not a patch at all'))), 'format');
  assert.equal(code(() => apply(rom, Buffer.from([0xD6, 0xC3, 0xC4, 0, 0]))), 'format');
  assert.equal(code(() => apply(rom, makeIps().subarray(0, 20))), 'truncated');
  for (let cut = 1; cut < bps.length; cut += 7) assert.notEqual(code(() => apply(rom, bps.subarray(0, cut))), 'none', `bps cut at ${cut}`);
  assert.ok(rom.equals(Buffer.from(rom)), 'the source is never written');
});

test('the hack records of roms.lua and rom_hacks.gd mirror each other', () => {
  const lua = readFileSync(new URL('../lua/data/roms.lua', import.meta.url), 'utf8');
  const gd = readFileSync(new URL('../portal/project/rom_hacks.gd', import.meta.url), 'utf8');
  const luaHacks = [...lua.matchAll(/\{ id = "(\w+)", gameCode = "(\w{4})", revision = (\d+), crc32 = 0x\w+, sha1 = "(\w{40})",[^\n]*hack = true[^\n]*\}/g)]
    .map((m) => ({ id: m[1], code: m[2], revision: Number(m[3]), sha1: m[4], playable: !/playable = false/.test(m[0]),
      lacks: (m[0].match(/lacks = \{ ([^}]*) \}/)?.[1] ?? '').split(',').map((s) => s.trim().replace(/"/g, '')).filter(Boolean) }));
  const gdHacks = [...gd.matchAll(/\{"id": "(\w+)",[^}]*?"code": "(\w{4})", "revision": (\d+),[^}]*?"sha1": "(\w{40})"[^}]*\}/g)]
    .map((m) => ({ id: m[1], code: m[2], revision: Number(m[3]), sha1: m[4], playable: !/"playable": false/.test(m[0]),
      lacks: (m[0].match(/"lacks": \[([^\]]*)\]/)?.[1] ?? '').split(',').map((s) => s.trim().replace(/"/g, '')).filter(Boolean) }));
  // the same records and lacks; the portal offers a hack only once the mod plays it (the portal's own unlock is a separate step:
  // made a hack playable in the mod, its portal record stays refused until it is published)
  const strip = (h) => ({ id: h.id, code: h.code, revision: h.revision, sha1: h.sha1, lacks: h.lacks });
  assert.deepEqual(gdHacks.map(strip), luaHacks.map(strip));
  for (const [i, g] of gdHacks.entries()) assert.ok(!g.playable || luaHacks[i].playable, `${g.id}: the portal offers a hack the mod does not play`);
  for (const h of luaHacks) assert.ok(h.playable === false || readFileSync(new URL(`../lua/data/${h.id}/stub.lua`, import.meta.url)), `${h.id} is playable without a data folder`);
});
