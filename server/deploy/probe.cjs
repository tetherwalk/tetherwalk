// SPDX-License-Identifier: GPL-3.0-or-later
// Runs inside the relay's container, on its loopback. Settings come from the container's environment.
//   health       a `ping` over TLS answered by `pong` (the certificate is not checked: it names the public host, not loopback)
//   fingerprint  the certificate the listener is serving and the one in the file: exit 0 when they are the same
//   status       the relay's status JSON
'use strict';
const tls = require('node:tls');
const http = require('node:http');
const { readFileSync } = require('node:fs');
const { X509Certificate } = require('node:crypto');

const what = process.argv[2];
const fail = (why) => { console.error(why); process.exit(1); };
setTimeout(() => fail('no answer within 5 s'), 5000).unref();

if (what === 'status') {
  http.get({ host: '127.0.0.1', port: process.env.HEALTH_PORT, path: '/health' }, (res) => res.pipe(process.stdout))
    .on('error', (e) => fail(e.message));
} else {
  const sock = tls.connect({ host: '127.0.0.1', port: Number(process.env.TLS_PORT), rejectUnauthorized: false });
  sock.on('error', (e) => fail(e.message));
  sock.on('secureConnect', () => {
    if (what === 'fingerprint') {
      const served = sock.getPeerCertificate().fingerprint256;
      const filed = new X509Certificate(readFileSync(process.env.TLS_CERT)).fingerprint256;
      sock.destroy();
      if (served !== filed) fail(`serving ${served.slice(0, 23)}, file has ${filed.slice(0, 23)}`);
      console.log(served.slice(0, 23));
      return;
    }
    let text = '';
    sock.setEncoding('utf8');
    sock.on('data', (d) => { text += d; if (text.includes('"pong"')) sock.destroy(); });
    sock.write('{"t":"ping"}\n');
  });
}
