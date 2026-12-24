// SPDX-License-Identifier: GPL-3.0-or-later

// Faults found by an adversarial reading of `remove` and `look` (docs/protocol.md). Both relays.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { RELAY, startRelay } from './relay-under-test.mjs';

const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

function client(socks, port) {
  const sock = net.connect(port, '127.0.0.1');
  socks.push(sock);
  const got = [];
  let rest = '';
  sock.setEncoding('utf8');
  sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
  sock.on('error', () => {});
  const say = (m) => sock.write(`${JSON.stringify(m)}\n`);
  const next = async (type) => {
    for (let i = 0; i < 300; i++) {
      while (got.length) { const m = got.shift(); if (!type || m.t === type) return m; }
      await wait(10);
    }
    return undefined;
  };
  return { sock, say, next, got, ask: (m, type) => { say(m); return next(type); } };
}

async function relay(t, opts) {
  const r = await startRelay(opts);
  const socks = [];
  t.after(() => { for (const x of socks) x.destroy(); return r.stop(); });
  return { ...r, dial: () => client(socks, r.port) };
}

// a room of `n` whose guests are connected and whose host has just dropped
async function hostGone(r, n) {
  const a = r.dial();
  const h = await a.ask({ t: 'create', v: 4, ...(n === 3 ? { n } : {}) }, 'joined');
  const guests = [];
  for (let i = 1; i < n; i++) {
    const c = r.dial();
    guests.push({ ...c, j: await c.ask({ t: 'join', room: h.room, v: 4 }, 'joined') });
  }
  a.sock.destroy();
  await wait(150);
  return { h, guests, code: h.room };
}

for (const n of [2, 3]) {
  test(`remove: whoever takes the dropped host's seat with the room code alone cannot remove (room of ${n})`, async (t) => {
    const r = await relay(t, { remote: true }); // on the portal's relay this device's own game is always the host's
    const p = await hostGone(r, n);
    const x = r.dial();
    const j = await x.ask({ t: 'join', room: p.code, seat: 0, v: 4 }, 'joined');
    assert.equal(j.host, true); // the seat is the code's to give, as before
    assert.equal(j.vk, undefined, 'the host seat secret is not handed to who did not have it');
    assert.equal((await x.ask({ t: 'remove', seat: 1 }, 'error'))?.code, 'not_host');
    if (n === 3) { // leaving does not make the room forget the secret, so a second try is no better
      x.say({ t: 'leave' });
      await wait(100);
      const again = await x.ask({ t: 'join', room: p.code, seat: 0, v: 4 }, 'joined');
      assert.equal(again.vk, undefined);
      assert.equal((await x.ask({ t: 'remove', seat: 1 }, 'error'))?.code, 'not_host');
    }
    // the host comes back with its secret and is the host again
    const back = r.dial();
    const bj = await back.ask({ t: 'join', room: p.code, seat: 0, v: 4, k: p.h.vk }, 'joined');
    assert.equal(bj.vk, p.h.vk);
    assert.equal((await back.ask({ t: 'remove', seat: 1 }, 'removed'))?.seat, 1);
  });
}

test('remove: a guest promoted to host can remove who joins after', async (t) => {
  const r = await relay(t);
  const a = r.dial();
  const h = await a.ask({ t: 'create', v: 4 }, 'joined');
  const b = r.dial();
  await b.ask({ t: 'join', room: h.room, v: 4 }, 'joined');
  a.say({ t: 'leave' });
  await b.next('promoted');
  const c = r.dial();
  await c.ask({ t: 'join', room: h.room, v: 4 }, 'joined');
  assert.equal((await b.ask({ t: 'remove', seat: 1 }, 'removed'))?.seat, 1);
});

test('view after a removal: the new code lets a newcomer watch, and `viewing` names the room, on both relays', async (t) => {
  const r = await relay(t);
  const a = r.dial();
  const h = await a.ask({ t: 'create', v: 4 }, 'joined');
  const done = await a.ask({ t: 'remove', seat: 1 }, 'removed');
  assert.deepEqual(await r.dial().ask({ t: 'view', room: done.invite, seat: 0 }), { t: 'viewing', room: h.room, seat: 0, pub: false });
  assert.equal((await r.dial().ask({ t: 'view', room: h.room, seat: 0 })).code, 'no_such_room');
});

test('look: naming a silent seat is answered as the join would be', async (t) => {
  const r = await relay(t, { seatSilentMs: 1500 });
  const a = r.dial();
  const h = await a.ask({ t: 'create', v: 4 }, 'joined');
  const b = r.dial();
  await b.ask({ t: 'join', room: h.room, v: 4 }, 'joined');
  await wait(1800); // wide margins: a loaded machine
  b.say({ t: 'ping' }); // the host stays silent longer than the guest does
  await wait(100);
  assert.equal((await r.dial().ask({ t: 'look', room: h.room, seat: 1 })).code, 'room_full'); // the guest was just heard
  assert.deepEqual(await r.dial().ask({ t: 'look', room: h.room, seat: 0 }), { t: 'looked', peer: true });
  await wait(100);
  b.sock.destroy();
  await wait(100);
  assert.deepEqual(await r.dial().ask({ t: 'look', room: h.room, seat: 0 }), { t: 'looked', peer: false });
});

test('look and join: a seat secret that is not text is ignored', async (t) => {
  const r = await relay(t);
  const a = r.dial();
  const h = await a.ask({ t: 'create', v: 4 }, 'joined');
  for (const k of [null, 5, [], {}]) {
    assert.equal((await r.dial().ask({ t: 'look', room: h.room, k })).t, 'looked', JSON.stringify(k));
  }
  assert.equal((await r.dial().ask({ t: 'join', room: h.room, v: 4, k: null })).t, 'joined');
});

// the name the host's page shows (relay.gd looker), which no message carries: asked inside Godot
test('look: a name that is not text is no name', { skip: RELAY !== 'godot' && 'the portal relay only' }, (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'look-name-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const script = join(dir, 'names.gd');
  writeFileSync(script, `extends SceneTree
func _initialize() -> void:
	var relay = load("res://relay.gd").new()
	relay.listen(0, "127.0.0.1")
	var code: String = relay.reserve_room()
	for name in [null, 5, [1], {"a": 1}, "Ann"]:
		var s := StreamPeerTCP.new()
		s.connect_to_host("127.0.0.1", relay.port())
		while s.get_status() == StreamPeerTCP.STATUS_CONNECTING:
			s.poll()
		s.put_data((JSON.stringify({"t": "look", "room": code, "name": name}) + "\\n").to_utf8_buffer())
		var until := Time.get_ticks_msec() + 2000
		while Time.get_ticks_msec() < until:
			relay.poll()
			s.poll()
			if s.get_status() != StreamPeerTCP.STATUS_CONNECTED or s.get_available_bytes() > 0:
				break
		print("NAME[%s]" % relay.looker(code).get("name", "?"))
	relay.stop()
	quit()
`);
  const project = join(dirname(fileURLToPath(import.meta.url)), '..', 'portal', 'project');
  const out = spawnSync(process.env.GODOT, ['--headless', '--path', project, '--script', script], { encoding: 'utf8', timeout: 60_000 }).stdout;
  assert.deepEqual(out.match(/NAME\[.*\]/g), ['NAME[]', 'NAME[]', 'NAME[]', 'NAME[]', 'NAME[Ann]']);
});
