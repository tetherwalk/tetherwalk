# SPDX-License-Identifier: GPL-3.0-or-later

## The Settings page of the OBS view: the switch, the address of every view with a Copy button, the look,
## the fields and the privacy choices. It only talks to ObsControl.instance (the portal's one controller); it draws nothing the
## page itself decides. Rebuilt through `redraw` after a change that alters the rows (the switch, the port).
extends RefCounted

const CodeCover := preload("res://code_cover.gd")
const UI := preload("res://ui.gd")
const ObsPrefs := preload("res://obs_prefs.gd")
const ObsThemes := preload("res://obs_themes.gd")
const Lang := preload("res://lang.gd")
const BetaScope := preload("res://beta_scope.gd")
const Notices := preload("res://notices.gd")


## box: the page's container; redraw: Callable that rebuilds the page
static func fill(box: VBoxContainer, redraw: Callable) -> void:
	var L := ObsPrefs.labels()
	var c: Node = preload("res://obs_control.gd").instance
	if c == null:
		box.add_child(UI.label(Lang.t("The OBS view is not available here."), "DimLabel"))
		return
	var prefs: ObsPrefs = c.prefs
	box.add_child(UI.label(L.intro, "DimLabel"))
	var sw := CheckBox.new()
	sw.name = "ObsSwitch"
	sw.text = L.enabled
	sw.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sw.button_pressed = c.is_on()
	sw.toggled.connect(func(on: bool):
		c.set_enabled(on)
		redraw.call())
	sw.theme_type_variation = "OptionCheck"
	UI.option_box(box).add_child(sw)
	if c.is_on():
		box.add_child(UI.label(L.running % ("http://%s:%d" % [ObsPrefs.HOST, prefs.port]), "DimLabel"))
		box.add_child(UI.label(L.url_title, "HeadingLabel"))
		for v in ObsPrefs.VIEWS:
			box.add_child(UI.label(L["view_" + v], "DimLabel"))
			var row := HBoxContainer.new()
			var url := AddressBox.new() # selectable, read-only: a streamer can also copy by hand
			url.follow(c, func(): return prefs.url(v))
			UI.speak(url, L["view_" + v])
			url.editable = false
			url.custom_minimum_size = Vector2(0, 56)
			url.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(url)
			var copy := UI.copies(UI.button(L.copy, func(): pass), func(): return prefs.url(v))
			copy.name = "Copy_" + v
			UI.speak(copy, "%s: %s" % [L.copy, L["view_" + v]])
			row.add_child(copy)
			box.add_child(row)
			if v == "scene":
				box.add_child(UI.label(L.obs_vertical_view % ObsPrefs.VERTICAL_SIZE, "DimLabel"))
				var vrow := HBoxContainer.new()
				var vurl := AddressBox.new()
				vurl.name = "ObsVerticalUrl"
				vurl.follow(c, prefs.url_vertical)
				UI.speak(vurl, L.obs_vertical_view % ObsPrefs.VERTICAL_SIZE)
				vurl.editable = false
				vurl.custom_minimum_size = Vector2(0, 56)
				vurl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				vrow.add_child(vurl)
				var vcopy := UI.copies(UI.button(L.copy, func(): pass), prefs.url_vertical)
				vcopy.name = "Copy_scene_vertical"
				UI.speak(vcopy, "%s: %s" % [L.copy, L.obs_vertical_view % ObsPrefs.VERTICAL_SIZE])
				vrow.add_child(vcopy)
				box.add_child(vrow)
				box.add_child(UI.label(L.obs_vertical_note, "DimLabel"))
		box.add_child(UI.label(L.setup, "DimLabel"))
		var cap := UI.label(L.capture_note, "DimLabel")
		cap.name = "ObsCaptureNote"
		box.add_child(cap)
		box.add_child(UI.label(L.other_apps, "DimLabel")) # any streaming program with a browser source works; the automatic setup below stays OBS-only
	else:
		var why := UI.label(L.failed % prefs.port if c.last_error != OK else L.stopped, "DimLabel")
		box.add_child(why)
	var port_box := UI.option_box(box)
	port_box.add_child(UI.option_name(L.port))
	var port := SpinBox.new()
	port.min_value = ObsPrefs.PORT_MIN
	port.max_value = ObsPrefs.PORT_MAX
	port.step = 1
	port.value = prefs.port
	UI.speak(port, L.port)
	port.value_changed.connect(func(v: float):
		c.set_port(int(v))
		redraw.call_deferred())
	port_box.add_child(port)
	if BetaScope.pokelink_offered(): # the release scope decides whether Pokélink themes are offered (beta_scope.gd)
		_pokelink(box, c, prefs, L, redraw) # before Prepare OBS: its addresses go into that section's theme field
	_prepare_section(box, c, prefs, L, redraw)
	var choices := UI.label(L.choices_note, "DimLabel")
	choices.name = "ObsChoicesNote"
	box.add_child(choices)
	for e in ObsPrefs.CATALOG:
		if e.id == "cam":
			continue # drawn by the Prepare OBS section above
		if e.has("heading"):
			box.add_child(UI.label(Lang.t(e.heading), "HeadingLabel"))
			if e.heading == "Privacy":
				box.add_child(UI.label(L.privacy_note, "DimLabel"))
				CodeCover.add_switch(UI.option_box(box), "HideCodesObs")
		match e.kind:
			"bool":
				var cb := CheckBox.new()
				cb.theme_type_variation = "OptionCheck"
				cb.text = Lang.t(e.label)
				cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				cb.button_pressed = prefs.value(e.id) == true
				cb.toggled.connect(func(on: bool):
					c.set_value(e.id, on)
					redraw.call_deferred())
				cb.set_meta("opt_id", "obs/" + str(e.id)) # settings_screen.gd and check_reach.gd find a hand-built row by this
				UI.option_box(box).add_child(cb)
			"choice":
				var chosen := UI.option_box(box)
				chosen.add_child(UI.option_name(Lang.t(e.label)))
				var opt := OptionButton.new()
				UI.speak_option(opt, Lang.t(e.label))
				opt.custom_minimum_size.y = 56
				opt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a long choice wraps instead of widening the page past the screen
				opt.clip_text = true
				opt.fit_to_longest_item = false
				for i in e.values.size():
					opt.add_item(Lang.t(e.values[i][1]), i)
					if e.values[i][0] == prefs.value(e.id):
						opt.select(i)
				opt.item_selected.connect(func(i: int):
					c.set_value(e.id, e.values[i][0])
					redraw.call_deferred())
				UI.scroll_popup(opt)
				opt.set_meta("opt_id", "obs/" + str(e.id))
				chosen.add_child(opt)
			"skin":
				var skins := UI.option_box(box) # one box: the skin, its notes and what adds more of them
				skins.add_child(UI.option_name(Lang.t(e.label)))
				var names: Array = ObsPrefs.SKIN_ORDER.duplicate()
				for own in c.skin_list():
					names.append(own)
				if not names.has(prefs.value("skin")):
					names.append(prefs.value("skin")) # a skin whose folder is gone stays visible instead of silently changing
				var sk := OptionButton.new()
				sk.name = "ObsSkin"
				UI.speak_option(sk, Lang.t(e.label))
				sk.custom_minimum_size.y = 56
				sk.clip_text = true
				sk.fit_to_longest_item = false
				for i in names.size():
					sk.add_item(Lang.t(ObsPrefs.SKINS[names[i]].label) if ObsPrefs.SKINS.has(names[i]) else "%s (%s)" % [names[i], L.obs_skin_own], i)
					if names[i] == prefs.value("skin"):
						sk.select(i)
				sk.item_selected.connect(func(i: int):
					c.set_skin(names[i])
					redraw.call_deferred())
				UI.scroll_popup(sk)
				sk.set_meta("opt_id", "obs/" + str(e.id))
				skins.add_child(sk)
				var nl2 := UI.label(L.obs_skin_note, "DimLabel")
				nl2.name = "ObsSkinNote"
				skins.add_child(nl2)
				skins.add_child(_path(ObsPrefs.SKIN_DIR))
				if c.skin_list().is_empty():
					skins.add_child(UI.label(L.obs_skin_none_found, "DimLabel"))
				var fnote := UI.label(L.frame_note, "DimLabel")
				fnote.name = "ObsFrameNote"
				skins.add_child(fnote)
				var inote := UI.label(L.import_note, "DimLabel")
				inote.name = "ObsImportNote"
				skins.add_child(inote)
				var irow := VBoxContainer.new()
				irow.name = "ObsImportRow"
				var b_file := UI.button(L.import_button, func(): _pick(box, c, false, redraw))
				b_file.name = "ObsImportFile"
				irow.add_child(b_file)
				var b_dir := UI.button(L.import_folder_button, func(): _pick(box, c, true, redraw))
				b_dir.name = "ObsImportFolder"
				irow.add_child(b_dir)
				var b_open := UI.button(L.import_open_folder, func(): c.open_themes_folder())
				b_open.name = "ObsOpenThemes"
				irow.add_child(b_open)
				skins.add_child(irow)
			"text", "colour":
				var typed := UI.option_box(box)
				typed.add_child(UI.option_name(Lang.t(e.label)))
				var te := LineEdit.new()
				te.name = "Text_" + e.id
				UI.speak(te, Lang.t(e.label))
				te.max_length = ObsPrefs.TEXT_MAX if e.kind == "text" else 7
				if e.kind == "colour":
					te.placeholder_text = "RRGGBB"
				te.text = str(prefs.value(e.id))
				te.text_submitted.connect(func(s: String): c.set_value(e.id, s))
				te.focus_exited.connect(func(): c.set_value(e.id, te.text))
				te.set_meta("opt_id", "obs/" + str(e.id))
				typed.add_child(te)
		if e.id == "screen":
			box.add_child(UI.label(L.art_note, "DimLabel"))
			box.add_child(_path(ObsPrefs.ART_DIR))
		if e.id == "look":
			var a = c.assets
			var note: String = (L.px_ready if a.badge_set >= 0 else L.px_nobadges) % [a.glyphs.size(), a.leaders.size()] if a.has_font() else L.px_wait
			var nl := UI.label(note, "DimLabel")
			nl.name = "PixelAssets"
			box.add_child(nl)
		if e.id == "show_names":
			for t in [["name_me", L.name_me, prefs.name_me], ["name_partner", L.name_partner, prefs.name_partner]]:
				var named := UI.option_box(box)
				named.add_child(UI.option_name(t[1]))
				var le := LineEdit.new()
				le.max_length = 20
				UI.speak(le, t[1])
				le.text = t[2]
				le.text_submitted.connect(func(s: String): c.set_text(t[0], s))
				le.focus_exited.connect(func(): c.set_text(t[0], le.text))
				named.add_child(le)


