# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "portal pages" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files, no ROM): every line of
# Settings, Save files and the Route guide says what it does, belongs to the device it is on, and has one clear main action.
extends "res://tests/ui/ui_base.gd"

const SlotStore0 := preload("res://slot_store.gd")
const SlotScreen0 := preload("res://slot_screen.gd")
const BuildInfo0 := preload("res://build_info.gd")
const SHA0 := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	await device_rows()
	Seats.force_mobile = false
	UIScale.handheld_forced = -1
	await settings_pages()
	await rail_list()
	await dialogs()
	await save_files()
	await route()
	finish_run()


func frames(n := 4) -> void:
	for i in n:
		await process_frame


func screen(level := "advanced") -> Node:
	var sc := SettingsScreen.new()
	root.add_child(sc)
	sc.setup(Settings.new(), ConfigFile.new(), "user://check_pages.cfg")
	sc.set_level(level)
	await frames()
	return sc


func drop(sc: Node) -> void:
	sc.queue_free()
	await frames(2)


func texts(n: Node) -> String:
	var t := ""
	for c in n.find_children("*", "", true, false):
		if c is Label or c is Button:
			t += str(c.text) + "\n"
	return t


# The hits of a search, as one text
func search(sc: Node, words: String) -> String:
	sc._nav._on_query(words)
	var out := texts(sc.tabs.get_child(sc.search_page))
	sc._nav._on_query("")
	return out


# A phone shows nothing that only a PC can do, and its words name no window
func device_rows() -> void:
	for phone in [false, true]:
		Seats.force_mobile = phone
		var tag := "phone" if phone else "desktop"
		var sc: Node = await screen()
		var page: Node = sc.tabs.get_node("Sound and window")
		var t := texts(page)
		ok("sound_device_row_%s" % tag, t.contains("Sound output device") != phone, t)
		ok("fullscreen_row_%s" % tag, t.contains("Full screen (F11") != phone, t)
		ok("window_words_%s" % tag, t.to_lower().contains("window") != phone, t)
		var found := search(sc, "device") + search(sc, "F11")
		ok("search_hidden_rows_%s" % tag, found.contains("Sound output") != phone and found.contains("Full screen") != phone, found)
		ok("open_window_button_%s" % tag, (sc.find_child("open_window", true, false) == null) == phone)
		var rail: Button = sc.page_buttons.get_node("Sound and window")
		ok("sound_page_name_%s" % tag, rail.text == "Picture and sound", rail.text)
		await drop(sc)
	Seats.force_mobile = false


func settings_pages() -> void:
	var sc: Node = await screen()
	var intro := texts(sc)
	ok("intro_says_what_applies", intro.contains("These rules apply when a game starts.") and not intro.contains("They apply when"))
	var cards: Node = sc.find_child("profile_cards", true, false)
	ok("profile_cards_wrap", cards != null and cards.get_child(0) is HFlowContainer, str(cards))
	var reset: Button = sc.find_child("reset_overlays", true, false)
	ok("overlay_reset_is_last_and_quiet", reset != null and reset.get_index() == reset.get_parent().get_child_count() - 1 and reset.theme_type_variation != "DangerButton" and reset.text.contains("overlay"))
	var fields: Node = sc.find_child("network_fields", true, false)
	var edit: Control = sc.find_child("ServerEdit", true, false)
	ok("network_fields_stack_and_say_what_for", fields is VBoxContainer and edit != null and texts(edit.get_parent()).contains("Most people leave it"))
	var version: Label = sc.find_child("about_version", true, false)
	ok("about_version_has_its_own_label", version != null and version.text == BuildInfo0.text(), version.text if version != null else "")
	# in the wrapping row a label that may wrap gets only the room left over, and a tablet cut the build's hash
	var hash_w := version.get_theme_font("font").get_string_size(version.text, HORIZONTAL_ALIGNMENT_LEFT, -1, version.get_theme_font_size("font_size")).x if version != null else 0.0
	ok("about_version_asks_for_its_whole_line", version != null and version.get_combined_minimum_size().x >= floorf(hash_w), "%s of %s" % [version.get_combined_minimum_size().x if version != null else 0.0, hash_w])
	var privacy: Control = sc.find_child("about_privacy", true, false)
	var buttons: Control = sc.find_child("about_notices", true, false).get_parent()
	ok("about_privacy_above_the_buttons", privacy != null and privacy.get_index() < buttons.get_index())
	ok("search_finds_borders", search(sc, "borders").contains("Borders"))
	await drop(sc)


