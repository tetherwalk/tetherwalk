// SPDX-License-Identifier: GPL-3.0-or-later

// text-in-game-box: the texts in the game's own box. With the setting on (coop.textbox), a notice
// of the client (Coop:notify) and two of the portal's (coop.box, Spanish with every accent) open in the game's message box through the
// stub's UI script; A closes each and the player is back in free control with nothing written (flags, vars, gSpecialVar_Result) and
// the box gone. A notice that cannot be shown soon (the start menu is open) goes the old way. The partner's load request becomes the
// game's yes/no box: NO keeps the request for the menu, YES loads. Off: the same texts never touch the game.
// Game frames go to $TXT1_SHOTS (default .local/txt1-shots/), named <option>-<record>-<on|off|after>.png; never committed.
export const unlocked = true;
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY, LOCAL } from '../lib/emu.mjs';
import { A, pos } from '../lib/game.mjs';
import { synced, lua } from './joint-save.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'the texts in the game\'s own box: notices and the load question shown natively, nothing left behind';

const REC = process.env.COOP_BENCH_UNLOCK || 'bpee';
const SHOTS = process.env.TXT1_SHOTS || join(LOCAL, 'txt1-shots');
const shot = (e, name, mode) => e.shot(join(SHOTS, `game_box-${name}-${REC}-${mode}.png`));
const L = (s) => `[==[${s}]==]`;

const TEXTS = {
  n1: { lua: 'coop.client:notify(require("lib.strings").get("note.cp_old_refused"))', why: 'the client\'s own notice (string table)' },
  n2: { lua: `coop.box(${L('El anfitrión aceptó: Repelente infinito -> Activado')})`, why: 'a portal notice in Spanish' },
  n3: { lua: `coop.box(${L('Prueba de acentos: ¿Ñandú? ¡Pokémon! á é í ó ú Á É Í Ó Ú ñ Ñ ü')})`, why: 'Spanish accents' },
};

// What a box may leave behind: the story flags and vars, the yes/no box's variable, the lock, the script context, our script
const STATE = `local c = coop.client; local m = c.env.mem
  return table.concat({ require("lib.flagsync").hex(c.save:flags_raw()), require("lib.flagsync").hex(c.save:vars_raw()),
    m.read16(${A.gSpecialVar_Result}) }, "|")`;
