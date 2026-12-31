# SPDX-License-Identifier: GPL-3.0-or-later

# Page builders of the Local game screen that only the join side shows: the waiting card, the join-only page and the saved-pairing
# rejoin. Created by local_game.gd, which keeps the state and delegates here.
extends RefCounted

const CrashLog := preload("res://crash_log.gd")
const FailSteps := preload("res://fail_steps.gd")
const JoinGame := preload("res://join_game.gd")
const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


func _build_waiting(parent: VBoxContainer) -> void:
	var card := UI.card("")
	scr.wait_box = card[0]
	scr.wait_box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	scr.wait_box.hide()
	parent.add_child(scr.wait_box)
	var inner: VBoxContainer = card[1]
	inner.add_theme_constant_override("separation", 16)
	scr.wait_title = scr._label("", "HeadingLabel")
	UITheme.sized(scr.wait_title, UI.HEADING_STEP) # it names a player or a game: always long
	scr.wait_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scr.wait_title.accessibility_live = AccessibilityServer.LIVE_POLITE
	inner.add_child(scr.wait_title)
	scr.wait_dots = UI.label(".", "TitleLabel", false)
	scr.wait_dots.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inner.add_child(scr.wait_dots)
	scr.wait_note = scr._label("", "DimLabel")
	scr.wait_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scr.wait_note.accessibility_live = AccessibilityServer.LIVE_POLITE
	inner.add_child(scr.wait_note)
	scr.fail = FailSteps.new() # after a failure the note gives way to numbered steps
	scr.fail.name = "fail_steps"
	scr.fail.note = scr.wait_note
	scr.fail.title = scr.wait_title
	scr.fail.page = scr
	scr.fail.body = scr.safe_frame
	scr.fail.hide()
	inner.add_child(scr.fail)
	scr.wait_buttons = GridContainer.new() # two columns where the view is short (local_game.gd _fit_width)
	scr.wait_buttons.name = "wait_buttons"
	scr.wait_buttons.add_theme_constant_override("h_separation", 12)
	scr.wait_buttons.add_theme_constant_override("v_separation", 12)
	inner.add_child(scr.wait_buttons)
	scr.join_game = UI.button(Lang.t("Join game"), scr._press_join, "primary")
	scr.join_game.custom_minimum_size.y = 88
	UITheme.sized(scr.join_game, 28)
	scr.join_game.hide()
	_add_button(scr.join_game)
	scr.look_again = UI.button(Lang.t("Look again"), scr._look_again, "primary")
	scr.look_again.hide()
	_add_button(scr.look_again)
	scr.homes_hint = scr._two_homes_button("homes_wait")
	scr.homes_hint.hide()
	_add_button(scr.homes_hint)
	scr.wait_help = UI.button(Lang.t("Help"), func():
		if scr.still_looking: # the player left the card for Help: no join behind its back
			scr._stop_finding()
		scr.open_help.call(Callable()))
	scr.wait_help.name = "wait_help"
	scr.wait_help.hide()
	_add_button(scr.wait_help)
	scr.scan_button = UI.button(Lang.t("Scan the code"), scr._scan, "primary")
	scr.scan_button.name = "continue_scan"
	scr.scan_button.hide()
	_add_button(scr.scan_button)
	scr.code_button = UI.button(Lang.t("Type a code instead"), scr._cont._type_code)
	scr.code_button.name = "continue_code"
	scr.code_button.hide()
	_add_button(scr.code_button)
	var cancel = UI.button(Lang.t("Cancel"), scr._cont._wait_cancel)
	cancel.name = "wait_cancel"
	_add_button(cancel)
	_add_button(scr.cover.button())
	scr.wait_host = scr._label("", "DimLabel")
	scr.wait_host.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scr.wait_host.accessibility_live = AccessibilityServer.LIVE_POLITE
	inner.add_child(scr.wait_host)
	scr.fail.tail = scr.wait_host


func _add_button(b: Control) -> void:
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if b is Button:
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scr.wait_buttons.add_child(b)
	b.visibility_changed.connect(scr.fit_wait_buttons)


# Rejoins the last game through the one way every route takes: the host is looked up by the game's pair id (its beacon answers with the room's
# current key; the key of the last session is never sent), and when nothing answers the card offers the scan or the code.
func _rejoin() -> void:
	if scr._blocked():
		return
	scr.continue_plan = JoinGame.rejoin_plan(scr.pairing)
	scr.continue_guest = true
	scr._rejoining = true
	CrashLog.note("local game", "rejoin: look for the last game")
	scr._cont._begin_continue()


