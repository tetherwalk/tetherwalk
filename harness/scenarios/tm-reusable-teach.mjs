// SPDX-License-Identifier: GPL-3.0-or-later
// The rule "TMs are not used up" (tm_reusable) with a TM taught from the bag, the way a player does it: both games, a free
// move slot and a full one, with the teaching animation read to its end with A. FireRed and LeafGreen remove the TM in the
// animation's own callbacks; B cuts the animation short and takes another path, checked apart.
// Then the ways the rule gets there: set by the host before the two connect; asked for by the guest and not answered, refused or
// accepted (tm_reusable is a shared setting: the host's word is enough, the guest's waits for the host's); the connection lost
// afterwards. COOP_CASE=off,free,full,skip,before,asked,refused,accepted,drop picks cases.
// COOP_CASE=b (only when named): one B press at each point of the lesson, and B alone for the rest of it, for a player told to
// "press B" on a version whose rule does not reach this lesson. COOP_B runs the points with that text in their name. It notes what each point leaves (moves and TM) and checks that none loses anything: the game
// is free again, the old moves stay or one of them gives way to the new one, and a TM that taught nothing is still in the bag.
import { Duo } from '../lib/duo.mjs';
import { REC, sym } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { givePokemon, giveItem, bagCount, setRule, cb2, inOverworld, PLAYER_PARTY } from '../lib/game.mjs';

export const title = 'reusable TMs: a TM taught from the bag stays, for either player';

const TM06 = 294, TM_CASE = 364, TOXIC = 92, FREE = [[33, 35], [45, 40]], FULL = [[33, 35], [45, 40], [43, 30], [39, 30]];
const FRLG = /^bp[rg]/.test(REC.id); // TMs in the TM Case (a key item) there, in a bag pocket of their own in Emerald
const PARTY_RUN = sym('CB2_UpdatePartyMenu') | 1;

const tap = async (d, e, key, wait = 40) => { await e.keys(key); await d.step(4); await e.keys(0); await d.step(wait); };
const movesOf = async (e) => { const b = await e.rr(PLAYER_PARTY + 44, 8); return [0, 2, 4, 6].map((o) => b.readUInt16LE(o)); };

// Teaches TM06 to the lead from the bag, by key presses. Returns { moves, tms } as the game has them afterwards
// bAt: B that many frames after the press that starts the lesson; bAsk: B at "delete a move?"; bList: B on the list of moves;
// bEvery: from there on only B, pressed again every so many frames until the game is free
async function teach(d, e, moves, { skip = false, bAt = null, bAsk = false, bList = false, bEvery = 0 } = {}) {
  await givePokemon(e, { level: 20, moves });
  await giveItem(e, TM06, 1);
  if (FRLG) await giveItem(e, TM_CASE, 1);
  await tap(d, e, KEY.START, 60); await tap(d, e, KEY.A, 100);
  for (let i = 0; i < (FRLG ? 1 : 2); i++) await tap(d, e, KEY.RIGHT, 60);
  for (let i = 0; i < 12 && (await cb2(e)) !== PARTY_RUN; i++) await tap(d, e, KEY.A, 90);
  if ((await cb2(e)) !== PARTY_RUN) throw new Error('the party screen never opened');
  await d.step(30);
  await tap(d, e, KEY.A, 20);
  if (bAsk) { await d.step(120); await tap(d, e, KEY.A, 150); await tap(d, e, KEY.A, 150); await tap(d, e, KEY.B, 150); }
  else if (moves.length === 4) { // "delete a move?": yes, then the first one on the summary screen
    for (let i = 0; i < 12 && (await cb2(e)) === PARTY_RUN; i++) await tap(d, e, KEY.A, 90);
    // the summary screen takes long to set up (FireRed: some 1300 frames of black, with and without the mod)
    await d.step(100);
    const setup = await cb2(e);
    for (let i = 0; i < 40 && (await cb2(e)) === setup; i++) await d.step(60);
    await d.step(60);
    await tap(d, e, bList ? KEY.B : KEY.A, 20);
  }
  if (bAt !== null) { await d.step(bAt); await tap(d, e, KEY.B, bEvery || 200); }
  else await d.step(400);
  if (skip) await tap(d, e, KEY.B, 200); // FireRed, LeafGreen: B cuts the animation short and the party screen says the rest
  // read on with A (the animation and its messages wait for it), then back out with B. An A too many at the end only
  // offers the same move again, which the Pokémon already knows
  // after a refusal one A answers "stop trying to teach?" with yes; further ones would start the lesson again
  for (let i = 0; bEvery && i < 150 && !(await inOverworld(e)); i++) await tap(d, e, KEY.B, bEvery);
  for (let i = 0; !bEvery && i < (bAsk || bList ? 2 : 9); i++) await tap(d, e, KEY.A, 150);
  // B answers "no" to "stop trying to teach?", so after a refusal an A is pressed now and then
  for (let i = 0; !bEvery && i < (bAsk || bList ? 40 : 14) && !(await inOverworld(e)); i++) await tap(d, e, (bAsk || bList) && i % 3 === 2 ? KEY.A : KEY.B, 90);
  return { moves: await movesOf(e), tms: await bagCount(e, TM06), free: await inOverworld(e) };
}

