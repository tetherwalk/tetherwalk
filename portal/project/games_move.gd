# SPDX-License-Identifier: GPL-3.0-or-later

## The two buttons of the Save files list that move every game to another phone or PC, and what they ask and say. The file itself is
## games_file.gd; `screen` is the SlotScreen that asked (its pickers, its busy check, its dialogs).
extends RefCounted

const UI := preload("res://ui.gd")
const Lang := preload("res://lang.gd")
const GamesFile := preload("res://games_file.gd")

const WORK := "user://moving"


static func file_name() -> String:
	return "tetherwalk-games-%s.zip" % Time.get_date_string_from_system()


## The two buttons, at the foot of the list
static func buttons(screen: Control) -> Control:
	var col := VBoxContainer.new()
	col.name = "games_move"
	col.add_theme_constant_override("separation", 8)
	col.add_child(UI.label(Lang.t("Moving to another phone or PC? These two take every game on this device."), "DimLabel"))
	var out := UI.button(Lang.t("Copy all my games to a file..."), func(): copy(screen))
	out.name = "games_copy"
	var back := UI.button(Lang.t("Bring my games from a file..."), func(): bring(screen))
	back.name = "games_bring"
	for b: Button in [out, back]:
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		col.add_child(b)
	return col


static func _engine(screen: Control) -> GamesFile:
	var g := GamesFile.new(screen.lib)
	g.cfg = screen.cfg
	g.config_path = screen.config_path
	g.achievements = screen.ach_store
	return g


static func _busy(screen: Control) -> bool:
	if not screen.busy.call():
		return false
	screen._info("restore_busy_dialog", Lang.t("Close the game first"), Lang.t("Your games cannot be moved while a game or a room is open on this device."))
	return true


# ---- the way out ---------------------------------------------------------------------------------------------------------------

static func copy(screen: Control) -> void:
	if _busy(screen):
		return
	var title := Lang.t("Copy all my games to a file...")
	var c := _engine(screen).collect()
	var lines: Array = []
	for name: String in c.unreadable:
		lines.append(Lang.t("Could not read %s: it will not be in the file.") % name)
	if c.games.is_empty():
		lines.push_front(Lang.t("There is no saved game on this device to copy."))
		screen._info("games_none_dialog", title, "\n".join(lines))
		return
	lines.push_front(Lang.t("Do not give this file to anybody: whoever has it can get into your shared games as you. It holds your saved games and your partner's name."))
	lines.push_front(Lang.t("Every game on this device goes into one file: saved games, their rules, checkpoints and achievements. No game file (ROM) is in it."))
	if c.bytes > GamesFile.BIG:
		lines.append(Lang.t("It is a big file: about %d MB.") % ceili(c.bytes / 1048576.0))
	UI.choice(title, "\n\n".join(lines), [
		{"text": Lang.t("Choose where to save"), "kind": "primary", "name": "games_where", "on": func():
			var picker: Callable = screen.save_picker if screen.save_picker.is_valid() else screen._native_save
			picker.call(file_name(), func(path: String): write(screen, path))},
		{"text": Lang.t("Cancel"), "kind": "", "cancel": true, "name": "cancel"}], {"name": "games_copy_dialog", "owner": screen})


## Read again when the place is picked (a game may have been played meanwhile), packed, and written whole or not at all
static func write(screen: Control, path: String) -> void:
	if _busy(screen):
		return
	var title := Lang.t("Copy all my games to a file...")
	var g := _engine(screen)
	var c := g.collect()
	var data := g.pack(c, WORK) if not c.games.is_empty() else PackedByteArray()
	if data.is_empty() or screen._inside_library(path) or screen._write_export(path, data) != OK:
		screen._info("games_error_dialog", title, Lang.t("Could not save the file there. Try another location."))
		return
	g.mark_copied(c)
	screen.changed.emit()
	screen.refresh()
	var lines: Array = [Lang.t("Saved as %s.") % screen._shown_path(path), Lang.t("Do not give this file to anybody: whoever has it can get into your shared games as you. It holds your saved games and your partner's name."),
		Lang.t("On the other device, add one of your games, then open \"Save files\" and choose \"Bring my games from a file...\".")]
	for name: String in c.unreadable:
		lines.append(Lang.t("Could not read %s: it is not in the file.") % name)
	screen._info("games_done_dialog", title, "\n\n".join(lines))


