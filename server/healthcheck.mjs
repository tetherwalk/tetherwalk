// SPDX-License-Identifier: GPL-3.0-or-later

// Container health probe and monitoring check: connects to the relay's TCP port, sends `ping` and expects `pong`. Exit 0 = healthy, 1 = not.
// Use: node healthcheck.mjs [host] [port]   (defaults 127.0.0.1 and $PORT or 7777). The relay logs nothing for this connection.
import net from 'node:net';

const host = process.argv[2] ?? '127.0.0.1';
const port = Number(process.argv[3] ?? process.env.PORT ?? 7777);
const sock = net.connect(port, host);
const fail = (why) => { console.error(`unhealthy: ${why}`); process.exit(1); };
const timer = setTimeout(() => fail('no pong within 4 s'), 4000);
let buf = '';
sock.on('connect', () => sock.write('{"t":"ping"}\n'));
sock.on('data', (d) => {
  buf += d;
  if (buf.includes('"pong"')) { clearTimeout(timer); console.log('healthy'); sock.destroy(); process.exit(0); }
});
sock.on('error', (e) => fail(e.message));
