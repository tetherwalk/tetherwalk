// SPDX-License-Identifier: GPL-3.0-or-later

// Contract real server <-> Lua client: the client's framing and JSON (lua/lib/framing.lua) are tested against
// what the server really sends and accepts. Skipped if there is no Lua 5.4 on the machine.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { startRelay } from './relay-under-test.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const candidates = [process.env.LUA, process.env.LOCALAPPDATA && join(process.env.LOCALAPPDATA, 'Programs/Lua/bin/lua.exe'), 'lua5.4', 'lua'].filter(Boolean);
const lua = candidates.find((c) => spawnSync(c, ['-v'], { windowsHide: true }).status === 0);
const luaDir = join(root, 'lua').split('\\').join('/');

function runLua(code, input = '') {
  const r = spawnSync(lua, ['-e', `package.path=${JSON.stringify(luaDir)}.."/?.lua;"..package.path ${code}`],
    { input, encoding: 'utf8', windowsHide: true });
  assert.equal(r.status, 0, r.stderr);
  return r.stdout.split('\r').join(''); // Lua on Windows writes \r\n
}

test('the Lua client understands what the server sends and the server understands what Lua sends', { skip: !lua && 'no Lua 5.4' }, async () => {
  const relay = await startRelay(); // the Node relay, or the portal's GDScript relay with COOP_RELAY=godot
  const port = relay.port;
  const socks = [];
  const open = () => new Promise((res) => {
    const s = net.connect(port, '127.0.0.1', () => res(s));
    s.setEncoding('utf8'); s.raw = ''; s.on('data', (d) => { s.raw += d; }); s.on('error', () => {});
    socks.push(s);
  });
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  try {
    // What Lua writes to the socket (encode) is consumed by the server.
    const wire = runLua(`
      local f = require("lib.framing")
      io.write(f.encode({ t = "create" }))
      io.write(f.encode({ t = "pos", g = 0, m = 9, x = -3, y = 10, d = 2, e = 3, s = 1 }))`).split('\n');
    const host = await open();
    host.write(wire[0] + '\n');
    await wait(50);
    const code = JSON.parse(host.raw.split('\n')[0]).room;
    const guest = await open();
    guest.write(JSON.stringify({ t: 'join', room: code }) + '\n');
    await wait(50);
    host.write(wire[1] + '\n');
    await wait(50);

    // What the server writes is decoded by Lua's Framer, split into 7-byte chunks.
    const decode = (raw) => runLua(`
      local f = require("lib.framing")
      local fr = f.new()
      local data = io.read("a")
      for i = 1, #data, 7 do
        for _, m in ipairs(fr:push(data:sub(i, i + 6))) do
          io.write(m.t, ":", tostring(m.room), ":", tostring(m.host), ":", tostring(m.peer), ":", tostring(m.x), ":", tostring(m.s), "\\n")
        end
      end`, raw).trim().split('\n');
    assert.deepEqual(decode(host.raw), [`joined:${code}:true:false:nil:nil`, 'peer_joined:nil:nil:nil:nil:nil']);
    assert.deepEqual(decode(guest.raw), [`joined:${code}:false:true:nil:nil`, 'pos:nil:nil:nil:-3:1']);
  } finally {
    for (const s of socks) s.destroy();
    await relay.stop();
  }
});
