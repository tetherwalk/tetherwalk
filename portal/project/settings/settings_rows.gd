# SPDX-License-Identifier: GPL-3.0-or-later

# The option rows of the settings screen: the catalog pages (collapsible sections, search filter, Default buttons), the personal rows of
# the General, Network and My game pages (language, theme, UI size, server, save slot) and the "why is this locked" explanations.
# Created by settings_screen.gd, which keeps the state and delegates here.
extends RefCounted

const Lang := preload("res://lang.gd")
const Notices := preload("res://notices.gd")
const OptionRow := preload("res://option_row.gd")
const Settings := preload("res://settings.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


# A name with its choice under it, as wide as the longest of the two (two of them share a line only where the page is wide)
func _labelled(caption: Control, control: Control) -> BoxContainer:
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.add_child(caption)
	row.add_child(control)
	var words: Label = caption if caption is Label else caption.find_children("*", "Label", false, false)[0]
	if control is OptionButton:
		UI.speak_option(control, words.text)
	else:
		UI.speak(control, words.text)
	return row


# General: the device's look and language, the first-run assistant, the performance overlay (in a game)
func _fill_general(box: VBoxContainer) -> void:
	box.add_child(_note(Lang.t("How this device looks and speaks. Only this device: nothing here is sent to your partner.")))
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 32)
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
	scr._controls._pref_rows(box, UiPrefs.rows(["density", "date_format", "reduce_motion", "background", "toast_secs", "confirm_quit"]), UiPrefs.get_value, UiPrefs.set_value, "ui/", scr.PAGE_GENERAL)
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
	scr._controls._pref_rows(box, UiPrefs.rows(["clipboard_code"]), UiPrefs.get_value, UiPrefs.set_value, "ui/", scr.PAGE_NETWORK)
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
	col.add_child(_note(Lang.t("For games on your own network with a server of your own. Most people leave it as it is.")))
	col.add_child(err)
	return col


# My game: the achievements switch (and, inside a game, the list)
func _fill_mygame(box: VBoxContainer) -> void:
	box.add_child(_note(Lang.t("Your own game. The text and play rules that belong to a save file are under Rules.")))
	var on: bool = is_same(scr.cfg.get_value("achievements", "on", true), true)
	var holder := {}
	var spec := {"id": "own_achievements", "kind": "bool", "label": Lang.t("Achievements"), "default": true, "scope": Lang.t("This device"),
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
	col.add_child(_note(Lang.t("Where games over the internet meet. Most people leave it as it is.")))
	col.add_child(err)
	return col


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
	return col


# The "UI size" (on phones and tablets too): Small / Normal / Large multiply the scale of ui_scale.gd. Live:
# main.gd re-fits the window at once.
func _ui_size_row() -> Control:
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "UiSizePick"
	pick.custom_minimum_size = Vector2(260, 56)
	for i in Settings.UI_SIZES.size():
		pick.add_item(Settings.ui_size_label(Settings.UI_SIZES[i][0]), i)
	pick.select(Settings.UI_SIZES.find_custom(func(e): return e[0] == Settings.ui_size(scr.cfg)))
	pick.item_selected.connect(func(i: int): scr.set_ui_size(Settings.UI_SIZES[i][0]))
	return _labelled(UI.label(Lang.t("UI size"), "DimLabel", false), pick)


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
	return _labelled(UI.label(Lang.t("Theme"), "DimLabel", false), pick)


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
	return _labelled(UI.label(Lang.t("Contrast"), "DimLabel", false), pick)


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
	return _labelled(UI.label(Lang.t("Style"), "DimLabel", false), pick)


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
		box.add_child(_note(Lang.t("No options here yet.")))
		return
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 10)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(list)
	for sec in scr.settings.sections_of(page, _owner()):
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
		node.add_child(body)
		list.add_child(node)
		scr.secs["%s|%s" % [page, sec.id]] = {"page": page, "id": sec.id, "node": node, "header": header, "body": body, "title": sec.title, "entries": sec.entries}
		for e in sec.entries:
			if e.get("stand_in", false):
				var card := _stand_in_row()
				scr.rows[e.id] = {"page": page, "entry": e, "node": card, "busy": true} # busy: _sync_row has nothing to show
				body.add_child(card)
			else:
				body.add_child(_option(page, e))
	var empty := _none_here("no_match")
	empty.hide()
	box.add_child(empty)
	scr.pages[page].empty = empty
	var reset = UI.button(Lang.t("Reset this page"), func(): scr._ask_reset_page(page), "danger_ghost") # it asks first, and the dialog has the solid red one
	reset.name = "reset_page"
	reset.visible = not scr.read_only
	box.add_child(reset)
	scr.pages[page].reset = reset
	scr._apply_filter(page)
	for r in scr.rows.values():
		if r.page == page:
			_sync_row(r)
	_set_columns.call_deferred(page)


