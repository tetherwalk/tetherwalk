// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-quest-log-recap-trainer: a trainer beaten before the save is still beaten when the Quest Log recap ends. The recap replays a scene
// recorded beside him, before he was beaten, and then the game loads the real save. With the way closed (the partner not
// beside) our field hook marks unbeaten trainers for one frame and takes the marks off: taken off after that load, they were the
// player's own flags. The flag is read in the frame the recap ends, before the partner's story can give it back.
// Invented memory setup: two Pokemon per player, the credits seen and the trainer's flag.
import { KEY } from '../lib/emu.mjs';
import { A as SYM, cb2, flag, setFlag, givePokemon, inOverworld, partyMon } from '../lib/game.mjs';
import { K, PLACE, titleCb2 } from '../lib/addr.mjs';
import { START_ACTIONS, START_COUNT, START_CURSOR, synced, tap, saveFromMenu, joint } from './joint-save.mjs';
import { FLAG_SYS_GAME_CLEAR, STRONG } from './final-duel-link-battle.mjs';
import { bothAt } from './shared-hm-tm-key-items.mjs';

const MENU_ACTION_POKEMON = 1; // src/start_menu.c, the same in every game

export const title = 'a trainer beaten before the save stays beaten when the Quest Log recap ends';
export const unlocked = true;
export const skip = () => (SYM.gQuestLogState ? undefined : 'this game has no Quest Log');

export default async function (t, states) {
  const T = PLACE.trainer;
  const [x, y] = T.arrive; // the last tile of his sight; A stands beyond it, with him on the screen, and B too far to hold the way open
  const d = await bothAt(states, T.group, T.map, [x + 1, y], [x + 10, y]);
  try {
    for (const e of [d.A, d.B]) for (const slot of [0, 1]) await givePokemon(e, { ...STRONG, species: PLACE.duel.strongA[slot], slot });
    for (const e of [d.A, d.B]) for (const f of [K.FLAG_SYS_POKEMON_GET, FLAG_SYS_GAME_CLEAR]) await setFlag(e, f); // the Quest Log keeps a changed party order only after the credits
    await d.until(() => synced(d), { max: 600 });
    await d.step(120);
    await saveFromMenu(d, d.A); // ends the scene the start of the game left open: the next event begins one here
    const lead = async () => (await partyMon(d.A, 0)).species;
    const first = await lead();
    await tap(d, d.A, KEY.START, 4, 30);
    const at = [...(await d.A.rr(START_ACTIONS, 9))].slice(0, await d.A.r8(START_COUNT)).indexOf(MENU_ACTION_POKEMON);
    for (let i = 0; i < 9 && (await d.A.r8(START_CURSOR)) !== at; i++) await tap(d, d.A, KEY.DOWN, 4, 10);
    for (const [key, wait] of [[KEY.A, 150], [KEY.A, 40], [KEY.DOWN, 20], [KEY.A, 40], [KEY.DOWN, 20], [KEY.A, 120], [KEY.B, 150], [KEY.B, 40]]) await tap(d, d.A, key, 4, wait);
    t.check('(0) a scene is recorded beside the trainer, not beaten yet: the party changes its order', at >= 0 && (await lead()) !== first && (await inOverworld(d.A)) && (await flag(d.A, T.flag)) === 0, `POKEMON at ${at}`);

    await setFlag(d.A, T.flag);
    await d.until(async () => (await flag(d.B, T.flag)) === 1, { max: 300 });
    const saved = await saveFromMenu(d, d.A);
    t.check('(1) joint save with the trainer beaten in both games', saved.frames >= 0 && (await joint(d.A)) === (await joint(d.B)) && (await flag(d.A, T.flag)) === 1 && (await flag(d.B, T.flag)) === 1,
      `${saved.frames} frames; A ${await flag(d.A, T.flag)}, B ${await flag(d.B, T.flag)}`);

    await d.A.reset(); await d.B.reset();
    await d.until(async () => (await cb2(d.A)) === titleCb2 && (await cb2(d.B)) === titleCb2, { max: 6000 });
    await d.step(120);
    // both continue: beside each other the way would be open and nobody marked, so B saved far away
    const s = { e: d.A };
    const [closed] = (await s.e.lua('local mb = require("lib.mailbox"); return tostring(mb.ADDR + mb.OFF.GATE_CLOSED)')).split(',').map(Number);
    let frame = 0, marked = 0;
    const watch = async () => { // one frame, and what the recap and the flag are after it
      await d.step(1); frame++;
      const q = await s.e.r8(SYM.gQuestLogState);
      if (q !== s.q) { s.q = q; s.seen = `${s.seen ?? ''} ${q}@${frame}`; }
      if (q === 2) { s.played ??= frame; s.unbeaten ||= (await flag(s.e, T.flag)) === 0; if (await s.e.r8(closed)) marked++; }
      if (q === 3 && s.played && !s.end) { s.end = frame; s.flag = await flag(s.e, T.flag); }
    };
    await tap(d, s.e, KEY.START, 4, 10);
    await d.step(60);
    for (let i = 0; i < 1200 && !s.on; i++) {
      s.on = (await inOverworld(s.e)) || (await s.e.r8(SYM.gQuestLogState)) > 0;
      await s.e.keys(!s.on && i % 60 < 4 ? KEY.A : 0);
      await watch();
    }
    for (let i = 0; i < 3000 && !s.end; i++) await watch();
    t.note(`A: recap state@frame${s.seen}; the way closed in ${marked} of its frames`);
    t.check('(2) the recap replays the scene from before he was beaten, with the way closed', !!s.played && s.unbeaten && marked > 0, `from frame ${s.played}, not beaten while it played ${!!s.unbeaten}, closed ${marked}`);
    t.check('(3) beaten again in the frame the recap ends', !!s.end && s.flag === 1, `frame ${s.end}, his flag ${s.flag}`);
  } finally { await d.close(); }
}
