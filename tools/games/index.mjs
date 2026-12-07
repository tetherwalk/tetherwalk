// SPDX-License-Identifier: GPL-3.0-or-later

// Shared by the generators: which game (tools/games/<id>.mjs), the command line, and the writer that either writes a generated
// file or, with --check, compares it with the committed one. Per-game data lives in the config files, never in the generators.
import { readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { execSync } from 'node:child_process';
import { join, dirname, isAbsolute } from 'node:path';
import { fileURLToPath } from 'node:url';
import bpee from './bpee.mjs';
import bpre from './bpre.mjs';
import bpge from './bpge.mjs';
import bpre1 from './bpre1.mjs';
import bpge1 from './bpge1.mjs';
import fr0 from './fr0.mjs';
import rr41 from './rr41.mjs';

export const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
export const GAMES = { bpee, bpre, bpge, bpre1, bpge1, fr0, rr41 };

// argv without the flags: { game, check, header, args }. --game <id> (default bpee), --check, --header
export function parseArgs(argv) {
  const o = { game: bpee, check: false, header: false, args: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--check') o.check = true;
    else if (a === '--header') o.header = true;
    else if (a === '--game' || a.startsWith('--game=')) {
      const id = a === '--game' ? argv[++i] : a.slice(7);
      if (!GAMES[id]) { console.error(`unknown game "${id}"; known: ${Object.keys(GAMES).join(', ')}`); process.exit(2); }
      o.game = GAMES[id];
    } else o.args.push(a);
  }
  return o;
}

// the pret tree's commit. Without GIT_DIR & co.: inside a git hook (pre-push runs check.sh) they point at this repository, and
// `git rev-parse` would answer with our HEAD instead of pret's
export const commit = (dir) => {
  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^GIT_(DIR|WORK_TREE|INDEX_FILE|PREFIX)$/.test(k)));
  try { return execSync('git rev-parse --short=8 HEAD', { cwd: dir, env, windowsHide: true, stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim(); }
  catch { return 'unknown'; }
};

// The writer of one run. write(rel, text): in --check mode nothing is written and a difference is remembered; done() prints the
// verdict and returns the exit code.
export function writer(check) {
  const bad = [];
  return {
    write(rel, txt) {
      // an absolute path is written as is (a private generator runs gen-tables on a reference build into a temporary folder)
      const p = isAbsolute(rel) ? rel : join(root, rel);
      const out = txt.replace(/\r\n/g, '\n');
      if (check) {
        const have = existsSync(p) ? readFileSync(p, 'utf8').replace(/\r\n/g, '\n') : null;
        if (have !== out) bad.push(rel);
        return;
      }
      mkdirSync(dirname(p), { recursive: true });
      writeFileSync(p, out);
    },
    done(what) {
      if (!check) return 0;
      if (bad.length) { console.error(`${what}: does not reproduce ${bad.join(', ')}; run the generator without --check`); return 1; }
      console.log(`${what}: every generated file is up to date`);
      return 0;
    },
  };
}
