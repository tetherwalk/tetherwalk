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

// The one network guard of the tests. Chromium drops every request under way (ERR_NETWORK_CHANGED) when any network interface of the
// computer comes or goes (a VPN, a container), and a page then stays half loaded. Node does not, so here it fetches the computer's own
// addresses for the browser, in every context and page it opens. A test's own page.route() still comes first; it hands on with
// route.fallback(), because route.continue() goes back to Chromium. An event stream never ends, so it is left to the browser.
// Each file has a connection of its own ("close"): a kept one that the server drops just then would lose the file, and nobody asks again.
const LOCAL = /^https?:\/\/(127\.0\.0\.1|localhost|\[::1\]):/;

export function steady(browser) {
  const newContext = browser.newContext.bind(browser); // browser.newPage() goes through newContext() too
  browser.newContext = async (...args) => {
    const ctx = await newContext(...args);
    // A page Node fetched counts as one from the internet, so Chromium would refuse its WebSocket to this computer
    // (ERR_BLOCKED_BY_LOCAL_NETWORK_ACCESS_CHECKS). An older Chromium knows neither the rule nor the permission.
    await ctx.grantPermissions(['local-network-access']).catch(() => {});
    await ctx.route(LOCAL, async (route) => {
      if (route.request().resourceType() === 'eventsource') return route.fallback();
      try {
        const headers = { ...route.request().headers(), connection: 'close' };
        await route.fulfill({ response: await route.fetch({ maxRedirects: 0, headers }) });
      } catch { // the server refused it, or the page closed meanwhile
        await route.abort().catch(() => {});
      }
    });
    return ctx;
  };
  return browser;
}

// { pw, browser }, or null when this machine has none. `ignoreDefaultArgs`: more of Chromium's default options to drop.
export async function startChromium({ ignoreDefaultArgs = [], ...options } = {}) {
  const drop = [...ignoreDefaultArgs, ...sharedMemoryArgs()];
  for (const pw of playwrights()) {
    for (const executablePath of [undefined, ...shells()]) {
      try { return { pw, browser: steady(await pw.chromium.launch({ headless: true, ...options, executablePath, ignoreDefaultArgs: drop })) }; } catch { /* the next one */ }
    }
  }
  return null;
}
