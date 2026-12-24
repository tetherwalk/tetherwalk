# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const Portal := preload("res://portal.gd")
const Settings := preload("res://settings.gd")
const RomHacks := preload("res://rom_hacks.gd")
const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const HackCfg := preload("res://hack_cfg.gd")
const Profiles := preload("res://profiles.gd")

var failed := 0
var checks := 0
var known := 0
var core: Object = null
var gid := ""  # the record id of the game under test: every check's name starts with it
const PLAN_KEY := {"repel": "conv_repel", "heal": "conv_heal", "pc": "conv_pc", "candies": "conv_candies", "rare_candies": "cheat_candies", "flee": "cheat_flee"}


func _init() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	var a := {}
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() > 1 else ""
	quit(run(a))


func ok(name: String, cond: bool, detail: String = "") -> void:
	checks += 1
	if not cond:
		failed += 1
		print("AUD2 %s_%s=FAIL %s" % [gid, name, detail])


func known_defect(name: String, reproduces: bool, detail: String) -> void:
	if reproduces:
		known += 1
		print("AUD2 %s_%s=KNOWN %s" % [gid, name, detail])


func lua(code: String) -> bool:
	return core != null and core.run_lua(code)


# ---- the game, described as main.gd describes it -------------------------------------------------------------------------------------

func record_of(sha: String) -> Dictionary:
	for r in RomLibrary.SUPPORTED:
		if r.sha1 == sha:
			return {"rec": r, "hack": false, "id": str(r.code).to_lower() + ("1" if int(r.revision) == 1 else "")}
	for h in RomHacks.HACKS:
		if h.sha1 == sha:
			return {"rec": h, "hack": true, "id": str(h.id)}
	return {}


# main.gd _lacks_of: the record's lacks, plus FRLG_ONLY on a hack (but siblings where SIBLINGS_OK)
static func lacks_of(g: Dictionary) -> Array:
	var out: Array = g.rec.get("lacks", []).duplicate()
	if g.hack:
		for id in Settings.FRLG_ONLY:
			if id == "siblings" and Settings.SIBLINGS_OK.has(str(g.rec.get("id", ""))):
				continue
			if not out.has(id):
				out.append(id)
	return out


# A Settings for the game and a slot kind ("together" / "alone"), as main.gd sets it before the editor or a start (_lacks_of, _unavailable_of)
func fresh(g: Dictionary, kind: String) -> Settings:
	var s := Settings.new()
	s.cheats_activated = true
	s.kind = kind
	s.lacks = lacks_of(g)
	var hack_id: String = str(g.rec.id) if g.hack else ""
	s.scopes = Settings.scope_of(str(g.rec.code), hack_id)
	s.game_name = str(g.rec.name)
	s.unavailable = s.with_slot_limits(Settings.unavailable_for(str(g.rec.code), g.hack, hack_id))
	s._set_pair_only()
	return s


# The player can set this option on this game, in this slot: listed, supported, not decided by the hack, not hidden
static func offered(s: Settings, id: String) -> bool:
	var e := s.entry(id)
	if e.is_empty() or not e.live:
		return false
	if HackCfg.KEYS.has(id):
		return s.hack_id() != "" and (id == "hack_config" or not s.hack_config_on())
	return s.is_listed(id) and s.support_of(id).supported and not s.is_owned(id) and not s.is_hidden(id)


# What the client must play for value v of option id: v (through level_gets) when offered, else the default (or what it is hidden as)
static func expected(s: Settings, id: String, v: Variant) -> Variant:
	var e := s.entry(id)
	if offered(s, id):
		return s.level_gets(id, v)
	return s.level_gets(id, Settings.HIDDEN_AS.get(id, e.default) if s.is_hidden(id) else e.default)


# A few values of an option: every choice, both bools; a number's min, max, default, the steps next to the ends and one in the middle
static func sample(e: Dictionary) -> Array:
	match Settings.kind_of(e):
		"choice":
			return e.values.map(func(p): return p[0])
		"number":
			var out := []
			var steps := int(round((float(e.max) - float(e.min)) / float(e.step)))
			for v in [e.min, e.max, e.default, e.min + e.step, e.max - e.step, e.min + e.step * int(steps / 2)]:
				var n: Variant = Settings.clamp_number(e, float(v))
				if not out.has(n):
					out.append(n)
			return out
	return [true, false]


