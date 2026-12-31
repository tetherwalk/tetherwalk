# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const SHA := "f3ae088181bf583e55daf962a92bb46f4f1d07b7" # the hash Emerald (English) has in the library; the file behind it here is zeros
const ROM_SIZE := 16777216
const PREFS := ["gamepad", "touch_prefs", "overlay_prefs", "sound_prefs", "partner_prefs", "extras_prefs", "obs_prefs", "stream_prefs"]
const UI_IDS := ["density", "date_format", "reduce_motion", "background", "toast_secs", "confirm_quit", "clipboard_code", "achievement_toasts", "default_profile"]

var failed := 0
var cfg_path := OS.get_environment("COOP_PORTAL_CFG")


func ok(name: String, cond: bool, detail := "") -> void:
	print("OLD %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func arg(k: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % k):
			return a.substr(k.length() + 3)
	return ""


func s(name: String) -> GDScript:
	return load("res://%s.gd" % name)


func _initialize() -> void:
	_run.call_deferred()


# Made-up bytes of the right size; a save carries the sector signature, so the library reads it as a saved game
func bytes_of(size: int, seed_byte: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(size)
	b.fill(seed_byte)
	if size >= 0x1000:
		b.encode_u32(0xFF8, 0x08012025)
	return b


func put(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


func load_cfg() -> ConfigFile:
	var c := ConfigFile.new()
	c.load(cfg_path)
	return c


# What the player sees, read through the classes of whichever version runs this
func dump(c: ConfigFile) -> Dictionary:
	var out := {}
	var ui: GDScript = s("ui_prefs")
	ui.load_from(c, "")
	var lib = s("rom_library").new()
	var store = s("slot_store").new(lib)
	out["language"] = s("lang").stored(c)
	for id in UI_IDS:
		out["ui/" + id] = ui.get_value(id)
	out["ui/theme"] = ui.theme()
	out["ui/size"] = s("settings").ui_size(c)
	out["ui/server"] = s("settings").server(c)
	for e in s("video_prefs").CATALOG:
		out["video/" + e.id] = ui.read_in("video", e.id, e.default)
	for e in s("audio_prefs").CATALOG:
		out["audio/" + e.id] = ui.read_in("audio", e.id, e.default)
	for e in s("voice_prefs").CATALOG:
		out["voice/" + e.id] = ui.read_in("voice", e.id, e.default)
	for n in PREFS:
		var p = s(n).new()
		p.load_from(c)
		for id in p.values:
			out["%s/%s" % [n, id]] = p.values[id]
		for extra in ["maps", "keys", "speed_key", "layouts", "custom", "enabled", "pokelink", "port", "name_me", "name_partner"]:
			if extra in p:
				out["%s/%s" % [n, extra]] = p.get(extra)
	var friends = s("friends").new()
	friends.load_from(c)
	out["friends"] = friends.list
	for i in store.list(SHA, c).size():
		var rec: Dictionary = store.list(SHA, c)[i]
		var n := int(rec.slot)
		var set = s("settings").new()
		set.sha1 = SHA
		set.slot = n
		set.store = store
		set.load_from(c)
		for id in set.values:
			out["slot%d/%s" % [n, id]] = set.values[id]
		for k in ["kind", "name", "partner", "role", "pair", "addr", "hotspot", "preset", "profile", "cheats_activated", "seed_random", "cheats_log"]:
			out["slot%d/record/%s" % [n, k]] = rec.get(k)
		out["slot%d/continue" % n] = s("join_game").continue_plan(rec)
		out["slot%d/saved" % n] = lib.save_info(SHA, n).saved
		out["slot%d/save_md5" % n] = FileAccess.get_md5(lib.save_path(SHA, n))
		out["slot%d/copies" % n] = lib.list_backups(SHA, n)
		out["slot%d/checkpoints" % n] = Array(DirAccess.get_files_at(lib.checkpoints_path(SHA, n))) if DirAccess.dir_exists_absolute(lib.checkpoints_path(SHA, n)) else []
	out["library"] = lib.list().map(func(g): return g.sha1)
	out["selected_game"] = lib.selected(c)
	out["local_pair"] = c.get_value("portal", "local_pair", {})
	out["last_slot"] = c.get_value("portal", "last_slot", 0)
	out["achievements_on"] = c.get_value("achievements", "on", true)
	var ach = s("achievements_store").new()
	ach.load_file()
	out["achievements"] = ach.to_text()
	out["seen/beta_notice"] = s("beta_notice").seen(c)
	out["seen/setup"] = s("setup").state(c)
	out["seen/setup_banner"] = c.get_value("portal", "setup_banner", "")
	out["seen/tutorial"] = c.get_value("portal", "tutorial_seen", false)
	out["seen/mic_card"] = s("voice_prefs").mic_card_seen()
	out["seen/voice_privacy"] = s("voice_prefs").privacy_seen()
	if has("modified_library"): # from alpha.2 on
		var mods = s("modified_library").new(lib)
		out["mods"] = mods.list().map(func(e): return [e.sha1, e.name, e.code, e.base, mods.has_game(e.sha1), mods.image(e.sha1).has("data")])
	if has("library_store"):
		out["borders"] = s("library_store").open().entries
	if has("trio_room"):
		out["trio_seat"] = s("trio_room").seat_in(c, "ABCDEF")
	var net := ConfigFile.new()
	net.load("user://local_net.cfg")
	out["local_network"] = net.get_value("local", "network", "")
	return out


func has(name: String) -> bool:
	return ResourceLoader.exists("res://%s.gd" % name)


# The files that are not text: fixed names, rebuilt before every run
func binaries(files: Array) -> void:
	for f in files:
		put("user://" + f[0], bytes_of(int(f[1]), int(f[2])))


# ---- writing, in the old project -----------------------------------------------------------------------------------------------

func other(e: Dictionary) -> Variant:
	var kind: String = e.get("kind", "choice" if not (e.get("values", []) as Array).is_empty() else "bool")
	if kind == "bool":
		return not bool(e.default)
	if kind == "choice":
		for pair in e.values:
			if pair[0] != e.default:
				return pair[0]
		return e.default
	var step: Variant = e.get("step", 1)
	return e.default + step if e.default + step <= e.max else e.default - step


func write(out_dir: String) -> void:
	var files: Array = [["roms/%s.gba" % SHA, ROM_SIZE, 0]]
	binaries(files)
	var lib = s("rom_library").new()
	var c := ConfigFile.new()
	var ui: GDScript = s("ui_prefs")
	ui.load_from(c, "")
	lib.select(c, SHA)
	s("lang").save_to(c, "es")
	s("settings").set_server(c, "192.168.1.20:47800")
	s("settings").set_ui_size(c, s("settings").UI_SIZES[s("settings").UI_SIZES.size() - 1][0])
	for id in UI_IDS:
		var rows: Array = ui.rows([id])
		if not rows.is_empty():
			ui.set_value(id, other(rows[0]))
	ui.choose_theme("light")
	for pair in [["video_prefs", "video"], ["audio_prefs", "audio"], ["voice_prefs", "voice"]]:
		for e in s(pair[0]).CATALOG:
			ui.write_in(pair[1], e.id, other(e))
	for n in PREFS:
		var p = s(n).new()
		p.load_from(c)
		for e in p.CATALOG:
			if p.values.has(e.id) and e.get("kind", "") in ["bool", "choice", "range", "number", ""]:
				p.set_value(e.id, other(e))
		if n == "gamepad":
			p.maps = {"030000005e0400008e02000000000000": {"A": "b:2", "B": "b:3"}}
			p.keys = {"A": KEY_C, "B": KEY_V}
			p.speed_key = "F2"
		if n == "touch_prefs":
			p.layouts = {"portrait": {"A": {"x": 0.8, "y": 0.7, "s": 1.2}}, "landscape": {"B": {"x": 0.7, "y": 0.6, "s": 0.9}}}
		if n == "overlay_prefs":
			p.set_custom("notice", 0.25, 0.5)
		if n == "obs_prefs":
			p.name_me = "Sam"
			p.name_partner = "Robin"
			p.port = 47999
		p.save_to(c)
	var friends = s("friends").new()
	friends.list = [{"name": "Robin", "server": "", "room": "", "last": "2026-12-08", "local": true, "pair": "a1b2c3d4e5f60718"}]
	friends.save_to(c)
	var store = s("slot_store").new(lib)
	var cat = s("settings").new()
	for slot in [1, 2, 3]:
		var values := {}
		for e in cat.catalog:
			if s("settings").owner_of_entry(e) == "slot":
				values[e.id] = other(e)
		var kind := "alone" if slot == 2 else "together"
		var extra := {"name": "My run %d" % slot, "partner": "Robin", "role": "guest" if slot == 3 else "host", "pair": "a1b2c3d4e5f60718",
			"addr": "192.168.1.30:47800" if slot == 3 else "", "hotspot": slot == 3, "cheats_activated": slot == 2, "preset": "", "profile": ""}
		if kind == "alone":
			extra = {"name": "Solo run"}
		var made: Dictionary = store.create(SHA, kind, slot, values, extra, c)
		if made.has("error"):
			push_error("create %d: %s" % [slot, made.error])
		files.append([lib.save_path(SHA, slot).trim_prefix("user://"), 131072, 16 + slot])
		for k in 2:
			files.append([lib.slot_backups_dir(SHA, slot).trim_prefix("user://") + "/17650000%02d-00.sav" % (slot * 10 + k), 131072, 32 + slot * 2 + k])
		files.append([lib.checkpoints_path(SHA, slot).trim_prefix("user://") + "/cp1.ss", 4096, 64 + slot])
	for id in s("settings").new().portal_ids():
		var e: Dictionary = cat.entry(id)
		c.set_value("personal", id, other(e))
	c.set_value("portal", "local_pair", {"ssid": "", "password": "", "security": "", "server": "192.168.1.30:47800", "room": "*", "pair": "a1b2c3d4e5f60718"})
	c.set_value("portal", "last_slot", 3)
	c.set_value("achievements", "on", false)
	c.set_value("run_badge", SHA + "-1", "nuzlocke")
	s("beta_notice").mark(c)
	s("setup").mark(c, "done")
	c.set_value("portal", "setup_banner", "seen")
	c.set_value("portal", "tutorial_seen", true)
	ui.load_from(c, "")
	s("voice_prefs").mark_mic_card_seen()
	s("voice_prefs").mark_privacy_seen()
	var texts: Array = []
	if has("modified_library"):
		var mods = s("modified_library").new(lib)
		var image := bytes_of(ROM_SIZE, 0x41)
		var sha: String = mods.keep(image, "My modified game", SHA).sha1
		files.append(["mods/%s.gba" % sha, ROM_SIZE, 0x41])
		files.append([mods.save_path(sha).trim_prefix("user://"), 131072, 90])
		texts.append("mods/%s.cfg" % sha)
	if has("library_store"):
		var borders = s("library_store").open()
		var e: Dictionary = borders.add("border", "My border", "a file", "border.png", bytes_of(600, 91)).entry
		borders.set_on(e.id, true)
		files.append(["library/border/%s/border.png" % e.id, 600, 91])
		texts.append_array(["library/%s" % s("library_store").INDEX, "library/border/%s/%s" % [e.id, s("library_store").META]])
	if has("trio_room"):
		s("trio_room").new().remember(c, "ABCDEF", false)
	if has("local/local_host"):
		var net := ConfigFile.new()
		net.set_value("local", "network", "wlan0")
		net.save("user://local_net.cfg")
		texts.append("local_net.cfg")
	s("portal").save_cfg(c, cfg_path)
	var ach = s("achievements_store").new()
	ach.add("emerald", "badge_stone", 1765000100, false, 1)
	ach.add("emerald", "badge_knuckle", 1765000200, true, 2)
	ach.save()
	binaries(files)
	DirAccess.make_dir_recursive_absolute(out_dir + "/saves")
	DirAccess.copy_absolute(cfg_path, out_dir + "/portal.cfg")
	DirAccess.copy_absolute(store.sidecar_path(SHA), out_dir + "/saves/%s.slots.json" % SHA)
	DirAccess.copy_absolute("user://achievements.json", out_dir + "/achievements.json")
	for t in texts:
		DirAccess.make_dir_recursive_absolute((out_dir + "/data/" + t).get_base_dir())
		DirAccess.copy_absolute("user://" + t, out_dir + "/data/" + t)
	var seen := dump(load_cfg())
	var f := FileAccess.open(out_dir + "/expected.json", FileAccess.WRITE)
	f.store_string(JSON.stringify({"files": files, "texts": texts, "seen": seen}, " "))
	f.close()
	print("OLD wrote keys=%d files=%d" % [seen.size(), files.size()])


# Every store saved by this version, as when the player touches a setting
func save_again() -> void:
	var c := load_cfg()
	var ui: GDScript = s("ui_prefs")
	ui.load_from(c, "")
	for n in PREFS:
		var p = s(n).new()
		p.load_from(c)
		p.save_to(c)
	var friends = s("friends").new()
	friends.load_from(c)
	friends.save_to(c)
	s("lang").save_to(c, s("lang").stored(c))
	var store = s("slot_store").new(s("rom_library").new())
	for rec in store.list(SHA, c):
		var set = s("settings").new()
		set.load_from(c) # as the app does: what the device holds, then the slot
		set.bind_slot(store, SHA, int(rec.slot), rec.kind, c)
		set.save_to(c)
		store.update(SHA, int(rec.slot), {"name": rec.name}, c)
	s("portal").save_cfg(c, cfg_path)


# ---- reading, in this project --------------------------------------------------------------------------------------------------

func compare(tag: String, want: Dictionary, got: Dictionary) -> void:
	var bad: Array = []
	for k in want:
		var g: Variant = JSON.parse_string(JSON.stringify(got.get(k)))
		if not got.has(k) or JSON.stringify(g) != JSON.stringify(want[k]):
			bad.append("%s: was %s now %s" % [k, JSON.stringify(want[k]), JSON.stringify(g)])
	ok(tag, bad.is_empty(), "%d of %d differ: %s" % [bad.size(), want.size(), "; ".join(bad.slice(0, 12))])


func _run() -> void:
	var fixture := arg("fixture")
	if cfg_path == "" or fixture == "":
		printerr("check_update_from_alpha1: run it through portal/update-from-alpha1.test.mjs")
		quit(2)
		return
	if "--write" in OS.get_cmdline_user_args():
		write(fixture)
		quit(0)
		return
	var expected: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(fixture + "/expected.json"))
	for k in expected.seen: # the one value an update changes: the old default's "same" (settings.gd migrate_siblings)
		if str(k).ends_with("/siblings") and str(expected.seen[k]) == "same":
			expected.seen[k] = "mixed"
	DirAccess.make_dir_recursive_absolute("user://saves")
	DirAccess.copy_absolute(fixture + "/saves/%s.slots.json" % SHA, "user://saves/%s.slots.json" % SHA)
	DirAccess.copy_absolute(fixture + "/achievements.json", "user://achievements.json")
	for t in expected.get("texts", []):
		DirAccess.make_dir_recursive_absolute(("user://" + t).get_base_dir())
		DirAccess.copy_absolute(fixture + "/data/" + t, "user://" + t)
	binaries(expected.files)
	compare("everything_reads_the_same", expected.seen, dump(load_cfg()))
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 30:
		await process_frame
	ok("no_first_run_assistant", main.setup_screen == null)
	main.queue_free()
	for i in 5:
		await process_frame
	compare("after_the_app_ran", expected.seen, dump(load_cfg()))
	save_again()
	compare("after_saving_again", expected.seen, dump(load_cfg()))
	for f in expected.files:
		if FileAccess.get_md5("user://" + f[0]) != _md5(bytes_of(int(f[1]), int(f[2]))):
			ok("file_untouched", false, f[0])
	await card()
	print("OLD done failed=%d" % failed)
	quit(1 if failed else 0)


# ---- the one card after an update (whats_new.gd) -------------------------------------------------------------------------------

func dlg(name: String) -> Control:
	for d in load("res://choice_dialog.gd").pending():
		if str(d.name).begins_with(name) and d.is_inside_tree():
			return d
	return null


func boot() -> Node:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 30:
		await process_frame
	return main


func shut(main: Node) -> void:
	main.queue_free()
	for i in 5:
		await process_frame


func card() -> void:
	var news: GDScript = load("res://whats_new.gd") if ResourceLoader.exists("res://whats_new.gd") else null
	if news == null:
		ok("card_exists", false)
		return
	news.force_headless = true
	s("beta_notice").force_headless = true
	ok("card_four_lines_at_most", news.body().split("\n", false).size() <= 4, news.body())
	var main := await boot()
	ok("card_after_updating", dlg("whats_new_dialog") != null and dlg("beta_notice_dialog") == null)
	ok("card_marked", not news.due(load_cfg()))
	await shut(main)
	main = await boot()
	ok("card_only_once", dlg("whats_new_dialog") == null)
	await shut(main)
	var fresh := ConfigFile.new() # a first install, the assistant already answered
	s("setup").mark(fresh, "done")
	s("portal").save_cfg(fresh, cfg_path)
	main = await boot()
	ok("newcomer_gets_the_alpha_notice", dlg("beta_notice_dialog") != null and dlg("whats_new_dialog") == null)
	await shut(main)
	main = await boot()
	ok("newcomer_never_gets_the_card", dlg("whats_new_dialog") == null)
	await shut(main)


func _md5(b: PackedByteArray) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_MD5)
	h.update(b)
	return h.finish().hex_encode()
