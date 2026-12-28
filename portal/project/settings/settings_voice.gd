# SPDX-License-Identifier: GPL-3.0-or-later

# The Voice chat page of the settings screen: the options, the microphone permission flow and the live microphone test.
# Created by settings_screen.gd, which keeps the state and delegates here.
extends RefCounted

const BetaScope := preload("res://beta_scope.gd")
const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const VoiceMeter := preload("res://voice_meter.gd")
const VoicePerm := preload("res://voice_perm.gd")
const VoicePrefs := preload("res://voice_prefs.gd")

var scr # the screen this helper works for


func _init(screen) -> void:
	scr = screen


# The Voice section. Hidden in a Local game and while the online rooms are not offered (voice needs a room on a relay).
func _fill_voice(box: VBoxContainer) -> void:
	scr._voice_box = box
	if not scr.voice_offered:
		return
	var sec := VBoxContainer.new()
	sec.name = "VoiceSection"
	sec.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(sec)
	sec.add_child(UI.label(Lang.t("Voice chat"), "HeadingLabel"))
	if BetaScope.voice_lan_experimental(): # voice is offered only on the Wi-Fi rule (online rooms hidden): marked Experimental
		sec.add_child(UI.experimental_tag(Lang.t("Voice chat between two devices on the same Wi-Fi is experimental in this alpha. It has not been checked in a long real game yet, so expect rough edges. The game itself is not affected.")))
	sec.add_child(scr._rows._note(Lang.t("Talk to the other players of your room. Only this device: nothing here is a rule of the game.")))
	scr._controls._pref_rows(sec, VoicePrefs.catalog(), VoicePrefs.value, scr._voice_set, "voice/", scr.PAGE_NETWORK)
	var privacy = scr._rows._note(Lang.t(VoicePrefs.PRIVACY))
	privacy.name = "voice_privacy_note"
	sec.add_child(privacy)
	if scr.voice_denied:
		var denied := UI.label(Lang.t("The microphone was refused, so voice chat stays off. Allow the microphone for this app in the system settings and turn it on again."), "ErrorLabel")
		denied.name = "voice_denied"
		sec.add_child(denied)
	var test_row := HBoxContainer.new()
	test_row.name = "VoiceMeterRow"
	test_row.add_theme_constant_override("separation", 8)
	scr.voice_bar = ProgressBar.new()
	scr.voice_bar.name = "VoiceMeterBar"
	scr.voice_bar.theme_type_variation = "ThinBar"
	scr.voice_bar.min_value = 0.0
	scr.voice_bar.max_value = 1.0
	scr.voice_bar.show_percentage = false
	scr.voice_bar.custom_minimum_size = Vector2(120, 24)
	scr.voice_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scr.voice_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var test = UI.button(Lang.t("Test microphone"), func(): scr._voice_test_toggle())
	test.name = "VoiceTestButton"
	scr.voice_test_button = test
	var meter := UI.option_box(sec)
	meter.add_child(test)
	test_row.add_child(scr.voice_bar)
	meter.add_child(test_row)
	scr.voice_status = UI.label("", "DimLabel")
	scr.voice_status.name = "VoiceTestStatus"
	UI.live(scr.voice_status)
	scr.voice_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scr.voice_status.custom_minimum_size.x = 1.0 # lets the wrapped text shrink to the page instead of widening it
	scr.voice_status.visible = false
	meter.add_child(scr.voice_status)
	_voice_test_state(scr.voice_meter != null and is_instance_valid(scr.voice_meter), scr._voice_refused, scr._voice_silent)


func _voice_set(id: String, v: Variant) -> void:
	if id == "on" and v == true:
		_voice_enable()
		return
	if id == "on":
		scr.voice_denied = false
	VoicePrefs.set_value(id, v)
	scr.voice_changed.emit()


