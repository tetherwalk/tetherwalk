# SPDX-License-Identifier: GPL-3.0-or-later

## The portal's language. One string table per language in res://lang/<code>.json, keyed by
## the English text: `Lang.t("Create a room")` returns the text in the chosen language and the English itself when the language is
## English or the table has no entry (a gap shows in English; the checks make sure there is none). Format placeholders (%s, %d)
## stay in the strings: `Lang.t("Joined %s") % name`. The OBS page's labels travel in the feed already translated (obs_state.gd).
## Which language: the setting ([portal] language in the cfg: "auto" or a code), else the system's, else English.
extends RefCounted

const CODES: Array[String] = ["en", "es", "fr", "de", "it", "ru", "pt", "pl", "tr", "id", "ko"]
const AUTO := "auto"
const MACHINE: Array[String] = ["fr", "de", "it", "ru", "pt", "pl", "tr", "id", "ko"] # Machine translations no native speaker has read yet; Spanish is maintained by the project and is not marked
const NAMES := {"en": "English", "es": "Español", "fr": "Français", "de": "Deutsch", "it": "Italiano", "ru": "Русский", "pt": "Português (Brasil)",
	"pl": "Polski", "tr": "Türkçe", "id": "Bahasa Indonesia", "ko": "한국어"}
const DIR := "res://lang/"
const Seats := preload("res://seats.gd")

# The language belongs to a seat (Seats.cur): the shell runs two or three seats in one process, and each keeps its own.
# A single window has one seat, so `code` and `table` behave as plain statics there.
static var _codes := {}
static var _tables := {}
static var code: String:
	get:
		return _codes.get(Seats.cur(), "en")
	set(v):
		_codes[Seats.cur()] = v
static var table: Dictionary:
	get:
		return _tables.get(Seats.cur(), {})
	set(v):
		_tables[Seats.cur()] = v
static var seen: Dictionary = {}    # every key asked for since `reset_audit` (the checks compare it with lang/en.json)
static var missing: Dictionary = {} # keys asked for that the table of a non-English language lacks


## A system language as one of CODES, else English. Old Android reports Indonesian as "in"; every Portuguese gets the Brazilian table.
static func from_system(sys: String) -> String:
	var c := "id" if sys == "in" else sys
	return c if c in CODES else "en"


## The language the system speaks if the portal has it, else English. COOP_PORTAL_LANG (a code) overrides, for the headless checks.
static func system_code() -> String:
	var env := OS.get_environment("COOP_PORTAL_LANG")
	if env != "": # a test hook: pins the system language (an unknown one means English)
		return env if env in CODES else "en"
	return from_system(OS.get_locale_language())


## The code a stored preference stands for ("auto" or anything unknown: the system's)
static func resolve(pref: String) -> String:
	return pref if pref in CODES else system_code()


static func is_machine(c: String) -> bool:
	return c in MACHINE


static func set_code(c: String) -> void:
	code = c if c in CODES else "en"
	table = load_table(code)


static func load_table(c: String) -> Dictionary:
	if c == "en":
		return {}
	var f := FileAccess.open(DIR + c + ".json", FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


## The preference stored in the cfg, and the language it gives now
static func stored(cfg: ConfigFile) -> String:
	var v := str(cfg.get_value("portal", "language", AUTO))
	return v if v in CODES else AUTO


static func load_from(cfg: ConfigFile) -> void:
	set_code(resolve(stored(cfg)))


static func save_to(cfg: ConfigFile, pref: String) -> void:
	cfg.set_value("portal", "language", pref if pref in CODES else AUTO)


static func t(s: String) -> String:
	if s == "" or s == "%": # nothing to translate (the % unit)
		return s
	seen[s] = true
	if code == "en":
		return s
	var v: Variant = table.get(s)
	if v == null:
		missing[s] = true
		return s
	return v


static func reset_audit() -> void:
	seen = {}
	missing = {}
