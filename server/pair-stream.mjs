// SPDX-License-Identifier: GPL-3.0-or-later

// Test helper: a scripted session on a plain (two-seat) room, recorded as the raw bytes each client receives.
// The golden file (server/golden/pair-stream.json) holds the stream of each relay implementation as captured before trio rooms
// existed (the Godot relay sorts keys and forwards the original line); trio.test.mjs replays the script and checks that a
// two-seat room stays byte for byte identical.
import net from 'node:net';

const wait = (ms) => new Promise((r) => setTimeout(r, ms));

/**
 * Plays the scripted session against a relay and returns what each client received.
 * @param {number} port TCP port of a relay on 127.0.0.1.
 * @returns {Promise<Record<string, string>>} raw received text per client name, with the random room code replaced by "ROOM".
 */
export async function recordPairStream(port) {
  const raw = {};
  const socks = {};
  const open = async (name) => {
    const sock = net.connect(port, '127.0.0.1');
    sock.setEncoding('utf8');
    raw[name] = '';
    sock.on('data', (d) => { raw[name] += d; });
    sock.on('error', () => {});
    await new Promise((r) => sock.once('connect', r));
    socks[name] = sock;
  };
  const say = async (name, line) => { socks[name].write(typeof line === 'string' ? line : JSON.stringify(line) + '\n'); await wait(120); };
  for (const n of ['A', 'B', 'C']) await open(n);
  await say('A', { t: 'create' });
  const code = /"room":"([A-Z0-9]{4})"/.exec(raw.A)[1];
  await say('B', { t: 'join', room: code.toLowerCase() });
  await say('C', { t: 'join', room: code });
  await say('A', { t: 'ping' });
  await say('A', '{"t":"pos","x":3,"y":4,"d":1}\n');
  await say('B', { t: 'flags', f: [[1, 1]], v: [] });
  await say('A', { t: 'gf', k: 1, i: 5, n: 2, b: 3 });
  await say('B', { t: 'hi', n: 1, q: 0 });
  await say('B', { t: 'sd', n: 2, q: 1 });
  await say('A', { t: 'hi', n: 2, q: 0, f: true });
  await say('A', { t: 'swap', active: [1, 0] }); // trio words mean nothing in a pair room: forwarded as is
  await say('B', { t: 'watch', seat: 0 });
  await say('A', { t: 'create', n: 3 }); // already in a room
  socks.B.destroy(); await wait(150);
  await open('B2');
  await say('B2', { t: 'join', room: code, seat: 1 });
  await say('A', { t: 'leave' });
  await say('B2', { t: 'ping' });
  for (const s of Object.values(socks)) s.destroy();
  // the room code is random: name it
  return Object.fromEntries(Object.entries(raw).map(([k, v]) => [k, v.split(code).join('ROOM')]));
}
