// SPDX-License-Identifier: GPL-3.0-or-later

// The headless Chromium of the tests: one place that finds Playwright and a browser, so that a test is not skipped on a machine that has both.
import { createRequire } from 'node:module';
import { existsSync, readdirSync } from 'node:fs';
import { homedir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { sharedMemoryArgs } from './platform.mjs';

export const NO_CHROMIUM = 'no headless Chromium (set PLAYWRIGHT_DIR to a folder with playwright installed)';

// PLAYWRIGHT_DIR first (a folder whose node_modules holds playwright), then the shared cache folder, this repository's own packages and
// the website's.
function* playwrights() {
  const root = fileURLToPath(new URL('../..', import.meta.url));
  for (const dir of [process.env.PLAYWRIGHT_DIR, join(homedir(), '.cache', 'mods-playwright'), root, join(root, 'web')]) {
    if (!dir) continue;
    for (const name of ['playwright', 'playwright-core']) {
      try { yield createRequire(join(dir, 'package.json'))(name); } catch { /* not here */ }
    }
  }
}

// A headless shell already downloaded, whichever version of Playwright brought it.
function* shells() {
  const base = join(homedir(), '.cache', 'ms-playwright');
  if (!existsSync(base)) return;
  for (const dir of readdirSync(base).filter((d) => d.startsWith('chromium_headless_shell')).sort().reverse()) {
    const file = join(base, dir, 'chrome-headless-shell-linux64', 'chrome-headless-shell');
    if (existsSync(file)) yield file;
  }
}

// { pw, browser }, or null when this machine has none. `ignoreDefaultArgs`: more of Chromium's default options to drop.
export async function startChromium({ ignoreDefaultArgs = [], ...options } = {}) {
  const drop = [...ignoreDefaultArgs, ...sharedMemoryArgs()];
  for (const pw of playwrights()) {
    for (const executablePath of [undefined, ...shells()]) {
      try { return { pw, browser: await pw.chromium.launch({ headless: true, ...options, executablePath, ignoreDefaultArgs: drop }) }; } catch { /* the next one */ }
    }
  }
  return null;
}
