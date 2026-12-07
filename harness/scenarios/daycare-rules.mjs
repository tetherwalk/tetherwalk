// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { pos, PLAYER_PARTY, PLAYER_PARTY_COUNT, A, givePokemon } from '../lib/game.mjs';
import { REC, SPECIES, K } from '../lib/addr.mjs';
import { varAddr } from '../lib/story-case.mjs';
import { readFileSync } from 'node:fs';

export const unlocked = true;
export const title = 'egg_rate and egg_hatch: the Day Care egg chance and the party egg cycles follow the rules (egg_rate on Radical Red; egg_hatch on Emerald and FireRed)';

// SaveBlock1 daycare: the caller of TryProduceOrHatchEgg adds 0xBE << 6 to SaveBlock1 on FireRed and on both hacks (read off the images);
// inside: two 0x8C-byte slots ({ BoxPokemon 0x50, mail, steps u32 at +0x88 }), then the offspring marker (a halfword the game tests as a whole) at 0x118 and the step counter
// byte at 0x11A. Emerald (pret's pokeemerald `struct DayCare`, read back off the image: TryProduceOrHatchEgg tests the u32 at +0x118 and
// counts the byte at +0x11C) keeps it at SaveBlock1 + 0x3030 with a word offspring marker. The first check of every section reads the
// counters back, so a wrong offset fails there and not later.
const EMERALD = /^BPE/.test(REC.gameCode);
const DAYCARE = EMERALD ? 0x3030 : 0xBE << 6, SLOT = 0x8C, STEPS = 0x88, OFFSPRING = 0x118, COUNTER = EMERALD ? 0x11C : 0x11A;
// Where each hack records "the Day Care made an egg": both replaced the game's TriggerPendingDaycareEgg (the offspring halfword at +0x118 stays 0).
// Radical Red sets a flag, a CFRU game counts up a var (read off the images, the hook's call to FlagSet / VarSet). Ids, not addresses.
const EGG_MADE = { rr41: { flag: 0x266 } }[REC.id];
const LACKS = (() => {
  const row = readFileSync(new URL('../../lua/data/roms.lua', import.meta.url), 'utf8').split('\n').find((l) => l.includes(`id = "${REC.id}"`)) ?? '';
  const m = /lacks = \{([^}]*)\}/.exec(row);
  return m ? [...m[1].matchAll(/"(\w+)"/g)].map((x) => x[1]) : [];
})();

// an 80-byte BoxPokemon: Treecko with the substructures in the clear (personality multiple of 24, trainer id = personality)
function boxMon(pers, { egg = false, cycles = 20 } = {}) {
  const mon = Buffer.alloc(80);
  mon.writeUInt32LE(pers >>> 0, 0); mon.writeUInt32LE(pers >>> 0, 4);
  mon.fill(0xff, 8, 18); mon[18] = 2; mon[19] = 2; mon.fill(0xff, 20, 27);
  const sec = Buffer.alloc(48);
  sec.writeUInt16LE(SPECIES.TREECKO, 0); sec.writeUInt32LE(135, 4); sec[9] = cycles;
  if (egg) sec.writeUInt32LE((1 << 30) >>> 0, 36 + 4);
  let sum = 0;
  for (let i = 0; i < 48; i += 2) sum = (sum + sec.readUInt16LE(i)) & 0xffff;
  mon.writeUInt16LE(sum, 28); sec.copy(mon, 32);
  return mon;
}
async function writeBytes(e, addr, buf) { for (let i = 0; i < buf.length; i += 4) await e.w32(addr + i, buf.readUInt32LE(i)); }

// one tile at a time on free ground; returns whether the player really moved
function stepper(d, e) {
  let dir = 'RIGHT', blocked = 0;
  const back = { RIGHT: 'LEFT', LEFT: 'RIGHT', UP: 'DOWN', DOWN: 'UP' };
  return async () => {
    for (let tries = 0; tries < 8; tries++) {
      const p = await pos(e);
      const q = await d.walk(e, dir, 1);
      if (Math.abs(q.x - p.x) + Math.abs(q.y - p.y) > 0) { dir = back[dir]; return true; }
      blocked++; dir = blocked % 2 ? back[dir] : (dir === 'RIGHT' || dir === 'LEFT' ? 'DOWN' : 'RIGHT');
    }
    return false;
  };
}

