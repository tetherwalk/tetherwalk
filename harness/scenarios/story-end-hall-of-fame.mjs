// SPDX-License-Identifier: GPL-3.0-or-later

// story-end-hall-of-fame: the end of the story. The Hall of Fame's scene
// (EverGrandeCity_HallOfFame_EventScript_EnterHallOfFame) runs in both games as one shared scene; its last command,
// `special GameClear`, records each game's own team, saves, rolls the credits and resets. The per-player step barrier holds the
// special until both games are in front of it. (1) Both players walk into the Hall of Fame; once the scene runs in both, Player 2's
// game is held (its emulator does not run) while Player 1's goes on: Player 1 reaches the end, parks before GameClear, is told
// "Waiting for <partner> to reach the Hall of Fame..." and does not enter the Hall of Fame screen while Player 2 is held.
// (2) Player 2's game runs again: both games enter their own Hall of Fame screen (game clear set in both), Player 1's only after
// Player 2 reached the barrier. (3) Through the screen, the credits and the reset both reach the title and CONTINUE (the bot
// presses A): both games are back in the overworld at their own house, game clear saved, and both clients are still in the room
// with the partner (the rejoin). No Lua error in either log.
// Invented setup (it does not exist in the game): the row's pre-state (the sweep's plan), the sweep's strong lead Pokemon and the
// bench's door warp into the Hall of Fame for both players.
// A game whose own ending is another scene (PLACE.ending: a game 2.0 ends in a person's script, a trainer battle and then
// `special GameClear`, in its own last room; Emerald's Hall of Fame is a leftover there whose map section has no name, so a game
// saved in it crashes on CONTINUE): both players stand in that room, Player 1 talks to the person, the scene's battle is the pair's
// battle, and the hold of (1) starts once both games are back from it. (3) then looks for the place the game's GameClear sends
// CONTINUE to (PLACE.ending.home) instead of the Littleroot house. Invented setup there too: the bench teleports both players into
// the room, and once the battle runs Player 1's game leaves the opponents at 1 HP and gives the players' Pokemon Surf (see below).
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { join } from 'node:path';
import { A, BM, pos, posStr, giveOwn, flag, faceNpc, setVar } from '../lib/game.mjs';
import { REC, PLACE, FAMILY, sym, flagId } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';
import { Bot, look, TICK } from '../lib/bot.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { teleport, applyPre, FAR, STRONG } from '../lib/story-case.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { scan } from '../../tools/story-scan.mjs';
import { planRow } from '../../tools/story-pre.mjs';

export const title = 'the Hall of Fame: both games run GameClear together, the first one waits; both back at the title and in the room';
export const unlocked = true;

// Emerald's Hall of Fame door script; the FireRed family's is the League's (its last command is `special EnterHallOfFame`, which the
// name table aliases to GameClear)
const FIRERED = /^BP[RG]/.test(REC.gameCode) || REC.id.startsWith('rr');
const LABEL = FIRERED ? 'PokemonLeague_HallOfFame_EventScript_EnterRoom' : 'EverGrandeCity_HallOfFame_EventScript_EnterHallOfFame';
const GAME_CLEAR = flagId('FLAG_SYS_GAME_CLEAR'); // the game's own id (Emerald 0x864; a hack that renumbered its flags has another)
const HOLD_MAX = 4000;     // frames Player 1's game runs alone (Player 2 held) at most, waiting for it to park
const HOLD_PARKED = 600;   // frames Player 1 stays parked while Player 2 is still held
const END_MAX = 40000;     // frames to the overworld again after the release (screen, credits, reset, title, CONTINUE)
const ENDING = PLACE.ending ?? null; // a game's own last scene (a person's script), or null: Emerald's Hall of Fame (LABEL)
const BATTLE_MAX = 20000;  // frames to the end of the ending's battle (both games back in the overworld)
const KO_AFTER = 900;      // frames after the ending's battle starts before the bench weakens its opponents (the send-out is over)
const SURF = 57;           // pret constants/moves.h (the expansion keeps the Gen 1-3 numbers)
// a name the game's table lacks (Emerald's CB2_HallOfFame is not a FireRed symbol) is left out
const known = (...names) => new Set(names.flatMap((n) => { try { return [sym(n) | 1]; } catch { return []; } }));
const HOF = known('CB2_DoHallOfFameScreen', 'CB2_HallOfFame');
const CREDITS = known('CB2_StartCreditsSequence', 'CB2_Credits');
const parkRe = /story step \d+ of scene \d+: both in before GameClear/;
const goRe = /story step \d+ of scene \d+: both done, the scene goes on/;

