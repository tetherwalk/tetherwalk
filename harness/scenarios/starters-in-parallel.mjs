// SPDX-License-Identifier: GPL-3.0-or-later

// starters-in-parallel: the starters in parallel. Birch's bag is a
// shared scene: both players open the choice at the same time, each in their own game. The first to confirm a ball takes it;
// for the other it shows as taken (A on it, or YES on it, is refused with the native SE_FAILURE and the cursor stays) and they
// pick from the two left. Pick and first battle are one per-player step: the first one back waits ("Waiting for <partner>'s
// choice...") until the other is back too. The rival keeps the third: VAR_STARTER_MON ends up giving it in both games.
// Two runs: (1) the same ball on the same frame (the host keeps it, the guest backs out with B and takes Mudkip); (2) the
// guest confirms first (the host's A on that ball is refused), and the host leaves its confirm with B and comes back.
// Invented memory setup (it does not exist in the game): the new game's two players are put by Birch's bag on Route 101 with
// the scene of the rescue (bag, Birch and Zigzagoon visible, VAR_ROUTE101_STATE 2), A south of the bag and B east of it.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { sym, K, SPECIES, PLACE } from '../lib/addr.mjs';
import { A, pos, posStr, inOverworld, warpVia, flag, setVar, varGet, partyMon } from '../lib/game.mjs';
import { msgAny } from '../lib/msg.mjs';

export const unlocked = true;
export const title = 'starters in parallel: both choose at once, the first to confirm takes the ball, the rival keeps the third';

export const FLAG = { POKEMON_GET: 0x860, SETTLED: 0x20, BAG: 0x2BC, BIRCH_BATTLE: 0x2D0, ZIGZAGOON: 0x2EE };
export const VAR = { STARTER: 0x23, ROUTE101: 0x60 };
// species ids by name: pret's internal ids on the vanilla games, the national numbers on the expansion (an expansion hack, a game)
export const { TREECKO, TORCHIC, MUDKIP } = SPECIES;
const TASK_STARTER = A.Task_HandleStarterChooseInput | 1;

export async function clearFlag(e, id) {
  const p = await e.r32(A.gSaveBlock1Ptr);
  const a = p + K.SB1_FLAGS + (id >> 3);
  await e.w8(a, (await e.r8(a)) & ~(1 << (id & 7)));
}
// The starter scene's selection (0 Treecko, 1 Torchic, 2 Mudkip), or -1 if the scene is not waiting for a choice
async function choosing(e) {
  const b = await e.rr(A.gTasks, 16 * 0x28);
  for (let i = 0; i < 16; i++) if (b.readUInt32LE(i * 0x28) === TASK_STARTER && b[i * 0x28 + 4]) return b.readInt16LE(i * 0x28 + 8);
  return -1;
}
export const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const lua = (e, x) => e.lua(`return tostring(${x})`);
// the ball this game's confirm is open on ("nil" = on the balls or off the screen), and the stub's refusal byte
const confirming = (e) => lua(e, 'coop.client.pick and coop.client.pick.want');
const refusal = (e) => lua(e, 'coop.client.box:u8("PICK_REFUSE")').then(Number);

// Plays a player's way through the scene, the first battle and Birch's texts with A, except "no" (B) to the first yes/no,
// the nickname. Birch then asks "go meet my kid?" until the answer is yes. Stops when the player is free with the starter.
const YESNO_WAIT = sym('Std_MsgboxYesNo') + 9; // Std_MsgboxYesNo after its yesnobox (pret, reference only): the box waits for an answer
// `also`: the partner, who plays the same moment in its own game. Each game picks its own key from its own script and counts its own
// yes/no boxes: the two drift apart (German and French Emerald at 0 ms: their longer texts put B behind A, so A's B for the
// nickname box hit B's game elsewhere, B named its starter and answered Birch's question otherwise, and the "agree" answer rule asked
// again until the presses ran out). A game already free with its starter presses nothing (an A there talks to the lab's people).
export async function playThrough(d, e, { max = 900, also = null, stop = null } = {}) {
  const games = [e, ...(also ? [also] : [])].map((x) => ({ x, asked: 0, prev: 0 }));
  const done = async (x) => (await free(x)) && (await x.r8(A.gPlayerPartyCount)) > 0;
  for (let i = 0; i < max; i++) {
    const fin = [];
    for (const g of games) fin.push(await done(g.x));
    if (fin.every(Boolean) || (stop && stop())) return i;
    for (const [k, g] of games.entries()) {
      const ptr = await g.x.r32(A.sGlobalScriptContext + 8);
      if (ptr === YESNO_WAIT && g.prev !== YESNO_WAIT) g.asked++;
      g.prev = ptr;
      await g.x.keys(fin[k] ? 0 : ptr === YESNO_WAIT && g.asked === 1 ? KEY.B : KEY.A);
    }
    await d.step(4);
    for (const g of games) await g.x.keys(0);
    await d.step(10);
  }
  return -1;
}