static func non_default(e: Dictionary, nth := 0) -> Variant:
	var seen := 0
	for v in sample(e):
		if v != e.default:
			if seen == nth:
				return v
			seen += 1
	return e.default


# ---- the client --------------------------------------------------------------------------------------------------------------------------

func boot(rom: String, save: String) -> bool:
	if not ClassDB.class_exists("MgbaCore"):
		return false
	core = ClassDB.instantiate("MgbaCore")
	if not core.load_rom(rom, save) or not core.load_script(Portal.lua_main()):
		core = null
		return false
	for i in 5:
		core.run_frame()
	return true


func send(sent: Dictionary) -> bool:
	return lua(Portal.rules_call(sent.rules)) and lua(Portal.options_call(sent.options))


# The ids whose client value differs from want ({id: value}); one Lua call when all agree, one per id to name the ones that do not
func client_differs(want: Dictionary, s: Settings) -> Array:
	var rules := {}
	var plan := {}
	var conv := {}
	var cheats := {}
	var root := {}
	for id: String in want:
		var e := s.entry(id)
		match e.group:
			"rules":
				rules[id] = want[id]
			"convenience", "cheats":
				if PLAN_KEY.has(id):
					plan[PLAN_KEY[id]] = want[id]
				elif e.group == "convenience":
					conv[id] = want[id]
				else:
					cheats[id] = want[id]
			"root":
				root[id] = want[id]
	var parts := {
		"local t = coop.client:_rules()": rules,
		"local t = package.loaded['lib.options'].plan(coop.client.options).rules": plan,
		"local t = coop.client.options.convenience": conv,
		"local t = coop.client.options.cheats": cheats,
		"local t = coop.client.options": root}
	var bad: Array = []
	for head: String in parts:
		var w: Dictionary = parts[head]
		if w.is_empty() or lua("%s; for k, v in pairs(%s) do assert(t[k] == v) end" % [head, Portal.to_lua(w)]):
			continue
		for k: String in w:
			if not lua("%s; assert(t.%s == %s)" % [head, k, Portal.to_lua(w[k])]):
				bad.append(k)
	return bad


# ---- the run -----------------------------------------------------------------------------------------------------------------------------

func run(a: Dictionary) -> int:
	var list: Variant = JSON.parse_string(FileAccess.get_file_as_string(a.get("list", "")))
	if not (list is Array):
		print("AUD2 error=no game list (--list)")
		return 1
	var dir: String = a.get("dir", "")
	if dir == "":
		print("AUD2 error=no scratch folder (--dir)")
		return 1
	DirAccess.make_dir_recursive_absolute(dir)
	for item: Dictionary in list:
		var g := record_of(str(item.get("sha1", "")))
		if g.is_empty():
			gid = str(item.get("sha1", "?"))
			ok("known_record", false, "no record in rom_library.gd or rom_hacks.gd")
			continue
		gid = g.id
		var before := [checks, failed]
		core = null
		var rom := str(item.get("rom", ""))
		var mode := "data"
		if rom != "":
			var save := dir.path_join("%s.sav" % gid)
			DirAccess.remove_absolute(save)
			ok("client_loaded", boot(rom, save), rom.get_file())
			if core != null:
				mode = "client"
				ok("client_routed_this_record", lua("assert(require('lib.romselect').current.sha1 == %s)" % Portal.to_lua(str(g.rec.sha1))))
		if a.get("records", "") == "1" and core != null:
			records_parity()
			a.erase("records")
		audit_game(g, dir)
		print("AUD2 game=%s mode=%s checks=%d failed=%d" % [gid, mode, checks - before[0], failed - before[1]])
		core = null
	print("AUD2 done checks=%d failed=%d known=%d" % [checks, failed, known])
	return 1 if failed > 0 else 0


func audit_game(g: Dictionary, dir: String) -> void:
	if core != null:
		catalog_vs_rules_lua(g)
		client_data_vs_offered(g)
	for kind in [Settings.KIND_TOGETHER, Settings.KIND_ALONE]:
		matrix(g, kind, false)
		if g.hack and HackCfg.has(str(g.rec.id)):
			matrix(g, kind, true)
		profiles(g, kind)
	illegal_values(g)
	hack_config(g)
	slots_and_pair(g, dir)
	lobby(g)


