// SPDX-License-Identifier: GPL-3.0-or-later

// chosen-starters: the three starters the players chose (starter_1..3: Dratini, Larvitar and Bagon) in place of the game's own.
// (1) Before the choice: both games hold the three, a box emptied puts the game's own back, with rnd_starters on the empty box is drawn
// and the filled ones stay; (2) the connection cut in the middle of the choice: both games still hold the same three, during the cut and
// after it; A then takes one and B another; (3) the rival takes the third, in the lab's battle (FireRed) or on Route 103 (Emerald), and its
// later parties follow that Pokemon's evolutions; (4) saved, both apps closed and opened again with only their .sav: the same three and
// the same rival; (5) a partner with another version: the choice is off for both and both are told;
// (6) Emerald only: whoever talks about types in Petalburg's Pokemon Center, asked by A for each ball taken, names the chosen Pokemon and its type.
// Invented memory setup: starters-in-parallel's on Emerald, frlg-starters-pick's on FireRed and LeafGreen; (3) on Emerald as first-rival-battle; (6)
// the ball taken written in its variable, and the test teleport.
//   COOP_ROM=<Emerald, FireRed or LeafGreen> node harness/run.mjs chosen-starters
import { join } from 'node:path';
import { mkdirSync, rmSync, readFileSync } from 'node:fs';
import { Duo, savedOnDisk } from '../lib/duo.mjs';
import { KEY, LOCAL, ROM } from '../lib/emu.mjs';
import { A, pos, posStr, flag, setVar, warpVia, partyMon, runScript, faceNpc, givePokemon } from '../lib/game.mjs';
import { PLACE, REC, sym } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';
import { continueAndSettle } from '../lib/continue-bench.mjs';
import { lua, synced, saveFromMenu } from './joint-save.mjs';
import { STARTER_ADDRS, TRAINERS, TL } from './randomizer-basics.mjs';

export const title = 'the three starters the players chose: the same in both games, through a cut and a reload, and the rival takes the third';
export const unlocked = true;
export function skip() {
  if (REC.id === 'rr41' || (!PLACE.lab && (PLACE.starterScreen || PLACE.startersWhy))) return 'the option is not offered on this game';
  return undefined;
}

const RULES = ['starter_1', 'starter_2', 'starter_3'];
const CHOSEN = [147, 246, 371]; // national numbers: Dratini, Larvitar, Bagon
const LINES = [[147, 148, 149], [246, 247, 248], [395, 396, 397]]; // the games' own ids of each line
const WANT = LINES.map((l) => l[0]);
const LAB = PLACE.lab;
// which box the own starter lines belong to: Emerald's 277-285 in threes; FireRed's 1-9 with the Charmander line in box 3
const boxOf = (s) => (LAB ? (s >= 1 && s <= 9 ? [0, 2, 1][Math.floor((s - 1) / 3)] : -1) : (s >= 277 && s <= 285 ? Math.floor((s - 277) / 3) : -1));
const RIVAL_CLASSES = LAB ? [81, 89, 90] : null;

const rom = readFileSync(ROM);
const off = (a) => a - 0x08000000;
// the three species of a list of values in the ROM's order: FireRed holds each ball twice (the player's and the rival's)
// (a game that does not offer the option is skipped: nothing of its ROM is read)
const ownAt = (skip() ? [] : STARTER_ADDRS).map((a) => rom.readUInt16LE(off(a)));
const OWN = LAB ? LAB.species : ownAt;
const RIVAL_MONS = [];
for (let i = 0; i < TRAINERS && !skip(); i++) {
  const t = off(A.gTrainers) + i * TL.bytes, party = off(rom.readUInt32LE(t + TL.party));
  if (rom[t + TL.n] < 1 || rom[t + TL.n] > 6 || party < 0 || party >= rom.length || (RIVAL_CLASSES && !RIVAL_CLASSES.includes(rom[t + 1]))) continue;
  for (let k = 0; k < rom[t + TL.n]; k++) {
    const at = party + k * TL.stride(rom[t]) + TL.species, box = boxOf(rom.readUInt16LE(at));
    if (box >= 0) RIVAL_MONS.push({ at: at + 0x08000000, box });
  }
}
const read16 = async (e, addrs) => (await e.lua(`local m, o = coop.client.env.mem, {}
  for _, a in ipairs({ ${addrs.join(',')} }) do o[#o + 1] = m.read8(a) | m.read8(a + 1) << 8 end return table.concat(o, ",")`)).split(',').map(Number);