const free = async (e) => (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0 &&
  (await lua(e, 'coop.client.box:u8("TR_ACTIVE")')) === '0' && (await lua(e, 'coop.client.trade.s')) === 'nil';
// the load's own notice, in the ROM's language (the log line is "in the game's box: <text>")
const LOADED = new RegExp(`^in the game's box: .*${msgRe('note.cp_loaded').source}`, 'i');
const boxed = (e, from) => e.logs.slice(from).some((l) => l.startsWith('in the game\'s box'));
const shown = (e) => lua(e, 'coop.client.gbox.shown');
// which part of STATE changed (flags, vars, result)
const diff = (a, b) => { const x = a.split('|'), y = b.split('|'); return ['flags', 'vars', 'result'].filter((_, i) => x[i] !== y[i]).join(', ') || 'none'; };

// The pages before the last one of what the box shows (each waits for a press): the steps' page breaks and the steps themselves
const PAGES = `local e = coop.client.gbox.showing; if not e then return 0 end
  local n = #e.steps - 1; for _, st in ipairs(e.steps) do n = n + select(2, st:gsub("\\251", "")) end; return n`;
const PRINT = 400; // frames for a page to print at the slowest text speed of the four games' new saves

// Presses A until the box session is over (a long text has pages)
async function closeBox(d, e, key = 'A') {
  for (let i = 0; i < 12; i++) {
    if ((await lua(e, 'coop.client.gbox.showing')) === 'nil') return i;
    await e.press(KEY[key], 4, 40);
  }
  return -1;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const ok = await d.until(() => synced(d), { max: 600 });
    t.check('both together and at the same point', ok >= 0, `${ok} frames`);
    const id0q = 'local c = coop.client; local p = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair]; return p and p.auto[1] and p.auto[1].id or ""';
    const first = await d.until(async () => (await d.A.lua(id0q)) !== '' && (await d.A.lua(id0q)) === (await d.B.lua(id0q)), { max: 900 });
    const id0 = await d.A.lua(id0q);
    t.check('the pair\'s first checkpoint is in both games (for the load question)', first >= 0, `${first} frames, ${id0}`);
    await d.step(60);

    // off (the default): nothing reaches the game
    for (const [name, x] of Object.entries(TEXTS)) {
      const from = d.A.logs.length;
      await d.A.lua(x.lua);
      await d.step(30);
      await shot(d.A, name, 'off');
      t.check(`off: ${x.why} stays out of the game`, !boxed(d.A, from) && (await free(d.A)), `log ${d.A.logs.slice(from).join(' / ')}`);
    }

    await d.A.lua('coop.textbox(true)');
    const before = await d.A.lua(STATE);
    const p0 = await pos(d.A);
    for (const [name, x] of Object.entries(TEXTS)) {
      const from = d.A.logs.length;
      await d.A.lua(x.lua);
      const in_ = await d.until(async () => boxed(d.A, from) && (await d.A.r8(A.sLockFieldControls)) === 1, { max: 120 });
      await d.step(PRINT); // the first page prints (the player's text speed)
      await shot(d.A, name, 'on');
      const presses = await closeBox(d, d.A);
      await d.step(20);
      const after = await d.A.lua(STATE);
      t.check(`on: ${x.why} opens in the game's box and A closes it`, in_ >= 0 && presses > 0 && (await free(d.A)),
        `${in_} frames to open, ${presses} presses; B free ${await free(d.B)}`);
      t.check(`on: ${x.why} leaves no flag, var or result changed`, after === before, `changed: ${diff(before, after)}`);
    }
    await shot(d.A, 'n3', 'after');
    t.check('the partner\'s game never opened a box', (await lua(d.B, 'coop.client.gbox.shown')) === '0' && (await free(d.B)));
    const before_walk = await pos(d.A);
    await d.walk(d.A, 'DOWN', 1);
    const p1 = await pos(d.A);
    t.check('the player walks again after the boxes', p1 && before_walk && p1.y !== before_walk.y,
      `${JSON.stringify(p0)} -> ${JSON.stringify(before_walk)} -> ${JSON.stringify(p1)}`);
    await d.walk(d.A, 'UP', 1);

    // a notice while the player is in the start menu: it waits, then goes the old way (never late in the box)
    await d.A.press(KEY.START, 4, 30);
    const fm = d.A.logs.length;
    await d.A.lua(`coop.box(${L('Aviso con el menú abierto')})`);
    await d.step(220);
    const fell = d.A.logs.slice(fm).some((l) => l === 'Aviso con el menú abierto');
    t.check('a notice that cannot be shown within 3 s goes the old way, not into the box', fell && !boxed(d.A, fm),
      d.A.logs.slice(fm).join(' / '));
    await d.A.press(KEY.B, 4, 30);
    await d.step(30);

    // the partner's load request: the game's yes/no box. NO (here B) is "not now": the request stays for the menu
    const n0 = Number(await shown(d.A));
    const beforeQ = await d.A.lua(STATE);
    const fq = d.A.logs.length;
    await d.B.lua(`coop.cp_load(${L(id0)})`);
    const asked = await d.until(async () => boxed(d.A, fq), { max: 300 });
    // the pages before the question, then the yes/no box
    const pages = Number(await d.A.lua(PAGES));
    for (let i = 0; i < pages; i++) { await d.step(PRINT); await d.A.press(KEY.A, 4, 10); }
    await d.step(PRINT);
    await shot(d.A, 'q1', 'on');
    const pr = await closeBox(d, d.A, 'B');
    await d.step(20);
    t.check('the load request opens as a yes/no question in the game\'s box; NO keeps it for the menu',
      asked >= 0 && pr > 0 && (await lua(d.A, 'coop.client.cp_req ~= nil')) === 'true' && (await free(d.A)) &&
      Number(await shown(d.A)) === n0 + 1, `${asked} frames, ${pr} presses, cp_req ${await lua(d.A, 'coop.client.cp_req ~= nil')}`);
    const afterQ = await d.A.lua(STATE);
    t.check('the answered question leaves no flag, var or result changed', afterQ === beforeQ,
      `changed: ${diff(beforeQ, afterQ)}; since the notices: ${diff(before, afterQ)}`);
    await d.A.lua('coop.cp_answer(false)'); // the menu's Reject
    await d.step(60);

    // asked again: YES loads the checkpoint in both games
    const fy = d.A.logs.length;
    await d.B.lua(`coop.cp_load(${L(id0)})`);
    const again = await d.until(async () => boxed(d.A, fy), { max: 300 });
    await d.step(150);
    const py = await closeBox(d, d.A, 'A');
    const loaded = await d.until(async () => (await lua(d.A, 'coop.client.cp_req')) === 'nil' &&
      d.A.logs.slice(fy).some((l) => LOADED.test(l)), { max: 600 });
    // the load's own notice ("Loaded ...") comes in the box too: A closes it
    const back = await d.until(async () => {
      if ((await lua(d.A, 'coop.client.gbox.showing')) !== 'nil') await closeBox(d, d.A);
      return (await synced(d)) && (await free(d.A)) && (await free(d.B));
    }, { max: 2400 });
    t.check('YES answers the request: the load runs and both games are together and free again',
      again >= 0 && loaded >= 0 && back >= 0,
      `${again}/${py}/${loaded}/${back} frames/presses; cp_req ${await lua(d.A, 'coop.client.cp_req ~= nil')}; ${d.A.logs.slice(fy).filter((l) => /load/i.test(l)).slice(0, 3).join(' / ')}`);
  } finally {
    await d.close();
  }
}