# ---- the way in ----------------------------------------------------------------------------------------------------------------

static func bring(screen: Control) -> void:
	if _busy(screen):
		return
	var picker: Callable = screen.open_picker if screen.open_picker.is_valid() else func(filter_text: String, on_path: Callable): UI.native_open(screen, filter_text, on_path)
	picker.call("*.zip ; " + Lang.t("Copy of your games"), func(path: String): offer(screen, path))


## What would happen, by game; nothing changes before "Bring them"
static func offer(screen: Control, path: String) -> void:
	if _busy(screen):
		return
	var title := Lang.t("Bring my games from a file...")
	var p := _engine(screen).plan(path, WORK)
	if p.has("error"):
		screen._info("games_error_dialog", title, p.error)
		return
	ask(screen, p)


## The question itself, from what games_file.plan() answered
static func ask(screen: Control, p: Dictionary) -> void:
	var title := Lang.t("Bring my games from a file...")
	var blocks: Array = []
	var new := 0
	for g: Dictionary in p.games:
		var lines: Array = [g.name]
		for s: Dictionary in g.slots:
			if s.state == "new":
				new += 1
				lines.append(Lang.t("%s: comes in") % s.title if s.to == s.n else Lang.t("%s: comes in as save file %d, because that place has another game") % [s.title, s.to])
			elif s.state == "same":
				lines.append(Lang.t("%s: already here, skipped") % s.title)
			else:
				lines.append(Lang.t("%s: left out, there is no free place for it") % s.title)
			if s.clash > 0 and s.state == "new":
				lines.append(Lang.t("Save file %d here is the same game with other progress. Both are kept.") % s.clash)
		if not g.have:
			lines.append(add_line(g))
		blocks.append("\n".join(lines))
	if new == 0:
		blocks.push_front(Lang.t("There is nothing new to bring."))
	var cancel := {"text": Lang.t("Cancel") if new > 0 else Lang.t("OK"), "kind": "", "cancel": true, "name": "cancel"}
	var acts: Array = [cancel]
	if new > 0:
		acts.push_front({"text": Lang.t("Bring them"), "kind": "primary", "name": "games_apply", "on": func(): apply(screen, p)})
	UI.choice(title, "\n\n".join(blocks), acts, {"name": "games_plan_dialog", "owner": screen})


static func add_line(g: Dictionary) -> String:
	if g.modified:
		return Lang.t("Add the modified file of %s again to play it.") % g.name
	return Lang.t("Add your copy of %s to play it.") % g.name


static func apply(screen: Control, p: Dictionary) -> void:
	if _busy(screen):
		return
	var out := _engine(screen).apply(p)
	screen.changed.emit()
	screen.refresh()
	done(screen, out)


## The closing card, from what games_file.apply() answered
static func done(screen: Control, out: Dictionary) -> void:
	var lines: Array = [Lang.t("Save files that came in: %d") % out["in"].size()]
	var told := {}
	var together := false
	var hosted := false
	for e: Array in out["in"]:
		var g: Dictionary = e[0]
		if not g.have and not told.has(g.sha1):
			told[g.sha1] = true
			lines.append(add_line(g))
		together = together or e[1].pair != ""
		hosted = hosted or (e[1].pair != "" and e[1].role == "host")
	if together:
		lines.append(Lang.t("Play a game for two on one device from now on."))
	if hosted:
		lines.append(Lang.t("Playing over the internet or a virtual network? Share a new invitation or code once. On the same Wi-Fi nothing changes."))
	for name: String in out.failed:
		lines.append(Lang.t("Could not bring %s. Nothing of it was changed. Free some space and try again.") % name)
	if out.cfg_failed:
		lines.append(Lang.t("Your name and find words could not be saved."))
	screen._info("games_done_dialog", Lang.t("Bring my games from a file..."), "\n\n".join(lines))
