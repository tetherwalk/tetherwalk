# SPDX-License-Identifier: GPL-3.0-or-later

## The [ui] section of portal.cfg (docs/settings.md "Interface look"): the theme and the
## other look-and-feel preferences of the redesign. Static, like Lang: load_from reads the cfg once at start, the setters write it and
## save it atomically. The theme resolves "system" through the OS (DisplayServer dark-mode API: desktop and Android); an unsupported
## system falls back to dark. COOP_UI_THEME (system, dark, light) and COOP_UI_CONTRAST (standard, high) pin the look for the headless
## checks and the screenshots (the settings page has no command line to pass them).
extends RefCounted

const Lang := preload("res://lang.gd")
const Seats := preload("res://seats.gd")

const THEMES: Array[String] = ["system", "dark", "light"]
const CONTRASTS: Array[String] = ["standard", "high",]
const DENSITIES: Array[String] = ["comfortable", "compact",]
# Style (brand): modern = Atkinson Hyperlegible Next for every text, pixel = Atkinson with the pixel face on the
# wordmark and the two display sizes (the portal's look until now), full = the pixel face for every text. The key was "font" ("clean", "pixel") before.
const STYLES: Array[String] = ["modern", "pixel", "full",]
const DATE_FORMATS: Array[String] = ["locale", "iso",]
const BACKGROUNDS: Array[String] = ["animated", "still", "off"] # the portal's pixel-art background (backdrop.gd)
const LEVELS: Array[String] = ["basic", "advanced"]
const TEXT_SCALES: Array[int] = [90, 100, 110, 120, 130]
const TOAST_MIN := 2
const TOAST_MAX := 8
const TOAST_DEFAULT := 3

# The cfg and its file belong to a seat (Seats.cur): the shell runs two seats in one process, and each reads and saves its own file.
# A single window has one seat, so these behave as plain statics there.
static var _cfgs := {}
static var _paths := {}
static var cfg: ConfigFile:
	get:
		return _cfgs.get(Seats.cur())
	set(v):
		_cfgs[Seats.cur()] = v
static var path: String:
	get:
		return _paths.get(Seats.cur(), "")
	set(v):
		_paths[Seats.cur()] = v
static var rebuild: Callable # set by attach: re-colours the shared Theme in place (UITheme.rebuild)
static var _watcher: Node
static var _probe_done := false


## Reads the stored values (a missing cfg gives the defaults). Called by main.gd before the theme is built.
static func load_from(c: ConfigFile, config_path := "") -> void:
	cfg = c
	path = config_path


static func _read(key: String, def: Variant) -> Variant:
	if cfg == null:
		return def
	return cfg.get_value("ui", key, def)


static func _pick(v: Variant, allowed: Array, def: String) -> String:
	var s := str(v)
	return s if s in allowed else def


static func _write(key: String, value: Variant) -> void:
	write_in("ui", key, value)


## Any section of the device's cfg ([portal], [video], [audio], [achievements] keep their small prefs through the same two calls)
static func read_in(section: String, key: String, def: Variant) -> Variant:
	if cfg == null:
		return def
	return cfg.get_value(section, key, def)


static func write_in(section: String, key: String, value: Variant) -> void:
	if cfg == null:
		return
	cfg.set_value(section, key, value)
	if path != "":
		preload("res://portal.gd").save_cfg(cfg, path)


# ---- the theme ----------------------------------------------------------------------------------------------------------------

## The stored choice (the test hook wins): system, dark or light
static func theme() -> String:
	var env := OS.get_environment("COOP_UI_THEME")
	if env in THEMES:
		return env
	return _pick(_read("theme", "system"), THEMES, "system")


static func contrast() -> String:
	var env := OS.get_environment("COOP_UI_CONTRAST")
	if env in CONTRASTS:
		return env
	return _pick(_read("contrast", "standard"), CONTRASTS, "standard")


static func high_contrast() -> bool:
	return contrast() == "high"


## True when the OS says it is in dark mode; dark too where the OS has no such setting
static func system_dark() -> bool:
	if DisplayServer.is_dark_mode_supported():
		return DisplayServer.is_dark_mode()
	return true


## What the theme draws: true = the dark palette
static func is_dark() -> bool:
	match theme():
		"light":
			return false
		"dark":
			return true
	return system_dark()


static func choose_theme(id: String) -> void:
	_write("theme", id if id in THEMES else "system")
	apply()


static func set_contrast(id: String) -> void:
	_write("contrast", id if id in CONTRASTS else "standard")
	apply()


## Re-colours the shared Theme in place and the window's clear colour; every control restyles at once, no screen restart.
static func apply() -> void:
	if rebuild.is_valid():
		rebuild.call()


static func theme_label(id: String) -> String:
	match id:
		"dark":
			return Lang.t("Dark theme")
		"light":
			return Lang.t("Light theme")
	return Lang.t("System")


# ---- the other preferences ----------------------------------------------------------------------------------------------------

static func text_scale() -> int:
	var v := int(_read("text_scale", 100))
	return v if v in TEXT_SCALES else 100


static func density() -> String:
	return _pick(_read("density", "comfortable"), DENSITIES, "comfortable")


