# SPDX-License-Identifier: GPL-3.0-or-later

## Makes a ROM's cover from the ROM itself: runs the core with no script, no keys and no window for TITLE_FRAME frames (a
## little each tick, so the lobby keeps answering) and saves the frame as the cover. In Emerald rev 0 the title screen
## ("Press Start") is fully on screen from frame ~3750 and stays there, so frame 3900 is a stable shot (measured,
## ). Nothing is shipped: the picture exists only on the player's device, next to the ROM copy.
extends Node

signal finished(sha1: String, ok: bool)

const Seats := preload("res://seats.gd")
const Lang := preload("res://lang.gd")
const UITheme := preload("res://ui_theme.gd")

const TITLE_FRAME := 3900
const SLICE_MS := 10 # emulation time per tick

var sha1 := ""
var _lib
var _core
var _frames := 0
var _save := ""


## false when the core could not load the file (nothing is running then).
func start(lib, rom_sha1: String) -> bool:
	_lib = lib
	sha1 = rom_sha1
	_save = cover_save() # throwaway battery file, deleted afterwards
	if not preload("res://portal.gd").can_write(_save.get_base_dir()): # a full disk: no cover, and no core that would end the app
		return false
	_core = ClassDB.instantiate("MgbaCore")
	if not _core.load_rom(ProjectSettings.globalize_path(lib.rom_path(sha1)), _save):
		_stop()
		return false
	return true


## The same for a ROM hack: its patched image (hack_library.gd image), held in memory only; the cover is named after the hack's hash.
func start_image(lib, hack_sha1: String, image: PackedByteArray) -> bool:
	_lib = lib
	sha1 = hack_sha1
	_save = cover_save()
	if not preload("res://portal.gd").can_write(_save.get_base_dir()):
		return false
	_core = ClassDB.instantiate("MgbaCore")
	if not _core.load_rom_bytes(image, _save):
		_stop()
		return false
	return true


func _process(_delta: float) -> void:
	if _core == null:
		return
	var t := Time.get_ticks_msec()
	while _frames < TITLE_FRAME and Time.get_ticks_msec() - t < SLICE_MS:
		_core.run_frame()
		_frames += 1
	_core.take_audio() # drained, or the samples pile up
	_core.take_logs()
	if _frames >= TITLE_FRAME:
		var img: Image = _core.get_image()
		# the covers are shared by the seats (seats.gd): written whole, then renamed, so another window never reads half a picture
		var ok: bool = img != null and preload("res://portal.gd").write_atomic(_lib.cover_path(sha1), img.save_png_to_buffer()) == OK
		_stop()
		finished.emit(sha1, ok)


## The throwaway battery file, one per seat (two windows can make a cover at the same time)
static func cover_save(seat := -1) -> String:
	return ProjectSettings.globalize_path(Seats.user("user://cover.sav", seat))


func cancel() -> void:
	_stop()


func _stop() -> void:
	if _core != null:
		_core.unload()
		_core = null
	DirAccess.remove_absolute(_save)
	set_process(false)


# ---- the Hard badge (lua/lib/runrec.lua) -------------------------------------------------------------------------------
# The client's status line says which badge the game being played holds (x.run.badge: "extreme", "extreme*" or nothing); main.gd keeps
# the last one seen per ROM and slot in the cfg (section BADGE_SECTION, key "<sha1>_<slot>"), and the library card shows it on the
# cover and on the slot's line. It is a memory of what the game said, not the record itself: the record lives in the save.
const BADGE_SECTION := "run_badge"


static func badge_key(rom_sha1: String, slot: int) -> String:
	return "%s_%d" % [rom_sha1, slot]


## The badge's words: "Hard", "Hard*" (started on Hard, then made easier) or "" for none. it was "Extreme"; the status line's
## ids ("extreme", "extreme*") and the saved keys are unchanged, so a badge already earned shows under the new name.
static func badge_text(badge: String) -> String:
	match badge:
		"extreme":
			return Lang.t("Hard")
		"extreme*":
			return Lang.t("Hard*")
	return ""


## A small tag in the cover's bottom-right corner (nothing for no badge). Named "run_badge".
static func add_badge(cover: Control, badge: String) -> void:
	var text := badge_text(badge)
	if text == "":
		return
	var tag := PanelContainer.new()
	tag.name = "run_badge"
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := StyleBoxFlat.new()
	box.bg_color = UITheme.picture("badge_extreme" if badge == "extreme" else "badge_other")
	box.set_content_margin_all(3)
	tag.add_theme_stylebox_override("panel", box)
	var l := Label.new()
	l.text = text
	UITheme.sized(l, UITheme.MIN_TEXT) # The floor for any text (was 12)
	l.add_theme_color_override("font_color", UITheme.picture("ink"))
	tag.add_child(l)
	tag.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE)
	tag.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	tag.grow_vertical = Control.GROW_DIRECTION_BEGIN
	cover.add_child(tag)
