// SPDX-License-Identifier: GPL-3.0-or-later

// trio-wild-reset: three players, two of them (A, who runs it, and B) in a wild double battle, the third (C) on another map. One of
// the three resets its console without saving and picks CONTINUE. (1) A resets mid-battle; (2) B resets mid-battle; (3) C resets
// with the battle on, then A and B run; (4) B has just caught a wild one (named, back in the field) and resets before any save;
// (5) the same catch, but C resets. The pair's rule for a reset without saving: the other two go back to the last joint save.
// Pass = the three are together again at that save, nobody locked and each can walk, each party is the one of that save (the caught
// one is in nobody's, no Pokémon twice), and (in 1 and 4) a second wild double battle starts and ends.
// Invented memory setup, as trio-wild-double-battle. Single sections: COOP_TWR=1,2,3,4,5
import { A as SYM, givePokemon, inOverworld, cb2, pos, posStr, PLAYER_PARTY, PLAYER_PARTY_COUNT, MON } from '../lib/game.mjs';
import { PLACE, SPECIES, sym, titleCb2 } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { chooseMove, waitTurn, tap, pairState, strong, inMain } from './pair-battle-switches.mjs';
import { last, CAUGHT, RUN_AT, runBy } from './wild-pair-battle.mjs';
import { balls, setHp, menuOf, armBall, nickAndFinish } from './wild-pair-catch-one-rule.mjs';
import { throwAt } from './wild-pair-catch-free.mjs';
import { start, toGrass, settle, pairOf, mv } from './trio-wild-double-battle.mjs';
import { lua, joint, free, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { step, UI } from './pair-trade.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'trio: one of the three resets around a wild double battle: all back at the joint save, nobody locked, nothing twice';
export const unlocked = true;

const synced = async (d) => { for (const e of d.all) if ((await lua(e, 'coop.client:_synced()')) !== 'true') return false; return true; };
// the box part of each party Pokémon, as it is in memory
const party = async (e) => {
  const out = [];
  for (let i = 0; i < (await e.r8(PLAYER_PARTY_COUNT)); i++) out.push((await e.rr(PLAYER_PARTY + i * MON.bytes, 80)).toString('hex'));
  return out;
};
const pidOf = (m) => m.slice(0, 8);
// personality:species (readable for the given ones, which are not encrypted and have personality 0)
const pids = (l) => l.map((m) => `${pidOf(m)}:${m.slice(MON.species * 2, MON.species * 2 + 4)}`).join('+');
const state = async (e) => `${e.name} ${posStr(await pos(e))} ow ${await inOverworld(e)} cb2 ${(await cb2(e)).toString(16)} pair ${await pairState(e)}`
  + ` lock ${await e.r8(SYM.sLockFieldControls)} script ${await e.r8(SYM.sGlobalScriptContextStatus)} n ${await e.r8(PLAYER_PARTY_COUNT)} joint ${await joint(e)}`
  + ` synced ${await lua(e, 'coop.client:_synced()')} reload ${await lua(e, 'coop.client.must_reload')} ui ${(await step(e))?.ui}`;
const logs = (d, from) => d.all.map((e, i) => `${e.name}: ${e.logs.slice(from[i]).filter((l) => !/^(@@|__EVAL)/.test(l)).slice(-8).join(' | ').slice(0, 700)}`);
const home = () => PLACE.grass.x;

// `duo.A` walks on the grass until the wild double battle is at its first turn
async function battle(d, duo) {
  const lo = duo.A;
  for (let i = 0; i < 150; i++) {
    const { x } = await pos(lo);
    await d.walk(lo, x > home() ? 'LEFT' : x < home() ? 'RIGHT' : i % 2 ? 'LEFT' : 'RIGHT', 4);
    if ((await pairState(lo)) !== 'nil' || !(await inOverworld(lo))) break;
  }
  const turn = await waitTurn(duo, { max: 3 * 3600 });
  return turn && (await pairState(duo.A)) === 'battle' && (await pairState(duo.B)) === 'battle';
}

// one step and back; a wild battle the step starts is run from
async function walks(d, duo, e) {
  const from = await pos(e);
  const back = { LEFT: 'RIGHT', RIGHT: 'LEFT', DOWN: 'UP', UP: 'DOWN' };
  for (const dir of ['LEFT', 'RIGHT', 'DOWN', 'UP']) {
    await d.walk(e, dir, 1);
    await d.step(30);
    const to = await pos(e);
    if (to.map === from.map && to.x === from.x && to.y === from.y) continue;
    if ((await pairState(e)) === 'nil' && (await inOverworld(e))) await d.walk(e, back[dir], 1);
    await d.step(60);
    if ((await pairState(duo.A)) !== 'nil' || !(await inOverworld(duo.A))) { await waitTurn(duo, { max: 3 * 3600 }); await runBy(duo, duo.A, 0); }
    return true;
  }
  return false;
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; }
  if (PLACE.freeCatchWhy) { t.note(`not on this game yet: ${PLACE.freeCatchWhy}`); return; }
  const want = (n) => !process.env.COOP_TWR || process.env.COOP_TWR.split(',').includes(String(n));
  // gone: who resets; caught: after B's catch; again: a second battle is played afterwards
  const runs = [{ n: 1, gone: 'A', again: true }, { n: 2, gone: 'B' }, { n: 3, gone: 'C' }, { n: 4, gone: 'B', caught: true, again: true }, { n: 5, gone: 'C', caught: true }];
  for (const run of runs) if (want(run.n)) await section(t, states, run);
}

