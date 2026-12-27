# SPDX-License-Identifier: GPL-3.0-or-later

extends Node

const ObsPrefs := preload("res://obs_prefs.gd")
const ObsThemes := preload("res://obs_themes.gd")
const ObsServer := preload("res://obs_server.gd")
const ObsAssets := preload("res://obs_assets.gd")
const ObsState := preload("res://obs_state.gd")
const BetaScope := preload("res://beta_scope.gd")
const ObsImport := preload("res://obs_import.gd")
const ObsSetup := preload("res://obs_setup.gd")

signal changed # the switch, the port or the server state changed (the Settings page redraws)
signal data_wanted(on: bool) # main.gd resends the extras call so the game starts (or stops) producing the snapshot

static var instance: Node = null
# Test seam, as gamepad.gd's: pretend this device is an Android phone
static var force_android := false

var prefs := ObsPrefs.new()
var server := ObsServer.new()
var status := {}
var code_of := Callable() # main.gd's: (room) -> the code that invites into it now (screens/game_flow.gd _code_of)
var icons := {} # species -> PNG bytes of its party icon, decoded from what the game read in the player's own ROM; memory only
var assets := ObsAssets.new() # the pixel styles' font, badges and Gym Leaders from the player's ROM (x.ob.as); memory only
var tints := {} # species -> "#rrggbb", the slot colour taken from the same icon
var last_ach := {} # the newest unlock of the achievements store (main.gd keeps it): the feed carries it when the streamer asked
var guide_revealed := {} # the route guide entries the player revealed in the portal (main.gd, shared): the card shows only those
var art_dir := ObsPrefs.ART_DIR # the streamer's own pictures (logo.png, art1.png, art2.png); none is shipped
var skin_dir := ObsPrefs.SKIN_DIR # the streamer's own skins (<name>/skin.css and PNG files); none of these is shipped (the built-in skins are in obs.css)
var shell_open := Callable() # test seam: (path) -> int, instead of OS.shell_open
var cfg: ConfigFile = null
var config_path := ""
var last_error := OK
# "Prepare OBS". The WebSocket password is a secret and nothing in portal.cfg is one, so it is kept in memory only: it is gone when the
# portal closes. `cameras` is what the last "Find cameras" returned ([{name, value}]); `setup_busy` is true while a run is talking to OBS.
var ws_password := ""
var cameras: Array = []
var setup_busy := false
var setup_os := "" # test seam: pretend to be this OS ("Windows", "Linux", "macOS"); "" = the real one
var panel := false # the streamer panel is on: it reads feed without the server


func _init() -> void:
	instance = self


## The OBS view exists on desktop only: its server listens on the loopback (nothing outside the phone can read it) and OBS has no Android build.
## Where it is not available the saved switch is ignored, not erased (the config stays portable), the server never starts and Settings has no OBS page.
static func available() -> bool:
	return not (force_android or OS.has_feature("android"))


## cfg: the portal's config (main.gd's); path: where it is saved. Starts the server when the saved switch is on.
func setup(c: ConfigFile, path: String) -> void:
	cfg = c
	config_path = path
	prefs.load_from(cfg)
	server.feed_provider = feed
	server.icon_provider = func(sp: int) -> PackedByteArray: return icons.get(sp, PackedByteArray())
	server.art_provider = art_png
	server.skin_provider = skin_file
	server.assets = assets
	server.pl_prefs = prefs
	server.pokelink = prefs.pokelink and BetaScope.pokelink_offered() # a switch saved before the release stays off
	server.local_theme = prefs.local_theme
	if prefs.enabled and available():
		_start()


func feed() -> Dictionary:
	var st := status
	if code_of.is_valid() and st.has("room"): # after "Remove player" the room keeps its own code and invites by a new one
		st = st.duplicate()
		st["room"] = code_of.call(str(st.room))
	return ObsState.build(st, prefs, icons.keys(), tints, art_list(), guide_revealed, assets.info(), last_ach)


