# SPDX-License-Identifier: GPL-3.0-or-later

# The option rows of the settings screen: the catalog pages (collapsible sections, search filter, Default buttons), the personal rows of
# the General, Network and My game pages (language, theme, UI size, server, save slot) and the "why is this locked" explanations.
# Created by settings_screen.gd, which keeps the state and delegates here.
extends RefCounted

const GameLanguageCard := preload("res://settings/settings_game_language.gd")
const LinkHandler := preload("res://link_handler.gd")
const CodeCover := preload("res://code_cover.gd")
var _cover := CodeCover.new() # the server fields
const ExtrasPrefs := preload("res://extras_prefs.gd")
const Lang := preload("res://lang.gd")
const Notices := preload("res://notices.gd")
const OptionRow := preload("res://option_row.gd")
const Settings := preload("res://settings.gd")
const SpeciesPicker := preload("res://species_picker.gd")
const SkinTones := preload("res://skin_tones.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


# A name with its choice under it, in a box of its own, as wide as the longest of the two (two of them share a line only where the
# page is wide). Returns the column: its parent is the box, which is what goes on the page.
func _labelled(caption: Control, control: Control) -> BoxContainer:
	var row := UI.option_box()
	row.get_parent().size_flags_horizontal = Control.SIZE_FILL
	return _named(row, caption, control)


# The name in bold and its choice under it, in a column the caller has (inside a box that holds more than one)
func _named(row: BoxContainer, caption: Control, control: Control) -> BoxContainer:
	row.add_child(caption)
	row.add_child(control)
	var words: Label = caption if caption is Label else caption.find_children("*", "Label", false, false)[0]
	words.theme_type_variation = "OptionName"
	if control is OptionButton:
		UI.speak_option(control, words.text)
	else:
		UI.speak(control, words.text)
	return row


# General: the device's look and language, the first-run assistant, the performance overlay (in a game)
func _fill_general(box: VBoxContainer) -> void:
	box.add_child(_note(Lang.t("How this device looks and speaks. Only this device: nothing here is sent to your partner.")))
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 16)
	row.add_theme_constant_override("v_separation", 10)
	row.add_child(_language_row())
	var size_row := _ui_size_row()
	row.add_child(size_row)
	scr._nav._reg("ui/text_scale", size_row, Lang.t("UI size"), scr.PAGE_GENERAL)
	var theme_row := _theme_row()
	row.add_child(theme_row)
	scr._nav._reg("ui/theme", theme_row, Lang.t("Theme"), scr.PAGE_GENERAL)
	var contrast := _contrast_row()
	row.add_child(contrast)
	scr._nav._reg("ui/contrast", contrast, Lang.t("Contrast"), scr.PAGE_GENERAL)
	var style := _style_row()
	row.add_child(style)
	scr._nav._reg("ui/style", style, Lang.t("Style"), scr.PAGE_GENERAL)
	box.add_child(row)
	scr._controls._pref_rows(box, UiPrefs.rows(["density", "date_format", "reduce_motion", "background", "toast_secs", "confirm_quit", "hide_codes"]), UiPrefs.get_value, UiPrefs.set_value, "ui/", scr.PAGE_GENERAL)
	if not scr.in_game and LinkHandler.supported(LinkHandler.env()):
		_fill_link_row(box)
	if scr.scope == scr.SCOPE_LOBBY and not scr.in_game: # the first-run assistant, again (the lobby's Settings only: never inside a game or a save file's page)
		var again = UI.button(Lang.t("Run setup again"), func(): scr.setup_requested.emit())
		again.name = "about_setup_again"
		box.add_child(again)
	if scr.in_game: # the performance overlay (the menu's button kept its place; this one names the state it will switch to)
		var perf = UI.button(Lang.t("Hide performance") if scr.perf_on else Lang.t("Show performance"), func():
			scr.perf_on = not scr.perf_on
			scr.perf_toggled.emit())
		perf.name = "perf_toggle"
		perf.pressed.connect(func(): perf.text = Lang.t("Hide performance") if scr.perf_on else Lang.t("Show performance"))
		box.add_child(perf)


