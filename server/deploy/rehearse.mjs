// SPDX-License-Identifier: GPL-3.0-or-later

// Rehearses relay.sh against a real Docker on this machine, everything on loopback and on free high ports, and removes what it made.
//   node rehearse.mjs                      every action, with two players kept in a room; prints the table, exit 1 if a row fails
//   node rehearse.mjs address              which client address the relay sees, bridge network against host network
//   node rehearse.mjs capacity [rooms ...] load over TLS into the container (1 CPU, 1 GB); SECONDS=60 CLIENTS=6 BREAK=1
//   node rehearse.mjs load <address:port> <authority.pem> [rooms ...]  the same load on a relay already running on a test server of the home
//                                          network (its per-address limits at 0, and never the one people use): delays and losses only.
//                                          LOAD_FROM=address,address... (the relay starts 10 TLS handshakes a second per address) LOAD_NAME=name in the certificate
//                                          VOICE=<rooms> with one person always talking, over UDP 7777 (two voice seats a room)
// Needs Docker with Compose, openssl and Node. The certificates are made on the spot in a temporary folder.
import net from 'node:net';
import tls from 'node:tls';
import dgram from 'node:dgram';
import { execFile, execFileSync, fork } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, cpSync, rmSync, chmodSync, readdirSync } from 'node:fs';
import { tmpdir, loadavg } from 'node:os';
import { join, dirname } from 'node:path';
import { X509Certificate } from 'node:crypto';
import { fileURLToPath } from 'node:url';

const SELF = fileURLToPath(import.meta.url);
const HERE = dirname(SELF);
const PROJECT = 'twrehearsal';
const IMAGE = 'twrehearsal-relay';
const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

const sh = (cmd, args, env) => new Promise((ok) => {
  execFile(cmd, args, { env: { ...process.env, ...env }, maxBuffer: 1 << 22 }, (e, stdout, stderr) =>
    ok({ code: e ? (e.code ?? 1) : 0, out: `${stdout}${stderr}`.trim() }));
});
const docker = async (...args) => (await sh('docker', args)).out;

const freePort = () => new Promise((ok) => {
  const s = net.createServer().listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => ok(port)); });
});

// ---- the deployment under test ---------------------------------------------------------------------------------------------------

async function setup(extra = {}) {
  const dir = mkdtempSync(join(tmpdir(), `${PROJECT}-`));
  const certs = join(dir, 'tls');
  const source = join(dir, 'renewed');
  mkdirSync(certs);
  mkdirSync(source);
  chmodSync(dir, 0o755);
  makeCert(certs);
  const [tlsPort, plain, health] = [await freePort(), await freePort(), await freePort()];
  const vars = { PROJECT, RELAY_IMAGE: IMAGE, BIND: '127.0.0.1', TLS_PORT: tlsPort, PLAIN_PORT: plain, VOICE_PORT: plain,
    HEALTH_PORT: health, CERT_DIR: certs, CERT_FILE: 'fullchain.pem', KEY_FILE: 'privkey.pem', CERT_SOURCE_DIR: source,
    MAX_ROOMS: 1000, BACKUP_DIR: join(dir, 'backup'), ...extra };
  const envFile = join(dir, 'relay.env');
  const write = (more = {}) => writeFileSync(envFile, Object.entries({ ...vars, ...more }).map(([k, v]) => `${k}=${v}`).join('\n') + '\n');
  write();
  const relay = async (...args) => {
    const r = await sh('sh', [join(HERE, 'relay.sh'), ...args], { RELAY_ENV: envFile });
    console.log(`  $ relay.sh ${args.join(' ')} -> ${r.code}: ${r.out}`);
    return r;
  };
  const compose = (...args) => docker('compose', '--env-file', envFile, '-f', join(HERE, 'compose.yml'), ...args);
  const container = () => compose('ps', '-aq', 'relay');
  return { dir, certs, source, vars, envFile, write, relay, compose, container };
}

function makeCert(folder) {
  execFileSync('openssl', ['req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes', '-days', '2',
    '-subj', '/CN=relay.test', '-addext', 'subjectAltName=IP:127.0.0.1', '-keyout', join(folder, 'privkey.pem'),
    '-out', join(folder, 'fullchain.pem')], { stdio: 'ignore' });
  chmodSync(join(folder, 'privkey.pem'), 0o600);
  // the container's user is 1000; a run as root has to hand the files over
  if (process.getuid() === 0) for (const f of readdirSync(folder)) execFileSync('chown', ['1000:1000', join(folder, f)]);
}

