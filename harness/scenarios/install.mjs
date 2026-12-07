// SPDX-License-Identifier: GPL-3.0-or-later

// On the active ROM ($COOP_ROM) the loader accepts the ROM and installs its own stub, every hook its expected.lua lists
// (entry sites and bl sites through the veneer area; their names are the stub header's, lua/data/<dir>/stub.lua) and the battle
// literals, each read back from the bus. One emulator, no room. The counts come from the record's data (the scenario
// expected Emerald's 53 hooks and Emerald's save layout, and was red on every other record). For another ROM use its own states:
// COOP_ROM=<rom> COOP_LOCAL=.local-<id> COOP_HOST=.local/bin/coophost node harness/run.mjs install
import { Emu, LUA_MAIN } from '../lib/emu.mjs';
import { REC, K, PLACE, inHome } from '../lib/addr.mjs';
import { A, pos, posStr, playerName, PLAYER_PARTY_COUNT } from '../lib/game.mjs';

export const title = 'install: the loader takes this ROM; stub, every hook of its header and the literals read back from the bus';
// runs on a record that is not playable yet too, under the bench-only unlock (harness/run.mjs)
export const unlocked = true;

// Lua run in the client's interpreter: the data modules there are the ones romselect routed for this ROM
const PROOF = `
local loader, expected, stub = require("lib.loader"), require("data.expected"), require("data.stub")
local mailbox, rs = require("lib.mailbox"), require("lib.romselect")
local mem = coop.client.env.mem
local rec = rs.find(coop.client.env)
local img = loader.stub_image()
local out = { rec = rec and rec.id or "none", code = expected.gameCode, stubgame = img:sub(13, 16),
  stub = mem.readRange(stub.base, #img) == img and "ok" or "differs", cb1 = mem.read32(require("data.symbols").addr.gMain) == loader.entry() and "ok" or "not ours" }
local hooks = {}
for i, name in ipairs(stub.hooks or mailbox.STUB_HOOKS) do hooks[name] = string.unpack("<I4", img, 16 + (i - 1) * 4 + 1) end
-- the veneers: 8 bytes each, or 6-byte compact ones where the area is short; their bytes are the loader's plan's
local nbl_all, veneer = 0, {}
for _, h in ipairs(expected.hooks) do if h[2] == "bl" then nbl_all = nbl_all + 1 end end
local lay = loader.veneer_layout(nbl_all, loader.helper_bytes())
for _, p in ipairs(loader.hook_plan(hooks)) do veneer[p.addr] = p.bytes end
local ok_entry, ok_bl, nbl, n_entry, bad, missing = 0, 0, 0, 0, {}, {}
for _, h in ipairs(expected.hooks) do
  local name, kind, site = h[1], h[2], h[3]
  if hooks[name] == nil then missing[#missing + 1] = name end
  if kind ~= "bl" then n_entry = n_entry + 1 end
  if kind == "bl" then
    local v = expected.veneer.base + nbl * lay.step
    nbl = nbl + 1
    local vb = lay.compact and veneer[v] or string.pack("<I2I2I4", 0x4B00, 0x4718, hooks[name])
    if mem.readRange(site, 4) == loader.bl_bytes(site, v) and vb and mem.readRange(v, #vb) == vb then
      ok_bl = ok_bl + 1 else bad[#bad + 1] = name end
  elseif kind == "word" and mem.read32(site) == hooks[name] then ok_entry = ok_entry + 1 -- a literal-pool word (CFRU)
  elseif mem.readRange(site, 8) == string.pack("<I2I2I4", 0x4B00, 0x4718, hooks[name]) then ok_entry = ok_entry + 1
  elseif kind == "entry3" and mem.readRange(site, 12) == loader.entry3_bytes(hooks[name]) then ok_entry = ok_entry + 1
  else bad[#bad + 1] = name end
end
out.hooks = string.format("%d/%d (entry or word %d, bl %d)", ok_entry + ok_bl, #expected.hooks, ok_entry, ok_bl)
out.want = string.format("%d/%d (entry or word %d, bl %d)", #expected.hooks, #expected.hooks, n_entry, #expected.hooks - n_entry)
out.header = #(stub.hooks or mailbox.STUB_HOOKS)
out.missing = table.concat(missing, ",")
out.bad = table.concat(bad, ",")
-- the literals: the pair battle's own switch (Pair:patch_literals), on then off, each value read back from the bus
local hex = function(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
local syms = require("data.symbols")
local orig, on, off = 0, 0, 0
for _, l in ipairs(expected.literals) do if hex(mem.readRange(l[2], 4)) == l[3] then orig = orig + 1 end end
local pair = coop.client.pair
local done_on = pair:patch_literals(true)
for i, l in ipairs(expected.literals) do
  if mem.read32(l[2]) == syms.literals[i][5] then on = on + 1 end
end
local done_off = pair:patch_literals(false)
for _, l in ipairs(expected.literals) do if hex(mem.readRange(l[2], 4)) == l[3] then off = off + 1 end end
out.literals = string.format("original %d, patched %d, restored %d of %d (%s/%s)", orig, on, off, #expected.literals, tostring(done_on), tostring(done_off))
out.nlit = #expected.literals
local keys = {}
for k in pairs(out) do keys[#keys + 1] = k end
table.sort(keys)
local s = {}
for _, k in ipairs(keys) do s[#s + 1] = k .. "=" .. tostring(out[k]) end
return table.concat(s, "; ")`;

