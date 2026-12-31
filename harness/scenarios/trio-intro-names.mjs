// SPDX-License-Identifier: GPL-3.0-or-later

// trio-intro-names: three games powered on, one trio room (seats 0, 1, 2), a new game each. Emerald and FireRed/LeafGreen.
// Three runs of the whole intro; (1) and (2) with the setting `siblings` = "same", (3) and (4) with its default, "mixed":
//   (1) A presses up to the boy/girl menu. B (seat 1) picks the girl and C (seat 2) the boy, confirming on the same frame:
//       the lowest seat's choice counts, the three end with one gender and it stops changing (300 frames watched).
//   (2) Names: B answers YES first and waits; A answers YES and waits too, because C is still naming; C answers YES, every
//       waiting page goes and the three reach the game.
//   (3) Second run: B and A answer YES, C leaves the room while naming: both waits end and A and B reach the game.
//   (4) Third run, "mixed": the same two picks, and each of the three keeps the boy or girl they chose up to the game.
// Before the by-seat fix (screen.lua: genders, at, held_by per seat): (1) both guests yielded to each other and swapped for
// ever; (2) a game listened to the last partner heard only, so it stopped waiting while another was still naming.
// Addresses: the intro's own come from the client's data (coop.client.screen.I); none is pasted here.
export const unlocked = true;
import { Emu, KEY, LUA_MAIN } from '../lib/emu.mjs';
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { pos, posStr, cb2, inOverworld } from '../lib/game.mjs';
import { playerName } from '../lib/msg.mjs';
import { sym, FAMILY, PLACE, introMenuAuto } from '../lib/addr.mjs';

export const title = 'Three hosts from power-on: one gender from two picks at once ("same"), each their own ("mixed"), names waited for by every seat, a seat that leaves';

export function skip() {
  if (FAMILY !== 'emerald' && FAMILY !== 'frlg') return 'the intro of this game is not one of Emerald or FireRed/LeafGreen';
  return PLACE.introSetup ? 'this game has a setup screen of its own in the intro' : null;
}

const SB2 = sym('gSaveBlock2Ptr'); // +8 playerGender
const SMENU = sym('sMenu#3'); // +2 the cursor
const FADE = sym('gPaletteFade') + 7; // bit 7: a palette fade is running

const tap = async (d, es, k, hold = 4, after = 0) => {
  for (const e of es) await e.keys(KEY[k]);
  await d.step(hold);
  for (const e of es) await e.keys(0);
  await d.step(after);
};
const lua = (e, x) => e.lua(`return tostring(${x})`);
const yes2 = async (e, x) => (await lua(e, x)) === 'true';
const key = (e) => e.lua('local l = coop.client.screen.last; return l and l.ready and l.key or ""');
const stage = async (e) => Number(await e.lua('return coop.client.screen.stage or 0'));
const sfunc = async (e) => Number(await e.lua('return coop.client.screen:speech_step() or 0'));
const named = async (e) => Number(await e.lua('return coop.client.screen.named or 0'));
const held = (e) => yes2(e, 'coop.client.screen.hold ~= nil');
const gender = async (e) => e.r8((await e.r32(SB2)) + 8);
const genders = async (es) => { const g = []; for (const e of es) g.push(await gender(e)); return g; };
const diag = async (es) => (await Promise.all(es.map(async (e) => `${e.name}: cb2 ${(await cb2(e)).toString(16)} stage ${await stage(e)} `
  + `step ${(await sfunc(e)).toString(16)} key "${await key(e)}" named ${await named(e)} hold ${await held(e)}`))).join('; ');

// The gender each "ig" this game sends carries, and every change of its own gender byte
const spyLua = `
if not trioIntro then
  trioIntro = { ig = {}, changes = 0, last = nil }
  local c = coop.client
  local send = c.send
  c.send = function(self, m) if m and m.t == "ig" then trioIntro.ig[#trioIntro.ig + 1] = m.g end return send(self, m) end
  callbacks:add("frame", function()
    local p = emu:read32(${SB2})
    if p >> 24 ~= 2 then return end -- no save block yet
    local g = emu:read8(p + 8)
    if trioIntro.last and g ~= trioIntro.last then trioIntro.changes = trioIntro.changes + 1 end
    trioIntro.last = g
  end)
end
return "ok"`;
const sent = (e) => e.lua('return table.concat(trioIntro.ig, ",")');
const changes = async (e) => Number(await e.lua('return trioIntro.changes'));

