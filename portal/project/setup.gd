# SPDX-License-Identifier: GPL-3.0-or-later

## The setup assistant: the one place a new player is set up.
## It replaced the tutorial slideshow and the "Before your first game" dialog; tutorial.gd is only the source of its control lines now
## (and of the Help page, help_page.gd). ONE flag, the [portal] `setup` key: "done" or "skipped"; absent = not yet.
## 
##   - Shown once, at the first launch, over the lobby (main.gd _show_setup). Never inside Play, Create a room, Join or a Local game,
##     and never to a guest who is joining: due is false for a guest and for a game that is open. A headless run shows nothing unless
##     it asks (force_headless / COOP_SETUP).
##   - Three steps: Welcome (language, theme), Your ROM (the ROM) and Your controls (UI size, what this device has). "Skip setup" is on every step, always visible and focusable: it ends the assistant at
##     once and keeps what was chosen so far; whatever was not chosen stays at its default. Esc, a controller's B and the Android back
##     button go back a step (on the first step they skip).
##   - A skipped setup leaves a deferred banner on the lobby, once (banner_due / mark_banner): "Finish setup" or "Not now".
##   - Settings > About > "Run setup again" opens it again (a new run never clears a flag by itself).
##   - An existing player (tutorial_seen or first_run_seen set before this build) reads as "done": migrate() writes it once.
## 
## The explanation of a choice is in its "i" button (UI.info_button), never inline text.
extends Control

signal finished(outcome: String) # SKIPPED or DONE; main.gd stores the flag
signal browse_requested # "Add a ROM": main.gd opens its file picker and tells back with set_rom
signal ui_size_changed # the UI size was picked: main.gd re-fits the window at once

