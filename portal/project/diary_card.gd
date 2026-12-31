# SPDX-License-Identifier: GPL-3.0-or-later

## The adventure diary as one picture (diary_page.gd "Save as picture"): a 1200x1500 card drawn off screen in the look the player
## picked, saved the way the game's own picture is (game_picture.gd). It holds only what the diary entries say: no art of the game,
## and nothing that says where the file is, which room was used or whose save it is.
extends RefCounted

const Lang := preload("res://lang.gd")
const UI := preload("res://ui.gd")
const UITheme := preload("res://ui_theme.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const PlayTime := preload("res://play_time.gd")
const SavesScreen := preload("res://saves_screen.gd")
const GamePicture := preload("res://game_picture.gd")

const SIZE := Vector2i(1200, 1500)
const MARGIN := 64
const NAMES_MAX := 3 # partners named on the card
const FILE_TITLE := "Tetherwalk diary" # the file's name: the game's name on the page may be the player's own words

static var _busy := false


## What the card says, from entries as SessionDiary.read_of gives them. A value the diary does not know is 0 or empty.
static func facts(entries: Array) -> Dictionary:
	var out := {"sessions": entries.size(), "minutes": 0, "together": 0, "names": PackedStringArray(), "badges": 0, "caught": 0, "level": 0,
		"team": [], "first": 0, "last": 0}
	for e: Dictionary in entries:
		out.minutes += e.min
		if e.together:
			out.together += e.min
			var who := _line(e["with"])
			if who != "" and not out.names.has(who):
				out.names.append(who)
		out.caught += e.get("caught", 0)
		out.level = maxi(out.level, e.get("lv1", 0))
		if e.t > 0:
			out.first = e.t if out.first == 0 else mini(out.first, e.t)
			out.last = maxi(out.last, e.t)
	for i in range(entries.size() - 1, -1, -1): # the newest entry whose save could be read
		var e: Dictionary = entries[i]
		if not e.team.is_empty() or e.badges > 0:
			out.badges = e.badges
			out.team = e.team
			break
	for m: Dictionary in out.team:
		if not m.egg:
			out.level = maxi(out.level, m.level)
	return out


## The card's tree, SIZE units. It is laid out after two frames in a tree.
static func build(entries: Array, game_name: String) -> Control:
	var f := facts(entries)
	var card := ColorRect.new()
	card.name = "diary_card"
	card.theme = UITheme.build() # a SubViewport of its own does not get the window's
	card.color = UITheme.palette().bg
	card.size = Vector2(SIZE)
	var box := _column(20) # a full diary (six tiles, six in the team, three names, a two-line title) still keeps the whole margin
	box.position = Vector2(MARGIN, MARGIN)
	box.size = Vector2(SIZE) - Vector2(MARGIN, MARGIN) * 2.0
	card.add_child(box)
	box.alignment = BoxContainer.ALIGNMENT_CENTER # a short diary sits in the middle, not at the top of an empty card
	box.add_child(_brand())
	var head := _column(8)
	var title := UI.label(_line(game_name), "HeadingLabel")
	title.name = "card_title"
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.max_lines_visible = 2
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	UITheme.sized(title, 80)
	head.add_child(title)
	if f.first > 0:
		var from := _date(f.first)
		var to := _date(f.last)
		head.add_child(_text("card_dates", from if from == to else "%s – %s" % [from, to], "DimLabel", 36))
	box.add_child(head)
	var rule := ColorRect.new()
	rule.color = UITheme.palette().accent
	rule.custom_minimum_size = Vector2(160, 8)
	rule.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(rule)
	box.add_child(_tiles(f))
	if not f.names.is_empty():
		var names := ", ".join(f.names.slice(0, NAMES_MAX)) + (", …" if f.names.size() > NAMES_MAX else "")
		var partner := _text("card_partner", Lang.t("Together with %s") % names, "HeadingLabel", 40)
		partner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		partner.max_lines_visible = 2
		box.add_child(partner)
	if not f.team.is_empty():
		box.add_child(_team(f.team))
	return card


## The card as an image: null where there is nothing to draw with (a headless run)
static func draw(host: Node, entries: Array, game_name: String) -> Image:
	var tree := host.get_tree()
	var view := SubViewport.new()
	view.size = SIZE
	view.disable_3d = true
	view.canvas_item_default_texture_filter = host.get_viewport().canvas_item_default_texture_filter # sharp pixel letters, as on screen
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.add_child(build(entries, game_name))
	host.add_child(view)
	for i in 2: # the labels wrap, then the containers place them
		await tree.process_frame
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	for i in 3:
		await tree.process_frame
	var img: Image = null if DisplayServer.get_name() == "headless" else view.get_texture().get_image()
	view.queue_free()
	return img


## Writes the card like game_picture.gd take, at its own size. The same answer as take gives.
static func keep(img: Image, mobile: bool, dir: String, plugin: Object = null) -> Dictionary:
	if img == null or img.is_empty():
		return {"error": "no_picture"}
	var name := GamePicture.file_name(FILE_TITLE, Time.get_datetime_dict_from_system())
	var path := GamePicture.free_path(GamePicture.TEMP_DIR if mobile else dir, name)
	if path == "" or not GamePicture.write_new(path, img.save_png_to_buffer()):
		return {"error": "cannot_write"}
	return GamePicture.share(path, GamePicture.MIME, plugin) if mobile else {"saved": "folder", "path": path}


static func said(got: Dictionary) -> String:
	match str(got.get("saved", got.get("error", ""))):
		"folder":
			var dir := str(got.path).get_base_dir()
			return Lang.t("Picture saved in %s.") % (dir.get_base_dir().get_file() + "/" + dir.get_file())
		"downloads":
			return Lang.t("Picture saved in Downloads.")
		"no_picture":
			return Lang.t("The picture was not saved: it could not be drawn.")
		"cannot_write":
			return Lang.t("The picture was not saved: the folder cannot be written.")
	return Lang.t("The picture was not saved: this device could not share it.")


## Draws, saves and tells it in a toast. `shell` is the app (main.gd): it outlives the diary page, which may be closed meanwhile.
## {} when a card is already being saved.
static func save(shell: Node, entries: Array, game_name: String) -> Dictionary:
	if _busy:
		return {}
	_busy = true
	var img: Image = await draw(shell, entries, game_name)
	var chosen: Variant = shell.get("picture_dir") # the checks' folder
	var got := keep(img, OS.has_feature("mobile"), chosen if chosen is String and chosen != "" else GamePicture.desktop_dir())
	_busy = false
	var pad: Variant = shell.get("gamepad")
	if pad != null:
		pad._say(said(got)) # the app's toast: the game's notice label is not on screen here
	return got


static func _line(s: String) -> String:
	return s.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()


static func _date(t: int) -> String:
	var d := Time.get_datetime_dict_from_unix_time(t + int(Time.get_time_zone_from_system().get("bias", 0)) * 60)
	if UiPrefs.date_format() == "iso":
		return "%04d-%02d-%02d" % [d.year, d.month, d.day]
	var month := Lang.t(SavesScreen.MONTHS[clampi(int(d.month) - 1, 0, 11)])
	if Lang.code == "ko": # year, month, day
		return "%d년 %s %d일" % [d.year, month, d.day]
	return "%s %d, %d" % [month, d.day, d.year] if Lang.code == "en" else "%d %s %d" % [d.day, month, d.year]


static func _column(gap: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", gap)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return box


# One line, cut with an ellipsis when it is wider than its room
static func _text(node: String, text: String, variation: String, px: int) -> Label:
	var l := UI.label(text, variation, false)
	l.name = node
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	UITheme.sized(l, px)
	return l


static func _panel(fill: String) -> PanelContainer:
	var p := UITheme.palette()
	var sb := StyleBoxFlat.new()
	sb.bg_color = p[fill]
	sb.border_color = p.border
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(16)
	sb.corner_detail = 1
	sb.anti_aliasing = false
	sb.set_content_margin_all(16)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", sb)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return panel


static func _brand() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	var mark := TextureRect.new()
	mark.texture = UITheme.emblem()
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mark.custom_minimum_size = Vector2(96, 96)
	row.add_child(mark)
	var names := _column(0)
	names.alignment = BoxContainer.ALIGNMENT_CENTER
	names.add_child(_text("card_brand", "Tetherwalk", "HeadingLabel", 48))
	names.add_child(_text("card_kind", Lang.t("Adventure diary"), "DimLabel", 28))
	row.add_child(names)
	return row


static func _tiles(f: Dictionary) -> Control:
	var items: Array = [[str(f.sessions), Lang.t("Sessions")]]
	if f.minutes > 0:
		items.append([PlayTime.text(f.minutes), Lang.t("Time played")])
	if f.together > 0:
		items.append([PlayTime.text(f.together), Lang.t("Time together")])
	if f.badges > 0:
		items.append([str(f.badges), Lang.t("Badges")])
	if f.caught > 0:
		items.append([str(f.caught), Lang.t("New species caught")])
	if f.level > 0:
		items.append([str(f.level), Lang.t("Highest level")])
	var per := 2 if items.size() == 4 else 3
	var rows := _column(20)
	var row: HBoxContainer
	for i in items.size():
		if i % per == 0:
			row = HBoxContainer.new()
			row.add_theme_constant_override("separation", 20)
			rows.add_child(row)
		var tile := _panel("surface_2")
		tile.name = "card_tile_%d" % i
		var box := _column(4)
		box.alignment = BoxContainer.ALIGNMENT_CENTER
		var row_tiles := mini(per, items.size() - i / per * per)
		var room := (SIZE.x - 2 * MARGIN - 20 * (row_tiles - 1)) / float(row_tiles) - 44.0
		var value := _text("value", items[i][0], "CodeLabel", _fitting(items[i][0], room))
		value.custom_minimum_size.y = 96 # numbers and captions line up across the tiles, whatever their size and lines
		value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var caption := UI.label(items[i][1], "DimLabel")
		caption.name = "caption"
		caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		caption.max_lines_visible = 2
		caption.custom_minimum_size.y = 76
		UITheme.sized(caption, 28)
		for l: Label in [value, caption]:
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			box.add_child(l)
		tile.add_child(box)
		row.add_child(tile)
	return rows


# The largest size, in steps of the pixel font's cell, at which a number or a time fits its tile
static func _fitting(text: String, room: float) -> int:
	var theme := UITheme.build()
	var font: Font = theme.get_font("font", "CodeLabel") if theme.has_font("font", "CodeLabel") else theme.default_font
	var px := 80
	while px > 32 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > room:
		px -= 8
	return px


static func _team(team: Array) -> Control:
	var box := _column(16)
	box.add_child(_text("card_team", Lang.t("Team"), "DimLabel", 36))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 20)
	grid.add_theme_constant_override("v_separation", 16)
	for i in team.size():
		var m: Dictionary = team[i]
		var cell := _panel("surface_1")
		cell.name = "card_mon_%d" % i
		cell.custom_minimum_size.y = 92
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 16)
		row.add_child(_text("mon_name", Lang.t("Egg") if m.egg else _line(m.name), "HeadingLabel", 40))
		if not m.egg and m.level > 0:
			var level := UI.label(Lang.t("Lv. %d") % m.level, "DimLabel", false)
			level.name = "mon_level"
			level.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			UITheme.sized(level, 32)
			row.add_child(level)
		cell.add_child(row)
		grid.add_child(cell)
	box.add_child(grid)
	return box