# Desktop, an exported copy only (link_handler.gd): the switch shows what the system says, never what was last pressed
func _fill_link_row(box: VBoxContainer) -> void:
	var note := _note("")
	note.name = "link_handler_note"
	var holder := {}
	var show := func(problem: String):
		var now := LinkHandler.state(LinkHandler.env())
		holder.h.show.call(now == "on")
		var other := Lang.t("Invitation links now open another copy of Tetherwalk, or another program. Turn this on to open them with this one.") if now == "other" else ""
		note.text = problem if problem != "" else other
		note.visible = note.text != ""
	var spec := {"id": "open_links", "kind": "bool", "label": Lang.t("Open invitation links with Tetherwalk"), "default": false,
		"desc": Lang.t("A clicked invitation link opens this app with the room filled in; joining is still up to you. Only for your user on this computer.")}
	spec.commit = func(v: Variant):
		var e := LinkHandler.env()
		show.call(LinkHandler.register(e) if v == true else LinkHandler.unregister(e))
	var h: Dictionary = OptionRow.build(spec)
	holder.h = h
	box.add_child(h.node)
	box.add_child(note)
	show.call("")
	scr._nav._reg("open_links", h.node, Lang.t("Open invitation links with Tetherwalk"), scr.PAGE_GENERAL)


# Network: the online server and the local game's address (the server field is not offered inside a game: it is read when one starts)
func _fill_network(box: VBoxContainer) -> void:
	box.add_child(_note(Lang.t("Where online and local games connect. Only this device.")))
	var row := VBoxContainer.new() # one field under the other, each as wide as the page: an address is long
	row.name = "network_fields"
	row.add_theme_constant_override("separation", 12)
	if not scr.in_game:
		row.add_child(_server_row())
	row.add_child(_local_server_row())
	box.add_child(row)
	scr._controls._pref_rows(box, UiPrefs.rows(["clipboard_code"] if scr.in_game else ["online_rooms", "clipboard_code"]), UiPrefs.get_value, UiPrefs.set_value, "ui/", scr.PAGE_NETWORK)
	scr._voice._fill_voice(box)


# The local game's server (the Local game screen's address field starts from it): host or host:port, stored as soon as it is valid
func _local_server_row() -> Control:
	var edit := UI.edit()
	edit.name = "LocalServerEdit"
	edit.custom_minimum_size.x = 260
	edit.text = str(scr.cfg.get_value("portal", "local_server", Settings.server(scr.cfg)))
	var err := UI.label("", "ErrorLabel")
	err.name = "LocalServerError"
	err.visible = false
	edit.text_changed.connect(func(t: String):
		var parsed: Dictionary = {} if t.strip_edges() == "" else preload("res://portal.gd").parse_server(t)
		var why: String = str(parsed.get("error", ""))
		err.text = why
		err.visible = why != ""
		if why == "":
			scr.cfg.set_value("portal", "local_server", t.strip_edges())
			preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path))
	var col := _labelled(UI.label(Lang.t("Local game server"), "DimLabel"), edit)
	_cover.secret(edit)
	col.add_child(_cover.button())
	col.add_child(_note(Lang.t("For games on your own network with a server of your own. Most people leave it as it is.")))
	col.add_child(err)
	return col.get_parent()


# My game: what is the player's own whatever the save file (the speed, the catalog's "portal" options, the achievements switch and, inside
# a game, their list). The same page in the lobby, in a save file's settings and in a game.
func _fill_mygame(box: VBoxContainer) -> void:
	box.add_child(_note(Lang.t("Yours only, in all your save files. The rules of one save file are under Rules.")))
	GameLanguageCard.fill(scr, box)
	scr._controls._pref_rows(box, ExtrasPrefs.on_page(scr.PAGE_MYGAME), scr.extras.value, scr._change_extras, "extras/", scr.PAGE_MYGAME)
	_fill_catalog(scr.PAGE_MYGAME, box)
	var on: bool = is_same(scr.cfg.get_value("achievements", "on", true), true)
	var holder := {}
	var spec := {"id": "own_achievements", "kind": "bool", "label": Lang.t("Achievements"), "default": true,
		"desc": Lang.t("Track the achievements while you play (the list is in the menu).")}
	spec.commit = func(v: Variant):
		scr.cfg.set_value("achievements", "on", v == true)
		preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path)
		if holder.h.has("show"): # the commit can rebuild the page, which strips the old row's handle (OptionRow.build)
			holder.h.show.call(v == true)
		scr.achievements_changed.emit(v == true)
	var h: Dictionary = OptionRow.build(spec)
	holder.h = h
	h.show.call(on)
	box.add_child(h.node)
	scr._nav._reg("own_achievements", h.node, Lang.t("Achievements"), scr.PAGE_MYGAME)
	scr._controls._pref_rows(box, UiPrefs.rows(["achievement_toasts"]), UiPrefs.get_value, UiPrefs.set_value, "ui/", scr.PAGE_MYGAME)
	if scr.in_game:
		var open = UI.button(Lang.t("Open achievements"), func(): scr.achievements_requested.emit())
		open.name = "open_achievements"
		box.add_child(open)
	var reset = scr.pages[scr.PAGE_MYGAME].get("reset")
	if reset != null and reset.get_parent() == box:
		box.move_child(reset, -1) # it resets the whole page, so it closes it


