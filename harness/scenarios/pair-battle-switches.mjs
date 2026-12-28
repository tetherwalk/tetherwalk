// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-switches: switches with the shared team of 6. (1) Voluntary switch to a partner's Pokémon (always
// allowed) and several consecutive switches, by both players, crossed. (2) Both faint at the same time and only one
// is left, B's: B sends it out on its own side (right) and A, with nothing left, watches (a fainted Pokémon's
// replacement comes from its own player's half only). (3) Baton Pass with the only own Pokémon: passes
// the baton to one of the partner's (the game's multi said "failed"). (4) Roar from the opponents: it drags out a Pokémon and any
// of the 6 comes in, the partner's too. In all of them, both games see the same on the field, win, and each one goes back
// with their Pokémon.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon); in (2), 1 HP and
// poisoned; in (4), the opponents only with Roar. To finish each battle the action and move cursors are set
// to FIGHT and Tackle (gActionSelectionCursor, gMoveSelectionCursor) and A is pressed.
// Single sections: COOP_P13=1,3
import { fileURLToPath } from 'node:url';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, givePokemon, PLAYER_PARTY, PLAYER_PARTY_COUNT, BM, MON } from '../lib/game.mjs';
import { sym, fn, PLACE, K, SPECIES } from '../lib/addr.mjs';

export const title = 'shared team of 6: voluntary switch to the partner, consecutive switches, both faint, Baton Pass and Roar';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

// pret (bench only)
export const TURN_SELECT = sym('HandleTurnActionSelectionState'), MAIN_FUNC = sym('gBattleMainFunc'), CB2_PARTY_MENU = fn('CB2_UpdatePartyMenu'), PARTY_MENU = sym('gPartyMenu');
export const ACTION_CURSOR = sym('gActionSelectionCursor'), MOVE_CURSOR = sym('gMoveSelectionCursor'), ABSENT = sym('gAbsentBattlerFlags');
const BATTLE_STRUCT = sym('gBattleStruct'), BATTLE_COMM = sym('gBattleCommunication'), CHOSEN_MOVE = sym('gChosenMoveByBattler');
// struct BattleStruct: moveTarget[4], a u8 at +0x0c in pokeemerald and pokefirered; the expansion's is a u16 (its symbols.lua)
const MOVE_TARGET = K.BS_MOVE_TARGET ?? 0x0c, MOVE_TARGET_BYTES = K.BS_MOVE_TARGET_BYTES ?? 1;
// gBattleCommunication[battler] once its choice is in (moveTarget written): STATE_WAIT_ACTION_CONFIRMED_STANDBY / _CONFIRMED, read from
// this game's own pret tree by tools/gen-tables.mjs (lua/data/<id>/symbols.lua): the enum differs per family, never branch on the game.
const CHOICE_IN = [K.STATE_WAIT_ACTION_CONFIRMED_STANDBY, K.STATE_WAIT_ACTION_CONFIRMED];
export const GROWL = 45, TACKLE = 33, BATON_PASS = 226, ROAR = 46;
const { TREECKO, GROVYLE, MUDKIP, MARSHTOMP } = SPECIES; // by name: the ids differ between the vanilla games and the expansion
export const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
export const last = (e) => e.lua('local r = coop.client.last_pair; return r and string.format("%d", r.outcome) or "nil"');
export const inMain = async (e) => (await e.r32(A.gMain + 4)) === (A.BattleMainCB2 | 1);
export const turnSelect = async (d) => ((await d.A.r32(MAIN_FUNC)) & ~1) === TURN_SELECT;
export async function tap(d, e, key, wait = 20) { await e.keys(key); await d.step(4); await e.keys(0); await d.step(wait); }
// unencrypted species: givePokemon leaves personality and id 0 (key 0, GAEM order)
export const speciesAt = async (e, i) => (await e.rr(PLAYER_PARTY + i * MON.bytes + MON.species, 2)).readUInt16LE(0);
export const party = async (e) => { const n = await e.r8(PLAYER_PARTY_COUNT); const out = []; for (let i = 0; i < n; i++) out.push(await speciesAt(e, i)); return out.join(','); };
// on the field: "slot:species" of battlers 0 and 2 (the slave does not fill gBattleMons: the species comes from its team)
export const field = async (e) => { const x = await e.rr(A.gBattlerPartyIndexes, 8); const out = [];
  for (const b of [0, 2]) { const i = x.readUInt16LE(b * 2); out.push(`${i}:${await speciesAt(e, i)}`); } return out.join(' '); };
