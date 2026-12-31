// SPDX-License-Identifier: GPL-3.0-or-later

// shared-scene-drop: one player's network goes away for a few seconds in the middle of a shared scene and comes back under
// SCENE_GRACE, so the scene is not rolled back. The one who stayed reads on, nobody stays locked, both scripts end, both walk.
// (1)-(3) the written scene of screen-sync-shared-scene (page break, wait for a button, yes/no, last box) in "both" mode: B drops
// at the first box; at the yes/no with A's answer already given; at the yes/no with no answer yet.
// (4)-(6) a real one (the rival's scene of shared-scene-after-battle): B drops at its first box, for about 4 s, for 7 s (the second try
// to come back) and for 18 s: past SCENE_GRACE, both games go back to before the scene and it replays.
// Invented setup: as in those two scenarios.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, inOverworld, givePokemon, setFlag, setVar, varGet, warpVia } from '../lib/game.mjs';
import { FAMILY, PLACE } from '../lib/addr.mjs';
import { clearFlag } from './starters-in-parallel.mjs';
import { writeScene, startScene, where } from './screen-sync-shared-scene.mjs';
import { SCENES, TAUROS, L50, free, key, shared } from './shared-scene-after-battle.mjs';
import { pairState } from './first-rival-battle.mjs';
import { msgAny } from '../lib/msg.mjs';

export const unlocked = true;
export const title = 'a player drops and returns in the middle of a shared scene: the other reads on, both end it and walk';

const str = (e, x) => e.lua(`return tostring(${x})`);
const present = async (e) => (await str(e, 'coop.client.partner_present')) === 'true';
const tap = async (d, e, k, after = 40) => { await e.keys(KEY[k]); await d.step(4); await e.keys(0); await d.step(after); };
const back = (d) => d.until(async () => (await str(d.A, 'coop.client.partner_present and coop.client.synced')) === 'true'
  && (await str(d.B, 'coop.client.partner_present and coop.client.synced')) === 'true', { max: 2700 });
// the answer is NO: the cursor down before the press at a yes/no
const press = async (d, e) => { if ((await where(e)) === 'yesno') await tap(d, e, 'DOWN', 10); await tap(d, e, 'A'); };
const bothAt = async (d, w) => (await d.until(async () => (await where(d.A)) === w && (await where(d.B)) === w, { max: 600 })) >= 0;

async function walks(d, e) {
  const p0 = await pos(e);
  for (const dir of ['DOWN', 'LEFT', 'RIGHT', 'UP']) {
    const p = await d.walk(e, dir, 1);
    if (p.x !== p0.x || p.y !== p0.y) return true;
  }
  return false;
}

async function written(t, states, label, at, answered) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    await d.A.lua('coop.client:set_rule("dialogue", "both")'); await d.step(60);
    await writeScene(d.A); await writeScene(d.B);
    await Promise.all([startScene(d.A), startScene(d.B)]);
    await d.step(30);
    for (const w of ['page', 'button', 'yesno']) {
      await bothAt(d, w); await d.step(30);
      if (w === at) break;
      await tap(d, d.A, 'A', 20); await tap(d, d.B, 'A', 40);
    }
    const reached = (await where(d.A)) === at && (await where(d.B)) === at;
    if (answered) await press(d, d.A); // A's NO, waiting for B's
    t.check(`(${label}) both games at the ${at} before the drop`, reached && (await where(d.A)) === at, `A ${await where(d.A)}, B ${await where(d.B)}`);
    d.net.down(d.B);
    const away = await d.until(async () => !(await present(d.A)), { max: 600 });
    await d.step(60);
    // the stayer reads on: with an answer already given it goes through by itself; else a press takes it past the box
    let presses = 0;
    if (!answered) { await press(d, d.A); presses++; }
    else if ((await where(d.A)) === at) { t.note(`(${label}) A's answer given before the drop did not go through by itself`); await tap(d, d.A, 'A'); presses++; }
    await d.until(async () => (await where(d.A)) !== at, { max: 120 });
    t.check(`(${label}) B is away and A reads on`, away >= 0 && (await where(d.A)) !== at && presses <= (answered ? 0 : 1),
      `gone after ${away} frames; A ${await where(d.A)} after ${presses} press(es), B ${await where(d.B)}`);
    await d.step(150);
    d.net.up(d.B);
    const rejoin = await back(d);
    t.check(`(${label}) B comes back`, rejoin >= 0, `${rejoin} frames after the network`);
    await d.step(60);
    const seen = [];
    for (let n = 0; n < 16 && !((await where(d.A)) === 'end' && (await where(d.B)) === 'end'); n++) {
      seen.push(`${await where(d.A)}/${await where(d.B)}`);
      for (const e of [d.A, d.B]) if ((await where(e)) !== 'end') await press(d, e);
    }
    await d.step(60);
    const lock = [await d.A.r8(A.sLockFieldControls), await d.B.r8(A.sLockFieldControls)];
    t.check(`(${label}) both scripts end and nobody stays locked`, (await where(d.A)) === 'end' && (await where(d.B)) === 'end' && !lock[0] && !lock[1],
      `A ${await where(d.A)}, B ${await where(d.B)}, locks ${lock}; steps ${seen.join(' ')}`);
    const wa = await walks(d, d.A), wb = await walks(d, d.B);
    t.check(`(${label}) both walk after it`, wa && wb, `A ${wa}, B ${wb}`);
  } finally { await d.close(); }
}

