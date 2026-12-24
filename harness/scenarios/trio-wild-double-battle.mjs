// SPDX-License-Identifier: GPL-3.0-or-later

// trio-wild-double-battle: the wild double battle for three. Three emulator hosts in one trio room (seats 0,
// 1, 2); the finder's wild partner is the nearest free seat on its screen, never a triple. (1) A finds, B stands next to it and C
// is in the home town: the double wild battle is A with B (two wild Pokémon, both players), C is not in it and its story waits;
// then each player catches each target in turn (B the left one, A the right one, A the left one, B the right one): the caught
// one goes to the thrower's team, the other's stays. (2) C finds and A stands next to it, B far: the pair is A (link id 0, the
// lower seat) and C; C catches. (3) A alone on the grass (B and C far): the original 1 v 1; then B comes next to A but is "in a
// battle" (a `bb` message, invented setup): again the 1 v 1; the `bb` goes: the double again.
// Invented memory setup (as wild-pair-catch-free): each fighter's strong Pokémon, 1 Master Ball in the thrower's bag, 999 HP for both wild
// Pokémon. Self-contained as trio-world-gates: it builds its hosts from Duo and Emu.
export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { A as SYM, pos, posStr, warpVia, givePokemon, inOverworld, BATTLERS_COUNT, PLAYER_PARTY_COUNT } from '../lib/game.mjs';
import { PLACE, SPECIES, sym } from '../lib/addr.mjs';
import { chooseMove, waitTurn, pairState, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { encounter, last, CAUGHT, DOUBLE, TRAINER, runBy, RAN, route101Done } from './wild-pair-battle.mjs';
import { balls, setHp, nickAndFinish, menuOf, armBall } from './wild-pair-catch-one-rule.mjs';
import { throwAt } from './wild-pair-catch-free.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'TG-TW: the wild double battle for three: the nearest free seat on the screen, catches by each player, busy or far gives the 1 v 1';

const STATUS = SYM.sGlobalScriptContextStatus;
const G = PLACE.grass;
const lua = (e, x) => e.lua(`return tostring(${x})`);
const boxb = async (e, n) => Number(await e.lua(`return coop.client.box:u8("${n}")`));
const running = async (e) => (await e.r8(STATUS)) !== 2;
const synced = async (es) => { for (const e of es) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
const count = (e) => e.r8(PLAYER_PARTY_COUNT);
// the two fighters as a Duo-shaped view: A the lower seat (link id 0, battler 0), B the higher one (battler 2)
// (`all` stays the room's three games: the Duo's own getter would list C twice and never step the seat left out)
export const pairOf = (d, lo, hi) => Object.defineProperty(Object.assign(Object.create(d), { A: lo, B: hi }), 'all', { get: () => d.all });
export const mv = [[GROWL, 40], [TACKLE, 35]];

export async function start(littleroot) {
  const d = await Duo.start({ stateA: littleroot, stateB: littleroot });
  d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
  d.ports.set(d.C, await d.net.portFor(d.C));
  await d.C.load(littleroot);
  await checkpointsOn(d.C);
  await d.C.lua('coop.client:set_rule("dialogue", "either")');
  await d.C.lua('require("lib.partner").APART = false; return "ok"');
  await d.C.lua('require("lib.coop").FOURTH_CARD = false; return "ok"'); // A bench state with no starter, not about the starter
  await d.step(30);
  const { A, B, C } = d;
  await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
  if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
  const code = await lua(A, 'coop.client.room');
  await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
  await d.step(60);
  await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
  if ((await d.until(() => synced(d.all), { max: 1200 })) < 0) throw new Error('the three are not together');
  if ((await lua(A, 'coop.client.trio')) !== 'true') throw new Error('not a trio room');
  // the join's own pauses end before any walk (trio-world-gates)
  const idle = await d.until(async () => { for (const e of d.all) if ((await running(e)) || (await e.r8(SYM.sLockFieldControls)) !== 0) return false; return true; }, { max: 600 });
  if (idle < 0) throw new Error('the three games do not come free after the join');
  await d.step(30);
  for (const e of d.all) await route101Done(e);
  return d;
}
// `e` to the grass spot (x offset dx) from the home town
export const toGrass = (d, e, dx = 0) => warpVia(e, G.group, G.map, G.x + dx, G.y, { adv: (n) => d.step(n) });
export const settle = (d) => d.step(120); // the others' positions reach the finder

// wild-pair-battle's `encounter` with a home tile: each leg goes toward `home` (x), so the walk that ends with the battle never carries the finder
// further from where it started; the four catch cases each begin within a tile of the same place (the drift made B leave A's screen)
async function encounterAt(d, e, home, maxLegs = 150) {
  for (let i = 0; i < maxLegs; i++) {
    const { x } = await pos(e);
    await d.walk(e, x > home ? 'LEFT' : x < home ? 'RIGHT' : i % 2 ? 'LEFT' : 'RIGHT', 4);
    if ((await pairState(e)) !== 'nil' || !(await inOverworld(e))) return i;
  }
  return -1;
}
const only = (n) => !process.env.COOP_P377 || process.env.COOP_P377.split(',').includes(String(n));
export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  if (PLACE.freeCatchWhy) { t.note(`not on this game yet: ${PLACE.freeCatchWhy}`); return; }
  
  const { TREECKO, MUDKIP } = SPECIES;

  // ---- (1) A finds, B near, C far: the double is A with B; each player catches each target
  let d;
  if (only(1)) { d = await start(states.littleroot);
  try {
    const { A, B, C } = d;
    await givePokemon(A, strong(TREECKO, mv)); await givePokemon(B, strong(MUDKIP, mv));
    await armBall(d);
    await toGrass(d, B, -1); await toGrass(d, A, 0);
    const c0 = await pos(C);
    await settle(d);
    const duo = pairOf(d, A, B);
    const cases = [['B', 1], ['A', 3], ['A', 1], ['B', 3]];
    for (const [k, [thr, target]] of cases.entries()) {
      const n = k + 1, e = thr === 'A' ? A : B, o = thr === 'A' ? B : A, b = thr === 'A' ? 0 : 2;
      await balls(e, 1);
      const nE = await count(e), nO = await count(o), nC = await count(C); // outside the battle: inside it the teams hold the partner's Pokémon too
      const legs = await encounterAt(duo, A, G.x);
      const turn = await waitTurn(duo, { max: 3 * 3600 });
      const st = [await pairState(A), await pairState(B), await pairState(C)];
      const flags = await A.r32(SYM.gBattleTypeFlags), nb = await A.r8(BATTLERS_COUNT);
      t.check(`(1.${n}) A's encounter with B near and C far: the double wild battle A with B (two wild Pokémon), C is not in it`,
        legs >= 0 && turn && st[0] === 'battle' && st[1] === 'battle' && st[2] === 'nil' && (flags & DOUBLE) && !(flags & TRAINER) && nb === 4,
        `legs ${legs}; pair ${st.join('/')}; flags ${flags.toString(16)}; battlers ${nb}${turn ? '' : '; ' + await d.diag()}`);
      if (n === 1) {
        const pc = await pos(C);
        t.check('(1.1) the third player waits: its story gate is shut, it is in the world, in the same place and in no pair battle',
          (await boxb(C, 'GATE_CLOSED')) === 1 && (await inOverworld(C)) && pc.x === c0.x && pc.y === c0.y && !(await running(C)),
          `C ${posStr(pc)} gate ${await boxb(C, 'GATE_CLOSED')}`);
        await duo.step(300);
        const fighting = msgRe('note.others_fighting'), told = C.logs.filter((l) => fighting.test(l));
        t.check('(1.1) the third player is told once who is fighting; the two fighters are not', told.length === 1 && !A.hasLog(fighting) && !B.hasLog(fighting), told.join(' | ') || 'no notice');
      }
      await setHp(A, 1, 999); await setHp(A, 3, 999);
      let th;
      if (thr === 'B') {
        await chooseMove(duo, A, 0, 0);
        await d.until(() => menuOf(B, 2), { max: 3 * 3600 });
        th = await throwAt(duo, B, 2, target);
      } else {
        th = await throwAt(duo, A, 0, target);
        await d.until(() => menuOf(B, 2), { max: 3 * 3600 });
        await chooseMove(duo, B, 2, 0);
      }
      const fin = await nickAndFinish(duo, e);
      const r = [await last(A), await last(B)];
      t.check(`(1.${n}) ${thr} catches the ${target === 1 ? 'left' : 'right'} wild Pokémon: "caught" in both, in ${thr}'s team (+1), not in the other's or C's`,
        th.ok && th.chosen === target && r[0] === CAUGHT && r[1] === CAUGHT && (await count(e)) === nE + 1 && (await count(o)) === nO && (await count(C)) === nC,
        `${JSON.stringify(th)}; result ${r.join('/')}; before ${nE}/${nO}/${nC}; teams ${await count(A)}/${await count(B)}/${await count(C)}; ${JSON.stringify(fin)}`);
      await d.step(120);
    }
  } finally { await d.close(); } }

  // ---- (2) C finds, A near, B far: the pair is A (link id 0) with C
  if (only(2)) { d = await start(states.littleroot);
  try {
    const { A, B, C } = d;
    await givePokemon(A, strong(TREECKO, mv)); await givePokemon(C, strong(MUDKIP, mv));
    await armBall(d);
    await toGrass(d, A, -1); await toGrass(d, C, 0);
    await settle(d);
    const duo = pairOf(d, A, C);
    await balls(C, 1); const nC = await count(C), nA = await count(A); // outside the battle
    const legs = await encounter(duo, C);
    const turn = await waitTurn(duo, { max: 3 * 3600 });
    const st = [await pairState(A), await pairState(B), await pairState(C)];
    const flags = await A.r32(SYM.gBattleTypeFlags);
    t.check('(2) C finds with A near and B far: the double wild battle is A (the lower seat, the master) with C; B is not in it',
      legs >= 0 && turn && st[0] === 'battle' && st[2] === 'battle' && st[1] === 'nil' && (flags & DOUBLE) && (await lua(A, 'coop.client.is_host')) === 'true',
      `legs ${legs}; pair ${st.join('/')}; flags ${flags.toString(16)}${turn ? '' : '; ' + await d.diag()}`);
    await setHp(A, 1, 999); await setHp(A, 3, 999);
    await chooseMove(duo, A, 0, 0);
    await d.until(() => menuOf(C, 2), { max: 3 * 3600 });
    const th = await throwAt(duo, C, 2, 1);
    const fin = await nickAndFinish(duo, C);
    await d.step(240);
    const r = [await last(A), await last(C)];
    t.check('(2) C catches the left wild Pokémon: "caught" in both, in C\'s team (+1), not in A\'s', th.ok && r[0] === CAUGHT && r[1] === CAUGHT
      && (await count(C)) === nC + 1 && (await count(A)) === nA, `${JSON.stringify(th)}; result ${r.join('/')}; teams ${await count(A)}/${await count(B)}/${await count(C)}; ${JSON.stringify(fin)}`);
  } finally { await d.close(); } }

  // ---- (3) far and busy give the 1 v 1
  if (only(3)) { d = await start(states.littleroot);
  try {
    const { A, B, C } = d;
    await givePokemon(A, strong(TREECKO, mv)); await givePokemon(B, strong(MUDKIP, mv));
    await armBall(d);
    await toGrass(d, A, 0);
    await settle(d);
    const single = async (what) => {
      const legs = await encounterAt(d, A, G.x);
      await d.step(120);
      const flags = await A.r32(SYM.gBattleTypeFlags), nb = await A.r8(BATTLERS_COUNT);
      const st = [await pairState(A), await pairState(B), await pairState(C)];
      t.check(`(3) ${what}: the original 1 v 1 (one wild Pokémon, no pair battle anywhere)`,
        legs >= 0 && !(await inOverworld(A)) && !(flags & DOUBLE) && nb === 2 && st.every((s) => s === 'nil') && (await inOverworld(B)),
        `legs ${legs}; flags ${flags.toString(16)}; battlers ${nb}; pair ${st.join('/')}`);
      for (let i = 0; i < 40 && !(await inOverworld(A)); i++) { // RUN: a wild Pokémon of level 2-5 never stops a level 50
        if (await menuOf(A, 0)) await A.w8(sym('gActionSelectionCursor'), 3);
        await A.keys(KEY.A); await d.step(4); await A.keys(0); await d.step(30); // the text, then the menu's RUN
      }
      await d.step(120);
      return inOverworld(A);
    };
    const ran1 = await single('B and C far (on the home map)');
    t.check('(3) A is back in the world after running', ran1, '');
    await toGrass(d, B, -1);
    await settle(d);
    await A.lua('coop.client:_handle({ t = "bb", on = true, with = 2, from = 1 }); return "ok"');
    const ran2 = await single('B near but in a battle (bb)');
    t.check('(3) A is back in the world after running (busy partner)', ran2, '');
    await A.lua('coop.client:_handle({ t = "bb", on = false, from = 1 }); return "ok"');
    await d.step(60);
    const duo = pairOf(d, A, B);
    const legs = await encounterAt(duo, A, G.x);
    const turn = await waitTurn(duo, { max: 3 * 3600 });
    t.check('(3) the busy mark gone, the double again: A with B', legs >= 0 && turn && (await pairState(A)) === 'battle' && (await pairState(B)) === 'battle',
      `legs ${legs}${turn ? '' : '; ' + await d.diag()}`);
    const out = await runBy(duo, B, 2);
    t.check('(3) B runs and both are back in the world', out >= 0 && (await last(A)) === RAN, `rounds ${out}`);
  } finally { await d.close(); } }
}