# The "Prepare OBS" section: the WebSocket port and password, the camera, where it goes, the canvas, an optional Pokélink theme address
# and the button. The explanation sits behind the (i) button, not on the page. The password is held by the controller in memory only.
static func _prepare_section(box: VBoxContainer, c: Node, prefs: ObsPrefs, L: Dictionary, redraw: Callable) -> void:
	var head := HBoxContainer.new()
	head.name = "ObsAutoHead"
	var title := UI.label(L.auto_title, "HeadingLabel")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	head.add_child(info_button(box, L.auto_info_title, L.auto_info, "ObsAutoInfo"))
	box.add_child(head)
	if not c.is_on():
		box.add_child(UI.label(L.auto_need_obs, "DimLabel"))
		return
	var port_field := UI.option_box(box)
	port_field.add_child(UI.option_name(L.auto_port))
	var wsp := SpinBox.new()
	wsp.name = "ObsWsPort"
	UI.speak(wsp, L.auto_port)
	wsp.min_value = 1
	wsp.max_value = 65535
	wsp.step = 1
	wsp.value = prefs.ws_port
	wsp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wsp.value_changed.connect(func(v: float): c.set_ws_port(int(v)))
	port_field.add_child(wsp)
	var pw_field := UI.option_box(box)
	pw_field.add_child(UI.option_name(L.auto_password))
	var pw := LineEdit.new()
	pw.name = "ObsWsPassword"
	UI.speak(pw, L.auto_password)
	pw.secret = true
	pw.text = c.ws_password
	pw.max_length = 200
	pw.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pw.text_changed.connect(func(t: String): c.ws_password = t)
	pw_field.add_child(pw)
	var cam_field := UI.option_box(box)
	cam_field.add_child(UI.option_name(L.auto_camera))
	var crow := HBoxContainer.new()
	var cam := OptionButton.new()
	cam.name = "ObsCamera"
	UI.speak_option(cam, L.auto_camera)
	cam.set_meta("opt_id", "obs/cam")
	cam.custom_minimum_size.y = 56
	cam.clip_text = true
	cam.fit_to_longest_item = false
	cam.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var devs: Array = [{"name": L.auto_no_camera, "value": ""}]
	var known := prefs.cam_device == ""
	for d in c.cameras:
		devs.append(d)
		known = known or d.value == prefs.cam_device
	if not known:
		devs.append({"name": prefs.cam_name if prefs.cam_name != "" else prefs.cam_device, "value": prefs.cam_device}) # a saved pick stays visible before OBS is asked again
	for i in devs.size():
		cam.add_item(devs[i].name, i)
		if devs[i].value == prefs.cam_device:
			cam.select(i)
	cam.item_selected.connect(func(i: int): c.set_camera(devs[i].value, devs[i].name))
	UI.scroll_popup(cam)
	crow.add_child(cam)
	var find := UI.button(L.auto_find_cameras, func(): _find_cameras(box, c))
	find.name = "ObsFindCameras"
	find.disabled = c.setup_busy
	crow.add_child(find)
	cam_field.add_child(crow)
	if not c.cameras.is_empty():
		cam_field.add_child(UI.label(L.auto_cameras_found % c.cameras.size(), "DimLabel"))
	var pos_field := UI.option_box(box)
	pos_field.add_child(UI.option_name(L.auto_position))
	var pos := OptionButton.new()
	pos.name = "ObsCamPosition"
	UI.speak_option(pos, L.auto_position)
	pos.custom_minimum_size.y = 56
	pos.clip_text = true
	pos.fit_to_longest_item = false
	pos.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var shown: Array = []
	for e in ObsPrefs.CATALOG:
		if e.id == "cam":
			for v in e.values:
				if v[0] != "off":
					shown.append(v)
	for i in shown.size():
		pos.add_item(Lang.t(shown[i][1]), i)
		if shown[i][0] == prefs.value("cam"):
			pos.select(i)
	pos.item_selected.connect(func(i: int):
		c.set_value("cam", shown[i][0])
		redraw.call_deferred())
	UI.scroll_popup(pos)
	pos_field.add_child(pos)
	var fmt_field := UI.option_box(box)
	fmt_field.add_child(UI.option_name(L.auto_format))
	var fmt := OptionButton.new()
	fmt.name = "ObsCanvas"
	UI.speak_option(fmt, L.auto_format)
	fmt.custom_minimum_size.y = 56
	fmt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fmt.add_item(L.auto_format_landscape, 0)
	fmt.add_item(L.auto_format_vertical, 1)
	UI.scroll_popup(fmt)
	fmt.select(1 if prefs.setup_format == ObsPrefs.FORMAT_VERTICAL else 0)
	fmt.item_selected.connect(func(i: int): c.set_setup_format(ObsPrefs.FORMAT_VERTICAL if i == 1 else ObsPrefs.FORMAT_DEFAULT))
	fmt_field.add_child(fmt)
	var theme_field := UI.option_box(box)
	theme_field.add_child(UI.option_name(L.auto_theme))
	var th := LineEdit.new()
	th.name = "ObsThemeUrl"
	UI.speak(th, L.auto_theme)
	th.max_length = ObsPrefs.THEME_URL_MAX
	th.text = prefs.theme_url
	th.placeholder_text = "https://"
	th.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	th.text_submitted.connect(func(t: String): c.set_theme_url(t))
	th.focus_exited.connect(func(): c.set_theme_url(th.text))
	theme_field.add_child(th)
	var air := UI.label(L.auto_onair, "DimLabel")
	air.name = "ObsOnAirNote"
	box.add_child(air)
	var go := UI.button(L.auto_button, func(): prepare(box, c, th))
	go.name = "ObsPrepare"
	go.disabled = c.setup_busy
	box.add_child(go)


