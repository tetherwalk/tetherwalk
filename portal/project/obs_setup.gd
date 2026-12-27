# SPDX-License-Identifier: GPL-3.0-or-later

## "Prepare OBS": the scene plan and the run that applies it through obs_ws.gd.
## Two halves:
##  1. PURE functions (no OBS, no node): the overlay's rectangles (rects), what the scene should hold (spec), and the obs-websocket requests that
##     bring OBS to it from what OBS reported (create_requests, fit_requests, order_requests). A test feeds them fixed inputs.
##  2. The run (prepare, list_cameras): coroutines that connect, read, call the pure functions and write. They are the only code that talks to OBS.
## Rules the plan keeps: our sources are found by NAME ("<scene> game", "camera", "overlay", "theme", "theme me", "theme partner"), so running
## again updates them and never duplicates; no other source is ever read, changed, moved off its place or removed; nothing is deleted at all
## (a camera or theme source that is no longer wanted is only switched off).
extends RefCounted

const ObsPrefs := preload("res://obs_prefs.gd")
const ObsWs := preload("res://obs_ws.gd")
const ObsThemes := preload("res://obs_themes.gd")

const FORMATS: Array[String] = ["landscape", "vertical"]
const SCENES := {"landscape": "Tetherwalk", "vertical": "Tetherwalk vertical"}
const LAYOUT := {"landscape": {"w": 1920, "h": 1080}, "vertical": {"w": 1080, "h": 1920}} # the overlay's canvas (obs.css .view.scene)
const PRESETS: Array[String] = ["top-left", "top-right", "bottom-left", "bottom-right", "side"] # the player's camera positions (the URL's cam= values)
const ASPECT_TOLERANCE := 0.01 # an OBS canvas of the same shape (1280 x 720) gets everything scaled; another shape is refused

# The overlay's measurements in rem (obs/obs.css; 1 rem = 16 px at scale 1). portal/obs-ws.test.mjs measures the real page in Chromium and fails when
# any rectangle below drifts from it.
const REM := 16.0
const MARGIN := 0.9 # the scene's padding
const GAP := 0.75 # the grid's and the flex columns' gap
const TOP_BAR := 3.6
const GAME_REM := {"gba": [80.0, 53.33], "ds": [64.0, 48.0]} # the landscape game zone: width, height
const VERTICAL_GAME := [67.5, 45.0] # edge to edge, at the top
const CAM_SIDE_RATIO := 9.0 / 16.0
const CAM_CORNER_W := 25.0 # a corner webcam hole: 25 rem wide, 16:9, 2 rem from the game zone's edges
const CAM_CORNER_INSET := 2.0
const DS_SCREEN2_W := 0.8 # the vertical DS layout's second screen: 80 % of its column, 4:3
const VERTICAL_SIDE_COLS := [1.9, 1.0] # the vertical media row: webcam column, side column

# Where a Pokelink theme (obs_themes.gd) goes, in layout pixels. A strip slot is one player's team panel of the overlay; a column slot is
# the side column under the webcam (and the second screen); the vertical scene has two bands over its foot. The insets leave our frame and
# the player's name visible around the theme: [left, top, right, bottom].
const SIDES: Array[String] = ["me", "partner"]
const STRIP_INSET := [8.0, 19.0, 8.0, 3.0]
const COLUMN_INSET := [8.0, 30.0, 8.0, 8.0]
const BAND_H := 300.0 # one player's band of the vertical scene
const MIN_SCALE := 0.4 # a theme that would be drawn smaller than this has no room: our own team stays there
const SIDE_GAP := 14.4 # .scene .side-col's gap (0.9 rem)
const SCREEN2_SHARE := 0.82 # .zone.screen2's width in the landscape side column, 4:3

# OBS bounds types and alignment (obs-websocket's names); alignment 5 = left | top
const BOUNDS_STRETCH := "OBS_BOUNDS_STRETCH"
const BOUNDS_INNER := "OBS_BOUNDS_SCALE_INNER"
const BOUNDS_OUTER := "OBS_BOUNDS_SCALE_OUTER"
const ALIGN_TOP_LEFT := 5

