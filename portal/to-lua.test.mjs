// SPDX-License-Identifier: GPL-3.0-or-later

// Portal.to_lua / Portal.lua_string: a text goes to the game's Lua as a
// string literal that arrives byte for byte and cannot break out of itself. portal/project/tests/check_tolua.gd (headless Godot, no ROM)
// prints the literal for each text of a corpus; here real Lua reads each one back, compares the bytes, and runs it inside a call
// with every dangerous global rigged to fail. Skips without Godot or Lua.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const have = (cmd) => spawnSync(cmd, ['-v'], { encoding: 'utf8' }).error === undefined;
const LUA = ['lua', 'lua5.4'].find(have);
const scratch = scratchEnv('tolua');
test.after(() => scratch.cleanup());
const skip = !existsSync(GODOT) ? 'no Godot' : !LUA ? 'no Lua' : false;

let godot = null;
const run = () => {
  if (godot) return godot;
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_tolua.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2500));
  const lines = text.split('\n').map((l) => l.replace(/\r$/, ''));
  godot = {
    r, text,
    checks: lines.filter((l) => l.startsWith('TL ')),
    corpus: lines.filter((l) => l.startsWith('TLC ')).map((l) => { const i = l.indexOf(' ', 4); return [l.slice(4, i), l.slice(i + 1)]; }),
    dict: (lines.find((l) => l.startsWith('TLD ')) || '').slice(4),
  };
  return godot;
};

// Runs one Lua chunk with the dangerous globals rigged: any call, or a leftover side effect, is a failure.
const lua = (dir, name, chunk) => {
  const file = join(dir, name);
  writeFileSync(file, chunk);
  return spawnSync(LUA, [file], { encoding: 'utf8', timeout: 20000, windowsHide: true });
};
const RIG = `
local real_exit = os.exit
local function boom(n) return function() io.stdout:write("BREAKOUT:" .. n .. "\\n"); real_exit(3) end end
for _, n in ipairs({ "exit", "execute", "remove", "rename", "tmpname", "getenv" }) do os[n] = boom("os." .. n) end
io.popen = boom("io.popen"); io.open = boom("io.open"); dofile = boom("dofile"); loadfile = boom("loadfile"); require = boom("require")
`;
const hex = (s) => Buffer.from(s, 'utf8').toString('hex');

test('to_lua: Godot side checks (check_tolua.gd)', { skip, timeout: 120000 }, () => {
  const g = run();
  assert.ok(g.checks.length > 60, `too few checks ran (${g.checks.length}):\n${g.text.slice(-1500)}`);
  assert.deepEqual(g.checks.filter((l) => /=FAIL/.test(l)), [], g.text.slice(-2000));
  assert.equal(g.r.status, 0, g.text.slice(-1500));
});

test('to_lua: every text of the corpus comes back byte for byte and cannot break out', { skip, timeout: 120000 }, () => {
  const g = run();
  assert.ok(g.corpus.length > 30, `corpus too small (${g.corpus.length})`);
  const dir = mkdtempSync(join(ROOT, 'portal', '.tolua-'));
  try {
    const body = g.corpus.map(([h, lit], i) => `check(${i + 1}, "${h}")`).join('\n');
    const r = lua(dir, 'corpus.lua', `${RIG}
local function tohex(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
local function unhex(h) return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end)) end
local calls = 0
coop = { box = function(text) calls = calls + 1; coop.last = text end } -- the only thing the portal calls with a text
local bad = 0
function check(i, want)
  -- the literal, as the portal sends it: inside a call, on one line, in a chunk of its own
  local src = LITERALS[i]
  assert(not src:find("[\\r\\n]"), "literal " .. i .. " has a line break")
  coop.last = nil
  local f = assert(load("coop.box(" .. src .. ")", "=portal"))
  f()
  if tohex(coop.last) ~= want then bad = bad + 1; print("MISMATCH " .. i .. " " .. want .. " ~= " .. tohex(coop.last)) end
  -- and as a table value, the other place text goes
  local t = assert(load("return { text = " .. src .. ", n = 1 }", "=portal"))()
  if tohex(t.text) ~= want or t.n ~= 1 then bad = bad + 1; print("MISMATCH (table) " .. i) end
end
LITERALS = {}
${g.corpus.map(([, lit], i) => `LITERALS[${i + 1}] = unhex("${hex(lit)}")`).join('\n')}
${body}
print("round trip " .. #LITERALS .. " bad " .. bad .. " calls " .. calls)
real_exit(bad == 0 and 0 or 1)
`);
    assert.equal(r.status, 0, `${r.stdout}\n${r.stderr}`);
    assert.ok(r.stdout.includes(`round trip ${g.corpus.length} bad 0 calls ${g.corpus.length}`), r.stdout);
    assert.ok(!r.stdout.includes('BREAKOUT'), r.stdout);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('to_lua: a table with text inside reads back whole', { skip, timeout: 120000 }, () => {
  const g = run();
  const dir = mkdtempSync(join(ROOT, 'portal', '.tolua-'));
  try {
    const r = lua(dir, 'dict.lua', `${RIG}
local t = load("return ${g.dict.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}", "=portal")()
assert(t.text == 'a b, "c"\\n', "text")
assert(t.n == 3 and t.f == 1.5 and t.t == true and t.no == false, "scalars")
assert(t.list[1] == 1 and t.list[2] == "x y" and t.list[3][1] == true, "list")
assert(t["bad key"] == nil and t["x\\"; os.exit() --"] == nil, "bad keys dropped")
print("ok")
`);
    assert.equal(r.status, 0, `${r.stdout}\n${r.stderr}`);
    assert.ok(hex('ok') && r.stdout.includes('ok'));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
