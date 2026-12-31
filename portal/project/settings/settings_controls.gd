# SPDX-License-Identifier: GPL-3.0-or-later

# The personal pages of the settings screen: touch controls, controller, two players in one window, the fast-forward key, overlays and the
# stream options, plus the shared row builder for catalogs kept outside settings.gd. Created by settings_screen.gd, which keeps the
# state and delegates here.
extends RefCounted

const CodeCover := preload("res://code_cover.gd")
const LibraryScreen := preload("res://library_screen.gd")
const Gamepad := preload("res://gamepad.gd")
const Lang := preload("res://lang.gd")
const ObsPrefs := preload("res://obs_prefs.gd")
const OptionRow := preload("res://option_row.gd")
const OverlayPrefs := preload("res://overlay_prefs.gd")
const OverlayStyle := preload("res://overlay_style.gd")
const PhoneRow := preload("res://phone_row.gd")
const Seats := preload("res://seats.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const StreamPrefs := preload("res://stream_prefs.gd")
const TouchPrefs := preload("res://touch_prefs.gd")
const NAME_WIDTH := 64 # the column of the game's own button names ("Select" is the longest): the rest is for what is assigned
const TwoPlayers := preload("res://two_players.gd")
const UI := preload("res://ui.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


# The boxes drawn over the game (overlay_prefs.gd): a preview that follows the choices, then the options, the editor and the reset.
# Personal to this device: nothing here is sent to the game or to your partner. Applied at once.
func _fill_overlays(box: VBoxContainer) -> void:
	box.add_child(scr._rows._note(Lang.t("The boxes the app draws over the game: invitations, notices, the partner indicator and the status band. Only this device: nothing here is sent to your partner.")))
	var panel := PanelContainer.new()
	var inner := VBoxContainer.new()
	var label := Label.new()
	label.text = Lang.t("Player 1 has reached a story moment. Walk over there?")
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inner.add_child(label)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var go := UI.button(Lang.t("Go"), func(): pass)
	var later := UI.button(Lang.t("Later"), func(): pass)
	row.add_child(go)
	row.add_child(later)
	inner.add_child(row)
	panel.add_child(inner)
	box.add_child(panel)
	scr.sample = {"panel": panel, "label": label, "go": go, "later": later}
	_skin_sample()
	_pref_rows(box, OverlayPrefs.CATALOG, scr.overlay.value, _change_overlay, "overlay/", scr.PAGE_OVERLAYS)
	box.add_child(UI.button(Lang.t("Place the overlays"), func(): scr.edit_overlays.emit()))
	box.add_child(scr._rows._note(Lang.t("Drag the invitation, the notice and the partner indicator where you want them.")))
	_fill_stream(box)
	# last on the page and quiet: it undoes work, it is not what anyone came here to do
	var reset := UI.button(Lang.t("Reset the overlay look and places"), func(): _ask_reset_overlays(box), "danger_ghost")
	reset.name = "reset_overlays"
	box.add_child(reset)


func _ask_reset_overlays(box: VBoxContainer) -> void:
	scr._confirm("reset_overlays_dialog", Lang.t("Reset the overlays?"), Lang.t("Every overlay option on this page goes back to its default, and so do the places you dragged the overlays to. The streamer panel does not change."), [], Lang.t("Reset"), func():
		scr.overlay.reset()
		_save_overlay()
		scr._later(func(): # the page is built again: a pad or the keyboard stays on this button
			var focus_back := Gamepad.keep_focus(box)
			scr._fill(scr.PAGE_OVERLAYS, box)
			focus_back.call()))


# The streamer panel, a team box over the game for a phone that streams its own screen. Its own
# [stream] section (stream_prefs.gd): the switch is off by default, and the texts typed here never travel in a profile. main.gd reads the
# section back on overlay_changed.
func _fill_stream(box: VBoxContainer) -> void:
	var sp := StreamPrefs.new()
	sp.load_from(scr.cfg)
	var choices: Array[Dictionary] = []
	for e in StreamPrefs.CATALOG:
		if e.kind != "text":
			choices.append(e)
	_pref_rows(box, choices, sp.value, func(id: String, v: Variant): _change_stream(sp, id, v), "stream/", scr.PAGE_OVERLAYS)
	# The privacy sentence sits behind an "i" button (no inline explanation)
	var panel_box := UI.option_box(box)
	var privacy_row := HBoxContainer.new()
	privacy_row.name = "stream_privacy"
	var privacy_title := UI.option_name(Lang.t("Streamer panel"), false)
	privacy_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	privacy_row.add_child(privacy_title)
	var privacy_info := UI.info_button(Lang.t("Streamer panel"), Lang.t("The panel never shows the room code. It shows no real names unless you turn them on in OBS view, on a computer. It asks your partner for nothing more. Sharing your screen shows everything on it: the screens before the game and the game's menu show the room code, and notifications pop up over it, so turn on Do Not Disturb."))
	privacy_info.name = "stream_privacy_info"
	privacy_row.add_child(privacy_info)
	panel_box.add_child(privacy_row)
	CodeCover.add_switch(panel_box, "HideCodesStream")
	var live: Label = scr._rows._note(Lang.t("Start the live only once the game itself is on screen: the screens before it, and the game's menu, show the room code."))
	live.name = "stream_live_note"
	panel_box.add_child(live)
	for e in StreamPrefs.CATALOG:
		if e.kind != "text":
			continue
		var wrap := UI.option_box(box)
		wrap.add_child(UI.option_name(Lang.t(e.label)))
		var le := LineEdit.new()
		le.name = "stream_" + e.id
		UI.speak(le, Lang.t(e.label))
		le.max_length = ObsPrefs.TEXT_MAX
		le.text = sp.value(e.id)
		var id: String = e.id
		var commit := func(_t := ""):
			if le.text != sp.value(id):
				_change_stream(sp, id, le.text)
				le.text = sp.value(id)
		le.text_submitted.connect(commit)
		le.focus_exited.connect(commit)
		wrap.add_child(le)
		scr._nav._reg("stream/" + id, wrap.get_parent(), Lang.t(e.label), scr.PAGE_OVERLAYS)


func _change_stream(sp: StreamPrefs, id: String, v: Variant) -> void:
	sp.set_value(id, v)
	sp.save_to(scr.cfg)
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path)
	scr.overlay_changed.emit()


func _skin_sample() -> void:
	if scr.sample.is_empty():
		return
	OverlayStyle.skin_panel(scr.sample.panel, scr.overlay)
	OverlayStyle.skin_label(scr.sample.label, scr.overlay)
	OverlayStyle.skin_button(scr.sample.go, scr.overlay, true)
	OverlayStyle.skin_button(scr.sample.later, scr.overlay, false)


func _change_overlay(id: String, v: Variant) -> void:
	scr.overlay.set_value(id, v)
	_save_overlay()


func _save_overlay() -> void:
	scr.overlay.save_to(scr.cfg)
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path) # atomic: a crash never leaves it half-written
	_skin_sample()
	scr.overlay_changed.emit()