async function pressPages(d, pressers, done, max) {
  for (let f = 0; f < max; f += 8) {
    if (await done()) return f;
    const now = [];
    for (const e of pressers) if ((await key(e)) !== '') now.push(e);
    if (now.length) await tap(d, now, 'A', 4, 4); else await d.step(8);
  }
  return -1;
}

// A screen is up once its callback stays the same and no fade runs for 30 frames
async function settled(d, e) {
  let same = 0, last = -1;
  for (let f = 0; f < 900 && same < 30; f += 5) {
    const c = await cb2(e);
    same = c === last && ((await e.r8(FADE)) & 0x80) === 0 ? same + 5 : 0;
    last = c;
    await d.step(5);
  }
}

// FireRed: the rival's name list (each player's own menu): no synced page, nothing printing, no waiting page, for 40 frames
async function atList(d, e, max) {
  let same = 0, last = -1;
  for (let f = 0; f < max; f += 5) {
    const step = await sfunc(e);
    const idle = (await key(e)) === '' && !(await yes2(e, 'coop.client.screen:_printing()')) && !(await held(e)) && (await named(e)) === 1;
    same = idle && step === last ? same + 5 : 0;
    last = step;
    if (same >= 40) return f;
    await d.step(5);
  }
  return -1;
}

// Three powered-on games in one trio room, A pressing up to the boy/girl menu
async function start(siblings) {
  const d = await Duo.start({ apart: true }); // power-on, no state
  try {
    d.C = await Emu.start({ name: 'C', scripts: [LUA_MAIN] });
    d.ports.set(d.C, await d.net.portFor(d.C));
    await checkpointsOn(d.C);
    const { A, B, C } = d;
    for (const e of d.all) await e.lua(spyLua);
    await A.lua(`coop.client:set_rule("siblings", "${siblings}")`); // the host's rule travels at connect
    await A.lua(`coop.host("127.0.0.1", ${d.ports.get(A)}, 3)`);
    if ((await d.until(async () => (await lua(A, 'coop.client.room')) !== 'nil', { max: 300 })) < 0) throw new Error('A gets no trio room code');
    const code = await lua(A, 'coop.client.room');
    await B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(B)})`);
    await d.step(30);
    await C.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(C)})`);
    await d.step(60);
    if ((await lua(A, 'coop.client.trio')) !== 'true') throw new Error('not a trio room');
    if ((await d.until(async () => { for (const e of d.all) if ((await stage(e)) < 1) return false; return true; }, { max: 1200 })) < 0) {
      throw new Error('never at the intro');
    }
    await d.step(120);
    for (const [want, k] of [[2, 'A'], [3, 'A'], [4, 'START'], [5, introMenuAuto ? null : 'A']]) {
      let a = -1;
      for (let i = 0; i < 20 && a < 0; i++) {
        await d.step(20);
        if ((await stage(A)) >= want) { a = i; break; }
        if (k) await tap(d, [A], k);
      }
      const others = await d.until(async () => (await stage(B)) >= want && (await stage(C)) >= want, { max: 600 });
      if (a < 0 || others < 0) throw new Error(`stage ${want} is not reached by the three: ${await diag(d.all)}`);
    }
    const I = Object.fromEntries((await A.lua(`local I = coop.client.screen.I
      return table.concat({ I.speech.cb2, I.gender.choose, I.names[1].yesno, #I.names }, ",")`))
      .split(',').map((v, i) => [['speech', 'choose', 'yesno', 'n'][i], Number(v)]));
    const p = await pressPages(d, [A], async () => (await sfunc(A)) === I.choose, 12000);
    const all = await d.until(async () => { for (const e of d.all) if ((await sfunc(e)) !== I.choose) return false; return true; }, { max: 900 });
    if (p < 0 || all < 0) throw new Error(`the three do not reach the boy/girl menu: ${await diag(d.all)}`);
    await d.step(30);
    return { d, I };
  } catch (e) { await d.close(); throw e; }
}