# Show the other game's settings (the held ones are written to their own section first)
func set_slot(n: int) -> void:
	if scr.in_game or not scr.settings.use_slot(scr.cfg, n):
		return
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path)
	for page in [Settings.PAGE_COMMON, Settings.PAGE_CONVENIENCE, Settings.PAGE_CHEATS]:
		scr._refill_page(page)


# The online server (it was a field in the lobby's Play card): host or host:port, stored as soon as it is valid, with the reason under
# the field while it is not. The Local game screen has its own address field.
func _server_row() -> Control:
	var edit := UI.edit()
	edit.name = "ServerEdit"
	edit.custom_minimum_size.x = 260
	edit.text = Settings.server(scr.cfg)
	var err := UI.label("", "ErrorLabel")
	err.name = "ServerError"
	err.visible = false
	edit.text_changed.connect(func(t: String):
		var why = Settings.set_server(scr.cfg, t)
		err.text = why
		err.visible = why != ""
		if why == "":
			preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path))
	var col := _labelled(UI.label(Lang.t("Game server"), "DimLabel"), edit)
	_cover.secret(edit)
	col.add_child(_cover.button())
	col.add_child(_note(Lang.t("Where games over the internet meet. Most people leave it as it is.")))
	col.add_child(err)
	return col.get_parent()


# The portal language (docs/settings.md "Language"): Automatic follows the system, a language overrides it. Takes effect at
# once: the screens are rebuilt by main.gd (language_changed) and the OBS page labels follow with the next feed.
func _language_row() -> Control:
	var head := HBoxContainer.new() # the caption and an "i" with the mixed-language note (no inline explanation)
	head.name = "language_head"
	head.add_theme_constant_override("separation", 8)
	head.add_child(UI.label(Lang.t("Language"), "DimLabel", false))
	head.add_child(UI.info_button(Lang.t("Language"), Lang.t(scr.MIXED_LANGUAGE_NOTE)))
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "LanguagePick"
	pick.custom_minimum_size = Vector2(260, 56)
	pick.clip_text = true
	pick.fit_to_longest_item = false
	pick.add_item(Lang.t("Automatic"), 0)
	for i in Lang.CODES.size():
		var c: String = Lang.CODES[i]
		# the popup says which languages are machine translations; the closed button below keeps the plain name (it is short on a phone)
		pick.add_item(Lang.NAMES[c] + (" · " + Lang.t("Machine translation") if Lang.is_machine(c) else ""), i + 1)
	var stored = Lang.stored(scr.cfg)
	pick.select(0 if stored == Lang.AUTO else Lang.CODES.find(stored) + 1)
	if stored != Lang.AUTO:
		pick.text = Lang.NAMES[stored]
	pick.item_selected.connect(func(i: int): scr.set_language(Lang.AUTO if i == 0 else Lang.CODES[i - 1]))
	var col := _labelled(head, pick)
	if Lang.is_machine(Lang.code):
		col.add_child(UI.machine_tag(Lang.t(scr.MACHINE_NOTE)))
	return col.get_parent()


# The "UI size" (on phones and tablets too): Small / Normal / Large (and Extra large on a big PC screen) multiply the scale of ui_scale.gd. Live:
# main.gd re-fits the window at once.
func _ui_size_row() -> Control:
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "UiSizePick"
	pick.custom_minimum_size = Vector2(260, 56)
	var sizes := Settings.ui_sizes(scr.cfg)
	for i in sizes.size():
		pick.add_item(Settings.ui_size_label(sizes[i][0]), i)
	pick.select(sizes.find_custom(func(e): return e[0] == Settings.ui_size(scr.cfg)))
	pick.item_selected.connect(func(i: int): scr.set_ui_size(sizes[i][0]))
	return _labelled(UI.label(Lang.t("UI size"), "DimLabel", false), pick).get_parent()


# The theme (set on the General page of the options menu): System follows the device, Dark and Light
# pin it. Live: the shared Theme is refilled in place (ui_prefs.gd, ui_theme.gd), no screen restart.
func _theme_row() -> Control:
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "ThemePick"
	pick.custom_minimum_size = Vector2(260, 56)
	for i in UiPrefs.THEMES.size():
		pick.add_item(UiPrefs.theme_label(UiPrefs.THEMES[i]), i)
	pick.select(UiPrefs.THEMES.find(UiPrefs.theme()))
	pick.item_selected.connect(func(i: int): scr.choose_theme(UiPrefs.THEMES[i]))
	return _labelled(UI.label(Lang.t("Theme"), "DimLabel", false), pick).get_parent()