# The on-screen controls (touch_prefs.gd): personal to this device, they never reach the game or the partner. Applied at once.
func _fill_touch(box: VBoxContainer) -> void:
	box.add_child(scr._rows._note(Lang.t("The on-screen controls. Only this device: nothing here is sent to the game or to your partner.")))
	_pref_rows(box, TouchPrefs.CATALOG, scr.prefs.value, _change_touch, "touch/", scr.PAGE_TOUCH)
	box.add_child(UI.button(Lang.t("Edit layout"), func(): scr.edit_layout.emit()))
	box.add_child(scr._rows._note(Lang.t("Drag each control where you want it and resize it. Portrait and landscape are saved apart.")))


# The "Experimental" mark of a feature (ui.gd experimental_tag) with the "i" text of that feature
func _experimental(kind: String) -> Control:
	match kind:
		"plus":
			# Extreme+ ships in pair battles only
			return UI.experimental_tag(Lang.t("Extreme+ is experimental in this alpha. It plays only in pair battles, on the games that have it, and it has not been checked in a long real game yet, so a battle may feel off. Single battles play Extreme. Your ROM and your saves are not affected."))
		"own_language": # the pairs in GameLanguage.PROVEN_TOGETHER were played in stretches: reword this when one has been played through
			return UI.experimental_tag(Lang.t("Each player in their own language is on trial: no pair of languages has been played through in a real game yet, so a scene may stop or a wait may not end. Turn it off to play as before. Your ROM and your saves are not affected."))
		"controller":
			return UI.experimental_tag(Lang.t("Game controller support is experimental in this alpha. Many pads work, but the button names or the layout may be wrong for some models, especially over Bluetooth on a phone. You can assign every button yourself on this page."))
		_:
			return UI.experimental_tag(Lang.t("The OBS view and the streamer panel are experimental in this alpha. They have only been checked without a real stream, so expect rough edges. Streaming a modified game may break the rules of the platform you stream to, so read them first."))


