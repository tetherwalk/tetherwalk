# SPDX-License-Identifier: GPL-3.0-or-later

## The border of the library, drawn behind the game picture: it is the first child of the game screen, so the picture, the
## touch keys and every overlay are drawn over it and it can never cover them. The picture is never moved or resized for it.
extends Control

const LibraryStore := preload("res://library_store.gd")
const LibraryImport := preload("res://library_import.gd")

const MIN_ROOM := 8.0 # units of free room beside (or above and below) the picture for a border to show at all

var art := TextureRect.new()
var hole := Rect2()
var broken := "" # the name of the chosen border when its file cannot be shown
var _key := ""
var _pic := Rect2()


func _init() -> void:
	name = "border"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	set_anchors_preset(Control.PRESET_FULL_RECT)
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_SCALE
	art.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(art)
	hide()


## Where a border goes. view: the screen; pic: the game picture on it; img: the border's pixels; hole: its window (empty: none).
## With a window, the window is scaled to cover the game picture, centred on it (a window of another shape hides a little art
## under the picture, never the other way round). Without one, the art covers the whole view. No room (a screen held upright,
## or a picture that fills the view): {"room": false}.
static func place(view: Vector2, pic: Rect2, img: Vector2, window: Rect2) -> Dictionary:
	var room := view.x >= view.y and maxf(view.x - pic.size.x, view.y - pic.size.y) / 2.0 >= MIN_ROOM
	if not room or img.x <= 0.0 or img.y <= 0.0:
		return {"room": false, "rect": Rect2()}
	if window.has_area():
		var k := maxf(pic.size.x / window.size.x, pic.size.y / window.size.y)
		return {"room": true, "rect": Rect2(pic.get_center() - window.get_center() * k, img * k)}
	var c := maxf(view.x / img.x, view.y / img.y)
	return {"room": true, "rect": Rect2((view - img * c) / 2.0, img * c)}


## {"texture", "hole"} of an entry, {} when its file is gone or damaged
static func read(e: Dictionary) -> Dictionary:
	if e.is_empty():
		return {}
	var path := LibraryStore.file_of(e)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() > LibraryImport.IMAGE_MAX:
		return {}
	var got := LibraryImport.check_picture(f.get_buffer(f.get_length()))
	if got.has("error"):
		return {}
	return {"texture": ImageTexture.create_from_image(got.image), "hole": LibraryImport.find_hole(got.image)}


## Loads the border that is on for `game` (nothing is read again while it is the same one). False when one is chosen and cannot be shown.
func refresh(game: String) -> bool:
	var e: Dictionary = LibraryStore.open().active("border", game) if FileAccess.file_exists(LibraryStore.root.path_join(LibraryStore.INDEX)) else {}
	var key := "" if e.is_empty() else LibraryStore.file_of(e)
	if key != _key:
		_key = key
		var got := read(e)
		art.texture = got.get("texture")
		hole = got.get("hole", Rect2())
		broken = "" if e.is_empty() or art.texture != null else str(e.name)
		_apply()
	return broken == ""


func set_picture(pic: Rect2) -> void:
	_pic = pic
	_apply()


func _apply() -> void:
	if art.texture == null or not is_inside_tree():
		hide()
		return
	var at := place(get_viewport_rect().size, _pic, art.texture.get_size(), hole)
	visible = at.room
	art.position = at.rect.position
	art.size = at.rect.size
