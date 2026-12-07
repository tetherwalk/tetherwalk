// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-intro-siblings-mixed: FireRed's intro with the setting `siblings` = "mixed", from power-on to the player's room.
// frlg-intro-lockstep's flow (names, rivals, the synced pages) with the host's rule `siblings` set to "mixed": nobody's gender is forced.
// Two cases, each at 0 ms and at COOP_NET=80/30 (seed 1), both players pressing every shared page on the same frames:
//   "girl/boy": A (Player 1, the host) picks the girl first, B (Player 2) picks the boy later;
//   "boy/girl": B picks the girl first, A picks the boy later.
// Pass, per case: the player who confirms second is NOT told in Oak's box and its cursor is not moved (the question stands as the
// game prints it); the two games end with the two different genders they chose; each gets the siblings line as a notice (the
// host's wording about the partner, the guest's with both genders; siblings and co-protagonists, no "little"); both names and rivals as in frlg-intro-lockstep; both arrive in the
// player's room with the same synced pages in the same order; 150 frames later neither game's gender was changed (no
// SET_GENDER); the guest draws Player 1 and the host draws Player 2 with their real gender's partner sheet (graphics 14 / 15).
// Only on a game whose intro.lua has two names (FireRed, LeafGreen). Addresses come from the client's data.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, cb2, inOverworld, playerName } from '../lib/game.mjs';
import { sym, REC } from '../lib/addr.mjs';
import { netConfig } from '../lib/netsim.mjs';
import { drawnLua, drawnStats, drawnCheck } from '../lib/drawn.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'FireRed, siblings "mixed": the intro keeps each player\'s own gender, power-on to the room, girl/boy and boy/girl';

const STRVAR4 = sym('gStringVar4');
const SB2 = sym('gSaveBlock2Ptr'); // +8 playerGender
const FADE = sym('gPaletteFade') + 7; // bit 7: a palette fade is running
const NETS = [['0 ms', null], ['80/30', netConfig({ COOP_NET: '80/30', COOP_NET_SEED: '1' })]];
const CASES = ['girl/boy', 'boy/girl'];

const tap = async (d, es, k, hold = 4, after = 0) => {
  for (const e of es) await e.keys(KEY[k]);
  await d.step(hold);
  for (const e of es) await e.keys(0);
  await d.step(after);
};
const key = (e) => e.lua('local l = coop.client.screen.last; return l and l.ready and l.key or ""');
const stage = async (e) => Number(await e.lua('return coop.client.screen.stage or 0'));
// the speech's step: its task's func (lib/screen.lua finds the task: FireRed's naming screen leaves slot 0 to another task)
const sfunc = async (e) => Number(await e.lua('return coop.client.screen:speech_step() or 0'));
const gender = async (e) => e.r8((await e.r32(SB2)) + 8);
const yes2 = async (e, code) => (await e.lua(`return ${code}`)) === 'true';
// What a game shows (for a failed check): the callback, the stage, the speech's step, its synced page, the printer
const diag = async (e) => `${e.name}: cb2 ${(await cb2(e)).toString(16)} stage ${await stage(e)} step ${(await sfunc(e)).toString(16)} key "${await key(e)}" `
  + `printing ${await e.lua('return tostring(coop.client.screen:_printing())')} hold ${await e.lua('return tostring(coop.client.screen.hold ~= nil)')} `
  + `named ${await e.lua('return tostring(coop.client.screen.named)')} where ${await e.lua('return tostring(coop.client.screen.where)')}`;
const named = async (e) => Number(await e.lua('return coop.client.screen.named or 0'));
// Whether gStringVar4 holds the message `lua` (over T(key), the string table in the ROM's language) at `at` bytes from its start
const says = async (e, lua, at = 0) => (await e.lua(`local T = require("lib.strings").get; local w = require("lib.trade").text(${lua})
  return emu:readRange(${STRVAR4} + ${at}, #w) == w`)) === 'true';