const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const UIScale := preload("res://ui_scale.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const Settings := preload("res://settings.gd")
const Tutorial := preload("res://tutorial.gd")

const KEY := "setup"
const DONE := "done"
const SKIPPED := "skipped"
const WIDTH := 640 # the card; the text wraps inside
const BANNER_KEY := "setup_banner" # "seen" once the deferred banner was shown
const STEPS := 3
const STEP_WELCOME := 0
const STEP_ROM := 1
const STEP_CONTROLS := 2

static var force_headless := false # the checks that show the assistant on purpose set this (a headless run shows none otherwise)

var kinds: Array = ["keyboard"]
var keys: Dictionary = {}
var index := 0
var cfg: ConfigFile # the portal's cfg: language, theme and UI size are stored as they are picked
var config_path := ""
var rom_name := "" # the game already in the library ("" = none yet)
var advance_s := 1.0 # after a first ROM is added, its name stays this long before the next step
var _shown := 0 # counts the steps drawn: a pending move on is for one of them only
var language_touched := false # main.gd redraws the lobby in the new language when it ends
var rom_label: Label
var title_label: Label
var step_label: Label
var body: VBoxContainer
var back_button: Button
var next_button: Button
var skip_button: Button
var frame_v: VBoxContainer
var page_box: VBoxContainer
var _below: Control # takes the height a short step leaves, so Back and Next stay under its card


# ---- the flag ----------------------------------------------------------------------------------------------------------------

static func state(cfg: ConfigFile) -> String:
	var v := str(cfg.get_value("portal", KEY, ""))
	return v if v == DONE or v == SKIPPED else ""


static func mark(cfg: ConfigFile, outcome: String) -> void:
	cfg.set_value("portal", KEY, outcome)


## A way to see the assistant again from code (the checks); Settings reopens it without clearing anything
static func reset(cfg: ConfigFile) -> void:
	if cfg.has_section_key("portal", KEY):
		cfg.erase_section_key("portal", KEY)


## An existing player is not set up again: a cfg that saw the old tutorial or the old first-run dialog reads as "done". True when it wrote.
static func migrate(cfg: ConfigFile) -> bool:
	if state(cfg) != "":
		return false
	if is_same(cfg.get_value("portal", "tutorial_seen", false), true) or is_same(cfg.get_value("portal", "first_run_seen", false), true):
		mark(cfg, DONE)
		return true
	return false


## The deferred banner: after a skip, the lobby offers the setup once more. banner_due is true until the banner has been shown.
static func banner_due(c: ConfigFile) -> bool:
	return state(c) == SKIPPED and str(c.get_value("portal", BANNER_KEY, "")) != "seen"


static func mark_banner(c: ConfigFile) -> void:
	c.set_value("portal", BANNER_KEY, "seen")


## Whether to open it now: not set up yet, the player is not a guest joining a room and no game is open. A headless run only on request.
static func due(cfg: ConfigFile, guest := false, in_game := false) -> bool:
	if guest or in_game or state(cfg) != "":
		return false
	if DisplayServer.get_name() == "headless" and not force_headless and OS.get_environment("COOP_SETUP") == "":
		return false
	return true


# ---- the screen --------------------------------------------------------------------------------------------------------------

func setup(device_kinds: Array, key_map: Dictionary, start := 0, p_cfg: ConfigFile = null, p_path := "", p_rom := "") -> void:
	cfg = p_cfg if p_cfg != null else ConfigFile.new()
	config_path = p_path
	rom_name = p_rom
	kinds = device_kinds
	keys = key_map
	index = clampi(start, 0, STEPS - 1)
	name = "setup_assistant"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var pg := UI.page(WIDTH + 40, 8)
	var scroll: Node = pg[0].get_child(0)
	pg[0].remove_child(scroll)
	frame_v = VBoxContainer.new()
	frame_v.add_theme_constant_override("separation", 12)
	var top := HBoxContainer.new() # "Step N of 4" at the left, "Skip setup" at the right: on every step
	top.name = "setup_top"
	step_label = UI.label("", "DimLabel")
	step_label.custom_minimum_size.x = 0.0
	step_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	step_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top.add_child(step_label)
	skip_button = UI.button(Lang.t("Skip setup"), _skip)
	skip_button.name = "setup_skip"
	skip_button.flat = true
	skip_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	UI.on_class(skip_button, func(cls: Dictionary): # on a phone a long translation wraps to two lines instead of widening the page; a wide window has room for one
		var narrow: bool = cls.width == UIScale.COMPACT
		skip_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if narrow else TextServer.AUTOWRAP_OFF
		skip_button.custom_minimum_size.x = 168.0 if narrow else 0.0)
	top.add_child(skip_button)
	frame_v.add_child(UI.centred(top, WIDTH + 40)) # on a wide window the steps and their buttons stay together
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame_v.add_child(scroll)
	var nav := HBoxContainer.new()
	nav.name = "setup_nav"
	nav.add_theme_constant_override("separation", 12)
	back_button = UI.button(Lang.t("Back"), func(): _go(index - 1))
	back_button.name = "setup_back"
	next_button = UI.button(Lang.t("Next"), func(): _go(index + 1), "primary")
	next_button.name = "setup_next"
	next_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav.add_child(back_button)
	nav.add_child(next_button)
	var nav_row := UI.centred(nav, WIDTH + 40)
	frame_v.add_child(nav_row)
	_below = Control.new()
	_below.name = "setup_below"
	_below.hide()
	frame_v.add_child(_below)
	var content := scroll.get_child(0) as Control
	var fit := func(): _fit_nav.call_deferred(top, content, nav_row)
	frame_v.resized.connect(fit)
	content.minimum_size_changed.connect(fit)
	tree_entered.connect(func():
		# the view changed: the spare height is let go first, or it would hold the page taller than a smaller window
		get_viewport().size_changed.connect(_view_changed.bind(fit))
		fit.call())
	pg[0].add_child(frame_v)
	add_child(pg[0])
	page_box = pg[1]
	var card := UI.card("")
	page_box.add_child(card[0])
	var c: VBoxContainer = card[1]
	title_label = UI.label("", "HeadingLabel")
	c.add_child(title_label)
	body = VBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	c.add_child(body)
	tree_entered.connect(func(): _focus_way_on.call_deferred()) # the first opening builds the step before the screen is in the tree
	_show()


func _view_changed(fit: Callable) -> void:
	_below.hide()
	_below.custom_minimum_size.y = 0.0
	fit.call()


# Where the step is shorter than the view (a tablet, a monitor) Back and Next sit under the card. A step that scrolls, and a phone,
# keep them at the bottom of the screen.
func _fit_nav(top: Control, content: Control, nav_row: Control) -> void:
	if not is_inside_tree() or not is_instance_valid(_below):
		return
	var spare := 0.0
	if not UI.is_bar(UI.class_of(self)):
		var gap := float(frame_v.get_theme_constant("separation"))
		spare = frame_v.size.y - top.size.y - content.get_combined_minimum_size().y - nav_row.size.y - 3.0 * gap
	_below.visible = spare >= 1.0
	_below.custom_minimum_size.y = floorf(maxf(0.0, spare))


func _go(i: int) -> void:
	if i >= STEPS:
		finished.emit(DONE)
		return
	index = clampi(i, 0, STEPS - 1)
	_show()


func _skip() -> void:
	finished.emit(SKIPPED)


## Esc, B and the Android back button: a step back; on the first step they skip (nothing is lost)
func back() -> void:
	if index > 0:
		_go(index - 1)
	else:
		_skip()


func _show() -> void:
	_shown += 1
	step_label.text = Lang.t("Step %d of %d") % [index + 1, STEPS]
	skip_button.text = Lang.t("Skip setup")
	back_button.text = Lang.t("Back")
	for ch in body.get_children():
		body.remove_child(ch)
		ch.queue_free()
	rom_label = null
	match index:
		STEP_WELCOME:
			title_label.text = Lang.t("Welcome")
			for line in [Lang.t("Two players, two copies of the game, one adventure.")]:
				body.add_child(UI.label(line))
			body.add_child(_language_row())
			body.add_child(_theme_row())
		STEP_ROM:
			title_label.text = Lang.t("Your ROM")
			body.add_child(UI.label(Lang.t("Use your own dump of a cartridge you own. The app keeps a private copy and never changes it.")))
			rom_label = UI.label("", "DimLabel")
			rom_label.name = "setup_rom_name"
			body.add_child(rom_label)
			var add := UI.button(Lang.t("Add a ROM"), func(): browse_requested.emit())
			add.name = "setup_add_rom"
			body.add_child(add)
			rom_label.text = rom_name if rom_name != "" else Lang.t("No ROM added yet")
		_:
			title_label.text = Lang.t("Your controls")
			body.add_child(_ui_size_row())
			for id in ["menu", "keys"]:
				for s: Dictionary in Tutorial.build_screens(kinds, keys):
					if s.id == id:
						body.add_child(UI.label(s.title, "DimLabel"))
						for line in s.lines:
							body.add_child(UI.label(line))
	back_button.visible = index > 0
	next_button.text = Lang.t("Done") if index == STEPS - 1 else Lang.t("Next")
	_point_the_way()


## One primary button, and the focus on it (Enter / A press it; Tab reaches Skip setup): Next, except on the ROM step while there is no ROM,
## where the way on is adding one
func _point_the_way() -> void:
	var add := body.find_child("setup_add_rom", true, false) as Button
	var lacking := add != null and rom_name == ""
	next_button.theme_type_variation = "" if lacking else "PrimaryButton"
	if add != null:
		add.theme_type_variation = "PrimaryButton" if lacking else ""
	_focus_way_on.call_deferred()


func _focus_way_on() -> void:
	if not is_inside_tree():
		return
	var add := body.find_child("setup_add_rom", true, false) as Button
	var b: Button = add if add != null and rom_name == "" else next_button
	b.grab_focus()


## The game of the ROM step: its name once there is one in the library (main.gd tells after the picker), else what is missing
func set_rom(p_name: String) -> void:
	var first := rom_name == "" and p_name != ""
	rom_name = p_name
	if first and index == STEP_ROM and is_inside_tree():
		# a method, not a lambda: Godot drops its connection when the assistant is freed before the timer fires
		get_tree().create_timer(advance_s).timeout.connect(_move_on.bind(_shown))
	if is_instance_valid(rom_label):
		rom_label.text = p_name if p_name != "" else Lang.t("No ROM added yet")
		if body.find_child("setup_add_rom", true, false) != null:
			_point_the_way()


# The first ROM was added on the step still showing: on to the next one. Back returns and nothing jumps again (there is a ROM by then).
func _move_on(shown: int) -> void:
	if shown == _shown and is_visible_in_tree():
		_go(index + 1)


# The portal language, live: the assistant redraws in it and main.gd redraws the lobby when it ends
func _language_row() -> Control:
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "setup_language"
	pick.custom_minimum_size = Vector2(260, 56)
	pick.clip_text = true
	pick.fit_to_longest_item = false
	pick.add_item(Lang.t("Automatic"), 0)
	for i in Lang.CODES.size():
		var c: String = Lang.CODES[i]
		pick.add_item(Lang.NAMES[c] + (" · " + Lang.t("Machine translation") if Lang.is_machine(c) else ""), i + 1)
	var stored := Lang.stored(cfg)
	pick.select(0 if stored == Lang.AUTO else Lang.CODES.find(stored) + 1)
	if stored != Lang.AUTO:
		pick.text = Lang.NAMES[stored]
	pick.item_selected.connect(func(i: int): set_language(Lang.AUTO if i == 0 else Lang.CODES[i - 1]))
	return _labelled(Lang.t("Language"), pick)


func set_language(pref: String) -> void:
	Lang.save_to(cfg, pref)
	Lang.set_code(Lang.resolve(pref))
	language_touched = true
	if config_path != "":
		preload("res://portal.gd").save_cfg(cfg, config_path)
	_show()


func _theme_row() -> Control:
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "setup_theme"
	pick.custom_minimum_size = Vector2(260, 56)
	for i in UiPrefs.THEMES.size():
		pick.add_item(UiPrefs.theme_label(UiPrefs.THEMES[i]), i)
	pick.select(UiPrefs.THEMES.find(UiPrefs.theme()))
	pick.item_selected.connect(func(i: int): choose_theme(UiPrefs.THEMES[i]))
	return _labelled(Lang.t("Theme"), pick)


func choose_theme(id: String) -> void:
	UiPrefs.load_from(cfg, config_path)
	UiPrefs.choose_theme(id)


func _ui_size_row() -> Control:
	var pick := OptionButton.new()
	UI.scroll_popup(pick)
	pick.name = "setup_ui_size"
	pick.custom_minimum_size = Vector2(260, 56)
	for i in Settings.UI_SIZES.size():
		pick.add_item(Settings.ui_size_label(Settings.UI_SIZES[i][0]), i)
	pick.select(Settings.UI_SIZES.find_custom(func(e): return e[0] == Settings.ui_size(cfg)))
	pick.item_selected.connect(func(i: int): set_ui_size(Settings.UI_SIZES[i][0]))
	return _labelled(Lang.t("UI size"), pick)


func set_ui_size(id: String) -> void:
	Settings.set_ui_size(cfg, id)
	if config_path != "":
		preload("res://portal.gd").save_cfg(cfg, config_path)
	ui_size_changed.emit()


func _labelled(caption: String, pick: Control) -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	col.add_child(UI.label(caption, "DimLabel"))
	col.add_child(pick)
	if pick is OptionButton:
		UI.speak_option(pick, caption)
	return col


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or not is_visible_in_tree():
		return
	if event.keycode == KEY_RIGHT and index < STEPS - 1:
		_go(index + 1)
	elif event.keycode == KEY_LEFT and index > 0:
		_go(index - 1)
	elif event.keycode == KEY_ESCAPE:
		back()
	else:
		return
	get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton and event.pressed and event.is_action("ui_cancel") and is_visible_in_tree():
		back()
		get_viewport().set_input_as_handled()
