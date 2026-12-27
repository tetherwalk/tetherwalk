# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const Portal := preload("res://portal.gd")
const Settings := preload("res://settings.gd")
const RomHacks := preload("res://rom_hacks.gd")
const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")

var failed := 0
var checks := 0
var core: Object = null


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
		print("AUD %s=FAIL %s" % [name, detail])


# the values worth sending for an option: every choice; a number's minimum, maximum and every second step between; a bool's two
func values_of(e: Dictionary) -> Array:
	match Settings.kind_of(e):
		"choice":
			return e.values.map(func(p): return p[0])
		"number":
			var out := []
			var v: float = e.min
			var i := 0
			while v <= float(e.max) + 0.0001:
				if i % 2 == 0 or v + e.step > float(e.max):
					out.append(int(v) if is_equal_approx(v, round(v)) else v)
				v += e.step
				i += 1
			return out
	return [false, true]


# The client's value of rule k as a Lua expression, asserted equal to the value sent (the Lua side runs rules.merge inside _rules)
func client_has_rule(k: String, v: Variant) -> bool:
	return core.run_lua("assert(coop.client:_rules().%s == %s)" % [k, Portal.to_lua(v)])


func run(a: Dictionary) -> int:
	if not ClassDB.class_exists("MgbaCore"):
		print("AUD error=the MgbaCore extension is not loaded")
		return 1
	core = ClassDB.instantiate("MgbaCore")
	if not core.load_rom(a.get("rom", ""), a.get("save", "")) or not core.load_script(Portal.lua_main()):
		print("AUD error=the game or the Lua client did not load")
		return 1
	for i in 5:
		core.run_frame()
	var s := Settings.new()
	s.cheats_activated = true # the typed confirmation done: the cheats go out
	var rows := 0
	var rule_ids: Array = []
	for e in s.catalog:
		var in_scope: bool = e.page != Settings.PAGE_COMMON or ["A", "B", "C", "D", "E", "F", "G", "H"].has(e.section)
		if not e.live or not in_scope:
			continue
		rows += 1
		for v in values_of(e):
			s.values[e.id] = v
			var sent: Dictionary = s.for_client()
			match e.group:
				"rules":
					ok("rule_%s_catalog_value_is_legal" % e.id, Settings.valid(e, v), str(v))
					ok("rules_call_%s_%s" % [e.id, str(v)], core.run_lua(Portal.rules_call(sent.rules)))
					var want: Variant = Settings.HIDDEN_AS.get(e.id, e.default) if s.is_hidden(e.id) else s.level_gets(e.id, v)
					ok("client_rule_%s_%s" % [e.id, str(v)], sent.rules.get(e.id) == want and client_has_rule(e.id, want), "sent %s, the client reads another value" % str(sent.rules.get(e.id)))
				"convenience", "cheats":
					ok("options_call_%s_%s" % [e.id, str(v)], core.run_lua(Portal.options_call(sent.options)))
					var table: String = "convenience" if e.group == "convenience" else "cheats"
					var rk: String = {"repel": "conv_repel", "heal": "conv_heal", "pc": "conv_pc", "candies": "conv_candies", "rare_candies": "cheat_candies", "flee": "cheat_flee"}.get(e.id, "")
					if rk != "":
						ok("client_plan_%s_%s" % [e.id, str(v)], core.run_lua("assert(package.loaded['lib.options'].plan(coop.client.options).rules.%s == %s)" % [rk, str(v)]))
					else:
						ok("client_option_%s_%s" % [e.id, str(v)], core.run_lua("assert(coop.client.options.%s.%s == %s)" % [table, e.id, Portal.to_lua(v)]))
		s.values[e.id] = e.default
		if e.group == "rules":
			rule_ids.append(e.id)
	print("AUD rows=%d" % rows)
	# the cheats stay out of the table until the typed confirmation
	s.cheats_activated = false
	for e in s.catalog:
		if e.group == "cheats" and e.live:
			s.values[e.id] = true
	ok("cheats_not_sent_before_confirmation", s.for_client().options.cheats.is_empty())
	for e in s.catalog:
		s.values[e.id] = e.default
	# the records the testers play: an option the record lacks is hidden and goes out as its default
	for h in RomHacks.HACKS:
		var lacks: Array = h.get("lacks", [])
		var t := Settings.new()
		t.lacks = lacks
		t.scopes = Settings.scope_of(str(h.get("code", "")), str(h.id)) # A lacked option with a reason stays on the screen, explained
		var shown := {}
		for p in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS, Settings.PAGE_MYGAME]:
			for e in t.live_entries(p):
				shown[e.id] = true
		for id in lacks:
			t.values[id] = _non_default(t, id)
		var out: Dictionary = t.for_client()
		for id in lacks:
			var e := t.entry(id)
			if e.is_empty():
				continue # a lacks id the catalog does not know (candy_cap): nothing to hide
			var want_listed: bool = t.is_listed(id) if Settings.is_rnd(id) else t.why(id) != ""
			ok("%s_%s_hidden_or_explained" % [h.id, id], shown.has(id) == want_listed)
			if e.group == "rules" and e.live:
				var as_sent: Variant = Settings.HIDDEN_AS.get(id, e.default)
				ok("%s_%s_sent_as_default" % [h.id, id], out.rules.get(id) == as_sent, "%s sent instead of %s" % [str(out.rules.get(id)), str(as_sent)])
			elif e.group == "rules":
				ok("%s_%s_not_sent" % [h.id, id], not out.rules.has(id), "a hidden entry went out: %s" % str(out.rules.get(id))) # the client keeps rules.lua's default (below)
		for row in Settings.NEEDS:
			var needed: String = Settings.NEEDS[row]
			t.values[row] = _non_default(t, row)
			var sent: Dictionary = t.for_client()
			var want_hidden: bool = lacks.has(needed)
			ok("%s_%s_%s_with_%s" % [h.id, row, "explained" if want_hidden else "shown", needed], shown.has(row) != (want_hidden and t.why(row) == ""))
			ok("%s_%s_sent_%s" % [h.id, row, "as_default" if want_hidden else "as_set"], (sent.options.convenience.get(row) == t.entry(row).default) == want_hidden)
	var hidden: Array = []
	for e in s.catalog:
		if not e.live:
			hidden.append(e)
	# 26 landed hidden; made ai_level and the 7 ai_cat_* live, later phases flipped more (9 are left). A phase that flips more lowers this floor in its own commit
	ok("f0_hidden_entries_landed", hidden.size() >= 9, str(hidden.size()))
	var records: Array = [{"id": "original", "lacks": []}]
	records.append_array(RomHacks.HACKS)
	for h in records:
		var f := Settings.new()
		f.lacks = h.get("lacks", [])
		f.scopes = Settings.scope_of(str(h.get("code", "")), str(h.id) if h.id != "original" else "")
		for e in hidden:
			f.values[e.id] = _non_default(f, e.id)
		var shown := {}
		for p in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS, Settings.PAGE_MYGAME]:
			for e in f.live_entries(p):
				shown[e.id] = true
			for sec in f.sections_of(p):
				for e in sec.entries:
					shown[e.id] = true
		var out: Dictionary = f.for_client()
		ok("f0_%s_rules_call" % h.id, core.run_lua(Portal.rules_call(out.rules)))
		for e in hidden:
			ok("f0_%s_%s_hidden" % [h.id, e.id], not shown.has(e.id))
			ok("f0_%s_%s_not_sent" % [h.id, e.id], not out.rules.has(e.id) and not out.options.convenience.has(e.id) and not out.options.has(e.id))
			ok("f0_%s_%s_client_default" % [h.id, e.id], client_has_rule(e.id, e.default), "the client does not play the catalog default %s" % str(e.default))
	for e in hidden:
		for v in values_of(e):
			ok("f0_%s_%s_valid_in_rules_lua" % [e.id, str(v)], core.run_lua("assert(require('lib.rules').valid(%s, %s))" % [Portal.to_lua(e.id), Portal.to_lua(v)]))
	for e in s.catalog:
		for p in e.get("values_later", []):
			ok("f0_%s_%s_later_not_offered" % [e.id, p[0]], e.live and not values_of(e).has(p[0]) and not Settings.valid(e, p[0]))
			ok("f0_%s_%s_later_not_valid_in_rules_lua" % [e.id, p[0]], core.run_lua("assert(not require('lib.rules').valid(%s, %s))" % [Portal.to_lua(e.id), Portal.to_lua(p[0])]))
	for h in RomHacks.HACKS:
		if not ["rr41"].has(h.id):
			continue
		var u := Settings.new()
		u.unavailable = Settings.unavailable_for(str(h.code), true, str(h.id))
		u.values["siblings"] = "mixed"
		if Settings.SIBLINGS_OK.has(str(h.id)):
			ok("%s_siblings_offered_sent_as_set" % h.id, not u.unavailable.has("siblings") and u.for_client().rules.get("siblings") == "mixed", str(u.for_client().rules.get("siblings")))
		else:
			ok("%s_siblings_unavailable_sent_as_default" % h.id, u.unavailable.has("siblings") and u.for_client().rules.get("siblings") == "same", str(u.for_client().rules.get("siblings")))
	# Fairy as a player's type exists on Radical Red alone: listed and sent there, neither on any other game
	for scope in [["rr41", "frlg"], ["emerald"], ["frlg", "frlg_game"]]:
		var fy := Settings.new()
		fy.scopes = scope
		fy.values["mono_p1"] = "fairy"
		var has: bool = scope.has("rr41")
		ok("fairy_%s_listed" % scope[0], fy.offered_values(fy.entry("mono_p1")).any(func(p): return p[0] == "fairy") == has)
		ok("fairy_%s_sent" % scope[0], fy.for_client().rules.get("mono_p1") == ("fairy" if has else "any"), str(fy.for_client().rules.get("mono_p1")))
	var owners := {}
	for e in s.catalog:
		owners[e.get("owner", "")] = int(owners.get(e.get("owner", ""), 0)) + 1
		ok("g2_%s_owner" % e.id, e.get("owner", "") == (Settings.OWNER_PORTAL if e.id.begins_with("own_") else Settings.OWNER_SLOT))
	ok("g2_owner_counts", owners.get("slot", 0) == 127 and owners.get("portal", 0) == 10, str(owners))
	var g2_dir := "user://g2_audit_slots"
	var lib := RomLibrary.new()
	lib.saves_dir = g2_dir.path_join("saves")
	lib.checkpoints_dir = g2_dir.path_join("checkpoints")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	var store := SlotStore.new(lib)
	var g2_sha := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
	var g2_cfg := ConfigFile.new()
	var w := Settings.new()
	w.cheats_activated = true
	for e in w.catalog:
		w.values[e.id] = _non_default(w, e.id)
	w.values["rnd_seed"] = 12345
	ok("g2_bind_new_slot", w.bind_slot(store, g2_sha, 3, "together", g2_cfg) == "")
	w.save_to(g2_cfg)
	var r := Settings.new()
	r.cheats_activated = true
	r.load_from(g2_cfg)
	r.bind_slot(store, g2_sha, 3, "together", g2_cfg)
	var sent_w: Dictionary = w.for_client()
	var sent_r: Dictionary = r.for_client()
	ok("g2_record_roundtrip_for_client", sent_w == sent_r, "the record changed what is sent")
	for id in r.slot_ids():
		ok("g2_record_value_%s" % id, r.values[id] == w.values[id], "%s -> %s" % [str(w.values[id]), str(r.values[id])])
	ok("g2_rules_call_from_record", core.run_lua(Portal.rules_call(sent_r.rules)))
	for e in r.catalog:
		if e.group == "rules" and e.live and Settings.owner_of_entry(e) == Settings.OWNER_SLOT:
			ok("g2_client_rule_from_record_%s" % e.id, client_has_rule(e.id, sent_r.rules[e.id]), "sent %s" % str(sent_r.rules[e.id]))
	ok("g2_record_has_no_own", store.get_slot(g2_sha, 3, g2_cfg).settings.keys().all(func(k): return not str(k).begins_with("own_")))
	ok("g2_personal_has_own", Settings.new().portal_ids().all(func(id): return g2_cfg.has_section_key("personal", id)))
	var dir_wipe := func(d: String):
		for f in DirAccess.get_files_at(d):
			DirAccess.remove_absolute(d.path_join(f))
	dir_wipe.call(lib.saves_dir)
	DirAccess.remove_absolute(lib.saves_dir)
	DirAccess.remove_absolute(g2_dir)
	for h in RomHacks.HACKS:
		var t := Settings.new()
		t.lacks = h.get("lacks", [])
		t.scopes = Settings.scope_of(str(h.get("code", "")), str(h.id))
		t.game_name = str(h.get("name", h.id))
		var table: Dictionary = t.support_table()
		for id in t.lacks:
			if t.entry(id).is_empty() or not t.entry(id).live:
				continue
			ok("g2_%s_%s_not_supported" % [h.id, id], table.has(id) and not table[id].supported and table[id].kind == "lacks" and table[id].by == t.game_name)
		for row in Settings.NEEDS:
			if t.lacks.has(Settings.NEEDS[row]) and not t.lacks.has(row):
				ok("g2_%s_%s_needs" % [h.id, row], not table[row].supported and table[row].kind == "needs")
		for id in table:
			if not table[id].supported:
				continue
			ok("g2_%s_%s_supported_has_no_reason" % [h.id, id], table[id].why == "" and table[id].template == "")
		for id in t.unsupported_ids():
			ok("g2_%s_%s_unsupported_is_explained" % [h.id, id], table[id].kind != "" and (table[id].why != "" or ["lacks", "needs", "not_offered"].has(table[id].kind)), str(table[id]))
	print("AUD done checks=%d failed=%d" % [checks, failed])
	return 1 if failed > 0 else 0


func _non_default(s: Settings, id: String) -> Variant:
	var e := s.entry(id)
	if e.is_empty():
		return null
	for v in values_of(e):
		if v != e.default:
			return v
	return e.default