// Every frame: each new ready synced page of the speech (its key), in order
const recLua = `
if not p92 then
  p92 = { keys = {} }
  callbacks:add("frame", function()
    local c = coop and coop.client
    if not c then return end
    local l = c.screen.last
    if c.screen.stage == 5 and l and l.ready and l.key and p92.keys[#p92.keys] ~= l.key then p92.keys[#p92.keys + 1] = l.key end
  end)
end
return "ok"`;
const keysOf = async (e) => {
  const out = [];
  for (let i = 1; ; i += 30) {
    const s = await e.lua(`local o = {}; for k = ${i}, math.min(${i + 29}, #p92.keys) do o[#o + 1] = p92.keys[k] end return table.concat(o, "|")`);
    if (s === '') break;
    out.push(...s.split('|'));
  }
  return out;
};

// The presser(s) press A at each ready synced page until done() holds (or max frames): frames used, or -1
async function pressPages(d, pressers, done, max) {
  for (let f = 0; f < max; f += 8) {
    if (await done()) return f;
    const now = [];
    for (const e of pressers) if ((await key(e)) !== '') now.push(e);
    if (now.length) await tap(d, now, 'A', 4, 4); else await d.step(8);
  }
  return -1;
}

// The rival's name list (each player's own menu): the speech's step stays the same, nothing printing, no synced page, no
// waiting page of ours, for 40 frames after the player's name
async function atList(d, e, max) {
  let same = 0, last = -1;
  for (let f = 0; f < max; f += 5) {
    const fn = await sfunc(e);
    const idle = (await key(e)) === '' && !(await yes2(e, 'coop.client.screen:_printing()')) && (await yes2(e, 'coop.client.screen.hold == nil'))
      && (await named(e)) === 1;
    same = idle && fn === last ? same + 5 : 0;
    last = fn;
    if (same >= 40) return f;
    await d.step(5);
  }
  return -1;
}

// COOP_SHOTS=<dir>: pictures of both games at the named points (the preview of the setting, never committed)
async function shots(d, which, name) {
  const dir = process.env.COOP_SHOTS;
  if (!dir) return;
  for (const e of [d.A, d.B]) await e.shot(`${dir}/${which.replace('/', '-')}-${name}-${e.name}.png`);
}

