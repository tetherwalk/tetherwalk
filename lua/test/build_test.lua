-- SPDX-License-Identifier: GPL-3.0-or-later

-- The build's fingerprint (lib/build.lua): SHA-1, the bundle's hash, how a checkpoint of another build loads, the
-- battery save's layout marker.
local F = require("test.fake")
local build = require("lib.build")
local checkpoint = require("lib.checkpoint")
local Coop = require("lib.coop")
local T = {}

function T.sha1_matches_the_standard_vectors()
  assert(build.sha1("") == "da39a3ee5e6b4b0d3255bfef95601890afd80709")
  assert(build.sha1("abc") == "a9993e364706816aba3e25717850c26c9cd0d89d")
  assert(build.sha1(string.rep("a", 1000)) == "291e9a6c66994949b57ba5e650361e98fc36b1ba")
  assert(build.sha1("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") == "84983e441c3bd26ebaae4aa1f95129e5e54670f1")
end

function T.the_bundle_hash_reads_the_whole_client_and_is_stable()
  local h, n = build.bundle_hash()
  assert(n > 30, "the client's files: " .. n)
  assert(h == build.bundle_hash() and h:match("^%x+$") and #h == 16)
  local h2 = build.bundle_hash(build.ROOT, "bpes")
  assert(h2 ~= h, "another ROM's data folder is another bundle")
end

-- The mailbox layout of the older builds: when patches/mailbox.h moves a field, LEGACY_LAYOUT stays and their checkpoints
-- are refused (a later build that changes the layout bumps nothing here: the hash differs by itself)
function T.the_mailbox_layout_is_the_one_of_the_builds_before_bt1()
  assert(build.mailbox_hash() == build.LEGACY_LAYOUT, "the mailbox moved: checkpoints of builds before BT1 are refused now")
end

function T.a_checkpoint_loads_as_it_is_migrates_or_is_refused()
  local me = build.fp()
  assert(build.classify(me) == "same")
  local function with(k, v) local c = build.clean(me); c[k] = v; return c end
  assert(build.classify(with("b", 999)) == "same", "the export number alone is not another mod")
  assert(build.classify(with("s", "0123456789abcdef")) == "migrate", "another stub")
  assert(build.classify(with("l", "0123456789abcdef")) == "migrate", "another Lua")
  assert(build.classify(with("m", "00000000")) == "refuse", "another mailbox")
  assert(build.classify(with("v", me.v + 1)) == "refuse", "another save layout")
  assert(build.classify(nil) == "migrate", "a build before BT1")
  assert(build.clean({ s = "x", l = "y" }) == nil and build.clean("x") == nil, "not a fingerprint")
  assert(build.key() == build.key(build.clean(me)) and build.same(me, build.clean(me)))
end

function T.the_portal_info_is_checked()
  local before = build.info
  build.set_info({ build = 1062, rom = string.rep("A", 40) })
  assert(build.info.build == 1062 and build.info.rom == string.rep("a", 40) and build.fp().b == 1062)
  build.set_info({ build = "x", rom = "abc" })
  assert(build.info.build == nil and build.info.rom == nil)
  build.info = before
  build.cached = nil
end

function T.the_save_layout_marker_is_written_once()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 10, 10, 1, 0)
  local c = Coop.new(env)
  local home = c.save:home()
  assert(home, "a home")
  assert(build.mark_save(c.save) == 0, "no marker yet: a save of a build before BT1")
  assert(env.mem.read16(home + build.MARK_OFF) == build.MARK_MAGIC and env.mem.read8(home + build.MARK_OFF + 2) == build.SAVE_LAYOUT)
  assert(build.mark_save(c.save) == build.SAVE_LAYOUT, "and then the layout")
  env.mem.write8(home + build.MARK_OFF + 2, 7) -- junk of an old delivery with no magic is not a layout
  env.mem.write16(home + build.MARK_OFF, 0)
  assert(build.mark_save(c.save) == 0)
end

function T.a_refused_entry_is_never_offered_and_closes_the_older_ones_of_another_build()
  local files = {}
  local fs = { read = function(p) return files[p] end, write = function(p, d) files[p] = d; return true end,
    remove = function(p) files[p] = nil end, exists = function(p) return files[p] ~= nil end,
    rename = function(a, b) files[b], files[a] = files[a], nil; return true end }
  local s = checkpoint.open("cp/", fs)
  local p, me = "0000abcd", build.fp()
  for i = 1, 3 do
    files[s:path(p .. "-" .. i)] = "x"
    s:add_auto(p, { id = p .. "-" .. i, t = i, fp = i == 1 and me or nil })
  end
  files[s:path(p .. "-9")] = "x"
  s:set_slot(p, 1, { id = p .. "-9", t = 9 })
  assert(#s:ids(p) == 4)
  s:refuse(p, p .. "-3", function(e) return not build.same(e.fp, me) end)
  local ids = s:ids(p)
  assert(#ids == 2 and ids[1] == p .. "-1" and ids[2] == p .. "-9", "3 and the older 2 of another build go; this build's 1 and the newer slot stay")
  assert(s:view(p).auto[1] == nil or s:view(p).auto[1].id == p .. "-1", "the Saves screen shows no refused one")
  local again = checkpoint.open("cp/", fs)
  assert(#again:ids(p) == 2, "kept in the index")
end

return T
