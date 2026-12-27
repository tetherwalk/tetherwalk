# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Settings := preload("res://settings.gd")
const OptionMeta := preload("res://option_meta.gd")
const OptionRow := preload("res://option_row.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const GameLanguage := preload("res://game_language.gd")
const LANG_ROMS := "user://check_reach_roms" # invented images only (see _tree)

# Ids no screen shows, each with its reason (an id that is neither reachable nor here fails the check)
const HIDDEN := {
	"ai_pair": "live is false: the catalog does not draw it (the opponents' AI level covers pair battles)",
	"rnd_start_moves": "live is false: the randomizer's key is not offered yet, the screen draws no row for it",
	"rnd_ban_moves": "live is false: the randomizer's key is not offered yet, the screen draws no row for it",
	"rnd_metronome": "live is false: the randomizer's key is not offered yet, the screen draws no row for it",
	"rnd_trades": "live is false: the randomizer's key is not offered yet, the screen draws no row for it",
	"rnd_tm_moves": "live is false: the randomizer's key is not offered yet, the screen draws no row for it",
	"rnd_statics": "live is false: the randomizer's key is not offered yet, the screen draws no row for it",
	"rnd_shops": "live is false: the randomizer's key is not offered yet, the screen draws no row for it",
}

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("REACH %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	await _run()
	print("REACH done failed=%d" % failed)
	quit(failed)


func _run() -> void:
	var keys := OptionMeta.catalog_keys()
	var missing := []
	for k in keys:
		if not OptionMeta.has(k):
			missing.append(k)
	ok("every_catalog_id_has_meta", missing.is_empty(), str(missing))
	var orphans := []
	for k in OptionMeta.META:
		if not keys.has(k):
			orphans.append(k)
	ok("every_meta_id_exists", orphans.is_empty(), str(orphans))
	var bad := []
	for k in OptionMeta.META:
		var m: Dictionary = OptionMeta.META[k]
		if not OptionMeta.CATEGORIES.has(m.category) or not OptionMeta.LEVELS.has(m.level):
			bad.append(k)
	ok("meta_values_are_known", bad.is_empty(), str(bad))
	var dup := {}
	for k in keys:
		dup[k] = dup.get(k, 0) + 1
	ok("no_duplicate_keys", dup.values().all(func(n): return n == 1), str(dup.keys().filter(func(k): return dup[k] > 1)))

	# the stepper: a number that is off at min and otherwise at least on_min goes from the lowest "on" step to off
	var leash: Dictionary = {}
	for e in Settings.CATALOG:
		if e.get("id", "") == "leash_tiles":
			leash = e
	ok("leash_entry_found", not leash.is_empty())
	var got: Array = []
	var spec := {"id": "leash_tiles", "kind": "number", "label": "Leash", "default": leash.default, "min": leash.min, "max": leash.max, "step": leash.step,
		"on_min": leash.on_min, "clamp": func(v: Variant) -> Variant: return Settings.clamp_number(leash, v), "commit": func(v: Variant): got.append(v)}
	var h: Dictionary = OptionRow.build(spec)
	root.add_child(h.node) # a Range emits value_changed only inside the tree, once it has had a frame
	await process_frame
	var minus: Button = h.node.find_child("minus_leash_tiles", true, false)
	var plus: Button = h.node.find_child("plus_leash_tiles", true, false)
	h.show.call(2)
	minus.pressed.emit()
	ok("leash_minus_at_2_goes_to_0", got.size() > 0 and got.back() == 0 and h.ctl.value == 0.0, str(got))
	h.show.call(3)
	got.clear()
	minus.pressed.emit()
	ok("leash_minus_at_3_goes_to_2", got.size() > 0 and got.back() == 2, str(got))
	h.show.call(0)
	got.clear()
	plus.pressed.emit()
	ok("leash_plus_at_0_goes_on", got.size() > 0 and got.back() >= leash.on_min, str(got))
	h.show.call(0)
	got.clear()
	minus.pressed.emit()
	ok("leash_minus_at_0_stays_off", got.is_empty() or got.back() == 0, str(got))
	# no other number has an "off" below its minimum
	var others := []
	for e in Settings.CATALOG:
		if e.get("kind", "") == "number" and e.has("on_min") and e.id != "leash_tiles":
			others.append(e.id)
	ok("only_the_leash_has_on_min", others.is_empty(), str(others))
	h.node.free()
	await _tree()


# Every node under `n` that carries an opt_id, wherever it is (a hidden card counts: the level hides it, it is still on a page)
func _ids(n: Node, into: Dictionary) -> void:
	if n.has_meta("opt_id"):
		into[str(n.get_meta("opt_id"))] = n
	for c in n.get_children():
		if not c.is_queued_for_deletion():
			_ids(c, into)


# How many results of the search page (not on their way out) have a name that starts with `prefix`
func _results(sc: Control, prefix: String) -> int:
	var k := 0
	for c in sc.tabs.get_child(sc.search_page).get_child(0).get_children():
		if not c.is_queued_for_deletion() and str(c.name).begins_with(prefix):
			k += 1
	return k


func _screen(m: Node, scope: String, in_game: bool, size := Vector2(1280, 720), st: Settings = null, parent: Node = null, game_sha1 := "") -> Control:
	var cfg := ConfigFile.new()
	var sc := SettingsScreen.new()
	if game_sha1 != "":
		sc.game_lib = m.library
		sc.game_sha1 = game_sha1
	sc.scope = scope
	sc.save_slot = 1 if scope == SettingsScreen.SCOPE_SAVE else 0
	sc.slot_started = scope == SettingsScreen.SCOPE_SAVE
	sc.save_choices = [{"slot": 1, "title": "Game 1"}]
	sc.setup(st if st != null else m.settings, cfg, "user://reach_check.cfg", {}, in_game, m.touch_prefs, m.gamepad, m.partner_prefs, m.overlay_prefs, m.extras_prefs, m.sound_prefs)
	sc.set_anchors_preset(Control.PRESET_TOP_LEFT)
	sc.size = size
	(parent if parent != null else m).add_child(sc)
	return sc


func _tree() -> void:
	OS.set_environment("COOP_PORTAL_ROMS", LANG_ROMS)
	var m = load("res://main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	# the Game language card exists only for an original game the library also holds in another language: two invented headers
	# stand for such a pair
	var records_was: Array = GameLanguage.records
	var pair := {"a".repeat(40): "BPEE", "b".repeat(40): "BPES"}
	GameLanguage.records = pair.keys().map(func(h: String) -> Dictionary: return {"code": pair[h], "revision": 0, "sha1": h})
	DirAccess.make_dir_recursive_absolute(m.library.dir)
	for h: String in pair:
		var data := PackedByteArray()
		data.resize(0x200)
		for i in 4:
			data[0xAC + i] = str(pair[h]).unicode_at(i)
		var f := FileAccess.open(m.library.rom_path(h), FileAccess.WRITE)
		f.store_buffer(data)
		f.close()
	m.settings.cheats_activated = true # the Cheats rows are only drawn once the profile has them on
	var exposed := OptionMeta.catalog_keys()
	# a hack game that offers the mod's randomizer (rr41): its rnd_* rows and the hack card exist only there
	var hs := Settings.new()
	hs.slot = 1
	hs.lacks = []
	hs.scopes = Settings.scope_of("BPRE", "rr41")
	hs.values["rnd_ours"] = "on"
	hs.cheats_activated = true
	var beta_was: bool = preload("res://beta_scope.gd").active
	preload("res://beta_scope.gd").active = false # the public beta hides the mod's randomizer; the full build shows it
	var obs: Node = preload("res://obs_control.gd").instance
	if obs != null:
		obs.set_enabled(true) # the camera row exists only while the OBS view is on
		obs.set_pokelink(true) # and the two theme drop-downs only with Pokélink themes on
	var entries := {"lobby": [SettingsScreen.SCOPE_LOBBY, false, null], "save": [SettingsScreen.SCOPE_SAVE, false, null], "game": [SettingsScreen.SCOPE_GAME, true, null],
		"save_rr41": [SettingsScreen.SCOPE_SAVE, false, hs],
		"two_languages": [SettingsScreen.SCOPE_LOBBY, false, null, pair.keys()[0]]}
	var reached := {} # id -> the first entry point that shows it
	var counts := {}
	for name in entries:
		var sc := _screen(m, entries[name][0], entries[name][1], Vector2(1280, 720), entries[name][2], null,
			entries[name][3] if entries[name].size() > 3 else "")
		await process_frame
		sc.set_level("advanced")
		await process_frame
		var found := {}
		_ids(sc, found)
		var absent := 0
		for k in exposed:
			if found.has(k):
				if not reached.has(k):
					reached[k] = name
			else:
				absent += 1
		counts[name] = exposed.size() - absent
		var stale := []
		for k in HIDDEN:
			if found.has(k):
				stale.append(k)
		ok("hidden_list_is_not_stale_" + name, stale.is_empty(), "shown but listed as hidden: " + str(stale))
		sc.queue_free()
		await process_frame
	preload("res://beta_scope.gd").active = beta_was
	if obs != null:
		obs.set_pokelink(false)
		obs.set_enabled(false)
	for h: String in pair:
		DirAccess.remove_absolute(m.library.rom_path(h))
	DirAccess.remove_absolute(m.library.dir)
	GameLanguage.records = records_was
	var lost := []
	var hidden_n := 0
	for k in exposed:
		if reached.has(k):
			continue
		if HIDDEN.has(k):
			hidden_n += 1
		else:
			lost.append(k)
	ok("advanced_reaches_every_id_or_is_hidden", lost.is_empty(), str(lost))
	counts["hidden"] = hidden_n
	print("REACH ids shown per entry point (of %d) and hidden: %s" % [exposed.size(), str(counts)])
	# levels: each one shows a subset of the next, and the basic one is not empty
	var sc2 := _screen(m, SettingsScreen.SCOPE_GAME, true)
	await process_frame
	var visible_n := {}
	for lv in OptionMeta.LEVELS:
		sc2.set_level(lv)
		await process_frame
		var f := {}
		_ids(sc2, f)
		var n := 0
		for k in f:
			if f[k] is Control and f[k].visible and not (k.begins_with("ui/settings_level")):
				n += 1
		visible_n[lv] = n
	ok("levels_grow", visible_n.basic > 0 and visible_n.basic <= visible_n.advanced and visible_n.advanced > 0, str(visible_n))
	# search: a hit leads to its option, nonsense finds none
	sc2.set_level("advanced")
	sc2.search_field.text = "leash"
	sc2.search_field.text_changed.emit("leash")
	await process_frame
	var hits := _results(sc2, "hit_")
	ok("search_has_hits", hits > 0 and _results(sc2, "no_match") == 0, str(hits))
	sc2.search_field.text = "zzzqqq"
	sc2.search_field.text_changed.emit("zzzqqq")
	await process_frame
	ok("search_none_says_so", _results(sc2, "no_match") == 1 and _results(sc2, "hit_") == 0)
	sc2.queue_free()
	await process_frame
	# layouts: compact 360 px wide and wide 1920 px, from the lobby (the size class follows the view the screen sits in)
	for w in [360, 1920]:
		var vp := SubViewport.new()
		vp.size = Vector2i(w, 640)
		root.add_child(vp)
		var sc3 := _screen(m, SettingsScreen.SCOPE_LOBBY, false, Vector2(w, 640), null, vp)
		sc3.set_anchors_preset(Control.PRESET_FULL_RECT)
		for i in 5:
			await process_frame
		var compact: bool = w < 600
		ok("layout_%d_fits" % w, sc3.get_combined_minimum_size().x <= w, str(sc3.get_combined_minimum_size()))
		ok("layout_%d_rail" % w, sc3.rail.is_visible_in_tree() == not compact, "")
		ok("layout_%d_category_list" % w, sc3.cat_scroll.is_visible_in_tree() == compact, "")
		vp.queue_free()
		await process_frame
	m.queue_free()
