// SPDX-License-Identifier: GPL-3.0-or-later

// intro-lockstep: from power-on to the moving truck, both games pass the same screens.
//   (1) Both games powered on together, connected during the copyright screen. Only A presses: one A in the intro movie (the
//       "first A", which must reach the other game), A on the title's logo, START on the title, A on NEW GAME. B's game
//       follows each step (START / the menu's own A) and is on the same screen within a few frames.
//   (2) Birch's speech in the default "either" mode: only A presses. A taps A at each box and, on every other page, presses
//       again while it prints and holds A (the game's own speed-up). B's boxes advance with A's, and B's pages print as fast as
//       A's (the printer's sped-up state is mirrored, `th`): each page's print time in B within a few frames of A's. On one page
//       that starts a new message A keeps A held from its box press on (held before the box): its own game prints that page
//       at normal speed (the speed-up needs a new press while it prints), and so does B's.
//   (3) The boy/girl menu: A picks the girl (DOWN, A) first. B is told in the speech's own box ("Player 1 chose the girl, so
//       you will be a girl too..."), its cursor is moved to the girl by the menu's own move,
//       B's UP and its A on the boy are taken off; B's A on the girl confirms. Both games end with the girl.
//   (4) Names per player: A types "AB", B types "C". A answers YES first: its speech waits on a page of its own ("Waiting for
//       Player 2 to choose their name...") and A's presses do nothing there. B answers YES: A's page goes on by itself. A
//       presses through the rest of the speech; B presses nothing more. Both arrive in the moving truck (25:40).
//   Every frame of each game is recorded as its screen (the stage before the game, the speech's step, the naming screen, then the
//   callback): both games show the same screens in the same order.
import { Duo } from '../lib/duo.mjs';
import { join } from 'node:path';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { pos, posStr, cb2 } from '../lib/game.mjs';
import { sym, fn, titleCb2, PLACE, introMovieCb2, introMenuAuto } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'the intro in lock-step: power-on to the truck, one player presses, both games pass the same screens, same gender';
export const unlocked = true;

const END = PLACE.introEnd ?? { group: 25, map: 40 }; // the moving truck (Emerald); a hack may end its intro elsewhere
const INTRO_MOVIE = introMovieCb2;
const TITLE = titleCb2; // the title screen (per ROM: lua/data/<id>/intro.lua)
const NAMING = fn('CB2_NamingScreen');
const CHOOSE_GENDER = fn('Task_NewGameBirchSpeech_ChooseGender');
const NAME_YESNO = fn('Task_NewGameBirchSpeech_ProcessNameYesNoMenu');
const SLIDE_OUT = fn('Task_NewGameBirchSpeech_SlideOutOldGenderSprite'), SLIDE_IN = fn('Task_NewGameBirchSpeech_SlideInNewGenderSprite');
const SHOW_MENU = fn('Task_NewGameBirchSpeech_WaitToShowGenderMenu'), MAIN_MENU = fn('CB2_MainMenu');
const SB2 = sym('gSaveBlock2Ptr'); // +8 playerGender
const SMENU = sym('sMenu#3'); // +2 the cursor
const TASKS = sym('gTasks'); // gTasks[0]: func at +0, isActive at +4
const STRVAR4 = sym('gStringVar4');
const PRINTERS = sym('sTextPrinters'); // sTextPrinters[0]: the bytes at +0x14, +0x1b and +0x1c are what the bench reads
const CB2 = sym('gMain') + 4;
const OVERWORLD_CB2 = fn('CB2_Overworld');

const tap = async (d, e, k, hold = 4, after = 0) => { await e.keys(KEY[k]); await d.step(hold); await e.keys(0); await d.step(after); };
const key = (e) => e.lua('local l = coop.client.screen.last; return l and l.ready and l.key or ""');
const stage = async (e) => Number(await e.lua('return coop.client.screen.stage or 0'));
const sfunc = async (e) => ((await e.r8(TASKS + 4)) ? e.r32(TASKS) : 0);
const gender = async (e) => e.r8((await e.r32(SB2)) + 8);
// Whether gStringVar4 holds the message `lua` (a Lua expression over T(key), the mod's string table in the ROM's language;
// in the game's charset) at `at` bytes from its start
// skip: bytes of the text not compared
const says = async (e, lua, at = 0, skip = 0) => (await e.lua(`local T = require("lib.strings").get; local w = require("lib.trade").text(${lua})
  return emu:readRange(${STRVAR4} + ${at + skip}, #w - ${skip}) == w:sub(${skip + 1})`)) === 'true';