# Input kinds per OS, the first one OBS reports wins. window: the property that lists windows; device: the one that lists cameras (and holds the pick).
const GAME_KINDS := {
	"Windows": [{"kind": "window_capture", "window_prop": "window", "settings": {"method": 2, "cursor": false}}], # method 2 = Windows Graphics Capture
	"macOS": [{"kind": "window_capture", "window_prop": "window", "settings": {"show_cursor": false}}],
	"Linux": [{"kind": "xcomposite_input", "window_prop": "capture_window", "settings": {"show_cursor": false}}],
}
const CAMERA_KINDS := {
	"Windows": [{"kind": "dshow_input", "device_prop": "video_device_id"}],
	"macOS": [{"kind": "av_capture_input", "device_prop": "device"}, {"kind": "macos-avcapture", "device_prop": "device"}], # kinds are the unversioned names
	"Linux": [{"kind": "v4l2_input", "device_prop": "device_id"}],
}
const BROWSER_KIND := "browser_source"
const WINDOW_NEEDLE := "tetherwalk" # the game window is the one whose title says so (lower case); none found = the player picks it in OBS
const PROBE_NAME := "Tetherwalk camera probe" # a throw-away input made only to list the cameras when OBS has no camera input yet


static func scene_name(format: String) -> String:
	return SCENES[format] if SCENES.has(format) else SCENES["landscape"]


static func input_name(format: String, key: String) -> String:
	return "%s %s" % [scene_name(format), key]


static func _r(x: float, y: float, w: float, h: float) -> Dictionary:
	return {"x": x, "y": y, "w": w, "h": h}


## The overlay's rectangles in layout pixels (scale 1): the canvas, the Game frame and the webcam hole of `preset` ("side" = the zone the overlay always
## had; a corner = the zone inside the Game frame, see obs.css .cam-corner). screen: "gba" or "ds"; mirror: Webcam on the left.
static func rects(format: String, screen: String, mirror: bool, preset: String, has_camera := false) -> Dictionary:
	var vert := format == "vertical"
	var lay: Dictionary = LAYOUT["vertical" if vert else "landscape"]
	var m := MARGIN * REM
	var gap := GAP * REM
	var bar := TOP_BAR * REM
	var game: Dictionary
	if vert:
		game = _r(0.0, 0.0, VERTICAL_GAME[0] * REM, VERTICAL_GAME[1] * REM)
	else:
		var gw: float = GAME_REM[screen if GAME_REM.has(screen) else "gba"][0] * REM
		var gh: float = GAME_REM[screen if GAME_REM.has(screen) else "gba"][1] * REM
		game = _r(lay.w - m - gw if mirror else m, m + bar + gap, gw, gh)
	var cam: Dictionary
	if preset == "side" or not PRESETS.has(preset):
		if vert:
			var content: float = lay.w - 2.0 * m - gap
			var media_y: float = game.h + gap + bar + gap
			if screen == "ds":
				var col: float = content / 2.0
				var s2h: float = col * DS_SCREEN2_W * 0.75
				var ch: float = col * CAM_SIDE_RATIO
				cam = _r(m + col + gap if mirror else m, media_y + (maxf(ch, s2h) - ch) / 2.0, col, ch)
			else:
				var unit: float = content / (VERTICAL_SIDE_COLS[0] + VERTICAL_SIDE_COLS[1])
				var cw: float = unit * VERTICAL_SIDE_COLS[0]
				cam = _r(m + unit + gap if mirror else m, media_y, cw, cw * CAM_SIDE_RATIO)
		else:
			var sw: float = lay.w - 2.0 * m - gap - game.w
			cam = _r(m if mirror else m + game.w + gap, m, sw, sw * CAM_SIDE_RATIO)
	else:
		var w := CAM_CORNER_W * REM
		var h := w * CAM_SIDE_RATIO
		var inset := CAM_CORNER_INSET * REM
		var x: float = game.x + inset if preset.ends_with("left") else game.x + game.w - inset - w
		var y: float = game.y + inset if preset.begins_with("top") else game.y + game.h - inset - h
		cam = _r(x, y, w, h)
	# the player slots, from the same numbers: each player's team panel, and the column left free beside the game (under the camera and the
	# DS second screen); in the vertical scene one band each at the bottom
	var out := {"canvas": _r(0.0, 0.0, lay.w, lay.h), "game": game, "cam": cam}
	if vert:
		var wide: float = lay.w - 2.0 * m
		var top: float = lay.h - m - 2.0 * BAND_H - gap
		out["band_me"] = _r(m, top, wide, BAND_H)
		out["band_partner"] = _r(m, top + BAND_H + gap, wide, BAND_H)
	else:
		var row_y: float = game.y + game.h + gap
		var panel_w: float = (game.w - gap) / 2.0
		out["panel_me"] = _r(game.x, row_y, panel_w, lay.h - m - row_y)
		out["panel_partner"] = _r(game.x + panel_w + gap, row_y, panel_w, lay.h - m - row_y)
		var side_x: float = m if mirror else m + game.w + gap
		var side_w: float = lay.w - 2.0 * m - gap - game.w
		var side_y := m
		if has_camera and (preset == "side" or not PRESETS.has(preset)):
			side_y = cam.y + cam.h + SIDE_GAP
		if screen == "ds":
			side_y += side_w * SCREEN2_SHARE * 0.75 + SIDE_GAP
		out["side"] = _r(side_x, side_y, side_w, lay.h - m - side_y)
	return out


