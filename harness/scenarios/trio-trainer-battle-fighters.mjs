// SPDX-License-Identifier: GPL-3.0-or-later

// trio-trainer-battle-fighters: who fights a trainer battle in a trio room. Three emulator hosts in one trio
// room (seats 0, 1, 2) on the trainer's route (PLACE.trainer). A walks into his sight; A's game asks (the card: coop.client.bp in
// all three), and each seat presses X (pick_join, the portal's join button) in its own order: the first two to press fight (link
// ids 0 and 1), the third is the reserve and nothing starts until the third has pressed. Runs:
//   (1) X+Y: A, B, C (A and B fight, C reserve), nothing starts after two presses
//   (2) X+Z: A, C, B
//   (3) Y+Z: B, C, A: the challenged A sits out, the fighters win and A takes the result as a stand-in (the trainers' flags, its script goes on)
//   (4) the same, the fighters lose: A's script ends and the trainer stays undefeated
//   (6) the challenged A, the reserve, drops while B and C fight and win: A's script ends, and when A rejoins the queued result
//       (`gf` kind `br`) writes the trainers' flags
//   (5) a drop (C leaves) after two presses: the pick is cancelled in A and B and the trainer stays undefeated
// Self-contained: it builds its hosts from Duo and Emu (as trio-peers-core to trio-scenes-starter).
export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { A as SYM, pos, posStr, goTo, givePokemon, flag, inOverworld, MON, PLAYER_PARTY } from '../lib/game.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { queued } from './trio-reserve-replaces-fighter.mjs';

export const title = 'Three hosts, the trainer battle pick: X order picks the two fighters, the reserve waits, a stand-in takes the result, a drop cancels';

const T = PLACE.trainer;
const STATUS = SYM.sGlobalScriptContextStatus;
export const lua = (e, x) => e.lua(`return tostring(${x})`);
export const running = async (e) => (await e.r8(STATUS)) !== 2;
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
export const pairState = (e) => lua(e, 'coop.client.pair.state');
export const hasPick = async (e) => (await lua(e, 'coop.client.bp ~= nil')) === 'true';
export const queue = (e) => lua(e, '(coop.client.bp and table.concat(coop.client.bp.q, ",")) or "-"');
export async function route(d, who, steps) { let p; for (const [dir, n] of steps) p = await d.walk(who, dir, n); return p; }

export const STRONG = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[1, 35]], ...(PLACE.pair?.strong ?? {}) };
export const WEAK = { level: 2, exp: 8, hp: 1, stat: 1, moves: [[1, 35]] };

export async function start(states, mons) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(states.route102);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"');
  await d.step(30);
  const { A, B, C } = d;
  await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
  if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
  const code = await lua(A, 'coop.client.room');
  await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
  await d.step(60);
  await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
  if ((await d.until(() => synced(d.all), { max: 1200 })) < 0) throw new Error('the three are not together');
  const idle = await d.until(async () => { for (const e of d.all) if ((await running(e)) || (await e.r8(SYM.sLockFieldControls)) !== 0) return false; return true; }, { max: 600 });
  if (idle < 0) throw new Error('the three games do not come free after the join');
  await d.step(30);
  for (const e of d.all) await givePokemon(e, mons);
  await d.step(60);
  return d;
}

// A walks into the trainer's sight and talks until the card is open in the three games and every seat holds on it
export async function openCard(d) {
  const { A, B, C } = d;
  await route(d, A, T.sight);
  for (let i = 0; i < 80 && !(await hasPick(A)); i++) { await A.press(KEY.A, 4, 4); await d.step(14); }
  // every game has to see the three held: a press from a seat whose own hold the host has not confirmed yet is refused
  const held = async () => { for (const e of d.all) if (!(await hasPick(e)) || (await lua(e, '#coop.client:pick_view().hold')) !== '3') return false; return true; };
  const open = await d.until(held, { max: 900 });
  return open;
}

// the seats press X in this order, a little apart
export async function pressAll(d, order) {
  for (const e of order) {
    const r = await lua(e, 'coop.client:pick_join()');
    if (r !== 'true') throw new Error(`${e.name}'s pick_join gave ${r}`);
    await queued(d, e);
    await d.step(40);
  }
}

