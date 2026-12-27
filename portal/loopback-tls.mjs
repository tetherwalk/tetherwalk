// SPDX-License-Identifier: GPL-3.0-or-later

// TLS on loopback for the online-room tests: a throwaway test authority and server certificate made with openssl, and a TLS front
// that hands every connection to "pipe". The app under test trusts the authority only because the check sets it (bridge_roots).
import assert from 'node:assert/strict';
import net from 'node:net';
import tls from 'node:tls';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

export const opensslHere = spawnSync('openssl', ['version']).status === 0;

export function certificates(dir) {
  const openssl = (...args) => {
    const r = spawnSync('openssl', args, { cwd: dir, encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr);
  };
  openssl('req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', 'ca.key', '-out', 'ca.pem', '-days', '2', '-subj', '/CN=friends check ca',
    '-addext', 'basicConstraints=critical,CA:TRUE', '-addext', 'keyUsage=critical,keyCertSign');
  openssl('req', '-newkey', 'rsa:2048', '-nodes', '-keyout', 'srv.key', '-out', 'srv.csr', '-subj', '/CN=localhost');
  writeFileSync(join(dir, 'srv.ext'), 'subjectAltName=DNS:localhost\nbasicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\n');
  openssl('x509', '-req', '-in', 'srv.csr', '-CA', 'ca.pem', '-CAkey', 'ca.key', '-CAcreateserial', '-extfile', 'srv.ext', '-out', 'srv.pem', '-days', '2');
  return { key: readFileSync(join(dir, 'srv.key')), cert: readFileSync(join(dir, 'srv.pem')) };
}

// Listens on the loopback with the certificate of `dir` (made here), on both 127.0.0.1 and ::1 when the machine has it: "localhost"
// is one or the other first, and the app's reach probe tries only the first. `pipe(socket)` gets every connection.
export async function tlsFront(dir, pipe) {
  const leaf = certificates(dir);
  const front = tls.createServer(leaf, pipe);
  const port = await new Promise((ok) => front.listen(0, '127.0.0.1', () => ok(front.address().port)));
  const front6 = tls.createServer(leaf, pipe);
  await new Promise((ok) => { front6.once('error', () => ok()); front6.listen(port, '::1', ok); });
  return { port, ca: join(dir, 'ca.pem'), close: () => { front.close(); front6.close(); } };
}

// A front of its own for one test: what it decrypts goes on to 127.0.0.1:target (the latency proxy). `address` is what the app is given.
export async function startFront(target) {
  const dir = mkdtempSync(join(tmpdir(), 'rooms-check-'));
  const open = new Set();
  const front = await tlsFront(dir, (s) => {
    const u = net.connect(target, '127.0.0.1');
    open.add(s); open.add(u);
    s.setNoDelay(true); u.setNoDelay(true);
    for (const [from, to] of [[s, u], [u, s]]) {
      from.on('data', (d) => to.write(d));
      from.on('error', () => from.destroy());
      from.on('close', () => to.destroy());
    }
  });
  return { address: `tls://localhost:${front.port}`, ca: front.ca, close: () => { front.close(); for (const s of open) s.destroy(); rmSync(dir, { recursive: true, force: true }); } };
}