## The look of the type: "modern", "pixel" (the default) or "full". A cfg saved before the Style setting keeps its look: font clean -> pixel,
## font pixel -> full.
static func style() -> String:
	var env := OS.get_environment("COOP_UI_STYLE") # the test hook (headless checks and the screenshots) wins
	if env in STYLES:
		return env
	var legacy := {"clean": "pixel", "pixel": "full"}
	return _pick(_read("style", legacy.get(str(_read("font", "")), "pixel")), STYLES, "pixel")


## The reading face: "clean" (Atkinson for every text token) or "pixel" (the pixel face for every token: the Full pixel style)
static func font() -> String:
	return "pixel" if style() == "full" else "clean"


## True when the wordmark and the display sizes use the pixel face (the Pixel and Full pixel styles)
static func pixel_titles() -> bool:
	return style() != "modern"


static func style_label(id: String) -> String:
	if id == "pixel":
		return Lang.t("Pixel")
	return Lang.t("Modern") if id == "modern" else Lang.t("Full pixel")


static func date_format() -> String:
	return _pick(_read("date_format", "locale"), DATE_FORMATS, "locale")


static func reduce_motion() -> bool:
	return _read("reduce_motion", false) == true


## The background the player picked: animated (the default), one still frame, or none. Reduce motion and high contrast show the still
## frame while it says animated (backdrop.gd), so a player who asked for less movement never gets any.
static func background() -> String:
	return _pick(_read("background", "animated"), BACKGROUNDS, "animated")


static func toast_secs() -> int:
	return clampi(int(_read("toast_secs", TOAST_DEFAULT)), TOAST_MIN, TOAST_MAX)


## A date and time as the lists show them, on the player's own clock: the locale's order (day first or month first, as the language
## reads it) or ISO 8601
static func format_date(unix: int) -> String:
	var d := Time.get_datetime_dict_from_unix_time(unix + int(Time.get_time_zone_from_system().get("bias", 0)) * 60)
	var hm := "%02d:%02d" % [d.hour, d.minute]
	if date_format() == "iso":
		return "%04d-%02d-%02d %s" % [d.year, d.month, d.day, hm]
	match Lang.code:
		"en":
			return "%02d/%02d/%04d %s" % [d.month, d.day, d.year, hm]
		"ko": # year first
			return "%04d.%02d.%02d %s" % [d.year, d.month, d.day, hm]
	return "%02d/%02d/%04d %s" % [d.day, d.month, d.year, hm]


## [portal] confirm_quit: ask before leaving a game
static func confirm_quit() -> bool:
	return not is_same(read_in("portal", "confirm_quit", true), false)


## [ui] hide_codes: cover codes, QR codes, addresses and the Wi-Fi on screen (code_cover.gd); this device only
static func hide_codes() -> bool:
	return _read("hide_codes", false) == true


## [portal] online_rooms: the lobby offers the online rooms (Create a room, the code and Join). Off unless the player turns it on
static func online_rooms() -> bool:
	return is_same(read_in("portal", "online_rooms", false), true)


## [portal] clipboard_code: the Join row offers a room code found on the clipboard
static func clipboard_code() -> bool:
	return not is_same(read_in("portal", "clipboard_code", true), false)


## [achievements] toasts: the notice when an achievement is earned (the record is kept either way)
static func achievement_toasts() -> bool:
	return not is_same(read_in("achievements", "toasts", true), false)


# ---- the rows of the settings pages  ---------------------------------------------------------------------------------------
# The same entry format as the other prefs catalogs, so settings_screen.gd's _pref_rows draws them; the id is the key set_value takes.
# Theme, contrast, font and UI size keep their hand-built rows.