## The pictures the streamer put in art_dir, by their fixed names (ObsPrefs.ART); a file the server would refuse is not listed
func art_list() -> Array:
	var out: Array = []
	for a in ObsPrefs.ART:
		if _art_file(a) != null:
			out.append(a)
	return out


## One of the streamer's pictures: only a known name, only a PNG (its signature), never larger than ART_MAX; empty otherwise
func art_png(name: String) -> PackedByteArray:
	var f := _art_file(name)
	return f.get_buffer(f.get_length()) if f != null else PackedByteArray()


func _art_file(name: String) -> FileAccess:
	if not ObsPrefs.ART.has(name):
		return null
	var f := FileAccess.open(art_dir.path_join(name + ".png"), FileAccess.READ)
	if f == null or f.get_length() < 8 or f.get_length() > ObsPrefs.ART_MAX or f.get_buffer(8) != PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10]):
		return null
	f.seek(0)
	return f


## One file of a streamer's skin, for /skin/<name>/<file>. Empty (a 404) unless: the name and the file name are valid, skin.css is at most
## SKIN_CSS_MAX, a PNG is at most SKIN_PNG_MAX bytes with the PNG signature and is among the first SKIN_PNG_COUNT PNG files of the folder
## (by name). Nothing else is ever served from the folder: no script, no other type, no sub-folder.
func skin_file(name: String, file: String) -> PackedByteArray:
	if not (ObsPrefs.skin_name_ok(name) and ObsPrefs.skin_file_ok(file)):
		return PackedByteArray()
	var dir := skin_dir.path_join(name)
	var f: FileAccess = null
	if file == "skin.css":
		f = FileAccess.open(dir.path_join(file), FileAccess.READ)
		if f == null or f.get_length() < 1 or f.get_length() > ObsPrefs.SKIN_CSS_MAX:
			return PackedByteArray()
	else:
		if not skin_pngs(name).has(file):
			return PackedByteArray()
		f = FileAccess.open(dir.path_join(file), FileAccess.READ)
		if f == null or f.get_length() < 8 or f.get_length() > ObsPrefs.SKIN_PNG_MAX or f.get_buffer(8) != PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10]):
			return PackedByteArray()
		f.seek(0)
	return f.get_buffer(f.get_length())


## The PNG files of a skin that may be served: valid names only, sorted, the first SKIN_PNG_COUNT
func skin_pngs(name: String) -> Array:
	var out: Array = []
	if not ObsPrefs.skin_name_ok(name) or not DirAccess.dir_exists_absolute(skin_dir.path_join(name)):
		return out
	for fn in DirAccess.get_files_at(skin_dir.path_join(name)):
		if fn.ends_with(".png") and ObsPrefs.skin_file_ok(fn):
			out.append(fn)
	out.sort()
	return out.slice(0, ObsPrefs.SKIN_PNG_COUNT)


## The streamer's own skins found on disk: a valid folder name holding a skin.css or a frame picture that would be served; sorted, at most SKIN_MAX_LISTED
func skin_list() -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(skin_dir):
		return out # nothing to list (and no engine error for a folder the streamer never made)
	for d in DirAccess.get_directories_at(skin_dir):
		if ObsPrefs.skin_name_ok(d) and not ObsPrefs.SKINS.has(d) and not (skin_file(d, "skin.css").is_empty() and skin_file(d, ObsPrefs.FRAME_FILE).is_empty()
				and skin_file(d, ObsPrefs.FRAME_FILE_VERTICAL).is_empty()):
			out.append(d)
	out.sort()
	return out.slice(0, ObsPrefs.SKIN_MAX_LISTED)


func is_on() -> bool:
	return server.running()


## True while the game should produce the OBS snapshot (lua `ob`): while the server runs, or while the streamer panel (
## stream_panel.gd) is on. The panel needs no server, so it holds on Android too; it asks the partner nothing the OBS view does not.
func wants_data() -> bool:
	return server.running() or panel


## The streamer panel's switch (main.gd sets it from stream_prefs.gd): the game's snapshot is wanted while it is on
func set_panel(on: bool) -> void:
	if on == panel:
		return
	var was := wants_data()
	panel = on
	if wants_data() != was:
		data_wanted.emit(wants_data())