# lua/data/roms.lua and the portal's records (rom_library.gd SUPPORTED, rom_hacks.gd HACKS) name the same games, with the same lacks
# and the same "playable" (once, read in the first client that boots)
func records_parity() -> void:
	var saved := gid
	gid = "records"
	var portal := {}
	for r in RomLibrary.SUPPORTED:
		portal[r.sha1] = {"lacks": r.get("lacks", []), "playable": true}
	for h in RomHacks.HACKS:
		portal[h.sha1] = {"lacks": h.get("lacks", []), "playable": h.get("playable", true)}
	ok("same_count", lua("assert(#require('data.roms') == %d)" % portal.size()), "roms.lua and the portal list a different number of games")
	for sha: String in portal:
		var p: Dictionary = portal[sha]
		var set := {}
		for id in p.lacks:
			set[id] = true
		var code := ("local rec; for _, r in ipairs(require('data.roms')) do if r.sha1 == %s then rec = r end end; assert(rec, 'no record');" +
			" local L = {}; for _, k in ipairs(rec.lacks or {}) do L[k] = true end; local P = %s;" +
			" for k in pairs(P) do assert(L[k], k) end; for k in pairs(L) do assert(P[k], k) end;" +
			" assert((rec.playable ~= false) == %s)") % [Portal.to_lua(sha), Portal.to_lua(set), "true" if p.playable else "false"]
		ok("lacks_and_playable_%s" % sha.substr(0, 8), lua(code), "roms.lua's record differs from the portal's (lacks or playable)")
	gid = saved


# The catalog's rule entries against lib/rules.lua: the same default, the same values or range, the same "shared"; every LOCKED key is a shared
# catalog option (rules.lua is one file for every game; checked in each client all the same, it costs one call per key)
func catalog_vs_rules_lua(g: Dictionary) -> void:
	var s := fresh(g, Settings.KIND_TOGETHER)
	var ids := {}
	for e in s.catalog:
		if e.group != "rules":
			continue
		ids[e.id] = true
		var head := "local R = require('lib.rules'); local k = %s; local V = R.VALUES[k];" % Portal.to_lua(e.id)
		ok("rules_lua_default_%s" % e.id, lua(head + " assert(R.defaults[k] == %s)" % Portal.to_lua(e.default)), "rules.lua's default differs from %s" % str(e.default))
		ok("rules_lua_shared_%s" % e.id, lua(head + " assert(R.is_shared(k) == %s)" % ("true" if e.get("shared", false) else "false")), "the catalog's shared flag differs from rules.is_shared")
		match Settings.kind_of(e):
			"choice":
				var offered := [] # a list: a value may start with a digit ("90"), which is no Lua field name
				for p in e.values:
					offered.append(p[0])
				ok("rules_lua_values_%s" % e.id, lua(head + " local P = {}; for _, v in ipairs(%s) do P[v] = true end; local n = 0; for k2 in pairs(P) do n = n + 1 end; assert(V and #V == n); for _, v in ipairs(V) do assert(P[v], v) end" % Portal.to_lua(offered)), "the choices differ")
			"number":
				ok("rules_lua_range_%s" % e.id, lua(head + " assert(V and V.min == %s and V.max == %s and V.step == %s)" % [str(e.min), str(e.max), str(e.step)]), "%s..%s/%s" % [e.min, e.max, e.step])
			_:
				ok("rules_lua_bool_%s" % e.id, lua(head + " assert(type(R.defaults[k]) == 'boolean' and V == nil)"))
	for k in ["LOCKED"]:
		ok("locked_keys_are_shared_options", lua("local R = require('lib.rules'); local C = %s; for _, k in ipairs(R.%s) do assert(C[k], k); assert(R.is_shared(k), k) end" % [Portal.to_lua(ids), k]), "a LOCKED key is not a shared catalog option")


# What the client's own data switch off on this game (data/<rom>/tweaks.lua off, the randomizer's ABSENT, no randomizer at all) is never
# offered by the portal: such a row would be a choice that does nothing. Tried with the mod's randomizer on and off where it is a choice.
func client_data_vs_offered(g: Dictionary) -> void:
	for ours in ["off", "on"]:
		var s := fresh(g, Settings.KIND_TOGETHER)
		s.values["rnd_ours"] = ours
		var any_rnd := false
		for e in s.catalog:
			if not offered(s, e.id) or HackCfg.KEYS.has(e.id):
				continue
			if Settings.is_rnd(e.id):
				any_rnd = true
			ok("client_has_%s_ours_%s" % [e.id, ours], lua("local k = %s; assert(not require('lib.tweaks').OFF[k]); assert(not (require('lib.randomizer').ABSENT or {})[k])" % Portal.to_lua(e.id)),
				"offered, but this game's client data switch it off (tweaks OFF / randomizer ABSENT)")
		if any_rnd:
			ok("client_randomizer_effects_ours_%s" % ours, lua("local r = require('lib.randomizer'); assert(r.EFFECTS or r.OWN)"), "randomizer rows offered on a game whose client cannot randomize")


