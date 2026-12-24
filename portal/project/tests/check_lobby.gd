# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const UIScale := preload("res://ui_scale.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const LobbyLayout := preload("res://lobby_layout.gd")
const RomLibrary := preload("res://rom_library.gd")
const RomHacks := preload("res://rom_hacks.gd")
const BetaScope := preload("res://beta_scope.gd")
const Tutorial := preload("res://tutorial.gd")
const BuildInfo := preload("res://build_info.gd")
const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")

const ROMS := "user://check_lobby_roms"
const PICK := "user://check_lobby_pick"

const SIZES := {
	"phone_360x800": Vector2(360, 800), "phone_sideways_800x360": Vector2(800, 360), "window_700x800": Vector2(700, 800),
	"tablet_900x1440": Vector2(900, 1440), "laptop_1366x768": Vector2(1366, 768), "monitor_1920x1080": Vector2(1920, 1080),
}
const STATES := ["empty", "one_rom", "many_roms", "hack", "hack_missing_base"]

var failed := 0
var checks := 0


func ok(name: String, cond: bool, info := "") -> void:
	checks += 1
	if not cond:
		failed += 1
	print("LOBBY %s %s %s" % ["ok" if cond else "FAIL", name, info])


func _initialize() -> void:
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		printerr("check_lobby: set COOP_PORTAL_CFG to a scratch file (node portal/check.mjs does)")
		quit(2)
		return
	OS.set_environment("COOP_PORTAL_ROMS", ROMS)
	BetaScope.active = false
	var seed_cfg := ConfigFile.new() # English whatever the machine speaks
	Lang.save_to(seed_cfg, "en")
	Portal.save_cfg(seed_cfg, OS.get_environment("COOP_PORTAL_CFG"))
	Lang.set_code("en")
	for i in 4:
		await process_frame
	var look := "dark" if UiPrefs.is_dark() else "light"
	print("LOBBY look %s" % look)
	for state in STATES:
		await fixture(state)
		for tag in SIZES:
			await probe(state, tag, SIZES[tag], look)
	wipe_tree(ROMS)
	wipe_tree(PICK)
	print("LOBBY done %d checks, %d failed" % [checks, failed])
	quit(0 if failed == 0 else 1)


# ---- fixtures ---------------------------------------------------------------------------------------------------------------------

func rom_bytes(title: String, seed: int, size := 3000) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(size)
	for i in size:
		b[i] = (i * 7 + seed) & 0xFF
	for i in 12:
		b[0xA0 + i] = (title + "            ").unicode_at(i)
	for i in 4:
		b[0xAC + i] = "BPEE".unicode_at(i)
	return b


