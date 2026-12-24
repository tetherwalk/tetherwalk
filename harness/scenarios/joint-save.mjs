// SPDX-License-Identifier: GPL-3.0-or-later

// joint-save: the joint save. (1) A saves from the start menu: B's game freezes in our script ("Your partner is
// saving...") and both games save at once, as joint save 1; (2) the same from B's start menu: joint save 2; (3) a trade
// between them ends with a forced joint save in both games (3), so nothing traded is left out of a save.
// Invented memory setup (it does not exist in the game): as in pair-trade.
import { msgRe } from '../lib/msg.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, varGet } from '../lib/game.mjs';
import { tradeDuo, SHINY, ZIG, FILLER, readMon, sameMon, hexOf, talk, drive, last, settled, step, UI } from './pair-trade.mjs';
import { sym, PLACE, K, REC } from '../lib/addr.mjs';
import { msgAny } from '../lib/msg.mjs';

export const title = 'joint save: from either start menu both games save at once; a trade ends with a forced joint save';
export const unlocked = true;

export const SAVE_VAR = K.VAR_COOP_SAVE - 0x4000; // VAR_COOP_SAVE (0x40DB on Emerald, per ROM: modVars): the joint save number, saved with the game
// pret (reference only): the start menu's actions (the SAVE action's id is per game, PLACE.menuSave), how many there are and the cursor
//
const symOr = (n) => { try { return sym(n); } catch { return null; } };
export const START_ACTIONS = symOr('sCurrentStartMenuActions'), START_COUNT = symOr('sNumStartMenuActions'), START_CURSOR = symOr('sStartMenuCursorPos'), MENU_ACTION_SAVE = PLACE.menuSave;

export const tap = async (d, e, key, hold = 4, after = 16) => { await e.keys(key); await d.step(hold); await e.keys(0); await d.step(after); };
export const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sLockFieldControls)) === 0;
export const lua = (e, x) => e.lua(`return tostring(${x})`);
export const joint = (e) => varGet(e, SAVE_VAR);
export const synced = async (d) => (await lua(d.A, 'coop.client:_synced()')) === 'true' && (await lua(d.B, 'coop.client:_synced()')) === 'true';

// `e` saves from its start menu (START, SAVE, yes and, with a save on the flash, overwrite yes). Its partner's game, frozen
// in our script, gets A on its texts, until both are free again. Returns { asked: whether our coordinator took the save
// (the SAVING message), frames: the frames used or -1 }.
export async function saveFromMenu(d, e, { max = 3000 } = {}) {
  const others = d.all.filter((x) => x !== e); // one in a pair, two in a trio room
  const from = e.logs.length;
  // START only counts on a frame the field reads keys: after a battle the return to the world (its fade-in) keeps the controls
  // locked for a while after callback2 is already CB2_Overworld, and a START pressed then is lost
  if ((await d.until(() => free(e), { max: 600 })) < 0) return { asked: false, frames: -1 };
  await tap(d, e, KEY.START, 4, 30);
  if (START_CURSOR) {
    const n = await e.r8(START_COUNT);
    const want = [...(await e.rr(START_ACTIONS, 9))].slice(0, n).indexOf(MENU_ACTION_SAVE);
    if (want < 0) return { asked: false, frames: -1 };
    for (let i = 0; i < 9 && (await e.r8(START_CURSOR)) !== want; i++) await tap(d, e, KEY.DOWN, 4, 10);
    await tap(d, e, KEY.A, 4, 60);
  } else { await d.step(40); await tap(d, e, KEY.START, 8, 60); }
  // the questions get A until our coordinator takes over (or it has already finished: the log says so)
  const started = async () => (await lua(e, 'coop.client.box:u8("SV_STATE") ~= 0 or coop.client.native_save ~= nil')) === 'true' ||
    e.hasLog(msgAny(['note.save_partner_cant'], ['joint save']), from);
  let asked = false;
  for (let i = 0; i < 8 && !(asked = await started()); i++) await tap(d, e, KEY.A, 4, 50);
  const said = new Map();
  for (let f = 0; f <= max; f += 10) {
    let st = null, pressed = false;
    for (const other of others) {
      const s = await step(other);
      st ??= s;
      if (s && s.ui === UI.SAY && f - (said.get(other) ?? -100) >= 20) { said.set(other, f); await tap(d, other, KEY.A); pressed = true; }
    }
    if (pressed) continue;
    if (!st && (await lua(e, 'coop.client.native_save == nil and coop.client.box:u8("SV_STATE") == 0')) === 'true' &&
      (await Promise.all(d.all.map(free))).every(Boolean)) return { asked: asked || e.hasLog(/^joint save/, from), frames: f };
    await d.step(10);
  }
  return { asked, frames: -1 };
}