// B picks the girl and C the boy on the same frame; then A confirms what it is given
async function pickGenders(t, d, check) {
  const { A, B, C } = d;
  await tap(d, [B], 'DOWN', 4, 50);
  await tap(d, [B, C], 'A', 4, 0);
  await d.step(90);
  const first = [(await sent(B)).split(',')[0], (await sent(C)).split(',')[0]];
  const before = [await sent(B), await sent(C), await changes(B), await changes(C)];
  await d.step(300);
  const after = [await sent(B), await sent(C), await changes(B), await changes(C)];
  if (check) {
    t.check('(1) precondition: B confirmed the girl and C the boy before either heard the other', first[0] === '1' && first[1] === '0',
      `first "ig" B ${first[0]} C ${first[1]}`);
    t.check('(1) the two picks settle: no more "ig" and no gender change in 300 frames (without the fix the guests swap for ever)',
      after.join('|') === before.join('|'), `sent B/C and changes B/C: at 90 frames ${before.join(' | ')}; at 390 ${after.join(' | ')}`);
    const g = await genders([B, C]);
    t.check('(1) B and C have the lowest seat\'s choice, the girl (without the fix they hold different ones)', g[0] === 1 && g[1] === 1, `B ${g[0]} C ${g[1]}`);
  }
  const moved = await d.until(async () => (await A.r8(SMENU + 2)) === 1, { max: check ? 900 : 120 }); // "mixed": it never moves
  await d.step(20);
  await tap(d, [A], 'A', 4, 60);
  if (check) {
    const g = await genders(d.all);
    await d.step(120);
    const g2 = await genders(d.all);
    t.check('(1) A, who had not chosen, is given the girl; the three end with one gender, stable', moved >= 0 && g.concat(g2).every((x) => x === 1),
      `A's cursor moved after ${moved}; genders ${g.join('/')}, 120 frames later ${g2.join('/')}`);
  }
}

// Emerald types A "A", B "B", C "C"; FireRed clears the game's random default first, then types the same
async function typeNames(d, I) {
  const naming = async (e) => (await cb2(e)) !== I.speech && (await stage(e)) === 5;
  const at = await pressPages(d, [d.A], async () => (await naming(d.A)) && (await naming(d.B)) && (await naming(d.C)), 3000);
  if (at < 0) throw new Error(`the three do not reach the naming screen: ${await diag(d.all)}`);
  for (const e of d.all) await settled(d, e);
  const moves = [[], ['RIGHT'], ['RIGHT', 'RIGHT']];
  for (const [i, e] of d.all.entries()) {
    if (FAMILY === 'frlg') for (let k = 0; k < 8; k++) await tap(d, [e], 'B', 4, 8);
    for (const k of [...moves[i], 'A']) await tap(d, [e], k, 4, 16);
    await d.step(60); // the keyboard swaps page after a first capital: START is lost while it slides
    for (const k of ['START', 'A']) await tap(d, [e], k, 4, 16);
  }
  for (const e of d.all) {
    if ((await d.until(async () => (await sfunc(e)) === I.yesno, { max: 1200 })) < 0) throw new Error(`${e.name} never reaches its name's yes/no: ${await diag([e])}`);
  }
  await d.step(30);
}

// FireRed's second name: each player takes the first listed rival name, then answers YES
async function rivalNames(d, I, players) {
  const [lead] = players;
  let quiet = 0, last = -1;
  await pressPages(d, [lead], async () => {
    const step = await sfunc(lead);
    const q = (await key(lead)) === '' && !(await yes2(lead, 'coop.client.screen:_printing()')) && !(await held(lead));
    quiet = q && step === last ? quiet + 1 : 0;
    last = step;
    return quiet >= 6;
  }, 6000);
  for (const e of players) if ((await atList(d, e, 1500)) < 0) throw new Error(`${e.name} never reaches the rival's name list: ${await diag([e])}`);
  for (const e of players) { await tap(d, [e], 'DOWN', 4, 10); await tap(d, [e], 'A', 4, 10); }
  for (const e of players) {
    if ((await d.until(async () => (await sfunc(e)) === I.yesno, { max: 1200 })) < 0) throw new Error(`${e.name} never reaches the rival's yes/no: ${await diag([e])}`);
  }
  await d.step(30);
  for (const e of players) await tap(d, [e], 'A', 4, 30);
}

async function toTheGame(d, I, players) {
  if (I.n === 2) await rivalNames(d, I, players);
  const there = async () => { for (const e of players) if (!(await inOverworld(e))) return false; return true; };
  const f = await pressPages(d, [players[0]], there, 8000);
  await d.step(30);
  return f;
}