func choose_theme(id: String) -> void:
	UiPrefs.load_from(scr.cfg, scr.config_path)
	UiPrefs.choose_theme(id)


func _contrast_row() -> Control:
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "ContrastPick"
	pick.custom_minimum_size = Vector2(260, 56)
	pick.add_item(Lang.t("Standard"), 0)
	pick.add_item(Lang.t("High"), 1)
	pick.select(UiPrefs.CONTRASTS.find(UiPrefs.contrast()))
	pick.item_selected.connect(func(i: int):
		UiPrefs.load_from(scr.cfg, scr.config_path)
		UiPrefs.set_contrast(UiPrefs.CONTRASTS[i]))
	return _labelled(UI.label(Lang.t("Contrast"), "DimLabel", false), pick).get_parent()


# The type's style: Modern is Atkinson Hyperlegible Next everywhere, Pixel keeps the portal's pixel face on the wordmark and
# titles, Full pixel draws every text in it. Live, like the theme.
func _style_row() -> Control:
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "StylePick"
	pick.custom_minimum_size = Vector2(260, 56)
	for i in UiPrefs.STYLES.size():
		pick.add_item(UiPrefs.style_label(UiPrefs.STYLES[i]), i)
	pick.select(UiPrefs.STYLES.find(UiPrefs.style()))
	pick.item_selected.connect(func(i: int):
		UiPrefs.load_from(scr.cfg, scr.config_path)
		UiPrefs.set_value("style", UiPrefs.STYLES[i]))
	return _labelled(UI.label(Lang.t("Style"), "DimLabel", false), pick).get_parent()


func set_ui_size(id: String) -> void:
	Settings.set_ui_size(scr.cfg, id)
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path)
	scr.ui_size_changed.emit()


# Stores the language choice ("auto" or a code) with the other prefs, switches the table and tells main.gd to rebuild
func set_language(pref: String) -> void:
	Lang.save_to(scr.cfg, pref)
	Lang.set_code(Lang.resolve(pref))
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path)
	scr.language_changed.emit()


# Search field, sections (only those with a live option), the "nothing matches" note and "Reset this page" for a catalog page
func _fill_catalog(page: String, box: VBoxContainer) -> void:
	for id in scr.rows.keys():
		if scr.rows[id].page == page:
			scr.rows.erase(id)
	for k in scr.secs.keys():
		if scr.secs[k].page == page:
			scr.secs.erase(k)
	if _entries(page).is_empty():
		if scr.scope != scr.SCOPE_LOBBY and page != scr.PAGE_MYGAME: # the lobby's line above says where the rules are
			box.add_child(_note(Lang.t("No options here yet.")))
		return
	var sections: Array = scr.settings.sections_of(page, _owner(page))
	var all: Array = []
	for sec in sections:
		all.append_array(sec.entries)
	var page_badge := _common_badge(all) # said once at the top where every row of the page carries it
	if page_badge != "":
		box.add_child(_badge_line("badge_page", page_badge))
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 10)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(list)
	for sec in sections:
		var node := VBoxContainer.new()
		node.name = "section_" + sec.id
		var header = UI.button("", func(): scr._toggle_section(page, sec.id))
		header.name = "head_" + sec.id
		header.alignment = HORIZONTAL_ALIGNMENT_LEFT
		header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long section title wraps inside a narrow page (the rail takes 220 units)
		node.add_child(header)
		var body := GridContainer.new()
		body.name = "body_" + sec.id
		body.columns = 1
		body.add_theme_constant_override("h_separation", 16)
		body.add_theme_constant_override("v_separation", 14)
		body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var said := page_badge
		if said == "":
			said = _common_badge(sec.entries)
		var badge_line: Label = null
		if said != "" and page_badge == "":
			badge_line = _badge_line("badge_section_" + sec.id, said)
			node.add_child(badge_line)
		node.add_child(body)
		list.add_child(node)
		var s := {"page": page, "id": sec.id, "node": node, "header": header, "body": body, "title": sec.title, "entries": sec.entries,
			"badge": badge_line, "door": null}
		scr.secs["%s|%s" % [page, sec.id]] = s
		for e in sec.entries:
			if e.get("stand_in", false):
				var card := _stand_in_row()
				scr.rows[e.id] = {"page": page, "entry": e, "node": card, "busy": true} # busy: _sync_row has nothing to show
				body.add_child(card)
			else:
				body.add_child(_option(page, e, said == ""))
		if sec.entries.any(func(e): return Settings.is_rnd(e.id)):
			s.door = _randomizer_door(page, sec)
			node.add_child(s.door) # not in the body: a section the player finds closed still names it
	var empty := _none_here("no_match")
	empty.hide()
	box.add_child(empty)
	scr.pages[page].empty = empty
	var reset = UI.button(Lang.t("Reset this page"), func(): scr._ask_reset_page(page), "danger_ghost") # it asks first, and the dialog has the solid red one
	reset.name = "reset_page"
	reset.visible = not _read_only(page)
	box.add_child(reset)
	scr.pages[page].reset = reset
	scr._apply_filter(page)
	for r in scr.rows.values():
		if r.page == page:
			_sync_row(r)
	_set_columns.call_deferred(page)