# A heading of a prefs page shows only while a card under it does (the level hides cards: a heading over nothing is noise)
func _sync_heads() -> void:
	var live: Array = []
	for h in scr.heads:
		if is_instance_valid(h.label):
			h.label.visible = h.nodes.any(func(n): return is_instance_valid(n) and n.visible) != h.get("none", false)
			live.append(h)
	scr.heads = live


# One row per option of a prefs catalog (touch_prefs.gd, gamepad.gd, partner, overlays, extras, sound, streamer panel): the same
# option_row.gd as the rules, applied through set_value at once
func _pref_rows(box: VBoxContainer, catalog: Array[Dictionary], get_value: Callable, set_value: Callable, prefix: String, page: String) -> void:
	var head := {}
	var none := {"label": scr._rows._none_here("none_here"), "nodes": [], "none": true}
	if page == scr.PAGE_EXTRAS: # every extra is above the first level: without a word the page looked broken
		box.add_child(none.label)
		scr.heads.append(none)
	else:
		none.label.free()
	for e in catalog:
		if e.has("heading"):
			head = {"label": UI.label(Lang.t(e.heading), "HeadingLabel"), "nodes": []}
			scr.heads.append(head)
			box.add_child(head.label)
		if e.has("experimental"):
			box.add_child(_experimental(e.experimental))
		var kind: String = "number" if e.kind == "range" else e.kind
		var raw: bool = e.get("raw", false)
		var spec := {"id": e.id, "kind": kind, "label": Lang.t(e.label), "default": e.get("default")}
		if e.get("desc", "") != "":
			spec.desc = Lang.t(e.desc)
		if kind == "choice":
			spec.values = e.values.map(func(pair): return [pair[0], pair[1] if raw else Lang.t(pair[1])])
		elif kind == "number":
			spec.min = e.min
			spec.max = e.max
			spec.step = e.step
			if e.step is float: # a fractional step (the controller's menu hold): one decimal
				spec.clamp = func(v: Variant) -> Variant: return snappedf(float(v), float(e.step))
				spec.fmt = func(v: Variant) -> String: return "%.1f%s" % [float(v), Lang.t(e.unit)]
			else:
				spec.clamp = func(v: Variant) -> Variant: return roundi(v)
				spec.fmt = func(v: Variant) -> String: return Lang.t(e.zero) if roundi(v) == 0 and e.has("zero") else "%d%s" % [roundi(v), Lang.t(e.unit)]
		var holder := {}
		spec.commit = func(v: Variant):
			set_value.call(e.id, v)
			if holder.h.has("show"): # the commit can rebuild the page, which strips the old row's handle (OptionRow.build)
				holder.h.show.call(get_value.call(e.id))
		var h: Dictionary = OptionRow.build(spec)
		holder.h = h
		h.show.call(get_value.call(e.id))
		box.add_child(h.node)
		scr._nav._reg(prefix + str(e.id), h.node, Lang.t(e.label), page)
		scr.regs[-1].desc = Lang.t(str(e.get("desc", "")))
		none.nodes.append(h.node)
		if not head.is_empty():
			head.nodes.append(h.node)
	if prefix == "video/": # what the player added to the picture from outside (library_screen.gd)
		var borders := UI.button(Lang.t("Borders"), func(): LibraryScreen.open(scr))
		borders.name = "library_button"
		scr._nav._reg("video/borders", borders, Lang.t("Borders"), page, "border borders frame")
		box.add_child(borders)
	_sync_heads()


