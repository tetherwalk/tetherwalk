# SPDX-License-Identifier: GPL-3.0-or-later

# Exporting and importing settings as a text code: the export and import dialogs, applying an imported code and the confirmation when it
# carries cheats. Created by settings_screen.gd, which keeps the state and delegates here.
extends RefCounted

const CrashLog := preload("res://crash_log.gd")
const Lang := preload("res://lang.gd")
const Notices := preload("res://notices.gd")
const Profiles := preload("res://profiles.gd")
const QR := preload("res://qr.gd")
const UI := preload("res://ui.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


func _export_dialog() -> void:
	var col := VBoxContainer.new()
	var name_edit := UI.edit(Lang.t("Name"), Lang.t("My configuration"))
	name_edit.name = "export_name"
	UI.speak(name_edit, Lang.t("Name"))
	name_edit.max_length = 40
	col.add_child(name_edit)
	var text := TextEdit.new()
	text.name = "export_text"
	UI.speak(text, Lang.t("Configuration"))
	text.editable = false
	text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	text.custom_minimum_size = Vector2(0, 120)
	col.add_child(text)
	# Copy right under the text: in landscape the dialog scrolls and a button at the very end sat below the fold
	var copy := UI.copies(UI.button(Lang.t("Copy"), func(): pass, "primary"), func(): return text.text)
	copy.name = "export_copy"
	col.add_child(copy)
	var qr := TextureRect.new()
	qr.name = "export_qr"
	qr.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	col.add_child(qr)
	var note = scr._rows._note("")
	col.add_child(note)
	var fill := func() -> void:
		var s = scr.export_string(name_edit.text)
		text.text = s
		var img := QR.image(s, 3)
		var fits := img != null
		qr.visible = fits
		qr.texture = ImageTexture.create_from_image(img) if fits else null
		note.text = Lang.t("Paste it in a message, or scan the code on the other device.") if fits else Lang.t("Too long for a code: copy the text instead. Only what differs from the defaults is in it.")
	name_edit.text_changed.connect(func(_t: String): fill.call())
	fill.call()
	UI.choice(Lang.t("Export configuration"), "", [
		{"text": Lang.t("Close"), "cancel": true, "name": "ok"},
	], {"name": "export_dialog", "content": col, "owner": scr})


# The "MJ1:" string of this player's configuration (what differs from the defaults; the cheats only with cheat mode on)
func export_string(label: String) -> String:
	return Profiles.encode(Profiles.export_config(scr.settings, scr._rows._shown, label.strip_edges(), scr._cheats._cheats_on(), _prefs_objs()))


# The device preference classes that travel in an export (profiles.gd export_prefs), by the cfg section each stores itself in
func _prefs_objs() -> Dictionary:
	return {"touch": scr.prefs, "overlay": scr.overlay, "partner": scr.partner, "extras": scr.extras}


# The preferences of an imported configuration, after the OK: each section it holds replaces ours, saved and announced like a change made by hand
func _apply_prefs(config: Dictionary) -> void:
	var done := Profiles.apply_prefs(_prefs_objs(), config)
	if done.is_empty():
		return
	scr.prefs.save_to(scr.cfg)
	scr.overlay.save_to(scr.cfg)
	scr.partner.save_to(scr.cfg)
	scr.extras.save_to(scr.cfg)
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path)
	if "touch" in done:
		scr.touch_changed.emit()
	if "overlay" in done:
		scr.overlay_changed.emit()
	if "partner" in done:
		scr.partner_changed.emit()
	if "extras" in done:
		scr.extras_changed.emit()
	for page in [scr.PAGE_TOUCH, scr.PAGE_PARTNER, scr.PAGE_OVERLAYS, scr.PAGE_EXTRAS]:
		scr._refill_page(page)


func _refill_page(page: String) -> void:
	var scroll = scr.tabs.find_child(page, false, false)
	if scroll != null and scroll.get_child_count() > 0 and scroll.get_child(0) is VBoxContainer:
		scr._fill(page, scroll.get_child(0))