# A save file that already holds a game shows its rules without letting them change; the player's own options are not among them
func _read_only(page: String) -> bool:
	return scr.read_only and page != scr.PAGE_MYGAME


# The options this screen lists on a catalog page: My game always the player's own; on the others the portal's home lists the portal-owned
# ones, a slot's own page (not in a game) the slot-owned ones, any other screen all of them
func _owner(page := "") -> String:
	if page == scr.PAGE_MYGAME:
		return Settings.OWNER_PORTAL
	if scr.scope == scr.SCOPE_LOBBY:
		return Settings.OWNER_PORTAL
	if scr.scope == scr.SCOPE_SAVE and not scr.in_game:
		return Settings.OWNER_SLOT
	return ""


func _entries(page: String) -> Array[Dictionary]:
	return scr.settings.live_entries(page, _owner(page))


func _collapsed(page: String, id: String) -> bool:
	var fallback: bool = _entries(page).size() > scr.OPEN_MAX
	return is_same(scr.cfg.get_value(scr.UI_SECTION, scr._ui_key(page, id), fallback), true)


func _ui_key(page: String, id: String) -> String:
	return page.to_lower().replace(" ", "_") + "_" + id


func _toggle_section(page: String, id: String) -> void:
	scr.cfg.set_value(scr.UI_SECTION, scr._ui_key(page, id), not scr._collapsed(page, id))
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path) # atomic: a crash never leaves it half-written
	scr._apply_filter(page)


# What the search field says: options whose label or name holds the text stay (their section opens whatever the player collapsed);
# the other options and the sections left without any are hidden. Empty text: the sections as the player left them.
func _apply_filter(page: String) -> void:
	var any := false
	for s in scr.secs.values():
		if s.page != page:
			continue
		var n := 0
		for e in s.entries:
			var hit: bool = scr._nav._level_ok(e.id)
			hit = hit and not _mode_hidden(e)
			scr.rows[e.id].node.visible = hit
			n += 1 if hit else 0
		var doored := false
		if s.door != null: # the level hides every randomizer option: the section still shows that there is one, and the way to it
			var theirs: Array = s.entries.filter(func(e): return Settings.is_rnd(e.id) and not _mode_hidden(e))
			doored = not theirs.is_empty() and theirs.all(func(e): return not scr.rows[e.id].node.visible)
			s.door.visible = doored
		var open: bool = not scr._collapsed(page, s.id)
		s.header.visible = n > 0 # a section with nothing but the door has no heading: the door carries the name
		s.node.visible = n > 0 or doored
		s.body.visible = open and n > 0
		if s.badge != null:
			s.badge.visible = open
		var named: String = Lang.t(s.title)
		# without the letter of docs/settings.md, where the title has one: a page shows some of them only
		s.header.text = "%s (%d)" % [named.substr(3) if str(s.title).substr(1, 2) == ". " else named, n]
		s.header.icon = UITheme.chevron(open) # a chevron, down when open and right when closed
		s.header.set_meta("open", open)
		any = any or n > 0 or doored
	var empty: Control = scr.pages[page].empty
	if empty != null:
		empty.visible = not any
	var reset: Button = scr.pages[page].get("reset")
	if reset != null: # a page that shows no option at this level offers nothing to reset (it sat, large and red, under "No options at this level")
		reset.visible = any and not _read_only(page)


# Where the mod's randomizer can replace the game's own, only one of the two shows: the game's own note (the stand-in row) while
# "ours" is off, the mod's rnd_* rows while it is on. The choice itself (rnd_ours) always shows.
func _mode_hidden(e: Dictionary) -> bool:
	if not scr.settings.ours_offered():
		return false
	var on: bool = scr.settings.entry("rnd_ours").is_empty() == false and _shown(scr.settings.entry("rnd_ours")) == "on"
	if e.get("stand_in", false):
		return on
	return Settings.is_rnd(e.id) and e.id != "rnd_ours" and not on


