# SPDX-License-Identifier: GPL-3.0-or-later

## "Report a translation". The link to the release's issue form (public/.github/ISSUE_TEMPLATE/translation.yml) with the language and the
## screen already filled in: GitHub fills a form's fields from query parameters named after the field ids (`language`, `screen`).
## Nothing is sent by the portal: the player's browser opens the form and the player writes the issue.
extends RefCounted

const ReportWeb := preload("res://report_web.gd")

# The public repository the forms live in ("account/name"). The real public repository (to change it, edit
# this one line (and the default of PUBLIC_REPO in release.sh, which a test keeps equal); the UI checks (tests/ui/) pin the URLs' shape, not the name.
# Every link to a web form of the project (translation, bug) is built from ISSUES_URL: GitHub Issues is the one place feedback goes.
const REPO := "tetherwalk/tetherwalk"
const ISSUES_URL := "https://github.com/" + REPO + "/issues"
const FORM := "translation.yml"
const BUG_FORM := "bug_report.yml" # the public report (report_public.gd) is pasted into this form
const LANGUAGE_NAMES := {"es": "Spanish (es)", "fr": "French (fr)", "de": "German (de)", "it": "Italian (it)",
	"ru": "Russian (ru)", "pt": "Portuguese (Brazil) (pt)", "pl": "Polish (pl)", "tr": "Turkish (tr)", "id": "Indonesian (id)"}

static var shell_open := Callable() # test seam: (url) -> int, instead of OS.shell_open


## `screen` is the English name of where the player was ("Settings > About"): the maintainers read English
static func url(code: String, screen: String) -> String:
	var lang_name: String = LANGUAGE_NAMES.get(code, code)
	return "%s/new?template=%s&language=%s&screen=%s" % [ISSUES_URL, FORM, lang_name.uri_encode(), screen.uri_encode()]


static func open(code: String, screen: String) -> int:
	var u := url(code, screen)
	return shell_open.call(u) if shell_open.is_valid() else OS.shell_open(u)


## Where the player pastes the public report (the text is too long to carry in the address): the repository's empty GitHub bug form. `cfg` is
## kept for the callers; a [portal] report_web_url never redirects it (the report web page is not a public feedback channel).
static func bug_url(_cfg: ConfigFile = null) -> String:
	return "%s/new?template=%s" % [ISSUES_URL, BUG_FORM]


static func open_bug(cfg: ConfigFile = null) -> int:
	var u := bug_url(cfg)
	return shell_open.call(u) if shell_open.is_valid() else OS.shell_open(u)
