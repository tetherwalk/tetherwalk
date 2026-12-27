// SPDX-License-Identifier: GPL-3.0-or-later

// Two players in one window, as rendered: under Xvfb (nothing shows on a display), check_two_players_render.gd measures in the
// window's image that each half is drawn whole at every window size, that its smallest text stays readable and, with a ROM, that the
// game picture fills its half and is centred. Skips without Godot or xvfb-run.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DEFAULT_ROM, findGodot, scratchEnv, ownPorts } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const ROM = process.env.COOP_ROM ?? DEFAULT_ROM;
const xvfb = process.platform === 'linux' && spawnSync('xvfb-run', ['--help']).status === 0;
const skip = !existsSync(GODOT) ? 'no Godot' : !xvfb ? 'no xvfb-run' : false;

// `seats` 3 asks for three players: only their pictures and the lines between them (a shorter run)
function render(t, seats) {
  const scratch = scratchEnv('tpr');
  t.after(() => scratch.cleanup());
  const env = { ...scratch.env, ...ownPorts() };
  delete env.COOP_PORTAL_CFG; // the hosted seat takes its own files, as it does for a player
  const user = seats === 3 ? ['--seats=3'] : [];
  const built = existsSync(join(PROJECT, 'bin'));
  if (built && existsSync(ROM)) {
    const dir = dirname(scratch.env.COOP_PORTAL_CFG);
    mkdirSync(join(dir, 'roms'), { recursive: true });
    copyFileSync(ROM, join(dir, 'game.gba'));
    env.COOP_PORTAL_ROMS = join(dir, 'roms');
    delete env.COOP_ROM;
    user.push(`--rom=${join(dir, 'game.gba')}`);
  }
  const r = spawnSync('xvfb-run', ['-a', '-s', '-screen 0 3840x2160x24', GODOT, '--path', PROJECT, '--script', 'res://tests/check_two_players_render.gd',
    '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--audio-driver', 'Dummy', '--resolution', '1280x720', '--position', '0,0', '--', ...user],
  { encoding: 'utf8', timeout: 300000, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('TR '));
  for (const line of lines) t.diagnostic(line);
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1000));
  assert.ok(lines.some((l) => l.startsWith('TR done') && l.includes(' 0 failed')), text.slice(-2500));
  return { lines, withGame: user.some((a) => a.startsWith('--rom=')) };
}

test('two players in one window are drawn whole, readable, centred and told apart (check_two_players_render.gd)', { skip, timeout: 330000 }, (t) => {
  const { lines, withGame } = render(t, 2);
  assert.ok(lines.length > (withGame ? 33 : 12), `too few checks ran (${lines.length}):\n${lines.join('\n')}`);
});

const skip3 = skip || (existsSync(join(PROJECT, 'bin')) && existsSync(ROM) ? false : 'no game to show');
test('three players in one window have a line between pictures that touch', { skip: skip3, timeout: 330000 }, (t) => {
  const { lines } = render(t, 3);
  assert.ok(lines.length >= 12, `too few checks ran (${lines.length}):\n${lines.join('\n')}`);
});
