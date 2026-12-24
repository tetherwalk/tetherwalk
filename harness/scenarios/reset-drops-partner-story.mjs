// SPDX-License-Identifier: GPL-3.0-or-later

// reset-drops-partner-story: both save together; A resets the console without saving and picks CONTINUE while B still plays the
// game it has to leave. What B writes in its story until it loads the joint save (a badge, a story var, and the story snapshot a
// join sends) never enters A's loaded game; once B has loaded that save too, its new writes arrive as usual. Two cases, each its
// own pair: B writes while A is at the title and loading; B writes after A is in and B was already told to go back.
// Invented set-up (it does not exist in the game): B's writes are made straight into its memory, and the snapshot is asked for by
// raising the client's state_due (in a real run a rejoin raises it). chunk = 1: the cases are about when a message arrives.
import { KEY } from '../lib/emu.mjs';
import { flag, setFlag, setVar, varGet, inOverworld } from '../lib/game.mjs';
import { bothAt, SCENE_GIFT } from './shared-hm-tm-key-items.mjs';
import { step, UI } from './pair-trade.mjs';
import { synced, joint, lua, tap, saveFromMenu } from './joint-save.mjs';
import { continueGame } from './reset-without-saving.mjs';
import { cases } from './reset-partner-waits.mjs';
import { flagId } from '../lib/addr.mjs';

export const title = 'a reset: what the partner writes in the game it has to leave never enters the loaded one';
export const unlocked = true;

const SPOT = SCENE_GIFT;
export const skip = () => (SPOT ? undefined : 'this game has no story NPC gift spot (harness/lib/addr.mjs PLACE.gifts)');
const BADGE = flagId('FLAG_BADGE05_GET');
const VAR = 0x61; // a shared story var (story-flags-shared's)
const LOST = 20; // the values B writes in the game it leaves: 20 and up
const NEW = 6; // the value B writes once it is back

const has = async (e) => `badge ${await flag(e, BADGE)}, var ${await varGet(e, VAR)}`;
const told = async (e) => (await lua(e, 'coop.client.must_reload')) === 'true';
const ask = (e) => e.lua('coop.client.state_due = true');
const asked = async (e) => (await lua(e, 'coop.client.state_due')) !== 'true';

// both on joint save 1, neither with the badge
async function pairOnJointSave(t, states, tag, keep) {
  const d = keep(await bothAt(states, SPOT.group, SPOT.map, SPOT.a, SPOT.b));
  d.chunk = 1;
  await d.until(() => synced(d), { max: 600 });
  const saved = await saveFromMenu(d, d.B);
  const was = [await flag(d.A, BADGE), await varGet(d.A, VAR)];
  t.check(`${tag}: joint save 1 without the badge (precondition)`,
    saved.frames >= 0 && (await joint(d.A)) === 1 && (await joint(d.B)) === 1 && !was[0] && was[1] < LOST && was[1] !== NEW,
    `${saved.frames} frames; A ${await has(d.A)}; B ${await has(d.B)}`);
  return { d, was };
}

// B leaves its box, loads the joint save, and what it writes then is the pair's story again
async function backTogether(t, tag, d) {
  for (let i = 0; i < 30 && (await inOverworld(d.B)); i++) {
    if ((await step(d.B))?.ui === UI.SAY) await tap(d, d.B, KEY.A);
    await d.step(20);
  }
  const back = await continueGame(d, d.B);
  const both = await d.until(() => synced(d), { max: 1800 });
  await d.step(120);
  t.check(`${tag}: B loads joint save 1 too and both are together (precondition)`, back >= 0 && both >= 0, `B back ${back}, synced ${both}`);
  await setVar(d.B, VAR, NEW);
  const got = await d.until(async () => (await varGet(d.A, VAR)) === NEW, { max: 600 });
  t.check(`${tag}: B's write after it is back reaches A`, got >= 0, `A ${await has(d.A)}; B ${await has(d.B)}`);
}

async function whileLoading(t, states, keep) {
  const tag = 'loading';
  const { d, was } = await pairOnJointSave(t, states, tag, keep);
  await d.A.reset();
  // every 30 frames until B is told to go back: A at the title, in CONTINUE (the recap included) and just in
  const raw = d.step.bind(d);
  let writing = true, since = 30, n = 0, away = 0;
  d.step = async (frames) => {
    for (let left = frames; left > 0; left -= 1) {
      await raw(1);
      if (!writing || ++since < 30) continue;
      since = 0;
      if (await told(d.B)) { writing = false; continue; }
      await setFlag(d.B, BADGE);
      await setVar(d.B, VAR, LOST + (n++ % 40));
      await ask(d.B);
      if (!(await inOverworld(d.A))) away++;
    }
  };
  const aBack = await continueGame(d, d.A);
  const knows = await d.until(() => told(d.B), { max: 1200 });
  writing = false;
  d.step = raw;
  await d.step(300); // nothing may come late
  t.check(`${tag}: B wrote while A was not in its game yet, then was told to go back (precondition)`,
    aBack >= 0 && away > 0 && knows >= 0 && (await flag(d.B, BADGE)) === 1, `A back ${aBack}; ${n} writes, ${away} with A away; B ${await has(d.B)}`);
  t.check(`${tag}: A's loaded game has none of what B wrote`, (await flag(d.A, BADGE)) === 0 && (await varGet(d.A, VAR)) === was[1],
    `A ${await has(d.A)}; B ${await has(d.B)}`);
  await backTogether(t, tag, d);
  return d;
}

async function afterTheLoad(t, states, keep) {
  const tag = 'loaded';
  const { d, was } = await pairOnJointSave(t, states, tag, keep);
  await d.A.reset();
  const aBack = await continueGame(d, d.A);
  const knows = await d.until(() => told(d.B), { max: 1200 });
  t.check(`${tag}: A is back on its save and B was told to go back, still in its game (precondition)`,
    aBack >= 0 && knows >= 0 && (await inOverworld(d.B)) && (await flag(d.A, BADGE)) === 0 && (await varGet(d.A, VAR)) === was[1],
    `A back ${aBack}, told ${knows}; A ${await has(d.A)}; B ${await has(d.B)}`);
  await setFlag(d.B, BADGE);
  await setVar(d.B, VAR, LOST);
  await ask(d.B);
  await d.step(300);
  t.check(`${tag}: B's game sent its story snapshot meanwhile (precondition)`, (await asked(d.B)) && (await told(d.B)) && (await flag(d.B, BADGE)) === 1,
    `B ${await has(d.B)}`);
  t.check(`${tag}: A's loaded game has none of what B wrote`, (await flag(d.A, BADGE)) === 0 && (await varGet(d.A, VAR)) === was[1],
    `A ${await has(d.A)}; B ${await has(d.B)}`);
  await backTogether(t, tag, d);
  return d;
}

export default async function (t, states) {
  await cases(t, [['loading', (keep) => whileLoading(t, states, keep)], ['loaded', (keep) => afterTheLoad(t, states, keep)]]);
}