// Both new games by the bag, connected; A talks to the bag: the shared scene opens the choice in both games
export async function atTheBalls(t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  await openBag(t, d);
  return d;
}
export async function openBag(t, d) {
  for (const e of [d.A, d.B]) {
    for (const f of [FLAG.BAG, FLAG.BIRCH_BATTLE, FLAG.ZIGZAGOON]) await clearFlag(e, f);
    await setVar(e, VAR.ROUTE101, 2);
    // A game: the Hoenn set of starters (the player's own choice in the house there, PLACE.starterGen)
    if (PLACE.starterGen) await setVar(e, PLACE.starterGen.var, PLACE.starterGen.value);
  }
  await warpVia(d.B, 0, 16, 8, 14, { adv: (n) => d.step(n) });
  await warpVia(d.A, 0, 16, 7, 15, { adv: (n) => d.step(n) });
  await d.step(60);
  await d.A.press(KEY.UP, 2, 10); await d.step(10);
  await d.A.press(KEY.A, 4, 4);
  const open = await d.until(async () => (await choosing(d.A)) >= 0 && (await choosing(d.B)) >= 0, { max: 900 });
  t.check('A talks to the bag: the starter choice opens in both games at once (a shared scene, nobody waits first)', open >= 0,
    `${open} frames; A ${await choosing(d.A)} ${posStr(await pos(d.A))}, B ${await choosing(d.B)} ${posStr(await pos(d.B))}`);
  await d.step(30);
}

// Both press the same key on the same frame
async function both(d, key, wait = 30) {
  await d.A.keys(key); await d.B.keys(key); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(wait);
}

// Both play their own first battle and the rest of the scene, then the lab (shared); the first one back waits for the other
// `alone`: A plays its own battle first while B has not started on its own, so A stands at the step barrier and is told so again
async function finishBoth(t, d, { alone = false } = {}) {
  const fromA = d.A.logs.length, fromB = d.B.logs.length;
  if (alone) await waitsAlone(t, d, fromA);
  const used = await playThrough(d, d.A, { max: 1500, also: d.B });
  const steps = (e, from) => e.logs.slice(from).filter((l) => msgAny(['note.wait_partner', 'note.wait_accept'], ['story step']).test(l)).join(' | ');
  const went = d.A.hasLog(/story step 1 of scene \d+: both done/, fromA) && d.B.hasLog(/story step 1 of scene \d+: both done/, fromB);
  t.check('each plays its own first battle; both go on together after it (the per-player step barrier)', used >= 0 && went,
    `${used} presses; A ${steps(d.A, fromA)}; B ${steps(d.B, fromB)}`);
}

async function waitsAlone(t, d, from) {
  const re = msgAny(['story.wait_choice', 'story.wait_battle']); // the text of the step's screen
  const said = (e) => e.logs.slice(from).filter((l) => re.test(l)).length;
  await playThrough(d, d.A, { max: 1500, stop: () => said(d.A) > 0 });
  const once = said(d.A);
  await d.step(660);
  const twice = said(d.A);
  await d.step(1200);
  t.check('the first one back waits and is told why, again after 10 s and then every 20 s; the partner is told nothing',
    once === 1 && twice === 2 && said(d.A) === 3 && said(d.B) === 0, `${once} -> ${twice} -> ${said(d.A)} notices, B ${said(d.B)}`);
}

async function rivalKeeps(t, d, want, monA, monB) {
  const settled = await d.until(async () => (await flag(d.A, FLAG.SETTLED)) === 1 && (await flag(d.B, FLAG.SETTLED)) === 1, { max: 1200 });
  const vA = await varGet(d.A, VAR.STARTER), vB = await varGet(d.B, VAR.STARTER);
  t.check(`the rival keeps the third: VAR_STARTER_MON ${want} in both games`, settled >= 0 && vA === want && vB === want,
    `settled ${settled}, A ${vA}, B ${vB}`);
  const [a, b] = [(await partyMon(d.A, 0)).species, (await partyMon(d.B, 0)).species];
  t.check('each keeps their own starter', a === monA && b === monB, `A ${a}, B ${b}`);
}