static func _inset(r: Dictionary, i: Array) -> Dictionary:
	return _r(r.x + i[0], r.y + i[1], r.w - i[0] - i[2], r.h - i[1] - i[3])


## The part of the theme's page to keep (box plus margin, inside the page) scaled by ONE factor into the middle of `area`:
## {crop: {left, top, right, bottom} in page pixels, rect in layout pixels, scale}
static func fit_box(box: Array, area: Dictionary) -> Dictionary:
	var mg: int = ObsThemes.MARGIN
	var x0 := maxi(0, int(box[0]) - mg)
	var y0 := maxi(0, int(box[1]) - mg)
	var x1 := mini(ObsThemes.PAGE[0], int(box[0]) + int(box[2]) + mg)
	var y1 := mini(ObsThemes.PAGE[1], int(box[1]) + int(box[3]) + mg)
	var w := float(x1 - x0)
	var h := float(y1 - y0)
	var k := minf(float(area.w) / w, float(area.h) / h)
	return {"crop": {"left": x0, "top": y0, "right": ObsThemes.PAGE[0] - x1, "bottom": ObsThemes.PAGE[1] - y1},
		"rect": _r(area.x + (area.w - w * k) / 2.0, area.y + (area.h - h * k) / 2.0, w * k, h * k), "scale": k}


## The picked themes placed in rects()'s slots. o: format, screen, mirror, preset, has_camera, picks {me, partner: theme id or ""}. Returns {sides: {side: {theme, frame, rect, crop, scale, plate, column}}, own: {side: rect} (vertical: where our own panel
## of the other player moves), no_room: [sides]}. All rectangles in layout pixels.
static func place(o: Dictionary) -> Dictionary:
	var format: String = o.get("format", "landscape")
	var vert := format == "vertical"
	var screen: String = o.get("screen", "gba")
	var mirror: bool = o.get("mirror", false) == true
	var preset: String = o.get("preset", "side")
	var has_cam: bool = o.get("has_camera", false) == true
	var picks: Dictionary = o.get("picks", {})
	var rc := rects(format, screen, mirror, preset, has_cam)
	var gap := GAP * REM
	var wanted: Array[String] = []
	for s in SIDES:
		if ObsThemes.offered(picks.get(s, "")):
			wanted.append(s)
	var columns: Array[String] = []
	for s in wanted:
		if ObsThemes.THEMES[picks[s]].slot == "column":
			columns.append(s)
	var slots := {} # side -> [frame, inset, is_column]
	for i in SIDES.size():
		var s := SIDES[i]
		var half := gap / 2.0
		if vert:
			var band: Dictionary = rc["band_" + s]
			if columns.size() == 2: # two tall themes stand side by side over both bands
				var a: Dictionary = rc.band_me
				var z: Dictionary = rc.band_partner
				slots[s] = [_r(a.x + i * (a.w / 2.0 + half), a.y, a.w / 2.0 - half, z.y + z.h - a.y), COLUMN_INSET, true]
			else:
				slots[s] = [band, COLUMN_INSET, false]
		elif not columns.has(s):
			slots[s] = [rc["panel_" + s], STRIP_INSET, false]
		elif columns.size() == 1:
			slots[s] = [rc.side, COLUMN_INSET, true]
		else:
			var side: Dictionary = rc.side
			slots[s] = [_r(side.x + i * (side.w / 2.0 + half), side.y, side.w / 2.0 - half, side.h), COLUMN_INSET, true]
	var out := {"sides": {}, "own": {}, "no_room": []}
	for s in wanted:
		var t: Dictionary = ObsThemes.THEMES[picks[s]]
		var f := fit_box(t.box, _inset(slots[s][0], slots[s][1]))
		if f.scale < MIN_SCALE:
			out.no_room.append(s)
			continue
		f.merge({"theme": picks[s], "frame": slots[s][0], "plate": t.plate, "column": slots[s][2]})
		out.sides[s] = f
	if vert and not out.sides.is_empty():
		for s in SIDES:
			if not out.sides.has(s):
				out.own[s] = slots[s][0]
	return out


