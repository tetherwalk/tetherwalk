// SPDX-License-Identifier: GPL-3.0-or-later

// The operator's door to a running relay: a Unix socket on the server itself, never a network port, open to the relay's own user only.
// It lists the rooms (no address, name or content) and closes one. The relay opens it when ADMIN_SOCKET names a path (index.mjs).
//   ADMIN_SOCKET=/state/admin.sock node admin.mjs list
//   ADMIN_SOCKET=/state/admin.sock node admin.mjs close ABC123
import net from 'node:net';
import { chmodSync, rmSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const MAX_ASK = 200;

/** Resolves with the listening server once the socket is there. `relay` is what createServer returned. */
export function serveAdmin(relay, path, log = () => {}, { saveWaitMs = 8_000 } = {}) { // under the 10 s either side waits
  const server = net.createServer((sock) => {
    sock.setEncoding('utf8');
    sock.setTimeout(10_000, () => sock.destroy());
    sock.on('error', () => {});
    let buf = '';
    sock.on('data', (d) => {
      buf += d;
      if (buf.length > MAX_ASK) return sock.destroy();
      if (!buf.includes('\n')) return;
      sock.pause();
      let answer;
      try {
        const ask = JSON.parse(buf.slice(0, buf.indexOf('\n')));
        if (ask.cmd === 'list') answer = { rooms: relay.list() };
        else if (ask.cmd === 'close') {
          let late = null;
          const say = (a) => { clearTimeout(late); if (!sock.writableEnded) sock.end(JSON.stringify(a) + '\n'); };
          // "closed" waits for the state file: before that a crash brings the room back, and the operator is told so if it takes too long
          if (relay.closeRoom(ask.room, () => say({ closed: true }))) {
            if (!sock.writableEnded) late = setTimeout(say, saveWaitMs, { closed: true, saved: false });
            return;
          }
          answer = { error: 'no such room' };
        }
        else answer = { error: 'unknown command' };
      } catch { answer = { error: 'bad request' }; }
      sock.end(JSON.stringify(answer) + '\n');
    });
  });
  return new Promise((resolve, reject) => {
    rmSync(path, { force: true }); // left by a relay that was killed
    server.once('error', reject);
    // the socket is made inside listen(): the mask keeps it closed to everybody else from its first moment
    const mask = process.umask(0o177);
    try { server.listen(path, () => { chmodSync(path, 0o600); server.off('error', reject); server.on('error', (e) => log(`operator socket error: ${e.code ?? e.name}`)); resolve(server); }); }
    finally { process.umask(mask); }
  });
}

function ask(path, request) {
  return new Promise((resolve, reject) => {
    const sock = net.connect(path);
    let buf = '';
    sock.setEncoding('utf8');
    sock.setTimeout(10_000, () => sock.destroy(new Error('the relay did not answer')));
    sock.on('connect', () => sock.write(JSON.stringify(request) + '\n'));
    sock.on('data', (d) => { buf += d; });
    sock.on('end', () => { try { resolve(JSON.parse(buf)); } catch { reject(new Error('the relay did not answer')); } });
    sock.on('error', reject);
  });
}

/** The list as the operator reads it */
export function table(rooms) {
  const rows = rooms.map((r) => `${r.room.padEnd(8)} ${`${r.players}/${r.seats}`.padEnd(8)} ${String(r.viewers).padStart(7)} ${String(r.waiting).padStart(7)} ${String(r.quiet_s).padStart(8)}`);
  return [`${'room'.padEnd(8)} ${'players'.padEnd(8)} ${'viewers'.padStart(7)} ${'waiting'.padStart(7)} ${'quiet_s'.padStart(8)}`, ...rows, `${rooms.length} rooms`].join('\n');
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const [cmd, room] = process.argv.slice(2);
  const path = process.env.ADMIN_SOCKET;
  const usage = 'usage: ADMIN_SOCKET=<path> node admin.mjs list | close <room code>';
  try {
    if (!path || !(cmd === 'list' || (cmd === 'close' && room))) throw new Error(usage);
    const answer = await ask(path, { cmd, room });
    if (answer.error) throw new Error(answer.error);
    console.log(cmd === 'list' ? table(answer.rooms) : `closed: its players were told and dropped${answer.saved === false ? '. NOT saved to disk yet: a crash now would bring the room back (see the log)' : ''}`);
  } catch (e) {
    console.error(e.message);
    process.exitCode = 1;
  }
}
