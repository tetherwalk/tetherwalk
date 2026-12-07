// SPDX-License-Identifier: GPL-3.0-or-later

// Portal frames for the visual QA (layer 1 input): portal/shots.mjs renders every portal screen offscreen (xvfb-run) per device
// profile; this picks the fixed list below out of its output folder. A state = a device class + a screen stem (the file name
// without its NN- number prefix). Add a screen = add a stem.
import { existsSync, readdirSync, copyFileSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { ROOT } from '../../harness/lib/emu.mjs';

export const SHOTS = join(ROOT, '.local', 'ui-shots');
export const CLASSES = [['phone', 'phone-720', 'portrait'], ['tablet', 'tablet-2560', 'landscape'], ['monitor', 'monitor-2560', 'desktop']];
export const STEMS = [
  'lobby-first-start', 'setup-1', 'lobby-library-two-roms', 'lobby-error-bad-rom', 'dialog-delete-rom', 'local-phone-hosting-qr',
  'local-joiner-host-ready', 'room-created-waiting', 'game-screen', 'game-menu', 'game-saves', 'game-route-guide', 'game-settings',
  'editor-touch-layout', 'settings-01-common-settings', 'settings-03-cheats', 'settings-08-extras', 'settings-11-about',
];

export function renderPortal(log = () => {}) {
  if (spawnSync('which', ['xvfb-run'], { encoding: 'utf8' }).status !== 0) return { ok: false, why: 'xvfb-run missing' };
  const r = spawnSync('node', [join(ROOT, 'portal', 'shots.mjs'), ...CLASSES.map((c) => c[1]), '--lang=en', '--theme=dark'], { encoding: 'utf8', timeout: 1_800_000, env: process.env });
  log((r.stdout ?? '').split('\n').filter((l) => /^(PASS|FAIL)/.test(l)).slice(-4).join(' | '));
  return { ok: r.status === 0, why: r.status === 0 ? '' : 'shots.mjs failed' };
}

// copies the picked shots into outDir as <id>.png; returns [{id,file}] and [{id,skipped}]
export function capturePortal(outDir, { only = [] } = {}) {
  const out = [];
  if (!existsSync(SHOTS)) return [{ id: 'portal/*', skipped: 'no .local/ui-shots (render first)' }];
  const dirs = readdirSync(SHOTS);
  mkdirSync(outDir, { recursive: true });
  for (const [cls, prefix] of CLASSES) {
    const dir = dirs.find((d) => d.startsWith(prefix) && d.endsWith('-en'));
    for (const stem of STEMS) {
      const id = `portal/${cls}/${stem}`;
      if (only.length && !only.some((o) => id.includes(o))) continue;
      const f = dir && readdirSync(join(SHOTS, dir)).find((n) => n.replace(/^\d+-/, '') === `${stem}.png`);
      if (!f) { out.push({ id, skipped: `no ${stem} in ${dir ?? prefix}` }); continue; }
      const file = join(outDir, `${id.replaceAll('/', '__')}.png`);
      copyFileSync(join(SHOTS, dir, f), file);
      out.push({ id, file, kind: 'portal' });
    }
  }
  return out;
}