# Every offered option takes each of its sampled values (all options at once, one round per value index) and the client must read exactly what
# the screen offers; a stored value of an option not offered must not reach it. hack_on: the slot is on "hack configuration".
func matrix(g: Dictionary, kind: String, hack_on: bool) -> void:
	var s := fresh(g, kind)
	var ids: Array = []
	var rounds := 0
	for e in s.catalog:
		if not e.live or (HackCfg.KEYS.has(e.id) and s.hack_id() != ""):
			continue # on a hack with a configuration of its own the three keys are hack_config()'s
		ids.append(e.id)
		rounds = maxi(rounds, sample(e).size())
	var tag := "%s%s" % [kind, "_hackcfg" if hack_on else ""]
	for i in rounds:
		for id: String in ids:
			var vals := sample(s.entry(id))
			s.values[id] = vals[(i + ids.find(id)) % vals.size()]
		if s.hack_id() != "":
			s.values["hack_config"] = HackCfg.CONFIG_HACK if hack_on else HackCfg.CONFIG_PORTAL
		var sent := s.for_client()
		var want := {}
		for id: String in ids:
			var e := s.entry(id)
			if e.group == "rules" or e.group == "convenience" or e.group == "cheats" or e.group == "root":
				want[id] = expected(s, id, s.values[id])
		if s.is_alone():
			for id in Settings.ALONE_HIDDEN:
				if want.has(id) and not offered(s, id) and not s.is_hidden(id) and not s.unavailable.has(id):
					want[id] = s.level_gets(id, s.values[id])
		if core == null:
			for id: String in want:
				var e := s.entry(id)
				var got: Variant = sent.rules.get(id) if e.group == "rules" else (sent.options.get(id) if e.group == "root" else sent.options.get(e.group, {}).get(id))
				if e.group == "rules" and not e.live:
					continue
				ok("sent_%s_%s_r%d" % [tag, id, i], got == want[id], "sent %s, offered=%s, expected %s" % [str(got), str(offered(s, id)), str(want[id])])
			continue
		ok("send_%s_r%d" % [tag, i], send(sent))
		var bad := client_differs(want, s)
		ok("client_%s_r%d" % [tag, i], bad.is_empty(), "the client reads another value for %s" % ", ".join(bad.map(func(k): return "%s (set %s, offered=%s, want %s)" % [k, str(s.values[k]), str(offered(s, k)), str(want[k])])))
	if s.is_alone() and core != null and not hack_on:
		alone_hidden_inert(g, kind, tag)


func alone_hidden_inert(g: Dictionary, kind: String, tag: String) -> void:
	var bad_alone: Array = []
	var rounds := 0
	var probe := fresh(g, kind)
	for id: String in Settings.ALONE_HIDDEN:
		rounds = maxi(rounds, sample(probe.entry(id)).size())
	for i in rounds:
		var s := fresh(g, kind)
		for id: String in Settings.ALONE_HIDDEN:
			var vals := sample(s.entry(id))
			s.values[id] = vals[i % vals.size()]
		var sent := s.for_client()
		if not send(sent):
			ok("alone_hidden_send_%s_r%d" % [tag, i], false, "the client refused the rules")
			continue
		if not lua("assert(not require('lib.runrec').easier(coop.client:_rules(), false))"):
			bad_alone.append(i)
	ok("alone_hidden_not_easier_%s" % tag, bad_alone.is_empty(), "rounds %s: a pair rule the alone screen never showed marks an alone run easier" % str(bad_alone))
	# the worst case by name: each easier pair rule alone at its easiest value
	var t := fresh(g, kind)
	t.values["exp_p1"] = 150
	t.values["exp_p2"] = 150
	t.values["exp_pair"] = 200
	t.values["money_loss"] = 0
	t.values["wipe"] = "retry"
	ok("alone_hidden_worst_case_sent_%s" % tag, send(t.for_client()), "the client refused the easiest pair rules")
	ok("alone_hidden_worst_case_%s" % tag, lua("local rr = require('lib.runrec'); local r = coop.client:_rules(); assert(r.exp_p1 == 150 and r.wipe == 'retry'); assert(not rr.easier(r, false) and rr.easier(r, true))"),
		"exp_p1 150, exp_p2 150, exp_pair 200, money_loss 0 and wipe retry kept in an alone slot must read as easier in a room only")