async function teardown(d) {
  if (d) {
    await d.compose('down', '-v', '--remove-orphans', '--timeout', '3');
    rmSync(d.dir, { recursive: true, force: true });
  }
  for (const name of (await docker('ps', '-aq', '--filter', `name=^${PROJECT}`)).split('\n').filter(Boolean)) await docker('rm', '-f', name);
  for (const net_ of [`${PROJECT}-net`, `${PROJECT}-net6`]) await sh('docker', ['network', 'rm', net_]);
  for (const tag of (await docker('images', '--format', '{{.Repository}}:{{.Tag}}', IMAGE)).split('\n').filter(Boolean)) await docker('rmi', '-f', tag);
}

// ---- two players who stay in a room ---------------------------------------------------------------------------------------------

/** One connection that speaks the protocol; `next(type)` waits for the next message of those types. */
function line(port, ca, onMessage, onClose = () => {}) {
  const { LOAD_HOST: host = '127.0.0.1', LOAD_NAME: servername, LOAD_FROM } = process.env;
  const from = LOAD_FROM?.split(',') ?? []; // our addresses, in turn: the relay lets each one start only so many TLS handshakes a second
  const sock = tls.connect({ host, port, ca, ...(servername && { servername }), ...(from.length && { localAddress: from[Math.floor(Math.random() * from.length)] }) });
  let rest = '';
  sock.setEncoding('utf8');
  sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); for (const l of p) onMessage(JSON.parse(l)); });
  sock.on('error', () => {});
  sock.on('close', onClose);
  return { sock, say: (m) => { if (sock.writable) sock.write(`${JSON.stringify(m)}\n`); } };
}

/** Sends one request on a fresh connection and returns the answer (or an error object) and the connection. */
function ask(d, message) {
  return new Promise((ok) => {
    const ca = readFileSync(join(d.certs, 'fullchain.pem'));
    const l = line(d.vars.TLS_PORT, ca, (m) => { if (m.t === 'joined' || m.t === 'error') ok({ ...m, l }); }, () => ok({ t: 'closed', l }));
    l.say(message);
    setTimeout(() => ok({ t: 'timeout', l }), 4000).unref();
  });
}

async function pair(d) {
  const p = { code: '', lost: false, drops: 0, stopped: false, got: [[], []], players: [{ seat: 0 }, { seat: 1 }] };
  const enter = async (i, message) => {
    const me = p.players[i];
    for (;;) {
      if (p.stopped || p.lost) return;
      const r = await new Promise((ok) => {
        let ca;
        try { ca = readFileSync(join(d.certs, 'fullchain.pem')); } catch { ok({ t: 'closed' }); return; }
        const l = line(d.vars.TLS_PORT, ca, (m) => {
          if (m.t === 'joined' || m.t === 'error') ok({ ...m, l });
          else if (m.t === 'pos') p.got[i].push(Date.now());
        }, () => {
          ok({ t: 'closed' });
          if (me.l === l) { me.l = null; p.drops++; if (!p.stopped) enter(i, { t: 'join', room: p.code, seat: i, k: me.vk, v: 4 }); }
        });
        l.say(message);
      });
      if (r.t === 'joined') { me.l = r.l; me.vk = r.vk; p.code ||= r.room; return; }
      r.l?.sock.destroy();
      if (r.t === 'error' && r.code === 'no_such_room') { p.lost = true; return; }
      await wait(250); // the retry pause of these players, part of every cut measured
    }
  };
  await enter(0, { t: 'create', v: 4 });
  await enter(1, { t: 'join', room: p.code, v: 4 });
  const timer = setInterval(() => { for (const x of p.players) x.l?.say({ t: 'pos' }); }, 100);
  p.stop = () => { p.stopped = true; clearInterval(timer); for (const x of p.players) x.l?.sock.destroy(); };
  /** Both players heard the other one after `since`. */
  p.flowing = async (since, ms = 30_000) => {
    for (const end = Date.now() + ms; Date.now() < end && !p.lost; await wait(100)) {
      if (p.got.every((g) => g.at(-1) > since + 500)) return true;
    }
    return false;
  };
  /** The longest time either player went without hearing the other since `since`, in seconds. */
  p.cut = (since) => Math.max(...p.got.map((g) => {
    let worst = 0;
    let last = g.findLast((t) => t <= since) ?? since;
    for (const t of g) if (t > since) { worst = Math.max(worst, t - last); last = t; }
    return Math.max(worst, Date.now() - last) / 1000;
  }));
  await p.flowing(Date.now());
  return p;
}

