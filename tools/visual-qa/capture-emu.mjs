// SPDX-License-Identifier: GPL-3.0-or-later

// In-game frames for the visual QA (layer 1 input): the windowless bench emulator (harness/lib/emu.mjs, no Lua client, nothing
// drawn on any screen) is started on a ROM, loaded with a bench state and driven by counted frames and key presses, so every frame
// is deterministic. Each STATE below is one screen state; the step list is the whole fixture. Add a state = add a row.
import { existsSync, readFileSync, mkdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { Emu, KEY, ROOT } from '../../harness/lib/emu.mjs';
import { DEFAULT_ROM } from '../../harness/lib/platform.mjs';

const romDir = process.env.VQA_ROM_DIR ?? '';
const GAMES = {
  emerald: { code: 'BPEE', roms: [process.env.VQA_ROM_EMERALD, DEFAULT_ROM, join(romDir, 'Emerald-USA.gba')], states: join(ROOT, '.local', 'states'), mainStates: '.local/states' },
  firered: { code: 'BPRE', roms: [process.env.VQA_ROM_FIRERED, process.env.COOP_ROM, join(romDir, 'FireRed-USA.gba')], states: join(ROOT, '.local-fr', 'states'), mainStates: '.local-fr/states' },
};

const gameCode = (p) => { const b = readFileSync(p).subarray(0xac, 0xb0); return b.toString('latin1'); };
function findRom(g) {
  for (const p of g.roms) if (p && existsSync(p) && gameCode(p) === g.code) return p;
  return null;
}
// the bench states live in the main checkout's .local* (a worktree has its own copy only when it was copied in)
function stateFile(g, name) {
  for (const base of [g.states, join(ROOT, '..', '..', '..', g.mainStates)]) { const f = join(base, `${name}.ss0`); if (existsSync(f)) return f; }
  return null;
}

// step ops: ['give'] (a starter in the party: the bench states are saved before the first Pokemon, and a battle with an empty party
// draws "?" Lv0 0/0, a screen no real game reaches) ['frames', n] ['press', KEY, hold, wait] ['shot']. `load` names a bench state ('' = from reset). `frozen`: a second
// frame 60 frames later must differ (the screen is animated, so equal frames mean the game hung).
export const STATES = [
  { id: 'emu/emerald/title', game: 'emerald', load: '', steps: [['frames', 4800], ['shot']], frozen: true },
  { id: 'emu/emerald/littleroot', game: 'emerald', load: 'littleroot', steps: [['frames', 30], ['shot']] },
  { id: 'emu/emerald/route102', game: 'emerald', load: 'route102', steps: [['frames', 30], ['shot']] },
  { id: 'emu/emerald/route102-menu', game: 'emerald', load: 'route102', steps: [['frames', 30], ['press', 'START', 4, 30], ['shot']] },
  { id: 'emu/emerald/route102-text', game: 'emerald', load: 'route102', steps: [['frames', 30], ...Array(8).fill(['press', 'LEFT', 16, 4]), ['frames', 200], ['shot']] },
  { id: 'emu/emerald/route102-battle-start', game: 'emerald', load: 'route102', steps: [['give'], ['frames', 30], ...Array(8).fill(['press', 'LEFT', 16, 4]), ['frames', 200], ...Array(12).fill(['press', 'A', 4, 60]), ['shot']] },
  { id: 'emu/emerald/route102-battle-turn', game: 'emerald', load: 'route102', steps: [['give'], ['frames', 30], ...Array(8).fill(['press', 'LEFT', 16, 4]), ['frames', 200], ...Array(26).fill(['press', 'A', 4, 60]), ['shot']] },
  { id: 'emu/emerald/route110', game: 'emerald', load: 'route110', steps: [['frames', 30], ['shot']] },
  { id: 'emu/emerald/slateport', game: 'emerald', load: 'slateport', steps: [['frames', 30], ['shot']] },
  { id: 'emu/firered/title', game: 'firered', load: '', steps: [['frames', 5400], ['shot']], frozen: true },
  { id: 'emu/firered/pallet', game: 'firered', load: 'littleroot', steps: [['frames', 30], ['shot']] },
  { id: 'emu/firered/viridian', game: 'firered', load: 'viridian', steps: [['frames', 30], ['shot']] },
  { id: 'emu/firered/pallet-menu', game: 'firered', load: 'littleroot', steps: [['frames', 30], ['press', 'START', 4, 30], ['shot']] },
];

export async function captureEmu(outDir, { only = [], log = () => {} } = {}) {
  const results = [];
  const picked = STATES.filter((s) => only.length === 0 || only.some((o) => s.id.includes(o)));
  for (const gname of Object.keys(GAMES)) {
    const g = GAMES[gname], list = picked.filter((s) => s.game === gname);
    if (!list.length) continue;
    const rom = findRom(g);
    if (!rom) { for (const s of list) results.push({ id: s.id, skipped: `no ${g.code} ROM (set VQA_ROM_${gname.toUpperCase()})` }); continue; }
    for (const s of list) {
      const t0 = Date.now();
      const file = join(outDir, `${s.id.replaceAll('/', '__')}.png`);
      mkdirSync(dirname(file), { recursive: true });
      let e;
      try {
        e = await Emu.start({ name: 'vqa', scripts: [], rom });
        if (s.load) {
          const f = stateFile(g, s.load);
          if (!f) { results.push({ id: s.id, skipped: `bench state ${s.load}.ss0 missing` }); continue; }
          await e.load(f);
        }
        for (const [op, a, b, c] of s.steps) {
          if (op === 'give') { const { giveOwn } = await import('../../harness/lib/game.mjs'); await giveOwn(e, {}); }
          else if (op === 'frames') await e.frames(a);
          else if (op === 'press') await e.press(KEY[a], b, c);
          else if (op === 'shot') await e.shot(file);
        }
        const r = { id: s.id, file, kind: 'emu', ms: Date.now() - t0 };
        if (s.frozen) { const f2 = file.replace(/\.png$/, '.later.png'); await e.frames(60); await e.shot(f2); r.later = f2; }
        results.push(r);
        log(`captured ${s.id} (${r.ms} ms)`);
      } catch (x) { results.push({ id: s.id, skipped: `emulator error: ${x.message}` }); }
      finally { try { e?.proc.kill(); } catch { /* gone */ } }
    }
  }
  return results;
}
