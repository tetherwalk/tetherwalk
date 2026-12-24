# SPDX-License-Identifier: GPL-3.0-or-later

## The library screen (Settings > Picture and sound > Borders): what the player added, with add, on/off, preview, rename and
## delete. Opened over Settings, which is hidden while it is up.
extends Control

const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const UIScale := preload("res://ui_scale.gd")
const SafeFrame := preload("res://safe_frame.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const GameLayout := preload("res://game_layout.gd")
const VideoPrefs := preload("res://video_prefs.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const LibraryStore := preload("res://library_store.gd")
const LibraryImport := preload("res://library_import.gd")
const BorderView := preload("res://border_view.gd")

const WIDTH := 720

var lib: RefCounted
var game := "" # the SHA-1 of the chosen game, "" with none
var back_button: Button
var message: Label
var _list: VBoxContainer
var _hidden: Array = []


## A mini screen of this device's shape: the border where it would go, a flat rectangle where the game is
class Preview extends Control:
	var texture: Texture2D
	var view := Vector2(16, 9)
	var pic := Rect2()
	var at := {}

	func _draw() -> void:
		var k := minf(size.x / view.x, size.y / view.y)
		var origin := (size - view * k) / 2.0
		draw_rect(Rect2(origin, view * k), UITheme.picture("shade"))
		if at.room:
			draw_texture_rect(texture, Rect2(origin + at.rect.position * k, at.rect.size * k), false)
		draw_rect(Rect2(origin + pic.position * k, pic.size * k), UITheme.picture("stage_picture"))


## Added beside Settings, on its rect: Settings is a container, which would squeeze a child of its own to no height
static func open(settings: Control) -> Control:
	var s: Control = load("res://library_screen.gd").new()
	var host := settings.get_parent()
	host.add_child(s)
	for side: Side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		s.set_anchor_and_offset(side, settings.get_anchor(side), settings.get_offset(side))
	s.top_level = host is Container
	if s.top_level:
		s.position = settings.global_position
		s.size = settings.size
	s._hidden.append(settings)
	settings.hide()
	settings.tree_exiting.connect(s.queue_free) # never left behind by a Settings that is closed from elsewhere
	var n: Node = host
	while n != null and not "screens" in n:
		n = n.get_parent()
	if n != null and n.screens != null:
		n.screens.push(s, s.back, true, true) # Esc, B and Android back: read here (and by main.gd for the last one)
	s.back_button.grab_focus.call_deferred()
	return s


func _init() -> void:
	name = "library_screen"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	lib = LibraryStore.open()
	game = str(UiPrefs.read_in("portal", "rom_sha1", ""))
	var bg := ColorRect.new()
	bg.color = ProjectSettings.get_setting("rendering/environment/defaults/default_clear_color")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var pg := UI.page(WIDTH, 8)
	add_child(pg[0])
	var box: VBoxContainer = pg[1]
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	back_button = UI.button(Lang.t("Back"), back)
	back_button.name = "library_back"
	top.add_child(back_button)
	var title := UI.label(Lang.t("Borders"), "HeadingLabel")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top.add_child(title)
	box.add_child(top)
	box.add_child(UI.label(Lang.t("Pictures drawn around the game on this device. The game, your save and your partner are not touched."), "CaptionLabel"))
	message = UI.label("", "CaptionLabel")
	message.name = "library_message"
	message.accessibility_live = AccessibilityServer.LIVE_POLITE
	box.add_child(message)
	_list = VBoxContainer.new()
	_list.name = "library_list"
	_list.add_theme_constant_override("separation", 12)
	box.add_child(_list)
	if lib.locked:
		message.text = Lang.t("This library was made by a newer version of the app: it can be used but not changed here.")
	elif lib.notice == "rebuilt":
		message.text = Lang.t("The list of the library could not be read, so it was made again from your files. Turn on the ones you use.")
	message.visible = message.text != ""
	_fill()


func _say(text: String) -> void:
	message.text = text
	message.visible = text != ""


# After a change: what could not be kept is said (a newer version's library says why it does not change)
func _after(saved: bool) -> void:
	if not saved:
		_say(refusal("locked" if lib.locked else "change", []))
	_changed()


func _fill() -> void:
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var had := str(f.name) if f != null and _list.is_ancestor_of(f) else ""
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	var items: Array = lib.of_kind("border")
	if items.is_empty():
		var empty := UI.empty_state(Lang.t("No borders yet"), Lang.t("Add a picture (PNG, JPG or WebP) or a .zip with a full-screen overlay, and it is drawn around the game."), Lang.t("Add a border"), _pick)
		_list.add_child(empty)
		return
	var add := UI.button(Lang.t("Add a border"), _pick, "primary")
	add.name = "library_add"
	_list.add_child(add)
	for e: Dictionary in items:
		_list.add_child(_card(e))
	if had != "":
		var again := _list.find_child(had, true, false) as Control
		(again if again != null else back_button).grab_focus.call_deferred()


func _card(e: Dictionary) -> Control:
	var c := UI.card("")
	var box: VBoxContainer = c[1]
	var title := UI.label(e.name, "RowTitleLabel")
	box.add_child(title)
	var extra: Dictionary = e.get("extra", {})
	var bits: Array = [str(e.get("source", "")), "%d x %d" % [int(extra.get("w", 0)), int(extra.get("h", 0))]]
	if e.game != "":
		bits.append(Lang.t("Only one game") if e.game != game else Lang.t("Only this game"))
	box.add_child(UI.label(" · ".join(bits), "CaptionLabel"))
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 8)
	row.add_theme_constant_override("v_separation", 8)
	box.add_child(row)
	var on := UI.switch(Lang.t("On"), e.on, func(v: bool):
		_after(lib.set_on(e.id, v)))
	on.name = "on_" + e.id
	UI.speak(on, "%s: %s" % [Lang.t("On"), e.name])
	row.add_child(on)
	var actions: Array = [["preview_", Lang.t("Preview"), _preview.bind(e), ""], ["rename_", Lang.t("Rename"), _rename.bind(e), ""]]
	if game != "":
		actions.append(["game_", Lang.t("Use in every game") if e.game != "" else Lang.t("Use in this game only"), func():
			_after(lib.set_game(e.id, "" if e.game != "" else game)), ""])
	actions.append(["delete_", Lang.t("Delete"), _ask_delete.bind(e), "danger"])
	for a in actions:
		var b := UI.button(a[1], a[2], a[3])
		b.name = a[0] + e.id
		UI.speak(b, "%s: %s" % [a[1], e.name])
		row.add_child(b)
	return c[0]


## After any change: the list again, and the game behind (if one runs) takes it at once
func _changed() -> void:
	_fill.call_deferred()
	if VideoPrefs.on_change.is_valid():
		VideoPrefs.on_change.call()


func _pick() -> void:
	UI.native_open(self, "*.png, *.jpg, *.jpeg, *.webp, *.zip ; " + Lang.t("Borders"), add_file)


func add_file(path: String) -> void:
	var got: Dictionary = LibraryImport.import_border(lib, path)
	if got.has("error"):
		_say(refusal(got.error, got.args))
		return
	_say(Lang.t("Added and turned on.") if lib.set_on(got.entry.id, true) else refusal("change", []))
	_changed()


static func refusal(code: String, args: Array) -> String:
	match code:
		"change": return Lang.t("The change could not be saved on this device.")
		"read": return Lang.t("The file could not be read.")
		"big": return Lang.t("The file is too large (the most is %d MB).") % args
		"pixels": return Lang.t("The picture is %d x %d pixels. The most is %d on each side.") % args
		"kind": return Lang.t("This is not a PNG, JPG or WebP picture, or a .zip with an overlay.")
		"broken": return Lang.t("The picture is damaged.")
		"zip_bad": return Lang.t("The .zip is damaged or locked with a password.")
		"zip_many": return Lang.t("The .zip holds too many files. Put one overlay in it, with its picture.")
		"zip_expanded": return Lang.t("The .zip unpacks to more than %d MB.") % args
		"zip_path": return Lang.t("The .zip holds a file path that leaves its folder.")
		"zip_no_cfg": return Lang.t("The .zip holds no overlay file (.cfg).")
		"zip_no_overlay": return Lang.t("The .zip holds no full-screen overlay.")
		"zip_no_picture": return Lang.t("The overlay's picture is missing from the .zip or is too large.")
		"same": return Lang.t("It is already in the library as \"%s\".") % args
		"locked": return Lang.t("This library was made by a newer version of the app: it can be used but not changed here.")
	return Lang.t("The file could not be saved on this device.")


func _preview(e: Dictionary) -> void:
	var got := BorderView.read(e)
	if got.is_empty():
		_say(Lang.t("The border \"%s\" cannot be shown: its file is missing or damaged.") % e.name)
		return
	var p := Preview.new()
	p.name = "library_preview"
	p.clip_contents = true
	p.custom_minimum_size = Vector2(280, 220)
	p.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	p.texture = got.texture
	p.view = get_viewport_rect().size
	p.pic = GameLayout.placed(p.view, SafeFrame.rect(p.view), UIScale.is_handheld(), true, GameLayout.px_per_unit(get_viewport()))
	p.at = BorderView.place(p.view, p.pic, got.texture.get_size(), got.hole)
	var text := "" if p.at.room else Lang.t("On this screen there is no room for a border: turn the device sideways or make the window wider.")
	UI.choice(e.name, text, [{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok"}], {"name": "library_preview_dialog", "content": p, "owner": self})


func _rename(e: Dictionary) -> void:
	var edit := UI.edit(Lang.t("Name"), e.name)
	edit.max_length = LibraryStore.NAME_MAX
	UI.speak(edit, Lang.t("Name"))
	UI.choice(Lang.t("Rename"), "", [
		{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"},
		{"text": Lang.t("Save"), "kind": "primary", "name": "save", "on": func():
			_after(edit.text.strip_edges() == "" or lib.rename(e.id, edit.text))},
	], {"name": "library_rename", "content": edit, "owner": self})


func _ask_delete(e: Dictionary) -> void:
	UI.choice(Lang.t("Delete the border?"), Lang.t("\"%s\" leaves the library. The file you added it from is not touched.") % e.name, [
		{"text": Lang.t("Cancel"), "cancel": true, "name": "cancel"},
		{"text": Lang.t("Delete"), "kind": "danger", "name": "delete", "on": func():
			_after(lib.remove(e.id))},
	], {"name": "library_delete", "owner": self})


func back() -> void:
	for c in _hidden:
		if is_instance_valid(c):
			c.visible = true
	_hidden = []
	queue_free()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or ChoiceDialog.current(self) != null:
		return
	if event.is_action_pressed("ui_cancel"):
		back()
		get_viewport().set_input_as_handled()
	elif event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER]:
		get_viewport().set_input_as_handled() # Settings' page turning stays still underneath
