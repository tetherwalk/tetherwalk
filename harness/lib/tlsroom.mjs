// SPDX-License-Identifier: GPL-3.0-or-later

// COOP_TLS=1: the bench's room is reached over TLS on the loopback, as an online room is. The relay's own TLS listener
// (server/tls.mjs) with a throwaway certificate, and in front of it what the app's bridge does (portal/project/online_bridge.gd):
// a plain port on 127.0.0.1 that dials it, checks the certificate and passes the bytes both ways. The games keep their plain sockets.
import net from 'node:net';
import tls from 'node:tls';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { certificates } from '../../portal/loopback-tls.mjs';
import { createTlsListener } from '../../server/tls.mjs';

const listen = (server) => new Promise((ok) => server.listen(0, '127.0.0.1', () => ok(server.address().port)));

// onConnection: the relay's (createServer().onConnection). Returns { port, stats, summary(), close() }.
export async function tlsRoom(onConnection) {
  const dir = mkdtempSync(join(tmpdir(), 'bench-tls-'));
  const leaf = certificates(dir);
  writeFileSync(join(dir, 'chain.pem'), leaf.cert);
  writeFileSync(join(dir, 'leaf.key'), leaf.key);
  const ca = readFileSync(join(dir, 'ca.pem'));
  const front = createTlsListener({ onConnection, certFile: join(dir, 'chain.pem'), keyFile: join(dir, 'leaf.key') });
  const frontPort = await listen(front);
  // bytes counts what the certificate-checked side carried; failed, the handshakes refused
  const stats = { handshakes: 0, failed: 0, up: 0, down: 0, protocol: '' };
  const open = new Set();
  const bridge = net.createServer((plain) => {
    const secure = tls.connect({ port: frontPort, host: '127.0.0.1', servername: 'localhost', ca });
    open.add(plain); open.add(secure);
    plain.setNoDelay(true); secure.setNoDelay(true);
    secure.once('secureConnect', () => { stats.handshakes++; stats.protocol = secure.getProtocol(); });
    secure.once('error', () => { if (!secure.authorized) stats.failed++; });
    for (const [from, to, way] of [[plain, secure, 'up'], [secure, plain, 'down']]) {
      from.on('data', (d) => { stats[way] += d.length; to.write(d); });
      from.on('end', () => to.end());
      from.on('error', () => from.destroy());
      from.on('close', () => { open.delete(from); to.destroy(); });
    }
  });
  const port = await listen(bridge);
  return {
    port, stats,
    summary: () => `TLS room: ${stats.handshakes} handshakes (${stats.protocol}), ${stats.failed} refused, ${stats.up} bytes up, ${stats.down} down`,
    close() { bridge.close(); front.close(); for (const s of open) s.destroy(); rmSync(dir, { recursive: true, force: true }); },
  };
}