export default async function (t, states) {
  const e = await Emu.start({ name: 'install', scripts: [LUA_MAIN] });
  try {
    await e.load(states.littleroot);
    await e.frames(60);
    const inst = await e.lua('local ok, err = coop.install(); return tostring(ok) .. " " .. tostring(err)');
    await e.frames(30);
    const status = await e.lua('return coop.status()');
    const r = await e.lua(PROOF);
    const f = Object.fromEntries(r.split('; ').map((kv) => kv.split(/=(.*)/s).slice(0, 2)));
    t.note(`${REC.gameCode}: install -> ${inst}; ${r}`);
    t.check(`the loader selects the ${REC.gameCode} record and its data`, f.rec === REC.id && f.code === REC.gameCode, r);
    t.check('the patch is active', /patch active/.test(status) && f.cb1 === 'ok', status);
    t.check(`the stub is the one built for ${REC.gameCode}, byte for byte in the ROM copy`, f.stubgame === REC.gameCode && f.stub === 'ok', r);
    t.check(`every hook of the record is written (${f.want}), each named in the stub header (${f.header} names)`, f.hooks === f.want && !f.missing, `${f.hooks} ${f.bad} missing [${f.missing}]`);
    // the save-block layout on this ROM's own new game, through the record's own offsets
    // (lua/data/<dir>/symbols.lua): pointers, location, name, money (SB1_MONEY XOR SB2_KEY), party count; the set flags
    // (SB1_FLAGS) and non-zero vars (SB1_VARS) are printed so two ROMs' runs of the same story point can be compared
    const sb1 = await e.r32(A.gSaveBlock1Ptr), sb2 = await e.r32(A.gSaveBlock2Ptr), ew = (p) => p >= 0x02000000 && p < 0x02040000;
    const money = ((await e.r32(sb1 + K.SB1_MONEY)) ^ (await e.r32(sb2 + K.SB2_KEY))) >>> 0, party = await e.r8(PLAYER_PARTY_COUNT), p = await pos(e);
    const fl = await e.rr(sb1 + K.SB1_FLAGS, 300), vars = await e.rr(sb1 + K.SB1_VARS, 512), set = [], nz = [];
    for (let i = 0; i < 2400; i++) if ((fl[i >> 3] >> (i & 7)) & 1) set.push(i.toString(16));
    for (let i = 0; i < 256; i++) if (vars.readUInt16LE(i * 2)) nz.push(`${(0x4000 + i).toString(16)}=${vars.readUInt16LE(i * 2)}`);
    const lay = `SB1 0x${sb1.toString(16)} SB2 0x${sb2.toString(16)} at ${posStr(p)} name "${await playerName(e)}" money ${money} party ${party}`;
    t.note(`layout: ${lay}; flags set [${set.join(' ')}]; vars [${nz.join(' ')}]`);
    // the boot state's own new game: the home town (PLACE.home), its money and party (PLACE.newGame; 3000 and none where absent)
    const home = `${PLACE.home.group}:${PLACE.home.map}`, ng = { money: 3000, party: 0, ...PLACE.newGame };
    t.check(`the save blocks read through this record's offsets: pointers in EWRAM, home town ${home}, money ${ng.money}, party ${ng.party}`,
      ew(sb1) && ew(sb2) && inHome(p) && money === ng.money && party === ng.party, lay);
    t.check(`the ${f.nlit} literals: original, patched and restored, read back from the bus`, f.literals === `original ${f.nlit}, patched ${f.nlit}, restored ${f.nlit} of ${f.nlit} (true/true)`, f.literals);
  } finally { await e.close(); }
}