## A folder on this device: one long word with no space, so it may break anywhere
static func _path(dir: String) -> Label:
	var l := UI.label(ProjectSettings.globalize_path(dir), "DimLabel")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


## The small (i) button: opens the explanation in a notice (the page itself carries no explanation text)
static func info_button(box: Node, title: String, body: String, button_name: String) -> Button:
	var b := UI.info_button(title, body)
	for c in b.pressed.get_connections():
		b.pressed.disconnect(c.callable)
	b.pressed.connect(func(): Notices.open("D45", box, {"title": title, "body": body}, {}))
	b.name = button_name
	return b


static func _find_cameras(box: Node, c: Node) -> void:
	var r: Dictionary = await c.find_cameras()
	if not r.ok and r.get("error", "") != "busy":
		_say(box, c.setup_message(r))
	elif r.ok and r.devices.is_empty(): # the page would show nothing at all
		_say(box, c.setup_message({"ok": false, "error": "no_camera"}))


## The Prepare OBS button. Returns what was said.
static func prepare(box: Node, c: Node, theme: LineEdit) -> Dictionary:
	var r: Dictionary = {"ok": false, "error": "theme"}
	if c.set_theme_url(theme.text): # a typed address counts even if the field never lost focus
		r = await c.prepare_obs()
	var msg: Dictionary = c.setup_message(r)
	_say(box, msg)
	return msg