# Game controllers (gamepad.gd): the options, then what every GBA key is assigned to on the controller in use
func _fill_controller(box: VBoxContainer) -> void:
	var list := UI.button(Lang.t("Keys and buttons list"), func(): scr.shortcuts_requested.emit())
	list.name = "shortcuts_button"
	box.add_child(list)
	box.add_child(scr._rows._note(Lang.t("Game controllers, by USB or Bluetooth (pair them in the system first). Only this device: nothing here is sent to the game or to your partner.")))
	if scr.pad_conf.devices.is_empty():
		box.add_child(scr._rows._note(Lang.t("No controller connected. Connect one and press a button on it.")))
	for d in scr.pad_conf.devices:
		var info: Dictionary = scr.pad_conf.devices[d]
		box.add_child(scr._rows._note((Lang.t("Connected: %s") % info.name) if info.known else (Lang.t("Connected: %s (not in the system's list of controllers: assign every button below)") % info.name)))
	scr.last_input_label = scr._rows._note(scr._last_input_text()) # what the last button, axis or key was (to identify an unknown pad)
	scr.last_input_label.name = "last_input"
	box.add_child(scr.last_input_label)
	scr._fill_windows(box)
	_fill_two_players(box)
	PhoneRow.build(box, Seats.cur(), scr._on_pad_changed) # the phone as this seat's pad (phone_row.gd)
	# the search reaches the phone rows by the words a player would type (English and the language shown: "móvil", "teléfono", "mando")
	var words := "phone mobile cell smartphone pad controller qr wifi player seat " + Lang.t("phone mobile controller gamepad")
	var phone_head := box.get_node_or_null("PhoneHead")
	if phone_head != null:
		scr._nav._reg("phone/controller", phone_head, Lang.t("Phone as controller"), scr.PAGE_CONTROLLER, words)
	var phone_buttons := box.get_node_or_null("PhoneButtons")
	if phone_buttons != null:
		scr._nav._reg("phone/add", phone_buttons, Lang.t("Add a phone player"), scr.PAGE_CONTROLLER, words)
	PhoneRow.build_third(box, scr._on_pad_changed) # a third player (a pad), next to the phone row
	_pref_rows(box, Gamepad.CATALOG, scr.pad_conf.value, _change_pad, "pad/", scr.PAGE_CONTROLLER)
	_fill_speed_key(box)
	box.add_child(UI.label(Lang.t("Button assignments"), "HeadingLabel"))
	if not scr.pad_conf.attached():
		box.add_child(scr._rows._note(Lang.t("Connect a controller to assign its buttons. The left stick always moves, the Guide button (or Select and Start held) opens the menu.")))
		return
	box.add_child(scr._rows._note(Lang.t("For %s. Pick Assign, then press the button, trigger or stick direction you want. The left stick is always the directions.") % scr.pad_conf.active_name()))
	var map = scr.pad_conf.bindings_for(scr.pad_conf.active_guid())
	var family = scr.pad_conf.active_family()
	for k in Gamepad.ACTIONS:
		var row := HBoxContainer.new()
		if k in Gamepad.PULSES or k == Gamepad.HOLD:
			box.add_child(UI.label(Gamepad.action_name(k), "", false)) # a long translated name does not fit the name column
		else:
			var name_label := UI.label(k, "", false)
			name_label.custom_minimum_size.x = NAME_WIDTH
			row.add_child(name_label)
		var now: bool = scr.pad_conf.listening == k
		var shown := UI.label(Lang.t("Press a button on the controller...") if now else Gamepad.token_text(map[k], family), "DimLabel")
		row.add_child(shown)
		var assign := UI.button(Lang.t("Cancel") if now else Lang.t("Assign"), func(): _assign_pressed(k, now))
		assign.name = "assign_" + k
		row.add_child(assign)
		box.add_child(row)
		var shared: Array = Gamepad.ACTIONS.filter(func(o): return o != k and map[o] != "" and map[o] == map[k])
		if not shared.is_empty(): # allowed, but never in silence
			var also: Control = scr._rows._note(Lang.t("The same button also does: %s") % ", ".join(shared.map(func(o): return Gamepad.action_name(o))))
			also.name = "also_" + k
			box.add_child(also)
	var reset = UI.button(Lang.t("Reset to default"), func(): scr.pad_conf.reset_map(scr.pad_conf.active_guid()))
	reset.name = "reset_map"
	box.add_child(reset)
	box.add_child(scr._rows._note(Lang.t("The assignments are kept for this model of controller. Reset puts the layout's defaults back.")))