static func _csv(r: Dictionary) -> String:
	return "%d,%d,%d,%d" % [roundi(r.x), roundi(r.y), roundi(r.w), roundi(r.h)]


## What our page needs to know about a placement (obs/obs.js): the frames it draws, the light plates, and what it hides
static func page_params(pl: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var column := false
	for s in SIDES:
		if pl.sides.has(s):
			var p: Dictionary = pl.sides[s]
			out.append("plf_%s=%s" % [s, _csv(p.frame)])
			if p.plate:
				out.append("plp_%s=%s" % [s, _csv(p.rect)])
			column = column or p.column
		elif pl.own.has(s):
			out.append("plo_%s=%s" % [s, _csv(pl.own[s])])
	if column:
		out.append("plcol=true")
	return out


## The first kind of `table` (GAME_KINDS or CAMERA_KINDS for `os`) that OBS lists among its input kinds; {} when none
static func pick_kind(table: Dictionary, os_name: String, kinds: Array) -> Dictionary:
	for k in table.get(os_name, []):
		if kinds.has(k.kind):
			return k
	return {}


## The scene's address for OBS: the OBS page's own whole-scene address (ObsPrefs.url / url_vertical, so every current option rides along) with
## the camera position added and the Size (scale) option left out (the rectangles below are at scale 1). No camera at all = the overlay draws no webcam frame (cam=off).
static func overlay_url(prefs: ObsPrefs, format: String, preset: String, has_camera: bool) -> String:
	var u := prefs.url_vertical() if format == "vertical" else prefs.url("scene")
	var cam := preset if has_camera else "off"
	var q := u.find("?")
	var base := u.left(q) if q >= 0 else u
	var parts: Array[String] = []
	if q >= 0:
		for p in u.substr(q + 1).split("&"):
			if not p.begins_with("cam=") and not p.begins_with("scale="): # scale: the plan's rectangles are the overlay at scale 1
				parts.append(p)
	if cam != ObsPrefs.CAM_DEFAULT:
		parts.append("cam=" + cam)
	return base + ("?" + "&".join(parts) if not parts.is_empty() else "")


# Multiplies a rectangle by the canvas scale
static func _scaled(r: Dictionary, s: float) -> Dictionary:
	return _r(r.x * s, r.y * s, r.w * s, r.h * s)


## What the scene should hold. o: format, screen, mirror, preset, os, kinds (OBS's input kinds), canvas {w, h} (OBS's base canvas), overlay_url,
## theme_url, camera_device (the value of the device property; "" = No camera), picks and pick_urls {me, partner} (the Pokelink
## themes of the slots, see place). Returns {ok: true, scene, scale, layout, items: [...]} bottom to top
## (game, camera, overlay, theme, theme me, theme partner) plus placement, or {ok: false, error: "canvas" | "no_kind", detail}.
## An item: key, name, kind, settings (merged into the input's settings), rect (in OBS canvas pixels), bounds, enabled, optional (an item that only
## exists when wanted: when it is not wanted and OBS has none, nothing is made), plus device_prop / window_prop where they apply.
static func spec(o: Dictionary) -> Dictionary:
	var format: String = o.get("format", "landscape")
	var os_name: String = o.get("os", OS.get_name())
	var lay: Dictionary = LAYOUT[format if LAYOUT.has(format) else "landscape"]
	var canvas: Dictionary = o.get("canvas", lay)
	var s := float(canvas.w) / float(lay.w)
	if absf(float(canvas.h) / float(lay.h) - s) > ASPECT_TOLERANCE or s <= 0.0:
		return {"ok": false, "error": "canvas", "detail": "%dx%d|%dx%d" % [canvas.w, canvas.h, lay.w, lay.h]}
	var kinds: Array = o.get("kinds", [])
	var game_kind := pick_kind(GAME_KINDS, os_name, kinds)
	if game_kind.is_empty():
		return {"ok": false, "error": "no_kind", "detail": "game"}
	var device: String = o.get("camera_device", "")
	var cam_kind := pick_kind(CAMERA_KINDS, os_name, kinds)
	if device != "" and cam_kind.is_empty():
		return {"ok": false, "error": "no_kind", "detail": "camera"}
	var preset: String = o.get("preset", "side")
	var rc := rects(format, o.get("screen", "gba"), o.get("mirror", false) == true, preset)
	var scene := scene_name(format)
	var browser := {"width": int(lay.w), "height": int(lay.h), "shutdown": false, "restart_when_active": false}
	var items: Array = []
	items.append({"key": "game", "name": input_name(format, "game"), "kind": game_kind.kind, "settings": game_kind.settings.duplicate(), "window_prop": game_kind.window_prop,
		"rect": _scaled(rc.game, s), "bounds": BOUNDS_INNER, "enabled": true, "optional": false})
	var cam_item := {"key": "camera", "name": input_name(format, "camera"), "kind": cam_kind.get("kind", ""), "settings": {}, "rect": _scaled(rc.cam, s),
		"bounds": BOUNDS_OUTER, "enabled": device != "", "optional": true}
	if device != "":
		cam_item["settings"] = {cam_kind.device_prop: device}
		cam_item["device_prop"] = cam_kind.device_prop
	items.append(cam_item)
	var has_cam := device != ""
	var pl := place({"format": format, "screen": o.get("screen", "gba"), "mirror": o.get("mirror", false), "preset": preset, "has_camera": has_cam,
		"picks": o.get("picks", {})})
	var ov := browser.duplicate()
	var ov_url: String = o.get("overlay_url", "")
	var extra := page_params(pl)
	if not extra.is_empty():
		ov_url += ("&" if ov_url.contains("?") else "?") + "&".join(extra)
	ov["url"] = ov_url
	items.append({"key": "overlay", "name": input_name(format, "overlay"), "kind": BROWSER_KIND, "settings": ov, "rect": _scaled(rc.canvas, s),
		"bounds": BOUNDS_STRETCH, "enabled": true, "optional": false})
	var theme: String = o.get("theme_url", "")
	var th := browser.duplicate()
	th["url"] = theme
	items.append({"key": "theme", "name": input_name(format, "theme"), "kind": BROWSER_KIND, "settings": th, "rect": _scaled(rc.canvas, s),
		"bounds": BOUNDS_STRETCH, "enabled": theme != "", "optional": true})
	# one source per themed player: their page at its own size, cut to what it draws and scaled by one factor
	var urls: Dictionary = o.get("pick_urls", {})
	for side in SIDES:
		var url: String = urls.get(side, "")
		var on: bool = pl.sides.has(side) and url != ""
		var cfg := {"width": ObsThemes.PAGE[0], "height": ObsThemes.PAGE[1], "shutdown": false, "restart_when_active": false, "url": url}
		var it := {"key": "theme " + side, "name": input_name(format, "theme " + side), "kind": BROWSER_KIND, "settings": cfg,
			"rect": _scaled(rc.canvas, s), "bounds": BOUNDS_INNER, "enabled": on, "optional": true}
		if on:
			it["rect"] = _scaled(pl.sides[side].rect, s)
			it["crop"] = pl.sides[side].crop
		items.append(it)
	return {"ok": true, "scene": scene, "scale": s, "layout": lay, "canvas": canvas, "items": items, "placement": pl}


## The first write batch. state: {scene_exists, inputs: {name: kind}, scene_items: {sourceName: sceneItemId}}. Creates the scene and the inputs that are
## missing, updates the settings of the ones that exist (merged: whatever else the player changed in them stays), and puts an existing input of ours
## back into the scene when its item is gone. Returns {requests: [...]} or {error: "name_taken", detail: name} when an input of that name is another kind.
static func create_requests(sp: Dictionary, state: Dictionary) -> Dictionary:
	var reqs: Array = []
	if not state.get("scene_exists", false):
		reqs.append({"requestType": "CreateScene", "requestData": {"sceneName": sp.scene}})
	var inputs: Dictionary = state.get("inputs", {})
	var in_scene: Dictionary = state.get("scene_items", {})
	for it in sp.items:
		if not inputs.has(it.name):
			if it.optional and not it.enabled:
				continue # not wanted and not there: nothing to make
			reqs.append({"requestType": "CreateInput", "requestData": {"sceneName": sp.scene, "inputName": it.name, "inputKind": it.kind,
				"inputSettings": it.settings, "sceneItemEnabled": it.enabled}})
			continue
		if it.kind != "" and inputs[it.name] != it.kind:
			return {"error": "name_taken", "detail": it.name} # the player's own source has the name: not ours to change
		if it.enabled:
			if not it.settings.is_empty():
				reqs.append({"requestType": "SetInputSettings", "requestData": {"inputName": it.name, "inputSettings": it.settings, "overlay": true}})
			if not in_scene.has(it.name):
				reqs.append({"requestType": "CreateSceneItem", "requestData": {"sceneName": sp.scene, "sourceName": it.name, "sceneItemEnabled": true}})
	return {"requests": reqs}


## The transform of one item for SetSceneItemTransform. camera_size: {w, h} of the camera's picture when OBS knows it ({} = not yet).
## A camera of known size is cropped to the hole's shape and then stretched onto the hole (so the picture is cut, never squeezed); of unknown size it
## gets "scale to outer bounds" with cropToBounds on (OBS cuts what falls outside the hole, whatever the picture's shape).
static func transform_of(it: Dictionary, camera_size := {}) -> Dictionary:
	var r: Dictionary = it.rect
	var t := {"positionX": r.x, "positionY": r.y, "rotation": 0.0, "alignment": ALIGN_TOP_LEFT, "boundsType": it.bounds,
		"boundsWidth": r.w, "boundsHeight": r.h, "boundsAlignment": 0, "cropLeft": 0, "cropRight": 0, "cropTop": 0, "cropBottom": 0}
	if it.has("crop"):
		t["cropLeft"] = it.crop.left
		t["cropRight"] = it.crop.right
		t["cropTop"] = it.crop.top
		t["cropBottom"] = it.crop.bottom
	if it.key == "camera":
		var sw := float(camera_size.get("w", 0))
		var sh := float(camera_size.get("h", 0))
		if sw > 0.0 and sh > 0.0:
			t["boundsType"] = BOUNDS_STRETCH
			var hole: float = float(r.w) / float(r.h)
			if sw / sh > hole:
				var cut := int(round((sw - sh * hole) / 2.0))
				t["cropLeft"] = cut
				t["cropRight"] = cut
			else:
				var cut2 := int(round((sh - sw / hole) / 2.0))
				t["cropTop"] = cut2
				t["cropBottom"] = cut2
		else:
			t["cropToBounds"] = true
	return t


## The second write batch: place every item of ours that is in the scene (ids: sourceName -> sceneItemId) and switch it on or off.
static func fit_requests(sp: Dictionary, ids: Dictionary, camera_size := {}) -> Array:
	var reqs: Array = []
	for it in sp.items:
		if not ids.has(it.name):
			continue
		if it.enabled:
			reqs.append({"requestType": "SetSceneItemTransform", "requestData": {"sceneName": sp.scene, "sceneItemId": ids[it.name],
				"sceneItemTransform": transform_of(it, camera_size)}})
		reqs.append({"requestType": "SetSceneItemEnabled", "requestData": {"sceneName": sp.scene, "sceneItemId": ids[it.name], "sceneItemEnabled": it.enabled}})
	return reqs


## Puts the items in the order of the plan (game under camera under overlay under theme) without disturbing the player's: items is the scene's list
## as OBS gave it ([{sceneItemId, sceneItemIndex, sourceName}]); only the portal's own items are moved, and none when they are already in order.
static func order_requests(sp: Dictionary, items: Array) -> Array:
	var list: Array = items.duplicate()
	list.sort_custom(func(a, b): return int(a.sceneItemIndex) < int(b.sceneItemIndex))
	var want: Array = []
	for it in sp.items:
		for li in list:
			if li.sourceName == it.name:
				want.append(it.name)
				break
	var reqs: Array = []
	for _guard in want.size():
		var mine: Array = []
		for li in list:
			if want.has(li.sourceName):
				mine.append(li)
		var wrong := -1
		for i in want.size():
			if mine[i].sourceName != want[i]:
				wrong = i
				break
		if wrong < 0:
			break
		var target := -1
		var mover := -1
		for j in list.size():
			if list[j].sourceName == mine[wrong].sourceName:
				target = j
			if list[j].sourceName == want[wrong]:
				mover = j
		var moved: Dictionary = list.pop_at(mover)
		list.insert(target, moved)
		reqs.append({"requestType": "SetSceneItemIndex", "requestData": {"sceneName": sp.scene, "sceneItemId": int(moved.sceneItemId), "sceneItemIndex": target}})
	return reqs


## The value of the first window whose title says "Tetherwalk" among GetInputPropertiesListPropertyItems' items; "" when none does
static func pick_window(prop_items: Array) -> String:
	for p in prop_items:
		if p is Dictionary and str(p.get("itemName", "")).to_lower().contains(WINDOW_NEEDLE):
			return str(p.get("itemValue", ""))
	return ""


# ---- the run ----------------------------------------------------------------------------------------------------------------------------

## The cameras OBS can see: [{name, value}] (value goes in the input's device property). o: port, password, format, os.
## Reads an input of the camera kind (ours, else any); when OBS has none it makes a throw-away one, switched off, and removes it again.
static func list_cameras(o: Dictionary) -> Dictionary:
	var ws := ObsWs.new()
	var op: Dictionary = await ws.open(int(o.get("port", ObsPrefs.WS_PORT_DEFAULT)), str(o.get("password", "")))
	if not op.ok:
		return op
	var res := await _list_cameras_open(ws, o)
	ws.close()
	return res


static func _list_cameras_open(ws: ObsWs, o: Dictionary) -> Dictionary:
	var os_name: String = o.get("os", OS.get_name())
	var rd: Dictionary = await ws.batch([{"requestType": "GetInputKindList", "requestData": {"unversioned": true}}, {"requestType": "GetInputList"},
		{"requestType": "GetCurrentProgramScene"}])
	if not rd.ok:
		return _request_error(rd.results)
	var kinds: Array = rd.results[0].data.get("inputKinds", [])
	var cam := pick_kind(CAMERA_KINDS, os_name, kinds)
	if cam.is_empty():
		return ObsWs.fail("no_kind", "camera")
	var probe := ""
	var made := false
	var ours := input_name(str(o.get("format", "landscape")), "camera")
	for inp in rd.results[1].data.get("inputs", []):
		if inp.get("inputName", "") == PROBE_NAME: # ours, left there by a connection that dropped: used once more, then removed
			made = true
		elif inp.get("inputKind", "") == cam.kind and (probe == "" or inp.get("inputName", "") == ours):
			probe = str(inp.inputName)
	if probe == "" and made:
		probe = PROBE_NAME
	if probe == "":
		var scene := str(rd.results[2].data.get("currentProgramSceneName", rd.results[2].data.get("sceneName", "")))
		var mk: Dictionary = await ws.request("CreateInput", {"sceneName": scene, "inputName": PROBE_NAME, "inputKind": cam.kind, "inputSettings": {}, "sceneItemEnabled": false})
		if not mk.ok:
			return _request_error([mk])
		probe = PROBE_NAME
		made = true
	var pl: Dictionary = await ws.request("GetInputPropertiesListPropertyItems", {"inputName": probe, "propertyName": cam.device_prop})
	if made:
		await ws.request("RemoveInput", {"inputName": PROBE_NAME})
	if not pl.ok:
		return _request_error([pl])
	var devices: Array = []
	for p in pl.data.get("propertyItems", []):
		if p is Dictionary and str(p.get("itemValue", "")) != "":
			devices.append({"name": str(p.get("itemName", p.itemValue)), "value": str(p.itemValue)})
	return {"ok": true, "devices": devices, "kind": cam.kind}


# Turns a failed request's result into the error the page words
static func _request_error(results: Array) -> Dictionary:
	for r in results:
		if not r.ok:
			if r.code == 0:
				return ObsWs.fail("closed" if r.comment == "closed" else "timeout")
			return ObsWs.fail("request", "%s|%d|%s" % [r.type, r.code, r.comment])
	return ObsWs.fail("request", "?")


## Prepare OBS. o: port, password, format, screen, mirror, preset, camera_device, theme_url, prefs (ObsPrefs, for the overlay's address), os.
## Returns {ok: true, scene, created: [names], updated: [names], notes: [codes]} or {ok: false, error, detail}.
static func prepare(o: Dictionary) -> Dictionary:
	var ws := ObsWs.new()
	var op: Dictionary = await ws.open(int(o.get("port", ObsPrefs.WS_PORT_DEFAULT)), str(o.get("password", "")))
	if not op.ok:
		return op
	var res := await _prepare_open(ws, o)
	ws.close()
	return res


static func _prepare_open(ws: ObsWs, o: Dictionary) -> Dictionary:
	var format: String = o.get("format", "landscape")
	var scene := scene_name(format)
	# 1. what OBS has now
	var rd: Dictionary = await ws.batch([{"requestType": "GetVideoSettings"}, {"requestType": "GetInputKindList", "requestData": {"unversioned": true}},
		{"requestType": "GetSceneList"}, {"requestType": "GetInputList"}])
	if not rd.ok:
		return _request_error(rd.results)
	var canvas := {"w": int(rd.results[0].data.get("baseWidth", 0)), "h": int(rd.results[0].data.get("baseHeight", 0))}
	var scene_exists := false
	for s in rd.results[2].data.get("scenes", []):
		if s.get("sceneName", "") == scene:
			scene_exists = true
	var inputs := {}
	for inp in rd.results[3].data.get("inputs", []):
		inputs[str(inp.get("inputName", ""))] = str(inp.get("unversionedInputKind", inp.get("inputKind", "")))
	var items_before: Array = []
	if scene_exists:
		var gi: Dictionary = await ws.request("GetSceneItemList", {"sceneName": scene})
		if not gi.ok:
			return _request_error([gi])
		items_before = gi.data.get("sceneItems", [])
	var in_scene := {}
	for it in items_before:
		in_scene[str(it.get("sourceName", ""))] = int(it.get("sceneItemId", 0))
	# 2. the plan
	var has_cam: bool = str(o.get("camera_device", "")) != ""
	var prefs: ObsPrefs = o.prefs
	var preset: String = o.get("preset", "side")
	var sp := spec({"format": format, "screen": prefs.value("screen"), "mirror": prefs.value("mirror") == true, "preset": preset, "os": o.get("os", OS.get_name()),
		"kinds": rd.results[1].data.get("inputKinds", []), "canvas": canvas, "overlay_url": overlay_url(prefs, format, preset, has_cam),
		"theme_url": str(o.get("theme_url", "")), "camera_device": str(o.get("camera_device", "")),
		"picks": prefs.picks(), "pick_urls": prefs.pick_urls()})
	if not sp.ok:
		return ObsWs.fail(sp.error, sp.detail)
	var cr := create_requests(sp, {"scene_exists": scene_exists, "inputs": inputs, "scene_items": in_scene})
	if cr.has("error"):
		return ObsWs.fail(cr.error, cr.detail)
	var created: Array = []
	var updated: Array = []
	for r in cr.requests:
		if r.requestType == "CreateInput":
			created.append(r.requestData.inputName)
		elif r.requestType == "CreateScene":
			created.append(r.requestData.sceneName)
		elif r.requestType == "SetInputSettings":
			updated.append(r.requestData.inputName)
	# 3. write
	if not cr.requests.is_empty():
		var wr: Dictionary = await ws.batch(cr.requests, true)
		if not wr.ok:
			return _request_error(wr.results)
	var notes: Array = []
	# 3b. the game window: only when the capture has none yet (a window the player picked stays)
	var game: Dictionary = sp.items[0]
	var gs: Dictionary = await ws.request("GetInputSettings", {"inputName": game.name})
	if gs.ok and str(gs.data.get("inputSettings", {}).get(game.window_prop, "")) == "":
		var pl: Dictionary = await ws.request("GetInputPropertiesListPropertyItems", {"inputName": game.name, "propertyName": game.window_prop})
		var win := pick_window(pl.data.get("propertyItems", [])) if pl.ok else ""
		if win != "":
			var sw: Dictionary = await ws.request("SetInputSettings", {"inputName": game.name, "inputSettings": {game.window_prop: win}, "overlay": true})
			if not sw.ok:
				return _request_error([sw])
		else:
			notes.append("window")
	# 4. place
	var gi2: Dictionary = await ws.request("GetSceneItemList", {"sceneName": scene})
	if not gi2.ok:
		return _request_error([gi2])
	var after: Array = gi2.data.get("sceneItems", [])
	var ids := {}
	for it in after:
		ids[str(it.get("sourceName", ""))] = int(it.get("sceneItemId", 0))
	var cam_size := {}
	var cam_name := input_name(format, "camera")
	if has_cam and ids.has(cam_name):
		var tr: Dictionary = await ws.request("GetSceneItemTransform", {"sceneName": scene, "sceneItemId": ids[cam_name]})
		if tr.ok:
			var t: Dictionary = tr.data.get("sceneItemTransform", {})
			if float(t.get("sourceWidth", 0)) > 0.0 and float(t.get("sourceHeight", 0)) > 0.0:
				cam_size = {"w": float(t.sourceWidth), "h": float(t.sourceHeight)}
		if cam_size.is_empty():
			notes.append("camera_size")
	for side in sp.placement.no_room:
		notes.append("no_room_" + side)
	var fit := fit_requests(sp, ids, cam_size)
	var ord := order_requests(sp, after)
	var all: Array = fit + ord
	if not all.is_empty():
		var fr: Dictionary = await ws.batch(all)
		if not fr.ok:
			return _request_error(fr.results)
	return {"ok": true, "scene": scene, "created": created, "updated": updated, "notes": notes, "canvas_scale": sp.scale}
