// SPDX-License-Identifier: GPL-3.0-or-later

// ground-items-per-player: ground items and hidden items belong to each player. A takes the Potion from the Poké Ball on
// Route 102; B, who is nearby, does not receive it, the flag is not synced, the Poké Ball stays in B's game and B takes its own
// Potion. The same for the hidden Rare Candy in Petalburg City (11,29): each player finds their own.
// Invented memory setup (it does not exist in the game): both appear next to the item with the test notice.
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, flag, bagCount, objActive, runScript, goTo, setVar } from '../lib/game.mjs';
import { PLACE, K } from '../lib/addr.mjs';
import { bothAt } from './shared-hm-tm-key-items.mjs';

export const title = 'ground and hidden items: each player picks up their own';
export const unlocked = true;

// the places per ROM (PLACE.items): on Emerald the Potion on Route 102 and Petalburg City's hidden Rare Candy at (11,29), found
// facing down from (11,28)
// PLACE.itemsWhy: why this game has no such places yet; the scenario returns with them. PLACE.items.ball
// null: no ground item to pick (PLACE.items.ballWhy, a game)
const IB = PLACE.items?.ball, IH = PLACE.items?.hidden ?? {};
const POTION = IB?.item, POTION_FLAG = IB?.flag, BALL_LID = IB?.lid;
const RARE_CANDY = IH.item, CANDY_FLAG = IH.flag;
// both with Repel where the place is tall grass (VAR_REPEL_STEP_COUNT)
const repel = PLACE.items?.repel ? async (x) => { for (const e of [x.A, x.B]) await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250); } : null;
const tap = async (d, e, key) => { await e.keys(KEY[key]); await d.step(4); await e.keys(0); await d.step(16); };
// Faces south without a key (a tap would step if the player already faces that way): the player object's facing direction
// (gObjectEvents[gPlayerAvatar.objectEventId] +0x18, low nibble; 1 = south)
async function faceSouth(e) {
  const o = A.gObjectEvents + (await e.r8(A.gPlayerAvatar + 5)) * 0x24 + 0x18;
  await e.w8(o, ((await e.r8(o)) & 0xF0) | 1);
}

export default async function (t, states) {
  if (PLACE.itemsWhy) { t.note(`no ground or hidden item places on this game yet: ${PLACE.itemsWhy}`); return; }
  let d;
  if (!IB) t.note(`no ground item: ${PLACE.items.ballWhy}`);
  else {
  d = await bothAt(states, IB.group, IB.map, IB.a, IB.b, repel); // Emerald: the Potion's Poké Ball is at (11,15)
  try {
    const n0 = [await bagCount(d.A, POTION), await bagCount(d.B, POTION)];
    t.check(`setup: both on ${IB.where} and the Poké Ball in both games`,
      (await objActive(d.A, BALL_LID)) && (await objActive(d.B, BALL_LID)) && (await flag(d.A, POTION_FLAG)) === 0,
      `A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}; Potions A ${n0[0]} B ${n0[1]}`);
    await tap(d, d.A, IB.face);
    const presses = await runScript(d, d.A);
    await d.step(120);
    const n1 = [await bagCount(d.A, POTION), await bagCount(d.B, POTION)];
    t.check(`A takes the ${IB.name} (one) and B receives nothing`, n1[0] === n0[0] + 1 && n1[1] === n0[1],
      `${IB.name}s A ${n0[0]} -> ${n1[0]}, B ${n0[1]} -> ${n1[1]} (script ${presses} presses); A's deliveries: ${d.A.logs.filter((l) => /delivery/.test(l)).join(' / ') || 'none'}`);
    t.check('the flag is not synced: the Poké Ball is gone for A and still there for B',
      (await flag(d.A, POTION_FLAG)) === 1 && (await flag(d.B, POTION_FLAG)) === 0 && !(await objActive(d.A, BALL_LID)) && (await objActive(d.B, BALL_LID)),
      `flag A ${await flag(d.A, POTION_FLAG)} B ${await flag(d.B, POTION_FLAG)}`);
    // B goes where A was and presses A facing the Ball: its own Potion
    await d.walk(d.A, IB.aside, 1); // A steps aside (Emerald: to (9,15))
    const pB = await goTo(d.B, IB.a[0], IB.a[1], { maxSteps: 20, onStep: () => d.step(2) });
    await tap(d, d.B, IB.face);
    const again = await runScript(d, d.B);
    await d.step(60);
    t.check(`B at the Poké Ball's spot presses A and takes its own ${IB.name}; A gets nothing more`,
      pB.x === IB.a[0] && pB.y === IB.a[1] && again > 0 && (await bagCount(d.B, POTION)) === n0[1] + 1 && (await bagCount(d.A, POTION)) === n1[0]
      && !(await objActive(d.B, BALL_LID)),
      `B ${posStr(pB)}; script ${again}; Potions A ${await bagCount(d.A, POTION)} B ${await bagCount(d.B, POTION)}`);
  } finally { await d.close(); }
  }

  // ---- hidden item: both find it (Emerald: the Rare Candy in Petalburg City)
  d = await bothAt(states, IH.group, IH.map, IH.at, IH.at, repel);
  try {
    const c0 = [await bagCount(d.A, RARE_CANDY), await bagCount(d.B, RARE_CANDY)];
    await faceSouth(d.A);
    const pa = await runScript(d, d.A);
    await d.step(120);
    const c1 = [await bagCount(d.A, RARE_CANDY), await bagCount(d.B, RARE_CANDY)];
    t.check(`A finds the hidden ${IH.name}; B receives nothing and its flag stays clear`,
      c1[0] === c0[0] + 1 && c1[1] === c0[1] && (await flag(d.A, CANDY_FLAG)) === 1 && (await flag(d.B, CANDY_FLAG)) === 0,
      `A ${posStr(await pos(d.A))} script ${pa}; ${IH.name} A ${c0[0]} -> ${c1[0]}, B ${c0[1]} -> ${c1[1]}; flag B ${await flag(d.B, CANDY_FLAG)}`);
    await faceSouth(d.B);
    const pb = await runScript(d, d.B);
    await d.step(60);
    t.check(`B finds its own ${IH.name} in the same spot`, (await bagCount(d.B, RARE_CANDY)) === c0[1] + 1 && (await bagCount(d.A, RARE_CANDY)) === c1[0],
      `B ${posStr(await pos(d.B))} script ${pb}; ${IH.name} A ${await bagCount(d.A, RARE_CANDY)} B ${await bagCount(d.B, RARE_CANDY)}`);
  } finally { await d.close(); }
}
