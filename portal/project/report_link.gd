# SPDX-License-Identifier: GPL-3.0-or-later

## "Report a translation". The link to the release's issue form (public/.github/ISSUE_TEMPLATE/translation.yml) with the language and the
## screen already filled in: GitHub fills a form's fields from query parameters named after the field ids (`language`, `screen`).
## Nothing is sent by the portal: the player's browser opens the form and the player writes the issue.
extends RefCounted

const ReportWeb := preload("res://report_web.gd")
const BuildInfo := preload("res://build_info.gd")

# The public repository the forms live in ("account/name"). The real public repository (to change it, edit
# this one line (and the default of PUBLIC_REPO in release.sh, which a test keeps equal); the UI checks (tests/ui/) pin the URLs' shape, not the name.
# Every link to a web form of the project (translation, bug) is built from ISSUES_URL: GitHub Issues is the one place feedback goes.
const REPO := "tetherwalk/tetherwalk"
const ISSUES_URL := "https://github.com/" + REPO + "/issues"
# A report about a person is private: the contact of the website's about page, never a public issue
const CONTACT_URL := "https://tetherwalk.com/about/"
const FORM := "translation.yml"
const BUG_FORM := "bug_report.yml" # the public report (report_public.gd) is pasted into this form
const LANGUAGE_NAMES := {"es": "Spanish (es)", "fr": "French (fr)", "de": "German (de)", "it": "Italian (it)",
	"ru": "Russian (ru)", "pt": "Portuguese (Brazil) (pt)", "pl": "Polish (pl)", "tr": "Turkish (tr)", "id": "Indonesian (id)", "ko": "Korean (ko)"}

# What the bug form (bug_report.yml) can be opened with. A dropdown is filled only with the exact text of one of its options
# (portal/bug-form.test.mjs pins these tables to the form file). A game is known by the first three letters of its ROM code (a hack by
# its id), its language by the fourth; a hack's language is in LANGUAGE_OF_HACK.
const GAME_OPTIONS := {"BPE": "Pokémon Emerald", "BPR": "Pokémon FireRed", "BPG": "Pokémon LeafGreen", "rr41": "Radical Red 4.1"}
const LANGUAGE_OPTIONS := {"E": "English", "S": "Spanish", "F": "French", "D": "German", "I": "Italian"}
const LANGUAGE_OF_HACK := {"rr41": "E"}
const DEVICE_OPTIONS := {"Windows": "Windows PC", "Linux": "Linux PC"} # by OS.get_name; the app does not tell a phone from a tablet
# the only fields an address may fill, in the order it lists them
const BUG_FIELDS := ["version", "device", "system", "game", "language"]

static var shell_open := Callable() # test seam: (url) -> int, instead of OS.shell_open


## `screen` is the English name of where the player was ("Settings > About"): the maintainers read English
static func url(code: String, screen: String) -> String:
	var lang_name: String = LANGUAGE_NAMES.get(code, code)
	return "%s/new?template=%s&language=%s&screen=%s" % [ISSUES_URL, FORM, lang_name.uri_encode(), screen.uri_encode()]


static func open(code: String, screen: String) -> int:
	var u := url(code, screen)
	return shell_open.call(u) if shell_open.is_valid() else OS.shell_open(u)


static func open_contact() -> int:
	return shell_open.call(CONTACT_URL) if shell_open.is_valid() else OS.shell_open(CONTACT_URL)


## The five values the app knows about itself, by field id; what it does not know is left out. Never anything the player typed, a name,
## a path, a checksum, a room code or an address. `build` is BuildInfo.info(), `rom_id` ReportBundle.rom_record().id.
static func bug_values(os_name: String, os_version: String, android_release: String, build: Dictionary, rom_id: String) -> Dictionary:
	var out := {"version": _version_text(build)}
	if DEVICE_OPTIONS.has(os_name):
		out.device = DEVICE_OPTIONS[os_name]
	var system := _system_text(os_name, os_version, android_release)
	if system != "":
		out.system = system
	var hack := LANGUAGE_OF_HACK.has(rom_id)
	var key := rom_id if hack else (rom_id.left(3) if rom_id.length() == 4 else "")
	if GAME_OPTIONS.has(key):
		out.game = GAME_OPTIONS[key]
		var letter: String = LANGUAGE_OF_HACK[rom_id] if hack else rom_id.right(1)
		if LANGUAGE_OPTIONS.has(letter):
			out.language = LANGUAGE_OPTIONS[letter]
	return out


## bug_values() for this device and the game picked
static func current_values(rom_id: String) -> Dictionary:
	return bug_values(OS.get_name(), OS.get_version(), _android_release(), BuildInfo.info(), rom_id)


# the number and hash Settings > About shows, without its translated words
static func _version_text(build: Dictionary) -> String:
	var number := "dev" if build.dev else str(build.build)
	return "%s (%s)" % [number, build.hash] if build.hash != "" else number


static func _system_text(os_name: String, os_version: String, android_release: String) -> String:
	match os_name:
		"Linux":
			return "Linux"
		"Android": # OS.get_version is the SDK level or a custom ROM's own number there, so the release is asked apart
			return "Android " + android_release if android_release.replace(".", "").is_valid_int() else ""
		"Windows": # "10.0.<build>": Windows 11 reports 10.0 too, from build 22000
			var parts := os_version.split(".")
			if parts.size() < 3 or parts[0] != "10" or not parts[2].is_valid_int():
				return ""
			return "Windows 11" if int(parts[2]) >= 22000 else "Windows 10"
	return ""


static func _android_release() -> String:
	if OS.get_name() != "Android":
		return ""
	var out := []
	if OS.execute("getprop", ["ro.build.version.release"], out) != 0 or out.is_empty():
		return ""
	return str(out[0]).strip_edges()


## The repository's GitHub bug form, opened with `values` (bug_values) as query parameters named after the field ids. The public report is
## not one of them: its text is too long for an address, and the player reads it before pasting it. `cfg` is kept for the callers; a
## [portal] report_web_url never redirects the form (the report web page is not a public feedback channel).
static func bug_url(_cfg: ConfigFile = null, values := {}) -> String:
	var out := "%s/new?template=%s" % [ISSUES_URL, BUG_FORM]
	var options := {"device": DEVICE_OPTIONS, "game": GAME_OPTIONS, "language": LANGUAGE_OPTIONS}
	for field in BUG_FIELDS:
		var value := str(values.get(field, ""))
		if value != "" and (not options.has(field) or options[field].values().has(value)):
			out += "&%s=%s" % [field, value.uri_encode()]
	return out


static func open_bug(cfg: ConfigFile = null, values := {}) -> int:
	var u := bug_url(cfg, values)
	return shell_open.call(u) if shell_open.is_valid() else OS.shell_open(u)
