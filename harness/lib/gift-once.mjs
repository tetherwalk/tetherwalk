// SPDX-License-Identifier: GPL-3.0-or-later

// The one-time gifts of a game for late-gift-pokemon and shared-gift-pokemon: the gift Poké Ball (PLACE.giftMon) and the
// NPCs' ones (PLACE.onceGifts). COOP_GIFT=key[,key] plays only those.
import { KEY } from './emu.mjs';
import { A, PLACE, K } from './addr.mjs';
import { flag, clearFlag, setFlag, setVar, givePokemon, partyMon, PLAYER_PARTY_COUNT, inOverworld } from './game.mjs';

export function gifts() {
  const ball = PLACE.giftMon && !PLACE.giftMonWhy ? [{ key: 'ball', ...PLACE.giftMon, lid: PLACE.giftMon.lid, hide: PLACE.giftMon.flag }] : [];
  const only = process.env.COOP_GIFT?.split(',');
  return [...ball, ...(PLACE.onceGifts ?? [])].filter((g) => !only || only.includes(g.key));
}

export const START_MONEY = 3000;
export const count = (e) => e.r8(PLAYER_PARTY_COUNT);
const moneyAt = async (e) => (await e.r32(A.gSaveBlock1Ptr)) + K.SB1_MONEY;
const key = async (e) => e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY);
export const money = async (e) => ((await e.r32(await moneyAt(e))) ^ (await key(e))) >>> 0;
export const setMoney = async (e, v) => e.w32(await moneyAt(e), (v ^ (await key(e))) >>> 0);
export const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
export const tail = (e) => e.logs.filter((l) => !l.startsWith('@@')).slice(-8).join(' / ');
export const got = async (e, g, slot = 1) => {
  if ((await count(e)) <= slot) return false;
  const m = await partyMon(e, slot);
  return g.egg ? m.species === g.species || m.egg === true : m.species === g.species;
};

// Invented memory setup: one Pokémon (at full friendship where the giver asks for it), money, the gift not taken yet
export async function prepare(e, g) {
  await givePokemon(e, g.friendship ? { friendship: g.friendship } : {});
  await clearFlag(e, g.done);
  for (const f of g.set ?? []) await setFlag(e, f); // e.g. the villains gone from the room
  for (const [i, v] of g.vars ?? []) await setVar(e, i, v);
  if (g.hide) await clearFlag(e, g.hide);
  await setMoney(e, START_MONEY);
}

const yesno = async (e) => {
  const YESNO = (await import('./addr.mjs')).sym('Task_HandleYesNoInput');
  const b = await e.rr(A.gTasks, 16 * 0x28);
  for (let i = 0; i < 16; i++) if ((b.readUInt32LE(i * 0x28) & ~1) === (YESNO & ~1) && b[i * 0x28 + 4]) return true;
  return false;
};

// faces the giver and presses A until the script ends: yes to taking or buying it, no to the nickname. Returns the team size
export async function take(d, e, g) {
  const had = await count(e), paid = await money(e);
  await e.keys(KEY[g.face]); await d.step(4); await e.keys(0); await d.step(16);
  let begun = false;
  for (let i = 0; i < 160; i++) {
    if (await free(e)) { if (begun) break; if (i > 6) break; } else begun = true;
    const given = (await count(e)) > had;
    await e.press((await yesno(e)) && (given || (g.price && (await money(e)) < paid)) ? KEY.B : KEY.A, 4, 4);
    await d.step(20);
  }
  await d.step(60);
  return count(e);
}

export async function pressAround(d, e) {
  for (let k = 0; k < 6; k++) await e.press(KEY.A, 4, 30);
  for (let k = 0; k < 8; k++) await e.press(KEY.B, 4, 20);
  await d.step(300);
}

export const state = async (e, g) => `team ${await count(e)}, done ${await flag(e, g.done)}, money ${await money(e)}`;