# Two columns of options when the page is wide enough for two, one otherwise
func _set_columns(page: String) -> void:
	var w: float = scr.pages[page].scroll.size.x
	for s in scr.secs.values():
		if s.page == page:
			s.body.columns = 2 if w >= scr.COLUMN_MIN * 2.0 else 1


# One option: the label (or the switch) with its Default button, the control, a one-line description, the shared marker and the
# pending-request line. Controls are named ctl_<id>; what they show is _sync_row's job.
func _option(page: String, e: Dictionary, badged: bool) -> Control:
	var kind := Settings.kind_of(e)
	var sup = scr.settings.support_of(e.id)
	var grey: bool = scr.settings.show_unsupported and sup.template != "" # the game cannot take it: greyed, with the game's name
	var owned: bool = scr.settings.is_owned(e.id) # hack configuration: the hack decides it
	var spec := {"id": e.id, "kind": kind, "label": Lang.t(e.label), "default": e.default, "scope": _scope_text(e, owned) if badged else ""}
	if e.get("desc", "") != "":
		spec.desc = Lang.t(e.desc)
	if e.get("shared", false):
		spec.scope_name = "shared_" + e.id
	if kind == "choice":
		spec.values = scr.settings.offered_values(e).map(func(pair): return [pair[0], Lang.t(pair[1])])
		if e.get("icons", "") == "skin":
			spec.icon_of = SkinTones.swatch
		elif e.get("icons", "") == "clothes":
			spec.icon_of = SkinTones.clothes_swatch
		elif e.get("icons", "") == "hair":
			spec.icon_of = SkinTones.hair_swatch
	elif kind == "number":
		spec.min = e.min
		spec.max = e.max
		spec.step = e.step
		spec.clamp = func(v: Variant) -> Variant: return Settings.clamp_number(e, v)
		spec.fmt = func(v: Variant) -> String: return scr.settings.value_text(e.id, v)
		if e.has("on_min"):
			spec.on_min = e.on_min
	var holder := {}
	spec.commit = func(v: Variant): scr._commit(holder.r, v)
	if e.get("pick", "") == "species":
		spec.kind = "pick"
		spec.open = func(): _open_species(holder.r)
	var r: Dictionary = OptionRow.build(spec)
	holder.r = r
	r.page = page
	r.entry = e
	r.locked = grey or owned or _read_only(page)
	r.grey = grey or owned
	var card: VBoxContainer = r.body
	r.node.set_meta("opt_id", str(e.id))
	if e.has("experimental") and not grey: # a setting still experimental (Extreme+) carries the mark under its control
		card.add_child(scr._controls._experimental(e.experimental))
	if grey:
		OptionRow.add_reason(r, Lang.t("Not supported by %s") % scr.settings.game_name, "unsupported_" + e.id)
	if owned:
		OptionRow.add_reason(r, scr.settings.owned_text(e.id), "owned_" + e.id)
	if scr.settings.is_limited(e.id) and not (grey and scr.settings.why(e.id) == ""): # this game limits it (or a value of it): the row stays selectable, a "Why?" tag explains
		var tag := _why_tag(e.id)
		card.add_child(tag)
	var pending := _note("")
	pending.name = "pending_" + e.id
	pending.hide()
	card.add_child(pending)
	r.pending = pending
	var silent := _note("") # another option is in force instead of this one: the row still answers, and says so
	silent.name = "silent_" + e.id
	silent.hide()
	card.add_child(silent)
	r.silent = silent
	scr.rows[e.id] = r
	if r.locked: # the controls stay where they are but do not answer; the reason line says why (no dimming)
		OptionRow.lock(r)
	return r.node


# The badge every one of these rows carries, "" when they differ (or there is only one: it stays on its row)
func _common_badge(entries: Array) -> String:
	var seen: Array = entries.filter(func(e): return not e.get("stand_in", false)).map(func(e): return _scope_text(e, scr.settings.is_owned(e.id)))
	return seen[0] if seen.size() > 1 and seen.all(func(t): return t == seen[0]) else ""


func _badge_line(node_name: String, text: String) -> Label:
	var l := UI.label(text, "DimLabel", true)
	l.name = node_name
	return l


# "Randomizer" in the Basic level, where every one of its options is an Advanced one: pressing it shows them, at their place
func _randomizer_door(page: String, sec: Dictionary) -> Control:
	var card := UI.option_box()
	card.get_parent().name = "randomizer_door"
	card.add_child(UI.option_name(Lang.t("Randomizer")))
	var go := UI.button(Lang.t("Show the Advanced options"), func(): _open_randomizer(page, sec))
	go.name = "open_randomizer"
	go.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	UI.speak(go, "%s: %s" % [Lang.t("Randomizer"), Lang.t("Show the Advanced options")])
	card.add_child(go)
	return card.get_parent()


