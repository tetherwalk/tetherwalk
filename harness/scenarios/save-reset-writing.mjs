// SPDX-License-Identifier: GPL-3.0-or-later

import { readFileSync } from 'node:fs';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { inOverworld, givePokemon, giveItem } from '../lib/game.mjs';
import { lua, joint, free, saveFromMenu } from './joint-save.mjs';
import { snap } from './final-duel-link-battle.mjs';
import { trioRoom, playOn } from './trio-save-cut-reset.mjs';

export const title = 'a reset while the joint save is being written: back to one save, once, together, nothing lost';
export const unlocked = true;

const SECTOR = 4096, SECTORS = 32;
const AT = { b: 'before the write', 1: 'during the write', d: 'as the write ends', p: 'half a second after the write' };
const ITEM_POTION = 13;
const COMBO = KEY.A | KEY.B | KEY.START | KEY.SELECT;
const changed = (a, b) => { let n = 0; for (let i = 0; i < SECTORS; i++) if (!a.subarray(i * SECTOR, (i + 1) * SECTOR).equals(b.subarray(i * SECTOR, (i + 1) * SECTOR))) n++; return n; };
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };

let got = 0;

export async function round(t, d, who, when) {
  const e = d[who], label = `${who} resets ${AT[when]}`;
  await d.until(async () => (await synced(d.all)) && (await Promise.all(d.all.map(free))).every(Boolean), { max: 1800 });
  // one thing got since the last joint save: afterwards all have it (the save counts) or none has (it does not)
  const n0 = await joint(d.A), old = await Promise.all(d.all.map(snap));
  got += 1;
  for (const x of d.all) await giveItem(x, ITEM_POTION, got);
  const fresh = await Promise.all(d.all.map(snap)), disk = readFileSync(e.sav), from = d.all.map((x) => x.logs.length);
  const plain = d.step.bind(d);
  let hit = -1, seen = -1, f = 0;
  d.step = async (n) => {
    for (let i = 0; i < n; i++) {
      await plain(1);
      f += 1;
      if (hit < 0) {
        const k = changed(disk, readFileSync(e.sav));
        if (k >= 14 && seen < 0) seen = f;
        if (when === 'b' ? (await lua(e, '(coop.client.native_save or (coop.client.trade.s and coop.client.trade.s.kind == "save")) and 1 or 0')) === '1' : when === '1' ? k >= 1 : seen >= 0 && f >= seen + (when === 'p' ? 30 : 0)) hit = k;
      }
      if (hit >= 0) await e.keys(COMBO); // held over whatever the menu's own driver presses
    }
  };
  await saveFromMenu(d, d.A, { max: 200 });
  for (let i = 0; i < 30 && hit < 0; i++) await d.step(10);
  const down = await d.until(async () => !(await inOverworld(e)), { max: 600 });
  d.step = plain;
  for (const x of d.all) await x.keys(0);
  t.check(`${label}: the game resets (precondition)`, hit >= 0 && down >= 0, `${hit} sectors of 14 written; title after ${down} frames`);
  const { ok, times } = await playOn(d, e, async () => true);
  const now = await Promise.all(d.all.map(joint)), after = await Promise.all(d.all.map(snap));
  t.check(`${label}: each game goes back at most twice, and all are together and free on one joint save`, ok && times.every((k) => k <= 2) && now.every((k) => k === now[0]) && now[0] >= n0,
    `returns ${times.join('/')}; joint ${n0} -> ${now}; together ${await synced(d.all)}; free ${await Promise.all(d.all.map(free))}`);
  const before = now[0] > n0 ? fresh : old;
  if (now[0] === n0) got -= 1;
  t.check(`${label}: every party, purse and bag is that of the joint save they are on (${now[0] > n0 ? 'the new one' : 'the one before'})`, after.every((s, i) => ['party', 'n', 'money', 'bag'].every((q) => s[q] === before[i][q])),
    after.map((s, i) => ['party', 'n', 'money', 'bag'].filter((q) => s[q] !== before[i][q]).join('+') || 'same').join(' / '));
  const next = await saveFromMenu(d, d.A), nums = await Promise.all(d.all.map(joint));
  t.check(`${label}: the next save is joint`, next.frames >= 0 && nums[0] > now[0] && nums.every((k) => k === nums[0]), `${next.frames} frames; joint ${nums}`);
  if (!ok) t.note(d.all.map((x, i) => `${x.name}: ${x.logs.slice(from[i]).filter((l) => !/^(@@|__EVAL)/.test(l)).slice(-12).join(' | ')}`).join('\n').slice(0, 1800));
  return ok;
}

export default async function (t, states) {
  const trio = !!process.env.COOP_SRW_TRIO;
  const rounds = (process.env.COOP_SRW ?? (trio ? 'Ab,A1,Cb,C1' : 'Ab,A1,Ad,Ap,Bb,B1,Bd,Bp')).split(',');
  const d = trio ? await trioRoom(states) : await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    if (!trio) { await d.connect(); d.all ??= [d.A, d.B]; }
    for (const e of d.all) await givePokemon(e);
    const first = await saveFromMenu(d, d.A);
    t.check('a joint save first', first.frames >= 0, `${first.frames} frames`);
    for (const r of rounds) if (!(await round(t, d, r[0], r[1]))) break;
  } finally { await d.close(); }
}