// both fighters press A until back in the world (the reserve is not touched)
export async function fight(d, fighters, max = PLACE.pair?.rounds ?? 900) {
  const back = new Map();
  for (let i = 0; i < max && ![...fighters].every((e) => back.get(e)); i++) {
    for (const e of fighters) {
      back.set(e, await inOverworld(e));
      await e.keys(back.get(e) ? 0 : KEY.A);
    }
    await d.step(4);
    for (const e of fighters) await e.keys(0);
    await d.step(14);
  }
  return [...fighters].every((e) => back.get(e));
}

export default async function (t, states) {
  if (PLACE.pairWhy) { t.note(`not on this game yet: ${PLACE.pairWhy}`); return; }
  const seatName = (d, e) => ['A', 'B', 'C'][d.all.indexOf(e)];
  // ---- (1) and (2): the two orders where the challenged A fights
  for (const [n, pick] of [[1, [0, 1, 2]], [2, [0, 2, 1]]]) {
    const d = await start(states, STRONG);
    try {
      const es = [d.A, d.B, d.C];
      const order = pick.map((i) => es[i]);
      const [f1, f2, res] = order;
      const open = await openCard(d);
      t.check(`(${n}) A is challenged: the card is open in the three games and every seat waits on it`, open >= 0, `${open} frames`);
      await pressAll(d, order.slice(0, 2));
      // on a slow network the second press is not in A's game yet
      await d.until(async () => (await queue(d.A)) === pick.slice(0, 2).join(','), { max: 600 });
      t.check(`(${n}) nothing starts with two presses: no pair battle, the queue holds ${seatName(d, f1)}, ${seatName(d, f2)}`,
        (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil' && (await queue(d.A)) === pick.slice(0, 2).join(','),
        `A ${await pairState(d.A)} B ${await pairState(d.B)} queue ${await queue(d.A)}`);
      await pressAll(d, [res]);
      const began = await d.until(async () => (await pairState(f1)) === 'battle' && (await pairState(f2)) === 'battle', { max: 1500 });
      t.check(`(${n}) after the third press ${seatName(d, f1)} and ${seatName(d, f2)} fight, ${seatName(d, res)} is the reserve (no pair battle there)`,
        began >= 0 && (await pairState(res)) === 'nil' && (await queue(f1)) === pick.join(','),
        `${began} frames; reserve pair ${await pairState(res)}; queue ${await queue(f1)}`);
      const pr = await pos(res);
      t.check(`(${n}) the reserve waits in the world on its own tile (its Pokémon do not enter)`, await inOverworld(res), `reserve ${posStr(pr)}`);
    } finally { await d.close(); }
  }

  // ---- (3) Y+Z fight and win, A (challenged) sits out and takes the result
  {
    const d = await start(states, STRONG);
    try {
      const { A, B, C } = d;
      const open = await openCard(d);
      t.check('(3) A is challenged: the card is open in the three games', open >= 0, `${open} frames`);
      await pressAll(d, [B, C, A]);
      const began = await d.until(async () => (await pairState(B)) === 'battle' && (await pairState(C)) === 'battle', { max: 1500 });
      t.check('(3) B and C fight, A (the challenged one) is the reserve and its trainer script waits, the trainer undefeated', began >= 0 && (await pairState(A)) === 'nil' && (await flag(A, T.flag)) === 0, `${began} frames; flag ${await flag(A, T.flag)}`);
      const back = await fight(d, [B, C]);
      t.check('(3) B and C win and both return to the world', back, `B ${posStr(await pos(B))} C ${posStr(await pos(C))}`);
      const got = await d.until(async () => (await flag(A, T.flag)) === 1, { max: 600 });
      t.check('(3) A takes the result as a stand-in: the trainer is defeated in its game', got >= 0, `flag ${await flag(A, T.flag)}`);
      await d.step(300);
      t.check('(3) A\'s script goes on and ends cleanly (the world is free, no card)', !(await running(A)) && !(await hasPick(A)), `script ${(await running(A)) ? 'on' : 'off'}`);
    } finally { await d.close(); }
  }

  // ---- (4) the same, the fighters lose
  {
    const d = await start(states, STRONG);
    try {
      const { A, B, C } = d;
      // The reserve (A) lends its Pokémon that can fight to the fighters; with only a fainted one it lends none, and this stays
      // The battle (a lent Pokémon would win it, or a second one would open the party menu that fight() does not drive; trio-reserve-trainer-battle does)
      for (const e of [B, C]) await givePokemon(e, WEAK);
      // A's Pokémon is alive while A walks into the trainer's sight and faints once the card is open: a ROM whose own trainer check
      // does not engage a player with no usable Pokémon (Radical Red: the trainer never starts, with or without the mod) would never
      // challenge a party that is fainted from the start, and the reserve's party is read when the battle begins, not before
      await givePokemon(A, WEAK);
      const open = await openCard(d);
      await A.w16(PLAYER_PARTY + MON.hp, 0);
      t.check('(4) A is challenged: the card is open in the three games', open >= 0, `${open} frames`);
      await pressAll(d, [B, C, A]);
      const began = await d.until(async () => (await pairState(B)) === 'battle' && (await pairState(C)) === 'battle', { max: 1500 });
      t.check('(4) B and C fight (with weak Pokémon)', began >= 0, `${began} frames`);
      const back = await fight(d, [B, C], Math.max(1500, PLACE.pair?.rounds ?? 0));
      t.note(`(4) the fighters ${back ? 'are back in the world' : 'did not return'}`);
      await d.step(300);
      t.check('(4) lost: the trainer stays undefeated in A and its script ends, no card', (await flag(A, T.flag)) === 0 && !(await running(A)) && !(await hasPick(A)),
        `flag ${await flag(A, T.flag)} script ${(await running(A)) ? 'on' : 'off'} pick ${await hasPick(A)}`);
    } finally { await d.close(); }
  }

  // ---- (5) a drop cancels
  {
    const d = await start(states, STRONG);
    try {
      const { A, B, C } = d;
      const open = await openCard(d);
      t.check('(5) A is challenged: the card is open in the three games', open >= 0, `${open} frames`);
      await pressAll(d, [A, B]);
      await C.lua('coop.leave(); return "ok"');
      const gone = await d.until(async () => !(await hasPick(A)) && !(await hasPick(B)), { max: 900 });
      await d.step(120);
      t.check('(5) C drops: the pick is cancelled in A and B, no pair battle, the trainer stays undefeated',
        gone >= 0 && (await pairState(A)) === 'nil' && (await pairState(B)) === 'nil' && (await flag(A, T.flag)) === 0 && !(await running(A)),
        `${gone} frames; A pair ${await pairState(A)} flag ${await flag(A, T.flag)} script ${(await running(A)) ? 'on' : 'off'}`);
    } finally { await d.close(); }
  }

  // ---- (6) the challenged reserve drops while the others fight; the result waits in the queue and comes on rejoin
  {
    const d = await start(states, STRONG);
    try {
      const { A, B, C } = d;
      const open = await openCard(d);
      t.check('(6) A is challenged: the card is open in the three games', open >= 0, `${open} frames`);
      await pressAll(d, [B, C, A]);
      const began = await d.until(async () => (await pairState(B)) === 'battle' && (await pairState(C)) === 'battle', { max: 1500 });
      t.check('(6) B and C fight, A (the challenged one) is the reserve', began >= 0 && (await pairState(A)) === 'nil', `${began} frames`);
      await A.lua('coop.client._may_reconnect = function() return false end; return "ok"');
      d.net.cut(A);
      const gone = await d.until(async () => !(await hasPick(A)), { max: 900 });
      t.check('(6) A drops: its pick is gone, the trainer stays undefeated in its game', gone >= 0 && (await flag(A, T.flag)) === 0, `${gone} frames; flag ${await flag(A, T.flag)}`);
      const back = await fight(d, [B, C]);
      t.check('(6) B and C win while A is away and return to the world', back, `B ${posStr(await pos(B))} C ${posStr(await pos(C))}`);
      await d.step(120);
      t.check('(6) while away A still has the trainer undefeated', (await flag(A, T.flag)) === 0, `flag ${await flag(A, T.flag)}`);
      await A.lua('coop.client._may_reconnect = nil; return "ok"');
      const got = await d.until(async () => (await flag(A, T.flag)) === 1, { max: 2400 });
      t.check('(6) A rejoins and the queued result defeats the trainer in its game', got >= 0, `${got} frames; flag ${await flag(A, T.flag)}`);
    } finally { await d.close(); }
  }
}
