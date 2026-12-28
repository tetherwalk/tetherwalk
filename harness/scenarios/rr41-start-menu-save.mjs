// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-start-menu-save: Radical Red's START menu shows SAVE for both players after a new game, whoever walks out of the bedroom first,
// whoever hosts and whatever difficulty was answered.
// The game hides SAVE on purpose while its new-game questions run: the bedroom's script sets a flag of CFRU's own array (0x91D) that the
// START menu reads, and the tile in front of the bedroom's stairs clears it, once (its trigger var is 0x511B). Shared as story, the tile
// done by one player was done for both, so the other one kept the flag for the whole game: no SAVE, for ever.
// The stairs are also a story crossing (the ground floor's first talk), so with the default settings the first one down takes the other
// along by script, past the tile: that player never steps on it, and only the place tells that SAVE is due.
// The menu is READ from the game (its own list of entries after START), never guessed from the flag.
// Invented memory setup, only in (4) and (5): the questions asked again (their frame var 0x5100 back to 0, as before the first one), and the
// state a save made before the fix is stuck in (the flag set, the tile done).
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-start-menu-save
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { goTo, walk, pos, posStr } from '../lib/game.mjs';
import { PLACE, REC, K, sym } from '../lib/addr.mjs';
import { state, rrFlag } from '../lib/boot.mjs';

export const title = 'Radical Red: the START menu shows SAVE for both players after a new game, whoever leaves the bedroom first';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

const NO_SAVE = 0x91D, TILE_VAR = 0x511B, ASK_VAR = 0x5100;
const varAt = (id) => PLACE.extVars + (id - 0x5000) * 2;
const NAMES = ['Pokedex', 'Pokemon', 'Bag', 'Player', 'SAVE', 'Option', 'Exit', 'Retire', 'Player2'];

// START, the entries the game lists, and B until the menu is gone
async function menu(d, e) {
  await e.press(KEY.START, 4, 30);
  const n = await e.r8(sym('sNumStartMenuActions'));
  const list = [...(await e.rr(sym('sCurrentStartMenuActions'), 9))].slice(0, Math.min(n, 9));
  await e.press(KEY.B, 4, 30);
  await d.step(10);
  return { save: list.includes(PLACE.menuSave), text: list.map((i) => NAMES[i] ?? i).join(', ') };
}
const held = async (e) => `flag ${await rrFlag(e, NO_SAVE)}, tile var ${await e.r16(varAt(TILE_VAR))}, at ${posStr(await pos(e))}`;
const free = async (e) => (await e.r8(sym('sGlobalScriptContextStatus'))) === 2 && (await e.r8(sym('sLockFieldControls'))) === 0;

// from the bedroom to the ground floor by the stairs, as in the scripted boot, and its first talk answered
async function downstairs(d, e) {
  await goTo(e, 11, 6, { maxSteps: 12 });
  await goTo(e, 11, 2, { maxSteps: 12 });
  for (let i = 0; i < 6 && (await pos(e)).map === 1; i++) await walk(e, 'LEFT', 1);
  await settle(d, e);
}
async function settle(d, e) {
  for (let i = 0, run = 0; i < 200 && run < 6; i++) {
    run = (await free(e)) ? run + 1 : 0;
    if (!run) await e.press(KEY.A, 4, 6);
    await d.step(20);
  }
}

// both in the menu: one check per player
async function bothMenus(t, d, what) {
  for (const e of [d.A, d.B]) {
    const m = await menu(d, e);
    t.check(`${what}: ${e === d.A ? 'the host' : 'the guest'}'s START menu shows SAVE`, m.save, `${m.text} (${await held(e)})`);
  }
}