const yes2 = async (e, code) => (await e.lua(`return ${code}`)) === 'true';

// Every frame: the screen (deduplicated) and, until the gender menu, the length of each run of printing text
const recLua = `
if not p61 then
  p61 = { seq = {}, runs = {}, run = 0, gender = false, sped = {} }
  local slide = { [${SLIDE_OUT}] = true, [${SLIDE_IN}] = true }
  callbacks:add("frame", function()
    local c = coop and coop.client
    if not c then return end
    local s = c.screen
    local cb = emu:read32(${CB2})
    local f = emu:read8(${TASKS + 4}) ~= 0 and emu:read32(${TASKS}) or 0
    local label
    if s.stage == 5 then
      if cb ~= ${MAIN_MENU} then label = "naming"
      elseif not slide[f] and not (f == ${SHOW_MENU} and p61.seq[#p61.seq] == "speech ${CHOOSE_GENDER.toString(16)}") then -- (the menu shown again)
        label = string.format("speech %x", f)
      end
    elseif s.stage then label = "stage " .. s.stage
    else label = string.format("cb2 %x", cb) end
    if label and p61.seq[#p61.seq] ~= label then p61.seq[#p61.seq + 1] = label end
    if f == ${CHOOSE_GENDER} then p61.gender = true end
    if s.stage == 5 and not p61.gender then
      local cur = emu:read32(${PRINTERS})
      if s:_printing() and p61.run > 0 and cur < (p61.cur or 0) then -- a new message right after the last one: a run of its own
        p61.runs[#p61.runs + 1] = p61.run; p61.sped[#p61.sped + 1] = p61.fast and 1 or 0; p61.run, p61.fast = 0, false
      end
      p61.cur = cur
      if s:_printing() then p61.run = p61.run + 1
      elseif p61.run > 0 then p61.runs[#p61.runs + 1] = p61.run; p61.sped[#p61.sped + 1] = p61.fast and 1 or 0; p61.run, p61.fast = 0, false end
      if emu:read8(${PRINTERS + 0x14}) & 0x10 ~= 0 and s:_printing() then p61.fast = true end
    end
  end)
end
return "ok"`;
const list = async (e, name) => {
  const out = [];
  for (let i = 1; ; i += 30) {
    const s = await e.lua(`local o = {}; for k = ${i}, math.min(${i + 29}, #p61.${name}) do o[#o + 1] = tostring(p61.${name}[k]) end
      return table.concat(o, "|")`);
    if (s === '') break;
    out.push(...s.split('|'));
  }
  return out;
};