// ---- the rehearsal --------------------------------------------------------------------------------------------------------------

async function rehearsal() {
  const rows = [];
  const row = (action, kept, cut, result, note = '') => {
    rows.push({ action, kept, cut, result, note });
    console.log(`[${result}] ${action}: room ${kept}, cut ${cut} s ${note}`);
  };
  let d;
  let p;
  try {
    d = await setup();
    const image = async () => docker('inspect', '-f', '{{.Image}}', await d.container());

    const missing = await (async () => { d.write({ CERT_DIR: '' }); const r = await d.relay('start'); d.write(); return r; })();
    row('start with a value missing', '-', '-', missing.code !== 0 && missing.out.includes('CERT_DIR') ? 'PASS' : 'FAIL', 'refused');

    const first = await d.relay('start');
    p = await pair(d);
    row('first start', p.code.length === 6 ? 'created' : 'no', '-', first.code === 0 && await p.flowing(Date.now()) ? 'PASS' : 'FAIL');

    const c = await d.container();
    const conf = await docker('inspect', '-f', '{{.HostConfig.ReadonlyRootfs}} {{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}} {{.HostConfig.Memory}} {{.HostConfig.NanoCpus}} {{.HostConfig.RestartPolicy.Name}} {{.HostConfig.NetworkMode}} {{.Config.User}}', c);
    row('hardening as configured', '-', '-', conf === 'true [ALL] [no-new-privileges:true] 1073741824 1000000000 unless-stopped host node' ? 'PASS' : 'FAIL', conf);

    await d.relay('start');
    row('start again (nothing to do)', 'yes', p.cut(Date.now() - 100).toFixed(1), await d.container() === c && p.drops === 0 ? 'PASS' : 'FAIL');

    /** Runs one action on the pair and writes its row. */
    const act = async (name, action, check, note = '') => {
      if (!p || p.lost) { p?.stop(); p = await pair(d); }
      const since = Date.now();
      const code = p.code;
      const r = await action();
      const flowing = await p.flowing(Date.now());
      const kept = flowing && !p.lost && p.code === code;
      const cut = p.cut(since);
      const good = await check(r);
      row(name, kept ? 'yes' : 'NO', kept ? cut.toFixed(1) : '-', kept && good ? 'PASS' : 'FAIL', note);
      return { r, kept };
    };

    // a change that makes a different image, built by relay.sh itself
    const build = join(d.dir, 'build');
    cpSync(join(HERE, '..'), build, { recursive: true });
    writeFileSync(join(build, 'index.mjs'), `${readFileSync(join(build, 'index.mjs'), 'utf8')}// rehearsal: a newer version\n`);
    const original = await image();
    await act('upgrade (build)', () => sh('sh', [join(HERE, 'relay.sh'), 'upgrade', 'build'], { RELAY_ENV: d.envFile, BUILD_DIR: build }),
      async (r) => { console.log(`  ${r.out}`); return r.code === 0 && await image() !== original; });
    const upgraded = await image();

    const derive = async (tag, cmd) => {
      const folder = join(d.dir, tag);
      mkdirSync(folder);
      writeFileSync(join(folder, 'Dockerfile'), `FROM ${IMAGE}:current\nCMD ${JSON.stringify(cmd)}\n`);
      await docker('build', '-q', '-t', `${IMAGE}:${tag}`, folder);
    };
    await derive('broken', ['node', '-e', 'process.exit(1)']);
    await derive('broken-live', ['sh', '-c', // it also deletes the saved rooms first, as a relay that read them would: going back has to restore them
      '[ "$CANDIDATE" = 1 ] && exec node index.mjs; rm -f /state/rooms.json; exit 1']);

    await act('upgrade to an image that does not start', () => d.relay('upgrade', `${IMAGE}:broken`),
      async (r) => r.code !== 0 && await image() === upgraded && p.drops === 2, 'old one never stopped');
    // drops is counted per pair: measure the next rows from here
    await act('upgrade to an image that fails only once live', () => d.relay('upgrade', `${IMAGE}:broken-live`),
      async (r) => r.code !== 0 && r.out.includes('back on the old one') && await image() === upgraded, 'went back alone');

    await act('rollback', () => d.relay('rollback'), async (r) => r.code === 0 && await image() === original);
    const again = await d.relay('rollback');
    row('rollback again (no previous image)', 'yes', '0.1', again.code !== 0 && await image() === original ? 'PASS' : 'FAIL', 'refused');

    await act('maintenance on, off', async () => {
      const on = await d.relay('maintenance', 'on');
      await d.relay('maintenance', 'on');
      const refused = await ask(d, { t: 'create', v: 4 });
      refused.l.sock.destroy();
      const off = await d.relay('maintenance', 'off');
      const open = await ask(d, { t: 'create', v: 4 });
      open.l.say({ t: 'quit' });
      open.l.sock.destroy();
      return { codes: [on.code, off.code], refused: refused.code, open: open.t };
    }, (r) => r.codes.join() === '0,0' && r.refused === 'maintenance' && r.open === 'joined', 'new room refused: maintenance');

    await act('restart by hand (docker restart)', async () => docker('restart', await d.container()), () => true);

    const before = p.drops;
    await act('certificate renewal', async () => {
      makeCert(d.source);
      const r = await d.relay('renew');
      const served = await new Promise((ok) => {
        const s = tls.connect({ host: '127.0.0.1', port: d.vars.TLS_PORT, rejectUnauthorized: false }, () => { ok(s.getPeerCertificate().fingerprint256); s.destroy(); });
      });
      return { ...r, fresh: served === new X509Certificate(readFileSync(join(d.source, 'fullchain.pem'))).fingerprint256 };
    }, (r) => r.code === 0 && r.fresh && p.drops === before, 'no player dropped');

    await act('full server (MAX_ROOMS=1)', async () => {
      d.write({ MAX_ROOMS: 1 });
      await d.relay('start');
      await p.flowing(Date.now());
      const third = await ask(d, { t: 'create', v: 4 });
      third.l.sock.destroy();
      d.write();
      await d.relay('start');
      return third.code;
    }, (code) => code === 'server_busy', 'new room refused: server_busy (cut is from applying the setting twice)');

    await act('stop, backup-state, start', async () => {
      await docker('stop', await d.container());
      const b = await d.relay('backup-state');
      await d.relay('start');
      return b;
    }, (r) => r.code === 0 && r.out.includes('copied'));

    // A crash: the relay saves nothing. These two rows expect the room kept once the server is fixed to survive it.
    const crash = async (name, action, note) => {
      if (p.lost) { p.stop(); p = await pair(d); }
      const since = Date.now();
      const code = p.code;
      const recovered = await action();
      const flowing = await p.flowing(Date.now(), 15_000);
      const kept = flowing && !p.lost && p.code === code;
      const fresh = await ask(d, { t: 'create', v: 4 });
      fresh.l.sock.destroy();
      const served = fresh.t === 'joined';
      row(name, kept ? 'yes' : 'NO', kept ? p.cut(since).toFixed(1) : '-', served && recovered ? (kept ? 'PASS' : 'FAIL') : 'FAIL', note);
    };
    await crash('crash (process killed), restart policy', async () => {
      const id = await d.container();
      const since = Date.now();
      await sh('docker', ['exec', id, 'pkill', '-9', '-f', 'node index.mjs']);
      for (let i = 0; i < 100; i++) {
        await wait(200);
        if (await docker('inspect', '-f', '{{.RestartCount}} {{.State.Health.Status}}', id) === '1 healthy') {
          console.log(`  healthy again after ${((Date.now() - since) / 1000).toFixed(1)} s`);
          return true;
        }
      }
      return false;
    }, 'came back by itself');
    await crash('docker kill -s KILL, then relay.sh start', async () => {
      const id = await d.container();
      await docker('kill', '-s', 'KILL', id);
      await wait(3000);
      const state = await docker('inspect', '-f', '{{.State.Running}}', id);
      const r = await d.relay('start');
      return state === 'false' && r.code === 0;
    }, 'stays down until start (Docker counts it as stopped by hand)');

    const status = await d.relay('status');
    row('status', '-', '-', status.code === 0 ? 'PASS' : 'FAIL');
  } finally {
    p?.stop();
    await teardown(d);
  }
  console.log(`\n${'action'.padEnd(48)} ${'room kept'.padEnd(10)} ${'cut s'.padEnd(6)} ${'result'.padEnd(8)} note`);
  for (const r of rows) console.log(`${r.action.padEnd(48)} ${r.kept.padEnd(10)} ${r.cut.padEnd(6)} ${r.result.padEnd(8)} ${r.note}`);
  process.exitCode = rows.some((r) => r.result === 'FAIL') ? 1 : 0;
}

