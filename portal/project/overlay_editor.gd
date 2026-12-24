# SPDX-License-Identifier: GPL-3.0-or-later

## Place the overlays by hand: the three boxes (invitation, notice, partner indicator) shown over a dark
## screen with the game picture outlined. Drag one where you want it; it is kept as fractions of the room it has inside the picture, so the
## same spot works at any size, and its position option becomes "Where I placed it". Every drop is saved at once.
extends Control

signal closed

const UI := preload("res://ui.gd")
const OverlayPrefs := preload("res://overlay_prefs.gd")
const OverlayStyle := preload("res://overlay_style.gd")
const Lang := preload("res://lang.gd")
const UITheme := preload("res://ui_theme.gd")
const SafeFrame := preload("res://safe_frame.gd")
const GameLayout := preload("res://game_layout.gd")
const TouchPad := preload("res://touch_pad.gd")
const LayoutEditor := preload("res://touch_layout_editor.gd")

const TEXTS := {"invite": "Player 1 has reached a story moment. Walk over there?", "notice": "Together story mode is on.", "hint": "Player 1 · Route 103"}

var prefs: OverlayPrefs
var cfg: ConfigFile
var config_path: String
var touch := false # the game shows touch keys: the picture and the room for the boxes are laid out as in the game
var boxes := {} # kind -> PanelContainer
var _drag := ""
var _grab := Vector2()
var _picture: ColorRect
var _panel: PanelContainer
var _settled := 0 # a wrapped text's height is known one layout pass after its width: each layout runs a second time


func setup(p: OverlayPrefs, c: ConfigFile, path: String) -> void:
	prefs = p
	cfg = c
	config_path = path


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = UITheme.picture("stage", 0.94)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_picture = ColorRect.new() # where the game picture will be
	_picture.color = UITheme.picture("stage_picture")
	_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_picture)
	var card := UI.card("")
	_panel = card[0]
	var box: VBoxContainer = card[1]
	_panel.set_anchors_preset(Control.PRESET_TOP_LEFT) # placed by _place_bar: a bar that never covers the keys
	var head := HBoxContainer.new() # the title, and the help behind an (i): no explanation sits in the bar
	var title := UI.label(Lang.t("Place the overlays"), "DialogTitle") # a bar, not a page: the title-m size keeps it one line
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	head.add_child(UI.info_button(Lang.t("Place the overlays"), Lang.t("Drag each box where you want it.")))
	box.add_child(head)
	var row := HFlowContainer.new()
	row.name = "bar_buttons"
	row.add_child(UI.button(Lang.t("Reset places"), _ask_reset, "ghost"))
	var done := UI.button(Lang.t("Done"), func(): closed.emit(), "primary")
	done.name = "done"
	row.add_child(done)
	box.add_child(row)
	add_child(_panel)
	for kind in OverlayPrefs.KINDS:
		var b := PanelContainer.new()
		b.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var l := Label.new()
		l.text = Lang.t(TEXTS[kind])
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(l)
		OverlayStyle.skin_panel(b, prefs)
		OverlayStyle.skin_label(l, prefs)
		boxes[kind] = b
		add_child(b)
	resized.connect(_layout)
	_panel.resized.connect(_place_bar_later)
	_layout.call_deferred()
	LayoutEditor.keep_pad(self)


# The game picture and the room the boxes have, as the game lays them out (game_layout.gd): inside the safe frame
func _rooms() -> Array:
	var safe := SafeFrame.rect(size)
	var pic := GameLayout.placed(size, safe, touch, _strip_used(), GameLayout.px_per_unit(get_viewport())) # with the [video] choices, as the game draws it
	var keys_top := 0.0
	if touch and size.y > size.x:
		keys_top = size.y
		for r: Rect2 in TouchPad.default_rects(safe, pic, 1.0, true).values():
			keys_top = minf(keys_top, r.position.y)
	return [pic, GameLayout.overlay_room(size, safe, pic, keys_top, touch), safe]


# The strip under an upright picture has something in it when the status band or the partner indicator is on (as main.gd's _strip_used)
func _strip_used() -> bool:
	return prefs.value("show_band") == true or prefs.value("show_hint") == true


func _place_bar_later() -> void:
	_place_bar.call_deferred()