// The client's first try to come back is 4 to 5 s after the loss, the next one 8 to 10 s later (lib/coop/net.lua _retry_delay):
// with the network back before either the scene goes on; with a longer outage the return is past SCENE_GRACE (16 s), so both games
// go back to before the scene and it replays.
async function real(t, states, label, outage) {
  const S = SCENES[FAMILY];
  if (!S || PLACE.rivalWhy) { t.note(`(${label}) the real scene does not exist on this game: ${PLACE.rivalWhy ?? FAMILY}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    await d.A.lua('coop.client:set_rule("dialogue", "both")'); await d.step(60);
    const strong = { species: TAUROS, level: 50, hp: 200, stat: 300, moves: [[33, 35]], exp: L50 };
    for (const e of [d.A, d.B]) {
      await givePokemon(e, strong);
      await S.setup(e); await clearFlag(e, S.hide); await setVar(e, S.var, 0);
      if (PLACE.moneyRoom) await e.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`);
    }
    await warpVia(d.B, S.group, S.map, ...S.b, { adv: (n) => d.step(n) });
    await warpVia(d.A, S.group, S.map, ...S.a, { adv: (n) => d.step(n) });
    await d.walk(d.A, 'UP', 1);
    const first = await d.until(async () => { const k = await key(d.A); return k !== '' && k === (await key(d.B)); }, { max: 900 });
    const k0 = await key(d.A);
    t.check(`(${label}) the rival's scene runs in both games`, first >= 0, `box ${k0 || '-'}`);
    const from = d.A.logs.length;
    d.net.down(d.B);
    const cut = d.A.frame;
    await d.until(async () => !(await present(d.A)), { max: 600 });
    await d.step(30);
    await tap(d, d.A, 'A', 30);
    const k1 = await key(d.A);
    t.check(`(${label}) B is away and A reads on`, k1 !== k0, `A ${k0} -> ${k1 || '-'}`);
    while (d.A.frame - cut < outage) await d.step(6);
    d.net.up(d.B);
    const rejoin = await back(d);
    const rolled = d.A.logs.slice(from).some((l) => msgAny(['note.scene_back', 'note.scene_back_fail']).test(l));
    t.check(`(${label}) B comes back`, rejoin >= 0, `${rejoin} frames after ${outage} without network`);
    if (outage < 600) t.check(`(${label}) the scene was not taken back`, !rolled, `rolled back ${rolled}`);
    else {
      t.check(`(${label}) the scene was taken back`, rolled, `rolled back ${rolled}`);
      await d.step(300);
      // the game's own box says why: read it before walking
      for (let i = 0; i < 12 && !((await free(d.A)) && (await free(d.B))); i++) for (const e of [d.A, d.B]) if (!(await free(e))) await tap(d, e, 'A');
      // gone back to before the scene, A was stepped off the trigger's tile: walking on starts it again (twice: the first may only turn)
      const at = `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`;
      if ((await free(d.A)) && (await free(d.B)) && (await varGet(d.A, S.var)) === 0) {
        for (let k = 0; k < 2 && (await free(d.A)); k++) await d.walk(d.A, 'UP', 1);
        await d.until(async () => !(await free(d.A)), { max: 300 });
      }
      t.note(`(${label}) after the return: ${at}; then A ${posStr(await pos(d.A))}, A ${(await free(d.A)) ? 'free' : 'in the scene'}; ${d.A.logs.slice(from).filter((l) => /lock-step|back to before/.test(l)).join(' | ')}`);
    }
    const games = [d.A, d.B], fought = [false, false], done = [false, false];
    for (let n = 0; n < 2000 && !(done[0] && done[1]); n++) {
      for (let i = 0; i < 2; i++) {
        const x = games[i], ow = await inOverworld(x);
        if (!ow) fought[i] = true;
        done[i] = fought[i] && ow && (await free(x)) && (await key(x)) === '';
        if (!done[i] && (!ow || (await key(x)) !== '')) await x.keys(KEY.A);
      }
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    await d.step(150);
    const st = [await varGet(d.A, S.var), await varGet(d.B, S.var)], story = [await shared(d.A), await shared(d.B)];
    if (!(done[0] && done[1])) for (const [n, e] of [['A', d.A], ['B', d.B]]) t.note(`(${label}) ${n}: ${e.logs.slice(-14).join(' | ').slice(0, 1800)}`);
    t.check(`(${label}) both scripts end and nobody stays locked`, done[0] && done[1],
      `free A ${await free(d.A)} B ${await free(d.B)}; box A ${await key(d.A) || '-'} B ${await key(d.B) || '-'}; pair A ${await pairState(d.A)} B ${await pairState(d.B)}`);
    t.check(`(${label}) both games hold the same story flags and vars`, st[0] !== 0 && st[0] === st[1] && story[0] === story[1],
      `scene var A ${st[0]} B ${st[1]}; ${story[0] === story[1] ? 'equal' : `A ${story[0]} | B ${story[1]}`}`);
    const wa = await walks(d, d.A), wb = await walks(d, d.B);
    t.check(`(${label}) both walk after it`, wa && wb, `A ${wa}, B ${wb}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  await written(t, states, 1, 'page', false);
  await written(t, states, 2, 'yesno', true);
  await written(t, states, 3, 'yesno', false);
  await real(t, states, 4, 210);
  await real(t, states, 5, 420);
  await real(t, states, 6, 1080);
}