// ---- a hack's own starter screen -----------------------
// The screen's task moves through choose (the cursor on the rows), move (the cursor's animation), confirm (A gives at once) and
// given (the nickname question); the cursor is a u16 in the screen's own state (K.PICK_SEL_PTR, +K.PICK_SEL_AT).
const SCREEN_STATES = () => [K.PICK_CHOOSE, K.PICK_MOVE, K.PICK_CONFIRM, K.PICK_GIVEN];
// { state: 'choose' | 'move' | 'confirm' | 'given', sel } of the screen's task, or null when the screen is not up
async function screenAt(e) {
  if ((await e.r32(A.gMain + 4)) !== K.PICK_SCREEN) return null;
  const b = await e.rr(A.gTasks, 16 * 0x28), names = ['choose', 'move', 'confirm', 'given'];
  for (let i = 0; i < 16; i++) {
    const k = SCREEN_STATES().indexOf(b.readUInt32LE(i * 0x28));
    if (k >= 0 && b[i * 0x28 + 4]) return { state: names[k], sel: await e.r16((await e.r32(K.PICK_SEL_PTR)) + K.PICK_SEL_AT) };
  }
  return null;
}
const stateOf = async (e) => { const s = await screenAt(e); return s ? `${s.state} ${s.sel}` : 'off'; };
const rowSpecies = (e, i) => e.r16(K.PICK_TABLE + i * K.PICK_ROW);

// Both games in the house of the new game (PLACE.starterScreen), connected; VAR_STARTER_MON 0 on the same frame: the house's frame
// script opens the hack's screen in both at once
async function atTheScreen(t, states) {
  const S = PLACE.starterScreen;
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  await warpVia(d.B, S.group, S.map, S.b[0], S.b[1], { adv: (n) => d.step(n) });
  await warpVia(d.A, S.group, S.map, S.a[0], S.a[1], { adv: (n) => d.step(n) });
  await d.step(60);
  const party = [await d.A.r8(A.gPlayerPartyCount), await d.B.r8(A.gPlayerPartyCount)];
  for (const e of [d.A, d.B]) await setVar(e, VAR.STARTER, 0);
  const open = await d.until(async () => (await screenAt(d.A))?.state === 'choose' && (await screenAt(d.B))?.state === 'choose', { max: 900 });
  t.check('VAR_STARTER_MON 0 in the house: the hack\'s starter screen opens in both games at once (nobody waits first)', open >= 0,
    `${open} frames; A ${await stateOf(d.A)} ${posStr(await pos(d.A))}, B ${await stateOf(d.B)} ${posStr(await pos(d.B))}`);
  await d.step(30);
  return { d, party };
}

// After the give: B to the nickname question, then each plays the screen's way out until free in the field with one Pokemon more
async function screenOut(t, d, party, wantA, wantB, rowA, rowB) {
  let freeAt = -1;
  for (let i = 0; i < 120 && freeAt < 0; i++) {
    for (const e of [d.A, d.B]) {
      const s = await screenAt(e);
      if (!(await free(e))) { await e.keys(s?.state === 'given' ? KEY.B : (s ? 0 : KEY.B)); }
    }
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(10);
    if ((await free(d.A)) && (await free(d.B))) freeAt = i;
  }
  const got = [];
  for (const [k, e] of [[0, d.A], [1, d.B]]) {
    const n = await e.r8(A.gPlayerPartyCount);
    got.push({ n, mon: n > party[k] ? (await partyMon(e, n - 1)).species : -1, v: await varGet(e, VAR.STARTER) });
  }
  t.check('each keeps their own starter: one Pokemon more, VAR_STARTER_MON its species, free in the field', freeAt >= 0
    && got[0].n === party[0] + 1 && got[1].n === party[1] + 1 && got[0].mon === wantA && got[1].mon === wantB && got[0].v === wantA && got[1].v === wantB,
    `${freeAt}; A ${JSON.stringify(got[0])} want ${wantA}, B ${JSON.stringify(got[1])} want ${wantB}`);
  // the "sc" message's k: each game holds the partner's row as its taken one past the screen (a later screen, a reconnect)
  const seen = await d.until(async () => (await lua(d.A, 'coop.client.peer_sc and coop.client.peer_sc.k')) === String(rowB)
    && (await lua(d.B, 'coop.client.peer_sc and coop.client.peer_sc.k')) === String(rowA), { max: 300 });
  t.check('each game knows the partner\'s row (the "sc" message\'s k), so it stays taken past the screen', seen >= 0,
    `A sees ${await lua(d.A, 'coop.client.peer_sc and coop.client.peer_sc.k')} (want ${rowB}), B sees ${await lua(d.B, 'coop.client.peer_sc and coop.client.peer_sc.k')} (want ${rowA})`);
}

