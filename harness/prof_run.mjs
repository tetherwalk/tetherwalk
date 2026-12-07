// SPDX-License-Identifier: GPL-3.0-or-later

// Where the client spends its frame time: runs 600 frames in Littleroot under harness/lib/prof.lua and prints the top functions and lines.
//   node harness/prof_run.mjs     (hold the bench lock; needs .local/bin and .local/states)
import { Emu, LUA_MAIN, ROOT } from './lib/emu.mjs';
import { ensureStates } from './lib/boot.mjs';
import { join } from 'node:path';
const states = await ensureStates();
const e = await Emu.start({ name: 'perf', scripts: [LUA_MAIN, join(ROOT, 'harness', 'lib', 'prof.lua')] });
try {
  await e.load(states.littleroot);
  await e.frames(60);
  await e.lua('PROF.on = true');
  await e.frames(600);
  await e.lua('PROF.on = false; PROF.dump(30)');
  console.log(e.logs.filter((l) => l.startsWith('PROF')).join('\n'));
} finally { await e.close(); }
