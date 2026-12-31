// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-two-languages: the shared story between two official languages of one game ("Each player in their own language"). Seat A
// runs the process's ROM (COOP_ROM), seat B runs COOP_ROM_B, another file of the same family, from start states of its own
// (made in .local-<id> of that record). COOP_LANG_OFF=1 leaves the option off: the two must then be refused.
// With COOP_ROM_B the same file as COOP_ROM it is the control run: the same checks, one language.
import { spawnSync } from 'node:child_process';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY, ROM, ROOT } from '../lib/emu.mjs';
import { pos, posStr, inOverworld, warpVia, flag, flagSet, setFlag, setVar, varGet, giveOwn } from '../lib/game.mjs';
import { PLACE, K, REC, FAMILY, symsOf, flagId } from '../lib/addr.mjs';
import { LAB, free, st, toBall, openBall, hostGives, outcome, thirdChecks, isThird, enterLab } from './frlg-starters-pick.mjs';
import { playBoth } from './frlg-story-after-starters.mjs';

export const title = 'two languages of FireRed in one room: the starters, the parcel scene, a flag, a pair trainer battle';

const ROM_B = process.env.COOP_ROM_B, OFF = process.env.COOP_LANG_OFF === '1';
export const skip = () => (FAMILY !== 'frlg' || !PLACE?.lab ? 'FireRed or LeafGreen only' : ROM_B ? undefined : 'set COOP_ROM_B to the second game');

export const lua = (e, x) => e.lua(`return tostring(${x})`);
export const both = (d, x) => Promise.all([lua(d.A, x), lua(d.B, x)]);
// what no line of either game may say: a wait released because the ways parted, a script the other language cannot name, a Lua error
const BAD = /has no name in the other language|cannot name, refused|bench: released|traceback|attempt to |\berror\b|invalid address/i;

// B's own start states: the boot of harness/lib/boot.mjs in a process whose ROM is B's (this process's addresses are A's)
export function statesOfB(states, rec) {
  if (rec.id === REC.id) return states;
  const boot = new URL('../lib/boot.mjs', import.meta.url).href;
  const env = { ...process.env, COOP_ROM: ROM_B, COOP_LOCAL: join(ROOT, `.local-${rec.id}`) };
  delete env.COOP_JOB;
  const r = spawnSync(process.execPath, ['--input-type=module', '-e',
    `const b = await import('${boot}'); console.log('STATES ' + JSON.stringify(await b.ensureStates())); process.exit(0)`], { env, encoding: 'utf8' });
  const line = /^STATES (.*)$/m.exec(r.stdout ?? '');
  if (!line) throw new Error(`the start states of ${rec.id} are not made: ${r.stdout}\n${r.stderr}`);
  return JSON.parse(line[1]);
}

// A new pair: A on A's state, B on B's; the option on in both (unless OFF)
export async function pair(states, statesB, name) {
  const d = await Duo.start({ stateA: states[name], stateB: statesB[name], romB: ROM_B });
  if (!OFF) await Promise.all([d.A, d.B].map((e) => e.lua('coop.own_language(true) return "ok"')));
  return d;
}

// Connected, the mode checked, and both games counting the waits that are released without the partner's press
export async function connected(t, d, two) {
  await d.connect();
  await d.step(120);
  const mode = await both(d, 'coop.client.two_languages == true');
  t.check(`the room holds both games, the two-language mode ${two ? 'on' : 'off (one language)'} in both`,
    mode.every((m) => m === String(two)), `two_languages ${mode.join(' / ')}; peer_bad ${(await both(d, 'coop.client.peer_bad')).join(' / ')}`);
  const hook = await Promise.all([d.A, d.B].map((e) => e.lua(`
    local S = getmetatable(coop.client.screen).__index
    local parted = S._parted
    S._parted = function(...) local r = parted(...) if r then console:log("bench: released, the ways parted") end return r end
    return tostring(S._parted ~= parted)`)));
  if (hook.some((h) => h !== 'true')) throw new Error(`the watch on lib.screen's released waits is not in place: ${hook}`);
}

/** `expected`: lines the part itself brings about (a line it cuts on purpose), not faults. */
export function clean(t, d, label, expected) {
  const bad = d.all.flatMap((e) => e.logs.filter((l) => BAD.test(l) && !expected?.test(l)).slice(0, 4).map((l) => `${e.name}: ${l}`));
  const shared = [d.A, d.B].map((e) => e.logs.filter((l) => /story lock-step: .* starts in both games/.test(l)).length);
  t.check(`${label}: no released wait, no script without a name, no Lua error in any game`, bad.length === 0 && d.all.every((e) => !e.crashed), bad.join(' | '));
  t.note(`${label}: story scripts started in both games: A ${shared[0]}, B ${shared[1]}`);
}