# A notice with a result (title and body); where the page is not in the tree (a script check) nothing opens. `box` has no type: the
# page may have been left, and freed, while OBS answered
static func _say(box, msg: Dictionary) -> void:
	if is_instance_valid(box) and box.is_inside_tree():
		Notices.open("D45", box, msg, {})


# "Import a theme...": the system's file (or folder) dialog; the pick is imported on the next frame (the page redraws when the skin changes)
static func _pick(box: Node, c: Node, folder: bool, redraw: Callable) -> void:
	var L := ObsPrefs.labels()
	var d := FileDialog.new()
	d.file_mode = FileDialog.FILE_MODE_OPEN_DIR if folder else FileDialog.FILE_MODE_OPEN_FILE
	d.access = FileDialog.ACCESS_FILESYSTEM
	d.title = L.import_dialog_dir if folder else L.import_dialog_file
	if not folder:
		d.filters = PackedStringArray(["*.zip, *.png ; " + L.import_button.trim_suffix("...")])
	d.use_native_dialog = true
	var done := func(path: String) -> void:
		d.queue_free()
		import_picked.call_deferred(box, c, path, redraw)
	d.file_selected.connect(done)
	d.dir_selected.connect(done)
	d.canceled.connect(func(): d.queue_free())
	box.add_child(d)
	d.popup_centered_ratio(0.7)