export default async function p61(t) {
  const d = await Duo.start(); // power-on, no state
  try {
    await d.A.lua(recLua); await d.B.lua(recLua);
    await d.A.lua('coop.client:set_rule("siblings", "same")'); // this scenario covers the gender lock; the host's rule travels at connect
    await d.connect();
    const fromB = d.B.logs.length;

    // (1) the intro movie: one A by A only
    if ((await d.until(async () => (await cb2(d.A)) === INTRO_MOVIE, { max: 1200 })) < 0) throw new Error('A never reaches the intro movie');
    await d.step(90);
    const bBefore = await stage(d.B);
    await tap(d, d.A, 'A');
    const titleA = await d.until(async () => (await cb2(d.A)) === TITLE, { max: 300 });
    const titleB = await d.until(async () => (await cb2(d.B)) === TITLE, { max: 300 });
    t.check('(1) one A in the intro movie: both games go on to the title', titleA >= 0 && titleB >= 0 && bBefore === 1,
      `B was at stage ${bBefore}; A at the title after ${titleA}, B ${titleB} frames more`);
    // the title's logo (stage 2 -> 3), the title (-> 4), NEW GAME (-> 5): A presses, B follows
    const steps = [];
    for (const [want, k] of [[3, 'A'], [4, 'START'], [5, 'A']]) {
      let a = -1;
      for (let i = 0; i < 12 && a < 0; i++) { // A presses until its own game takes it (a menu fading in ignores keys)
        await d.step(20);
        if ((await stage(d.A)) >= want) { a = i; break; }
        await tap(d, d.A, k);
        a = await d.until(async () => (await stage(d.A)) >= want, { max: 30 });
      }
      const b = await d.until(async () => (await stage(d.B)) >= want, { max: 400 });
      steps.push(`stage ${want}: A ${a} B +${b}`);
      if (a < 0 || b < 0) break;
    }
    t.check('(1) title logo, title and NEW GAME: B follows each one', (await stage(d.A)) === 5 && (await stage(d.B)) === 5, steps.join('; '));
    // a menu shown (Emerald): B is told it follows NEW GAME; a menu that starts the game unseen (FireRed, a game): nothing to tell
    t.check(introMenuAuto ? '(1) no menu is shown: B is told nothing' : '(1) B is told it follows NEW GAME',
      d.B.hasLog(msgRe('note.new_same'), fromB) === !introMenuAuto);

    // (2) Birch's speech: A taps each box, and holds A (a new press while printing) on every other page
    let pages = 0, holding = false, hb = -1;
    for (let f = 0; f < 9000 && (await sfunc(d.A)) !== CHOOSE_GENDER; f += 2) {
      if ((await key(d.A)) !== '') {
        if (holding) { await d.A.keys(0); await d.step(2); holding = false; }
        pages++;
        await d.A.keys(KEY.A); await d.step(4);
        // the first new message from the third box on: A keeps A held from its box press (held before the box)
        if (hb < 0 && pages >= 3 && (await d.A.r32(PRINTERS)) - STRVAR4 < (PLACE.introHoldWin ?? 8) && ((await d.A.r8(PRINTERS + 0x14)) & 0x10) === 0) {
          hb = Number(await d.A.lua('return #p61.runs'));
          holding = true;
        } else {
          await d.A.keys(0); await d.step(2);
          if (pages % 2 === 0) { await d.A.keys(KEY.A); holding = true; }
        }
      }
      await d.step(2);
    }
    await d.A.keys(0);
    const atA = (await sfunc(d.A)) === CHOOSE_GENDER;
    const atB = await d.until(async () => (await sfunc(d.B)) === CHOOSE_GENDER, { max: 600 });
    t.check('(2) only A pressed: both games reach the boy/girl menu', atA && atB >= 0, `${pages} boxes pressed by A; B ${atB} frames later`);
    const ra = (await list(d.A, 'runs')).map(Number), rb = (await list(d.B, 'runs')).map(Number);
    const fast = ra.filter((n) => n < 60).length;
    const late = ra.map((n, i) => (rb[i] ?? 1e9) - n); // B behind A also catches up (faster than A): only slower counts
    t.check('(2) each page prints in B as fast as in A (fast text mirrored)', ra.length === rb.length && fast >= 2 && Math.max(...late) <= 12,
      `print frames per page A [${ra.join(' ')}] B [${rb.join(' ')}]`);
    const sa2 = (await list(d.A, 'sped')).map(Number), sb2 = (await list(d.B, 'sped')).map(Number);
    t.check('(2) A held from before the box: neither game speeds that page up, both print it at the same speed',
      hb >= 0 && sa2[hb] === 0 && Math.abs(ra[hb] - rb[hb]) <= 12, // (B's own state may be set by its catching up at the start; held by nobody, it prints at normal speed)
      `page ${hb + 1}: A ${ra[hb]} frames (sped ${sa2[hb]}), B ${rb[hb]} (sped ${sb2[hb]}); sped per page A [${sa2.join('')}] B [${sb2.join('')}]`);

    // (3) A picks the girl first; B tries the boy
    await d.step(20);
    await tap(d, d.A, 'DOWN', 4, 50);
    await tap(d, d.A, 'A', 4, 10);
    const told = await d.until(async () => (await d.B.lua('return tostring(coop.client.screen.gender_peer)')) === '1', { max: 120 });
    await tap(d, d.B, 'UP', 4, 0); await tap(d, d.B, 'A', 4, 0);
    await d.step(10);
    const inGame = await says(d.B, 'string.format(T("intro.gender_girl"), string.format(T("note.player"), 1))', 2, PLACE.menuLabelClobber ?? 0);
    if (!inGame) console.log('B gStringVar4', (await d.B.rr(STRVAR4, 80)).toString('hex'));
    const bf = await sfunc(d.B);
    const blocked = [CHOOSE_GENDER, SLIDE_OUT, SLIDE_IN, SHOW_MENU].includes(bf); // still in the menu (its own move may be sliding, or the menu not shown again yet)
    const moved = await d.until(async () => (await d.B.r8(SMENU + 2)) === 1 && (await sfunc(d.B)) === CHOOSE_GENDER, { max: 900 });
    await d.step(10);
    await d.B.shot(join(LOCAL, 'shots', 'intro-lockstep-B-told.png'));
    await tap(d, d.B, 'A', 4, 30);
    const g = [await gender(d.A), await gender(d.B)];
    t.check('(3) B is told in its own text box and can only confirm the girl', told >= 0 && inGame && blocked && moved >= 0,
      `B heard after ${told} frames; its UP+A on the boy ${blocked ? 'taken off' : 'WENT THROUGH'}; cursor on the girl after ${moved}`);
    t.check('(3) both games: the girl', g[0] === 1 && g[1] === 1, `A ${g[0]} B ${g[1]}`);

    // (4) names: "What's your name?" pressed by A (B follows), each names its own
    // A game puts its own setup screen (difficulty, randomizers) between the gender and the naming: START on each game saves it
    const MAIN = fn('CB2_MainMenu');
    for (let i = 0; i < 90 && (await cb2(d.A)) !== NAMING; i++) {
      if ((await key(d.A)) !== '') await tap(d, d.A, 'A', 4, 0);
      if (PLACE.introSetup && (await cb2(d.A)) !== MAIN) { await tap(d, d.A, 'START', 8, 0); await tap(d, d.B, 'START', 8, 0); }
      await d.step(10);
    }
    const nb = await d.until(async () => (await cb2(d.B)) === NAMING, { max: 300 });
    t.check('(4) both on the naming screen (B by A\'s press)', (await cb2(d.A)) === NAMING && nb >= 0, `B ${nb}`);
    await d.step(60);
    for (const k of ['A', 'RIGHT', 'A', 'START', 'A']) await tap(d, d.A, k, 4, 16); // "AB"
    for (const k of ['RIGHT', 'RIGHT', 'A']) await tap(d, d.B, k, 4, 16); // "C"
    await d.step(60); // A game swaps the keyboard page after a first capital: START is lost while it slides
    for (const k of ['START', 'A']) await tap(d, d.B, k, 4, 16);
    const yes = async (e) => {
      if ((await d.until(async () => (await sfunc(e)) === NAME_YESNO, { max: 900 })) < 0) throw new Error(`${e.name} never reaches its name's yes/no`);
      await d.step(30);
      await tap(d, e, 'A', 4, 10); // YES
    };
    await yes(d.A);
    const WAIT = 'string.format(T("intro.wait_name"), 2)';
    const shown = await d.until(async () => (await yes2(d.A, 'coop.client.screen.hold ~= nil')) && (await says(d.A, WAIT))
      && (await d.A.r8(PRINTERS + 0x1c)) !== 0, { max: 600 });
    const at = await sfunc(d.A);
    for (let i = 0; i < 10; i++) await tap(d, d.A, 'A', 4, 16); // A presses: nothing happens
    const still = (await yes2(d.A, 'coop.client.screen.hold ~= nil')) && (await sfunc(d.A)) === at
      && (await stage(d.B)) === 5 && (await yes2(d.B, 'coop.client.screen.named == nil'));
    await d.A.shot(join(LOCAL, 'shots', 'intro-lockstep-A-waits.png'));
    t.check("(4) A named first: its speech waits in its own box for B, A's presses do nothing", shown >= 0 && still,
      `shown after ${shown} frames at ${at.toString(16)}; after 10 presses still there: ${still}`);
    await yes(d.B);
    const went = await d.until(async () => yes2(d.A, 'coop.client.screen.hold == nil'), { max: 300 });
    t.check("(4) B named: A's waiting page goes on by itself", went >= 0, `${went} frames after B's YES`);
    const inTruck = async (e) => { const p = await pos(e); return p && p.group === END.group && p.map === END.map && (await cb2(e)) === OVERWORLD_CB2; };
    let arrived = -1;
    for (let f = 0; f < 6000; f += 10) {
      if ((await inTruck(d.A)) && (await inTruck(d.B))) { arrived = f; break; }
      if ((await key(d.A)) !== '') await tap(d, d.A, 'A', 4, 0);
      await d.step(6);
    }
    t.check('(4) both arrive where the intro ends (the moving truck)', arrived >= 0, `A ${posStr(await pos(d.A))} B ${posStr(await pos(d.B))}`);
    await d.step(30);
    const sa = await list(d.A, 'seq'), sb = await list(d.B, 'seq');
    let i = 0;
    while (i < sa.length && sa[i] === sb[i]) i++;
    t.check('both games passed the same screens in the same order', sa.length === sb.length && i === sa.length,
      i === sa.length && sa.length === sb.length ? `${sa.length} screens: ${sa.join(' > ')}`
        : `first difference at ${i}: A ${sa.slice(Math.max(0, i - 2), i + 3).join(' > ')} | B ${sb.slice(Math.max(0, i - 2), i + 3).join(' > ')}`);
    const fg = [await gender(d.A), await gender(d.B)];
    t.check('both games end with the same gender (the girl)', fg[0] === 1 && fg[1] === 1, `A ${fg[0]} B ${fg[1]}`);
  } finally { await d.close(); }
}
