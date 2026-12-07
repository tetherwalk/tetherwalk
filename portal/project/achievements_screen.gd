# SPDX-License-Identifier: GPL-3.0-or-later

## The Achievements screen: one grid per game family, the unlocked ones with their date,
## the story ones (the design's "hidden" ones) as "???" until they are unlocked, an "Assisted" mark on the ones unlocked with the cheat
## mode on. Also the switch that turns the tracking off and Export / Import of the store (achievements_store.gd) to a file. It reads the
## store it is given and changes nothing in the game.
extends ColorRect

const UI := preload("res://ui.gd")
const Lang := preload("res://lang.gd")
const UIScale := preload("res://ui_scale.gd")
const UITheme := preload("res://ui_theme.gd")
const Catalog := preload("res://achievements_catalog.gd")
const Store := preload("res://achievements_store.gd")
const SavesScreen := preload("res://saves_screen.gd")
const CrashLog := preload("res://crash_log.gd")

signal closed
signal tracking_changed(on: bool)
signal imported # an import added unlocks: whoever shows the last one (the OBS field) looks again

const HIDDEN_NAME := "???"

var store: Store
var fam := "em" # the family on show
var tracking := true # extras.ac: the game looks for achievements and the portal keeps them
var columns := 1
var save_picker: Callable = Callable() # (file name, on_path) opens the system's save dialog; the checks replace it
var open_picker: Callable = Callable() # (filter text, on_path) opens the system's file dialog; the checks replace it
var box: VBoxContainer # the page, rebuilt by refresh


## current_fam: the family of the game being played ("" before one is known: the family with most unlocks, else the first)
func setup(s: Store, current_fam := "", tracking_on := true) -> void:
	store = s
	tracking = tracking_on
	fam = current_fam if Catalog.FAMILIES.has(current_fam) else _busiest_family()
	UITheme.ground(self) # opaque: the Saves page behind showed through the tiles
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var p := UI.page(1040, 8)
	add_child(p[0])
	box = p[1]
	refresh()
	UI.on_class(self, func(cls: Dictionary):
		var cols := 1 if cls.width == UIScale.COMPACT else (2 if cls.width == UIScale.MEDIUM or cls.short else 3)
		if cols != columns:
			columns = cols
			refresh())


func _busiest_family() -> String:
	var best := Catalog.FAMILIES[0]
	var most := -1
	for f: String in Catalog.FAMILIES:
		var n := store.count(f)
		if n > most:
			best = f
			most = n
	return best


func show_family(f: String) -> void:
	fam = f
	refresh()


func refresh() -> void:
	if box == null:
		return
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	box.add_child(UI.sub_header(UI.button(Lang.t("Back"), func(): closed.emit()), UI.label(Lang.t("Achievements"), "TitleLabel", false)))
	box.add_child(UI.experimental_tag(Lang.t("Achievements are experimental in this alpha. They are detected while you play, but they have not been checked in a long real game yet, so one may unlock late or not at all. Your ROM and your saves are not affected.")))
	box.add_child(_tracking_card())
	var tabs := HFlowContainer.new()
	tabs.name = "families"
	for f: String in Catalog.FAMILIES:
		var b := UI.button(Catalog.game_name(f), show_family.bind(f), "primary" if f == fam else "")
		b.name = "fam_" + f
		tabs.add_child(b)
	box.add_child(tabs)
	var ids: Array = Catalog.ids(fam)
	var got := 0
	for id: String in ids:
		if store.has(fam, id):
			got += 1
	var head := UI.label(Lang.t("Unlocked %d of %d") % [got, ids.size()], "HeadingLabel")
	head.name = "progress"
	box.add_child(head)
	if got == 0:
		var none := UI.label(Lang.t("None unlocked yet: play to earn the first."), "CaptionLabel")
		none.name = "ach_none"
		box.add_child(none)
	var seen: Array = []
	for g: Array in Catalog.GROUPS:
		var heading: String = g[1]
		if seen.has(heading):
			continue
		seen.append(heading)
		var of_group: Array = ids.filter(func(id: String) -> bool: return Catalog.group_of(id) == heading)
		if of_group.is_empty():
			continue
		var gl := UI.label(Catalog.group_label(heading), "HeadingLabel")
		gl.name = "group_" + heading
		box.add_child(gl)
		var grid := GridContainer.new()
		grid.name = "grid_" + heading
		grid.columns = columns
		grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for id: String in of_group:
			grid.add_child(tile(id))
		box.add_child(grid)
	box.add_child(_backup_card())


func _tracking_card() -> Control:
	var row := HBoxContainer.new() # the switch and the ⓘ that says what it does
	row.add_theme_constant_override("separation", 8)
	var sw := UI.switch(Lang.t("Keep track of my achievements"), tracking, func(on: bool):
		tracking = on
		tracking_changed.emit(on))
	sw.name = "tracking"
	sw.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sw.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # a narrow view wraps the words
	sw.clip_text = true
	row.add_child(sw)
	row.add_child(UI.info_button(Lang.t("Keep track of my achievements"), Lang.t("When this is off the game stops looking for them. What you unlocked stays.")))
	return row