func write_bytes(path: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


func wipe_tree(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + "/" + f)
	for sd in DirAccess.get_directories_at(dir):
		wipe_tree(dir + "/" + sd)
	DirAccess.remove_absolute(dir)


func ips_patch(at: int, value: int) -> PackedByteArray:
	var p := "PATCH".to_ascii_buffer()
	p.append_array(PackedByteArray([(at >> 16) & 0xFF, (at >> 8) & 0xFF, at & 0xFF, 0, 4, value, value ^ 1, value ^ 2, value ^ 3]))
	p.append_array("EOF".to_ascii_buffer())
	return p


func new_main(host: Control) -> Node:
	var main = load("res://main.tscn").instantiate()
	host.add_child(main)
	for i in 5:
		await process_frame
	Tutorial.mark_seen(main.cfg)
	return main


# The library of a state, written to the scratch library (a fresh Main reads it)
func fixture(state: String) -> void:
	wipe_tree(ROMS)
	wipe_tree(PICK)
	if state == "empty":
		return
	var vp := SubViewport.new()
	vp.size = Vector2i(1000, 800)
	root.add_child(vp)
	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	vp.add_child(host)
	var main = await new_main(host)
	main.library.validator = func(_d): return ""
	if state == "one_rom":
		write_bytes(PICK + "/a.gba", rom_bytes("POKEMON EMER", 3))
		main._picked_rom(PICK + "/a.gba")
	elif state == "many_roms":
		var names := ["POKEMON EMER", "POKEMON RED", "FIRE RED", "LEAF GREEN", "RADICAL RED", "EMERALD KAIZO"]
		for i in names.size():
			write_bytes(PICK + "/%d.gba" % i, rom_bytes(names[i], 3 + i, 2000 + i * 100))
			main._picked_rom(PICK + "/%d.gba" % i)
	else:
		var real: Array = RomHacks.HACKS.filter(func(h): return h.get("playable", true))
		var h: Dictionary = real[0]
		var base := PackedByteArray()
		base.resize(RomLibrary.SIZE)
		for i in 12:
			base[0xA0 + i] = "POKEMON TEST".unicode_at(i)
		for i in 4:
			base[0xAC + i] = h.code.unicode_at(i)
		var base_sha := RomLibrary.sha1_of(base)
		var real_base: Array = RomLibrary.SUPPORTED.filter(func(b): return b.sha1 == h.base)
		var patched := base.duplicate()
		for i in 4:
			patched[0x100000 + i] = 0x40 ^ i
		var rec: Dictionary = h.duplicate()
		rec.sha1 = RomLibrary.sha1_of(patched)
		rec.base = base_sha
		rec.format = "ips"
		rec.erase("patch_sha1")
		main.hacks.hacks = [rec]
		main.hacks.bases = [{"code": h.code, "revision": 0, "sha1": base_sha, "name": real_base[0].name}]
		write_bytes(PICK + "/base.gba", base)
		write_bytes(PICK + "/h.ips", ips_patch(0x100000, 0x40))
		main._picked_rom(PICK + "/base.gba")
		main._picked_patch(PICK + "/h.ips")
		for i in 3:
			await process_frame
		if state == "hack_missing_base":
			main.library.delete(base_sha)
	main._save_cfg()
	if main.relay != null:
		main.relay.stop()
	vp.queue_free()
	for i in 3:
		await process_frame


# ---- the checks -------------------------------------------------------------------------------------------------------------------

func find_all(n: Node, cls: String, out: Array) -> Array:
	if n.is_class(cls):
		out.append(n)
	for c in n.get_children():
		find_all(c, cls, out)
	return out


func probe(state: String, tag: String, logical: Vector2, look: String) -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(logical)
	root.add_child(vp)
	var host := Control.new()
	host.theme = UITheme.build()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	vp.add_child(host)
	var main = await new_main(host)
	for i in 5:
		await process_frame
	var id := "%s_%s_%s" % [look, state, tag]
	var lobby: Control = main.lobby
	var cls := UIScale.size_class(logical)
	var texts: Array = []
	var controls := find_all(lobby, "Label", []) + find_all(lobby, "Button", []) + find_all(lobby, "LineEdit", [])
	var out: Array = []
	var left := INF
	var right := -INF
	for c: Control in controls:
		if not c.is_visible_in_tree():
			continue
		var r := c.get_global_rect()
		if r.size.x <= 0.0:
			continue
		if c is Label or c is Button:
			texts.append(c.text)
		if r.position.x < -0.5 or r.end.x > logical.x + 0.5:
			out.append("%s %.0f..%.0f" % [c.get("text"), r.position.x, r.end.x])
		left = minf(left, r.position.x)
		right = maxf(right, r.end.x)
	ok("%s_inside_the_view" % id, out.is_empty(), str(out))
	# no empty side margins: the content is centred and takes the width the plan allows (its cap, or the view)
	var want := minf(logical.x, LobbyLayout.page_max(cls))
	ok("%s_no_empty_side_margins" % id, absf(left - (logical.x - right)) <= 24.0 and right - left >= want - 90.0, "left %.0f right %.0f of %.0f, wanted %.0f" % [left, logical.x - right, logical.x, want])
	# exactly one "Add a ROM"
	var adds := find_all(lobby, "Button", []).filter(func(b): return b.is_visible_in_tree() and b.text == "Add a ROM...")
	ok("%s_one_add_a_rom" % id, adds.size() == 1, str(adds.size()))
	# the legal block and the build line live in Help and about
	var legal := false
	for t: String in texts:
		if t == BuildInfo.text() or t == Tutorial.DISCLAIMER_AFFILIATION or t == Tutorial.DISCLAIMER_USE or t.to_lower().contains("not affiliated") or t.begins_with("Version "):
			legal = true
	ok("%s_no_legal_or_build_text" % id, not legal, str(texts.filter(func(t): return t.to_lower().contains("affiliat"))))
	# the library: real names, an overflow per row
	var rows := find_all(main.roms_box, "Button", []).filter(func(b): return str(b.name).begins_with("Rom_"))
	var expect: int = {"empty": 0, "one_rom": 1, "many_roms": 6, "hack": 2, "hack_missing_base": 1}[state]
	ok("%s_row_count" % id, rows.size() == expect, "%d rows, wanted %d" % [rows.size(), expect])
	var names_ok := true
	var overflow_ok := true
	for rw: Button in rows:
		var title: Label = rw.find_child("title", true, false)
		var t: String = title.text if title != null else ""
		names_ok = names_ok and t != "" and not t.ends_with(".gba") and not t.is_valid_hex_number() and t.length() != 40
		overflow_ok = overflow_ok and rw.find_child("Overflow", true, false) != null
	ok("%s_real_rom_names" % id, names_ok)
	ok("%s_overflow_menu_per_row" % id, overflow_ok)
	if state == "empty":
		ok("%s_empty_state_offers_the_add" % id, not main.library_card.visible and adds.size() == 1 and main.play_no_rom[0].visible)
	if state == "hack_missing_base":
		ok("%s_names_the_missing_original" % id, texts.any(func(t): return t.begins_with("Missing the original ROM")))
	# the library card is as tall as its rows need: "Add a ROM" comes right under the last one, at any size of window
	if state != "empty":
		var spare: float = main.roms_scroll.size.y - main.roms_box.get_combined_minimum_size().y
		ok("%s_library_has_no_empty_half" % id, spare <= 8.0, "%.0f units empty under the last game" % spare)
	# the page scrolls vertically only: no horizontal bar is needed
	for sc: ScrollContainer in find_all(lobby, "ScrollContainer", []):
		var child := sc.get_child(0) as Control
		ok("%s_no_sideways_scroll_%s" % [id, sc.name], child == null or child.get_combined_minimum_size().x <= sc.size.x + 0.5, "%.0f of %.0f" % [child.get_combined_minimum_size().x if child != null else 0.0, sc.size.x])
	if main.relay != null:
		main.relay.stop()
	vp.queue_free()
	for i in 3:
		await process_frame