// ---- which address the relay sees -----------------------------------------------------------------------------------------------

async function address() {
  let d;
  try {
    d = await setup();
    const base = `${IMAGE}:current`;
    await docker('build', '-q', '-t', base, join(HERE, '..'));
    const echo = (hosts, port) => `const net=require('net');for(const h of ${JSON.stringify(hosts)})net.createServer((s)=>s.end(s.remoteAddress+'\\n')).listen(${port},h)`;
    const seen = (host, port, localAddress) => new Promise((ok) => {
      const s = net.connect({ host, port, ...(localAddress ? { localAddress } : {}) });
      let text = '';
      s.on('data', (x) => { text += x; });
      s.on('close', () => ok(text.trim() || '(nothing)'));
      s.on('error', (e) => ok(e.code));
    });
    const [p4, p6, ph] = [await freePort(), await freePort(), await freePort()];
    for (const [label, netName, v6] of [['bridge, IPv4-only network', `${PROJECT}-net`, false], ['bridge, IPv6 network', `${PROJECT}-net6`, true]]) {
      const made = await sh('docker', ['network', 'create', ...(v6 ? ['--ipv6'] : []), netName]);
      if (made.code) { console.log(`${label}: ${made.out}`); continue; }
      const id = await docker('run', '-d', '--name', `${PROJECT}-echo`, '--network', netName, '-p', `127.0.0.1:${p4}:7000`, '-p', `[::1]:${p6}:7000`, base, 'node', '-e', echo(['::'], 7000));
      await wait(1000);
      console.log(`${label}: gateway(s) ${await docker('network', 'inspect', '-f', '{{range .IPAM.Config}}{{.Gateway}} {{end}}', netName)}`);
      console.log(`  client 127.0.0.5 over IPv4 -> relay sees ${await seen('127.0.0.1', p4, '127.0.0.5')}`);
      console.log(`  client ::1 over IPv6       -> relay sees ${await seen('::1', p6)}`);
      await docker('rm', '-f', id);
      await docker('network', 'rm', netName);
    }
    const id = await docker('run', '-d', '--name', `${PROJECT}-echo`, '--network', 'host', base, 'node', '-e', echo(['127.0.0.1', '::1'], ph));
    await wait(1000);
    console.log('host network:');
    console.log(`  client 127.0.0.5 over IPv4 -> relay sees ${await seen('127.0.0.1', ph, '127.0.0.5')}`);
    console.log(`  client ::1 over IPv6       -> relay sees ${await seen('::1', ph)}`);
    await docker('rm', '-f', id);

    // what that does to the per-address limit, with the relay itself: three players from three addresses, a limit of two per address
    const three = async (port) => {
      const out = [];
      const socks = [];
      for (const from of ['127.0.0.2', '127.0.0.3', '127.0.0.4']) {
        const s = net.connect({ host: '127.0.0.1', port, localAddress: from });
        socks.push(s);
        s.on('error', () => {});
        out.push(await new Promise((ok) => {
          s.once('data', (x) => ok(JSON.parse(String(x).split('\n')[0]).code ?? 'ok'));
          s.write('{"t":"ping"}\n');
          setTimeout(() => ok('silent'), 3000).unref();
        }));
      }
      socks.forEach((s) => s.destroy());
      return out.join(', ');
    };
    for (const mode of ['bridge', 'host']) {
      const port = await freePort();
      const net_ = mode === 'bridge' ? ['-p', `127.0.0.1:${port}:7777`, '-e', 'HOST=0.0.0.0', '-e', 'PORT=7777']
        : ['--network', 'host', '-e', 'HOST=127.0.0.1', '-e', `PORT=${port}`];
      const relay = await docker('run', '-d', '--name', `${PROJECT}-limit`, ...net_, '-e', 'VOICE=off', '-e', 'MAX_CONNS_PER_IP=2', '-e', 'EXEMPT_LOOPBACK=0', base);
      await wait(1500);
      console.log(`relay, ${mode} network, MAX_CONNS_PER_IP=2, three addresses: ${await three(port)}`);
      await docker('rm', '-f', relay);
    }

    // the relay cannot listen on IPv6: its voice forwarder is IPv4 only
    const r = await sh('docker', ['run', '--rm', '--name', `${PROJECT}-v6`, '--network', 'none', '-e', 'HOST=::', base]);
    console.log(`relay with HOST=:: -> exit ${r.code}: ${r.out.split('\n').find((l) => /Error|E[A-Z]{4,}/.test(l)) ?? r.out.slice(0, 200)}`);
  } finally {
    await teardown(d);
  }
}