func _open_randomizer(page: String, sec: Dictionary) -> void:
	scr.set_level("advanced")
	for e in sec.entries:
		if Settings.is_rnd(e.id) and not _mode_hidden(e):
			scr._nav._go_to(e.id)
			var ctl: Control = scr.rows[e.id].node.find_child("ctl_" + e.id, true, false)
			UI.focus_soon(ctl if ctl != null else scr.level_pick)
			return


# The list of a species row; what another species row already holds is shown with the reason and cannot be taken
func _open_species(r: Dictionary) -> void:
	if r.get("locked", false):
		return
	var e: Dictionary = r.entry
	var taken := {}
	var why := [Lang.t("Already in the first ball"), Lang.t("Already in the second ball"), Lang.t("Already in the third ball")]
	for i in why.size():
		var other: Dictionary = scr.settings.entry("starter_%d" % (i + 1))
		if other.is_empty() or other.id == e.id:
			continue
		var nat := int(_shown(other))
		if nat > 0:
			taken[nat] = why[i]
	SpeciesPicker.open(scr, Lang.t(e.label), scr.settings.rom_file, scr.settings.rom_game, int(_shown(e)), taken,
		func(nat: int): _commit(r, nat))


# The badge of a row: whose the option is (spec (c): This device, Only you, Save file, Host decides, Hack decides)
func _scope_text(e: Dictionary, owned: bool) -> String:
	if owned:
		return Lang.t("Hack decides")
	if e.get("shared", false):
		return Lang.t("Host decides")
	if e.get("owner", "slot") == "portal":
		return Lang.t("Only you")
	return Lang.t("Save file")


# Shows the row as it stands: the host's value for a guest on a shared option, otherwise this player's; the Default button when it
# differs from the default; the guest's pending request
func _sync_row(r: Dictionary) -> void:
	if r.busy or not r.has("show"): # a row whose card left the tree has lost its show closure (OptionRow.build)
		return
	var e: Dictionary = r.entry
	var v: Variant = _shown(e)
	r.show.call(v)
	r.reset.visible = _differs(e, v) and not r.get("locked", false)
	var asked: Variant = scr._pending(e.id) if e.get("shared", false) else null # the host's change of a locked rule waits too (5b)
	r.pending.visible = asked != null
	r.pending.text = "" if asked == null else (Lang.t("Pending: you asked for \"%s\". Waiting for the host to answer.") if scr.is_guest() else Lang.t("Pending: you asked for \"%s\". Waiting for your partner to answer.")) % scr.settings.value_text(e.id, asked)
	var ai: Dictionary = scr.settings.entry("trainer_ai")
	var by: String = "" if ai.is_empty() or r.get("grey", false) else scr.settings.silenced_by(e.id, _shown(ai))
	r.silent.visible = by != ""
	r.silent.text = "" if by == "" else Lang.t("No effect while \"%s\" is set to \"%s\".") % [Lang.t(ai.label), scr.settings.value_text(by, _shown(ai))]


func _differs(e: Dictionary, v: Variant) -> bool:
	if Settings.kind_of(e) == "number":
		return not is_equal_approx(float(v), float(e.default))
	return v != e.default


func _commit(r: Dictionary, v: Variant) -> void:
	if r.get("locked", false):
		return # greyed (unsupported, the hack's, or a started slot's view): a control that was disabled cannot get here, a check can
	scr._change(r.entry.id, v)
	_sync_row(r) # a guest's request leaves the host's value on show until the host answers
	if r.entry.id == "trainer_ai": # the rows it leaves without effect say so at once
		for id in scr.rows:
			_sync_row(scr.rows[id])
	if scr.profile_grey.is_valid():
		scr.profile_grey.call() # the card's "In force" line follows a change made by hand
	_explain_pick(r.entry, v)


func _ask_reset_page(page: String) -> void:
	Notices.open("D36", scr, {"page": Lang.t(page)}, {"reset": func(): _reset_page(page)})


# Every changed option of the page goes back to its default; a guest's shared ones go to the host as requests
func _reset_page(page: String) -> void:
	for e in _entries(page):
		if not scr.rows[e.id].get("locked", false) and _differs(e, _shown(e)):
			scr._commit(scr.rows[e.id], e.default)
	if page == scr.PAGE_MYGAME: # the cards of the page that are not in the catalog
		for e in ExtrasPrefs.on_page(page):
			scr._change_extras(e.id, e.default)
		for e in UiPrefs.rows(["achievement_toasts"]):
			UiPrefs.set_value(e.id, e.default)
		scr.cfg.set_value("achievements", "on", true)
		preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path)
		scr.achievements_changed.emit(true)
		scr._later(scr._refill_page.bind(page))