func on_status(st: Dictionary) -> void:
	ObsState.take_icons(st, icons, tints)
	assets.take(st)
	status = st


func game_left() -> void:
	status = {}
	icons.clear() # the next game may be another ROM
	tints.clear()
	assets.clear()


func set_enabled(on: bool) -> void:
	if on and not available():
		return # nothing to switch on here; the saved value stays as it was
	prefs.enabled = on
	if on:
		_start()
	else:
		_stop()
	_save()
	changed.emit()


## Pokélink themes: the server also answers a Pokélink v2 browser source's WebSocket. Off by default; turning it off closes every
## socket. gives it a switch on the OBS page.
func set_pokelink(on: bool) -> void:
	prefs.pokelink = on
	server.set_pokelink(on)
	_save()
	changed.emit()


## The "local theme" switch: the "null" origin of a theme opened from a file may open the Pokélink socket. Off by default.
func set_local_theme(on: bool) -> void:
	prefs.local_theme = on
	server.set_local_theme(on)
	_save()
	changed.emit()


func set_port(p: int) -> void:
	prefs.port = ObsPrefs.clean_port(p)
	if server.running():
		_start() # move to the new port
	_save()
	changed.emit()


func set_value(id: String, v: Variant) -> void:
	prefs.set_value(id, v)
	_save()
	changed.emit()


## The skin choice (a built-in preset or the name of one of the streamer's own skins): saves it and redraws the Settings page
func set_skin(name: String) -> void:
	prefs.set_skin(name)
	_save()
	changed.emit()


## "Import a theme...": a.zip, a folder or a.png at `path` becomes a skin folder (obs_import.gd) and is selected. Returns the
## import's result ({ok, name} or {ok: false, code, args}); a refused theme writes nothing and changes nothing.
func import_theme(path: String) -> Dictionary:
	var r := ObsImport.import_path(path, skin_dir)
	if r.ok:
		set_skin(r.name)
	return r


## The words for an import result (the Settings page shows them in a notice): the success line or the reason it was refused
static func import_message(r: Dictionary) -> String:
	var L := ObsPrefs.labels()
	if r.ok:
		return L.import_done % r.name
	var key: String = "import_err_" + str(r.code)
	var line: String = L[key] if L.has(key) else L.import_err_write
	if line.contains("%"):
		line = line % r.get("args", [])
	return L.import_refused % line


## "Open the themes folder": made if it is not there yet, then opened in the system's file manager (the streamer pressed the button)
func open_themes_folder() -> int:
	var dir := ProjectSettings.globalize_path(skin_dir)
	DirAccess.make_dir_recursive_absolute(dir)
	return shell_open.call(dir) if shell_open.is_valid() else OS.shell_open(dir)


## The "Prepare OBS" fields. All but the password are saved; the page redraws only for the ones that change its rows.
func set_ws_port(p: int) -> void:
	prefs.ws_port = ObsPrefs.clean_ws_port(p)
	_save()


func set_camera(device: String, shown: String) -> void:
	prefs.cam_device = ObsPrefs.clean_line(device, 400)
	prefs.cam_name = ObsPrefs.clean_line(shown, 120) if prefs.cam_device != "" else ""
	_save()
	changed.emit()


func set_setup_format(f: String) -> void:
	prefs.setup_format = f if f == ObsPrefs.FORMAT_VERTICAL else ObsPrefs.FORMAT_DEFAULT
	_save()
	changed.emit()


## The mix of the stream view: a theme ("" = our own team) for "me" or "partner"
func set_theme(side: String, id: String) -> void:
	var v := id if ObsThemes.offered(id) else ""
	if side == "me":
		prefs.theme_me = v
	else:
		prefs.theme_partner = v
	_save()
	changed.emit()