// ---- capacity -------------------------------------------------------------------------------------------------------------------

// The traffic of a real session per player and direction, as in server/load.mjs: type, messages a second, bytes.
const PROFILE = [['vl', 2.121, 66], ['pk', 1.932, 30], ['pos', 0.358, 65], ['nm', 0.33, 41], ['ns', 0.264, 43], ['hi', 0.041, 159],
  ['state', 0.007, 1659], ['ps', 0.007, 1327], ['pm', 0.007, 1236], ['ru', 0.004, 2215]];
const RATE = PROFILE.reduce((n, x) => n + x[1], 0);
const BURST = 4.4; // times the average, 10 s of every 60
const BASE = (60 - BURST * 10) / 50;
const now = () => Number(process.hrtime.bigint() / 1000n);

/** A process holding the players of some rooms. */
function client() {
  const hist = new Uint32Array(100_001); // 0.1 ms bins
  const count = { sent: 0, got: 0, errors: 0, closed: 0, said: 0, heard: 0 };
  const voiceHist = new Uint32Array(100_001);
  const talkers = [];
  const players = [];
  let running = false;
  let ca;
  const seat = (port, message) => new Promise((ok, no) => {
    const l = line(port, ca, (m) => {
      if (m.t === 'joined') ok({ ...l, joined: m, hears: (f) => { l.voice = f; } });
      else if (m.t === 'voice') l.voice?.(m);
      else if (m.t === 'error') { count.errors++; no(new Error(m.code)); } else if (m.at) { count.got++; hist[Math.min(100_000, Math.max(0, Math.round((now() - m.at) / 100)))]++; }
    }, () => { if (running) count.closed++; no(new Error('closed')); });
    l.sock.setNoDelay(true);
    l.say(message);
  });
  const room = async (port) => {
    const host = await seat(port, { t: 'create', v: 4 });
    const guest = await seat(port, { t: 'join', room: host.joined.room, v: 4 });
    for (const x of [host, guest]) players.push({ ...x, credit: 0, phase: Math.random() * 60 });
    return [host, guest];
  };
  /** A voice seat for a player: asks for its token and binds it to a UDP port of ours. */
  const mouth = (x) => new Promise((ok, no) => {
    setTimeout(() => no(new Error('no voice')), 8000);
    x.hears((m) => {
      if (!m.token) return;
      const u = dgram.createSocket('udp4');
      const token = Buffer.from(m.token, 'hex');
      const hello = (number) => u.send(Buffer.concat([Buffer.from([1, 2]), token, Buffer.alloc(2), number]), 7777, process.env.LOAD_HOST);
      u.on('message', (b) => {
        if (b[1] === 0x82 && b.length > 5) return hello(b.subarray(5)); // the number it asks back
        if (b[1] === 0x82) ok({ u, token, seq: 0 });
        if (b[1] === 0x81 && b.length >= 13) { count.heard++; voiceHist[Math.min(100_000, Math.max(0, Math.round((now() - Number(b.readBigUInt64BE(5))) / 100)))]++; }
      });
      u.bind(0, x.sock.localAddress, () => hello(Buffer.alloc(0)));
    });
    x.say({ t: 'voice' });
  });
  const start = () => {
    running = true;
    const t0 = now();
    let last = t0;
    let nextVoice = t0;
    const tick = () => {
      if (!running) return;
      const t = now();
      const dt = (t - last) / 1e6;
      last = t;
      for (const x of players) {
        x.credit += dt * RATE * (((t - t0) / 1e6 + x.phase) % 60 < 10 ? BURST : BASE);
        for (; x.credit >= 1; x.credit--) {
          let pick = Math.random() * RATE;
          const [type, , size] = PROFILE.find((q) => (pick -= q[1]) <= 0) ?? PROFILE[0];
          const head = `{"t":"${type}","at":${now()},"d":"`;
          x.sock.write(`${head}${'0'.repeat(Math.max(0, size - head.length - 3))}"}\n`);
          count.sent++;
        }
      }
      for (; nextVoice <= t; nextVoice += 20_000) {
        for (const pair of talkers) {
          const m = pair[Math.floor(t / 4e6) % 2]; // they take turns of 4 s
          const b = Buffer.alloc(116); // 80 bytes of sound, the header and the cipher's tag
          b[0] = 1;
          b[1] = 1;
          m.token.copy(b, 2);
          b.writeUInt16BE(m.seq++ & 0xffff, 18);
          b.writeBigUInt64BE(BigInt(now()), 20);
          m.u.send(b, 7777, process.env.LOAD_HOST);
          count.said++;
        }
      }
      setTimeout(tick, 10);
    };
    tick();
  };
  process.on('message', async (m) => {
    if (m.fill) {
      ca = readFileSync(m.ca);
      try {
        for (let i = 0; i < m.fill; i += 20) await Promise.all(Array.from({ length: Math.min(20, m.fill - i) }, () => room(m.port)));
        for (let i = 0; i < (m.voice ?? 0); i++) talkers.push(await Promise.all([players[2 * i], players[2 * i + 1]].map(mouth)));
        process.send({ filled: true });
      } catch (e) { process.send({ filled: false, why: e.message }); }
    } else if (m === 'start') start();
    else if (m === 'stop') {
      running = false;
      const cpu = process.cpuUsage();
      setTimeout(() => process.send({ count, cpu, hist: [...hist.entries()].filter(([, n]) => n), voiceHist: [...voiceHist.entries()].filter(([, n]) => n) }), 3000);
    } else if (m === 'end') process.exit(0);
  });
}