// the three in force, by box: every address of a ball must agree (the first that does not is shown)
async function three(e) {
  const got = await read16(e, STARTER_ADDRS), out = [[], [], []];
  got.forEach((v, i) => out[OWN.indexOf(ownAt[i])].push(v));
  return out.map((l) => (l.every((v) => v === l[0]) ? l[0] : l.join('/')));
}
const holds = async (d, want) => (await three(d.A)).join() === want.join() && (await three(d.B)).join() === want.join();
const show = async (d) => `A ${await three(d.A)}; B ${await three(d.B)}`;
// the rival's own-starter places in the trainer table: { ok, best } per box (best: the last stage reached)
async function rivalLines(e) {
  const got = await read16(e, RIVAL_MONS.map((m) => m.at));
  const stage = got.map((s, i) => LINES[RIVAL_MONS[i].box].indexOf(s));
  return { ok: got.length > 0 && stage.every((s) => s >= 0), best: Math.max(...stage), all: got.join(',') };
}
async function rule(d, k, v) {
  const ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${typeof v === 'string' ? `"${v}"` : v})))`);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
}
const choose = async (d) => { for (const [i, k] of RULES.entries()) await rule(d, k, CHOSEN[i]); };
const partnerOk = (e) => lua(e, 'coop.client:_partner_ok()');

async function cutAndBack(t, d) {
  d.net.cut(d.B);
  const lost = await d.until(async () => (await partnerOk(d.B)) === 'false' && (await partnerOk(d.A)) === 'false', { max: 900 });
  const during = await holds(d, WANT), said = await show(d);
  const back = await d.until(async () => (await partnerOk(d.B)) === 'true' && (await partnerOk(d.A)) === 'true', { max: 2400 });
  await d.step(120);
  t.check('(2) the connection cut in the middle of the choice: both games hold the same three, during the cut and after it',
    lost >= 0 && during && back >= 0 && (await holds(d, WANT)), `lost ${lost}, back ${back}; during ${said}; after ${await show(d)}`);
}

// Emerald: A takes the middle ball, B the right one, the rival keeps the left one
async function pickEmerald(t, d, S) {
  await S.openBag(t, d);
  await cutAndBack(t, d);
  await d.A.press(KEY.A, 4, 60); await d.step(20);
  await d.A.press(KEY.A, 4, 60); await d.step(60);
  await d.B.press(KEY.RIGHT, 4, 20); await d.step(10);
  await d.B.press(KEY.A, 4, 4); await d.step(60);
  await d.B.press(KEY.A, 4, 4); await d.step(30);
  const used = await S.playThrough(d, d.A, { max: 1500, also: d.B });
  await d.until(async () => (await flag(d.A, S.FLAG.SETTLED)) === 1 && (await flag(d.B, S.FLAG.SETTLED)) === 1, { max: 1200 });
  return { used, a: 1, b: 2, third: 0 };
}
// the question on the screen (gStringVar4, where the game writes it) names the chosen one, never the ball's own
async function askedFor(t, e, box) {
  const nameAt = (s) => { const b = rom.subarray(off(sym('gSpeciesNames')) + s * 11); return b.subarray(0, b.indexOf(0xff)); };
  const said = Buffer.from(await e.rr(sym('gStringVar4'), 200)), text = said.subarray(0, said.indexOf(0xff));
  t.check(`(2) ball ${box + 1}: Oak's question names the chosen Pokemon`, text.includes(nameAt(WANT[box])) && !text.includes(nameAt(OWN[box])), text.toString('hex'));
}
// FireRed and LeafGreen: A takes the left ball, B the right one, the rival the middle one
async function pickLab(t, d, F) {
  await F.toBall(d, d.A, 0); await F.toBall(d, d.B, 2, 'above');
  await cutAndBack(t, d);
  await F.openBall(d, d.A, 0);
  await askedFor(t, d.A, 0);
  await d.A.press(KEY.A, 4, 10); await d.step(60);
  await F.hostGives(d);
  await F.openBall(d, d.B, 2);
  await askedFor(t, d.B, 2);
  await d.B.press(KEY.A, 4, 10);
  return { used: await F.finishPicks(d), a: 0, b: 2, third: 1 };
}