async function hackScreen(t, states) {
  const S = PLACE.starterScreen;
  t.note(`invented setup: both games in ${S.name} with VAR_STARTER_MON set back to 0 (the hack's frame script opens its screen); A at (${S.a}), B at (${S.b})`);
  // ---- run 1: the same row (the cursor's first one) confirmed by both on the same frame
  let { d, party } = await atTheScreen(t, states);
  try {
    const row = (await screenAt(d.A)).sel;
    const sp = await rowSpecies(d.A, row);
    await both(d, KEY.A, 40); // A on the row: both confirms open
    const c0 = [await stateOf(d.A), await stateOf(d.B)];
    await both(d, KEY.A, 40); // A again in both on the same frame: the give
    t.check(`same row on the same frame: the host gets row ${row} (${sp}), the guest's A is refused (its confirm stays)`,
      (await screenAt(d.A))?.state === 'given' && (await screenAt(d.B))?.state === 'confirm' && (await refusal(d.B)) === 2,
      `confirms ${c0.join(' / ')}; A ${await stateOf(d.A)}; B ${await stateOf(d.B)} refuse ${await refusal(d.B)}`);
    await d.B.press(KEY.B, 4, 30); await d.step(20); // back to the rows
    const s0 = await stateOf(d.B);
    await d.B.press(KEY.A, 4, 4); await d.step(30); // A on the host's row: taken
    t.check(`back on the rows, A on row ${row} (taken) is refused: the cursor stays`, s0 === `choose ${row}` && (await stateOf(d.B)) === `choose ${row}`,
      `${s0} -> ${await stateOf(d.B)}`);
    await d.B.press(KEY.RIGHT, 4, 20); await d.step(20);
    const rowB = (await screenAt(d.B)).sel, spB = await rowSpecies(d.B, rowB);
    await d.B.press(KEY.A, 4, 4); await d.step(40);
    await d.B.press(KEY.A, 4, 4); await d.step(30);
    t.check(`the guest takes row ${rowB} (${spB}) from the ones left`, (await screenAt(d.B))?.state === 'given', await stateOf(d.B));
    await screenOut(t, d, party, sp, spB, row, rowB);
  } finally { await d.close(); }

  // ---- run 2: the guest confirms first; the host leaves its own confirm with B and comes back
  ({ d, party } = await atTheScreen(t, states));
  try {
    const row = (await screenAt(d.B)).sel, sp = await rowSpecies(d.B, row);
    await d.B.press(KEY.A, 4, 4); await d.step(40); // the guest: A on the row, the confirm
    await d.B.press(KEY.A, 4, 4); await d.step(30); // A: the give
    t.check('the guest confirms first: its pick goes through', (await screenAt(d.B))?.state === 'given', await stateOf(d.B));
    const s0 = await stateOf(d.A);
    await d.A.press(KEY.A, 4, 4); await d.step(30);
    t.check('the host\'s A on the guest\'s row is refused (the cursor stays)', s0 === `choose ${row}` && (await stateOf(d.A)) === `choose ${row}`,
      `${s0} -> ${await stateOf(d.A)}`);
    await d.A.press(KEY.LEFT, 4, 20); await d.step(20);
    const rowA = (await screenAt(d.A)).sel, spA = await rowSpecies(d.A, rowA);
    await d.A.press(KEY.A, 4, 4); await d.step(40); // the confirm
    const c1 = await confirming(d.A);
    await d.A.press(KEY.B, 4, 30); await d.step(20); // leaves it with B
    const c2 = await confirming(d.A), hostClaim = await lua(d.A, 'coop.client.claims.h');
    t.check(`the host opens row ${rowA}'s confirm and leaves it with B: its claim is released`, c1 === String(rowA) && c2 === 'nil' && hostClaim === 'nil',
      `confirm ${c1} -> ${c2}, host claim ${hostClaim}`);
    await d.A.press(KEY.A, 4, 4); await d.step(40);
    await d.A.press(KEY.A, 4, 4); await d.step(30);
    t.check(`the host comes back to row ${rowA} (${spA}) and takes it`, (await screenAt(d.A))?.state === 'given', await stateOf(d.A));
    await screenOut(t, d, party, spA, sp, rowA, row);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (PLACE.starterScreen) return hackScreen(t, states);
  if (PLACE.startersWhy) { t.note(`this scene does not exist on this game: ${PLACE.startersWhy}`); return; }
  // ---- run 1: the same ball (Torchic, the cursor's default) confirmed by both on the same frame
  t.note('invented setup: both new games at Birch\'s bag on Route 101 (rescue scene), A at (7,15) south of it, B at (8,14) east of it');
  let d = await atTheBalls(t, states);
  try {
    await both(d, KEY.A, 60); // A on Torchic: both confirms open
    await both(d, KEY.A, 60); // YES in both on the same frame
    const aDone = (await choosing(d.A)) < 0 && (await confirming(d.A)) === 'nil';
    t.check('same ball on the same frame: the host keeps Torchic, the guest\'s YES is refused (its confirm stays open)',
      aDone && (await confirming(d.B)) === '1' && (await refusal(d.B)) === 2,
      `A confirm ${await confirming(d.A)} choosing ${await choosing(d.A)}; B confirm ${await confirming(d.B)} refuse ${await refusal(d.B)}`);
    await d.B.press(KEY.B, 4, 30); await d.step(30); // back to the balls
    const s0 = await choosing(d.B);
    await d.B.press(KEY.A, 4, 4); await d.step(40); // A on Torchic: taken
    t.check('back on the balls, A on Torchic (taken) is refused: the cursor stays', s0 === 1 && (await choosing(d.B)) === 1,
      `selection ${s0} -> ${await choosing(d.B)}`);
    await d.B.press(KEY.RIGHT, 4, 20); await d.step(10);
    await d.B.press(KEY.A, 4, 4); await d.step(60);
    await d.B.press(KEY.A, 4, 4); await d.step(30);
    t.check('the guest takes Mudkip from the two left', (await choosing(d.B)) < 0, `choosing ${await choosing(d.B)}`);
    await finishBoth(t, d, { alone: true });
    await rivalKeeps(t, d, 2, TORCHIC, MUDKIP); // rival Treecko: VAR_STARTER_MON 2
  } finally { await d.close(); }

  // ---- run 2: the guest confirms Torchic first; the host leaves its own confirm with B and comes back
  d = await atTheBalls(t, states);
  try {
    await d.B.press(KEY.A, 4, 4); await d.step(60); // guest: A on Torchic, the confirm
    await d.B.press(KEY.A, 4, 4); await d.step(30); // YES
    t.check('the guest confirms first: its pick goes through', (await choosing(d.B)) < 0, `choosing ${await choosing(d.B)}`);
    const s0 = await choosing(d.A);
    await d.A.press(KEY.A, 4, 4); await d.step(40);
    t.check('the host\'s A on the guest\'s ball is refused (the cursor stays)', s0 === 1 && (await choosing(d.A)) === 1,
      `selection ${s0} -> ${await choosing(d.A)}`);
    await d.A.press(KEY.LEFT, 4, 20); await d.step(10);
    await d.A.press(KEY.A, 4, 4); await d.step(60); // A on Treecko: the confirm
    const c1 = await confirming(d.A);
    await d.A.press(KEY.B, 4, 30); await d.step(30); // leaves it with B
    const c2 = await confirming(d.A), hostClaim = await lua(d.A, 'coop.client.claims.h');
    t.check('the host opens Treecko\'s confirm and leaves it with B: its claim is released', c1 === '0' && c2 === 'nil' && hostClaim === 'nil',
      `confirm ${c1} -> ${c2}, host claim ${hostClaim}`);
    await d.A.press(KEY.A, 4, 4); await d.step(60);
    await d.A.press(KEY.A, 4, 4); await d.step(30);
    t.check('the host comes back to Treecko and takes it', (await choosing(d.A)) < 0, `choosing ${await choosing(d.A)}`);
    await finishBoth(t, d);
    await rivalKeeps(t, d, 1, TREECKO, TORCHIC); // rival Mudkip: VAR_STARTER_MON 1
  } finally { await d.close(); }
}
