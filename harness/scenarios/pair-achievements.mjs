// SPDX-License-Identifier: GPL-3.0-or-later

// pair-achievements: the pair achievements of lib/achieve.lua in a real room. Each host unlocks by
// itself from what it saw (a pair battle won, a trade, a gift) and the two hosts exchange a clean/assisted bit in one message ("ac",
// docs/protocol.md): a pair unlock is clean on both, or assisted on both when either save has had cheat mode on.
//   (1) a route pair battle won: coop_first_pair_win unlocks on both hosts, clean, the host with seat 1 and the guest with seat 2;
//       each host holds the other's bit (x.pc = 0). The quiet case: the guest leaves the room, the host is told of a gift (the bench
//       calls the note), and the pair entry does not fire.
//   (2) the guest has had cheat mode on before a pair win: coop_first_pair_win is assisted on both hosts.
//   (3) a trade and then a gift of an item (pair-trade and pair-gifts's menus): the trade is clean on both; the HOST turns cheat mode on and the
//       gift unlocks assisted on both.
//   (4) a leader battle won as a pair (leader-alone-vs-pair's: the 4-Pokémon leader, alone against the two): coop_badge_pair on both, clean.
// Invented memory setup: each player's own level 50 Pokémon for the battles (as run-record-hard-badge), the test warp to the leader's gym (as leader-alone-vs-pair),
// the parties and the Potions written by the bench for the trade and the gift (as pair-trade and pair-gifts), the cheat mode written into the
// save's var by the bench (the cheat menu's own mark), and the note of the quiet case.
// Single sections: COOP_P320=1,2,3,4
//   COOP_ROM=<base> [COOP_PATCH=<hack>] COOP_BENCH_UNLOCK=<id> COOP_LOCAL=.local-<id> node harness/run.mjs pair-achievements
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, givePokemon, giveOwn, warpVia, bagCount } from '../lib/game.mjs';
import { startBattle, strong, fightToEnd, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { tradeDuo, talk, drive, last as tradeLast, settled, setPocket, ITEM, SHINY, ZIG, FILLER } from './pair-trade.mjs';
import { PLACE, REC } from '../lib/addr.mjs';

export const title = 'pair achievements: a pair win, a leader, a trade and a gift unlock on both hosts; cheat mode on either side makes them assisted on both';
export const unlocked = true;
export function skip() {
  return undefined;
}

const want = (n) => !process.env.COOP_P320 || process.env.COOP_P320.split(',').includes(String(n));
const lua = (e, x) => e.lua(`return tostring(${x})`);
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');

// the portal's choice to see the achievements, the unlock events of a host, the partner's bit it holds, the cheat mode of its save
const ASK = (e) => e.lua('coop.extras({ ac = true }); return "ok"');
const events = async (e) => {
  const v = JSON.parse(await e.lua('local x = coop.client.x; local v = x.ach and x.ach:view(); return require("lib.json").encode(v and v.ev or {})'));
  return Array.isArray(v) ? v : [];
};
const unlockOf = async (e, id) => (await events(e)).find((x) => x.id === id);
const bitOf = (e) => lua(e, 'coop.client.x.pc');
const CHEAT = (e) => e.lua('local c = coop.client; local ch = require("lib.cheats"); c.save:write_var(ch.VAR, ch.mark(c.save:var(ch.VAR), 1)); return "ok"');
// both hosts show the unlock (up to max frames)
const bothUnlock = async (d, id, max = 900) => {
  const at = await d.until(async () => (await unlockOf(d.A, id)) && (await unlockOf(d.B, id)), { max });
  return { at, a: await unlockOf(d.A, id), b: await unlockOf(d.B, id) };
};
const tag = (u) => (u ? (u.as === 1 ? 'assisted' : 'clean') : 'none');
const quiet = async (d) => (await inOverworld(d.A)) && (await inOverworld(d.B)) && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil';

// each player's own strong level 50 Pokémon (as run-record-hard-badge): Radical Red's route pair needs them to be fought
const strongOnes = async (d) => {
  await giveOwn(d.A, strong(PLACE.evolve.from, [[GROWL, 40], [TACKLE, 35]]));
  await giveOwn(d.B, strong(PLACE.evolveB.from, [[GROWL, 40], [TACKLE, 35]]));
};

// leader-alone-vs-pair's leader battle as a pair, from wherever the pair stands: warp to his gym, talk, press A until it is over
async function leaderBattle(d) {
  const BIG = PLACE.big, WATTSON = BIG.id;
  const strongMon = { level: 50, exp: 117360, hp: 200, stat: 300, moves: BIG.moves ?? [[33, 35]], ...BIG.strong }, give = BIG.mon ? giveOwn : givePokemon;
  await give(d.A, { ...strongMon, species: 277, ...BIG.mon });
  await give(d.B, { ...strongMon, species: 283, ...BIG.mon });
  await warpVia(d.B, BIG.group, BIG.map, BIG.b[0], BIG.b[1], { adv: (n) => d.step(n) });
  const fromA = d.A.logs.length;
  await warpVia(d.A, BIG.group, BIG.map, BIG.a[0], BIG.a[1], { adv: (n) => d.step(n) });
  if (PLACE.moneyRoom) for (const e of [d.A, d.B]) await e.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`);
  const facing = async () => (await d.A.r8(A.gObjectEvents + (await d.A.r8(A.gPlayerAvatar + 5)) * 0x24 + 0x18)) & 15;
  for (let i = 0; i < 10; i++) { await d.A.press(KEY.UP, 4, 4); await d.step(20); if ((await facing()) === 2) break; }
  const both = async () => { if (BIG.lockStep && (await pairState(d.B)) === 'nil') await d.B.press(KEY.A, 4, 4); };
  for (let i = 0; i < 60 && !d.A.hasLog(/trainer battle/, fromA); i++) { await d.A.press(KEY.A, 4, 4); await both(); await d.step(14); }
  const started = d.A.hasLog(new RegExp(`trainer battle ${WATTSON}: pair battle`), fromA);
  await d.until(async () => { await both(); return (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle'; }, { max: 1200 });
  let n = 0;
  for (; n < (BIG.rounds ?? 1500); n++) {
    const free = async (x) => (await inOverworld(x)) && (await x.r8(A.sGlobalScriptContextStatus)) === 2 && (await x.r8(A.sLockFieldControls)) === 0;
    const fa = await free(d.A), fb = await free(d.B);
    if (fa && fb && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
    if (!fa) await d.A.keys(KEY.A);
    if (!fb) await d.B.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  await d.step(60);
  // the battle's outcome on A (lib/coop.lua's last_pair: 1 won, 2 lost), so a lost battle reads as one and not as a slow one
  const outcome = await d.A.lua('local r = coop.client.last_pair; return r and tostring(r.outcome) or "nil"');
  return { started, n, outcome };
}

export default async function (t, states) {
  if (want(1)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await d.step(60);
      for (const e of [d.A, d.B]) await ASK(e);
      const got = await d.until(async () => (await bitOf(d.A)) === '0' && (await bitOf(d.B)) === '0', { max: 600 });
      t.check('(1) each host holds the other\'s bit (clean) once the portal asks', got >= 0, `${got} frames; A ${await bitOf(d.A)} B ${await bitOf(d.B)}`);
      await strongOnes(d);
      const turn = await startBattle(d);
      await fightToEnd(d, { max: 1500 });
      const r = await bothUnlock(d, 'coop_first_pair_win');
      t.check('(1) a route pair battle won: coop_first_pair_win on both hosts, clean, seats 1 (host) and 2 (guest)',
        turn && r.at >= 0 && tag(r.a) === 'clean' && tag(r.b) === 'clean' && r.a.seat === 1 && r.b.seat === 2,
        `turn ${turn}; ${r.at} frames; A ${tag(r.a)} ${JSON.stringify(r.a)} B ${tag(r.b)} ${JSON.stringify(r.b)}; err ${await lua(d.A, 'coop.client.x.ach_err')} ${await lua(d.B, 'coop.client.x.ach_err')}`);
      // not a leader: the badge entry stays quiet
      t.check('(1) a route trainer is not a leader: coop_badge_pair did not fire', !(await unlockOf(d.A, 'coop_badge_pair')) && !(await unlockOf(d.B, 'coop_badge_pair')),
        JSON.stringify((await events(d.A)).map((x) => x.id)));

      // the quiet case: out of the room the pair entry does not fire
      await d.B.lua('coop.leave(); return "ok"');
      await d.until(async () => (await lua(d.A, 'coop.client:_partner_ok()')) === 'false', { max: 600 });
      await d.A.lua('coop.client:_x_note("gift"); return "ok"');
      await d.step(180);
      t.check('(1) quiet case, out of a room: a noted gift fires no pair entry', !(await unlockOf(d.A, 'coop_first_gift')), JSON.stringify((await events(d.A)).map((x) => x.id)));
    } finally { await d.close(); }
  }

  if (want(2)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await d.step(60);
      for (const e of [d.A, d.B]) await ASK(e);
      await d.until(async () => (await bitOf(d.A)) === '0' && (await bitOf(d.B)) === '0', { max: 600 });
      await CHEAT(d.B); // the guest's save has had cheat mode on (the join merge would copy the var into the host's save: after it)
      const got = await d.until(async () => (await bitOf(d.A)) === '1' && (await bitOf(d.B)) === '0', { max: 600 });
      t.check('(2) the host learns that the guest cheated (bit 1) and the guest that the host is clean (bit 0)', got >= 0, `${got} frames; A holds ${await bitOf(d.A)} B holds ${await bitOf(d.B)}`);
      await strongOnes(d);
      const turn = await startBattle(d);
      await fightToEnd(d, { max: 1500 });
      const r = await bothUnlock(d, 'coop_first_pair_win');
      t.check('(2) a pair win with cheat mode on the guest\'s side: coop_first_pair_win assisted on BOTH hosts',
        turn && r.at >= 0 && tag(r.a) === 'assisted' && tag(r.b) === 'assisted', `turn ${turn}; ${r.at} frames; A ${tag(r.a)} B ${tag(r.b)}`);
    } finally { await d.close(); }
  }

  if (want(3)) {
    const d = await tradeDuo(states, [SHINY, FILLER(1)], [ZIG, FILLER(2)], async (x) => {
      await setPocket(x.A, [[ITEM.POTION, 3]]);
      await setPocket(x.B, []);
    });
    try {
      for (const e of [d.A, d.B]) await ASK(e);
      await d.step(120);
      const bits = [await bitOf(d.A), await bitOf(d.B)];
      let started = await talk(d);
      let used = await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]));
      await settled(d);
      const tr = await bothUnlock(d, 'coop_first_trade');
      t.check('(3) a trade completes: coop_first_trade on both hosts, clean (both bits 0)',
        started && used >= 0 && bits.every((b) => b === '0') && tr.at >= 0 && tag(tr.a) === 'clean' && tag(tr.b) === 'clean',
        `start ${started}, ${used} frames; bits ${bits}; ${tr.at} frames; A ${tag(tr.a)} B ${tag(tr.b)}; ${await tradeLast(d.A)} / ${await tradeLast(d.B)}`);
      // the HOST turns cheat mode on, then gives an item: assisted on both
      await CHEAT(d.A);
      await d.until(async () => (await bitOf(d.B)) === '1', { max: 600 });
      started = await talk(d);
      used = await drive(d, new Map([[d.A, { menu: 2 }], [d.B, { ask: [true] }]]));
      await settled(d);
      const gf = await bothUnlock(d, 'coop_first_gift');
      const n = [await bagCount(d.A, ITEM.POTION), await bagCount(d.B, ITEM.POTION)];
      t.check('(3) the host has cheat mode on and gives an item: coop_first_gift assisted on BOTH hosts (host and guest are equal)',
        started && used >= 0 && n[0] === 2 && n[1] === 1 && gf.at >= 0 && tag(gf.a) === 'assisted' && tag(gf.b) === 'assisted',
        `start ${started}, ${used} frames; potions A ${n[0]} B ${n[1]}; ${gf.at} frames; A ${tag(gf.a)} B ${tag(gf.b)}; ${await tradeLast(d.A)} / ${await tradeLast(d.B)}`);
    } finally { await d.close(); }
  }

  if (want(4)) {
    if (PLACE.bigWhy) { t.note(`the leader battle is not on this game yet: ${PLACE.bigWhy}`); return; }
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await d.step(60);
      for (const e of [d.A, d.B]) await ASK(e);
      await d.until(async () => (await bitOf(d.A)) === '0' && (await bitOf(d.B)) === '0', { max: 600 });
      const lb = await leaderBattle(d);
      const l = await bothUnlock(d, 'coop_badge_pair');
      t.check(`(4) ${PLACE.big.name} (a leader) won as a pair: coop_badge_pair on both hosts, clean`,
        lb.started && l.at >= 0 && tag(l.a) === 'clean' && tag(l.b) === 'clean',
        `started ${lb.started}, ${lb.n} presses, outcome ${lb.outcome}; ${l.at} frames; A ${tag(l.a)} B ${tag(l.b)}; ids ${JSON.stringify((await events(d.A)).map((x) => x.id))}`);
    } finally { await d.close(); }
  }
}
