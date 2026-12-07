// SPDX-License-Identifier: GPL-3.0-or-later

// Test helper: starts the relay the server's tests talk to. By default the Node relay (server.mjs) in this process; with COOP_RELAY=godot the
// portal's GDScript port (portal/project/relay.gd) in a headless Godot (GODOT = its console executable), so both relays
// pass the same tests: COOP_RELAY=godot node --test server/
// Returns { port, rooms, stop }: rooms has .has(code), .get(code).saved and .size (for Godot, followed from its "room X created/closed" lines).
import { spawn } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createServer } from './server.mjs';

const PROJECT = join(dirname(fileURLToPath(import.meta.url)), '..', 'portal', 'project');
const GODOT = process.env.GODOT ?? join(process.env.LOCALAPPDATA ?? '', 'Microsoft', 'WinGet', 'Packages',
  'GodotEngine.GodotEngine_Microsoft.Winget.Source_8wekyb3d8bbwe', 'Godot_v4.7.2-stable_win64_console.exe');

export const RELAY = process.env.COOP_RELAY === 'godot' ? 'godot' : 'node';

// singleRoom (the Local game's mode: a join without a code enters the only room) exists only in the portal's relay.
/**
 * Starts a relay on a free loopback port.
 * @param {object} [opts] idleMs, maxLine, roomTtlMs and frameMs override the relay's defaults; singleRoom is Godot-only.
 * @returns {Promise<{port: number, rooms: Map, stop: () => Promise<void>}>}
 */
export async function startRelay({ idleMs, maxLine, roomTtlMs, singleRoom, frameMs } = {}) {
  if (RELAY === 'node') {
    const { server, rooms } = createServer({ idleMs, maxLine, roomTtlMs, frameMs });
    await new Promise((r) => server.listen(0, '127.0.0.1', r));
    return { port: server.address().port, rooms, stop: () => new Promise((r) => server.close(r)) };
  }
  const args = ['--headless', '--path', PROJECT, '--script', 'res://relay_main.gd', '--', '--port', '0', '--bind', '127.0.0.1'];
  if (idleMs) args.push('--idle-ms', String(idleMs));
  if (maxLine) args.push('--max-line', String(maxLine));
  if (roomTtlMs) args.push('--room-ttl-ms', String(roomTtlMs));
  if (frameMs !== undefined) args.push('--frame-ms', String(frameMs));
  if (singleRoom) args.push('--single-room');
  const p = spawn(GODOT, args, { windowsHide: true });
  const rooms = new Map(); // code -> { saved } (what the tests look at)
  let out = '';
  let line = '';
  const port = await new Promise((res, rej) => {
    const t = setTimeout(() => rej(new Error(`the Godot relay did not start:\n${out}`)), 30_000);
    p.on('exit', () => rej(new Error(`the Godot relay exited:\n${out}`)));
    p.stdout.setEncoding('utf8');
    p.stdout.on('data', (d) => {
      out += d;
      const lines = (line + d).split('\n');
      line = lines.pop();
      for (const l of lines) {
        const m = /^room (\w+) (created|closed|expired)\r?$/.exec(l);
        if (m) m[2] === 'created' ? rooms.set(m[1], { saved: [0, 0] }) : rooms.delete(m[1]);
        const S = /^room (\w+) saved (\d+),(\d+)\r?$/.exec(l);
        if (S && rooms.has(S[1])) rooms.get(S[1]).saved = [Number(S[2]), Number(S[3])];
        const L = /^Room relay listening on .*:(\d+)\r?$/.exec(l);
        if (L) { clearTimeout(t); res(Number(L[1])); }
      }
    });
    p.stderr.on('data', (d) => { out += d; });
  });
  return { port, rooms, stop: () => new Promise((r) => { p.once('exit', r); p.kill(); }) };
}
