# SPDX-License-Identifier: GPL-3.0-or-later

# A modified game, played alone on the plain core. No script is loaded and no Lua is run: nothing of ours reads or writes the game's
# memory. It keeps what belongs to the app: touch keys, controllers and keyboard, the picture and sound choices, the speed button,
# saving a picture, and a menu that says why playing together is off.

extends Control

signal closed

const AudioPrefs := preload("res://audio_prefs.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const CrashLog := preload("res://crash_log.gd")
const GameLayout := preload("res://game_layout.gd")
const GamePicture := preload("res://game_picture.gd")
const Lang := preload("res://lang.gd")
const Portal := preload("res://portal.gd")
const SafeFrame := preload("res://safe_frame.gd")
const SoundPrefs := preload("res://sound_prefs.gd")
const TouchPad := preload("res://touch_pad.gd")
const UI := preload("res://ui.gd")
const VideoPrefs := preload("res://video_prefs.gd")

const COVER_FRAME := 600 # past the start-up screens: the picture seen on leaving becomes the row's picture

var shell
var title := ""
var why := ""
var cover_file := ""
var core
var frames := 0
var screen: TextureRect
var pad: TouchPad
var menu: PanelContainer
var menu_button: Button
var speed_button: Button
var resume_button: Button
var speed_badge: Label
var _holding := false # the hold-to-fast-forward key or button is down
var said: Label
var _said_n := 0 # the notice showing now: only its own timer takes it away
var _playback: AudioStreamGeneratorPlayback
var _player: AudioStreamPlayer
var _rate := 0
var _capacity := 0
var _queued := -1
var _alive_ms := 0
var _clock := 0.0
var _paused := false
var _background := false


## Loads the image on a core of its own. False when the core refuses it.
func start(image: PackedByteArray, save: String) -> bool:
	core = ClassDB.instantiate("MgbaCore")
	if not core.load_rom_bytes(image, save):
		core = null
		return false
	return true


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT) # already in the tree: the anchors alone would keep the size of now, 0 x 0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	screen = TextureRect.new()
	screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	screen.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	screen.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if VideoPrefs.value("filter") == "smooth" else CanvasItem.TEXTURE_FILTER_NEAREST
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(screen)
	if shell.touch:
		pad = TouchPad.new()
		pad.prefs = shell.touch_prefs
		pad.follow_picture = true
		pad.menu_requested.connect(back)
		pad.speed_pressed.connect(_cycle_speed)
		add_child(pad)
	else:
		menu_button = UI.button(Lang.t("Menu"), back, "ghost")
		menu_button.focus_mode = Control.FOCUS_NONE # Enter is the game's Start
		add_child(menu_button)
		menu_button.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
		menu_button.grow_horizontal = Control.GROW_DIRECTION_BOTH
	speed_badge = Label.new()
	speed_badge.theme_type_variation = "BadgeLabel"
	speed_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(speed_badge)
	said = UI.label("", "DimLabel")
	said.mouse_filter = Control.MOUSE_FILTER_IGNORE
	said.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	said.hide()
	UI.live(said)
	add_child(said)
	said.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	said.grow_vertical = Control.GROW_DIRECTION_BEGIN

	menu = PanelContainer.new()
	menu.name = "ModifiedMenu"
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	col.add_child(UI.label(title, "HeadingLabel"))
	var reason := UI.label(why, "DimLabel")
	reason.name = "Why"
	col.add_child(reason)
	resume_button = UI.button(Lang.t("Back to the game"), back, "primary")
	col.add_child(resume_button)
	speed_button = UI.button("", _cycle_speed)
	col.add_child(speed_button)
	col.add_child(UI.button(Lang.t("Save a picture"), save_picture))
	col.add_child(UI.button(Lang.t("Quit to menu"), close))
	col.custom_minimum_size.x = 280.0
	menu.add_child(col)
	menu.hide()
	add_child(menu)
	menu.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	menu.grow_horizontal = Control.GROW_DIRECTION_BOTH
	menu.grow_vertical = Control.GROW_DIRECTION_BOTH

	_rate = core.get_audio_rate()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = _rate
	gen.buffer_length = Portal.AUDIO_BUFFER_S
	_player = AudioStreamPlayer.new()
	_player.stream = gen
	_player.bus = shell._player_bus(false)
	add_child(_player)
	_playback = SoundPrefs.play_generated(_player)
	_capacity = _playback.get_frames_available()
	_alive_ms = Time.get_ticks_msec()
	resized.connect(_place)
	_show_speed()
	_place()
	DisplayServer.screen_set_keep_on(VideoPrefs.set_wanted(true))
	VideoPrefs.sync_power(true, false)


func _place() -> void:
	var view := get_viewport_rect().size
	var pic := GameLayout.placed(view, SafeFrame.rect(view), shell.touch, false, GameLayout.px_per_unit(get_viewport()))
	screen.position = pic.position
	screen.size = pic.size
	if pad != null:
		pad.picture = pic
	speed_badge.position = Vector2(pic.end.x - 56.0, pic.position.y + 6.0)


func covered() -> bool:
	return menu.visible or ChoiceDialog.current(shell) != null


## Esc, the pad's menu button, Android back, the touch handle: the menu opens and closes. A game is never left by these.
func back() -> void:
	menu.visible = not menu.visible
	said.hide()
	if menu.visible:
		resume_button.grab_focus.call_deferred()
	else:
		var f := get_viewport().gui_get_focus_owner()
		if f != null and is_ancestor_of(f):
			f.release_focus()


