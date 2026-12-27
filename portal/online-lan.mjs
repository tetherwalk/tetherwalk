// SPDX-License-Identifier: GPL-3.0-or-later

// Plays an online room against a relay that runs on another device of the home network, and measures it: by hand, never in check.sh.
//   node portal/online-lan.mjs --relay=HOST:PORT --rom=PATH --sav=SAVE [--line=home|slow|mobile] [--seconds=60] [--cuts=0] [--ca=FILE]
// Two apps in one Godot process (project/tests/check_online_lan.gd) reach the relay through a proxy that counts the bytes of both players,
// (--ca: over TLS, for a test server whose certificate that authority signed and which also names 127.0.0.1, where the proxy listens)
// adds the line's delay and cuts the connections when the check asks for it. --runs=FILE: one shell command a line, each run while both play
// (a restart of the server, say), with --after=60 seconds of play before the next. Prints the check's lines and the traffic of the walk.
import { exec, spawn } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts } from '../harness/lib/platform.mjs';
import { createBadNetwork } from '../server/bad-network.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url)), '..'), 'portal', 'project');
const LINES = {
  home: {},
  slow: { latencyMs: 150, jitterMs: 100, bytesPerS: 4096, handshake: true },
  mobile: { latencyMs: 60, jitterMs: 120, bytesPerS: 16384, handshake: true, stalls: { every: [8000, 20000], for: [800, 3000] } },
};
const HEADERS = 52; // bytes of IP and TCP headers (with timestamps) around each piece; its acknowledgement costs the same the other way

const args = Object.fromEntries(process.argv.slice(2).map((a) => a.replace(/^--/, '').split(/=(.*)/s).slice(0, 2)));
const [host, port] = (args.relay ?? '').split(':');
const line = LINES[args.line ?? 'home'];
if (!host || !port || !args.rom || !args.sav || !line) {
  console.error('usage: node portal/online-lan.mjs --relay=HOST:PORT --rom=PATH --sav=SAVE [--line=home|slow|mobile] [--seconds=60] [--cuts=0] [--ca=FILE]');
  process.exit(2);
}

const runs = args.runs ? readFileSync(args.runs, 'utf8').split('\n').filter(Boolean) : [];
const proxy = await createBadNetwork({ host, port: Number(port), ...line });
const scratch = scratchEnv('olan');
const root = dirname(scratch.env.COOP_PORTAL_CFG);
const ctl = join(root, 'ctl');
mkdirSync(ctl);

const total = () => {
  const t = { up: 0, down: 0, pieces: 0 };
  for (const l of proxy.links) { t.up += l.up.bytes; t.down += l.down.bytes; t.pieces += l.up.pieces + l.down.pieces; }
  return t;
};
let from = null;
function mark(name) {
  const now = { ...total(), at: Date.now() };
  if (name !== 'end') { from = now; return; }
  const s = (now.at - from.at) / 1000;
  const up = now.up - from.up;
  const down = now.down - from.down;
  const wire = up + down + (now.pieces - from.pieces) * HEADERS * 2;
  const mb = (n) => (n / s * 3600 / 1e6).toFixed(2);
  console.log(`TRAFFIC ${s.toFixed(0)} s, both players: to the server ${(up / s).toFixed(0)} B/s, from it ${(down / s).toFixed(0)} B/s; an hour of the room: ${mb(up)} MB in, ${mb(down)} MB out, about ${mb(wire)} MB on the wire`);
}
const live = () => proxy.links.filter((l) => !l.dead);
function obey(cmd) {
  if (cmd.startsWith('mark ')) mark(cmd.slice(5));
  else if (cmd === 'cut') live().forEach((l) => l.cut());
  else if (cmd === 'cut one') live().at(-1)?.cut();
  else if (cmd === 'silence') live().forEach((l) => l.halfOpen());
  else if (cmd.startsWith('run ')) {
    const what = runs[Number(cmd.slice(4))];
    exec(what, (e, out, err) => console.log(`RUN "${what.slice(-60)}": ${`${out}${err}`.trim().split('\n').at(-1).slice(0, 160)}`));
  }
}
let next = 1;
const poll = setInterval(() => {
  const cmd = join(ctl, `cmd-${next}`);
  if (!existsSync(cmd)) return;
  obey(readFileSync(cmd, 'utf8'));
  writeFileSync(join(ctl, 'tmp'), '');
  renameSync(join(ctl, 'tmp'), join(ctl, `ack-${next}`));
  next += 1;
}, 50);

const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(root, 'roms') };
delete env.COOP_PORTAL_CFG;
mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
const child = spawn(findGodot(), ['--headless', '--path', PROJECT, '--script', 'res://tests/check_online_lan.gd', '--', `--rom=${resolve(args.rom)}`, `--sav=${resolve(args.sav)}`,
  `--server=${args.ca ? 'tls://' : ''}127.0.0.1:${proxy.port}`, `--ctl=${ctl}`, `--seconds=${args.seconds ?? 60}`, `--cuts=${args.cuts ?? 0}`,
  `--runs=${runs.length}`, `--after=${args.after ?? 60}`,
  ...(args.ca ? [`--ca=${resolve(args.ca)}`] : [])], { env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
let text = '';
for (const s of [child.stdout, child.stderr]) {
  s.on('data', (d) => { text += d; });
}
const limit = setTimeout(() => child.kill('SIGKILL'), 1200000);
let signal = null;
const status = await new Promise((ok) => { child.on('close', (code, sig) => { signal = sig; ok(code); }); });
clearTimeout(limit);
clearInterval(poll);
console.log(text.split('\n').filter((l) => /^ONLINE[OP] |SCRIPT ERROR|Parse Error/.test(l)).join('\n'));
if (!text.includes('ONLINEO done')) console.log(`the app ended before the check did: exit ${status}, signal ${signal}\n${text.slice(-3000)}`);
await proxy.close();
scratch.cleanup();
process.exit(status === 0 && text.includes('ONLINEO done failed=0') ? 0 : 1);