const where = async (es) => (await Promise.all(es.map(async (e) => `${e.name} ${posStr(await pos(e))}`))).join(', ');

export default async function trioIntroNames(t) {
  // ---- (1) + (2): two picks at once, then the names
  let { d, I } = await start('same');
  try {
    const { A, B, C } = d;
    await pickGenders(t, d, true);
    await typeNames(d, I);
    await tap(d, [B], 'A', 4, 10); // B's YES
    const bWaits = await d.until(() => held(B), { max: 900 });
    t.check('(2) B answered first: its speech waits on the waiting page', bWaits >= 0, `${bWaits} frames; ${await diag([B])}`);
    await tap(d, [A], 'A', 4, 10); // A's YES, C still naming
    const aWaits = await d.until(() => held(A), { max: 900 });
    await d.step(120);
    for (let i = 0; i < 6; i++) await tap(d, [A, B], 'A', 4, 16);
    const still = [await held(A), await held(B)];
    t.check('(2) A answered too and C has not: A waits (without the fix it goes on, the last partner heard had named)',
      aWaits >= 0 && still[0], `shown after ${aWaits}; A holds after its presses ${still[0]}; ${await diag([A])}`);
    t.check('(2) B still waits after A\'s YES (without the fix A\'s "named" releases it)', still[1], await diag([B]));
    await tap(d, [C], 'A', 4, 10);
    const free = await d.until(async () => !(await held(A)) && !(await held(B)) && !(await held(C)), { max: 900 });
    t.check('(2) C answered: every waiting page goes on by itself', free >= 0, `${free} frames; ${await diag(d.all)}`);
    const f = await toTheGame(d, I, d.all);
    t.check('(2) the three reach the game, on the same map', f >= 0 && new Set(await Promise.all(d.all.map(async (e) => { const p = await pos(e); return `${p?.group}:${p?.map}`; }))).size === 1,
      `${f} frames; ${await where(d.all)}; ${await diag(d.all)}`);
  } finally { await d.close(); }

  // ---- (3) a guest leaves while it names
  ({ d, I } = await start('mixed'));
  try {
    const { A, B, C } = d;
    await pickGenders(t, d, false);
    await typeNames(d, I);
    await tap(d, [B], 'A', 4, 10);
    const bWaits = await d.until(() => held(B), { max: 900 });
    await tap(d, [A], 'A', 4, 10);
    const aWaits = await d.until(() => held(A), { max: 900 });
    await d.step(60);
    t.check('(3) precondition: A and B answered and both wait for C (without the fix they do not both wait)',
      bWaits >= 0 && aWaits >= 0 && (await held(A)) && (await held(B)), await diag([A, B]));
    await C.lua('coop.leave(); return "ok"');
    const free = await d.until(async () => !(await held(A)) && !(await held(B)), { max: 900 });
    t.check(`(3) ${playerName(3)} left while naming: both waits end (a seat whose state stayed would be waited for ever)`, free >= 0,
      `${free} frames; ${await diag([A, B])}`);
    const f = await toTheGame(d, I, [A, B]);
    t.check('(3) A and B reach the game', f >= 0, `${f} frames; ${await where([A, B])}; ${await diag([A, B])}`);
  } finally { await d.close(); }

  // ---- (4) "mixed": a boy, a girl and a boy stay what they chose
  ({ d, I } = await start('mixed'));
  try {
    await pickGenders(t, d, false);
    const picked = await genders(d.all);
    t.check('(4) "mixed": each of the three keeps what they chose (boy, girl, boy)', picked.join('/') === '0/1/0', `genders ${picked.join('/')}`);
    await typeNames(d, I);
    for (const e of d.all) await tap(d, [e], 'A', 4, 10);
    const f = await toTheGame(d, I, d.all);
    const end = await genders(d.all);
    t.check('(4) the three reach the game, on the same map', f >= 0 && new Set(await Promise.all(d.all.map(async (e) => { const p = await pos(e); return `${p?.group}:${p?.map}`; }))).size === 1,
      `${f} frames; ${await where(d.all)}; ${await diag(d.all)}`);
    t.check('(4) and they are still who they chose', end.join('/') === '0/1/0', `genders ${end.join('/')}`);
  } finally { await d.close(); }
}