static func rows(ids: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in _all_rows():
		if e.id in ids:
			out.append(e)
	return out


static func _all_rows() -> Array[Dictionary]:
	var profiles: Array = [["", "None"]]
	for p in preload("res://profiles.gd").LIST:
		if not p.get("cheats", false):
			profiles.append([str(p.id), str(p.name)])
	return [
		{"id": "density", "kind": "choice", "default": "comfortable", "label": "Spacing", "desc": "Compact fits more on a small screen.",
			"values": [["comfortable", "Comfortable"], ["compact", "Compact"]]},
		{"id": "date_format", "kind": "choice", "default": "locale", "label": "Date format", "desc": "How the save lists write a date.",
			"values": [["locale", "Language's own"], ["iso", "ISO (2026-11-11)"]]},
		{"id": "reduce_motion", "kind": "bool", "default": false, "label": "Reduce motion", "desc": "No sliding or fading between screens."},
		{"id": "background", "kind": "choice", "default": "animated", "label": "Background", "desc": "The pixel picture behind the menus.",
			"values": [["animated", "Animated"], ["still", "Still"], ["off", "Off"]]},
		{"id": "toast_secs", "kind": "range", "default": TOAST_DEFAULT, "min": TOAST_MIN, "max": TOAST_MAX, "step": 1, "unit": " s", "label": "How long a notice stays"},
		{"id": "confirm_quit", "kind": "bool", "default": true, "label": "Ask before leaving a game"},
		{"id": "hide_codes", "kind": "bool", "default": false, "label": "Hide codes on screen", "desc": "For streaming or screen sharing: dots instead of room codes, QR codes, addresses and the Wi-Fi name and password, with a Show button. The game picture is not touched."},
		{"id": "online_rooms", "kind": "bool", "default": false, "label": "Play over the internet", "desc": "Create or join a room with a code, through a game server. Experimental: off unless you turn it on."},
		{"id": "clipboard_code", "kind": "bool", "default": true, "label": "Offer a room code from the clipboard", "desc": "Join with a code fills in the code or the invitation you copied. You still press Join."},
		{"id": "achievement_toasts", "kind": "bool", "default": true, "label": "Achievement notices", "desc": "The record is kept either way."},
		{"id": "default_profile", "kind": "choice", "default": "", "label": "Starting settings of a new game", "values": profiles},
	]


static func get_value(id: String) -> Variant:
	match id:
		"density":
			return density()
		"date_format":
			return date_format()
		"reduce_motion":
			return reduce_motion()
		"background":
			return background()
		"toast_secs":
			return toast_secs()
		"confirm_quit":
			return confirm_quit()
		"hide_codes":
			return hide_codes()
		"online_rooms":
			return online_rooms()
		"clipboard_code":
			return clipboard_code()
		"achievement_toasts":
			return achievement_toasts()
		"default_profile":
			return default_profile()
	return null


## [portal] default_profile: the profile a new game starts with (the setup assistant's last step writes the same key)
static func default_profile() -> String:
	return str(read_in("portal", "default_profile", ""))


static func _old_level(v: Variant) -> Variant:
	return LEVELS[1] if str(v) == "expert" else v


static func settings_level() -> String:
	return _pick(_old_level(_read("settings_level", "basic")), LEVELS, "basic")


static func set_value(key: String, value: Variant) -> void:
	match key:
		"confirm_quit":
			write_in("portal", key, value != false)
			return
		"online_rooms":
			write_in("portal", key, is_same(value, true))
			return
		"clipboard_code":
			write_in("portal", key, value != false)
			return
		"achievement_toasts":
			write_in("achievements", "toasts", value != false)
			return
		"default_profile":
			write_in("portal", key, str(value) if str(value) in _profile_ids() else "")
			return
		"text_scale":
			value = int(value) if int(value) in TEXT_SCALES else 100
		"density":
			value = _pick(value, DENSITIES, "comfortable")
		"style":
			value = _pick(value, STYLES, "pixel")
		"date_format":
			value = _pick(value, DATE_FORMATS, "locale")
		"reduce_motion":
			value = value == true
		"hide_codes":
			_write(key, value == true)
			load("res://code_cover.gd").refresh_all()
			return
		"background":
			value = _pick(value, BACKGROUNDS, "animated")
		"toast_secs":
			value = clampi(int(value), TOAST_MIN, TOAST_MAX)
		"settings_level":
			value = _pick(_old_level(value), LEVELS, "basic")
		_:
			return
	_write(key, value)
	if key == "style" or key == "density":
		apply() # the reading font and the spacing change live: the shared Theme is refilled in place


# ---- following the system -----------------------------------------------------------------------------------------------------

## Once at start: remember the cfg, wire the rebuild, and follow the OS. The system's change callback fires where the platform has
## one; a re-read on NOTIFICATION_APPLICATION_FOCUS_IN covers Android coming back from the system settings. The device probe (spec
## (c), "Theme setting and System") is one line in the crash breadcrumb: what the OS says at start, readable from a bug report.
static func attach(host: Node, c: ConfigFile, config_path: String, rebuild_cb: Callable) -> void:
	load_from(c, config_path)
	rebuild = rebuild_cb
	_last_dark = system_dark()
	if not _probe_done:
		_probe_done = true
		var CrashLog := preload("res://crash_log.gd")
		CrashLog.note("ui", "system theme probe: supported=%s dark=%s theme=%s os=%s" % [
				DisplayServer.is_dark_mode_supported(), DisplayServer.is_dark_mode() if DisplayServer.is_dark_mode_supported() else "n/a",
				theme(), OS.get_name()])
	if _watcher != null and is_instance_valid(_watcher):
		return
	_watcher = Watcher.new()
	host.add_child(_watcher)
	if DisplayServer.is_dark_mode_supported():
		DisplayServer.set_system_theme_change_callback(_on_system_change)


static var _last_dark := true

static func _on_system_change() -> void:
	_refresh_system()


# Applies the look again when the OS flipped and the stored theme is "system"
static func _refresh_system() -> void:
	var now := system_dark()
	if now != _last_dark:
		_last_dark = now
		if theme() == "system":
			apply()


class Watcher extends Node:
	func _notification(what: int) -> void:
		if what == NOTIFICATION_APPLICATION_FOCUS_IN:
			var P := preload("res://ui_prefs.gd")
			P._refresh_system()


static func _profile_ids() -> Array:
	var ids: Array = []
	for e in _all_rows():
		if e.id == "default_profile":
			for pair in e.values:
				ids.append(pair[0])
	return ids