# Several players on one PC (desktop only, seats.gd): which controllers this window listens to, and another window for another player
func _fill_windows(box: VBoxContainer) -> void:
	if not Seats.supported() or SoundPrefs.on_phone():
		return
	box.add_child(UI.label(Lang.t("Players on this computer"), "HeadingLabel"))
	box.add_child(scr._rows._note(Lang.t("This is window %d. Each player can have a window of their own, with their own controller, settings and saves.") % Seats.cur()))
	var col := UI.option_box(box) # one box: which controllers this window plays with
	var all := CheckBox.new()
	all.theme_type_variation = "OptionCheck"
	all.name = "listen_all"
	all.text = Lang.t("This window listens to every controller")
	all.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	all.button_pressed = scr.pad_conf.listen_all
	all.toggled.connect(func(on: bool): scr.pad_conf.set_listen_all(on))
	col.add_child(all)
	if scr.pad_conf.has_no_pad(): # a later window starts with no controller; the notice on the window sends the player here
		var none = scr._rows._note(Lang.t("This window has no controller yet. Tick one below for this window."))
		none.name = "no_pad_note"
		col.add_child(none)
	if not scr.pad_conf.listen_all:
		if scr.pad_conf.devices.is_empty():
			col.add_child(scr._rows._note(Lang.t("No controller connected. Connect one and press a button on it.")))
		var ids = scr.pad_conf.devices.keys()
		ids.sort()
		for d in ids:
			var cb := CheckBox.new()
			cb.name = "listen_%d" % d
			cb.text = Lang.t("Controller %d: %s") % [scr.pad_conf.number_of(d), scr.pad_conf.devices[d].name]
			cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			cb.button_pressed = scr.pad_conf.listens_to(d)
			cb.toggled.connect(func(on: bool): scr.pad_conf.set_listens(d, on))
			col.add_child(cb)
		col.add_child(scr._rows._note(Lang.t("Tick the controllers this window plays with. Press a button on a controller and the Last input line above shows its number. Kept until the window closes.")))
	if TwoPlayers.active != null: # in the shell a seat is added by the Add a player rows below, never by another process
		return
	var full := Seats.open_count() >= Seats.MAX
	var open := UI.button(Lang.t("Open another window"), _open_window)
	open.name = "open_window"
	open.disabled = full or not Seats.opener.is_valid()
	box.add_child(open)
	box.add_child(scr._rows._note(Lang.t("%d windows are open, the most allowed.") % Seats.MAX if full else
		Lang.t("Up to %d windows. The new one opens with its own settings and saves (the ROMs are shared): move it to another monitor if you like.") % Seats.MAX))