async function capacity(sizes) {
  const SECONDS = Number(process.env.SECONDS ?? 60);
  const CLIENTS = Number(process.env.CLIENTS ?? 6);
  const answer = (child) => new Promise((ok) => { child.once('message', ok); });
  let d;
  try {
    // limits per address off: the whole load comes from one address
    d = await setup({ MAX_ROOMS: 1_000_000, MAX_CONNS: 1_000_000, MAX_CONNS_PER_IP: 1_000_000, MAX_ROOMS_PER_IP: 1_000_000 });
    if ((await d.relay('start')).code) return;
    console.log(`${SECONDS} s a point, ${CLIENTS} load processes, load of the machine before: ${loadavg()[0].toFixed(1)}`);
    for (let i = 0; i < sizes.length; i++) {
      const rooms = sizes[i];
      await d.compose('down', '-v', '--timeout', '3'); // a clean container: its peak memory belongs to this point
      if ((await d.relay('start')).code) break;
      const id = await docker('inspect', '-f', '{{.Id}}', await d.container());
      const cg = (f) => readFileSync(`/sys/fs/cgroup/system.slice/docker-${id}.scope/${f}`, 'utf8');
      const usage = () => Number(/usage_usec (\d+)/.exec(cg('cpu.stat'))[1]);
      const n = Math.min(CLIENTS, rooms);
      const children = Array.from({ length: n }, () => fork(SELF, ['--client']));
      const all = () => Promise.all(children.map(answer));
      let why = '';
      try {
        let replies = all();
        const filling = now();
        children.forEach((c, k) => c.send({ fill: Math.floor(rooms / n) + (k < rooms % n ? 1 : 0), port: d.vars.TLS_PORT, ca: join(d.certs, 'fullchain.pem') }));
        const filled = await replies;
        const bad = filled.find((f) => !f.filled);
        if (bad) { console.log(`${rooms} rooms: could not fill (${bad.why})`); break; }
        const fillS = (now() - filling) / 1e6;
        const cpu0 = usage();
        const t0 = now();
        children.forEach((c) => c.send('start'));
        await wait(SECONDS * 1000);
        const secs = (now() - t0) / 1e6;
        const cpu = (usage() - cpu0) / 1e4 / secs;
        const memory = Math.round(Number(cg('memory.peak')) / 1048576);
        replies = all();
        children.forEach((c) => c.send('stop'));
        const out = await replies;
        const sum = (k) => out.reduce((a, o) => a + o.count[k], 0);
        const h = new Float64Array(100_001);
        for (const o of out) for (const [k, v] of o.hist) h[k] += v;
        const q = (part) => { let s = 0; for (let k = 0; k < h.length; k++) if ((s += h[k]) >= sum('got') * part) return k / 10; return NaN; };
        const lost = sum('sent') - sum('got');
        const clientCpu = Math.max(...out.map((o) => (o.cpu.user + o.cpu.system) / 1e4 / secs));
        const oom = Number(/oom_kill (\d+)/.exec(cg('memory.events'))[1]);
        console.log(`${rooms} rooms: msg/s ${Math.round(sum('sent') / secs)}  delay ms p50 ${q(0.5)} p95 ${q(0.95)} p99 ${q(0.99)}  relay cpu ${cpu.toFixed(1)} % of its core  ` +
          `memory peak ${memory} MB  filled in ${fillS.toFixed(1)} s  lost ${lost}  errors ${sum('errors')}  closed ${sum('closed')}  oom ${oom}  busiest load process ${clientCpu.toFixed(0)} %  machine load ${loadavg()[0].toFixed(1)}`);
        if (lost > 0 || sum('errors') || sum('closed') || oom) why = 'messages lost or connections refused';
        else if (q(0.99) > 250) why = 'p99 past 250 ms';
      } finally {
        children.forEach((c) => c.kill());
      }
      if (why) { console.log(`broke at ${rooms} rooms: ${why}`); break; }
      if (process.env.BREAK && i === sizes.length - 1 && rooms < 64_000) sizes.push(rooms * 2);
    }
  } finally {
    await teardown(d);
  }
}