# Before the microphone permission is ever asked, a short card says what the microphone is for, that voice is never recorded or stored,
# that it only travels while voice chat is on, and how to turn it off. Only "Turn on" lets the system's prompt appear; Cancel asks nothing
# and keeps voice off. Shown until the player accepts it once (or the permission is already granted).
func _voice_with_card(then: Callable, declined := Callable()) -> void:
	if VoicePrefs.mic_card_seen() or (VoicePerm.needed() and VoicePerm.granted()):
		then.call()
		return
	UI.choice(Lang.t("Voice chat privacy"), Lang.t(VoicePrefs.MIC_CARD) + "\n\n" + Lang.t(VoicePrefs.PRIVACY), [
		{"text": Lang.t("Turn on"), "kind": "primary", "name": "voice_privacy_ok", "on": func():
			VoicePrefs.mark_mic_card_seen()
			VoicePrefs.mark_privacy_seen()
			then.call()},
		{"text": Lang.t("Cancel"), "cancel": true, "name": "voice_privacy_cancel", "on": func():
			if declined.is_valid():
				declined.call()
			_voice_redraw()},
	], {"name": "voice_privacy", "owner": scr})


# Turning voice on: the card first, then the microphone permission (Android, first time only)
func _voice_enable() -> void:
	_voice_with_card(_voice_ask_permission)


func _voice_ask_permission() -> void:
	VoicePerm.request(scr, func(ok: bool):
		scr.voice_denied = not ok
		if ok:
			VoicePrefs.set_value("on", true)
		_voice_redraw()
		scr.voice_changed.emit())


func _voice_redraw() -> void:
	if scr._voice_box != null and is_instance_valid(scr._voice_box) and scr._voice_box.is_inside_tree():
		scr._later(scr._fill.bind(scr.PAGE_NETWORK, scr._voice_box))


# The microphone test: the permission first (asked here too, the first time), then the bar follows the level until pressed again
func _voice_test_toggle() -> void:
	if stop_test():
		return
	scr._voice_refused = false
	_voice_with_card(_voice_test_request)


## Ends a running microphone test and says if there was one. The screen calls it too, when its page is left: the microphone never stays
## open with no Stop button in sight.
func stop_test() -> bool:
	if scr.voice_meter == null or not is_instance_valid(scr.voice_meter):
		return false
	scr.voice_meter.queue_free()
	scr.voice_meter = null
	if scr.voice_bar != null and is_instance_valid(scr.voice_bar):
		scr.voice_bar.value = 0.0
	_voice_test_state(false)
	return true


func _voice_test_request() -> void:
	VoicePerm.request(scr, func(ok: bool):
		scr.voice_denied = not ok
		if not ok:
			_voice_test_state(false, true)
			_voice_redraw()
			return
		scr.voice_meter = VoiceMeter.new()
		scr.voice_meter.name = "VoiceMeter"
		scr.voice_meter.ext_db = scr.voice_level
		scr.add_child(scr.voice_meter)
		scr.voice_meter.start()
		scr._voice_test_started = Time.get_ticks_msec()
		scr._voice_heard = false
		_voice_test_state(true)
		scr.voice_meter.level_changed.connect(func(db: float):
			if scr.voice_meter == null: # stopped this frame: the freed node can still emit once
				return
			if scr.voice_bar != null and is_instance_valid(scr.voice_bar):
				scr.voice_bar.value = VoiceMeter.fraction(db)
			if db > VoiceMeter.SILENT_DB:
				scr._voice_heard = true
			var silent: bool = not scr._voice_heard and Time.get_ticks_msec() - scr._voice_test_started >= scr.voice_silent_after_ms
			_voice_test_state(true, false, silent)))


# The button's text and the status line of the microphone test: running (listening, or no sound after a few seconds), refused, or idle (empty)
func _voice_test_state(running: bool, refused := false, silent := false) -> void:
	scr._voice_refused = refused
	scr._voice_silent = silent and running
	if scr.voice_test_button != null and is_instance_valid(scr.voice_test_button):
		scr.voice_test_button.text = Lang.t("Stop test") if running else Lang.t("Test microphone")
	if scr.voice_status == null or not is_instance_valid(scr.voice_status):
		return
	var text := ""
	if refused:
		text = Lang.t("Microphone refused: allow it for this app in the system settings.")
	elif running:
		text = Lang.t("No sound yet. Say something, or check the microphone.") if silent else Lang.t("Listening: speak and the bar should move.")
	scr.voice_status.text = text
	scr.voice_status.visible = text != ""