## One achievement as a list row: its title, its words (or "???" while a hidden one is locked), the date at the end when unlocked and the
## mark when assisted. Pressing it reads the whole text (a narrow row clips the words).
func tile(id: String) -> Control:
	var e := store.get_entry(fam, id)
	var unlocked := not e.is_empty()
	var hidden := Catalog.is_hidden(id) and not unlocked
	var title_text := HIDDEN_NAME if hidden else Catalog.title(id)
	var words_text := Lang.t("Hidden achievement: keep playing to find it.") if hidden else Catalog.desc(id)
	var why := "" if unlocked else Catalog.unavailable_why(fam, id)
	var tail: VBoxContainer = null
	if unlocked:
		tail = VBoxContainer.new()
		tail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tail.add_theme_constant_override("separation", 0)
		var when := UI.label(SavesScreen.date_text(int(e.t)), "CaptionLabel", false)
		when.name = "when"
		tail.add_child(when)
		if e.get("as", false) == true:
			var tag := UI.label(Lang.t("Assisted"), "ErrorLabel", false)
			tag.name = "assisted_tag"
			tail.add_child(tag)
	var full := words_text + ("\n\n" + why if why != "" else "")
	var row := UI.list_row(title_text, words_text, func(): UI.choice(title_text, full, [{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok"}], {"name": "ach_info_dialog", "owner": self}), tail)
	SavesScreen.fit_row(row)
	row.name = "ach_" + id
	row.tooltip_text = full
	row.find_child("caption", true, false).name = "desc"
	if unlocked:
		(row.find_child("title", true, false) as Label).theme_type_variation = "HighlightLabel"
	else:
		row.modulate.a = 0.6
	if why != "":
		var wl := UI.label(why, "CaptionLabel", false)
		wl.name = "why"
		SavesScreen.wrap_label(wl) # all of it, on as many lines as it takes: the row grows (SavesScreen.one_line)
		wl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.find_child("desc", true, false).get_parent().add_child(wl)
	return row


func _backup_card() -> Control:
	var c := UI.card("")
	var head := HBoxContainer.new()
	var hl := UI.label(Lang.t("Back up your achievements"), "HeadingLabel")
	hl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(hl)
	head.add_child(UI.info_button(Lang.t("Back up your achievements"), Lang.t("Export keeps your achievements in a file. Import adds the ones in a file to these: nothing is ever removed.")))
	c[1].add_child(head)
	var row := HFlowContainer.new()
	var ex := UI.button(Lang.t("Export"), export_file)
	ex.name = "export"
	row.add_child(ex)
	var im := UI.button(Lang.t("Import"), import_file)
	im.name = "import"
	row.add_child(im)
	c[1].add_child(row)
	return c[0]


# ---- Export and Import ------------------------------------------------------------------------------------------------------------

func export_file() -> void:
	var picker := save_picker if save_picker.is_valid() else _native_save
	picker.call("achievements.json", write_export)


## The store as text into the picked path (a path, or a content:// URI on Android)
func write_export(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_info("export_error_dialog", Lang.t("Could not save the file there. Try another location."))
		return
	f.store_string(store.to_text())
	var err := f.get_error()
	f.close()
	if err != OK:
		_info("export_error_dialog", Lang.t("Could not save the file there. Try another location."))
		return
	_info("export_done_dialog", Lang.t("Saved as %s.") % path.get_file())


func import_file() -> void:
	var picker := open_picker if open_picker.is_valid() else _native_open
	picker.call("*.json ; " + Lang.t("Achievements"), import_from)


## A picked file: merged into the store (never removing one), then saved
func import_from(path: String) -> void:
	var text := FileAccess.get_file_as_string(path)
	var got := store.import_text(text)
	if got.has("error"):
		CrashLog.note("achievements", "import refused: " + str(got.error))
		_info("import_error_dialog", Lang.t("That file is not a list of achievements."))
		return
	if int(got.added) > 0:
		store.save()
		imported.emit()
	refresh()
	_info("import_done_dialog", Lang.t("%d new achievements added. You have %d in all.") % [int(got.added), int(got.total)])


func _info(node_name: String, text: String) -> void:
	UI.choice(Lang.t("Achievements"), text, [{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok"}], {"name": node_name, "owner": self})


# The system's save dialog (on Android, the document picker): the path, or a content:// URI, goes to on_path
func _native_save(file_name: String, on_path: Callable) -> void:
	var d := FileDialog.new()
	d.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	d.access = FileDialog.ACCESS_FILESYSTEM
	d.current_file = file_name
	d.use_native_dialog = true
	d.file_selected.connect(on_path)
	add_child(d)
	d.popup_centered_ratio(0.7)


func _native_open(filter_text: String, on_path: Callable) -> void:
	var d := FileDialog.new()
	d.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	d.access = FileDialog.ACCESS_FILESYSTEM
	if not OS.has_feature("android"): # Android's picker filters by MIME type, and these files have none
		d.filters = PackedStringArray([filter_text])
	d.use_native_dialog = true
	d.file_selected.connect(on_path)
	add_child(d)
	d.popup_centered_ratio(0.7)
