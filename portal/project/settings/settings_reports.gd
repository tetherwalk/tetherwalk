# SPDX-License-Identifier: GPL-3.0-or-later

# The About and Reports pages of the settings screen: version info and notices, sending a problem report, saving it to a file, restoring a
# report or a save from a file, and importing a .sav into a slot. Created by settings_screen.gd, which keeps the state and delegates here.
extends RefCounted

const AndroidPlugin := preload("res://android_plugin.gd")
const BetaNotice := preload("res://beta_notice.gd")
const BetaScope := preload("res://beta_scope.gd")
const BuildInfo := preload("res://build_info.gd")
const CrashLog := preload("res://crash_log.gd")
const Lang := preload("res://lang.gd")
const NoticesText := preload("res://notices_text.gd")
const ReportBundle := preload("res://report_bundle.gd")
const ReportLink := preload("res://report_link.gd")
const ReportPublic := preload("res://report_public.gd")
const ProblemShot := preload("res://problem_shot.gd")
const GamePicture := preload("res://game_picture.gd")
const SlotScreen := preload("res://slot_screen.gd")
const SlotStore := preload("res://slot_store.gd")
const Tutorial := preload("res://tutorial.gd")
const UI := preload("res://ui.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


# How the last session ended, and the report to copy when the app closed by itself (nothing is sent anywhere).
func _fill_about(box: VBoxContainer) -> void:
	scr.about_box = box
	box.add_theme_constant_override("separation", 8) # the page holds many short rows and fits a 1440p window whole
	# the Pokélink credit shares the first note's label, and the Radical Red credit shares the affiliation note's: a label of their own
	# each pushes the page past a 1440p window (tests/ui/check_ui_scale_languages.gd desktop_*_no_scroll). The version has its own
	# label, at the end of the row of buttons, where it costs no line
	var who = scr._rows._note(Lang.t("Tetherwalk. An independent fan project.") + " " + Lang.t("Pokélink themes: pokelink.app. Not affiliated."))
	who.name = "about_who"
	box.add_child(who)
	var rr = scr._rows._note(Lang.t(Tutorial.DISCLAIMER_AFFILIATION) + " " + Lang.t("Radical Red is made by Soupercell and the Radical Red team. They are not affiliated with Tetherwalk; they only gave permission for Tetherwalk to support the hack. Tetherwalk does not include, host or link to Radical Red or its patch."))
	rr.name = "about_radical_red_credit"
	box.add_child(rr)
	var beta = UI.button(Lang.t("Show the alpha notice"), func(): BetaNotice.open(scr, func(): scr.send_report()) if BetaScope.report_bundle_offered() else BetaNotice.open(scr)) # the first launch's notice again; its backup button opens the report's own prompt
	beta.name = "about_beta_notice"
	var tut = UI.button(Lang.t("Help"), func(): scr.tutorial_requested.emit())
	# one wrapping row for these buttons: a row of their own each pushes this page past a 1440p window (tests/ui/check_ui_scale_languages.gd desktop_*_no_scroll)
	var row := HFlowContainer.new() # wraps on a narrow phone
	row.add_theme_constant_override("h_separation", 8)
	if scr.allow_update_check:
		var upd = UI.button(Lang.t("Check for updates"), func(): scr.update_check_requested.emit())
		upd.name = "about_check_updates"
		row.add_child(upd)
	row.add_child(tut)
	row.add_child(beta)
	# the viewer is made on the first press (a read-only, selectable TextEdit), shown by the button and hidden again by a second press
	var shown: Array = [null] # the TextEdit, once made
	var notices := UI.button(Lang.t("Licenses and notices"), func():
		var te: TextEdit = shown[0]
		if te != null and te.visible:
			te.hide()
			return
		if te == null:
			te = TextEdit.new()
			te.name = "about_notices_text"
			UI.speak(te, Lang.t("Licenses and notices"))
			te.editable = false
			te.custom_minimum_size.y = 260
			shown[0] = te
			box.add_child(te)
			box.move_child(te, row.get_index() + 1)
		var all := NoticesText.read()
		te.text = all if all != "" else Lang.t("The notices are not packed in this build. They are in NOTICE.txt and the licenses folder beside the app.")
		te.show())
	notices.name = "about_notices"
	row.add_child(notices)
	var version := UI.label(BuildInfo.text(), "DimLabel", false) # never wrapped: the row would squeeze it and cut the hash
	version.name = "about_version"
	version.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(version)
	var privacy = scr._rows._note(Lang.t("Privacy: the room server sees the room code, your IP address and the game messages passing through it. It stores nothing on disk, and its log only says that a room was created, closed or expired. Messages wait in its memory until the room closes, or expires 24 hours after both players leave.") + " " + Lang.t("The picture of your game goes through that server too when you share your screen and, with three players, while you are in a battle, so that the third player can watch it. It is not end-to-end encrypted, so whoever runs the server could see it.") + " " + Lang.t("The app keeps your data on this device; reports are sent only when you press Send."))
	privacy.name = "about_privacy"
	box.add_child(privacy) # what is stored, before the buttons that send or check something
	box.add_child(row)
	if Lang.code != "en": # the mark (French, German, Italian) and the way to report a wrong text, to the issue form
		if Lang.is_machine(Lang.code):
			box.add_child(UI.machine_tag(Lang.t(scr.MACHINE_NOTE)))
		var report := UI.button(Lang.t("Report a translation"), func(): ReportLink.open(Lang.code, "Settings > About"))
		report.name = "about_report_translation"
		box.add_child(report)
	var said := UI.label(CrashLog.summary(), "ErrorLabel" if CrashLog.unclean() else "DimLabel")
	said.autowrap_mode = TextServer.AUTOWRAP_WORD
	box.add_child(said)
	var text := TextEdit.new() # read-only but selectable: the player can copy part of it too
	text.name = "report_text" # the crash log or the public report, whichever button was pressed
	text.editable = false
	text.custom_minimum_size.y = 260
	text.hide()
	UI.speak(text, Lang.t("Copy the report"))
	var copy := UI.copies(UI.button(Lang.t("Copy the report"), func(): pass), func(): return text.text)
	copy.name = "report_copy"
	copy.hide()
	var picture := VBoxContainer.new() # what was on screen (problem_shot.gd): shown with the public report when there is one
	picture.name = "report_picture_box"
	picture.hide()
	var attach := UI.switch(Lang.t("Add this picture of your game"), true)
	attach.name = "report_picture"
	picture.add_child(attach)
	var preview := TextureRect.new()
	preview.name = "report_picture_preview"
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	preview.custom_minimum_size = Vector2(240, 160)
	preview.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	picture.add_child(preview)
	picture.add_child(scr._rows._note(Lang.t("It shows only your game. Look at it first: names shown inside the game are in it too.")))
	var public_note = scr._rows._note(Lang.t("The public report holds no saves, no ROM, no names and no addresses. Read it, then paste it into a bug report."))
	public_note.hide()
	var open_bug = UI.button(Lang.t("Open the bug form"), func(): _open_bug_form(picture.get_meta("shown") if picture.visible and attach.button_pressed else null))
	open_bug.name = "report_open_bug"
	open_bug.hide()
	var crash_row := HFlowContainer.new() # one row for the two buttons: a second row would push the page past a 1440p window
	crash_row.add_theme_constant_override("h_separation", 8)
	var show_log := UI.button(Lang.t("Show crash log"), func():
		var plugin := Engine.get_singleton("LocalHotspot") if Engine.has_singleton("LocalHotspot") else null
		text.text = CrashLog.report(str(plugin.call("exit_reasons")) if plugin != null else "") # Android 11+: why the app last ended
		text.show()
		copy.text = Lang.t("Copy the report")
		copy.show()
		public_note.hide()
		picture.hide()
		open_bug.hide())
	show_log.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long translation ("Mostra il registro degli arresti anomali") wraps instead of widening the page past a phone's view
	show_log.custom_minimum_size.x = 160
	crash_row.add_child(show_log)
	var pub := UI.button(Lang.t("Public report"), func():
		text.text = ReportPublic.current(scr._bundle(), scr.cfg, Lang.code, ProblemShot.said(scr.config_path))
		var shot: Image = ProblemShot.image(scr.config_path)
		picture.visible = shot != null
		if shot != null:
			preview.texture = ImageTexture.create_from_image(shot)
			picture.set_meta("shown", shot) # the one saved is this one, even if a newer one is kept while the page stays open
		text.show()
		copy.text = Lang.t("Copy the public report")
		copy.show()
		public_note.show()
		open_bug.show())
	pub.name = "report_public"
	crash_row.add_child(pub)
	box.add_child(crash_row)
	box.add_child(text)
	box.add_child(public_note)
	box.add_child(picture)
	box.add_child(copy)
	box.add_child(open_bug)
	box.add_child(scr._rows._note(Lang.t("Paste it in a message to your helper: the app sends nothing.")))
	if BetaScope.report_bundle_offered(): # the report zip with saves is not in this release's UI (beta_scope.gd); the public text report above stays
		_fill_reports(box)


# The bug form, with the picture saved first when the player left its switch on: the form takes a file only by hand
func _open_bug_form(shot: Image) -> void:
	var go := func(): ReportLink.open_bug(scr.cfg, ReportLink.current_values(str(scr._bundle().rom_record().id)))
	if shot == null:
		go.call()
		return
	var got := GamePicture.take(shot, "Tetherwalk problem", OS.has_feature("mobile"), ProblemShot.dir if ProblemShot.dir != "" else GamePicture.desktop_dir())
	var said := Lang.t("The picture was not saved: the folder cannot be written.")
	if str(got.get("saved", "")) == "folder":
		said = Lang.t("The picture was saved here: %s") % str(got.path) + "\n" + Lang.t("Drag it into the form to attach it. The app sends nothing by itself.")
	elif str(got.get("saved", "")) == "downloads":
		said = Lang.t("Picture saved in Downloads.") + "\n" + Lang.t("Attach it to the form. The app sends nothing by itself.")
	UI.choice(Lang.t("The picture of your game"), said, [
		{"text": Lang.t("Open the bug form"), "kind": "primary", "on": go, "name": "ok"},
		{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"},
	], {"name": "report_picture_dialog", "owner": scr})

func _bundle() -> ReportBundle:
	if scr.bundle == null:
		scr.bundle = ReportBundle.new()
		scr.bundle.config_path = scr.config_path
	return scr.bundle


func _plugin() -> Object:
	if scr.share_plugin != null:
		return scr.share_plugin
	return Engine.get_singleton("LocalHotspot") if Engine.has_singleton("LocalHotspot") else null


func _fill_reports(box: VBoxContainer) -> void:
	box.add_child(scr._rows._note(Lang.t("If the game gets stuck, send the report to whoever gave you the app. ") + ReportBundle.contents_text()))
	var send = UI.button(Lang.t("Send the report"), scr.send_report, "primary")
	send.name = "report_send"
	box.add_child(send)
	if scr.in_game:
		box.add_child(scr._rows._note(Lang.t("Restoring a report or a save is done from the main screen, not in the middle of a game.")))
		return
	var row := HFlowContainer.new() # one wrapping row: a row each pushes this page past a 1440p window once a backup adds Undo
	row.add_theme_constant_override("h_separation", 8)
	box.add_child(row)
	var restore := UI.button(Lang.t("Restore a report..."), restore_report)
	restore.name = "report_restore"
	row.add_child(restore)
	var sav := UI.button(Lang.t("Import a save (.sav)..."), import_sav)
	sav.name = "sav_import"
	row.add_child(sav)
	if scr._bundle().latest_backup() != "":
		var undo := UI.button(Lang.t("Undo the last restore"), _undo_restore)
		undo.name = "restore_undo"
		row.add_child(undo)


func _refill_about() -> void:
	if is_instance_valid(scr.about_box):
		scr._fill(scr.PAGE_ABOUT, scr.about_box)


# One button, and a short sentence first that says what goes
func send_report() -> void:
	if not BetaScope.report_bundle_offered():
		return
	scr._confirm("report_send_dialog", Lang.t("Send the report"), ReportBundle.contents_text(), [], Lang.t("Send"), _do_send_report)


func _do_send_report() -> void:
	CrashLog.note("settings", "send report")
	var b: ReportBundle = scr._bundle()
	var plugin := _plugin()
	b.exits = str(plugin.call("exit_reasons")) if AndroidPlugin.has(plugin, "exit_reasons") else ""
	var web_url: String = preload("res://report_web.gd").url(scr.cfg) # empty (the default) keeps everything below as it was
	if web_url != "":
		_post_report_web(web_url, b)
		return
	var r := b.build()
	if r.has("error"):
		_info("report_error_dialog", Lang.t("Send the report"), r.error)
		return
	if OS.has_feature("android") or scr.share_plugin != null:
		var why = ReportBundle.share(r.path, scr.share_plugin)
		if why == "":
			_info("report_shared_dialog", Lang.t("Send the report"), Lang.t("The share menu is open. Pick WhatsApp, or any app, to send the file."))
			return
		CrashLog.note("settings", "share failed: " + why)
		UI.choice(Lang.t("Send the report"), Lang.t("The share menu could not open. Save the file in your Downloads and send it from there."), [
			{"text": Lang.t("Save the file"), "kind": "primary", "name": "ok", "on": func(): _save_report_as(r)},
			{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"},
		], {"name": "report_fallback_dialog", "owner": scr})
		return
	_save_report_as(r)


# The report goes to the bugs-and-ideas web page; the player is told what happened, and when it did not arrive the file route is offered
func _post_report_web(web_url: String, b: ReportBundle) -> void:
	var RW := preload("res://report_web.gd")
	var BI := preload("res://build_info.gd")
	var f: Dictionary = RW.fields(b.game_name() if b.selected != "" else "", BI.text(), b.platform_name(), Lang.code, CrashLog.report(b.exits), ReportPublic.names_of(scr.cfg))
	# The page is public; show the exact text and send only after an explicit confirm
	scr._confirm("report_web_preview_dialog", Lang.t("This text becomes public once sent"), RW.preview_text(f), [], Lang.t("Send"), func(): _post_report_web_confirmed(web_url, b, f))


func _post_report_web_confirmed(web_url: String, b: ReportBundle, f: Dictionary) -> void:
	var RW := preload("res://report_web.gd")
	var res: Dictionary = await RW.post(web_url, f)
	CrashLog.note("settings", "report web: %s %s" % [res.result, res.get("detail", "")])
	if res.result == RW.SENT:
		_info("report_web_sent_dialog", Lang.t("Send the report"), Lang.t("The report was sent to the bugs page. Thank you."))
		return
	var why := Lang.t("The bugs page could not be reached. Check the connection.")
	if res.result == RW.RATE_LIMITED:
		why = Lang.t("Too many reports were sent in the last hour. Try again later.")
	elif res.result == RW.REFUSED:
		why = Lang.t("The bugs page did not accept the report.")
	UI.choice(Lang.t("Send the report"), why, [
		{"text": Lang.t("Send the file instead"), "kind": "primary", "name": "ok", "on": func(): _send_report_file(b)},
		{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"},
	], {"name": "report_web_failed_dialog_" + str(res.result), "owner": scr})


func _send_report_file(b: ReportBundle) -> void:
	var r := b.build()
	if r.has("error"):
		_info("report_error_dialog", Lang.t("Send the report"), r.error)
	elif OS.has_feature("android") or scr.share_plugin != null:
		var why = ReportBundle.share(r.path, scr.share_plugin)
		_info("report_shared_dialog", Lang.t("Send the report"), Lang.t("The share menu is open. Pick WhatsApp, or any app, to send the file.") if why == "" else Lang.t("The share menu could not open. Save the file in your Downloads and send it from there."))
	else:
		_save_report_as(r)


func _save_report_as(r: Dictionary) -> void:
	var picker = scr.save_picker if scr.save_picker.is_valid() else _native_save
	picker.call(r.name, func(path: String):
		var why := ReportBundle.copy_to(r.path, path)
		if why == "":
			_info("report_saved_dialog", Lang.t("Send the report"), Lang.t("Saved as %s. Send that file to whoever gave you the app.") % path.get_file())
		else:
			CrashLog.note("settings", "report save failed: " + why)
			_info("report_error_dialog", Lang.t("Send the report"), Lang.t("Could not save the file there. Try another location.")))


# The system's save dialog (on Android, the document picker): the path, or a content:// URI, goes to on_path
func _native_save(file_name: String, on_path: Callable) -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		var start := "" if OS.has_feature("android") else OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
		var filters := PackedStringArray() if OS.has_feature("android") else PackedStringArray(["*.zip ; " + Lang.t("Report")])
		var chosen := func(ok: bool, paths: PackedStringArray, _filter: int) -> void:
			if ok and not paths.is_empty():
				scr._later(on_path.bind(paths[0])) # the system's dialog answers with no seat set
		if DisplayServer.file_dialog_show(Lang.t("Save the report"), start, file_name, false, DisplayServer.FILE_DIALOG_MODE_SAVE_FILE, filters, chosen) == OK:
			return
	UI.native_save(scr, file_name, on_path)


func _native_open(filter_text: String, on_path: Callable) -> void:
	UI.native_open(scr, filter_text, on_path)


func _info(node_name: String, title_text: String, text: String) -> void:
	UI.choice(title_text, text, [{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok"}], {"name": node_name, "owner": scr})


func restore_report() -> void:
	var picker = scr.open_picker if scr.open_picker.is_valid() else _native_open
	picker.call("*.zip ; " + Lang.t("Report"), scr.restore_from)


# A picked bundle: checked, then the confirmation that names what it replaces. Nothing changes before the OK.
func restore_from(path: String) -> void:
	var b: ReportBundle = scr._bundle()
	var p := b.plan_restore(path)
	if p.has("error"):
		CrashLog.note("settings", "restore refused: " + str(p.get("raw", "")))
		_info("restore_refused_dialog", Lang.t("Restore a report"), p.error)
		return
	var lines := b.restore_lines(p)
	if lines.is_empty():
		_info("restore_refused_dialog", Lang.t("Restore a report"), Lang.t("This report holds nothing to restore."))
		return
	lines.append("")
	lines.append(Lang.t("A copy of what it replaces is kept, so you can undo it."))
	var conflicts: Array = p.get("conflicts", [])
	if conflicts.is_empty():
		scr._confirm("restore_plan_dialog", Lang.t("Restore a report"), Lang.t("This replaces, on this device:"), lines, Lang.t("Restore"), func(): _do_restore(p))
		return
	# A slot where this device holds a different game is named, and the player may keep those and restore the rest
	var games := PackedStringArray()
	for n: int in conflicts:
		games.append(str(n))
	lines.append(Lang.t("Games on this device that are different and would be replaced: %s.") % ", ".join(games))
	var keep_plan := b.plan_restore(path, {"keep_existing": true})
	var acts: Array = [{"text": Lang.t("Restore"), "kind": "primary", "name": "ok", "on": func(): _do_restore(p)}]
	if not keep_plan.has("error") and not b.restore_lines(keep_plan).is_empty():
		acts.append({"text": Lang.t("Keep the games on this device"), "name": "keep", "on": func(): _do_restore(keep_plan)})
	acts.append({"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"})
	UI.choice(Lang.t("Restore a report"), Lang.t("This replaces, on this device:"), acts, {"name": "restore_plan_dialog", "content": UI.label("\n".join(lines)), "owner": scr})


func _do_restore(p: Dictionary) -> void:
	var before := Lang.code
	var r = scr._bundle().apply_restore(p)
	if r.has("error"):
		_restore_failed(Lang.t("Restore a report"), r, before)
		return
	CrashLog.note("settings", "restored a report")
	_restored(r, before)


# A restore or an import that stopped partway has a backup: its Undo is offered right there, and the page is drawn again
func _restore_failed(title: String, r: Dictionary, before: String) -> void:
	if not r.has("backup"): # it stopped before touching anything
		_info("restore_error_dialog", title, r.error)
		return
	scr.restored.emit(false) # the configuration is written last, so it is as it was
	_refill_about()
	UI.choice(title, r.error, [
		{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok", "on": _language_if_changed.bind(before)},
		{"text": Lang.t("Undo"), "name": "undo", "on": _undo_restore},
	], {"name": "restore_error_dialog", "owner": scr})


func _restored(r: Dictionary, before: String) -> void:
	scr.restored.emit(r.get("cfg", false))
	_refill_about()
	UI.choice(Lang.t("Restore a report"), Lang.t("Done. What was there before is kept: Undo puts it back."), [
		{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok", "on": _language_if_changed.bind(before)},
		{"text": Lang.t("Undo"), "name": "undo", "on": _undo_restore},
	], {"name": "restore_done_dialog", "owner": scr})


# A restored configuration may carry another language: the screens are drawn again in it (main.gd), after the player has read the result
func _language_if_changed(before: String) -> void:
	if Lang.code != before:
		scr.language_changed.emit()


func _undo_restore() -> void:
	var before := Lang.code
	var r = scr._bundle().undo_last()
	if r.has("error"):
		scr.restored.emit(r.get("cfg", false)) # the settings may be back on disk: the ones in memory would be written over them
		_refill_about() # part of it may have gone back; the backup stays, so Undo is still there
		_info("restore_error_dialog", Lang.t("Undo the last restore"), r.error)
		return
	CrashLog.note("settings", "undid a restore")
	scr.restored.emit(r.get("cfg", false))
	_refill_about()
	_info("restore_undone_dialog", Lang.t("Undo the last restore"), Lang.t("Put back as it was."))
	if Lang.code != before:
		scr.language_changed.emit()


func import_sav() -> void:
	if scr._bundle().selected == "":
		_info("sav_refused_dialog", Lang.t("Import a save (.sav)"), Lang.t("Pick a ROM first, then import its save."))
		return
	var picker = scr.open_picker if scr.open_picker.is_valid() else _native_open
	picker.call("*.sav, *.srm ; " + Lang.t("Save file"), scr.sav_from)


# The file is checked, then the player says which game it goes to (it is not obvious: all are saves of this game), then the confirmation
# names its kind. slot 0 = ask. Any of the six places takes either kind: the player picks a game that exists (its record has the kind) or a new
# one of a kind, which takes the first free place (`kind` then names it, and the plan records it in that slot's record).
func sav_from(path: String, slot := 0, kind := "", anyway := false) -> void:
	var b: ReportBundle = scr._bundle()
	var p := b.plan_sav(path, maxi(slot, 1), kind)
	if p.has("error"):
		CrashLog.note("settings", "sav refused: " + str(p.get("raw", "")))
		_info("sav_refused_dialog", Lang.t("Import a save (.sav)"), p.error)
		return
	if p.other_game != "" and not anyway: # before the question of which save file
		SlotScreen.ask_other_game(p, "sav_other_dialog", scr, import_sav, scr.sav_from.bind(path, slot, kind, true))
		return
	if slot == 0:
		_ask_sav_slot(path, b)
		return
	var alone: bool = p.kind == SlotStore.KIND_ALONE
	var lines: Array = [(Lang.t("Alone: the save of %s.") if alone else Lang.t("Together: the save of %s.")) % p.name]
	if p.had_save:
		lines.append(Lang.t("The current one is kept in a copy, so you can undo it."))
	lines.append_array(ReportBundle.file_lines(p))
	lines.append("")
	if not alone:
		lines.append(Lang.t("If you play with a partner, your partner must import their save too, or the two stories will not match."))
	scr._confirm("sav_plan_dialog", Lang.t("Import a save (.sav)"), Lang.t("This replaces, on this device:"), lines, Lang.t("Import"), func():
		var r := b.apply_sav(p)
		if r.has("error"):
			_restore_failed(Lang.t("Import a save (.sav)"), r, Lang.code)
			return
		CrashLog.note("settings", "imported a save (slot %d, %s)" % [slot, p.kind])
		_restored(r, Lang.code))


# The buttons of the question "Which game is this save for?": each game the ROM already has (its title says its kind), then a new game of
# either kind in the first free place, then Cancel. The game the slot list would pre-select is the primary one.
func _ask_sav_slot(path: String, b: ReportBundle) -> void:
	var rows := b.slot_rows()
	var pre := SlotScreen.preselect(rows, SlotScreen.FOR_ANY)
	var actions: Array = []
	for r: Dictionary in rows:
		if r.configured:
			var n := int(r.slot)
			var a = {"text": SlotScreen.title_of(n, str(r.kind)), "name": "slot%d" % n, "on": scr.sav_from.bind(path, n, "", true)}
			if n == pre:
				a["kind"] = "primary"
			actions.append(a)
	for k: String in SlotStore.KINDS:
		var free := b.free_slot(k)
		if free > 0:
			var label := Lang.t("New game %d · Alone") if k == SlotStore.KIND_ALONE else Lang.t("New game %d · Together")
			var a = {"text": label % free, "name": "new_" + k, "on": scr.sav_from.bind(path, free, k, true)}
			if actions.is_empty() and k == SlotStore.KIND_TOGETHER:
				a["kind"] = "primary"
			actions.append(a)
	actions.append({"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"})
	UI.choice(Lang.t("Import a save (.sav)"), Lang.t("Which game is this save for?"), actions, {"name": "sav_slot_dialog", "owner": scr})