async function eggRate(t, d) {
  const e = d.A, sb1 = await e.r32(A.gSaveBlock1Ptr), dc = sb1 + DAYCARE;
  if (!EGG_MADE) { t.note(`(1) ${REC.id}: no egg marker known for this game`); return; }
  const flagAt = EGG_MADE.flag === undefined ? 0 : sb1 + K.SB1_FLAGS + (EGG_MADE.flag >> 3);
  const reset = async () => {
    if (EGG_MADE.flag !== undefined) await e.w8(flagAt, (await e.r8(flagAt)) & ~(1 << (EGG_MADE.flag & 7)));
    else await e.w16(varAddr(sb1, EGG_MADE.var), 0);
  };
  const made = async () => (EGG_MADE.flag !== undefined ? (((await e.r8(flagAt)) >> (EGG_MADE.flag & 7)) & 1) !== 0 : (await e.r16(varAddr(sb1, EGG_MADE.var))) !== 0);
  await writeBytes(e, dc, boxMon(0xF0)); // male whatever the gender ratio (low byte 240), trainer 240
  await writeBytes(e, dc + SLOT, boxMon(0)); // female, trainer 0
  const step = stepper(d, e);
  const N = 120;
  const res = {};
  for (const pct of [100, 150]) {
    await e.lua(`coop.client:set_rule("egg_rate", ${pct})`);
    await d.step(60);
    let eggs = 0, tries = 0;
    for (let i = 0; i < N; i++) {
      await e.w32(dc + SLOT + STEPS, 254); // the game adds 1 first: the byte is 255 when it looks
      await e.w16(dc + OFFSPRING, 0);
      await reset();
      if (!(await step())) break;
      await d.step(24);
      tries++;
      if (await made()) eggs++;
    }
    res[pct] = { tries, eggs };
  }
  t.check(`(1) ${REC.id} egg_rate 100 %: the roll is the game's own: eggs come, and some rolls fail`,
    res[100].tries >= N - 5 && res[100].eggs >= res[100].tries * 0.4 && res[100].eggs < res[100].tries, JSON.stringify(res[100]));
  t.check(`(1) ${REC.id} egg_rate 150 %: every roll makes an egg`, res[150].tries >= N - 5 && res[150].eggs === res[150].tries, JSON.stringify(res[150]));
}

async function eggHatch(t, d) {
  const e = d.A, dc = (await e.r32(A.gSaveBlock1Ptr)) + DAYCARE;
  const step = stepper(d, e);
  const cyclesAt = PLAYER_PARTY + 100 + 32 + 9;
  const res = {};
  for (const pct of [100, 200]) {
    await e.lua(`coop.client:set_rule("egg_hatch", ${pct})`);
    await d.step(60);
    // the party egg: slot 1 (the first Pokémon stays; an empty slot 0 gets one, see the header), 60 cycles
    if ((await e.r8(PLAYER_PARTY_COUNT)) === 0) await givePokemon(e);
    await writeBytes(e, PLAYER_PARTY + 100, Buffer.concat([boxMon(0, { egg: true, cycles: 60 }), Buffer.alloc(20)]));
    await e.w8(PLAYER_PARTY + 100 + 84, 5); await e.w16(PLAYER_PARTY + 100 + 86, 20); await e.w16(PLAYER_PARTY + 100 + 88, 20);
    await e.w8(PLAYER_PARTY_COUNT, 2);
    await e.w8(dc + COUNTER, 0);
    await d.step(10);
    const c0 = await e.r8(cyclesAt);
    let taken = 0;
    const mid = {}, end = {};
    for (let i = 0; i < 135; i++) if (await step()) taken++;
    mid.taken = taken; mid.drop = c0 - (await e.r8(cyclesAt));
    for (let i = 0; i < 135; i++) if (await step()) taken++;
    end.taken = taken; end.drop = c0 - (await e.r8(cyclesAt));
    res[pct] = { c0, mid, end, counter: await e.r8(dc + COUNTER) };
  }
  if (LACKS.includes('egg_hatch')) {
    t.note(`(2) ${REC.id} lacks egg_hatch (data/roms.lua): the option is not offered. The same walk without the rule effect: ${JSON.stringify(res)} (an inert rule is why it stays hidden)`);
    return;
  }
  const sane = (r) => r.c0 === 60 && r.end.taken >= 255 && r.end.taken < 380 && r.mid.taken >= 127 && r.mid.taken < 250;
  t.check(`(2) ${REC.id} egg_hatch 100 %: one cycle off by the 255th step, none yet by the 127th (the game's own pace)`,
    sane(res[100]) && res[100].mid.drop === (res[100].mid.taken >= 255 ? 1 : 0) && res[100].end.drop === 1, JSON.stringify(res[100]));
  if (EMERALD) {
    t.check(`(2) ${REC.id} egg_hatch 200 %: the same walk takes two cycles off at the 255th step and none by the 127th (twice the cycles per tick)`,
      sane(res[200]) && res[200].mid.drop === (res[200].mid.taken >= 255 ? 2 : 0) && res[200].end.drop === 2, JSON.stringify(res[200]));
  } else {
    t.check(`(2) ${REC.id} egg_hatch 200 %: the same walk takes one cycle off at the 127th step and two by the 255th`,
      sane(res[200]) && res[200].mid.drop === 1 && res[200].end.drop === 2, JSON.stringify(res[200]));
  }
}

export default async function (t, states) {
  t.note('invented setup: the Day Care Pokémon, their step counters and the party egg are written to memory');
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(60);
    await eggRate(t, d);
    await eggHatch(t, d);
  } finally { await d.close(); }
}