// the new-game questions answered with Restricted: "without any custom options?" No, Difficulty Options, Restricted (its second entry), Yes,
// then Done in both lists. Which list is open is read from the game: the index of its last entry, left in the special var 0x8006
// (3 the first list, 4 the difficulty one), the sixth halfword before the result var. A guest's answer does not stay: the host's mode is
// written over it within 8 frames, too soon to read the flag here, and the mod's log line says that it did
async function answerRestricted(d, e) {
  const list = () => e.r16(sym('gSpecialVar_Result') - 12);
  let seen = false, down = false;
  const from = e.logs.length;
  await e.w16(sym('gSpecialVar_Result') - 12, 0);
  for (let i = 0; i < 400 && !(await free(e)); i++) {
    seen ||= (await rrFlag(e, K.RR_FLAG_RESTRICTED)) === 1 || e.hasLog(/the host's difficulty mode in force here/, from);
    const at = await list();
    if (seen) await e.press(KEY.UP, 4, 8); // the list wraps round to Done
    else if (at === 0) { await e.press(KEY.B, 4, 26); continue; } // the first message and "No"
    else if (at === 4 && !down) { await d.step(20); await e.press(KEY.DOWN, 4, 8); down = true; }
    await e.press(KEY.A, 4, 26);
  }
  await d.step(30);
  return seen;
}

export default async function (t) {
  // (1) alone: hidden in the bedroom (the game's own doing), there once the player has taken the stairs
  {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      const up = await menu(d, d.A);
      await downstairs(d, d.A);
      const down = await menu(d, d.A);
      t.check('(1) alone, Radical Red hides SAVE in the bedroom and shows it after the stairs', !up.save && down.save, `bedroom: ${up.text}; downstairs: ${down.text} (${await held(d.A)})`);
    } finally { await d.close(); }
  }
  // (2) together from the bedroom: one goes down and the other is taken along, with no step of their own on the tile
  for (const first of ['A', 'B']) {
    const d = await Duo.start({ stateA: state('intro'), stateB: state('intro') });
    try {
      await d.connect();
      await d.step(120);
      const [one, two] = first === 'A' ? [d.A, d.B] : [d.B, d.A];
      const who = `(2) in a room from the bedroom, the ${first === 'A' ? 'host' : 'guest'} goes down first`;
      await downstairs(d, one);
      for (let i = 0; i < 60 && (await pos(two)).map === 1; i++) await d.step(20); // no key of theirs is pressed
      const down = await pos(two), step = await two.r16(varAt(TILE_VAR));
      t.check(`${who}: the other one is taken along, past the tile`, down.map === 0 && step === 0, await held(two));
      if (down.map === 1) await downstairs(d, two); // not taken: the menus below are then those of a walk
      else await settle(d, two);
      await settle(d, one);
      await d.step(120);
      await bothMenus(t, d, who);
    } finally { await d.close(); }
  }
  // (3) one is already out of the house when the other joins from the bedroom
  for (const out of ['A', 'B']) {
    const d = await Duo.start({ stateA: state(out === 'A' ? 'littleroot' : 'intro'), stateB: state(out === 'B' ? 'littleroot' : 'intro') });
    try {
      await d.connect();
      await d.step(180);
      await downstairs(d, out === 'A' ? d.B : d.A);
      await d.step(120);
      await bothMenus(t, d, `(3) the ${out === 'A' ? 'host' : 'guest'} was already outside at the join`);
    } finally { await d.close(); }
  }
  // (4) one is already out of the house while the other still answers the questions, with Restricted
  for (const out of ['A', 'B']) {
    const d = await Duo.start({ stateA: state(out === 'A' ? 'littleroot' : 'intro'), stateB: state(out === 'B' ? 'littleroot' : 'intro') });
    try {
      const asked = out === 'A' ? d.B : d.A;
      // asked before the room is made: with the partner far, a story script does not start any more
      await asked.w16(varAt(TILE_VAR), 0);
      await d.step(2);
      await asked.w16(varAt(ASK_VAR), 0);
      await d.step(60);
      const running = !(await free(asked));
      await d.connect();
      await d.step(180);
      const still = !(await free(asked)), was = await held(asked);
      const res = await answerRestricted(d, asked);
      t.check(`(4) the ${out === 'A' ? 'guest' : 'host'} is still at the questions when the room is made, and answers Restricted`, running && still && res, `started ${running}, open in the room ${still} (${was}); Restricted ${res}`);
      await downstairs(d, asked);
      await d.step(120);
      await bothMenus(t, d, `(4) the ${out === 'A' ? 'host' : 'guest'} was outside while the other answered the questions`);
    } finally { await d.close(); }
  }
  // (5) a game already stuck without SAVE gets it back
  {
    const d = await Duo.start({ stateA: state('littleroot'), stateB: state('littleroot') });
    try {
      for (const e of [d.A, d.B]) {
        const at = PLACE.extFlags + ((NO_SAVE - 0x900) >> 3);
        await e.w8(at, (await e.r8(at)) | (1 << (NO_SAVE & 7)));
        await e.w16(varAt(TILE_VAR), 1);
      }
      await d.A.lua('coop.client:install(); return "ok"'); // as the app does for "Play alone" (lib/coop/checkpoint.lua cp_solo)
      await d.step(120);
      const alone = await menu(d, d.A);
      t.check('(5) a game stuck without SAVE has it back, alone', alone.save, `${alone.text} (${await held(d.A)})`);
      await d.connect();
      await d.step(120);
      await bothMenus(t, d, '(5) games stuck without SAVE, in a room');
    } finally { await d.close(); }
  }
}