# Each profile the game offers, as a template for a new slot of this kind: every value it writes is a legal, slot-owned, offered value of this
# game, and the client plays it exactly
func profiles(g: Dictionary, kind: String) -> void:
	var probe := fresh(g, kind)
	for p in Profiles.available(true, probe.lacks):
		var s := fresh(g, kind)
		var t := Profiles.template(s, str(p.id))
		var hidden_alone: Array = []
		for id: String in t.values:
			var e := s.entry(id)
			var v: Variant = t.values[id]
			ok("profile_%s_%s_%s_legal" % [kind, p.id, id], not e.is_empty() and Settings.valid(e, v) and Settings.owner_of_entry(e) == Settings.OWNER_SLOT, str(v))
			ok("profile_%s_%s_%s_offered" % [kind, p.id, id], not s.is_hidden(id) and not s.unavailable.has(id), "the template writes an option this game does not offer")
			if s.is_alone() and Settings.ALONE_HIDDEN.has(id):
				hidden_alone.append(id)
			s.values[id] = v
		ok("profile_%s_%s_writes_no_alone_hidden" % [kind, p.id], hidden_alone.is_empty(), "the template writes %s, which an alone slot does not list" % ", ".join(hidden_alone))
		if core == null:
			continue
		var want := {}
		for id: String in t.values:
			if s.entry(id).group != "rules" or s.entry(id).live:
				want[id] = s.level_gets(id, t.values[id]) if offered(s, id) or Settings.ALONE_HIDDEN.has(id) else expected(s, id, t.values[id])
		ok("profile_%s_%s_send" % [kind, p.id], send(s.for_client()))
		var bad := client_differs(want, s)
		ok("profile_%s_%s_client" % [kind, p.id], bad.is_empty(), "the client reads another value for %s" % ", ".join(bad))


# A stored value that is not legal (a hand-edited sidecar or cfg, an older build's) is cleaned: the default, or a number snapped onto its grid;
# and an illegal value that reaches the client anyway is merged to rules.lua's default
func illegal_values(g: Dictionary) -> void:
	var s := fresh(g, Settings.KIND_TOGETHER)
	var bad := {}
	for e in s.catalog:
		if not e.live:
			continue
		match Settings.kind_of(e):
			"number":
				bad[e.id] = [e.max + e.step, e.min - e.step, "5", true, NAN, INF]
			"choice": # a wrong type too: Settings.valid compared it with == and stopped the script (fixed here)
				bad[e.id] = ["bogus", 1, true, 1.5].filter(func(c): return not Settings.valid(e, c))
			_:
				bad[e.id] = ["true", 1]
	for i in 6:
		var cfg := ConfigFile.new()
		for id: String in bad:
			var list: Array = bad[id]
			var sec: String = "personal" if s.is_portal_owned(id) else "settings"
			cfg.set_value(sec, id, list[i % list.size()])
		var r := fresh(g, Settings.KIND_TOGETHER)
		r.load_from(cfg)
		var dirty: Array = []
		for id: String in bad:
			if r.values[id] != r.entry(id).default:
				dirty.append("%s=%s" % [id, str(r.values[id])])
		ok("illegal_cleaned_to_default_r%d" % i, dirty.is_empty(), ", ".join(dirty))
	# off the grid but inside the range: snapped to the nearest step, never kept as typed
	var cfg2 := ConfigFile.new()
	var snaps := {}
	for e in s.catalog:
		if e.live and Settings.kind_of(e) == "number" and float(e.step) >= 2.0:
			cfg2.set_value("personal" if s.is_portal_owned(e.id) else "settings", e.id, e.min + e.step * 0.4)
			snaps[e.id] = Settings.clamp_number(e, e.min)
	var r2 := fresh(g, Settings.KIND_TOGETHER)
	r2.load_from(cfg2)
	for id: String in snaps:
		ok("off_grid_snapped_%s" % id, r2.values[id] == snaps[id] and Settings.valid(r2.entry(id), r2.values[id]), str(r2.values[id]))
	if core == null:
		return
	# straight to the client (a sender that is not this portal): every illegal value reads as rules.lua's default
	for i in 4:
		var raw := {}
		var want := {}
		for id: String in bad:
			var e := s.entry(id)
			var v: Variant = bad[id][i % bad[id].size()]
			if e.group != "rules" or (v is float and (is_nan(v) or is_inf(v))):
				continue
			raw[id] = v
			want[id] = e.default
		ok("raw_illegal_r%d_sent" % i, lua(Portal.rules_call(raw)))
		var diff := client_differs(want, s)
		ok("raw_illegal_r%d_client_default" % i, diff.is_empty(), "the client keeps an illegal value for %s" % ", ".join(diff))
	ok("raw_float_merged", lua(Portal.rules_call({"catch_mult": 150.5, "lives": 2.5})) and lua("local r = coop.client:_rules(); assert(r.catch_mult == 100 and r.lives == 0)"))