# What a row shows: a guest sees the host's real value of a shared setting, anyone else their own
func _shown(e: Dictionary) -> Variant:
	if scr.is_guest() and e.get("shared", false) and scr.view.get("shared", {}).has(e.id):
		return scr.view.shared[e.id]
	return scr.settings.values[e.id]


func _change(id: String, v: Variant) -> void:
	if scr.is_guest() and scr.settings.is_shared(id):
		scr.requested.emit(id, v) # nothing changes here: the host answers
		return
	scr.settings.set_value(id, v, Time.get_datetime_string_from_system(false, true))
	_save()
	if id == "rnd_ours" and scr.rows.has(id):
		scr._apply_filter(scr.rows[id].page) # the game's own note and the mod's rows swap
		scr._cheats._rebuild_profiles_card()
		scr._cheats._rebuild_hack_card() # the hack's own randomizer is not used while the mod's is on
	scr.changed.emit(id, v)


func _save() -> void:
	scr.settings.save_to(scr.cfg)
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path) # atomic: a crash never leaves it half-written


func _note(text: String) -> Label:
	return UI.label(text, "DimLabel")


# What a page says while every option of it is above the first level, with the button that shows them
func _none_here(id: String) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.name = id
	v.add_theme_constant_override("separation", 10)
	v.add_child(_note(Lang.t("Every option of this page is an Advanced one.")))
	var more := UI.button(Lang.t("Show the Advanced options"), func():
		scr.set_level("advanced")
		scr.level_pick.grab_focus()) # this button is gone now: the focus goes to what changed
	more.name = "show_advanced"
	more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(more)
	return v


# The small "Why?" button under a limited row; it opens the reason notice with the whole option's reason, or with the chosen value's, or with each limited value's
func _why_tag(id: String) -> Button:
	var b := UI.button(Lang.t("Why?"), func(): _open_why(id))
	b.name = "why_" + id
	b.flat = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.theme_type_variation = "QuietButton"
	return b


# The title of the reason notice: "<option> on <game>", or the option alone while no game is selected
func _why_title(name_text: String) -> String:
	if scr.settings.game_name == "":
		return name_text
	return Lang.t("%s on %s") % [name_text, scr.settings.game_name]


# The row for the mod's randomizer where the game has its own: a name and a tag that opens the game's reason
func _stand_in_row() -> Control:
	var card := UI.option_box()
	card.get_parent().name = "opt_randomizer"
	card.add_child(UI.option_name(Lang.t("Randomizer")))
	var tag = UI.button(Lang.t("This game's own"), func(): _open_why_text(_why_title(Lang.t("Randomizer")), scr.settings.why("rnd_seed")))
	tag.name = "why_randomizer"
	tag.flat = true
	tag.alignment = HORIZONTAL_ALIGNMENT_LEFT
	tag.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	tag.theme_type_variation = "QuietButton"
	card.add_child(tag)
	return card.get_parent()


func _open_why_text(title_text: String, body_text: String) -> void:
	Notices.open("D45", scr, {"title": title_text, "body": body_text}, {})


# The tag of a row was pressed: the chosen value's line when that value is limited, else the whole option's, else every limited value's
func _open_why(id: String) -> void:
	var e = scr.settings.entry(id)
	var name_text = scr.settings.title(id)
	var cur: Variant = _shown(e)
	var body := ""
	if scr.settings.is_hidden(id) or scr.settings.unavailable.has(id):
		body = scr.settings.why(id)
	elif scr.settings.why(id, cur) != "" and cur != e.default:
		body = scr.settings.why(id, cur)
	else:
		var lines := PackedStringArray()
		for pair in scr.settings.limited_values(id):
			lines.append("%s: %s" % [scr.settings.value_text(id, pair[0]), pair[1]])
		body = "\n".join(lines)
	_open_why_text(_why_title(name_text), body)


func _explain_pick(e: Dictionary, v: Variant) -> void:
	if _differs(e, v) == false:
		return
	var whole: bool = scr.settings.is_hidden(e.id) or scr.settings.unavailable.has(e.id)
	var t = scr.settings.why(e.id) if whole else scr.settings.why(e.id, v)
	if t != "":
		_open_why_text(_why_title(scr.settings.title(e.id)), t)