export default async function (t, states) {
  const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)]);
  try {
    t.note("invented setup: both side by side in the Cutter's house, two Pokémon each built by the bench, B with their own trainer");
    const ok = await d.until(() => synced(d), { max: 600 });
    t.check('both games together and at the same point (hello exchanged), no joint save yet', ok >= 0 && (await joint(d.A)) === 0 && (await joint(d.B)) === 0,
      `${ok} frames; joint save A ${await joint(d.A)}, B ${await joint(d.B)}`);

    for (const [k, e, n] of [[1, d.A, 1], [2, d.B, 2]]) {
      const other = e === d.A ? d.B : d.A;
      const fromE = e.logs.length, fromO = other.logs.length;
      const r = await saveFromMenu(d, e);
      const both = e.hasLog(new RegExp(`^joint save ${n}$`), fromE) && other.hasLog(new RegExp(`^joint save ${n}$`), fromO);
      const room = d.srv.rooms.get(await lua(d.A, 'coop.client.room'));
      t.check(`(${k}) ${e.name} saves from the start menu: ${other.name}'s game says their partner is saving and both save as joint save ${n}`,
        r.asked && r.frames >= 0 && both && (await joint(d.A)) === n && (await joint(d.B)) === n && (await last(other)).startsWith('S save saved'),
        `${r.frames} frames, coordinator ${r.asked}; joint save A ${await joint(d.A)}, B ${await joint(d.B)}; ${other.name} ${await last(other)}; logs ${both}`);
      const stalled = [[e, fromE], [other, fromO]].filter(([g, at]) => g.logs.slice(at).some((l) => msgRe('note.patch_stalled').test(l))).map(([g]) => g.name);
      const told = `told: ${stalled.join(', ') || 'nobody'}`;
      // Known limit of 0.1.0-alpha.2 (CHANGELOG): rr41 writes its save for longer than common.lua's HEARTBEAT_TIMEOUT
      if (REC.id === 'rr41') t.note(`(${k}) known limit: this game's save outlasts the "stopped responding" wait; ${told}`);
      else t.check(`(${k}) nobody is told that co-op stopped responding while the game writes its save`, stalled.length === 0, told);
      t.check(`(${k}) the server keeps joint save ${n} for both seats`, !!room && room.saved.every((x) => x === n), JSON.stringify(room?.saved));
    }

    // (3) a trade: A's Pikachu for B's Zigzagoon, then the forced joint save
    // The other game's partner bubble ("bz") is still the one from the save's last frames while its "free" message is in flight
    // (80 ms +-30 and 400 ms stalls: up to ~30 frames); a press of A on a ghost still shown busy is answered "busy" (right, the
    // player sees the question mark). Like a player, wait for both bubbles to clear before talking; 600 frames is far above that.
    const bubbles = (e) => e.lua('local n = 0; for _ in pairs(coop.client.bz_peer or {}) do n = n + 1 end; return tostring(n)');
    const clear = await d.until(async () => (await bubbles(d.A)) === '0' && (await bubbles(d.B)) === '0', { max: 600 });
    t.note(`partner bubbles clear after ${clear} frames`);
    const sent = [await readMon(d.A, 0), await readMon(d.B, 0)];
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    const started = await talk(d);
    const used = started ? await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]])) : -1;
    const open = await settled(d);
    const got = [await readMon(d.A, 0), await readMon(d.B, 0)];
    t.check('(3) the trade is exact: each has the other\'s Pokémon byte for byte, journals closed',
      used >= 0 && sameMon(got[0], sent[1]) && sameMon(got[1], sent[0]) && open[0] === 0 && open[1] === 0,
      `${used} frames; A ${hexOf(got[0])}; B ${hexOf(got[1])}; journals ${open}; A ${await last(d.A)}, B ${await last(d.B)}`);
    t.check('(3) and it ends with a forced joint save in both games (3)',
      d.A.hasLog(/^joint save 3$/, fromA) && d.B.hasLog(/^joint save 3$/, fromB) && (await joint(d.A)) === 3 && (await joint(d.B)) === 3 &&
      (await lua(d.A, 'coop.client.trade.last.saved')) === 'true' && (await lua(d.B, 'coop.client.trade.last.saved')) === 'true',
      `joint save A ${await joint(d.A)}, B ${await joint(d.B)}; A ${await last(d.A)}, B ${await last(d.B)}`);
  } finally { await d.close(); }
}