func hack_config(g: Dictionary) -> void:
	var s := fresh(g, Settings.KIND_TOGETHER)
	var h := s.hack_id()
	if h == "":
		s.values["hack_config"] = HackCfg.CONFIG_HACK
		s.values["hack_mode"] = "hardcore"
		s.values["hack_rnd"] = 3
		var sent := s.for_client()
		ok("hackcfg_keys_sent_default", sent.rules.hack_config == "portal" and sent.rules.hack_mode == "ask" and sent.rules.hack_rnd == -1, str([sent.rules.hack_config, sent.rules.hack_mode, sent.rules.hack_rnd]))
		if core != null:
			ok("hackcfg_client_reads_portal", lua(Portal.rules_call({"hack_config": "hack"})) and lua("assert(coop.client:_rules().hack_config == 'portal')"))
		return
	var cat_rules := {}
	for e in s.catalog:
		if e.group == "rules":
			cat_rules[e.id] = true
	s.values["hack_config"] = HackCfg.CONFIG_HACK
	var owned := {}
	for id in s.owned_ids():
		owned[id] = true
	if core != null:
		ok("hackcfg_owned_same_as_rules_lua", lua(("local R = require('lib.rules'); local O = {}; for _, k in ipairs(R.owned(%s)) do O[k] = true end;" +
			" local P = %s; local C = %s; for k in pairs(P) do assert(O[k], k) end; for k in pairs(O) do if C[k] then assert(P[k], k) end end") %
			[Portal.to_lua(h), Portal.to_lua(owned), Portal.to_lua(cat_rules)]), "hack_cfg.gd and rules.owned name different keys")
	s.values["hack_config"] = HackCfg.CONFIG_PORTAL
	var mine := {}
	for m in HackCfg.modes(h):
		mine[m[0]] = true
		s.values["hack_mode"] = m[0]
		var sent := s.for_client()
		ok("hackcfg_mode_%s_sent" % m[0], sent.rules.hack_mode == m[0], str(sent.rules.hack_mode))
		if core != null:
			ok("hackcfg_mode_%s_client" % m[0], send(sent) and lua("local r = coop.client:_rules(); local rnd = require('lib.randomizer'); assert(r.hack_mode == %s and rnd.cfg_mode(require('lib.rules').hack(), r.hack_mode))" % Portal.to_lua(m[0])))
	for other in HackCfg.ids():
		for m in HackCfg.modes(other):
			if mine.has(m[0]):
				continue
			s.values["hack_mode"] = m[0]
			var sent := s.for_client()
			ok("hackcfg_foreign_mode_%s_sent_ask" % m[0], sent.rules.hack_mode == HackCfg.MODE_ASK, "%s's mode went out on %s: %s" % [other, h, str(sent.rules.hack_mode)])
			if core != null:
				ok("hackcfg_foreign_mode_%s_client_cannot" % m[0], lua("assert(not require('lib.randomizer').cfg_mode(require('lib.rules').hack(), %s))" % Portal.to_lua(m[0])))
	s.values["hack_mode"] = HackCfg.MODE_ASK
	var top: int = s.entry("hack_rnd").max
	for mask in range(-1, top + 1):
		s.values["hack_rnd"] = mask
		var good := mask == -1 or HackCfg.rnd_mask_ok(h, mask)
		var sent := s.for_client()
		ok("hackcfg_rnd_%d_sent" % mask, sent.rules.hack_rnd == (mask if good else -1), "mask %d went out as %s" % [mask, str(sent.rules.hack_rnd)])
		if core != null and mask >= 0:
			ok("hackcfg_rnd_%d_same_rule" % mask, lua("assert(require('lib.randomizer').cfg_rnd_ok(require('lib.rules').hack(), %d) == %s)" % [mask, "true" if good else "false"]), "hack_cfg.gd rnd_mask_ok and randomizer.cfg_rnd_ok disagree")
	# hack configuration: the mode and the switches are the hack's own question's
	s.values["hack_config"] = HackCfg.CONFIG_HACK
	s.values["hack_mode"] = str(HackCfg.modes(h)[0][0])
	s.values["hack_rnd"] = 1
	var sent_h := s.for_client()
	ok("hackcfg_hack_mode_rnd_default", sent_h.rules.hack_mode == "ask" and sent_h.rules.hack_rnd == -1, str([sent_h.rules.hack_mode, sent_h.rules.hack_rnd]))