export default async function (t, states) {
  const g = loadGame(REC.id);
  const row = scan(g).rows.find((r) => (ENDING ? r.key === ENDING.key : r.label === LABEL));
  if (!row) throw new Error(`the row ${ENDING ? ENDING.key : LABEL} is not in the scan`);
  const plan = planRow(g, row);
  const [grp, mp] = row.mapKey.split('.').map(Number);
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, checkpoints: false });
  const fromA = d.A.logs.length, fromB = d.B.logs.length;
  try {
    await Promise.all([d.A.lua('coop.client:install()'), d.B.lua('coop.client:install()')]);
    await d.step(30);
    for (const e of [d.A, d.B]) { await applyPre(e, plan); await giveOwn(e, STRONG); }
    for (const e of [d.B, d.A]) await teleport(d, e, FAR[1].group, FAR[1].map, FAR[1].x, FAR[1].y);
    // a League won: its rooms' variable is past the four members. At 0 this is the League put back by a whiteout, where the first one
    // in plays the scene alone (league-whiteout-restart)
    if (!ENDING) for (const e of [d.A, d.B]) await setVar(e, FIRERED ? 0x68 : 0x9C, 4);
    await d.connect();
    await d.step(120);
    // both walk in through the Hall of Fame's door: the scene starts on arrival (VAR_TEMP_1 is cleared by the load); a game's own
    // ending: both in its room, Player 1 in front of the person (faceNpc turns it to them)
    if (ENDING) {
      await teleport(d, d.B, grp, mp, ENDING.b[0], ENDING.b[1]);
      await teleport(d, d.A, grp, mp, ENDING.a[0], ENDING.a[1]);
      if (!(await faceNpc(d, d.A))) t.note(`Player 1 found no person beside ${posStr(await pos(d.A))}`);
    } else {
      await teleport(d, d.A, grp, mp, 0, 0, { door: 0 });
      await teleport(d, d.B, grp, mp, 0, 0, { door: 0 });
    }
    const bots = new Map([[d.A, new Bot(d.A)], [d.B, new Bot(d.B)]]);
    const started = (e, from) => e.logs.slice(from).some((l) => /story lock-step: 0x[0-9A-F]{8} starts in both games/.test(l));
    // one tick of the bot for the games in `who` (the others do not run at all)
    const tick = async (who) => {
      const keys = [];
      for (const e of who) { const k = bots.get(e).next(await look(e)); if (k) keys.push([e, k]); }
      await Promise.all(keys.map(([e, k]) => e.keys(k)));
      await Promise.all(who.map((e) => e.frames(4)));
      await Promise.all(keys.map(([e]) => e.keys(0)));
      await Promise.all(who.map((e) => e.frames(TICK - 4)));
      await d.between();
    };
    let f = 0;
    while (f < 3000 && !(started(d.A, fromA) && started(d.B, fromB)) && !(ENDING && (await look(d.A)).cb2 === (A.BattleMainCB2 | 1))) {
      if (ENDING && (await look(d.A)).free) { await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); f += 4; } // Player 1 talks
      await tick([d.A, d.B]); f += TICK;
    }
    if (ENDING) { // the scene's battle (the pair's) to its end in both games
      // Invented setup: the bench lead's Tackle never touched the last trainer's Pokemon (18000 frames: both players aim at the
      // left one, which it cannot hit), and the battle is not what story-end-hall-of-fame tests. Once the opponents are out, Player 1's game (the master,
      // it runs the battle) leaves them and the rest of their party at 1 HP, and the players' two Pokemon know only Surf (it hits
      // both opponents, no target to pick) and do not miss: the game faints the opponents its own way and the pair wins. Writing
      // 0 HP instead left the battle turning with fainted opponents that never left the field
      const BATTLE = A.BattleMainCB2 | 1, fought = new Set(), done = new Set();
      let since = -1;
      for (let b = 0; b < BATTLE_MAX && done.size < 2; b += TICK) {
        await tick([d.A, d.B]);
        for (const e of [d.A, d.B]) {
          const s = await look(e);
          if (s.cb2 === BATTLE) fought.add(e.name); else if (fought.has(e.name) && s.overworld) done.add(e.name);
        }
        if (fought.has('A') && !done.has('A')) {
          if (since < 0) since = b;
          if (b - since >= KO_AFTER) {
            for (const x of [0, 2]) {
              const bm = A.gBattleMons + x * BM.bytes;
              for (let i = 0; i < 4; i++) { await d.A.w16(bm + BM.moves + 2 * i, SURF); await d.A.w8(bm + BM.pp + i, 20); }
              await d.A.w8(bm + BM.stages + 6, 12);
            }
            for (const x of [1, 3]) if ((await d.A.r16(A.gBattleMons + x * BM.bytes + BM.hp)) > 1) await d.A.w16(A.gBattleMons + x * BM.bytes + BM.hp, 1);
            for (let i = 0; i < 6; i++) if ((await d.A.r16(A.gEnemyParty + i * 100 + 86)) > 1) await d.A.w16(A.gEnemyParty + i * 100 + 86, 1);
          }
        }
      }
      t.note(`${ENDING.name}: the scene's battle ran in ${[...fought].join(' and ') || 'neither game'} and ended in ${[...done].join(' and ') || 'neither'}`);
    }
    t.note(`the scene runs in both games after ${f} frames: A ${started(d.A, fromA)}, B ${started(d.B, fromB)}`);
    if (!(started(d.A, fromA) && started(d.B, fromB))) t.note(`A's story log: ${d.A.logs.slice(fromA).filter((l) => /story|scene|frame/i.test(l)).slice(-6).join(' | ')}; the player at ${posStr(await pos(d.A))}`);

    // ---- (1) Player 2 held, Player 1 goes on alone to the barrier
    let parkedAt = null, aHofHeld = false;
    for (let h = 0; h < HOLD_MAX + HOLD_PARKED; h += TICK) {
      await tick([d.A]);
      if (HOF.has(await d.A.r32(A.gMain + 4))) aHofHeld = true;
      if (parkedAt === null && d.A.hasLog(parkRe, fromA)) parkedAt = h;
      if (parkedAt !== null && h - parkedAt >= HOLD_PARKED) break;
    }
    const told = d.A.hasLog(msgRe('story.wait_clear'), fromA);
    t.check('(1) Player 1 parks before GameClear while Player 2 is held, is told it waits, and stays out of the Hall of Fame',
      parkedAt !== null && told && !aHofHeld && !d.A.hasLog(goRe, fromA),
      `parked at ${parkedAt} (of ${HOLD_MAX}), told ${told}, Hall of Fame screen while held ${aHofHeld}, A at ${posStr(await pos(d.A))} cb2 ${(await d.A.r32(A.gMain + 4)).toString(16)}`);

    // ---- (2) Player 2 runs again: both enter their own Hall of Fame
    const hofAt = new Map();
    let bParkedAt = null;
    for (let r = 0; r < 6000 && hofAt.size < 2; r += TICK) {
      await tick([d.A, d.B]);
      if (bParkedAt === null && d.B.hasLog(/story step \d+ of scene \d+: both in before GameClear/, fromB)) bParkedAt = r;
      for (const e of [d.A, d.B]) if (!hofAt.has(e) && HOF.has(await e.r32(A.gMain + 4))) hofAt.set(e, r);
    }
    const clear = [await flag(d.A, GAME_CLEAR), await flag(d.B, GAME_CLEAR)];
    t.check('(2) both games enter their own Hall of Fame (game clear in both), Player 1 only after Player 2 reached the barrier',
      hofAt.size === 2 && bParkedAt !== null && hofAt.get(d.A) >= bParkedAt && clear.every((c) => c === 1),
      `B parked at ${bParkedAt}, Hall of Fame A ${hofAt.get(d.A)} B ${hofAt.get(d.B)}, game clear A/B ${clear}`);

    // ---- (3) the screen, the credits, the reset, the title, CONTINUE: both back in their game and in the room
    const back = new Map();
    let reset = new Set();
    for (let r = 0; r < END_MAX && back.size < 2; r += TICK) {
      await tick([d.A, d.B]);
      for (const e of [d.A, d.B]) {
        const s = await look(e);
        if (!s.overworld && !HOF.has(s.cb2) && !CREDITS.has(s.cb2)) reset.add(e.name);
        if (reset.has(e.name) && s.free && !back.has(e)) back.set(e, r);
      }
    }
    if (back.size < 2) for (const e of [d.A, d.B]) { await e.shot(join(LOCAL, 'shots', `story-end-hall-of-fame-${e.name}-stuck.png`)); t.note(`${e.name} stuck: ${JSON.stringify(await look(e))}; cpu ${await e.lua('return string.format("pc %08x cpsr %08x ime %x ie %04x if %04x dispcnt %04x lr %08x sp %08x r0 %08x r1 %08x", emu:readRegister("pc"), emu:readRegister("cpsr"), emu:read16(0x04000208), emu:read16(0x04000200), emu:read16(0x04000202), emu:read16(0x04000000), emu:readRegister(\"lr\"), emu:readRegister(\"sp\"), emu:readRegister(\"r0\"), emu:readRegister(\"r1\"))')}`); }
    await d.step(300);
    const after = [];
    for (const e of [d.A, d.B]) {
      after.push({
        who: e.name, at: posStr(await pos(e)), clear: await flag(e, GAME_CLEAR),
        room: await e.lua('local c = coop.client; return tostring(c.in_room and c.partner_present)'),
      });
    }
    const errs = [...luaErrors(d.A, fromA), ...luaErrors(d.B, fromB)];
    // A red here (both games were seen back in the bedroom with game clear 0, never reproduced in 30+ bpre 80/30 runs) keeps a frame of each game
    // and the state the save slot was loaded from, so the next red shows whether CONTINUE loaded a save from before the ending
    if (after.some((a) => a.clear !== 1)) for (const e of [d.A, d.B]) { await e.shot(join(LOCAL, 'shots', `story-end-hall-of-fame-${e.name}-noclear.png`)); t.note(`${e.name} no game clear after CONTINUE: ${JSON.stringify(await look(e))}`); }
    // FireRed: Pallet Town (EnterHallOfFame's continue warp, in front of the player's house); Littleroot: Brendan's (1.1) or May's (1.3) house, 2F (the respawn GameClear sets); a game's own ending: where its GameClear sends
    const home = ENDING ? (a) => a.at.startsWith(`${ENDING.home.group}:${ENDING.home.map} `) : FIRERED ? (a) => /^3:0 /.test(a.at) : (a) => /^1:[13] /.test(a.at);
    t.check(`(3) after the credits and the reset both reach CONTINUE, are back at ${ENDING ? ENDING.home.name : FIRERED ? 'Pallet Town' : 'their own house'} with game clear, and in the room together`,
      back.size === 2 && after.every((a) => a.clear === 1 && a.room === 'true' && home(a)) && !errs.length,
      `back A ${back.get(d.A)} B ${back.get(d.B)}; ${after.map((a) => `${a.who} ${a.at} clear ${a.clear} room ${a.room}`).join('; ')}${errs.length ? `; Lua error: ${errs[0]}` : ''}`);
  } finally {
    await d.close();
  }
}
