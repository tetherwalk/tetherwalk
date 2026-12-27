# SPDX-License-Identifier: GPL-3.0-or-later

# The three chosen starters (starter_1..3): the species names read from the player's own ROM, the settings entries, the picker (search,
# choose, repeats, keyboard), a guest, the started game and a hack that lacks them. Reads bpee.gba, bpre.gba and bpge.gba
# in COOP_ROMS; without it, files made up here. Prints "PICK name=ok|FAIL detail" and "PICK done failed=N"; COOP_PORTAL_CFG = a scratch cfg.
extends SceneTree

const Settings := preload("res://settings.gd")
const SettingsScreen := preload("res://settings_screen.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const OptionMeta := preload("res://option_meta.gd")
const Profiles := preload("res://profiles.gd")
const RomHacks := preload("res://rom_hacks.gd")
const SpeciesNames := preload("res://species_names.gd")
const SpeciesPicker := preload("res://species_picker.gd")
const Lang := preload("res://lang.gd")

const IDS := ["starter_1", "starter_2", "starter_3"]

var failed := 0
var roms := ""


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("PICK %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Lang.set_code("en")
	roms = OS.get_environment("COOP_ROMS")
	if roms == "":
		roms = _made_up()
	_names()
	_entries()
	await _picking()
	await _guest_and_lacks()
	await _on_a_phone()
	await _with_a_pad()
	print("PICK done failed=%d" % failed)
	quit(1 if failed else 0)


## Files with only the two tables the app reads, where the ROM has them: enough to check everything without a ROM
func _made_up() -> String:
	var dir := OS.get_user_data_dir().path_join("made-up-roms")
	DirAccess.make_dir_recursive_absolute(dir)
	var known := {1: "BULBASAUR", 4: "CHARMANDER", 7: "SQUIRTLE", 71: "VICTREEBEL", 246: "LARVITAR", 252: "TREECKO", 255: "TORCHIC", 258: "MUDKIP", 386: "DEOXYS"}
	for game in ["bpee", "bpre", "bpge"]:
		var names := PackedByteArray()
		var dex := PackedByteArray()
		names.resize(SpeciesNames.NAME_BYTES)
		names.fill(0xff)
		dex.resize(SpeciesNames.SPECIES * 2)
		for s in range(1, SpeciesNames.SPECIES + 1):
			var one := PackedByteArray()
			for c in str(known.get(s, "MON%s%s%s" % [char(65 + s / 100), char(65 + s / 10 % 10), char(65 + s % 10)])).to_ascii_buffer():
				one.append(c - 65 + 0xbb)
			while one.size() < SpeciesNames.NAME_BYTES:
				one.append(0xff)
			names.append_array(one)
			dex.encode_u16((s - 1) * 2, s if s <= SpeciesNames.LAST else 0)
		var at: Array = SpeciesNames.Offsets.GAMES[game]
		var f := FileAccess.open(dir.path_join(game + ".gba"), FileAccess.WRITE)
		f.seek(at[0])
		f.store_buffer(names)
		f.seek(at[1])
		f.store_buffer(dex)
		f.close()
	return dir


func _rom(game: String) -> String:
	return roms.path_join(game + ".gba")


func _names() -> void:
	for game in ["bpee", "bpre", "bpge"]:
		var list := SpeciesNames.read(_rom(game), game)
		ok("names_%s" % game, list.size() == 387 and list[1] == "BULBASAUR" and list[4] == "CHARMANDER" and list[252] == "TREECKO" and list[255] == "TORCHIC"
			and list[386] == "DEOXYS" and not list.slice(1).has(""), str(list.slice(0, 6)))
	ok("names_cached", is_same(SpeciesNames.read(_rom("bpee"), "bpee"), SpeciesNames.read(_rom("bpee"), "bpee")))
	var short := OS.get_user_data_dir().path_join("short.gba")
	DirAccess.make_dir_recursive_absolute(short.get_base_dir())
	var f := FileAccess.open(short, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([1, 2, 3]))
	f.close()
	ok("short_file_shows_the_number", SpeciesNames.title(short, "bpee", 252) == "No. 252", SpeciesNames.title(short, "bpee", 252))
	ok("no_file_shows_the_number", SpeciesNames.title("", "bpee", 252) == "No. 252" and SpeciesNames.title(_rom("nothing"), "bpee", 1) == "No. 1")
	ok("unknown_game_shows_the_number", SpeciesNames.title(_rom("bpee"), "rr41", 252) == "No. 252")
	ok("title_from_the_rom", SpeciesNames.title(_rom("bpre"), "bpre", 7) == "SQUIRTLE")
	ok("game_of_a_record", SpeciesNames.game_of({"code": "BPRE", "revision": 1}) == "bpre1" and SpeciesNames.game_of({"code": "BPEE"}) == "bpee"
		and SpeciesNames.game_of({}) == "")


func _settings(game := "bpee") -> Settings:
	var s := Settings.new()
	s.rom_file = _rom(game)
	s.rom_game = game
	return s


func _entries() -> void:
	var s := _settings()
	for i in IDS.size():
		var id: String = IDS[i]
		var e := s.entry(id)
		ok(id + "_entry", not e.is_empty() and e.default == 0 and e.min == 0 and e.max == 386 and e.shared and e.owner == "slot" and e.section == "L"
			and e.group == "rules" and e.live and e.label == ["First starter", "Second starter", "Third starter"][i], str(e))
		ok(id + "_meta", OptionMeta.META.get(id, {}).get("level") == "advanced" and OptionMeta.META.get(id, {}).get("category") == "Rules")
		if e.is_empty():
			return
	ok("sent_default", s.for_client().rules.get("starter_1") == 0)
	s.set_value("starter_1", 252, "")
	ok("sent_value", s.for_client().rules.get("starter_1") == 252)
	ok("value_text", s.value_text("starter_1", 252) == "TREECKO" and s.value_text("starter_2", 0) == "Game's own", s.value_text("starter_1", 252))
	ok("junk_is_the_default", s._clean(s.entry("starter_1"), 400) == 0 and s._clean(s.entry("starter_1"), "x") == 0)
	var cfg := ConfigFile.new()
	s.save_to(cfg)
	var back := Settings.new()
	back.load_from(cfg)
	ok("stored", back.values.starter_1 == 252)
	var shown := func(e: Dictionary) -> Variant: return s.values[e.id]
	var locked: Dictionary = Profiles.plan_import(s, {"common": {"starter_2": 4}}, shown, true, false)
	ok("fixed_after_the_start", not locked.changes.any(func(c): return str(c.id).begins_with("starter_")) and locked.skipped.any(func(c): return c.id == "starter_2"), str(locked.skipped))
	var open: Dictionary = Profiles.plan_import(s, {"common": {"starter_2": 4}}, shown, false, false)
	ok("imported_before_the_start", open.changes.any(func(c): return c.id == "starter_2"), str(open.changes))
	var original: Dictionary = Profiles.plan(s, Profiles.values_of(s, "original"), shown, false, false)
	ok("original_profile_empties_the_box", original.changes.any(func(c): return c.id == "starter_1"), str(original.changes))
	var r := _settings()
	r.sha1 = ""
	r.lacks = RomHacks.HACKS[0].lacks
	r.scopes = Settings.scope_of("BPRE", "rr41")
	r.values.starter_1 = 252
	ok("rr41_sends_the_default", r.for_client().rules.starter_1 == 0)
	ok("rr41_says_why", IDS.all(func(id): return r.why(id) != "" and r.is_listed(id)), r.why("starter_1"))


func _screen(s: Settings, in_game := false, view := {}) -> Node:
	var sc := SettingsScreen.new()
	root.add_child(sc)
	sc.setup(s, ConfigFile.new(), "user://check_starter.cfg", view, in_game)
	sc.set_level("advanced")
	await process_frame
	return sc


func _row(sc: Node, id: String) -> Button:
	return sc.find_child("ctl_" + id, true, false) as Button


func _open(sc: Node, id: String) -> Control:
	_row(sc, id).pressed.emit()
	for i in 3:
		await process_frame
	return ChoiceDialog.current()


func _item(d: Control, nat: int) -> Button:
	return d.find_child("sp_%d" % nat, true, false) as Button


func _visible_items(d: Control) -> Array:
	return d.find_children("sp_*", "Button", true, false).filter(func(b): return b.visible).map(func(b): return str(b.name))


func _search(d: Control, text: String) -> void:
	var box := d.find_child("species_search", true, false) as LineEdit
	box.text = text
	box.text_changed.emit(text)


func _key(action: String) -> void:
	for down in [true, false]:
		var e := InputEventAction.new()
		e.action = action
		e.pressed = down
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await process_frame


func _picking() -> void:
	var s := _settings()
	var sc: Node = await _screen(s)
	ok("row_is_a_button", _row(sc, "starter_1") != null and _row(sc, "starter_1").text == "Game's own")
	if _row(sc, "starter_1") == null:
		return
	var d: Control = await _open(sc, "starter_1")
	ok("picker_opens", d != null and d.name == "species_picker")
	var names := _visible_items(d)
	ok("list_in_dex_order_from_the_games_own", names.size() == 387 and names[0] == "sp_0" and names[1] == "sp_1" and names[386] == "sp_386", str(names.size()))
	ok("item_says_number_and_name", _item(d, 252).text.contains("TREECKO") and _item(d, 252).text.contains("252"), _item(d, 252).text)
	_search(d, "Trée")
	ok("search_ignores_case_and_accents", _visible_items(d) == ["sp_71", "sp_252"], str(_visible_items(d)))
	_search(d, "252")
	ok("search_finds_a_number", _visible_items(d) == ["sp_252"], str(_visible_items(d)))
	_search(d, "zzz")
	ok("nothing_found_says_so", _visible_items(d).is_empty() and (d.find_child("species_none", true, false) as Control).visible)
	_search(d, "")
	ok("search_cleared", _visible_items(d).size() == 387)
	_item(d, 252).pressed.emit()
	for i in 3:
		await process_frame
	ok("chosen", s.values.starter_1 == 252 and ChoiceDialog.current() == null and _row(sc, "starter_1").text == "TREECKO", str(s.values.starter_1))
	d = await _open(sc, "starter_2")
	ok("repeat_cannot_be_chosen", _item(d, 252).disabled and _item(d, 252).text.contains("first ball"), _item(d, 252).text)
	ok("others_can", not _item(d, 255).disabled and not _item(d, 0).disabled)
	var focused := root.gui_get_focus_owner()
	ok("keyboard_starts_on_the_current_choice", focused == _item(d, 0), str(focused))
	await _key("ui_down")
	ok("keyboard_moves_down_the_list", root.gui_get_focus_owner() == _item(d, 1), str(root.gui_get_focus_owner()))
	await _key("ui_accept")
	await process_frame
	ok("keyboard_chooses", s.values.starter_2 == 1 and ChoiceDialog.current() == null, str(s.values.starter_2))
	d = await _open(sc, "starter_3")
	await _key("ui_cancel")
	await process_frame
	ok("back_closes_without_a_choice", ChoiceDialog.current() == null and s.values.starter_3 == 0)
	ChoiceDialog.reset()
	sc.queue_free()
	await process_frame


func _guest_and_lacks() -> void:
	var s := _settings()
	if s.entry("starter_1").is_empty():
		return
	var sc: Node = await _screen(s, true, {"guest": true, "shared": {"starter_1": 255}})
	var asked: Array = []
	sc.requested.connect(func(id, v): asked.append([id, v]))
	ok("guest_sees_the_hosts_choice", _row(sc, "starter_1").text == "TORCHIC", _row(sc, "starter_1").text)
	var d: Control = await _open(sc, "starter_2")
	ok("guest_repeat_follows_the_host", _item(d, 255).disabled)
	_item(d, 7).pressed.emit()
	await process_frame
	ok("guest_asks_the_host", asked == [["starter_2", 7]] and s.values.starter_2 == 0, str(asked))
	ChoiceDialog.reset()
	sc.queue_free()
	await process_frame
	var r := _settings("bpre")
	r.lacks = RomHacks.HACKS[0].lacks
	r.scopes = Settings.scope_of("BPRE", "rr41")
	r.show_unsupported = true
	var rsc: Node = await _screen(r)
	ok("lacked_row_is_closed", _row(rsc, "starter_1") != null and _row(rsc, "starter_1").disabled and rsc.find_child("why_starter_1", true, false) != null)
	rsc.queue_free()
	await process_frame


# The list with a Pokemon already chosen, on a phone held upright, a small one and one on its side: the search field and Close in sight,
# nothing wider than the screen, every row a finger tall, the current choice shown
func _on_a_phone() -> void:
	var was := root.size
	for size: Vector2i in [Vector2i(412, 892), Vector2i(360, 640), Vector2i(740, 360)]:
		root.size = size
		var s := _settings()
		s.values.starter_1 = 252
		var sc: Node = await _screen(s)
		var d: Control = await _open(sc, "starter_1")
		for i in 20:
			await process_frame
		var view := Rect2(Vector2.ZERO, root.get_visible_rect().size)
		var tag := "%dx%d" % [size.x, size.y]
		var scroll := d.find_child("scroll", true, false) as Control
		var search := (d.find_child("species_search", true, false) as Control).get_global_rect()
		var close := (d.find_child("close", true, false) as Control).get_global_rect()
		var now := _item(d, 252).get_global_rect()
		ok("phone_%s_search_in_sight" % tag, view.encloses(search) and search.size.y >= 44.0, str(search))
		ok("phone_%s_close_in_sight" % tag, view.encloses(close), str(close))
		ok("phone_%s_current_in_sight" % tag, scroll.get_global_rect().grow(1.0).encloses(now), "%s in %s" % [now, scroll.get_global_rect()])
		ok("phone_%s_list_has_room" % tag, scroll.size.y >= 88.0, str(scroll.size))
		ok("phone_%s_rows_fit" % tag, _visible_items(d).all(func(n):
			var r := (d.find_child(n, true, false) as Control).get_global_rect()
			return r.size.y >= 44.0 and r.position.x >= 0.0 and r.end.x <= view.size.x))
		ChoiceDialog.reset()
		sc.queue_free()
		await process_frame
	root.size = was


# LB / RB and Page Up / Page Down jump along the list, stop at its ends, skip nothing that can be chosen and keep to what the search left
func _with_a_pad() -> void:
	var s := _settings()
	s.values.starter_1 = 100
	var sc: Node = await _screen(s)
	var page: Variant = sc.get("page")
	var d: Control = await _open(sc, "starter_1")
	for i in 20:
		await process_frame
	var held := func() -> String:
		var c := root.gui_get_focus_owner()
		return "none" if c == null else str(c.name)
	ok("pad_starts_on_the_current", held.call() == "sp_100", held.call())
	await _shoulder(JOY_BUTTON_RIGHT_SHOULDER)
	ok("pad_rb_moves_on", held.call() == "sp_120", held.call())
	var scroll := d.find_child("scroll", true, false) as Control
	for i in 3:
		await process_frame
	ok("pad_jump_in_sight", scroll.get_global_rect().grow(1.0).encloses(_item(d, 120).get_global_rect()))
	await _shoulder(JOY_BUTTON_LEFT_SHOULDER)
	await _shoulder(JOY_BUTTON_LEFT_SHOULDER)
	ok("pad_lb_moves_back", held.call() == "sp_80", held.call())
	for i in 6:
		await _shoulder(JOY_BUTTON_LEFT_SHOULDER)
	ok("pad_stops_at_the_top", held.call() == "sp_0", held.call())
	await _key("ui_page_down")
	ok("page_down_moves_on", held.call() == "sp_20", held.call())
	await _key("ui_page_up")
	ok("page_up_moves_back", held.call() == "sp_0", held.call())
	_search(d, "Trée")
	await _shoulder(JOY_BUTTON_RIGHT_SHOULDER)
	ok("pad_enters_what_the_search_left", held.call() == "sp_71", held.call())
	await _shoulder(JOY_BUTTON_RIGHT_SHOULDER)
	ok("pad_keeps_to_the_search", held.call() == "sp_252", held.call())
	(d.find_child("species_search", true, false) as Control).grab_focus()
	await _shoulder(JOY_BUTTON_RIGHT_SHOULDER)
	ok("pad_enters_the_list", held.call() == "sp_71", held.call())
	ok("pad_leaves_the_page_alone", ChoiceDialog.current() == d and sc.get("page") == page)
	ChoiceDialog.reset()
	sc.queue_free()
	await process_frame


func _shoulder(which: int) -> void:
	for down in [true, false]:
		var e := InputEventJoypadButton.new()
		e.button_index = which
		e.pressed = down
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await process_frame
