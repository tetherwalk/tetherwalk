// SPDX-License-Identifier: GPL-3.0-or-later

/** Read-only status over HTTP for a monitor: counts, version and uptime; no room code and no address. */
import http from 'node:http';

/**
 * @param {() => object} status createServer().status
 * @returns {import('node:http').Server} not listening yet
 */
export function createHealth(status) {
  const server = http.createServer((req, res) => {
    if (req.method !== 'GET' || req.url !== '/health') { res.writeHead(404).end(); return; }
    res.writeHead(200, { 'content-type': 'application/json', 'cache-control': 'no-store' }).end(`${JSON.stringify(status())}\n`);
  });
  server.requestTimeout = 5000;
  server.headersTimeout = 5000;
  server.maxConnections = 20;
  return server;
}
