-- SPDX-License-Identifier: GPL-3.0-or-later

-- Pair mode rules: a single table (docs/settings.md). In every pair battle the master sends its own ("ps", r) and the
-- slave adopts it, so inside a battle there are never two different rule sets. The bench changes values in
-- coop.client.pair.rules.
local rnd = require("lib.randomizer")
local M = {}

M.defaults = {
  capture = "free",         -- "free": anyone throws at either of the two wild Pokémon; "one": the 4th-generation rule
  second_catch = false,     -- true: a wild pair battle ended by a catch leaves the other wild Pokémon, when it still stands, to the other player (1v1)
  seen = "viewer",          -- Pokédex "seen": "viewer" whoever sees it (both in a wild pair battle); "shared": what either sees, both have
  exp = "original",         -- "original": as in Emerald; "half": half for each player, then split among their participants
  pair_flee = "anyone",     -- running from a wild pair battle: "anyone" either player's run (the game's formula) ends it; "both" both must choose Run
  items = "yes",            -- bag items in pair battles: "yes"; "wild_only": none against trainers (the game's own "can't use items")
  per_player = 3,           -- Pokémon per player in a pair battle: 1, 2 or 3 (the multi battle holds 3 each at most)
  last_mon_turns = false,   -- the pair's last Pokémon: false (KS), the player on whose side it stands; true, a different player each turn (the one with none too)
  together_tiles = 6,       -- "together" (one-time events, story, wild 2v2): same map and at most this many tiles; 0: same map only
  leash_tiles = 0,          -- the leash: 0 off; 2-12: nobody walks more than this many tiles from anybody (lib/leash.lua)
  leash_shape = "radius",   -- "radius" the leash above (a mutual N-tile radius); "box" player 1's screen box (One view), N only switches it on
  prize_split = 50,         -- the host's percent of a pair battle's prize money and Pay Day (the guest gets the rest): 0-100, step 10
  friendly_fire = true,     -- false: Earthquake, Explosion and the like do not hit the partner's Pokémon (Surf never does in Gen 3)
  legendaries = "each",
  dialogue = "both",         -- shared boxes: "either" player's press advances both; "both" must press
  answer_conflict = "agree", -- two different yes/no or multiple-choice answers: "agree" (answer again until they match) or "host" (the host's answer counts)
  story_follow = "auto",    -- together at a story moment: "auto" either player's crossing takes both; "ask" the partner accepts first
  siblings = "mixed",       -- "mixed": each keeps the boy or girl they chose in the intro; "same": Player 2 takes Player 1's gender
  free_mode = false,        -- story mode "individual": the story does not need both players; in a room the host decides
  -- The Final Duel: the host's rule counts in both games
  final_duel = true,        -- two champions in their home town (Littleroot Town, Pallet Town) can invite each other to a duel
  final_duel_first_double = true, -- the first duel (of either player) is a double; false: it is chosen like a rematch
  final_duel_crown = true,  -- whoever won the last duel wears a crown (lib/crownart.lua) on their head
  -- Settings: wild Pokémon (C), EXP and levels (D), money (E). Every default is the original game.
  wild_pairs = 100,         -- percent of the wild encounters met together that become a 2v2 (else the original 1v1)
  shiny = "gen3",           -- "gen3" 1/8192; "gen6" 1/4096; "charm" 1/1365 (wild Pokémon from a table, Feebas)
  encounter_rate = 100,     -- percent of the original encounter rate
  wild_even = false,        -- every slot of a wild table equally likely
  catch_mult = 100,         -- percent of each species' catch rate (at most 255)
  catch_min = "off",        -- "off", "90", "150", "255": no species' catch rate is below this (after catch_mult)
  wild_level = 0,           -- levels added to the wild tables' levels (1-100)
  exp_share = "held",       -- "held" (Exp. Share as in Emerald); "none": it does nothing; "party": every Pokemon in battle gains as a holder
  exp_mult = 100,           -- percent of the EXP of every battle
  level_cap = "off",        -- "off"; "boss": the level of the next leader's (or the League's) strongest Pokémon
  level_cap_margin = 0,     -- levels added to that cap
  level_cap_effect = "half", -- at or over the cap: "half" EXP x0.5; "quarter" x0.25; "hard" no EXP past the cap's level
  exp_pair = 175,           -- percent of the EXP in pair battles only; 175 keeps the pair within
                            --     2 levels of solo at every leader; the old 100 is the alternative
  exp_p1 = 100,             -- percent of Player 1's EXP (the host in a room)
  exp_p2 = 100,             -- percent of Player 2's EXP
  evs = "original",         -- "original"; "none" (no EVs gained); "double"
  trade_evo = "trade",      -- "trade" (only by trading); "also": by level 37 or by using the held item as a stone too
  traded_bonus = true,      -- false: no x1.5 EXP for a traded Pokémon
  money_mult = 100,         -- percent of the prize money of trainers
  money_loss = 50,          -- percent of the original's loss (half the money) a pair loses when it loses a pair battle
  shop_price = 100,         -- percent of the shops' prices (selling stays at half the price)
  -- Settings: items, gifts and trades (F), Pokédex (G), difficulty (H). Every default
  -- is the original game.
  tm_reusable = false,      -- a TM is not used up when taught
  hm_forget = false,        -- HM moves can be forgotten like any other
  hm_bag = false,           -- an HM in the bag works in the field as if a party Pokémon knew it (badges still needed)
  both_bikes = false,       -- a player with one bike gets the other
  leader_tm_late = false,   -- a Gym Leader's TM also reaches a partner who was not there (away, or joining later)
  trades = "both",          -- what the trade menu offers: "both" Pokémon and items; "items"; "pokemon"; "off"
  held_restore = false,     -- a held item used up in a battle is back on the Pokémon after it
  national_dex = false,     -- the National Pokédex from the start
  trainer_level = 0,        -- levels added to every trainer's Pokémon (1-100)
  level_scale = "off",      -- trainer parties raised to this game's party: "off"; "average"; "highest" level
  wild_scaled = "off",      -- the wild tables raised the same way: "off"; "average"; "highest"
  trainer_ai = "original",  -- "original" (each trainer's flags); "smart"; "random"
  battle_style = "option",  -- "option" (the player's Shift/Set option); "set": Set in force
  clause_ohko = false,      -- one-hit KO moves always fail
  clause_evasion = false,   -- Double Team and Minimize do nothing
  -- The difficulty keys. ai_level and ai_cat_* are live (lib/tweaks.lua writes
  -- each trainer's flags. ai_plus is live: Extreme is a real
  -- level on the games that have Extreme+ (every vanilla dump and Radical Red 4.1), M.extreme_plus() below says when it plays. ai_pair stays hidden
  -- (portal settings.gd live: false, never sent: every game plays it at its default).
  ai_level = "original",    -- the trainers' AI: "very_easy"; "easy"; "original" (each trainer's own flags); "hard"; "extreme"; "custom" (ai_cat_*)
  ai_cat_route = "original", -- Custom: route trainers (each category takes ai_level's values but "custom")
  ai_cat_gym = "original",  -- Custom: gym trainers
  ai_cat_leader = "original", -- Custom: gym leaders
  ai_cat_rival = "original", -- Custom: the rival
  ai_cat_evil = "original", -- Custom: the evil team
  ai_cat_elite = "original", -- Custom: the Elite Four and the Champion
  ai_cat_post = "original", -- Custom: post-game and rematches
  ai_pair = "level",        -- pair (2v2) battles: "level" follows ai_level (original = each trainer's own AI,
                            -- FireRed's doubles too; hard = the best AI available for all; extreme = improved to the maximum; with
                            -- ai_plus each rival as close to perfect as it can; Custom: each rival's category), or one level for all
  ai_plus = true,           -- Extreme+: the Extreme level in PAIR battles plays the joint plan (lib/aiplus_hook.lua), and in solo single trainer battles the same search; false: Extreme plays as Hard
                            -- everywhere. A game has it when its data carries the damage oracle (M.extreme_plus's `capable`): every vanilla dump and Radical Red 4.1
  -- Settings: quality of life (I) and challenges (J). Every default is the original game.
  egg_hatch = 100,          -- percent of the hatching speed: 100; 200 (every egg cycle counts twice, Flame Body four times)
  egg_rate = 100,           -- percent of the chance that the Day Care makes an egg: 100; 150 (at most certain)
  safari_steps = 500,       -- Safari Zone steps: 500; 1000; 0 (unlimited)
  safari_balls = 30,        -- Safari Balls: 30; 60
  permadeath = false,       -- a Pokémon that faints goes to the box of the fallen and never comes back to the party
  first_encounter = false,  -- only the first wild Pokémon of each area (per player) can be caught
  dupes_clause = false,     -- a species already caught neither counts as the area's encounter nor can be caught
  shiny_clause = false,     -- a shiny never counts and can always be caught
  nickname = false,         -- every caught Pokémon goes through the naming screen
  wipe = "whiteout",        -- a lost pair battle: "whiteout" (the original); "retry" both games load the last joint save
  soul_link = false,        -- Pokémon met in the same area are linked: when one falls, the partner's falls too
  mono_p1 = "any",          -- Player 1 can only catch Pokémon of this type ("any": no restriction)
  mono_p2 = "any",          -- the same for Player 2
  species_clause = false,   -- a species the partner has caught cannot be caught
  centers = "unlimited",    -- Pokémon Centers: "unlimited"; "none" (the nurse does not heal); "limit" (centers_max heals in the save); "city" (one heal per town)
  centers_max = 10,         -- Nurse heals "limit": heals the save may take (GAME_STAT_USED_POKECENTER); IronMON Survival uses 10
  --
  gifts_count = false,      -- a gift Pokémon spends the encounter of the area it was met in (statics and flees always do)
  unique_type = false,      -- a wild Pokémon whose primary type a party Pokémon of either player has cannot be caught
  lives = 0,                -- starting lives (0: off); every fallen Pokémon costs one (includes permadeath)
  lives_badge = 0,          -- lives gained per badge
  no_held_items = false,    -- no Pokemon holds an item: what one holds goes back to the bag (Mail stays)
  cage_match = false,       -- after each badge one Pokemon of each player fights at level 50; the loser's is dead (includes permadeath)
  -- Settings, the randomizer (lib/randomizer.lua): every rnd_* option is "off"
  -- (listed there with its values). Fixed once a game has started: its save keeps them.
  rnd_seed = 0,             -- 0 = the room's seed (rnd_room); 1-999 a seed of the players' own
  rnd_room = 0,             -- the seed the host draws (1-999) once an option is on; not shown in the portal
  -- A game slot's configuration on a hack with systems of its own (data/hackcfg.lua).
  -- Every default leaves the game as it was before: the catalog in force, the hack's own new-game questions deciding.
  hack_config = "portal",   -- "portal": our catalog decides; "hack": the hack decides what data/hackcfg.lua `owns` (forced to defaults in M.merge)
  hack_mode = "ask",        -- "ask": the hack's own new-game question decides; a mode id of data/hackcfg.lua: written until the starter
  hack_rnd = -1,            -- -1: the hack's own new-game question decides its randomizer; 0..15: its switches (bit mask), written until the starter
  -- Personal settings (each player's own game)
  own_indoors = "original", -- "original"; "run" running indoors; "both" running and the bike indoors
  own_text_speed = "option", -- "option" (the Options menu); "slow"; "mid"; "fast" kept in force
  own_text_auto = 0,        -- seconds after which a field text box waiting for A goes on by itself (0: off)
  own_battle_anim = "option", -- "option" (the Options menu); "off" battle animations off
  own_skin = "game",        -- this player's character's skin tone (lib/skin.lua): "game"; "light", "tan", "brown", "dark"
  own_clothes = "game",     -- this player's character's clothes colour (lib/skin.lua): "game"; "red", "blue", "green", "yellow", "purple", "orange", "pink", "teal"
  own_hair = "game",        -- this player's character's hair colour (lib/skin.lua; May and Leaf): "game"; "black", "blond", "red", "blue", "silver"
  own_autorun = false,      -- running without holding B (B walks), once the Running Shoes are had
  own_repel_renew = false,  -- a Repel about to run out is renewed from the bag (the same kind)
  own_watchable = true,     -- WB: the partner may watch this player's solo battles (a panel; off: the partner is told it is refused)
  own_screen = false,       -- the panel also shows this player's screen, live (lib/coop_watch.lua; needs own_watchable)
  own_achievements = true,  -- Hidden until this player's achievements are recorded
  -- Convenience (never flags the save): each player's own game
  conv_heal = false,        -- heal the party anywhere (Coop:heal_party), with a cooldown
  conv_heal_cooldown = 300, -- seconds between two heals
  conv_repel = false,       -- infinite Repel
  conv_pc = false,          -- PC from anywhere (Coop:open_pc)
  conv_candies = false,     -- 99 Rare Candies while the level cap is on; a Rare Candy does nothing at or over the cap
  -- Cheats (they only work when the save is flagged: lib/cheats.lua)
  cheat_flee = false,       -- running from a wild battle always works
  cheat_candies = false,    -- Rare Candies never run out
  cheat_balls = false,      -- Poke Balls, Great Balls and Ultra Balls never run out
}

-- The values a setting may take (docs/settings.md): a list for a choice, { min, max, step } for a number. A key not here takes
-- any value of its default's type.
M.VALUES = {
  capture = { "free", "one" },
  seen = { "viewer", "shared" },
  exp = { "original", "half" },
  pair_flee = { "anyone", "both" },
  items = { "yes", "wild_only" },
  per_player = { min = 1, max = 3, step = 1 },
  together_tiles = { min = 0, max = 12, step = 1 },
  leash_tiles = { min = 0, max = 12, step = 1, on_min = 2 }, -- 0 off, else 2-12 (1 is no leash worth having)
  leash_shape = { "radius", "box" },
  prize_split = { min = 0, max = 100, step = 10 },
  legendaries = { "each", "thrower" },
  dialogue = { "either", "both" },
  siblings = { "same", "mixed" },
  answer_conflict = { "agree", "host" },
  story_follow = { "auto", "ask" },
  wild_pairs = { min = 0, max = 100, step = 10 },
  shiny = { "gen3", "gen6", "charm" },
  encounter_rate = { min = 25, max = 300, step = 25 },
  catch_mult = { min = 100, max = 200, step = 50 },
  catch_min = { "off", "90", "150", "255" },
  wild_level = { min = -5, max = 10, step = 1 },
  exp_share = { "held", "none", "party" },
  exp_mult = { min = 25, max = 200, step = 25 },
  level_cap = { "off", "boss" },
  level_cap_margin = { min = -5, max = 5, step = 1 },
  level_cap_effect = { "half", "quarter", "hard" },
  exp_pair = { min = 100, max = 200, step = 25 },
  exp_p1 = { min = 50, max = 200, step = 25 },
  exp_p2 = { min = 50, max = 200, step = 25 },
  evs = { "original", "none", "double" },
  trade_evo = { "trade", "also" },
  money_mult = { min = 50, max = 200, step = 25 },
  money_loss = { min = 0, max = 100, step = 25 },
  conv_heal_cooldown = { min = 0, max = 900, step = 5 }, -- the Heal cooldown row (seconds)
  shop_price = { min = 50, max = 200, step = 25 },
  trades = { "both", "items", "pokemon", "off" },
  trainer_level = { min = -10, max = 10, step = 1 },
  level_scale = { "off", "average", "highest" },
  wild_scaled = { "off", "average", "highest" },
  trainer_ai = { "original", "smart", "random" },
  battle_style = { "option", "set" },
  egg_hatch = { min = 100, max = 200, step = 100 },
  egg_rate = { min = 100, max = 150, step = 50 },
  safari_steps = { min = 0, max = 1000, step = 500 },
  safari_balls = { min = 30, max = 60, step = 30 },
  wipe = { "whiteout", "retry" },
  centers = { "unlimited", "none", "limit", "city" },
  centers_max = { min = 0, max = 30, step = 1 },
  lives = { min = 0, max = 50, step = 1 },
  lives_badge = { min = 0, max = 5, step = 1 },
  own_indoors = { "original", "run", "both" },
  own_text_speed = { "option", "slow", "mid", "fast" },
  own_text_auto = { min = 0, max = 5, step = 1 },
  own_battle_anim = { "option", "off" },
  own_skin = { "game", "light", "tan", "brown", "dark" },
  own_clothes = { "game", "red", "blue", "green", "yellow", "purple", "orange", "pink", "teal" },
  own_hair = { "game", "black", "blond", "red", "blue", "silver" },
  ai_level = { "very_easy", "easy", "original", "hard", "extreme", "custom" },
  ai_pair = { "level", "very_easy", "easy", "original", "hard", "extreme" },
}
for _, c in ipairs({ "route", "gym", "leader", "rival", "evil", "elite", "post" }) do
  M.VALUES["ai_cat_" .. c] = { "very_easy", "easy", "original", "hard", "extreme" }
end
-- the types, in the game's order (TYPE_MYSTERY, 9, left out)
M.TYPES = { [0] = "normal", "fighting", "flying", "poison", "ground", "rock", "bug", "ghost", "steel", "mystery", "fire", "water",
  "grass", "electric", "psychic", "ice", "dragon", "dark", [23] = "fairy" } -- 23: CFRU's Fairy, only where the game has it (type_ok)
M.VALUES.mono_p1 = { "any" }
for i = 0, 17 do if i ~= 9 then M.VALUES.mono_p1[#M.VALUES.mono_p1 + 1] = M.TYPES[i] end end
M.VALUES.mono_p1[#M.VALUES.mono_p1 + 1] = "fairy"
M.VALUES.mono_p2 = M.VALUES.mono_p1
for _, k in ipairs(rnd.SAVED) do M.defaults[k], M.VALUES[k] = "off", rnd.VALUES[k] end -- with 's hidden ones
for _, k in ipairs(rnd.PICKS) do M.defaults[k], M.VALUES[k] = 0, { min = 0, max = 386, step = 1 } end
M.VALUES.rnd_seed = { min = 0, max = rnd.SEED_MAX, step = 1 }
M.VALUES.rnd_room = M.VALUES.rnd_seed

-- The hacks' own configuration (data/hackcfg.lua). The values are every hack's together, so a value is valid on any game (the
-- portal checks its catalog against this module whatever ROM is loaded); a mode or switch the loaded hack has not is written nowhere
-- (lib/coop.lua _own_set_tick) and hack_config "hack" acts only on a game that has a record there.
M.HACKS = require("data.hackcfg")
M.VALUES.hack_config = { "portal", "hack" }
M.VALUES.hack_mode = { "ask" }
do
  local ids, seen, bits = {}, {}, 0
  for id in pairs(M.HACKS) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local h = M.HACKS[id]
    for _, m in ipairs(h.modes or {}) do
      if not seen[m.id] then seen[m.id] = true; M.VALUES.hack_mode[#M.VALUES.hack_mode + 1] = m.id end
    end
    bits = math.max(bits, #((h.rnd or {}).names or {}))
  end
  M.VALUES.hack_rnd = { min = -1, max = (1 << bits) - 1, step = 1 }
end

-- The loaded game's record id (lib/romselect.lua; nil before a ROM is routed, and in the tests unless one sets it)
local function here_id()
  -- package.loaded first: mGBA's require allocates on every call, and this runs a dozen times a frame
  local rec = (package.loaded["lib.romselect"] or require("lib.romselect")).current
  return rec and rec.id
end
M.here_id = here_id

--- The loaded game's record in data/hackcfg.lua (nil on a game with none). `id` overrides the loaded ROM's.
---@param id string? ROM id, defaults to the loaded one
---@return table? record
function M.hack(id)
  id = id or here_id()
  return id and M.HACKS[id] or nil
end

-- The keys "hack configuration" hands to hack `id` (its `owns`, the "prefix*" entries expanded over M.defaults), sorted; cached
local owned_cache = {}
--- The setting keys the hack decides for itself (wildcards expanded).
---@param id string
---@return string[] keys
function M.owned(id)
  local h = M.HACKS[id]
  if not h then return {} end
  if owned_cache[id] then return owned_cache[id] end
  local out, seen = {}, {}
  for k in pairs(h.owns or {}) do
    local prefix = k:match("^(.*)%*$")
    for d in pairs(M.defaults) do
      if (prefix and d:sub(1, #prefix) == prefix or d == k) and not seen[d] then seen[d] = true; out[#out + 1] = d end
    end
  end
  table.sort(out)
  owned_cache[id] = out
  return out
end

--- Why hack `id` decides key k under "hack configuration" (data/hackcfg.lua), or nil when it is ours there
---@param id string
---@param k string setting key
---@return string? reason
function M.owned_why(id, k)
  local h = M.HACKS[id]
  if not h or not h.owns then return nil end
  if h.owns[k] then return h.owns[k] end
  for p, why in pairs(h.owns) do
    local prefix = p:match("^(.*)%*$")
    if prefix and k:sub(1, #prefix) == prefix and M.defaults[k] ~= nil then return why end
  end
  return nil
end

--- true when key k of the merged rules r is the hack's (r.hack_config "hack" on the loaded hack), so our value is not in force
---@param r table merged rules
---@param k string
---@return boolean
function M.forced(r, k)
  if not (type(r) == "table" and r.hack_config == "hack") then return false end
  local id = here_id()
  return id ~= nil and M.owned_why(id, k) ~= nil
end

local function hack_ok(k, v)
  local id = here_id()
  if id == nil then return true end
  local h = M.HACKS[id]
  if k == "hack_mode" then
    if v == "ask" then return true end
    for _, m in ipairs(h and h.modes or {}) do if m.id == v then return true end end
    return false
  end
  v = math.tointeger(v)
  return v == -1 or (v ~= nil and h ~= nil and rnd.cfg_rnd_ok(h, v))
end

-- Fairy as a player's type: only on a game whose data have the type (Radical Red). Elsewhere no Pokémon is one, so the run could catch
-- nothing: the value is refused and the rules play "any". Before a ROM is routed the union stands (as hack_ok).
local function type_ok(v)
  if v ~= "fairy" or here_id() == nil then return true end
  local syms = package.loaded["data.symbols"] or require("data.symbols")
  return syms.const.AIPLUS_TYPE_FAIRY ~= nil
end

--- Is v a value setting k may take? (an unknown key never is)
---@param k string
---@param v any
---@return boolean
function M.valid(k, v)
  local d = M.defaults[k]
  if d == nil or type(v) ~= type(d) then return false end
  local allowed = M.VALUES[k]
  if not allowed then return true end
  if allowed.min then
    v = math.tointeger(v) -- 50.0 from a float-minded sender counts as 50
    if v == nil or v < allowed.min or v > allowed.max or (v - allowed.min) % allowed.step ~= 0 then return false end
    if allowed.on_min and v ~= allowed.min and v < allowed.on_min then return false end -- "off", or at least on_min
    return k ~= "hack_rnd" or hack_ok(k, v)
  end
  for _, a in ipairs(allowed) do
    if a == v then
      if k == "mono_p1" or k == "mono_p2" then return type_ok(v) end
      return k ~= "hack_mode" or hack_ok(k, v)
    end
  end
  return false
end

local function build(t)
  local out = {}
  for k, v in pairs(M.defaults) do
    local x = nil
    if type(t) == "table" then x = t[k] end -- not `type(t) == "table" and t[k]`: a missing table would read as false
    -- the cheap tests first, this runs several times a frame: a value that is the default (most are) needs no validation
    if x == nil or x == v or not M.valid(k, x) then out[k] = v
    elseif type(x) == "number" then out[k] = math.tointeger(x)
    else out[k] = x end
  end
  -- "hack configuration" hands the hack's keys back to it (their defaults, the original game's); on a game with no record in
  -- data/hackcfg.lua it means nothing, and the rules say "portal", which is what is in force there
  if out.hack_config == "hack" then
    local id = here_id()
    if id and M.HACKS[id] then
      for _, k in ipairs(M.owned(id)) do out[k] = M.defaults[k] end
    else
      out.hack_config = "portal"
    end
  end
  return out
end

local epoch, entered = 0, false
function M.enter() epoch, entered = epoch + 1, true end
function M.leave() entered = false end
--- A rules table was written in place: compare it again, even within this entry
function M.touch() epoch = epoch + 1 end
---@param t table?
---@return table? held what t holds now, for M.held
function M.hold(t)
  if t == nil then return nil end
  local was, n = {}, 0
  for k, v in pairs(t) do was[k] = v; n = n + 1 end
  return { was = was, n = n }
end
--- Whether t still holds what M.hold saw
---@param t table?
---@param held table?
---@return boolean
function M.held(t, held)
  if t == nil or held == nil then return t == nil and held == nil end
  if entered and held.at == epoch and held.of == t then return true end
  local was, n = held.was, 0
  for k, v in pairs(t) do
    if was[k] ~= v then return false end
    n = n + 1
  end
  if n ~= held.n then return false end
  if entered then held.of, held.at = t, epoch end
  return true
end

local NOTHING = {}
local memo = setmetatable({}, { __mode = "k" })
--- M.merge without the copy: the same table on every call while t and the loaded game stay the same. READ ONLY.
---@param t table?
---@return table rules
function M.view(t)
  local key, id = type(t) == "table" and t or NOTHING, here_id()
  local m = memo[key]
  if not (m and m.id == id and M.held(key, m.held)) then
    m = { id = id, held = M.hold(key), out = build(t) }
    memo[key] = m
  end
  return m.out
end

--- A copy with the default values wherever t says nothing (t may be nil or come from the network: only known keys with a valid
--- value count; a false counts like any other value). The caller may write into it.
---@param t table?
---@return table rules
function M.merge(t)
  local out = {}
  for k, v in pairs(M.view(t)) do out[k] = v end
  return out
end

--- Who owns a setting (docs/settings.md, "Who decides"). PERSONAL ones change only this player's own game (their key starts with
--- conv_ for Convenience, cheat_ for Cheats or own_ for anything else, like text speed); every other key is SHARED: in a room the host's value is the one in force in both
--- games, and the partner can only ask for a change (Coop:request_rule). A new shared setting is just a default above.
---@param k string
---@return boolean
function M.is_shared(k)
  return M.defaults[k] ~= nil and not (k:find("^conv_") or k:find("^cheat_") or k:find("^own_"))
end

-- The rule-lock: once a game has started these Challenge keys
-- change only with both players' consent, and an accepted change marks the save "modified". adds the difficulty keys
-- lowering the level mid-game needs the partner's consent; a later rule may narrow what marks the save).
M.LOCKED = { "permadeath", "first_encounter", "dupes_clause", "shiny_clause", "nickname", "wipe", "soul_link", "mono_p1", "mono_p2",
  "species_clause", "centers", "centers_max", "gifts_count", "unique_type", "lives", "lives_badge", "no_held_items", "cage_match",
  "ai_level", "ai_cat_route", "ai_cat_gym", "ai_cat_leader", "ai_cat_rival", "ai_cat_evil", "ai_cat_elite", "ai_cat_post", "ai_pair",
  "ai_plus",
  "hack_config" } -- turning "hack configuration" on or off mid-run moves every key it owns (ai_level among them)
local locked = {}
for _, k in ipairs(M.LOCKED) do locked[k] = true end
--- Whether setting k is locked (cannot be changed).
---@param k string
---@return boolean
function M.is_locked(k) return locked[k] == true end

--- the AI level the pair (2v2) battles play. ai_pair "level" follows ai_level; any other value is the level for all of them. The old
--- trainer_ai wins while it is not "original" (lib/tweaks.lua ai_value, lib/runrec.lua ai_of): it is never Extreme.
---@param r table
---@return string? level
function M.pair_level(r)
  if (r.trainer_ai or "original") ~= "original" then return nil end
  local p = r.ai_pair
  if p and p ~= "level" then return p end
  return r.ai_level or "original"
end

function M.extreme_plus(r, capable)
  if capable ~= true then return false end
  if r.ai_plus ~= true or r.ai_level ~= "extreme" then return false end
  return M.pair_level(r) == "extreme"
end

--- does Extreme+ play in this run's SOLO single trainer battles? The same conditions as the pair
--- battles' rule, with the solo level: the switch on, the Extreme level itself (Custom's categories never make it), a capable game, and
--- the old trainer_ai not in force. ai_pair is a rule about pair battles only and does not apply to a solo battle.
---@param r table
---@param capable boolean
---@return boolean
function M.extreme_plus_solo(r, capable)
  if capable ~= true then return false end
  if r.ai_plus ~= true or r.ai_level ~= "extreme" then return false end
  return (r.trainer_ai or "original") == "original"
end

M.SHARED = {} -- the shared keys, sorted
for k in pairs(M.defaults) do
  if M.is_shared(k) then M.SHARED[#M.SHARED + 1] = k end
end
table.sort(M.SHARED)

--- own merged, with the shared keys replaced by the host's (host: an already merged table, or nil when nobody is in force)
---@param own table?
---@param host table?
---@return table rules
function M.over(own, host)
  local out = M.merge(own)
  if host then
    for _, k in ipairs(M.SHARED) do out[k] = host[k] end
  end
  return out
end

--- Only the shared keys of r (what the host broadcasts)
---@param r table
---@return table
function M.pick_shared(r)
  local out = {}
  for _, k in ipairs(M.SHARED) do out[k] = r[k] end
  return out
end

--- What the Thumb code reads (MB_OFF_RULES): bit 0 capture "one", bit 1 experience "half", bit 2 cheat: running always works,
--- bit 3 friendly fire off, bit 4 last Pokémon turn by turn off, bit 5 running needs both. A missing key reads as its default.
---@param r table
---@return integer bits
function M.encode(r)
  return (r.capture == "one" and 1 or 0) | (r.exp == "half" and 2 or 0) | (r.cheat_flee and 4 or 0)
    | (r.friendly_fire == false and 8 or 0) | (r.last_mon_turns == false and 16 or 0) | (r.pair_flee == "both" and 32 or 0)
    | (r.items == "wild_only" and 64 or 0)
end

return M