async function bPoints(t, states) {
  const only = process.env.COOP_B; // a substring of the labels, to run some points alone
  const points = [['at "delete a move?"', { bAsk: true }, FULL], ['on the list of moves', { bList: true }, FULL],
    ...[15, 40, 90, 150, 300].flatMap((n) => [[`only, every ${n} frames after the move to forget`, { bAt: 30, bEvery: n }, FULL],
      [`only, every ${n} frames after the Pokemon, free slot`, { bAt: 30, bEvery: n }, FREE]]),
    ...[0, 10, 30, 60, 100, 150, 200, 300, 450, 600, 900].flatMap((n) => [[`${n} frames after the move to forget`, { bAt: n }, FULL],
      [`${n} frames after the Pokemon, free slot`, { bAt: n }, FREE]])];
  for (const [label, opts, moves] of points.filter(([label]) => !only || label.includes(only))) {
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await setRule(d, 'tm_reusable', true);
      await d.step(60);
      const r = await teach(d, d.B, moves, opts);
      const learned = r.moves.includes(TOXIC), kept = moves.filter((m) => r.moves.includes(m[0])).length;
      const sound = r.free && (learned ? kept === (moves.length === 4 ? 3 : moves.length) : kept === moves.length && r.tms === 1);
      t.check(`B ${label}: nothing is lost`, sound, `learned ${learned}; TM06 in the bag ${r.tms}; moves ${r.moves.join(',')}; game free ${r.free}`);
    } finally { await d.close(); }
  }
}

const ruleIn = (e) => e.lua('return tostring(coop.client:_rules().tm_reusable)');

async function run(t, states, { rule, who, moves, skip, label, how = null }) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    if (how === 'before') await d.A.lua('return tostring((coop.client:set_rule("tm_reusable", true)))');
    await d.connect();
    if (rule && !how) await setRule(d, 'tm_reusable', true);
    if (how === 'asked' || how === 'refused' || how === 'accepted') {
      await d.until(async () => (await d.B.lua('return tostring(coop.client.host_rules ~= nil and coop.client:_partner_ok())')) === 'true', { max: 600 });
      const asked = await d.B.lua('local ok, why = coop.client:request_rule("tm_reusable", true); return tostring(ok) .. (why and " " .. why or "")');
      const got = await d.until(async () => (await d.A.lua('return tostring(#coop.client.reqs)')) !== '0', { max: 300 });
      if (asked !== 'true' || got < 0) throw new Error(`the request: asked ${asked}, reaches the host ${got >= 0}`);
      if (how !== 'asked') await d.A.lua(`return tostring((coop.client:answer_request(coop.client.reqs[1].id, ${how === 'accepted'})))`);
    }
    if (how === 'drop') { await setRule(d, 'tm_reusable', true); d.net.down(); }
    await d.step(how === 'drop' ? 1200 : 60);
    const seen = `rule in A ${await ruleIn(d.A)}, in B ${await ruleIn(d.B)}`;
    const r = await teach(d, d[who], moves, { skip });
    t.check(label, r.moves.includes(TOXIC) && r.tms === (rule ? 1 : 0), `${who} moves ${r.moves.join(',')}; TM06 in the bag ${r.tms}; ${seen}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_CASE || process.env.COOP_CASE.split(',').includes(n);
  if (process.env.COOP_CASE === 'b') return bPoints(t, states);
  if (want('off')) await run(t, states, { rule: false, who: 'A', moves: FREE, label: 'rule off: the TM is used up (the steps do teach)' });
  for (const who of ['A', 'B']) {
    if (want('free')) await run(t, states, { rule: true, who, moves: FREE, label: `rule on, ${who} into a free slot: the TM stays` });
    if (want('full')) await run(t, states, { rule: true, who, moves: FULL, label: `rule on, ${who} over an old move: the TM stays` });
    if (FRLG && want('skip')) await run(t, states, { rule: true, who, moves: FREE, skip: true, label: `rule on, ${who} cuts the animation short with B: the TM stays` });
  }
  if (want('before')) await run(t, states, { how: 'before', rule: true, who: 'B', moves: FREE, label: 'set by the host before they connect: the guest keeps the TM' });
  if (want('asked')) await run(t, states, { how: 'asked', rule: false, who: 'B', moves: FREE, label: 'asked by the guest, not answered yet: the rule is not on, the TM is used up' });
  if (want('refused')) await run(t, states, { how: 'refused', rule: false, who: 'B', moves: FREE, label: 'asked by the guest, refused by the host: the TM is used up' });
  if (want('accepted')) await run(t, states, { how: 'accepted', rule: true, who: 'B', moves: FREE, label: 'asked by the guest, accepted by the host: the TM stays' });
  if (want('drop')) await run(t, states, { how: 'drop', rule: true, who: 'B', moves: FREE, label: 'on, then the connection is lost: the guest still keeps the TM' });
}