# The options this screen lists on a catalog page: the portal's home lists the portal-owned ones, a slot's own page (not in a game) the
# slot-owned ones, any other screen all of them
func _owner() -> String:
	if scr.scope == scr.SCOPE_LOBBY:
		return Settings.OWNER_PORTAL
	if scr.scope == scr.SCOPE_SAVE and not scr.in_game:
		return Settings.OWNER_SLOT
	return ""


func _entries(page: String) -> Array[Dictionary]:
	return scr.settings.live_entries(page, _owner())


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
		var open: bool = not scr._collapsed(page, s.id)
		s.node.visible = n > 0
		s.body.visible = open
		s.header.text = "%s (%d)" % [Lang.t(s.title).substr(3), n] # without the letter of docs/settings.md: a page shows some of them only
		s.header.icon = UITheme.chevron(open) # a chevron, down when open and right when closed
		s.header.set_meta("open", open)
		any = any or n > 0
	var empty: Control = scr.pages[page].empty
	if empty != null:
		empty.visible = not any
	var reset: Button = scr.pages[page].get("reset")
	if reset != null: # a page that shows no option at this level offers nothing to reset (it sat, large and red, under "No options at this level")
		reset.visible = any and not scr.read_only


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
func _option(page: String, e: Dictionary) -> Control:
	var kind := Settings.kind_of(e)
	var sup = scr.settings.support_of(e.id)
	var grey: bool = scr.settings.show_unsupported and sup.template != "" # the game cannot take it: greyed, with the game's name
	var owned: bool = scr.settings.is_owned(e.id) # hack configuration: the hack decides it
	var spec := {"id": e.id, "kind": kind, "label": Lang.t(e.label), "default": e.default, "scope": _scope_text(e, owned)}
	if e.get("desc", "") != "":
		spec.desc = Lang.t(e.desc)
	if e.get("shared", false):
		spec.scope_name = "shared_" + e.id
	if kind == "choice":
		spec.values = e.values.map(func(pair): return [pair[0], Lang.t(pair[1])])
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
	var r: Dictionary = OptionRow.build(spec)
	holder.r = r
	r.page = page
	r.entry = e
	r.locked = grey or owned or scr.read_only
	r.grey = grey or owned
	var card: VBoxContainer = r.node
	card.set_meta("opt_id", str(e.id))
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
	scr.rows[e.id] = r
	if r.locked: # the controls stay where they are but do not answer; the reason line says why (no dimming)
		OptionRow.lock(r)
	return card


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


func _differs(e: Dictionary, v: Variant) -> bool:
	if Settings.kind_of(e) == "number":
		return not is_equal_approx(float(v), float(e.default))
	return v != e.default


func _commit(r: Dictionary, v: Variant) -> void:
	if r.get("locked", false):
		return # greyed (unsupported, the hack's, or a started slot's view): a control that was disabled cannot get here, a check can
	scr._change(r.entry.id, v)
	_sync_row(r) # a guest's request leaves the host's value on show until the host answers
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
	var card := VBoxContainer.new()
	card.name = "opt_randomizer"
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_constant_override("separation", 4)
	card.add_child(UI.label(Lang.t("Randomizer")))
	var tag = UI.button(Lang.t("This game's own"), func(): _open_why_text(_why_title(Lang.t("Randomizer")), scr.settings.why("rnd_seed")))
	tag.name = "why_randomizer"
	tag.flat = true
	tag.alignment = HORIZONTAL_ALIGNMENT_LEFT
	tag.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	tag.theme_type_variation = "QuietButton"
	card.add_child(tag)
	return card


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