async function battleEmerald(t, d, S, want) {
  const R = await import('./first-rival-battle.mjs');
  await d.until(async () => (await S.free(d.A)) && (await S.free(d.B)), { max: 1200 });
  for (const e of [d.A, d.B]) await S.clearFlag(e, 0x2D3); // the rival shown on Route 103
  // both stand in Birch's lab after the scene: out through its door mat
  await warpVia(d.B, 0, 18, 9, 4, { door: [6, 12], key: 'DOWN', adv: (n) => d.step(n) });
  await warpVia(d.A, 0, 18, 10, 4, { door: [6, 12], key: 'DOWN', adv: (n) => d.step(n) });
  await d.A.press(KEY.UP, 2, 10); await d.step(10);
  for (let i = 0; i < 60 && (await R.pairState(d.A)) === 'nil'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
  await d.until(async () => (await R.pairState(d.A)) === 'battle' && (await R.pairState(d.B)) === 'battle', { max: 1200 });
  const foes = async () => [R.monSpecies(await d.A.rr(A.gEnemyParty, 600), 0), R.monSpecies(await d.B.rr(A.gEnemyParty, 600), 0)];
  // a game still building the battle holds the Zigzagoon of the last one
  await d.until(async () => (await foes()).every((s) => s !== 288), { max: 900 });
  const got = await foes();
  t.check('(3) the first rival battle: the rival has the one of the three nobody took', got[0] === want && got[1] === want, `A ${got[0]}, B ${got[1]}, want ${want}`);
  const n = await R.finish(d, 1500);
  t.check('(3) the battle ends and both walk again', n >= 0, n >= 0 ? `${n} presses` : await d.diag());
}
async function battleLab(t, d, F, want) {
  const S = await import('./frlg-story-after-starters.mjs');
  await F.stepTo(d.A, LAB.rival[0], LAB.rival[1] - 1);
  await F.stepTo(d.B, LAB.rival[0] + 1, LAB.rival[1] - 1);
  await d.A.keys(KEY.DOWN); await d.B.keys(KEY.DOWN); await d.step(20); await d.A.keys(0); await d.B.keys(0);
  const seen = [0, 0], MAIN = sym('BattleMainCB2') | 1;
  const { varGet } = await import('../lib/game.mjs');
  const used = await S.playBoth(d, async (e) => (await varGet(e, LAB.scene)) === LAB.beaten,
    async (e, k) => { if ((await e.r32(A.gMain + 4)) === MAIN) seen[k] = await S.enemySpecies(e); },
    30000); // the chosen ones start with weak moves: about 10000 frames, past the usual bound now and then
  t.check('(3) the first rival battle: the rival has the one of the three nobody took, and both walk again',
    used >= 0 && seen[0] === want && seen[1] === want, `${used} frames; A ${seen[0]}, B ${seen[1]}, want ${want}`);
}

export default async function (t, states) {
  const S = LAB ? null : await import('./starters-in-parallel.mjs'), F = LAB ? await import('./frlg-starters-pick.mjs') : null;
  const dir = join(LOCAL, ...(process.env.COOP_JOB ? [`job${process.env.COOP_JOB}`] : []), 'chosen-starters');
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const savA = join(dir, 'A.sav'), savB = join(dir, 'B.sav');
  t.note(`invented setup: ${LAB ? 'frlg-starters-pick' : 'starters-in-parallel, and first-rival-battle for (3)'}`);
  let d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, savA, savB });
  let after = null;
  try {
    // ---- (1) the option before the choice
    await d.connect();
    await d.until(() => synced(d), { max: 600 });
    t.check('(1) by default both games hold the game\'s own three', await holds(d, OWN), await show(d));
    await choose(d);
    await d.step(60);
    t.check('(1) the three chosen are in force in both games', await holds(d, WANT), await show(d));
    await rule(d, 'starter_2', 0); await d.step(60);
    t.check('(1) a box emptied puts the game\'s own Pokemon back in both', await holds(d, [WANT[0], OWN[1], WANT[2]]), await show(d));
    await rule(d, 'rnd_starters', 'total'); await d.step(60);
    const mixA = await three(d.A), mixB = await three(d.B);
    t.check('(1) with random starters too, the empty box is drawn, the same in both, and the chosen ones stay',
      mixA.join() === mixB.join() && mixA[0] === WANT[0] && mixA[2] === WANT[2] && mixA[1] !== OWN[1] && !WANT.includes(mixA[1]), await show(d));
    await rule(d, 'rnd_starters', 'off');
    for (const k of RULES) await rule(d, k, 0);
    await d.step(60);
    t.check('(1) all off: the game\'s own three and its own rival again', await holds(d, OWN) &&
      (await read16(d.A, RIVAL_MONS.map((m) => m.at))).every((s, i) => s === rom.readUInt16LE(off(RIVAL_MONS[i].at))), await show(d));
    await choose(d);

    // ---- (2) the choice, cut in the middle, and (3) the rival
    if (LAB) await F.enterLab(t, d);
    const got = LAB ? await pickLab(t, d, F) : await pickEmerald(t, d, S);
    const mons = [(await partyMon(d.A, 0)).species, (await partyMon(d.B, 0)).species];
    t.check('(2) each has the chosen Pokemon of the ball they took', got.used >= 0 && mons[0] === WANT[got.a] && mons[1] === WANT[got.b],
      `${got.used}; A ${mons[0]}, B ${mons[1]}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);
    const lines = [await rivalLines(d.A), await rivalLines(d.B)];
    t.check('(3) the rival\'s later parties follow the chosen lines as far as the game evolves its own, the same in both games',
      lines.every((l) => l.ok && l.best === (LAB ? 2 : 1)) && lines[0].all === lines[1].all, `${RIVAL_MONS.length} places: ${lines[0].all.slice(0, 200)}`);
    if (LAB) await battleLab(t, d, F, WANT[got.third]); else await battleEmerald(t, d, S, WANT[got.third]);

    // ---- (4) saved, both closed
    await d.until(() => synced(d), { max: 900 });
    const s = await saveFromMenu(d, d.A);
    await d.step(180);
    t.check('(4) the pair saves', s.frames >= 0 && savedOnDisk(savA) && savedOnDisk(savB), `${s.frames} frames; .sav ${savedOnDisk(savA)}/${savedOnDisk(savB)}`);
    after = lines[0].all;
  } finally { await d.close(); }

  d = await Duo.start({ savA, savB });
  try {
    const back = await Promise.all([continueAndSettle(d, d.A), continueAndSettle(d, d.B)]);
    // Outside a room the mod changes nothing (every setting waits for one): A opens it alone, and holds them before B comes in
    await d.A.lua(`coop.host("127.0.0.1", ${d.ports.get(d.A)})`);
    const first = await d.until(async () => (await three(d.A)).join() === WANT.join(), { max: 600 });
    const here = await d.A.lua('return tostring(coop.client.partner_present)'), alone = await rivalLines(d.A);
    const code = await d.A.lua('return tostring(coop.client.room)');
    await d.B.lua(`coop.join("${code}", "127.0.0.1", ${d.ports.get(d.B)})`);
    await d.until(() => synced(d), { max: 1800 });
    await d.step(120);
    const lines = [await rivalLines(d.A), await rivalLines(d.B)];
    t.check('(4) both apps opened again with only the saved game: the same three and the same rival, in the room before and after the partner comes in',
      back[0] >= 0 && back[1] >= 0 && first >= 0 && here !== 'true' && alone.all === after && (await holds(d, WANT)) && lines.every((l) => l.all === after), `back ${back}; A alone in the room after ${first} frames (partner ${here}), rival ${alone.all === after ? 'the same' : alone.all.slice(0, 90)}; together ${await show(d)}`);
  } finally { await d.close(); }

  // ---- (5) a partner with another version
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.B.lua('coop.client.build_key = "0123456789abcdef.0123456789abcdef.00000000.1"; return "ok"');
    await d.connect();
    await d.until(() => synced(d), { max: 600 });
    for (const [i, k] of RULES.entries()) await d.A.lua(`coop.client:set_rule("${k}", ${CHOSEN[i]}) return "ok"`);
    await d.step(300);
    const told = [d.A, d.B].map((e) => e.logs.filter((l) => msgRe('note.starters_off').test(l)).length);
    t.check('(5) a partner with another version: both games keep their own three and are told once why', (await holds(d, OWN)) && told[0] === 1 && told[1] === 1,
      `${await show(d)}; told A ${told[0]}, B ${told[1]}`);
  } finally { await d.close(); }

  if (!LAB) await typesInPetalburg(t, states);
}

// That script gives the example only with the starter still in the party; it tells the balls apart by VAR_STARTER_MON (0, 1, 2)
const TYPES = [['DRAGON', 'GRASS'], ['ROCK', 'FIRE'], ['DRAGON', 'WATER']]; // [the chosen one's, the ball's own]
const coded = (s) => Buffer.from([...s].map((c) => c.charCodeAt(0) - 65 + 0xBB));
async function typesInPetalburg(t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.until(() => synced(d), { max: 600 });
    await choose(d);
    await d.step(60);
    await warpVia(d.A, 8, 4, 5, 5, { adv: (n) => d.step(n) });
    await d.step(60); // the screen is still opening: no key is read yet
    for (const [box, [type, old]] of TYPES.entries()) {
      await setVar(d.A, 0x23, box);
      await givePokemon(d.A, { species: WANT[box] });
      await faceNpc(d, d.A);
      const name = (s) => { const at = off(sym('gSpeciesNames')) + s * 11; return rom.subarray(at, rom.indexOf(0xff, at)); };
      let text = Buffer.alloc(0);
      const has = (b) => text.includes(b);
      for (let i = 0; i < 40 && !has(name(WANT[box])) && !has(name(OWN[box])); i++) { // the example is the second message
        await d.A.press(KEY.A, 4, 10); await d.step(30);
        const said = Buffer.from(await d.A.rr(sym('gStringVar4'), 300));
        text = said.subarray(0, said.indexOf(0xff));
      }
      const ended = await runScript(d, d.A, { key: async () => KEY.B });
      t.check(`(6) ball ${box + 1}: the talk about types in Petalburg names the chosen Pokemon and its type`,
        has(name(WANT[box])) && has(coded(type)) && !has(name(OWN[box])) && !has(coded(old)) && ended >= 0, `${text.toString('hex')}; ended ${ended}; A ${posStr(await pos(d.A))}`);
    }
  } finally { await d.close(); }
}