async function refused(t, states, statesB) {
  const d = await pair(states, statesB, 'littleroot');
  try {
    await lua(d.A, `coop.host("127.0.0.1", ${d.ports.get(d.A)})`);
    await d.until(async () => (await lua(d.A, 'coop.client.room')) !== 'nil', { max: 300 });
    const code = await lua(d.A, 'coop.client.room');
    await lua(d.B, `coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
    await d.until(async () => (await both(d, 'coop.client.peer_bad')).every((b) => b === 'rom'), { max: 900 });
    const bad = await both(d, 'coop.client.peer_bad'), mode = await both(d, 'coop.client.two_languages == true');
    t.check('with the option off, two languages are refused as two different games, in both', bad.every((b) => b === 'rom') && mode.every((m) => m === 'false'),
      `peer_bad ${bad.join(' / ')}; two_languages ${mode.join(' / ')}`);
  } finally { await d.close(); }
}

async function starters(t, states, statesB, two) {
  const d = await pair(states, statesB, 'littleroot');
  try {
    await connected(t, d, two);
    await enterLab(t, d);
    const from = [d.A.logs.length, d.B.logs.length];
    await toBall(d, d.A, 2); await toBall(d, d.B, 0);
    await openBall(d, d.A, 2);
    await d.A.press(KEY.A, 4, 10); await d.step(60);
    const third = await isThird(d.A);
    if (third) await hostGives(d);
    await openBall(d, d.B, 0);
    await d.B.press(KEY.A, 4, 10);
    await outcome(t, d, from, [2, 0], '(1)');
    if (third) await thirdChecks(t, d, 2, 0, '(1)');
    clean(t, d, '(1)');
  } finally { await d.close(); }
}

async function parcel(t, states, statesB, two) {
  const P = PLACE.parcel;
  t.note('invented setup (2): both new games with the lab\'s var 4 and the rival beaten, warped to the Mart\'s door');
  const d = await pair(states, statesB, 'littleroot');
  try {
    await connected(t, d, two);
    for (const e of [d.A, d.B]) { await setVar(e, LAB.scene, LAB.beaten); await setFlag(e, LAB.beatenFlag); }
    await warpVia(d.B, P.group, P.map, P.entry[0], P.entry[1], { adv: (n) => d.step(n) });
    await warpVia(d.A, P.group, P.map, P.entry[0], P.entry[1], { adv: (n) => d.step(n) });
    const used = await playBoth(d, async (e) => (await varGet(e, P.var)) === 1 && (await varGet(e, LAB.scene)) === P.labValue);
    const items = await both(d, `coop.client.save:item_count(${P.item})`);
    t.check('(2) the clerk\'s parcel scene, one shared scripted event: both get control back with the parcel and the lab\'s var moved on',
      used >= 0 && items.every((n) => n === '1'), `${used} frames; parcels ${items.join(' / ')}; A ${posStr(await pos(d.A))} ${await st(d.A)}; B ${posStr(await pos(d.B))} ${await st(d.B)}`);
    const badge = flagId('FLAG_BADGE01_GET');
    const before = await flag(d.B, badge);
    await setFlag(d.A, badge);
    t.check('(2) a flag set in A\'s game arrives in B\'s', before === 0 && (await flagSet(d, d.B, badge)) === 1, `before ${before}, after ${await flag(d.B, badge)}`);
    clean(t, d, '(2)');
  } finally { await d.close(); }
}

async function trainers(t, states, statesB, two) {
  const T = PLACE.trainer, P = PLACE.pair;
  const d = await pair(states, statesB, 'route102');
  try {
    await connected(t, d, two);
    const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...P.strong };
    await giveOwn(d.A, strong); await giveOwn(d.B, strong);
    await d.step(60);
    for (const [dir, n] of T.sight) await d.walk(d.A, dir, n);
    // the trainer's words and the battle's turns both wait for A; both games out of the field at once = the pair battle
    let used = 0, inBattle = -1;
    for (; used < 700; used++) {
      const out = !(await inOverworld(d.A)) && !(await inOverworld(d.B));
      if (out && inBattle < 0) inBattle = used;
      if (inBattle >= 0 && (await free(d.A)) && (await free(d.B))) break;
      await d.A.keys(KEY.A); await d.B.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    t.check(`(3) ${P.names} see the players: both games leave the field for one battle and both come back`, inBattle >= 0 && used < 700,
      `in battle after ${inBattle} presses, back after ${used}`);
    await d.step(200);
    const res = await both(d, 'coop.client.last_pair and string.format("%d %s", coop.client.last_pair.outcome, tostring(coop.client.last_pair.share))');
    t.check('(3) one pair battle, won in both games, the same prize share', res.every((r) => r === `1 ${P.share}`), res.join(' / '));
    const flags = [];
    for (const e of [d.A, d.B]) flags.push(`${await flag(e, K.TRAINER_FLAGS_START + P.a)}${await flag(e, K.TRAINER_FLAGS_START + P.b)}`);
    t.check('(3) both trainers are marked as beaten in both games', flags.every((f) => f === '11'), flags.join(' / '));
    clean(t, d, '(3)');
  } finally { await d.close(); }
}

export default async function (t, states) {
  const b = symsOf(ROM_B).rec, two = (b.lang ?? 'en') !== (REC.lang ?? 'en');
  t.note(`A ${REC.id}, B ${b.id}; option ${OFF ? 'off' : 'on'}; A's file ${ROM === ROM_B ? 'is' : 'is not'} B's`);
  const statesB = statesOfB(states, b);
  if (OFF) { await refused(t, states, statesB); return; }
  for (const part of [starters, parcel, trainers]) await part(t, states, statesB, two);
}
