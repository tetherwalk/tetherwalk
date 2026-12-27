# SPDX-License-Identifier: GPL-3.0-or-later

# The Cheats page of the settings screen: the warning gate, the hack card, the named challenge profiles and the randomizer spoiler log.
# Created by settings_screen.gd, which keeps the state and delegates here.
extends RefCounted

const Gamepad := preload("res://gamepad.gd")
const HackCfg := preload("res://hack_cfg.gd")
const Lang := preload("res://lang.gd")
const Notices := preload("res://notices.gd")
const Profiles := preload("res://profiles.gd")
const Settings := preload("res://settings.gd")
const SpoilerLog := preload("res://spoiler_log.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


func _fill_cheats(box: VBoxContainer) -> void:
	box.add_child(scr._rows._note(Lang.t("Cheats only mark your own save, and only your game is changed.")))
	if scr.scope == scr.SCOPE_LOBBY:
		var where = scr._rows._note(Lang.t("Cheats are set in each save file."))
		where.name = "cheats_in_slots"
		box.add_child(where)
		return
	if scr.read_only and not scr.settings.cheats_activated:
		box.add_child(scr._rows._note(Lang.t("This save file already holds a save: its rules are shown but cannot be changed here. Delete the save file or start a new one with the same rules to change them.")))
		return
	if scr.settings.cheats_activated:
		var warn = scr._rows._note(Lang.t("Cheat mode is ON. This save is marked as having used cheats, for good."))
		warn.theme_type_variation = "WarnLabel"
		box.add_child(warn)
		scr._rows._fill_catalog(Settings.PAGE_CHEATS, box)
		box.add_child(scr._rows._note(Lang.t("Log of cheat mode (never erased):")))
		for l in scr.settings.cheats_log:
			box.add_child(scr._rows._note("  %s  %s" % [l.get("at", ""), Settings.log_text(str(l.get("what", "")))]))
		return
	box.add_child(scr._rows._note(Lang.t("Cheats create resources or break rules, and they mark the save permanently. To turn them on, type exactly: %s") % Settings.cheat_phrase()))
	var edit := UI.edit(Settings.cheat_phrase()) # the hint is the phrase to type, in the portal's language (the one the note above shows)
	edit.name = "cheat_phrase"
	UI.speak(edit, Lang.t("Cheat mode phrase"))
	edit.accessibility_description = Settings.cheat_phrase()
	UI.placeholder_or_nothing(edit) # on a narrow field it would be cut: the note above says it
	box.add_child(edit)
	var go := UI.button(Lang.t("Enable cheat mode..."), func(): pass, "danger")
	go.disabled = true
	box.add_child(go)
	edit.text_changed.connect(func(t: String): go.disabled = not Settings.phrase_ok(t))
	go.pressed.connect(func():
		Notices.open("D35", scr, {"warning": Lang.t(Settings.CHEAT_WARNING)}, {"on": func():
			scr.settings.activate_cheats(Time.get_datetime_string_from_system(false, true))
			scr._rows._save()
			scr._fill(Settings.PAGE_CHEATS, box)
			scr.changed.emit("", null)}))


# The card at the top of the slot's Common page on a hack that has systems of its own. "App configuration": the mod's rules decide, and the
# slot sets the hack's difficulty mode and its own randomizer's switches, which the client writes until the starter. "Hack configuration": the
# hack decides its overlapping systems (the rows it owns are greyed with the reason); the pair and challenge rules stay ours. The choice is
# fixed once the game has started (hack_config is LOCKED in lib/rules.lua). null on every other game.
func _hack_card() -> Control:
	var h = scr.settings.hack_id()
	if h == "":
		return null
	var editable = scr.scope != scr.SCOPE_LOBBY and not scr.in_game and not scr.read_only
	var on_hack = scr.settings.hack_config_on()
	var card := UI.option_box() # one box: the hack's configuration, its mode and its switches
	card.get_parent().name = "hack_card"
	card.add_theme_constant_override("separation", 6)
	card.add_child(UI.label(Lang.t("Configuration"), "HeadingLabel"))
	var e = scr.settings.entry("hack_config")
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "ctl_hack_config"
	UI.speak_option(pick, Lang.t("Configuration"))
	pick.set_meta("opt_id", "hack_config")
	pick.custom_minimum_size.y = 56
	pick.clip_text = true
	pick.fit_to_longest_item = false
	for i in e.values.size():
		pick.add_item(Lang.t(e.values[i][1]), i)
	pick.select(1 if on_hack else 0)
	pick.disabled = not editable
	pick.item_selected.connect(func(i: int):
		scr._change("hack_config", e.values[i][0])
		scr._later(_refill_common))
	card.add_child(pick)
	var what := Lang.t("The hack decides what overlaps with the mod: difficulty, randomizer, level caps and experience. Those options are greyed below; the pair and challenge rules stay the mod's.") if on_hack \
		else Lang.t("The mod's rules decide the difficulty and the randomizer. You can still set the hack's difficulty mode and the switches of its own randomizer here.")
	var what_note = scr._rows._note(what)
	what_note.name = "hack_card_note"
	card.add_child(what_note)
	if not editable:
		var fixed = scr._rows._note(Lang.t("Fixed once the game has started."))
		fixed.name = "hack_card_fixed"
		card.add_child(fixed)
	if on_hack or scr.in_game:
		return card.get_parent()
	# the mode the hack's new-game question gets
	var mode_pick := OptionButton.new()
	UI.scroll_popup(mode_pick)
	mode_pick.name = "ctl_hack_mode"
	mode_pick.set_meta("opt_id", "hack_mode")
	mode_pick.custom_minimum_size.y = 56
	mode_pick.clip_text = true
	mode_pick.fit_to_longest_item = false
	var modes := HackCfg.modes(h)
	mode_pick.add_item(Lang.t("Ask in the game"), 0)
	var at := 0
	for i in modes.size():
		mode_pick.add_item(str(modes[i][1]), i + 1)
		if modes[i][0] == scr.settings.values.hack_mode:
			at = i + 1
	mode_pick.select(at)
	mode_pick.disabled = not editable
	mode_pick.item_selected.connect(func(i: int): scr._change("hack_mode", "ask" if i == 0 else modes[i - 1][0]))
	card.add_child(scr._rows._named(VBoxContainer.new(), UI.label(Lang.t("Hack difficulty mode"), "DimLabel"), mode_pick))
	# the hack's own randomizer: ask in the game, or the switches set here
	var names := HackCfg.rnd_names(h)
	var rv = int(scr.settings.values.hack_rnd)
	var rnd_pick := OptionButton.new()
	UI.scroll_popup(rnd_pick)
	rnd_pick.name = "ctl_hack_rnd"
	rnd_pick.set_meta("opt_id", "hack_rnd")
	rnd_pick.custom_minimum_size.y = 56
	rnd_pick.clip_text = true
	rnd_pick.fit_to_longest_item = false
	rnd_pick.add_item(Lang.t("Ask in the game"), 0)
	rnd_pick.add_item(Lang.t("Choose the switches"), 1)
	rnd_pick.select(0 if rv < 0 else 1)
	rnd_pick.disabled = not editable
	rnd_pick.item_selected.connect(func(i: int):
		scr._change("hack_rnd", -1 if i == 0 else 0)
		_rebuild_hack_card())
	card.add_child(scr._rows._named(VBoxContainer.new(), UI.label(Lang.t("The hack's own randomizer"), "DimLabel"), rnd_pick))
	if rv >= 0:
		for i in names.size():
			var cb := CheckBox.new()
			cb.name = "rnd_bit_%d" % i
			cb.text = str(names[i])
			cb.set_pressed_no_signal(rv & (1 << i) != 0)
			cb.disabled = not editable
			cb.toggled.connect(func(on: bool):
				var mask = int(scr.settings.values.hack_rnd)
				if on:
					mask |= 1 << i
					var other := HackCfg.exclusive_of(h, i)
					if other >= 0:
						mask &= ~(1 << other) # Species and Scaled species are one question's two answers
				else:
					mask &= ~(1 << i)
				scr._change("hack_rnd", mask)
				_rebuild_hack_card())
			card.add_child(cb)
		var none = scr._rows._note(Lang.t("With no switch on, the hack's randomizer is off."))
		none.name = "hack_rnd_none"
		none.visible = rv == 0
		card.add_child(none)
	if scr.settings.ours_offered() and str(scr.settings.values.get("rnd_ours", "off")) == "on":
		var ours = scr._rows._note(Lang.t("The mod's randomizer is on: the hack's own is not used."))
		ours.name = "hack_rnd_ours"
		card.add_child(ours)
	return card.get_parent()


# The whole page again after another configuration was chosen, with the focus still on the control that chose it
func _refill_common() -> void:
	var old: Node = scr.find_child("hack_card", true, false)
	var focus_back: Callable = Gamepad.keep_focus(old.get_parent() as Control) if old != null else func(): pass
	scr._refill_page(Settings.PAGE_COMMON)
	focus_back.call()


# The card again, in place, after one of its choices changed what it offers
func _rebuild_hack_card() -> void:
	var old: Node = scr.find_child("hack_card", true, false)
	if old == null or old.get_parent() == null:
		return
	var at := old.get_index()
	var parent := old.get_parent()
	var focus_back := Gamepad.keep_focus(parent as Control) # a pad or the keyboard stays on the switch it just flipped
	parent.remove_child(old)
	old.queue_free()
	var card := _hack_card()
	if card != null:
		parent.add_child(card)
		parent.move_child(card, at)
	focus_back.call()


func _cheats_on() -> bool:
	return scr.settings.cheats_activated


# The randomizer's keys are closed once the game has started (the client says so: view.rnd_fixed)
func _locked() -> bool:
	return scr.in_game and scr.view.get("rnd_fixed", false) == true


# The card at the top of the Common page: a profile to pick and apply, the export and the import of a whole configuration
# The randomizer's spoiler log, offered only while the client hands the portal one (view.rnd_log, a String: what
# lib/randomizer.lua M.log_text builds). A game whose randomizer is off, and the hacks that have none, have no button.
func _spoiler_button() -> Button:
	var log_text: String = scr.view.get("rnd_log", "") if scr.view.get("rnd_log", "") is String else ""
	if log_text == "":
		return null
	var b := UI.button(Lang.t("Spoiler log"), func(): _open_spoiler(log_text))
	b.name = "spoiler_open"
	return b


func _open_spoiler(log_text: String) -> void:
	var screen: ColorRect = SpoilerLog.new()
	screen.name = "spoiler_log"
	screen.setup(log_text)
	screen.closed.connect(func(): screen.queue_free())
	var host: Node = scr.get_parent() # this screen is a container: the log goes over it, beside it in the first parent that is not one (it keeps the theme)
	while host is Container:
		host = host.get_parent()
	if host == null:
		host = scr.get_window()
	host.add_child(screen)
	# a method of the log and not a lambda that captured it: closed before the settings, the log takes this connection with it
	scr.tree_exiting.connect(screen.queue_free)


# A game with its own randomizer and the mod's turned off (the randomizer-only profiles wait for it)
func _rnd_closed() -> bool:
	return scr.settings.ours_offered() and scr._rows._shown(scr.settings.entry("rnd_ours")) != "on"


# The card again, in place, when the choice between the two randomizers changed which profiles are offered
func _rebuild_profiles_card() -> void:
	var old: Node = scr.find_child("profiles_card", true, false)
	if old == null or old.get_parent() == null:
		return
	var at := old.get_index()
	var parent := old.get_parent()
	parent.remove_child(old)
	old.queue_free()
	var card := _profiles_card()
	parent.add_child(card)
	parent.move_child(card, at)


func _profiles_card() -> Control:
	scr.profiles_closed = _rnd_closed()
	var card := VBoxContainer.new()
	card.name = "profiles_card"
	var head_row := HBoxContainer.new()
	var heading := UI.label(Lang.t("Profiles"), "HeadingLabel")
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head_row.add_child(heading)
	# The profiles are a horizontal list of cards; the drop-down below is kept (hidden) as the data model every caller drives
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "profile_pick"
	UI.speak_option(pick, Lang.t("Profiles"))
	pick.custom_minimum_size.y = 56
	pick.clip_text = true
	pick.fit_to_longest_item = false
	pick.visible = false
	var list = Profiles.available(_cheats_on(), scr.settings.lacks, _rnd_closed())
	for i in list.size():
		pick.add_item(Lang.t(list[i].name), i)
	# The card says which profile is in force, and the picker starts on it (it always started on "Original", so after an
	# Apply, reopening Settings read as if the profile had not been applied)
	var now_label := UI.label("", "")
	now_label.name = "profile_now"
	now_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var first := 0
	var in_force := profile_in_force()
	for i in list.size():
		if list[i].id == in_force.get("id", ""):
			first = i
	pick.select(first)
	# no inline explanation: the profile's description and the two notes sit behind one "i" button
	var desc = scr._rows._note(Profiles.text_of(list[first].id))
	desc.name = "profile_desc"
	desc.visible = false
	var help := UI.info_button(Lang.t("Profiles"), "")
	help.name = "profiles_info"
	var no_rnd = scr.settings.why("randomizer_profiles")
	var help_text := func() -> String:
		var parts: Array = [desc.text, Lang.t("A profile changes only the options it names, and asks first. The room's host decides the shared ones."), Lang.t(Profiles.NAMES_NOTE)]
		if no_rnd != "": # the randomizer profiles are not offered on a game with its own randomizer
			parts.append(no_rnd)
		return "\n\n".join(parts)
	for c in help.pressed.get_connections():
		help.pressed.disconnect(c.callable)
	help.pressed.connect(func(): UI.choice(Lang.t("Profiles"), help_text.call(), [{"text": Lang.t("OK"), "kind": "primary", "cancel": true}], {"name": "info_dialog"}))
	help.tooltip_text = ""
	head_row.add_child(help)
	card.add_child(head_row)
	# The cards wrap onto as many rows as they need: a sideways strip cut the last ones off on a phone, with nothing to say there were more
	var strip := VBoxContainer.new()
	strip.name = "profile_cards"
	var cards := HFlowContainer.new()
	cards.add_theme_constant_override("h_separation", 8)
	cards.add_theme_constant_override("v_separation", 8)
	strip.add_child(cards)
	var buttons: Array = []
	for i in list.size():
		var b := Button.new()
		b.name = "profile_card_%s" % list[i].id
		b.custom_minimum_size = Vector2(150, 76)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = false
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long translated name wraps inside the card
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var on_pick := func() -> void:
			pick.select(i)
			pick.item_selected.emit(i)
		b.pressed.connect(on_pick)
		cards.add_child(b)
		buttons.append(b)
		# a card never breaks a word of its name, whatever face the Style setting draws (Full pixel is the widest)
		b.tree_entered.connect(func(): UI.keep_words_whole(b, 150.0))
		UITheme.bind(b, func(_n): UI.keep_words_whole(b, 150.0))
	var apply = UI.button(Lang.t("Apply profile..."), func(): scr._ask_profile(list[pick.selected].id), "primary")
	apply.name = "profile_apply"
	# Audit row 70: a profile whose options already hold its values has nothing to apply, so its card is greyed out and
	# Apply waits for another one, instead of answering "changes nothing" afterwards
	var grey := func() -> void:
		if not is_instance_valid(pick) or not is_instance_valid(apply):
			return
		var force_id: String = profile_in_force().get("id", "")
		for i in list.size():
			var done := profile_applied(list[i].id)
			pick.set_item_disabled(i, done)
			var b: Button = buttons[i]
			b.theme_type_variation = "RailButtonOn" if i == pick.selected else "RailButton"
			b.text = Lang.t(list[i].name) + ("\n" + Lang.t("In force") if list[i].id == force_id else "")
			UI.keep_words_whole(b, 150.0)
		apply.disabled = pick.selected < 0 or profile_applied(list[pick.selected].id)
		now_label.text = scr.profile_now_text()
	pick.item_selected.connect(func(i: int):
		desc.text = Profiles.text_of(list[i].id)
		grey.call())
	pick.get_popup().about_to_popup.connect(func(): grey.call())
	scr.profile_grey = grey
	grey.call()
	card.add_child(pick)
	card.add_child(strip)
	card.add_child(now_label)
	card.add_child(desc)
	var row := HFlowContainer.new()
	row.add_child(apply)
	var exp = UI.button(Lang.t("Export..."), scr._export_dialog)
	exp.name = "config_export"
	row.add_child(exp)
	var imp = UI.button(Lang.t("Import..."), scr._import_dialog)
	imp.name = "config_import"
	row.add_child(imp)
	card.add_child(row)
	if no_rnd != "":
		var rnd_note = scr._rows._note(no_rnd)
		rnd_note.name = "why_randomizer_profiles"
		rnd_note.visible = false
		card.add_child(rnd_note)
	return card


# A confirmation with a scrolling list: head, the lines, and what the OK button says. on_ok runs on OK.
func _confirm(node_name: String, title_text: String, head: String, lines: Array, ok_text: String, on_ok: Callable) -> Control:
	var content: Control = null
	if not lines.is_empty():
		content = UI.label("\n".join(lines))
	return UI.choice(title_text, head, [
		{"text": ok_text, "kind": "primary", "name": "ok", "on": on_ok},
		{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"},
	], {"name": node_name, "content": content, "owner": scr})


# The plan of a profile: what changes, what is skipped and why. Shared keys of a guest go to the host as requests.
func profile_plan(id: String) -> Dictionary:
	return Profiles.plan(scr.settings, Profiles.values_of(scr.settings, id), scr._rows._shown, _locked(), _cheats_on())


func _set_preset(id: String) -> void:
	var want: String = Profiles.preset_of(id)
	var was = scr.settings.preset
	if scr.settings.preset != want or scr.settings.profile != id:
		scr.settings.preset = want
		scr.settings.profile = id # every profile is remembered, not only the named challenges
		scr._rows._save() # a profile whose options already held its values changed only the preset, which was then lost on restart
	if was != want:
		scr.preset_changed.emit()


# The profile in force: {id, exact} (exact false = the named challenge applied last, with options changed since), {} = none.
# The named challenge applied last counts first (settings.preset, saved), then any profile applied last (settings.profile, saved), else the offered profile whose options all hold now and that
# names the most of them, "Original" last (every other profile also holds most defaults)
func profile_in_force() -> Dictionary:
	var list = Profiles.available(_cheats_on(), scr.settings.lacks, _rnd_closed())
	var last: String = scr.settings.profile
	if scr.settings.preset != "" and Profiles.preset_of(last) == scr.settings.preset and list.any(func(p): return p.id == last):
		return {"id": last, "exact": scr.profile_plan(last).changes.is_empty()} # the profile picked, the challenge itself or one that counts as it
	if scr.settings.preset != "" and list.any(func(p): return p.id == scr.settings.preset):
		return {"id": scr.settings.preset, "exact": scr.profile_plan(scr.settings.preset).changes.is_empty()}
	if scr.settings.profile != "" and list.any(func(p): return p.id == scr.settings.profile): # the profile applied last (Recommended, Easy...)
		return {"id": scr.settings.profile, "exact": scr.profile_plan(scr.settings.profile).changes.is_empty()}
	var best := ""
	var most := -1
	for p: Dictionary in list: # the most specific one that holds: Relaxed over the Recommended it extends
		if p.id != "original" and profile_applied(p.id):
			var n: int = scr.profile_plan(p.id).same
			if n > most:
				best = p.id
				most = n
	if best == "" and list.any(func(p): return p.id == "original") and profile_applied("original"):
		best = "original"
	return {} if best == "" else {"id": best, "exact": true}


func profile_now_text() -> String:
	var f := profile_in_force()
	if f.is_empty():
		return Lang.t("In force: your own settings")
	var n: String = Lang.t(Profiles.find(f.id).get("name", f.id))
	return (Lang.t("In force: %s") if f.exact else Lang.t("In force: %s, with changes")) % n


# True when the profile's options already hold its values (and the preset it names is already the active one): nothing to apply
func profile_applied(id: String) -> bool:
	var want: String = Profiles.preset_of(id)
	return scr.profile_plan(id).changes.is_empty() and scr.settings.preset == want


func _ask_profile(id: String) -> void:
	var p = scr.profile_plan(id)
	var name_text: String = Lang.t(Profiles.find(id).get("name", id))
	if p.changes.is_empty():
		_set_preset(id) # the picker greys such a profile out: nothing to say if it is reached anyway
		return
	var shared: int = p.changes.filter(func(c): return scr.settings.is_shared(c.id)).size() if scr.is_guest() else 0
	Notices.open("D37", scr, {"name": name_text, "count": p.changes.size(), "shared": shared}, {
		"apply": func():
			_set_preset(id)
			scr.apply_changes(p.changes),
		"see": func(): _see_profile(id, name_text, p)})


# The "See the changes" sheet: the full list in a sheet that scrolls, with Apply and Cancel
func _see_profile(id: String, name_text: String, p: Dictionary) -> void:
	var head := Lang.t("Apply %s? These %d options change:") % [name_text, p.changes.size()]
	if scr.is_guest():
		var n: int = p.changes.filter(func(c): return scr.settings.is_shared(c.id)).size()
		if n > 0:
			head += Lang.t(" (%d of them are shared: as a guest you send the host a request for each)") % n
	var lines: Array = Profiles.change_lines(scr.settings, p)
	if not p.skipped.is_empty():
		lines.append("")
		lines.append(Lang.t("Left out:"))
		lines.append_array(Profiles.skipped_lines(p))
	scr._confirm("profile_dialog", Lang.t("Profile"), head, lines, Lang.t("Apply"), func():
		_set_preset(id)
		scr.apply_changes(p.changes))


# Every change of a plan, the way a change on the page would go: a guest's shared ones become requests
func apply_changes(changes: Array) -> void:
	# a profile that randomizes shows the randomizer's options, which the Basic level hides
	if scr.level == "basic" and changes.any(func(c): return Settings.is_rnd(c.id) and c.to != scr.settings.entry(c.id).get("default")):
		scr.set_level("advanced")
	for c: Dictionary in changes:
		scr._change(c.id, c.to)
		if scr.rows.has(c.id):
			scr._rows._sync_row(scr.rows[c.id])
	if scr.profile_grey.is_valid():
		scr.profile_grey.call()