# The bar: the strip under the picture upright, the bottom of the safe frame sideways, never over the keys
func _place_bar() -> void:
	if _panel == null or not is_inside_tree():
		return
	var safe := SafeFrame.rect(size)
	_panel.custom_minimum_size.x = minf(safe.size.x - 16.0, 520.0) if size.y > size.x else minf(safe.size.x - 16.0, 440.0)
	_panel.custom_minimum_size.y = 0.0
	_panel.size = Vector2(_panel.custom_minimum_size.x, 0.0) # the bar's height follows its content at this width, never an older wrapped one
	var rooms := _rooms()
	var keys: Array[Rect2] = []
	for kind in boxes: # the sample boxes are what is being edited: the bar keeps clear of them where it can
		keys.append(Rect2(boxes[kind].position, boxes[kind].size))
	if touch:
		for r: Rect2 in TouchPad.default_rects(safe, rooms[0], 1.0, size.y > size.x).values():
			keys.append(r)
	_panel.position = GameLayout.bar_spot(size, safe, _panel.size, keys, rooms[0])
	move_child(_panel, get_child_count() - 1) # over the boxes: it stays usable when one is dragged under it


# Reset asks first: it forgets every place the player chose
func _ask_reset() -> void:
	UI.choice(Lang.t("Reset the places?"), Lang.t("The three boxes go back to where their options put them."), [
		{"text": Lang.t("Cancel"), "cancel": true},
		{"text": Lang.t("Reset places"), "kind": "danger", "on": reset, "name": "confirm_reset"},
	], {"name": "reset_dialog"})


# The picture, then each box where its option puts it
func _layout() -> void:
	_place_bar_later()
	var rooms := _rooms()
	var pic: Rect2 = rooms[0]
	var room: Rect2 = rooms[1]
	var safe: Rect2 = rooms[2]
	_picture.position = pic.position
	_picture.size = pic.size
	var cursors := {}
	for kind in OverlayPrefs.KINDS:
		var b: PanelContainer = boxes[kind]
		var l: Label = b.get_child(0)
		l.autowrap_mode = TextServer.AUTOWRAP_OFF
		l.custom_minimum_size = Vector2.ZERO
		b.reset_size()
		if b.size.x > safe.size.x: # a compact screen: the sample wraps instead of running off the safe frame
			l.autowrap_mode = TextServer.AUTOWRAP_WORD
			l.custom_minimum_size.x = maxf(40.0, safe.size.x - (b.size.x - l.size.x))
			# a wrapped label reports its height a pass late: measure the text at that width now
			var font := l.get_theme_font("font")
			var fs := l.get_theme_font_size("font_size")
			l.custom_minimum_size.y = font.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, l.custom_minimum_size.x, fs).y
			b.reset_size()
		var pl := prefs.place(kind)
		b.position = OverlayStyle.place(pl.slot, b.size, room, safe, cursors, Vector2(pl.x, pl.y))
	if _settled < 2:
		_settled += 1
		_layout.call_deferred()
	else:
		_settled = 0


func _input(event: InputEvent) -> void:
	var vp := get_viewport() # closing frees the editor
	if LayoutEditor.pad_input(self, event):
		vp.set_input_as_handled()
		return
	if load("res://choice_dialog.gd").current(self) != null: # a touch on a question never moves a box underneath
		release()
		return
	if event is InputEventScreenTouch:
		if event.pressed and not _panel.get_global_rect().has_point(event.position):
			grab(event.position)
		elif not event.pressed:
			release()
	elif event is InputEventScreenDrag:
		drag_to(event.position)
	elif not DisplayServer.is_touchscreen_available(): # a desktop: the mouse (a phone's emulated mouse would repeat the touch)
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed and not _panel.get_global_rect().has_point(event.position):
				grab(event.position)
			elif not event.pressed:
				release()
		elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			drag_to(event.position)


func grab(p: Vector2) -> void:
	for kind in OverlayPrefs.KINDS:
		var b: PanelContainer = boxes[kind]
		if b.get_global_rect().has_point(p):
			_drag = kind
			_grab = p - b.position
			return


## The box follows the finger, inside the picture
func drag_to(p: Vector2) -> void:
	if _drag == "":
		return
	var b: PanelContainer = boxes[_drag]
	var pic: Rect2 = _rooms()[1]
	var room := (pic.size - b.size).max(Vector2.ZERO)
	var at := (p - _grab - pic.position).clamp(Vector2.ZERO, room)
	b.position = pic.position + at
	prefs.set_custom(_drag, at.x / room.x if room.x > 0.0 else 0.5, at.y / room.y if room.y > 0.0 else 0.0)


func release() -> void:
	if _drag != "":
		_drag = ""
		_save()


func reset() -> void:
	prefs.custom = {}
	for kind in OverlayPrefs.KINDS:
		prefs.set_value("pos_" + kind, "top")
	_layout()
	_save()


func _save() -> void:
	prefs.save_to(cfg)
	preload("res://portal.gd").save_cfg(cfg, config_path) # atomic: a crash never leaves it half-written