# On a tablet sideways the chosen category's pages end in view: the rail scrolls to them
func rail_list() -> void:
	root.size = Vector2i(1280, 720)
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames()
	clear_dialogs()
	var sc: Node = await screen()
	sc.reparent(main)
	sc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(6)
	sc.cat_buttons.get_node("cat_Rules").pressed.emit()
	await frames(6)
	var last: Button = null
	for b: Button in sc.page_buttons.get_children():
		if b.visible:
			last = b
	ok("rail_shows_the_end_of_the_page_list", last != null and sc.rail_scroll.get_global_rect().encloses(last.get_global_rect()),
		"%s %s cls=%s" % [sc.rail_scroll.get_global_rect(), last.get_global_rect() if last != null else null, sc._short])
	main.queue_free()
	await frames()


func dialogs() -> void:
	clear_dialogs()
	var sc: Node = await screen()
	sc._share._export_dialog()
	await frames()
	var d := dlg_named("export_dialog")
	var copy: Button = d.find_child("export_copy", true, false) if d != null else null
	var close: Button = d.find_child("ok", true, false) if d != null else null
	ok("export_copy_is_the_main_action", copy != null and copy.theme_type_variation == "PrimaryButton" and close.theme_type_variation != "PrimaryButton")
	clear_dialogs()
	var e = UI.choice("Cut", "A body.", [{"text": "OK", "cancel": true}], {"name": "cut", "owner": sc, "details": "raw"})
	await frames()
	ok("copy_details_looks_like_a_button", e.details_button != null and not e.details_button.flat)
	clear_dialogs()
	await drop(sc)


func primaries(n: Node) -> int:
	return n.find_children("*", "Button", true, false).filter(func(b): return b.is_visible_in_tree() and b.theme_type_variation == "PrimaryButton").size()


func save_files() -> void:
	root.size = Vector2i(1280, 720)
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await frames()
	clear_dialogs()
	var store = main.roms_ctl._slot_store()
	store.create(SHA0, SlotStore0.KIND_ALONE, 1, {}, {}, main.cfg)
	store.create(SHA0, SlotStore0.KIND_TOGETHER, 2, {}, {}, main.cfg)
	var s := SlotScreen0.new()
	s.setup(store, SHA0, "Emerald", main.settings, main.cfg)
	main.add_child(s)
	await frames()
	ok("save_files_have_one_main_button", primaries(s) == 1, str(primaries(s)))
	var card: Control = s._slot_card({"slot": 1, "kind": "alone", "configured": true, "has_game": true, "time": 0, "name": ""}, [])
	var t := texts(card)
	ok("no_unknown_date", t.contains("Has a save") and not t.contains("unknown date"), t)
	await frames() # the row's deferred fit runs before the card goes
	card.free()
	s.open_menu(1)
	await frames()
	var menu := dlg_named("slot_menu")
	ok("delete_says_what_is_lost", menu != null and texts(menu).contains("Delete save file (rules only)"), texts(menu) if menu != null else "")
	clear_dialogs()
	main.queue_free()
	await frames()


func route() -> void:
	UIScale.handheld_forced = 1
	root.size = Vector2i(412, 892)
	var main: Node = load("res://main.tscn").instantiate() # the app's theme: the heading's real size
	root.add_child(main)
	await frames()
	clear_dialogs()
	var g = load("res://route_guide.gd").new()
	main.add_child(g)
	g.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	g.size = Vector2(412, 800) # a phone's width in logical units
	var revealed := {}
	g.setup(guide_status(null, true), revealed)
	await frames(6)
	var all: Button = g.find_child("Reveal all items", true, false)
	var head: Node = all.get_parent()
	ok("route_heading_over_its_button_on_a_phone", head.vertical, str(head.size))
	all.pressed.emit()
	await frames(6)
	all = g.find_child("Reveal all items", true, false)
	ok("route_no_disabled_reveal_all", all == null or not all.visible)
	var sub: Label = g.find_child("Reveal all s0", true, false).get_parent().get_child(0)
	ok("route_sub_headings_are_smaller", sub.theme_type_variation != "HeadingLabel", sub.theme_type_variation)
	main.queue_free()
	UIScale.handheld_forced = -1
	await frames()
