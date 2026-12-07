// SPDX-License-Identifier: GPL-3.0-or-later

// the reserve's command card and the room card's two controls. check_reserve_command_card.gd in five modes; no ROM.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const HERE = resolve(dirname(fileURLToPath(import.meta.url)));
const PROJECT = join(HERE, 'project');
const GODOT = findGodot();
const skip = existsSync(GODOT) ? false : 'no Godot';
const tmp = mkdtempSync(join(tmpdir(), 'tg8c-'));

function run(mode, min) {
  const data = join(tmp, mode);
  mkdirSync(data, { recursive: true });
  const env = { ...process.env, XDG_DATA_HOME: data, APPDATA: data, COOP_PORTAL_CFG: join(data, 'portal.cfg'), COOP_PORTAL_LANG: 'en' };
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_reserve_command_card.gd', '--', mode], { encoding: 'utf8', timeout: 100000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('RESERVE '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > min, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('RESERVE done failed=0')), lines.slice(-3).join('\n'));
}

test('RESERVE command state (reserve_cmd.gd): three kinds of choice, the exact bk of each (move, switch, mon and {a="item",i,p}), Run, the item list and the item answer, the waiting lines', { skip, timeout: 120000 }, () => run('state', 30));
test('RESERVE recorded bc / bk / bw / bi (a real P381 battle) replayed through reserve_cmd.gd: each card gives the very bk the reserve sent', { skip, timeout: 120000 }, () => run('recorded', 200));
test('RESERVE command card: buttons, target stage, touch, pad, info buttons, reopening', { skip, timeout: 120000 }, () => run('card', 25));
test('RESERVE room card: "Go on without X" reaches coop.reserve_go_on, split play sets the free_mode rule', { skip, timeout: 120000 }, () => run('room', 5));
test('RESERVE the card and the lines in es, fr, de and it have no gap', { skip, timeout: 120000 }, () => run('lang', 10));

const RECORDED = join(HERE, 'fixtures', 'reserve_command_card_recorded.jsonl');
const rec = () => readFileSync(RECORDED, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
const int = Number.isInteger;
const mon = (x) => int(x.slot) && int(x.species) && typeof x.name === 'string' && int(x.hp) && int(x.max) && int(x.lvl) && typeof x.field === 'boolean'
  && Array.isArray(x.moves) && x.moves.every((m) => int(m.id) && int(m.pp));
const foe = (x) => int(x.b) && int(x.species) && typeof x.name === 'string' && int(x.hp) && int(x.max);

test('RESERVE the recording: every message is a shape the portal handles, and the cases P381 plays are all in it', () => {
  const rows = rec();
  assert.ok(rows.length > 100 && rows.every((r) => ['bc', 'bk', 'bw', 'bi'].includes(r.t)));
  assert.ok(rows.every((r) => int(r.from) && r.from >= 0 && r.from <= 2));
  for (const r of rows) {
    if (r.t === 'bc') {
      // the keys Lua sends (coop_reserve.lua): addressed to the reserve (seat 2), `items` a boolean on the wire (the portal's can_items)
      assert.equal(r.to, 2);
      assert.ok(['action', 'move', 'mon'].includes(r.kind), r.kind);
      assert.ok(int(r.s) && int(r.q) && r.q > 0 && [0, 2].includes(r.b), JSON.stringify(r).slice(0, 200));
      assert.ok(r.mons.length === 2 && r.mons.every(mon) && r.foes.length === 2 && r.foes.every(foe) && foe(r.ally));
      assert.equal(typeof r.items, 'boolean', 'the wire name is `items` (a boolean); `can_items` is Lua\'s name in the portal event');
      assert.ok(!('can_items' in r));
      assert.ok(r.cant === undefined || typeof r.cant === 'boolean');
      assert.ok(r.bad === undefined || r.bad === true);
    } else if (r.t === 'bk') {
      assert.ok(int(r.s) && int(r.q) && r.from === 2 && int(r.to) && r.to !== 2);
      const c = r.c;
      const keys = Object.keys(c).sort().join();
      const okc = (c.a === 'move' && keys === 'a,m,tg' && int(c.m) && int(c.tg)) // action: a move
        || (c.a === 'switch' && keys === 'a,p' && int(c.p)) // action: a switch
        || (c.a === 'item' && keys === 'a,i,p' && int(c.i) && int(c.p)) // action: an item on its own Pokemon
        || (c.a === undefined && keys === 'm,tg' && int(c.m) && int(c.tg)) // kind move
        || (c.a === undefined && keys === 'p' && int(c.p)); // kind mon
      assert.ok(okc, JSON.stringify(r));
    } else if (r.t === 'bw') {
      assert.ok(r.who === '' || [0, 1, 2].includes(r.who));
      assert.ok(r.who === '' ? r.why === '' : ['choosing', 'away'].includes(r.why), JSON.stringify(r)); // who empty = the choice is in
    } else {
      assert.ok(int(r.s) && r.to === 2 && int(r.i) && typeof r.ok === 'boolean');
    }
  }
  // volatile fields are normalised: the pair sessions count from 0 in order of appearance
  const ss = [...new Set(rows.filter((r) => r.s !== undefined).map((r) => r.s))];
  assert.deepEqual(ss, ss.map((_, i) => i));
  const bk = rows.filter((r) => r.t === 'bk').map((r) => r.c);
  assert.ok(bk.some((c) => c.a === 'move') && bk.some((c) => c.a === 'switch') && bk.some((c) => c.a === 'item') && bk.some((c) => c.p !== undefined && c.a === undefined));
  assert.ok(rows.some((r) => r.t === 'bi' && r.ok === true) && rows.some((r) => r.t === 'bi' && r.ok === false));
  assert.ok(rows.some((r) => r.t === 'bc' && r.bad === true), 'a refused answer comes again with bad');
  assert.ok(rows.some((r) => r.t === 'bc' && r.kind === 'action') && rows.some((r) => r.t === 'bc' && r.kind === 'mon'));
  assert.ok(rows.some((r) => r.t === 'bw' && r.why === 'choosing') && rows.some((r) => r.t === 'bw' && r.who === ''));
  const away = rows.findIndex((r) => r.t === 'bw' && r.why === 'away');
  assert.ok(away > 0, 'a drop while a choice waits');
  const pending = rows.slice(0, away).filter((r) => r.t === 'bc' && r.s === rows[away].s).pop();
  const again = rows.slice(away + 1).find((r) => r.t === 'bc' && r.s === pending.s && r.q === pending.q);
  assert.ok(again, 'the rejoin sends the pending bc again');
  assert.deepEqual(again, pending, 'the same request, byte for byte');
});