# The scopes a value lives in: two slots of each kind on a scratch store of this game, the device's [personal], the lobby, a started slot, and
# the pair (a guest's slot takes the host's shared values, never its own_* ones; the client keeps the guest's own_* over the host's rules)
func slots_and_pair(g: Dictionary, dir: String) -> void:
	var lib := RomLibrary.new()
	var base := dir.path_join(gid)
	lib.saves_dir = base.path_join("saves")
	lib.checkpoints_dir = base.path_join("checkpoints")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	var store := SlotStore.new(lib)
	var sha: String = g.rec.sha1
	var cfg := ConfigFile.new()
	var w := fresh(g, "")
	var A := {}
	var B := {}
	var P := {}
	for e in w.catalog:
		if Settings.owner_of_entry(e) == Settings.OWNER_PORTAL:
			P[e.id] = non_default(e)
		else:
			A[e.id] = non_default(e)
			B[e.id] = non_default(e, 1) if Settings.kind_of(e) != "bool" else e.default
	A["rnd_seed"] = 432
	B["rnd_seed"] = 123
	for id: String in A:
		w.set_value(id, A[id], "t") # the editor's path (a typed seed is the slot's own, not "random from the room")
	for id: String in P:
		w.set_value(id, P[id], "t")
	ok("slot1_bind", w.bind_slot(store, sha, 1, Settings.KIND_TOGETHER, cfg) == "")
	w.save_to(cfg)
	ok("slot2_bind", w.bind_slot(store, sha, 2, Settings.KIND_ALONE, cfg) == "")
	for id: String in B:
		w.set_value(id, B[id], "t")
	w.save_to(cfg)
	ok("slot1_rebind", w.bind_slot(store, sha, 1, Settings.KIND_TOGETHER, cfg) == "")
	var leak1 := A.keys().filter(func(id): return w.values[id] != A[id])
	ok("slot1_keeps_its_values", leak1.is_empty(), "differ: %s" % ", ".join(leak1.map(func(id): return "%s=%s (set %s)" % [id, str(w.values[id]), str(A[id])])))
	ok("slot1_personal_kept", P.keys().all(func(id): return w.values[id] == P[id]))
	ok("slot2_rebind", w.bind_slot(store, sha, 2, Settings.KIND_ALONE, cfg) == "")
	var leak2 := B.keys().filter(func(id): return w.values[id] != (w.entry(id).default if Settings.PAIR_ONLY.has(id) else B[id]))
	ok("slot2_keeps_its_values", leak2.is_empty(), "differ: %s" % ", ".join(leak2.map(func(id): return "%s=%s (set %s)" % [id, str(w.values[id]), str(B[id])])))
	ok("slot2_personal_kept", P.keys().all(func(id): return w.values[id] == P[id]))
	ok("slot2_alone_keeps_no_pair_only", not store.get_slot(sha, 2, cfg).settings.has("soul_link"))
	for n in [1, 2]:
		ok("slot%d_record_has_no_own" % n, store.get_slot(sha, n, cfg).settings.keys().all(func(k): return not str(k).begins_with("own_")))
	ok("personal_holds_own", P.keys().all(func(id): return cfg.get_value("personal", id) == P[id]))
	# the lobby: the device's view never shows or takes a slot's change
	ok("slot1_rebind_2", w.bind_slot(store, sha, 1, Settings.KIND_TOGETHER, cfg) == "")
	var changed := "catch_mult"
	w.values[changed] = 200 if A[changed] != 200 else 100
	w.save_to(cfg)
	w.unbind(cfg)
	ok("lobby_not_written_by_slot", cfg.get_value("settings", changed, null) == A[changed] and w.values[changed] == A[changed], str(cfg.get_value("settings", changed, null)))
	# the pair: host = slot 1, guest = a new together slot 3 with its own personal values
	var host := fresh(g, "")
	host.load_from(cfg)
	host.bind_slot(store, sha, 1, Settings.KIND_TOGETHER, cfg)
	var host_sent := host.for_client()
	var shared := {}
	for id: String in host_sent.rules:
		if host.is_shared(id):
			shared[id] = host_sent.rules[id]
	var guest := fresh(g, "")
	var Q := {}
	for id: String in P:
		Q[id] = guest.entry(id).default if P[id] != guest.entry(id).default else non_default(guest.entry(id))
		guest.values[id] = Q[id]
	var gcfg := ConfigFile.new()
	ok("guest_bind", guest.bind_slot(store, sha, 3, Settings.KIND_TOGETHER, gcfg) == "")
	guest.take_shared(shared)
	var not_taken := shared.keys().filter(func(id): return guest.owner_of(id) == Settings.OWNER_SLOT and not str(id).begins_with("own_") and guest.values[id] != Settings.new()._clean(guest.entry(id), shared[id]))
	ok("guest_takes_host_shared", not_taken.is_empty(), ", ".join(not_taken))
	ok("guest_keeps_own", Q.keys().all(func(id): return guest.values[id] == Q[id]))
	var alone_guest := fresh(g, "")
	ok("alone_guest_bind", alone_guest.bind_slot(store, sha, 4, Settings.KIND_ALONE, gcfg) == "")
	var before := alone_guest.values.duplicate()
	ok("alone_slot_takes_nothing", alone_guest.take_shared(shared).is_empty() and alone_guest.values == before)
	if core != null:
		var gs := guest.for_client()
		ok("pair_client_host_over_guest", lua(Portal.rules_call(gs.rules)) and lua(("local R = require('lib.rules'); local H = R.merge(%s); local o = R.over(coop.client.pair.rules, H);" +
			" for _, k in ipairs(R.SHARED) do assert(o[k] == H[k], k) end; local G = R.merge(coop.client.pair.rules);" +
			" for k in pairs(R.defaults) do if not R.is_shared(k) then assert(o[k] == G[k], k) end end") % Portal.to_lua(host_sent.rules)),
			"the guest's game does not play the host's shared rules over its own personal ones")
	# a started slot: no profile, no copy into it, no template change
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_path(sha, 1))
	var f := FileAccess.open(lib.checkpoints_path(sha, 1).path_join("cp1.state"), FileAccess.WRITE)
	f.store_string("x")
	f.close()
	ok("started_slot_has_game", lib.slot_has_game(sha, 1))
	ok("started_slot_refuses_profile", Profiles.seed_slot(store, fresh(g, Settings.KIND_TOGETHER), sha, 1, Settings.KIND_TOGETHER, "nuzlocke", cfg).get("error", "") == "has_game")
	ok("started_slot_refuses_copy", store.copy_settings(sha, 3, 1, cfg) == "has_game")
	var plan := Profiles.plan(host, Profiles.values_of(host, "nuzlocke"), func(e): return host.values[e.id], false, true, true)
	ok("started_slot_plan_changes_nothing", plan.changes.is_empty())
	_wipe(base)


# The lobby's own Settings (scope "portal") list only the device's values, the slot editor never lists them, on this game too
func lobby(g: Dictionary) -> void:
	var s := fresh(g, Settings.KIND_TOGETHER)
	for page in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS]:
		var home: Array = s.live_entries(page, Settings.OWNER_PORTAL).map(func(e): return e.id)
		var slot: Array = s.live_entries(page, Settings.OWNER_SLOT).map(func(e): return e.id)
		ok("lobby_%s_device_only" % page.to_lower(), home.all(func(id): return str(id).begins_with("own_")), ", ".join(home))
		ok("slot_%s_no_device_values" % page.to_lower(), slot.all(func(id): return not str(id).begins_with("own_")), ", ".join(slot))


func _wipe(path: String) -> void:
	for d in DirAccess.get_directories_at(path):
		_wipe(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)