export const strong = (species, moves, extra = {}) => ({ species, level: 50, exp: 117360, hp: 200, stat: 300, moves, ...PLACE.pair?.strong, ...extra });

// Waits for a turn selection (in the master) and leaves 90 frames so the menu reaches the slave too
export async function waitTurn(d, { fresh = false, max = 3600 } = {}) {
  if (fresh) await d.until(async () => !(await turnSelect(d)), { max });
  const r = await d.until(() => turnSelect(d), { max });
  await d.step(90);
  return r >= 0;
}
// gBattlerControllerFuncs[b] = HandleInputChooseAction / HandleInputChooseMove (pret, bench only): the action menu or
// the move menu of that battler accepts keys
const CTRL_FUNCS = sym('gBattlerControllerFuncs'), CHOOSE_ACTION = sym('HandleInputChooseAction#1'), CHOOSE_MOVE = sym('HandleInputChooseMove');
export const actionMenu = async (e, b) => ((await e.r32(CTRL_FUNCS + 4 * b)) & ~1) === CHOOSE_ACTION;
// Action FIGHT and the move of slot `slot` (2x2 grid), and the first target the game offers
export async function chooseMove(d, e, b, slot) {
  // .5: B runs behind A, its menu may arrive after A's choice: press when it accepts keys
  await d.until(() => actionMenu(e, b), { max: 3600 });
  const c = await e.r8(ACTION_CURSOR + b);
  if (c & 1) await tap(d, e, KEY.LEFT);
  if (c & 2) await tap(d, e, KEY.UP);
  await tap(d, e, KEY.A, 40);
  // the move menu arrives over the cable (the master's CHOOSEMOVE command): a key before that is lost
  await d.until(async () => ((await e.r32(CTRL_FUNCS + 4 * b)) & ~1) === CHOOSE_MOVE, { max: 600 });
  const m = await e.r8(MOVE_CURSOR + b);
  if ((m & 1) !== (slot & 1)) await tap(d, e, slot & 1 ? KEY.RIGHT : KEY.LEFT);
  if ((m & 2) !== (slot & 2)) await tap(d, e, slot & 2 ? KEY.DOWN : KEY.UP);
  await tap(d, e, KEY.A, 40);
  await tap(d, e, KEY.A, 40); // target (double battle)
}
// On the already open party screen: go to the `species` Pokémon (the key that walks every slot: PLACE.partyNext) and send it out
// (SWITCH is the first option)
export async function pickInMenu(d, e, species) {
  await d.step(120);
  let k = 0;
  for (; k < 12 && (await speciesAt(e, await e.r8(PARTY_MENU + 9))) !== species; k++) await tap(d, e, KEY[PLACE.partyNext ?? 'DOWN']);
  const slot = await e.r8(PARTY_MENU + 9);
  await tap(d, e, KEY.A, 40); await tap(d, e, KEY.A, 200);
  for (let i = 0; i < 10 && !(await inMain(e)); i++) await tap(d, e, KEY.B, 40);
  return { slot, found: k < 12 };
}
// Action POKéMON and switch to the `species` Pokémon
export async function chooseSwitch(d, e, b, species) {
  const c = await e.r8(ACTION_CURSOR + b);
  if (c & 1) await tap(d, e, KEY.LEFT);
  if (!(c & 2)) await tap(d, e, KEY.DOWN);
  await tap(d, e, KEY.A, 20);
  const open = await d.until(async () => (await e.r32(A.gMain + 4)) === CB2_PARTY_MENU, { max: 300 });
  if (open < 0) return { slot: -1, found: false };
  return pickInMenu(d, e, species);
}
export async function fightToEnd(d, { max = 1500, each = null } = {}) {
  const cursors = async () => {
    for (const e of [d.A, d.B]) for (const b of [0, 2]) { await e.w8(ACTION_CURSOR + b, 0); await e.w8(MOVE_CURSOR + b, 1); }
  };
  let n = 0;
  for (; n < max; n++) {
    const owA = await inOverworld(d.A), owB = await inOverworld(d.B);
    if (owA && owB && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
    if (!owA && !owB) await cursors();
    if (!owA && each) await each();
    if (!owA) await d.A.keys(KEY.A);
    if (!owB) await d.B.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  await d.step(60);
  return n;
}
// COOP_PRELOAD=1 (to run a build older than the fix): the bench's own eval scripts move mGBA's require folder, which a player's
// game does not have, so the mod's files are read by hand before the battle
export async function preload(d) {
  const lua = fileURLToPath(new URL('../../lua', import.meta.url)).replace(/\\/g, '/');
  for (const e of [d.A, d.B]) await e.lua(`package.path = [[${lua}/?.lua;]] .. package.path; require("lib.aiplus_hook"); pcall(require, "data.tune"); coop.client.knobs = nil; return "ok"`);
}
// COOP_STARTER=B: the guest walks into the sight instead, so the guest's game starts the battle
export async function startBattle(d) {
  if (process.env.COOP_PRELOAD) await preload(d);
  const e = process.env.COOP_STARTER === 'B' ? d.B : d.A;
  for (const [dir, n] of PLACE.trainer.sight) await d.walk(e, dir, n); // the route trainer sees A (Calvin; Ben on FireRed); with their pair
  for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await e.press(KEY.A, 4, 4); await d.step(14); }
  return waitTurn(d);
}
// In the master (A, which runs the battle): the two opponents only with `move` (gBattleMons: moves +0x0C, PP +0x24 in pret, BM.pp)
// And the players' own do not miss (.5): accuracy +6 (statStages[STAT_ACC], stages + 6), Tackle (95) always hits.
// The PP go byte by byte: 1.9.2's pp[] is at an odd offset (0x25).
// `move` goes into all four slots: 1.9.2's AI picks its move slot at the turn's first frame (STATE_TURN_START_RECORD,
// ComputeBattleAiScores), before the bench sees the turn, and a slot left empty was "cannot select" (pair-battle-switches (4) on an expansion hack).
// Until the next switch of that battler.
export async function enemyMoves(d, move) {
  for (const b of [1, 3]) { const bm = A.gBattleMons + b * BM.bytes; for (let i = 0; i < 4; i++) { await d.A.w16(bm + BM.moves + 2 * i, move); await d.A.w8(bm + BM.pp + i, 20); } }
  for (const b of [0, 2]) await d.A.w8(A.gBattleMons + b * BM.bytes + BM.stages + 6, 12);
}
export const both = async (d) => [await field(d.A), await field(d.B)];
// The opponents' AI picks its target at random (BattleAI_SetupAIData: Random() & BIT_FLANK) and on FireRed/LeafGreen that roll
// follows the bench's frame timing (porting-gen3 5.40). In the master (A), once each opponent's choice is in and before the turn
// starts (call it before the last player's choice), pin its target: { battler: target }. Returns { ok, text }: ok false = the
// choices never came in (the write then raced the game's own), text = the targets read back.
export async function pinTargets(d, targets) {
  const bs = Object.keys(targets).map(Number);
  const waited = await d.until(async () => { for (const b of bs) if (!CHOICE_IN.includes(await d.A.r8(BATTLE_COMM + b))) return false; return true; });
  const base = (await d.A.r32(BATTLE_STRUCT)) + MOVE_TARGET;
  const at = (b) => base + b * MOVE_TARGET_BYTES;
  for (const b of bs) await (MOVE_TARGET_BYTES === 2 ? d.A.w16(at(b), targets[b]) : d.A.w8(at(b), targets[b]));
  // enemyMoves may come after the game took the choice (a fast cable): the move it kept is then not the one in the slot, and the
  // engine, as after an Encore, plays the slot's move on a target it rolls again. With one move in all four slots, that is the choice.
  for (const b of bs) {
    const mv = []; for (let i = 0; i < 4; i++) mv.push(await d.A.r16(A.gBattleMons + b * BM.bytes + BM.moves + 2 * i));
    if (mv.every((m) => m === mv[0])) await d.A.w16(CHOSEN_MOVE + 2 * b, mv[0]);
  }
  const out = [];
  for (const b of bs) out.push(`${b}>${await (MOVE_TARGET_BYTES === 2 ? d.A.r16(at(b)) : d.A.r8(at(b)))} (state ${await d.A.r8(BATTLE_COMM + b)})`);
  return { ok: waited >= 0, text: out.join(' ') + (waited < 0 ? ' (TIMEOUT: the choices never came in)' : '') };
}
async function ending(t, d, tag, wantA, wantB, each = null) {
  // PLACE.fightMax: a game whose fight to the end takes longer (CFRU, measured 1569 presses on rr41)
  const n = await fightToEnd(d, { each, max: PLACE.roarEndLevel100 ? 6000 : (PLACE.fightMax ?? 1500) });
  const rA = await last(d.A), rB = await last(d.B), pA = await party(d.A), pB = await party(d.B);
  t.check(`(${tag}) they win in both and each one goes back with their Pokémon, in their order`, rA === '1' && rB === '1' && pA === wantA && pB === wantB,
    `result A ${rA}, B ${rB} (${n} presses); teams A ${pA}, B ${pB}${rA === '1' ? '' : '; ' + await d.diag()}`);
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const want = (n) => !process.env.COOP_P13 || process.env.COOP_P13.split(',').includes(String(n));

  // ---- (1) voluntary switch to a partner's Pokémon and consecutive switches, crossed
  if (want(1)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const mv = [[GROWL, 40], [TACKLE, 35]];
      await givePokemon(d.A, strong(TREECKO, mv, { slot: 0, count: 2 })); await givePokemon(d.A, strong(GROVYLE, mv, { slot: 1, count: 2 }));
      await givePokemon(d.B, strong(MUDKIP, mv, { slot: 0, count: 2 })); await givePokemon(d.B, strong(MARSHTOMP, mv, { slot: 1, count: 2 }));
      t.note('invented setup: A with Treecko and Grovyle, B with Mudkip and Marshtomp, level 50 with Growl and Tackle');
      const ok = await startBattle(d);
      const f0 = await both(d);
      t.check('(1) in the battle: Treecko (slot 0) on the left and Mudkip (slot 3) on the right, in both', ok && f0[0] === `0:${TREECKO} 3:${MUDKIP}` && f0[1] === f0[0], `A ${f0[0]}, B ${f0[1]}`);
      // turn 1: A switches to Marshtomp (B's); B, Growl
      const s1 = await chooseSwitch(d, d.A, 0, MARSHTOMP);
      await chooseMove(d, d.B, 2, 0);
      await waitTurn(d, { fresh: true });
      const f1 = await both(d);
      t.check('(1) voluntary switch: A sends out Marshtomp, B\'s, on the left (both games see it the same)', s1.found && f1[0] === `4:${MARSHTOMP} 3:${MUDKIP}` && f1[1] === f1[0],
        `menu ${JSON.stringify(s1)}; A ${f1[0]}, B ${f1[1]}`);
      // turn 2: A switches to their Grovyle and B, at the same time, to A's Treecko
      const s2a = await chooseSwitch(d, d.A, 0, GROVYLE);
      const s2b = await chooseSwitch(d, d.B, 2, TREECKO);
      await waitTurn(d, { fresh: true });
      const f2 = await both(d);
      t.check('(1) second consecutive switch, by both at once: Grovyle (A) on the left and Treecko (A\'s) on the right, commanded by B',
        s2a.found && s2b.found && f2[0] === `1:${GROVYLE} 0:${TREECKO}` && f2[1] === f2[0], `menus ${JSON.stringify([s2a, s2b])}; A ${f2[0]}, B ${f2[1]}`);
      // turn 3: A sends out Marshtomp again; B, their Mudkip
      const s3a = await chooseSwitch(d, d.A, 0, MARSHTOMP);
      const s3b = await chooseSwitch(d, d.B, 2, MUDKIP);
      await waitTurn(d, { fresh: true });
      const f3 = await both(d);
      t.check('(1) third consecutive switch: Marshtomp on the left again and Mudkip on the right', s3a.found && s3b.found && f3[0] === `4:${MARSHTOMP} 3:${MUDKIP}` && f3[1] === f3[0],
        `menus ${JSON.stringify([s3a, s3b])}; A ${f3[0]}, B ${f3[1]}`);
      await ending(t, d, 1, `${TREECKO},${GROVYLE}`, `${MUDKIP},${MARSHTOMP}`);
    } finally { await d.close(); }
  }

  // legs (2)-(4) need the stub's switch commands (jumpifcantswitch, forcerandomswitch), which a hack may have replaced
  if (PLACE.poolWhy) { t.note(`(2)-(4) not on this game yet: ${PLACE.poolWhy}`); return; }

  // ---- (2) both faint at the same time and only one is left, the partner's
  if (want(2)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const weak = { level: 50, exp: 117360, hp: 1, stat: 300, moves: [[GROWL, 40]] };
      await givePokemon(d.A, { ...weak, species: TREECKO });
      await givePokemon(d.B, { ...weak, species: MUDKIP, slot: 0, count: 2 });
      await givePokemon(d.B, strong(MARSHTOMP, [[GROWL, 40], [TACKLE, 35]], { slot: 1, count: 2 }));
      await d.A.w32(PLAYER_PARTY + MON.status, 8); await d.B.w32(PLAYER_PARTY + MON.status, 8); // poisoned
      t.note('invented setup: A with a Treecko and B with a Mudkip, both with 1 HP and poisoned (they faint together from the poison at the end of turn 1; the opponents only with Growl); B with a Marshtomp in reserve');
      await startBattle(d);
      // where the walk to the trainer cures the poison it goes on the master's two battlers
      if (PLACE.fieldPoisonCures) for (const b of [0, 2]) await d.A.w32(A.gBattleMons + b * BM.bytes + K.BM_STATUS1, 8);
      await enemyMoves(d, GROWL);
      await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
      let menu = -1, s = null, f = null, absent = 0, menuA = false;
      for (let i = 0; i < 300 && menu < 0; i++) {
        if ((await d.A.r32(A.gMain + 4)) === CB2_PARTY_MENU) menuA = true;
        if ((await d.B.r32(A.gMain + 4)) === CB2_PARTY_MENU) menu = i;
        else await d.step(20);
      }
      if ((await d.A.r32(A.gMain + 4)) === CB2_PARTY_MENU) menuA = true;
      if (menu >= 0) {
        s = await pickInMenu(d, d.B, MARSHTOMP);
        await waitTurn(d);
        f = await both(d); absent = await d.A.r8(ABSENT);
      }
      t.check('(2) both faint and only B\'s Marshtomp is left: the party screen opens for B (its own half), not for A', menu >= 0 && !menuA, `B ${menu >= 0}, A ${menuA}`);
      t.check('(2) Marshtomp comes out on the right in both and the left (A, nothing left) is empty; the battle goes on', s?.found && f?.[0]?.endsWith(` 4:${MARSHTOMP}`) && f[0] === f[1] && (absent & 1) !== 0 && (absent & 4) === 0,
        `menu ${JSON.stringify(s)}; A ${f?.[0]}, B ${f?.[1]}; absent ${absent}`);
      await ending(t, d, 2, `${TREECKO}`, `${MUDKIP},${MARSHTOMP}`);
    } finally { await d.close(); }
  }

  // ---- (3) Baton Pass with the only own Pokémon
  if (want(3)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await givePokemon(d.A, strong(TREECKO, [[BATON_PASS, 40], [TACKLE, 35]]));
      await givePokemon(d.B, strong(MUDKIP, [[GROWL, 40], [TACKLE, 35]], { slot: 0, count: 2 }));
      await givePokemon(d.B, strong(MARSHTOMP, [[GROWL, 40], [TACKLE, 35]], { slot: 1, count: 2 }));
      t.note('invented setup: A with a Treecko with Baton Pass; B with Mudkip and Marshtomp');
      await startBattle(d);
      await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
      const menu = await d.until(async () => (await d.A.r32(A.gMain + 4)) === CB2_PARTY_MENU, { max: 2400 });
      let s = null, f = null;
      if (menu >= 0) { s = await pickInMenu(d, d.A, MARSHTOMP); await waitTurn(d); f = await both(d); }
      t.check('(3) A\'s Baton Pass, with no other Pokémon of their own: the party screen opens and passes the baton to B\'s Marshtomp, in both',
        menu >= 0 && s?.found && f?.[0] === `4:${MARSHTOMP} 3:${MUDKIP}` && f[1] === f[0], `menu ${menu >= 0} ${JSON.stringify(s)}; A ${f?.[0]}, B ${f?.[1]}`);
      await ending(t, d, 3, `${TREECKO}`, `${MUDKIP},${MARSHTOMP}`);
    } finally { await d.close(); }
  }

  // ---- (5) U-turn (only where the game has it: PLACE.uTurn): the lead hits and leaves, and may bring in a partner's Pokémon
  if (want(5) && PLACE.uTurn) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const mv = [[PLACE.uTurn, 20], [TACKLE, 35]];
      await givePokemon(d.A, strong(TREECKO, mv, { slot: 0, count: 2 })); await givePokemon(d.A, strong(GROVYLE, mv, { slot: 1, count: 2 }));
      await givePokemon(d.B, strong(MUDKIP, [[GROWL, 40], [TACKLE, 35]], { slot: 0, count: 2 })); await givePokemon(d.B, strong(MARSHTOMP, [[GROWL, 40], [TACKLE, 35]], { slot: 1, count: 2 }));
      t.note('invented setup: A with a Treecko with U-turn and a Grovyle; B with Mudkip and Marshtomp');
      await startBattle(d);
      await chooseMove(d, d.A, 0, 0); await chooseMove(d, d.B, 2, 0);
      const menu = await d.until(async () => (await d.A.r32(A.gMain + 4)) === CB2_PARTY_MENU, { max: 2400 });
      let s = null, f = null;
      if (menu >= 0) { s = await pickInMenu(d, d.A, MARSHTOMP); await waitTurn(d); f = await both(d); }
      t.check('(5) A\'s U-turn: the party screen opens and B\'s Marshtomp comes in on the left, the same in both',
        menu >= 0 && s?.found && f?.[0] === `4:${MARSHTOMP} 3:${MUDKIP}` && f[1] === f[0], `menu ${menu >= 0} ${JSON.stringify(s)}; A ${f?.[0]}, B ${f?.[1]}`);
      await ending(t, d, 5, `${TREECKO},${GROVYLE}`, `${MUDKIP},${MARSHTOMP}`);
    } finally { await d.close(); }
  }

  // ---- (4) Roar from the opponents
  if (want(4)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      const mv = [[PLACE.harmlessMove ?? GROWL, 40], [PLACE.finishMove ?? TACKLE, 35]]; // the first must not hurt, the second must finish (PLACE)
      const lv4 = (sp, extra) => ({ species: sp, level: 4, exp: 64, hp: 200, stat: 300, moves: mv, ...extra });
      await givePokemon(d.A, lv4(TREECKO));
      await givePokemon(d.B, lv4(MUDKIP, { slot: 0, count: 2 })); await givePokemon(d.B, lv4(MARSHTOMP, { slot: 1, count: 2 }));
      t.note('invented setup: A with a Treecko and B with Mudkip and Marshtomp, level 4 (Roar does not fail against a lower or equal level), and the two opponents only with Roar');
      await startBattle(d);
      const seen = [];
      let crossed = false, agree = true, firstCross = -1, pinOk = true; // with the targets pinned the field crosses on the first turn
      for (let turn = 0; turn < 5; turn++) {
        await enemyMoves(d, ROAR);
        await chooseMove(d, d.A, 0, 0);
        // B's menu arrives over the cable: press when its battler 2 controller is already running (bit 6), not blindly
        await d.until(async () => ((await d.B.r32(A.gBattleControllerExecFlags)) & 0x40) !== 0, { max: 600 });
        // with 3 Pokémon alive two Roars on the same battler bring the first one back (the dragged-in one is the only choice
        // left): the field crosses only when the two targets differ, a coin per turn. Pin them apart: 1 on A's, 3 on B's.
        const pin = await pinTargets(d, { 1: 0, 3: 2 }), pinned = pin.text;
        if (!pin.ok) pinOk = false;
        await chooseMove(d, d.B, 2, 0);
        // at 150 ms a four-move turn takes over a minute: each controller command waits for the other game's "finished"
        //; with 60 s the loop got out of step with the real turns
        const ok = await waitTurn(d, { fresh: true, max: 3 * 3600 });
        const f = await both(d);
        seen.push(ok ? `${f[0]} [targets ${pinned}]` : `${f[0]} [targets ${pinned}] (the turn did not advance; ${await d.diag()})`);
        if (f[0] !== f[1]) agree = false;
        if (Number(f[0].split(' ')[0].split(':')[0]) >= 3 && !crossed) { crossed = true; firstCross = turn; } // on the left (A) a Pokémon of B's
        if (crossed && turn >= 1) break;
      }
      t.check('(4) Roar on A (with no other Pokémon of their own) does not fail: a Pokémon of B comes in on the left; both games see the same on every turn',
        crossed && agree && firstCross === 0 && pinOk, `field per turn (A): ${seen.join(' | ')}; they agree ${agree}`);
      // the fight to the end must not depend on how many Pokémon the pair has (FireRed's have 5): all of them down to 1 HP (bench only)
      for (let i = 0; i < 6; i++) await d.A.w16(A.gEnemyParty + i * MON.bytes + MON.hp, 1);
      for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1);
      // the opponents keep only Roar to the end: one sent in after a faint brings its own moves, and on a game (Youngster's
      // Aron, Headbutt) it knocked out A's Treecko on B's side, whose levels gained in the fight had recalculated its stats
      // down; B's party screen then waited for a choice the bench does not make
      if (PLACE.roarEndLevel100) {
        // the foes are far above level 4: the level-ups would loop in the learn-a-move prompt. At level 100 a Pokémon gets no EXP (bench only); the fight takes about 3600 presses
        for (const e of [d.A, d.B]) for (let i = 0; i < (await e.r8(PLAYER_PARTY_COUNT)); i++) { await e.w8(PLAYER_PARTY + i * 100 + 84, 100); await e.w16(PLAYER_PARTY + i * 100 + 34, 195); } // ... and an Everstone (item 195): no evolution afterwards
      }
      await ending(t, d, 4, `${TREECKO}`, PLACE.roarEndLevel100 ? `${MARSHTOMP},${SPECIES.SWAMPERT}` : `${MUDKIP},${MARSHTOMP}`, () => enemyMoves(d, ROAR));
    } finally { await d.close(); }
  }
}
