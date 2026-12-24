-- SPDX-License-Identifier: GPL-3.0-or-later

-- The Final Duel's pure rules and its private record (lib/duel.lua).
local duel = require("lib.duel")
local F = require("test.fake")
local save = require("lib.save")
local T = {}

function T.eligible_only_two_champions_in_littleroot()
  assert(duel.eligible({ on = true, champion = true, group = 0, map = 9 }))
  assert(select(2, duel.eligible({ on = false, champion = true, group = 0, map = 9 })) == "off")
  assert(select(2, duel.eligible({ on = true, champion = false, group = 0, map = 9 })) == "notyet")
  assert(select(2, duel.eligible({ on = true, champion = true, group = 0, map = 10 })) == "place", "Oldale Town")
end

function T.first_duel_is_a_double()
  assert(duel.forced(true, 0, 0) == duel.DOUBLE)
  assert(duel.forced(true, 5, 0) == duel.DOUBLE, "the partner's first duel")
  assert(duel.forced(true, 1, 2) == nil, "a rematch: both choose")
  assert(duel.forced(false, 0, 0) == nil, "the rule off: the first one is chosen too")
end

-- What the menu offers (Coop:_duel_offer): the rules that count are the host's, in both games
function T.the_rules_turn_the_offer_off_and_free_the_first_format()
  local Coop = require("lib.coop")
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  F.set_flag(env, duel.FLAG_GAME_CLEAR)
  local c = Coop.new(env)
  local o = c:_duel_offer()
  assert(o and o.played == 0 and o.first_double == true, "the defaults: offered, the first one a double")
  c.pair.rules = { final_duel_first_double = false }
  o = c:_duel_offer()
  assert(o and duel.forced(o.first_double, 0, 0) == nil, "the first one is chosen too")
  c.pair.rules = { final_duel = false }
  assert(c:_duel_offer() == nil, "off: no duel to offer or accept")
  c.pair.rules, c.is_host, c.in_room, c.host_rules = {}, false, true, { final_duel = false }
  assert(c:_duel_offer() == nil, "a guest follows the host's rule")
end

function T.both_must_agree()
  assert(duel.agree(1, 1) == 1 and duel.agree(2, 2) == 2)
  assert(duel.agree(1, 2) == nil and duel.agree(0, 0) == nil and duel.agree(nil, 1) == nil)
end

function T.record_counts_wins_and_draws_as_played()
  assert(select(1, duel.record(0, 0, 1)) == 1 and select(2, duel.record(0, 0, 1)) == 1)
  local p, w = duel.record(3, 1, 2)
  assert(p == 4 and w == 1, "a loss")
  p, w = duel.record(nil, nil, 3)
  assert(p == 1 and w == 0, "a draw")
end

function T.record_lives_in_the_save_unsynced()
  local env = F.rom_env()
  F.game_boot(env, 0, 9, 5, 5)
  local s = save.new(env.mem)
  assert(select(1, duel.read(s)) == 0)
  duel.write(s, duel.record(duel.read(s), nil, 1))
  local p, w = duel.read(s)
  assert(p == 1 and w == 1)
  local policy = require("lib.flagpolicy")
  assert(not policy.var(duel.DUELS_VAR) and not policy.var(duel.WINS_VAR), "private: never synced")
end


-- An image with no free var for the record (the hack data: VAR_COOP_DUELS and VAR_COOP_DUEL_WINS are false) loads the
-- module (the client starts), reads 0 duels and keeps nothing
function T.no_vars_no_record()
  local K = require("data.symbols").const
  local d0, w0 = K.VAR_COOP_DUELS, K.VAR_COOP_DUEL_WINS
  K.VAR_COOP_DUELS, K.VAR_COOP_DUEL_WINS = false, false
  package.loaded["lib.duel"] = nil
  local ok, d = pcall(require, "lib.duel")
  K.VAR_COOP_DUELS, K.VAR_COOP_DUEL_WINS = d0, w0
  package.loaded["lib.duel"] = duel
  assert(ok, tostring(d))
  assert(d.DUELS_VAR == nil and d.WINS_VAR == nil)
  local wrote = false
  local fake = { var = function() error("no var to read") end, write_var = function() wrote = true end }
  local p, w = d.read(fake)
  assert(p == 0 and w == 0)
  d.write(fake, 3, 2)
  assert(not wrote, "nothing written")
end

-- An image with one free var (VAR_COOP_DUELS only) packs played (low byte) and won (high byte) in it
function T.one_var_packs_the_record()
  local K = require("data.symbols").const
  local d0, w0 = K.VAR_COOP_DUELS, K.VAR_COOP_DUEL_WINS
  K.VAR_COOP_DUELS, K.VAR_COOP_DUEL_WINS = 0x4101, false
  package.loaded["lib.duel"] = nil
  local ok, d = pcall(require, "lib.duel")
  K.VAR_COOP_DUELS, K.VAR_COOP_DUEL_WINS = d0, w0
  package.loaded["lib.duel"] = duel
  assert(ok, tostring(d))
  assert(d.DUELS_VAR == 0x101 and d.WINS_VAR == nil)
  local cell = 0
  local fake = { var = function(_, i) assert(i == 0x101); return cell end, write_var = function(_, i, v) assert(i == 0x101); cell = v end }
  local p, w = d.read(fake)
  assert(p == 0 and w == 0)
  d.write(fake, 3, 2)
  assert(cell == 0x0203)
  p, w = d.read(fake)
  assert(p == 3 and w == 2)
  d.write(fake, 300, 2)
  assert(cell == 0x02FF, "played saturates at a byte")
end

return T
