// SPDX-License-Identifier: GPL-3.0-or-later

// rock-smash-left-script: a wild battle out of a smashed rock leaves the rock's script "waiting" for ever (pret
// EventScript_SmashRock: `special RockSmashWildEncounter; waitstate; releaseall; end`, and CB2_EndWildBattle never resumes it). The
// player walks freely and must count as free: "Save now" of "Play alone" (lib/coop/checkpoint.lua _cp_still) saves at once.
// Real play: a cave without trainers (Emerald: Granite Cave B2F; FireRed and Radical Red: Mt. Ember's summit path), the rock is
// talked to with A until a battle comes out (the map is entered again after a rock with nothing under it), the battle is run from.
// Invented setup: A's Pokémon (with Rock Smash), the badge (Radical Red: and the HM in the bag) and the teleport. Emerald also with
// two players: after A's battle the guest asks for a joint save.
import { Duo, checkpointsOn } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, giveOwn, giveItem, setFlag, runFromBattle, pos, posStr } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { synced } from './joint-save.mjs';
import { REC } from '../lib/addr.mjs';

export const title = 'a smashed rock that brought a wild battle: the player is free afterwards, and saving works at once';
// map, the tile under a rock, the badge the rock asks for (flag id), and Radical Red's HM06 (its rock asks for the item)
const KANTO = { cave: [1, 99], byRock: [40, 8], badge: 0x825 };
const GAME = { bpee: { cave: [24, 9], byRock: [5, 15], badge: 0x869, pair: true }, bpre: KANTO, rr41: { ...KANTO, item: 344 } }[REC.id];
export function skip() {
  return GAME ? undefined : `map and flag numbers for Emerald, FireRed and Radical Red (USA) only; the active ROM is ${REC.id}`;
}

const ROCK_SMASH = 249;
const lua = (e, x) => e.lua(`return tostring(${x})`);

const status = (e) => e.r8(A.sGlobalScriptContextStatus);
const lock = (e) => e.r8(A.sLockFieldControls);

// A smashes rocks until one brings a wild battle, runs from it and takes a step on the map
async function rockBattle(t, d, a) {
  const tap = async (key, after) => { await a.keys(key); await d.step(4); await a.keys(0); await d.step(after); };
  await giveOwn(a, { level: 100, exp: 1059860, hp: 300, stat: 300, moves: [[ROCK_SMASH, 15]] });
  await setFlag(a, GAME.badge);
  if (GAME.item) await giveItem(a, GAME.item);

  let tries = 0, battle = false;
  while (!battle && tries < 80) {
    tries++;
    await teleport(d, a, ...GAME.cave, ...GAME.byRock);
    await tap(KEY.UP, 20);
    await tap(KEY.A, 30);
    // the question, the message, the field move, the break: A on every text until a battle or the end of the script
    for (let i = 0; i < 80; i++) {
      if (!(await inOverworld(a))) { battle = true; break; }
      if (i > 3 && (await status(a)) !== 0 && (await lock(a)) === 0) break;
      await tap(KEY.A, 20);
    }
  }
  t.check('a smashed rock brought out a wild battle', battle, `${tries} rocks`);
  if (!battle) return false;
  await d.step(200);
  t.check('run from it', await runFromBattle(a));
  const back = await d.until(async () => (await inOverworld(a)) && (await lock(a)) === 0, { max: 1200 });
  await d.step(60);
  const before = await pos(a);
  let after = before;
  for (const key of [KEY.DOWN, KEY.LEFT, KEY.RIGHT, KEY.UP]) { // the walls round a rock differ by place
    await a.keys(key); await d.step(20); await a.keys(0); await d.step(20);
    after = await pos(a);
    if (before.x !== after.x || before.y !== after.y) break;
  }
  t.check('back on the map, the player walks without talking to anybody', back >= 0 && (before.x !== after.x || before.y !== after.y),
    `${posStr(before)} -> ${posStr(after)}; script status ${await status(a)}, controls ${await lock(a)}`);
  return true;
}

async function alone(t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a } = d;
  try {
    await checkpointsOn(a, { solo: true });
    await a.lua(`coop.host("127.0.0.1", ${d.ports.get(a)})`);
    await d.step(120);
    if (!(await rockBattle(t, d, a))) return;
    t.check('and counts as standing still for a checkpoint', (await lua(a, 'coop.client:_cp_still()')) === 'true',
      `script status ${await status(a)}, controls ${await lock(a)}`);

    const from = a.logs.length;
    const answer = await lua(a, 'coop.cp_save_solo()');
    for (let f = 0; f < 700 && (await lua(a, 'coop.client.cp_solo_want ~= nil')) === 'true'; f += 10) await d.step(10);
    const newest = await lua(a, 'coop.client.cp.idx.hand[1] and coop.client.cp.idx.hand[1].id or ""');
    const refused = a.logs.slice(from).filter((l) => /not saved: /.test(l));
    t.check('"Save now" saves it', answer === 'true' && newest !== '' && refused.length === 0,
      `answer ${answer}; newest ${newest || 'none'}; ${refused.join(' | ') || 'no refusal'}`);
  } finally {
    await d.close();
  }
}

const slot = (e) => e.lua('local c = coop.client; local p = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair] local s = p and p.slots["1"] return s and s.id or ""');

async function together(t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a, B: b } = d;
  try {
    await d.connect();
    await d.until(() => synced(d), { max: 600 });
    t.note('two players: A (the host) smashes the rock, B stays in town and asks for a joint save afterwards');
    if (!(await rockBattle(t, d, a))) return;
    await d.step(300);
    const from = [a.logs.length, b.logs.length];
    const answer = await lua(b, 'coop.cp_save(1)');
    const saved = await d.until(async () => (await slot(a)) !== '' && (await slot(a)) === (await slot(b)), { max: 900 });
    const said = [...a.logs.slice(from[0]), ...b.logs.slice(from[1])].filter((l) => /not saved|walking around/.test(l));
    t.check("the guest's joint save is taken by both", answer === 'true' && saved >= 0,
      `answer ${answer}; A ${(await slot(a)) || 'none'}, B ${(await slot(b)) || 'none'}; ${said.join(' | ') || 'no refusal'}`);
  } finally {
    await d.close();
  }
}

export default async function (t, states) {
  await alone(t, states);
  if (GAME.pair) await together(t, states);
}