## A theme was picked: imported, selected, and the result said in a notice (the refusal's reason, or that it worked)
static func import_picked(box: Node, c: Node, path: String, redraw: Callable) -> Dictionary:
	var r: Dictionary = c.import_theme(path)
	var L := ObsPrefs.labels()
	if is_instance_valid(box) and box.is_inside_tree():
		Notices.open("D45", box, {"title": L.import_title, "body": preload("res://obs_control.gd").import_message(r)}, {})
	redraw.call_deferred()
	return r


## One drop-down per player: our own team (first) or a Pokelink theme that measured readable in our slots (obs_themes.gd)
static func _theme_pickers(box: VBoxContainer, c: Node, prefs: ObsPrefs, L: Dictionary, redraw: Callable) -> void:
	for i in 2:
		var side := "me" if i == 0 else "partner"
		var lbl := Label.new()
		lbl.text = L["mix_theme_" + side]
		box.add_child(lbl)
		var values: Array = [""] + ObsThemes.THEMES.keys()
		var pick := OptionButton.new()
		pick.name = "PokelinkTheme_" + side
		pick.set_meta("opt_id", "obs/pl_" + side)
		for id in values:
			pick.add_item(L["mix_own"] if id == "" else str(id).replace("-", " ").capitalize())
		pick.select(maxi(0, values.find(prefs.theme_me if side == "me" else prefs.theme_partner)))
		pick.item_selected.connect(func(i: int) -> void:
			c.set_theme(side, values[i])
			redraw.call())
		box.add_child(pick)