## False when the address cannot be used: the stored one stays. An empty text takes the theme away.
func set_theme_url(u: String) -> bool:
	var clean := ObsPrefs.clean_theme_url(u)
	if clean == "" and u.strip_edges() != "":
		return false
	var pl := ObsPrefs.pokelink_theme_of(clean) # a Pokelink theme goes into the slots, never over the whole canvas
	if pl != "":
		if not ObsThemes.offered(pl):
			return false
		prefs.theme_me = pl
		prefs.theme_partner = pl
		clean = ""
	prefs.theme_url = clean
	_save()
	return true


func _setup_options() -> Dictionary:
	var o := {"port": prefs.ws_port, "password": ws_password, "format": prefs.setup_format, "preset": prefs.value("cam") if prefs.value("cam") != "off" else ObsPrefs.CAM_DEFAULT,
		"camera_device": prefs.cam_device, "theme_url": prefs.theme_url, "prefs": prefs}
	if setup_os != "":
		o["os"] = setup_os
	return o


## "Find cameras": asks OBS which cameras it sees (a coroutine; `await` it). Keeps the list for the page.
func find_cameras() -> Dictionary:
	if setup_busy:
		return {"ok": false, "error": "busy"}
	setup_busy = true
	var r: Dictionary = await ObsSetup.list_cameras(_setup_options())
	setup_busy = false
	if r.ok:
		cameras = r.devices
	changed.emit()
	return r


## "Prepare OBS" (a coroutine; `await` it): makes or updates the scene through obs-websocket. Returns obs_setup.gd's result.
func prepare_obs() -> Dictionary:
	if setup_busy:
		return {"ok": false, "error": "busy"}
	setup_busy = true
	var r: Dictionary = await ObsSetup.prepare(_setup_options())
	setup_busy = false
	changed.emit()
	return r


## The words for a "Prepare OBS" result: {title, body}
static func setup_message(r: Dictionary) -> Dictionary:
	var L := ObsPrefs.labels()
	if r.get("ok", false):
		var none: String = L.auto_none
		var body: String = L.auto_done % [r.scene, ", ".join(r.created) if not r.created.is_empty() else none, ", ".join(r.updated) if not r.updated.is_empty() else none]
		for n in r.get("notes", []):
			if L.has("auto_note_" + str(n)):
				body += "\n\n" + L["auto_note_" + str(n)]
		body += "\n\n" + L.auto_note_next
		return {"title": L.auto_done_title, "body": body}
	var code := str(r.get("error", ""))
	var detail := str(r.get("detail", ""))
	var line: String
	match code:
		"canvas":
			var parts := detail.split("|")
			line = L.auto_err_canvas % [parts[0], parts[1] if parts.size() > 1 else ""]
		"no_kind":
			line = L.auto_err_no_kind_camera if detail == "camera" else L.auto_err_no_kind_game
		"name_taken":
			line = L.auto_err_name_taken % detail
		"request":
			var q := detail.split("|", true, 2)
			line = L.auto_err_request % [q[0], q[1] if q.size() > 1 else "", q[2] if q.size() > 2 else ""]
		_:
			line = L["auto_err_" + code] if L.has("auto_err_" + code) else L.auto_err_closed
	return {"title": L.auto_err_title, "body": line}


func set_text(id: String, v: String) -> void:
	if id == "name_me":
		prefs.name_me = ObsPrefs.clean_name(v)
	elif id == "name_partner":
		prefs.name_partner = ObsPrefs.clean_name(v)
	_save()
	changed.emit()


func _start() -> void:
	last_error = server.start(prefs.port)
	if last_error != OK:
		prefs.enabled = false # a failed start is not "on": the page says why
	data_wanted.emit(wants_data())


func _stop() -> void:
	server.stop()
	last_error = OK
	data_wanted.emit(wants_data())


func _save() -> void:
	if cfg == null:
		return
	prefs.save_to(cfg)
	if config_path != "":
		preload("res://portal.gd").save_cfg(cfg, config_path) # atomic: a crash never leaves it half-written


func _process(_dt: float) -> void:
	server.poll()


func _exit_tree() -> void:
	server.stop()
	if instance == self:
		instance = null