/** The load of `capacity` on a relay of another machine: what the players notice. Its CPU and memory are read there. */
async function load(target, authority, sizes) {
  const SECONDS = Number(process.env.SECONDS ?? 60);
  const voices = Number(process.env.VOICE ?? 0);
  const [host, port] = target.split(':');
  if (!/^(10|127|192\.168|172\.(1[6-9]|2\d|3[01]))\./.test(host)) throw new Error('only an address of the home network');
  process.env.LOAD_HOST = host;
  for (const rooms of sizes) {
    const n = Math.min(Number(process.env.CLIENTS ?? 6), rooms);
    const children = Array.from({ length: n }, () => fork(SELF, ['--client']));
    const all = () => Promise.all(children.map((c) => new Promise((ok) => { c.once('message', ok); })));
    try {
      let replies = all();
      children.forEach((c, k) => c.send({ fill: Math.floor(rooms / n) + (k < rooms % n ? 1 : 0), port: Number(port), ca: authority, voice: Math.floor(voices / n) + (k < voices % n ? 1 : 0) }));
      const filling = Date.now();
      const bad = (await replies).find((f) => !f.filled);
      if (bad) { console.log(`${rooms} rooms: could not fill (${bad.why})`); return; }
      console.log(`${rooms} rooms open in ${((Date.now() - filling) / 1000).toFixed(1)} s`);
      children.forEach((c) => c.send('start'));
      await wait(SECONDS * 1000);
      replies = all();
      children.forEach((c) => c.send('stop'));
      const out = await replies;
      const sum = (k) => out.reduce((a, o) => a + o.count[k], 0);
      const h = new Float64Array(100_001);
      for (const o of out) for (const [k, v] of o.hist) h[k] += v;
      const q = (part) => { let s = 0; for (let k = 0; k < h.length; k++) if ((s += h[k]) >= sum('got') * part) return k / 10; return NaN; };
      if (voices) {
        const v = new Float64Array(100_001);
        for (const o of out) for (const [k, x] of o.voiceHist) v[k] += x;
        const vq = (part) => { let s = 0; for (let k = 0; k < v.length; k++) if ((s += v[k]) >= sum('heard') * part) return k / 10; return NaN; };
        console.log(`  voice in ${voices} rooms: packets sent ${sum('said')} heard ${sum('heard')}  delay ms p50 ${vq(0.5)} p95 ${vq(0.95)} p99 ${vq(0.99)}`);
      }
      const busiest = Math.max(...out.map((o) => (o.cpu.user + o.cpu.system) / 1e4 / SECONDS));
      console.log(`${rooms} rooms: msg/s ${Math.round(sum('sent') / SECONDS)}  delay ms p50 ${q(0.5)} p95 ${q(0.95)} p99 ${q(0.99)}  lost ${sum('sent') - sum('got')}  errors ${sum('errors')}  ` +
        `closed ${sum('closed')}  busiest load process ${busiest.toFixed(0)} %  load of this machine ${loadavg()[0].toFixed(1)}`);
    } finally {
      children.forEach((c) => c.kill());
    }
    await wait(5000); // the relay lets go of those players
  }
}

const [mode, ...rest] = process.argv.slice(2);
if (mode === '--client') client();
else if (mode === 'address') await address();
else if (mode === 'capacity') await capacity(rest.length ? rest.map(Number) : [500, 1000, 2000]);
else if (mode === 'load') await load(rest[0], rest[1], rest.slice(2).map(Number));
else await rehearsal();