async function runCase(t, which, [netName, net]) {
  const tag = `[${which}, ${netName}]`;
  const d = await Duo.start({ net, apart: true }); // power-on, no state
  try {
    await d.A.lua(recLua); await d.B.lua(recLua); await d.A.lua(drawnLua); await d.B.lua(drawnLua);
    await d.A.lua('coop.client:set_rule("siblings", "mixed")'); // the host decides; its rule travels at connect
    await d.connect();
    const seen = await d.until(async () => (await d.B.lua('local r = coop.client.host_rules; return r and r.siblings or ""')) === 'mixed', { max: 300 });
    t.check(`${tag} (0) the guest has the host's rule`, seen >= 0, `after ${seen}`);
    if (seen < 0) return true;
    const I = Object.fromEntries((await d.A.lua(`local I = coop.client.screen.I
      return table.concat({ I.speech.cb2, I.gender.choose, I.names[1].yesno, I.names[1].yes, (I.names[2] or {}).yes or 0, #I.names }, ",")`))
      .split(',').map((v, i) => [['speech', 'choose', 'yesno', 'yes1', 'yes2', 'n'][i], Number(v)]));
    if (I.n !== 2) { t.note(`${tag} not on this game: its intro has ${I.n} name(s)`); return false; }
    const lead = [d.A, d.B];
    const first = lead[0], second = first === d.A ? d.B : d.A;

    // (1) the copyright screen and the intro movie, the title: the lead presses, the other follows
    if ((await d.until(async () => (await stage(d.A)) === 1 && (await stage(d.B)) === 1, { max: 1200 })) < 0) throw new Error('never at the intro');
    await d.step(120);
    const steps = [];
    for (const [want, k] of [[2, 'A'], [3, 'A'], [4, 'START'], [5, null]]) {
      let a = -1;
      for (let i = 0; i < 20 && a < 0; i++) {
        await d.step(20);
        if ((await stage(first)) >= want) { a = i; break; }
        if (k) await tap(d, lead, k);
      }
      const b = await d.until(async () => (await stage(second)) >= want, { max: 600 });
      steps.push(`stage ${want}: lead ${a} other +${b}`);
      if (a < 0 || b < 0) break;
    }
    const sp = (await stage(d.A)) === 5 && (await stage(d.B)) === 5;
    t.check(`${tag} (1) the intro movie, the title, the new game: the other game follows each step`, sp, steps.join('; '));
    if (!sp) return true;

    // (2) the controls guide, the Pikachu pages, Oak's boxes up to the boy/girl menu: only the lead presses
    const g1 = await pressPages(d, lead, async () => (await sfunc(first)) === I.choose, 12000);
    const g2 = await d.until(async () => (await sfunc(second)) === I.choose, { max: 900 });
    t.check(`${tag} (2) the guide, the Pikachu pages and Oak's speech: both games reach the boy/girl menu`, g1 >= 0 && g2 >= 0,
      `lead ${g1} frames, the other ${g2} more`);
    if (g1 < 0 || g2 < 0) return true;

    // (3) the boy/girl menu: the first picks (the girl: DOWN, A), the other is left alone, then it picks the other gender
    await d.step(30);
    const gFirst = which === 'girl/boy' ? d.A : d.B, gSecond = gFirst === d.A ? d.B : d.A;
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    const pickGirl = async (e) => { await tap(d, [e], 'DOWN', 4, 30); await tap(d, [e], 'A', 4, 10); };
    if (which === 'girl/boy') await pickGirl(gFirst); else await pickGirl(gFirst);
    const told = await d.until(async () => (await gSecond.lua('return tostring(coop.client.screen.gender_peer)')) === '1', { max: 300 });
    await d.step(120);
    const inBox = await says(gSecond, `string.format(T("intro.gender_narrow${gFirst === d.A ? '' : '_host'}_girl"), string.format(T("note.player"), ${gFirst === d.A ? 1 : 2}))`, 2);
    const cursor = await gSecond.r8(sym('sMenu#3') + 2);
    const task = await sfunc(gSecond);
    t.check(`${tag} (3) the second player is not told in the box and its cursor stays on the boy`, told >= 0 && !inBox && cursor === 0 && task === I.choose,
      `told ${told}, text in the box ${inBox}, cursor ${cursor}, at the menu ${task === I.choose}`);
    if (which === 'girl/boy') await tap(d, [gSecond], 'A', 4, 10); else await tap(d, [gSecond], 'A', 4, 10); // the boy (cursor already there)
    await shots(d, which, '1-menu-second-chose');
    const naming = async (e) => (await cb2(e)) !== I.speech && (await stage(e)) === 5;
    const n0 = await pressPages(d, lead, async () => (await naming(d.A)) && (await naming(d.B)), 3000);
    const n1 = [n0, n0];
    await d.step(60);
    await shots(d, which, '2-naming');
    const gs = [await gender(d.A), await gender(d.B)];
    const want = which === 'girl/boy' ? [1, 0] : [0, 1];
    t.check(`${tag} (3) each game keeps the gender its player chose`, gs[0] === want[0] && gs[1] === want[1], `A ${gs[0]} B ${gs[1]}, wanted ${want}`);
    const lineA = msgRe(`intro.gender_narrow_host${want[1] === 1 ? '_girl' : ''}`), lineB = msgRe(`intro.gender_narrow_mix_${want[1] === 1 ? 'g' : 'b'}${want[0] === 1 ? 'g' : 'b'}`);
    t.check(`${tag} (3) each is told the siblings line as a notice (the host about the partner, the guest with both genders)`,
      d.A.hasLog(lineA, fromA) && d.B.hasLog(lineB, fromB), `A ${d.A.hasLog(lineA, fromA)} B ${d.B.hasLog(lineB, fromB)}`);
    t.check(`${tag} (4) both on the naming screen for their own name`, n1[0] >= 0 && n1[1] >= 0, `${n0} frames; ${await diag(d.A)}; ${await diag(d.B)}`);
    if (n1[0] < 0 || n1[1] < 0) return true;

    // (4) each names itself: the game's random default cleared with B, then the letters
    // a screen is up once its callback stays the same and no fade runs for 30 frames (the naming screen loads in steps)
    const settled = async (e) => {
      let same = 0, last = -1;
      for (let f = 0; f < 900 && same < 30; f += 5) {
        const c = await cb2(e);
        same = c === last && ((await e.r8(FADE)) & 0x80) === 0 ? same + 5 : 0;
        last = c;
        await d.step(5);
      }
    };
    await settled(d.A); await settled(d.B);
    // Radical Red: its naming screen turns to the lower case page after the first letter and a key
    // pressed while that page slides in is lost: the key after a letter waits for the page there, and A's second letter is a lower
    // case one
    const swap = REC.id === 'rr41' ? 40 : 0, nameA = swap ? 'Ab' : 'AB';
    const type = async (e, ks) => {
      for (let i = 0; i < 8; i++) await tap(d, [e], 'B', 4, 8);
      for (const [i, k] of ks.entries()) { if (swap && ks[i - 1] === 'A') await d.step(swap); await tap(d, [e], k, 4, 16); }
    };
    await type(d.A, ['A', 'RIGHT', 'A', 'START', 'A']); // "AB"
    await type(d.B, ['RIGHT', 'RIGHT', 'A', 'START', 'A']); // "C"
    const atYes = async (e) => d.until(async () => (await sfunc(e)) === I.yesno, { max: 1200 });
    const yesOrder = async (n, waitKey) => {
      const ya = [await atYes(d.A), await atYes(d.B)];
      if (ya[0] < 0 || ya[1] < 0) { t.check(`${tag} name ${n}: both at its yes/no`, false, `A ${ya[0]} B ${ya[1]}; ${await diag(d.A)}; ${await diag(d.B)}`); return false; }
      await d.step(30);
      if (which === 'both') {
        await tap(d, [d.A, d.B], 'A', 4, 10);
        const on = await d.until(async () => (await named(d.A)) >= n && (await named(d.B)) >= n
          && (await yes2(d.A, 'coop.client.screen.hold == nil')) && (await yes2(d.B, 'coop.client.screen.hold == nil')), { max: 600 });
        await d.step(60);
        const free = (await yes2(d.A, 'coop.client.screen.hold == nil')) && (await yes2(d.B, 'coop.client.screen.hold == nil'));
        t.check(`${tag} (${n + 3}) YES on the same frame: no game is left waiting`, on >= 0 && free, `${on} frames; no page held: ${free}`);
        return on >= 0;
      }
      await tap(d, [first], 'A', 4, 10);
      const wait = `string.format(T("${waitKey}"), ${first === d.A ? 2 : 1})`;
      const shown = await d.until(async () => (await yes2(first, 'coop.client.screen.hold ~= nil')) && (await says(first, wait, 2))
        && (await first.r8(sym('sTextPrinters') + 0x1c)) !== 0, { max: 900 });
      const at = await sfunc(first);
      for (let i = 0; i < 8; i++) await tap(d, [first], 'A', 4, 16); // the first one presses: nothing happens
      const still = (await yes2(first, 'coop.client.screen.hold ~= nil')) && (await sfunc(first)) === at && (await named(second)) < n;
      t.check(`${tag} (${n + 3}) the first YES waits on a page of its own (${waitKey}), its presses do nothing`, shown >= 0 && still,
        `shown after ${shown}; after 8 presses still there: ${still}`);
      await tap(d, [second], 'A', 4, 10);
      const went = await d.until(async () => yes2(first, 'coop.client.screen.hold == nil'), { max: 900 });
      t.check(`${tag} (${n + 3}) the partner's YES: the waiting page goes on by itself`, went >= 0, `${went} frames`);
      return shown >= 0 && went >= 0;
    };
    if (!(await yesOrder(1, 'intro.wait_name'))) return true;

    // (5) the rival: Oak's boxes, then each player's own name list: A takes NEW NAME and types "D", B the second listed name
    let quiet = 0, qf = -1; // the lead's game quiet at one step (no synced page, nothing printing, no page of ours) for 6 looks
    const l1 = await pressPages(d, lead, async () => {
      const fn = await sfunc(first);
      const q = (await key(first)) === '' && !(await yes2(first, 'coop.client.screen:_printing()')) && (await yes2(first, 'coop.client.screen.hold == nil'));
      quiet = q && fn === qf ? quiet + 1 : 0;
      qf = fn;
      return quiet >= 6;
    }, 6000);
    const la = [await atList(d, d.A, 1500), await atList(d, d.B, 1500)];
    t.check(`${tag} (5) both at their own rival name list`, l1 >= 0 && la[0] >= 0 && la[1] >= 0, `${l1}; A ${la[0]} B ${la[1]}`);
    if (la[0] < 0 || la[1] < 0) return true;
    await tap(d, [d.A], 'A', 4, 10);
    await tap(d, [d.B], 'DOWN', 4, 10); await tap(d, [d.B], 'DOWN', 4, 10); await tap(d, [d.B], 'A', 4, 10);
    if ((await d.until(async () => (await cb2(d.A)) !== I.speech, { max: 600 })) >= 0) {
      await settled(d.A);
      await type(d.A, ['RIGHT', 'RIGHT', 'RIGHT', 'A', 'START', 'A']); // "D"
    }
    if (!(await yesOrder(2, 'intro.wait_rival'))) return true;

    // (6) the rest of the speech: the lead presses; both arrive in the player's room
    let arrived = -1;
    arrived = await pressPages(d, lead, async () => (await inOverworld(d.A)) && (await inOverworld(d.B)), 6000);
    const pa = await pos(d.A), pb = await pos(d.B);
    t.check(`${tag} (6) both arrive in the player's room`, arrived >= 0 && pa && pb && pa.group === pb.group && pa.map === pb.map,
      `A ${posStr(pa)} B ${posStr(pb)} after ${arrived}`);
    if (process.env.COOP_SHOTS) {
      await d.step(240); // the room, the partner's sheet drawn on the player's tile
      await shots(d, which, '3-room');
      for (let i = 0; i < 2; i++) { await tap(d, [d.B], 'LEFT', 4, 20); }
      await d.step(60);
      await shots(d, which, '4-room-apart');
    }
    // The room at the start of a new game (both players on one tile), then one steps away: where the partner's sprite is drawn
    // (lib/drawn.mjs: never on the player's tile, off the map or on a wall)
    if (!process.env.COOP_SHOTS) { await d.step(240); await tap(d, [d.B], 'LEFT', 4, 20); await tap(d, [d.B], 'LEFT', 4, 20); await d.step(120); }
    for (const e of [d.A, d.B]) drawnCheck(t, `${tag} (6) the room`, e.name, await drawnStats(e), { minFrames: 100 });
    const names = [await playerName(d.A), await playerName(d.B)];
    t.check(`${tag} (6) each player has its own name`, names[0] === nameA && names[1] === 'C', `A "${names[0]}" B "${names[1]}"`);
    const ka = await keysOf(d.A), kb = await keysOf(d.B);
    let i = 0;
    while (i < ka.length && ka[i] === kb[i]) i++;
    t.check(`${tag} both games passed the same synced pages in the same order`, ka.length === kb.length && i === ka.length && ka.length > 10,
      i === ka.length && ka.length === kb.length ? `${ka.length} pages`
        : `first difference at ${i} of A ${ka.length} / B ${kb.length}: A ${ka.slice(Math.max(0, i - 2), i + 3).join(' ')} | B ${kb.slice(Math.max(0, i - 2), i + 3).join(' ')}`);
    return true;
  } finally { await d.close(); }
}

export default async function p92(t) {
  const only = process.env.COOP_P92; // e.g. "A first@0 ms" to run one case
  for (const net of NETS) {
    for (const which of CASES) {
      if (only && only !== `${which}@${net[0]}`) continue;
      if (!(await runCase(t, which, net))) return;
    }
  }
}