func _speed() -> int:
	return clampi(int(shell.extras_prefs.value("fast_forward")), 1, 4)


func _cycle_speed() -> void:
	shell.flow_ctl._cycle_speed() # the app's own preference, the same the button of any game writes
	_show_speed()


func _show_speed() -> void:
	var n := _speed()
	var now := 4 if _holding else n # what runs; the button keeps the speed that stays
	speed_badge.visible = now > 1
	speed_badge.text = "x%d" % now
	speed_button.text = Lang.t("Speed: x%d") % n
	if pad != null:
		pad.show_speed(n)


func save_picture() -> Dictionary:
	var img: Image = null if core == null else core.get_image()
	var got := GamePicture.take(img, title, OS.has_feature("mobile"), shell.picture_dir if shell.picture_dir != "" else GamePicture.desktop_dir())
	match str(got.get("saved", got.get("error", ""))):
		"folder":
			var dir := str(got.path).get_base_dir()
			said.text = Lang.t("Picture saved in %s.") % (dir.get_base_dir().get_file() + "/" + dir.get_file())
		"downloads":
			said.text = Lang.t("Picture saved in Downloads.")
		"no_picture":
			said.text = Lang.t("No picture to save yet.")
		"cannot_write":
			said.text = Lang.t("The picture was not saved: the folder cannot be written.")
		_:
			said.text = Lang.t("The picture was not saved: this device could not share it.")
	said.show()
	_said_n += 1
	get_tree().create_timer(4.0).timeout.connect(_unsay.bind(_said_n))
	return got


## The notice number `n` has had its time: it goes, unless a later one took its place.
func _unsay(n: int) -> void:
	if n == _said_n:
		said.hide()


func _input(event: InputEvent) -> void:
	if core == null:
		return
	if ChoiceDialog.current(shell) != null:
		return
	if menu.visible and event is InputEventJoypadButton and event.pressed and event.is_action("ui_cancel"):
		back()
		get_viewport().set_input_as_handled()
	elif not menu.visible and shell.gamepad.is_speed_key(event):
		_cycle_speed()
		get_viewport().set_input_as_handled()
	elif not menu.visible and shell.gamepad.is_hold_key(event):
		get_viewport().set_input_as_handled() # held, not pressed: _process reads it, and no focused button takes it
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F12 and shell.gamepad.is_free_key(KEY_F12):
		save_picture()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if core == null or _paused:
		return
	shell._as_seat()
	var held := covered()
	var mask := 0
	if pad != null:
		pad.visible = not shell.gamepad.hides_touch()
		pad.covered = held or not pad.visible
		mask = pad.mask
	mask |= shell.gamepad.keyboard_mask() | shell.gamepad.mask
	core.set_keys(0 if held else mask)
	var now := Time.get_ticks_msec()
	var queued := _capacity - _playback.get_frames_available()
	if _queued >= 0 and queued < _queued:
		_alive_ms = now
	var holding: bool = not held and shell.gamepad.hold_speed() # the same key or pad button as in any game (main.gd)
	if holding != _holding:
		_holding = holding
		_show_speed()
	var fast := 1 if held else 4 if holding else _speed()
	_player.volume_db = -80.0 if AudioPrefs.gated(_background and shell.gamepad.listen_all, fast > 1) else 0.0
	# the same clock as any game (main.gd): the audio queue while the device consumes, else the wall clock
	var p := Portal.paced(_clock, delta, queued, _rate, now - _alive_ms < Portal.AUDIO_STALL_MS) if fast == 1 else Portal.clock_due(_clock, delta * fast, Portal.MAX_CATCHUP * fast)
	_clock = p.clock
	var due: int = p.frames
	var tick := Time.get_ticks_usec()
	var ran := false
	while due > 0:
		due -= 1
		core.run_frame()
		frames += 1
		ran = true
		if (Time.get_ticks_usec() - tick) / 1000.0 > Portal.TICK_BUDGET_MS:
			break
	if ran:
		var img: Image = core.get_image()
		var tex := screen.texture as ImageTexture
		if tex == null:
			screen.texture = ImageTexture.create_from_image(img)
		else:
			tex.update(img)
		var audio: PackedVector2Array = core.take_audio()
		var room := _playback.get_frames_available()
		if fast == 1: # a fast-forward is silent
			_playback.push_buffer(audio if audio.size() <= room else audio.slice(0, room))
		core.take_logs()
	_queued = _capacity - _playback.get_frames_available()


func _notification(what: int) -> void:
	if core == null:
		return
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		core.flush() # Android may end a paused app without a word
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_background = what == NOTIFICATION_APPLICATION_FOCUS_OUT
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_RESUMED:
		_paused = what == NOTIFICATION_APPLICATION_PAUSED
		if _player != null:
			_player.stream_paused = _paused
		_queued = -1
		_alive_ms = Time.get_ticks_msec()
		_clock = 0.0


func _unload() -> void:
	if core == null:
		return
	if frames >= COVER_FRAME and cover_file != "":
		var img: Image = core.get_image()
		if img != null:
			DirAccess.make_dir_recursive_absolute(cover_file.get_base_dir())
			Portal.write_atomic(cover_file, img.save_png_to_buffer())
	core.unload() # flushes the battery save
	core = null
	DisplayServer.screen_set_keep_on(VideoPrefs.set_wanted(false))
	VideoPrefs.sync_power(false, false)


func close() -> void:
	CrashLog.note("game", "quit to menu")
	_unload()
	closed.emit()


func _exit_tree() -> void:
	_unload()
