# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "settings_boxes" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files): every option of every
# Settings page is a box of its own with its name in the bold face, apart from the next one; a scope badge is not repeated where it is
# the same for all; and the randomizer is there to be found in the Basic level.
extends "res://tests/ui/ui_base.gd"

const BADGES := ["This device", "Only you", "Save file", "Host decides", "Hack decides"]
# inputs that are not an option: the profile list's hidden model, and the phrase that arms the cheats
const NOT_OPTIONS := ["profile_pick", "cheat_phrase"]
const MIN_GAP := 8.0


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	for size: Vector2 in [Vector2(360, 800), Vector2(1280, 720)]:
		await run_at(size)
	await searched_in_basic()
	finish_run()


# Basic search: "randomizer" and the word each language has for random lead to the hidden options (an answer, or the offer to show them)
func searched_in_basic() -> void:
	var words: Dictionary = preload("res://tests/ui/check_ui_settings_words.gd").WORDS
	var lang_was := Lang.code
	var lost: Array = []
	for code: String in words:
		OS.set_environment("COOP_PORTAL_LANG", code)
		Lang.set_code(code)
		var pv := probe_view(Vector2(1280, 720))
		var main = load("res://main.tscn").instantiate()
		pv[1].add_child(main)
		await settle_layout()
		main._open_slot_settings()
		await settle_layout()
		var s: Node = settings_screen_of(main)
		s.set_level("basic")
		for word: String in ["randomizer", words[code].split("|")[13]]:
			s.search_field.text = word
			s.search_field.text_changed.emit(word)
			var box: Node = s.tabs.get_child(s.search_page).get_child(0)
			if box.find_child("more_in_advanced", false, false) == null and box.find_child("hit_rnd*", false, false) == null:
				lost.append("%s:%s" % [code, word])
		s.search_field.text = ""
		s.search_field.text_changed.emit("")
		pv[0].queue_free()
		await process_frame
	OS.set_environment("COOP_PORTAL_LANG", "en")
	Lang.set_code(lang_was)
	ok("randomizer_is_searchable_from_basic", words.size() == Lang.CODES.size() and lost.is_empty(), "%d languages %s" % [words.size(), lost])


func run_at(size: Vector2) -> void:
	var tag := "%dx%d" % [int(size.x), int(size.y)]
	var pv := probe_view(size)
	var main = load("res://main.tscn").instantiate()
	pv[1].add_child(main)
	await settle_layout()
	main._open_slot_settings()
	await settle_layout()
	var s: Node = settings_screen_of(main)
	if s == null:
		ok(tag + "_opens", false)
		pv[0].queue_free()
		return
	s.set_level("basic")
	await door_of(s, tag)
	s.set_level("advanced")
	await settle_layout()
	var loose: Array = []
	var plain: Array = []
	var close: Array = []
	var repeated: Array = []
	var seen := 0
	for i in s.tabs.get_child_count():
		if i == s.search_page:
			continue
		s.tabs.current_tab = i
		for sec in s.secs.values():
			sec.body.visible = sec.node.visible
		await settle_layout()
		var page: Control = s.tabs.get_child(i)
		var boxes: Array = []
		for kind in ["CheckBox", "OptionButton", "HSlider", "LineEdit", "SpinBox"]:
			for c: Control in page.find_children("*", kind, true, false):
				if not c.is_visible_in_tree() or NOT_OPTIONS.has(str(c.name)) or (kind == "LineEdit" and c.get_parent() is SpinBox):
					continue
				seen += 1
				var box := box_of(c, page)
				if box == null:
					loose.append("%s/%s" % [page.name, c.name])
					continue
				if not boxes.has(box):
					boxes.append(box)
				if c is CheckBox and c.theme_type_variation != "OptionCheck":
					plain.append("%s/%s" % [page.name, c.name])
		for n: Control in page.find_children("*", "PanelContainer", true, false):
			if n.theme_type_variation == "OptionBox" and n.is_visible_in_tree():
				if box_of(n.get_parent(), page) != null:
					loose.append("%s/%s (a box in a box)" % [page.name, n.name])
				if not boxes.has(n):
					boxes.append(n)
		for a: Control in boxes:
			var ra := a.get_global_rect()
			for b: Control in boxes:
				var rb := b.get_global_rect()
				if a != b and ra.grow(MIN_GAP - 0.5).intersects(rb):
					close.append("%s: %s / %s" % [page.name, a.name, b.name])
		var badges := {}
		var rows := 0
		for id in s.rows:
			var r: Dictionary = s.rows[id]
			if r.page == str(page.name) and r.has("show") and r.node.is_visible_in_tree():
				rows += 1
				for l: Label in r.node.find_children("*", "Label", true, false):
					if l.is_visible_in_tree() and BADGES.has(l.text):
						badges[l.text] = int(badges.get(l.text, 0)) + 1
		for n: Control in page.find_children("opt_*", "PanelContainer", true, false):
			if n.is_visible_in_tree() and not s.rows.has(str(n.name).trim_prefix("opt_")):
				rows += 1
				for l: Label in n.find_children("*", "Label", true, false):
					if l.is_visible_in_tree() and BADGES.has(l.text):
						badges[l.text] = int(badges.get(l.text, 0)) + 1
		for t in badges:
			if rows > 1 and badges[t] == rows:
				repeated.append("%s: %s x%d" % [page.name, t, rows])
	ok(tag + "_every_option_is_in_a_box", seen > 40 and loose.is_empty(), "%d controls, outside %s" % [seen, loose.slice(0, 8)])
	ok(tag + "_switch_names_are_bold", plain.is_empty(), str(plain.slice(0, 8)))
	ok(tag + "_boxes_are_apart", close.is_empty(), str(close.slice(0, 6)))
	ok(tag + "_no_badge_on_every_row_of_a_page", repeated.is_empty(), str(repeated))
	pv[0].queue_free()
	await process_frame


func box_of(c: Node, page: Node) -> Control:
	var n := c
	while n != null and n != page:
		if n is PanelContainer and (n as PanelContainer).theme_type_variation == "OptionBox":
			return n
		n = n.get_parent()
	return null


# Basic: the rules page shows that there is a randomizer, and pressing it shows its options
func door_of(s: Node, tag: String) -> void:
	s.show_page("Common settings")
	await settle_layout()
	var go: Button = s.tabs.get_child(0).find_child("open_randomizer", true, false)
	var named: bool = go != null and go.is_visible_in_tree() and go.get_parent().get_child(0).text == "Randomizer"
	ok(tag + "_randomizer_is_named_in_basic", named)
	if not named:
		return
	go.pressed.emit()
	await settle_layout()
	await settle_layout()
	var wild: Control = s.rows["rnd_wild"].node
	ok(tag + "_randomizer_door_opens_its_options", s.level == "advanced" and wild.is_visible_in_tree() and not go.is_visible_in_tree(), "%s %s" % [s.level, wild.is_visible_in_tree()])
	var focus: Control = s.get_viewport().gui_get_focus_owner()
	ok(tag + "_randomizer_door_leaves_the_focus_there", focus != null and str(focus.name).begins_with("ctl_rnd_"), str(focus.name) if focus != null else "none")
	s.set_level("basic")
	s.apply_changes([{"id": "rnd_wild", "to": "total"}])
	await settle_layout()
	ok(tag + "_a_randomizing_profile_shows_them", s.level == "advanced" and s.rows["rnd_wild"].node.is_visible_in_tree(), s.level)
	s.apply_changes([{"id": "rnd_wild", "to": "off"}])