# The Pokélink section: the credit, the switch and, while the switch and the OBS view are on, the three theme addresses with
# Copy buttons, how many themes are connected and the last refusal in words. The addresses are rebuilt on every redraw, so a change of
# the port or of the player names shows at once.
static func _pokelink(box: VBoxContainer, c: Node, prefs: ObsPrefs, L: Dictionary, redraw: Callable) -> void:
	box.add_child(UI.label(L.pokelink_title, "HeadingLabel"))
	var credit := UI.label(L.pokelink_credit, "DimLabel")
	credit.name = "PokelinkCredit"
	box.add_child(credit)
	var sw := CheckBox.new()
	sw.name = "PokelinkSwitch"
	sw.text = L.pokelink_switch
	sw.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sw.button_pressed = prefs.pokelink
	sw.toggled.connect(func(on: bool):
		c.set_pokelink(on)
		redraw.call_deferred())
	var switches := UI.option_box(box)
	sw.theme_type_variation = "OptionCheck"
	switches.add_child(sw)
	var lt := CheckBox.new()
	lt.name = "LocalThemeSwitch"
	lt.text = L.local_theme_switch
	lt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lt.button_pressed = prefs.local_theme
	lt.toggled.connect(func(on: bool): c.set_local_theme(on))
	lt.theme_type_variation = "OptionCheck"
	switches.add_child(lt)
	if not prefs.pokelink:
		return
	if not c.is_on():
		box.add_child(UI.label(L.pokelink_need_obs, "DimLabel"))
		return
	_theme_pickers(box, c, prefs, L, redraw)
	box.add_child(UI.label(L.pokelink_setup, "DimLabel"))
	var rows := [
		["me", L.pokelink_one % ObsPrefs.PL.username("me", prefs), func(): return prefs.pokelink_url(ObsPrefs.POKELINK_ONE, ["me"])],
		["partner", L.pokelink_one % ObsPrefs.PL.username("partner", prefs), func(): return prefs.pokelink_url(ObsPrefs.POKELINK_ONE, ["partner"])],
		["both", L.pokelink_both % [ObsPrefs.PL.username("me", prefs), ObsPrefs.PL.username("partner", prefs)], func(): return prefs.pokelink_url(ObsPrefs.POKELINK_MASS, ["me", "partner"])],
	]
	for r in rows:
		box.add_child(UI.label(r[1], "DimLabel"))
		var row := HBoxContainer.new()
		var url := AddressBox.new() # selectable, read-only, like the view addresses
		url.name = "PokelinkUrl_" + r[0]
		UI.speak(url, r[1])
		url.follow(c, r[2])
		url.editable = false
		url.custom_minimum_size = Vector2(0, 56)
		url.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(url)
		var copy := UI.copies(UI.button(L.copy, func(): pass), r[2])
		copy.name = "PokelinkCopy_" + r[0]
		UI.speak(copy, "%s: %s" % [L.copy, r[1]])
		row.add_child(copy)
		box.add_child(row)
	box.add_child(UI.label(L.pokelink_names_note, "DimLabel"))
	var live := UI.label(L.pokelink_live % c.server.ws_live(), "DimLabel")
	live.name = "PokelinkLive"
	box.add_child(live)
	var why := ObsPrefs.pokelink_refusal(c.server.ws_last_refusal)
	if why != "":
		var last := UI.label(L.pokelink_last % why, "DimLabel")
		last.name = "PokelinkRefusal"
		box.add_child(last)
	box.add_child(UI.button(L.pokelink_refresh, func(): redraw.call_deferred()))
	box.add_child(UI.label(L.pokelink_privacy, "DimLabel"))


## A read-only address box that follows the controller: a title or a name typed on the page rewrites it without a redraw (which would
## take the focus from what is being typed in next).
class AddressBox extends TextEdit:
	var _make: Callable

	func follow(c: Node, make: Callable) -> void:
		_make = make
		text = str(make.call())
		c.changed.connect(_remake)

	func _remake() -> void:
		var now := str(_make.call())
		if now != text:
			text = now