# kept/message: the text that was pasted and what is wrong with it, when it is shown again (the reason sits right under the field)
func _import_dialog(kept := "", message := "") -> void:
	var col := VBoxContainer.new()
	var text := TextEdit.new()
	text.name = "import_text"
	UI.speak(text, Lang.t("Configuration"))
	text.text = kept
	text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	text.custom_minimum_size = Vector2(0, 120)
	col.add_child(text)
	if message != "":
		var m := UI.label(message, "ErrorLabel")
		m.name = "import_message"
		col.add_child(m)
	col.add_child(UI.button(Lang.t("Paste"), func(): text.text = DisplayServer.clipboard_get()))
	UI.choice(Lang.t("Import configuration"), Lang.t("Paste a configuration (it starts with %s).") % Profiles.PREFIX, [
		{"text": Lang.t("Check it"), "kind": "primary", "name": "ok", "on": func(): scr.import_text(text.text)},
		{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"},
	], {"name": "import_dialog", "content": col, "owner": scr})


# A pasted string (or plain JSON): checked, then shown as a list of changes to confirm. Nothing changes before the OK.
func import_text(t: String) -> void:
	var r: Dictionary
	if t.strip_edges().begins_with("{"):
		var parsed: Variant = JSON.parse_string(t)
		r = Profiles.check(parsed) if parsed is Dictionary else Profiles.bad_config("not a JSON object")
	else:
		r = Profiles.decode(t)
	if r.has("error"):
		CrashLog.note("settings", "import refused: " + str(r.get("raw", "")))
		if r.get("newer", false) == true:
			Notices.open("D38", scr, {}, {})
		else:
			scr._import_dialog(t, str(r.error)) # the same dialog, the text kept, the reason under the field
		return
	var cfg_d: Dictionary = r.config
	var p = Profiles.plan_import(scr.settings, cfg_d, scr._rows._shown, scr._cheats._locked(), scr._cheats._cheats_on())
	var lines: Array = Profiles.change_lines(scr.settings, p)
	if lines.is_empty():
		lines.append(Lang.t("No setting changes."))
	lines.append_array(p.notices)
	var sections := Profiles.prefs_in(cfg_d)
	if not sections.is_empty():
		lines.append(Lang.t("Also replaces: %s.") % Profiles.prefs_names(sections))
	var left := Profiles.skipped_lines(p)
	if not left.is_empty():
		lines.append("")
		lines.append(Lang.t("Left out:"))
		lines.append_array(left)
	var head := Lang.t("Import \"%s\"?") % str(cfg_d.get("name", "")).left(40)
	if scr.is_guest(): # the lines below read like changes made here: say which ones only ask
		var n: int = p.changes.filter(func(c): return scr.settings.is_shared(c.id)).size()
		if n > 0:
			head += Lang.t(" (%d of them are shared: as a guest you send the host a request for each)") % n
	var ok_text := Lang.t("Import")
	if not p.cheats.is_empty():
		if scr._cheats._cheats_on():
			head += Lang.t(" It also holds cheats, which you will be asked about next.")
		else:
			head += Lang.t(" It also holds cheats (%s). Cheat mode is off, so only the rules are imported.") % ", ".join(p.cheats)
			ok_text = Lang.t("Import without the cheats")
	scr._confirm("import_plan_dialog", Lang.t("Import"), head, lines, ok_text, func():
		scr.apply_changes(p.changes)
		_apply_prefs(cfg_d)
		if not p.cheats.is_empty() and scr._cheats._cheats_on() and not p.cheat_changes.is_empty():
			_ask_cheat_import(p.cheat_changes))


# The second confirmation of an import that holds cheats (cheat mode already on): they name the cheats and mark the save
func _ask_cheat_import(changes: Array) -> void:
	var names: Array = changes.map(func(c): return scr.settings.title(c.id))
	scr._confirm("import_cheats_dialog", Lang.t("Cheats in this configuration"), Lang.t("It turns on these cheats: %s. Cheats mark your own save as having used them. Apply them?") % ", ".join(names),
		[], Lang.t("Yes, apply the cheats"), func(): scr.apply_changes(changes))