async function section(t, states, { n, gone: name, caught, again }) {
  const d = await start(states.littleroot);
  try {
    const { A, B, C } = d, duo = pairOf(d, A, B), gone = d[name], others = d.all.filter((e) => e !== gone);
    await givePokemon(A, strong(SPECIES.TREECKO, mv));
    await givePokemon(B, strong(SPECIES.MUDKIP, mv));
    await givePokemon(C, strong(SPECIES.TORCHIC, mv));
    await armBall(duo);
    await toGrass(d, B, -1); await toGrass(d, A, 0);
    await settle(d);
    await balls(B, 1);
    await d.until(() => synced(d), { max: 1200 });
    const saved = await saveFromMenu(d, A);
    await d.until(() => synced(d), { max: 1200 });
    await d.step(120);
    const n0 = await joint(A), mine = await Promise.all(d.all.map(party));
    t.check(`(${n}) joint save before the battle (precondition)`, saved.frames >= 0 && (await joint(B)) === n0 && (await joint(C)) === n0,
      `${saved.frames} frames; joint ${await Promise.all(d.all.map(joint))}; parties ${mine.map(pids)}`);

    const on = await battle(d, duo);
    t.check(`(${n}) A and B in a wild double battle, C on another map and not in it (precondition)`,
      on && (await pairState(C)) === 'nil' && (await pos(C)).map !== (await pos(A)).map, on ? '' : await d.diag());
    if (!on) return;

    let wild = null;
    if (caught) {
      await setHp(A, 1, 999); await setHp(A, 3, 999);
      await chooseMove(duo, A, 0, 0);
      await d.until(() => menuOf(B, 2), { max: 3 * 3600 });
      const th = await throwAt(duo, B, 2, 1);
      const fin = await nickAndFinish(duo, B);
      const got = await party(B);
      wild = got.length === mine[1].length + 1 ? pidOf(got[got.length - 1]) : null;
      t.check(`(${n}) B catches one, names it and both are back in the field, no save since (precondition)`,
        th.ok && fin.naming && wild !== null && (await last(B)) === CAUGHT && (await inOverworld(A)) && (await inOverworld(B)) && (await joint(B)) === n0,
        `throw ${JSON.stringify(th)}; naming ${fin.naming}; B's party ${pids(got)}; result ${await last(B)}; joint ${await joint(B)}`);
    }

    const from = d.all.map((e) => e.logs.length);
    await gone.reset();
    const back = await continueGame(d, gone);
    t.check(`(${n}) ${name} resets and picks CONTINUE: in the world, in no battle`, back >= 0 && (await pairState(gone)) === 'nil', `${back} frames; ${await state(gone)}`);
    if (n === 3) { // the battle goes on without C: A and B run
      await d.step(300);
      const during = await Promise.all([A, B].map(async (e) => `${e.name} pair ${await pairState(e)} reload ${await lua(e, 'coop.client.must_reload')}`));
      const rounds = await runBy(duo, A, 0);
      t.check(`(${n}) A and B run from their battle`, rounds >= 0, `rounds ${rounds}; before running ${during}; ${await state(A)}; ${await state(B)}`);
    }

    // what the players of the other games do: A on every text, run from a battle still on, CONTINUE at the title
    // a game may go back inside another one's CONTINUE: what tells it did is its own notice, not the title screen seen here
    const goesBack = msgRe('note.cp_peer_back');
    const went = () => others.filter((e) => e.hasLog(goesBack, from[d.all.indexOf(e)]));
    const said = new Map(), cursor = sym('gActionSelectionCursor');
    let f = 0, calm = 0;
    const act = async (e) => {
      if ((await cb2(e)) === titleCb2) { await continueGame(d, e); return; }
      if (f - (said.get(e) ?? -100) < 8) return;
      if (await inMain(e)) {
        const at = f % 400 < 300 ? RUN_AT : 0; // RUN; now and then FIGHT, for a game whose RUN is refused
        for (const b of [0, 2]) await e.w8(cursor + b, at);
        said.set(e, f); await tap(d, e, KEY.A, 4);
        return;
      }
      const s = await step(e);
      if (s && [UI.SAY, UI.ASK, UI.SCENE].includes(s.ui)) { said.set(e, f); await tap(d, e, KEY.A, 4); }
    };
    const met = await d.until(async () => {
      f += 1;
      for (const e of d.all) await act(e);
      let ok = went().length === others.length && (await synced(d));
      for (const e of d.all) ok = ok && (await free(e)) && (await pairState(e)) === 'nil' && (await joint(e)) === n0;
      calm = ok ? calm + 1 : 0;
      return calm > 20;
    }, { max: 15000 });
    await d.step(300);
    const states3 = [];
    for (const e of d.all) states3.push(await state(e));
    t.check(`(${n}) the other two go back to the joint save and the three are together again`, met >= 0 && (await synced(d)),
      `${met} frames; went back: ${went().map((e) => e.name)}; ${states3.join(' | ')}`);
    if (met < 0) { for (const l of logs(d, from)) t.note(l); return; }

    const now = await Promise.all(d.all.map(party)), all = now.flat();
    t.check(`(${n}) each party is the one of the joint save, no Pokémon twice${wild ? ', the caught one in nobody\'s' : ''}`,
      now.every((p, i) => p.join() === mine[i].join()) && new Set(all).size === all.length && !(wild && all.some((m) => pidOf(m) === wild)),
      `saved ${mine.map(pids)}; now ${now.map(pids)}${wild ? `; caught ${wild}` : ''}`);
    const moved = [];
    for (const e of d.all) moved.push(await walks(d, duo, e));
    await d.step(60);
    let locked = 0;
    for (const e of d.all) if (!(await free(e)) || (await pairState(e)) !== 'nil') locked += 1;
    t.check(`(${n}) nobody is locked and each can walk`, moved.every(Boolean) && locked === 0, `walked ${moved}; locked ${locked}`);

    if (!again) return;
    await settle(d);
    await d.until(() => synced(d), { max: 1200 });
    const second = await battle(d, duo);
    const rounds = second ? await runBy(duo, A, 0) : -1;
    await d.step(600);
    let ok = second && rounds >= 0 && (await synced(d));
    for (const e of d.all) ok = ok && (await free(e)) && (await pairState(e)) === 'nil';
    const after = [];
    for (const e of d.all) after.push(await state(e));
    t.check(`(${n}) a second wild double battle starts and ends, the three free and together`, ok, `started ${second}; run rounds ${rounds}; ${after.join(' | ')}`);
    if (!ok) for (const l of logs(d, from)) t.note(l);
  } finally { await d.close(); }
}