# Both players in ONE window of this PC (two_players.gd). Only from the lobby's settings, with no other window open and no game running.
func _fill_two_players(box: VBoxContainer) -> void:
	if not Seats.supported() or SoundPrefs.on_phone():
		return
	box.add_child(UI.label(Lang.t("Two players in one window"), "HeadingLabel"))
	var go = UI.button(Lang.t("Two players in one window"), func(): scr.two_players_requested.emit())
	go.name = "two_players"
	go.disabled = scr.scope != scr.SCOPE_LOBBY or not TwoPlayers.opener.is_valid() or Seats.open_count() > 1 or TwoPlayers.active != null
	box.add_child(go)
	var why := ""
	if TwoPlayers.active != null:
		why = Lang.t("Two players already share this window. Press F9 for its controls.")
	elif scr.scope != scr.SCOPE_LOBBY:
		why = Lang.t("Start it from Settings on the first screen, with no game running.")
	elif Seats.open_count() > 1:
		why = Lang.t("Another window is open: close it first.")
	if why != "":
		var line: Label = scr._rows._note(why)
		line.name = "two_players_why"
		box.add_child(line)
	box.add_child(scr._rows._note(Lang.t("Both players share this window, side by side or stacked, each with their own controller, settings and saves. Press F9 in it for its controls.")))


func _open_window() -> void:
	var why: String = Seats.opener.call() if Seats.opener.is_valid() else "failed"
	if why == "":
		scr.pad_conf._say(Lang.t("Opening another window..."))
	elif why == "full":
		scr.pad_conf._say(Lang.t("%d windows are open, the most allowed.") % Seats.MAX)
	else:
		scr.pad_conf._say(Lang.t("The other window could not be opened."))


# The keyboard's Speed key: one more row, before the pad's assignments, so it shows with no controller connected too
func _fill_speed_key(box: VBoxContainer) -> void:
	box.add_child(UI.label(Lang.t("Keyboard"), "HeadingLabel"))
	box.add_child(scr._rows._note(Lang.t("The keys the game reads on a keyboard, or on a controller that acts as a keyboard. Pick Assign, then press the key you want (Esc cancels, and is always the menu).")))
	var keys := UI.option_box(box) # the key table is one card
	for k in Gamepad.GBA: # one row per GBA key
		var krow := HBoxContainer.new()
		var kname := UI.label(k, "", false)
		kname.custom_minimum_size.x = NAME_WIDTH
		krow.add_child(kname)
		var know: bool = scr.pad_conf.key_target == k
		krow.add_child(UI.label(Lang.t("Press a key...") if know else Gamepad.key_label(scr.pad_conf.key_code(k)), "DimLabel"))
		var kassign = UI.button(Lang.t("Cancel") if know else Lang.t("Assign"), func(): scr.pad_conf.cancel_listen() if know else scr.pad_conf.listen_key(k))
		kassign.name = "assign_key_" + k
		krow.add_child(kassign)
		keys.add_child(krow)
	var kreset = UI.button(Lang.t("Reset the game keys"), func(): scr.pad_conf.reset_keys())
	kreset.name = "reset_keys"
	keys.add_child(kreset)
	var speed := UI.option_box(box)
	speed.add_child(UI.option_name(Lang.t(Gamepad.SPEED), false)) # on its own line: "Geschwindigkeit" does not fit the name column of a phone
	var row := HBoxContainer.new()
	var now: bool = scr.pad_conf.key_target == Gamepad.SPEED
	row.add_child(UI.label(Lang.t("Press a key...") if now else scr.pad_conf.speed_key, "DimLabel"))
	var assign = UI.button(Lang.t("Cancel") if now else Lang.t("Assign"), func(): scr.pad_conf.cancel_listen() if now else scr.pad_conf.listen_key(Gamepad.SPEED))
	assign.name = "assign_speed_key"
	row.add_child(assign)
	speed.add_child(row)
	var reset = UI.button(Lang.t("Reset to default"), func(): scr.pad_conf.reset_speed_key())
	reset.name = "reset_speed_key"
	speed.add_child(reset)
	speed.add_child(scr._rows._note(Lang.t("The key that changes the game speed (x1 to x4). The keys the game uses are not allowed.")))
	var hold := UI.option_box(box)
	hold.add_child(UI.option_name(Gamepad.action_name(Gamepad.HOLD), false))
	var hold_row := HBoxContainer.new()
	var holding: bool = scr.pad_conf.key_target == Gamepad.HOLD
	var hold_name: String = scr.pad_conf.hold_key if scr.pad_conf.hold_key != "" else Lang.t("Not assigned")
	hold_row.add_child(UI.label(Lang.t("Press a key...") if holding else hold_name, "DimLabel"))
	var hold_assign = UI.button(Lang.t("Cancel") if holding else Lang.t("Assign"), func(): scr.pad_conf.cancel_listen() if holding else scr.pad_conf.listen_key(Gamepad.HOLD))
	hold_assign.name = "assign_hold_key"
	hold_row.add_child(hold_assign)
	hold.add_child(hold_row)
	var hold_reset = UI.button(Lang.t("Reset to default"), func(): scr.pad_conf.reset_hold_key())
	hold_reset.name = "reset_hold_key"
	hold.add_child(hold_reset)
	hold.add_child(scr._rows._note(Lang.t("The game runs as fast as it can while this key is held down. Your chosen speed stays as it is.")))
	for i in Gamepad.SIGNAL_ACTIONS.size():
		_fill_signal_key(box, i)