# The join_only page: the code field at the very top, Scan the QR right under it, then what the code can and cannot find. The Host card and the
# server field stay out of sight (they are built, hidden, because the rest of this screen shares them).
func _build_join_only() -> void:
	scr.cards.hide()
	scr.intro.hide()
	scr.code_box = VBoxContainer.new()
	scr.code_box.add_theme_constant_override("separation", 12)
	scr.main_box.add_child(scr.code_box)
	scr.main_box.move_child(scr.code_box, 0)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	scr.room_edit = UI.edit(Lang.t("Code"))
	UI.speak(scr.room_edit, Lang.t("The game's code"))
	# no max_length: it would cut a pasted link short, maybe into another valid address; invite_link.gd refuses one too long whole
	scr.room_edit.text_changed.connect(func(_t): scr._room_edited())
	scr.room_edit.text_submitted.connect(func(_t): scr._join_typed())
	scr.room_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scr.room_edit.custom_minimum_size.x = 0.0
	row.add_child(scr.room_edit)
	var join = UI.button(Lang.t("Join"), scr._join_typed, "primary")
	join.custom_minimum_size.x = scr.JOIN_MIN
	row.add_child(join)
	scr.code_row = row
	scr.code_box.add_child(UI.centred(row, scr.TEXT_MAX))
	scr.cover.secret(scr.room_edit)
	scr.code_box.add_child(UI.centred(scr.cover.button(), scr.TEXT_MAX))
	if scr.hotspot:
		scr.code_box.add_child(UI.centred(UI.button(Lang.t("Scan the QR"), scr._scan), scr.TEXT_MAX))
	scr.code_box.add_child(UI.centred(UI.label(Lang.t("On the same home Wi-Fi, the code is enough. If the other phone made a hotspot, scan its QR: the code alone cannot find it."), "DimLabel"), scr.TEXT_MAX))
	_build_far()
	scr.join_status = scr._label("", "DimLabel")
	scr.code_box.add_child(UI.centred(scr.join_status, scr.TEXT_MAX))
	scr.kb_spacer = Control.new()
	scr.page_box.add_child(scr.kb_spacer)
	scr.follow_focus = true
	scr.set_process(true)
	if not scr.continue_guest:
		scr._offer_copied.call_deferred() # before the focus: with the code already in, no keyboard opens
		scr._focus_code.call_deferred() # once the screen is in the tree


# The host is in another home, on the same virtual network: its address, typed once. A code alone cannot cross such a network,
# so this asks that one device. The last game's address is filled in when it was a virtual one.
func _build_far() -> void:
	var box := VBoxContainer.new()
	box.name = "far_box"
	box.add_theme_constant_override("separation", 12)
	box.add_child(UI.centred(UI.label(Lang.t("Both devices must be on the same virtual network. Paste here the invitation the host sent you, or type the address on the host's screen here and the code above. Then press Join."), "DimLabel"), scr.TEXT_MAX))
	scr.far_edit = UI.edit(Lang.t("Host's address"))
	scr.far_edit.name = "far_edit"
	UI.speak(scr.far_edit, Lang.t("Host's address"))
	scr.far_edit.text_submitted.connect(func(_t): scr._join_typed())
	scr.far_edit.text_changed.connect(func(t: String): scr._take_pasted(t)) # the whole link, pasted where the address goes
	box.add_child(UI.centred(scr.far_edit, scr.TEXT_MAX))
	scr.cover.secret(scr.far_edit)
	var last := Portal.parse_server(scr.server_edit.text)
	box.visible = not last.has("error") and (Portal.is_virtual_ipv4(str(last.host)) or Portal.is_unique_local_ipv6(str(last.host)))
	if box.visible:
		scr.far_edit.text = scr.server_edit.text
	var fold := UI.button(Lang.t("Playing from another home?"), func(): box.visible = not box.visible)
	fold.name = "far_fold"
	scr.code_box.add_child(UI.centred(fold, scr.TEXT_MAX))
	scr.code_box.add_child(box)
	scr.code_box.add_child(UI.centred(scr._two_homes_button("homes_join_page"), scr.TEXT_MAX))