func _change_pad(id: String, v: Variant) -> void:
	scr.pad_conf.set_value(id, v)
	if id == "layout":
		scr._fill(scr.PAGE_CONTROLLER, scr.controller_box) # the defaults on show change


func _assign_pressed(key: String, cancel: bool) -> void:
	if cancel:
		scr.pad_conf.cancel_listen()
	else:
		scr.pad_conf.listen(key)


func _change_partner(id: String, v: Variant) -> void:
	scr.partner.set_value(id, v)
	scr.partner.save_to(scr.cfg)
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path) # atomic: a crash never leaves it half-written
	scr.partner_changed.emit()


func _change_extras(id: String, v: Variant) -> void:
	scr.extras.set_value(id, v)
	scr.extras.save_to(scr.cfg)
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path) # atomic: a crash never leaves it half-written
	scr.extras_changed.emit()


func _change_sound(id: String, v: Variant) -> void:
	scr.sound.set_value(id, v)
	scr.sound.apply(id == "fullscreen")
	scr.sound.save_to(scr.cfg)
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path)


func _change_touch(id: String, v: Variant) -> void:
	scr.prefs.set_value(id, v)
	scr.prefs.save_to(scr.cfg)
	preload("res://portal.gd").save_cfg(scr.cfg, scr.config_path) # atomic: a crash never leaves it half-written
	scr.touch_changed.emit()


# The keyboard key of a quick signal (the controller button is one of the assignments below)
func _fill_signal_key(box: VBoxContainer, i: int) -> void:
	var id: String = Gamepad.SIGNAL_ACTIONS[i]
	var col := UI.option_box(box)
	var title := UI.option_name(Gamepad.action_name(id), false)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(title)
	var row := HBoxContainer.new()
	var now: bool = scr.pad_conf.key_target == id
	var key: String = scr.pad_conf.signal_keys[i] if scr.pad_conf.signal_keys[i] != "" else Lang.t("Not assigned")
	row.add_child(UI.label(Lang.t("Press a key...") if now else key, "DimLabel"))
	var assign = UI.button(Lang.t("Cancel") if now else Lang.t("Assign"), func(): scr.pad_conf.cancel_listen() if now else scr.pad_conf.listen_key(id))
	assign.name = "assign_%s_key" % id
	row.add_child(assign)
	col.add_child(row)
	var reset = UI.button(Lang.t("Reset to default"), func(): scr.pad_conf.reset_signal_key(i))
	reset.name = "reset_%s_key" % id
	col.add_child(reset)
