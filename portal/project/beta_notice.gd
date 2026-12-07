# SPDX-License-Identifier: GPL-3.0-or-later

## The early-release notice. One short dialog at the first launch, once: this is an alpha release and things can fail, uninstalling the app or clearing its
## data erases the games, the online games are not on yet, and bugs and ideas go to the project's GitHub Issues page (Settings > About >
## Public report > Open the bug form). While the report zip is not in the UI (beta_scope.gd report_bundle_offered) the text never sends
## the player to "Send the report"; a build that offers the zip says the old backup line. ONE flag, the
## [portal] `beta_notice` key ("seen" once the player closed it). Settings > About > "Show the alpha notice" opens it again without touching
## the flag. Never shown to a guest who is joining, inside a game or in a headless run (the benches), unless a check asks for it
## (force_headless / COOP_BETA_NOTICE). The shots and checks that fake a device (COOP_UI_FAKE) do not get it over their screens either.
extends RefCounted

const UI := preload("res://ui.gd")
const Lang := preload("res://lang.gd")
const BetaScope := preload("res://beta_scope.gd")

const KEY := "beta_notice"
const SEEN := "seen"

static var force_headless := false # the checks that show the notice on purpose set this


static func seen(cfg: ConfigFile) -> bool:
	return str(cfg.get_value("portal", KEY, "")) == SEEN


static func mark(cfg: ConfigFile) -> void:
	cfg.set_value("portal", KEY, SEEN)


## A way to see the notice again from code (the checks)
static func reset(cfg: ConfigFile) -> void:
	if cfg.has_section_key("portal", KEY):
		cfg.erase_section_key("portal", KEY)


## Whether to open it now: not seen yet, no guest joining, no game open. A headless run or a faked device only on request.
static func due(cfg: ConfigFile, guest := false, in_game := false) -> bool:
	if guest or in_game or seen(cfg):
		return false
	if not force_headless and OS.get_environment("COOP_BETA_NOTICE") == "":
		if DisplayServer.get_name() == "headless" or OS.get_environment("COOP_UI_FAKE") != "":
			return false
	return true


## The plain lines, as one text. Without the report zip in the UI: things can fail, online is coming, the automatic copies, and where feedback goes.
static func body() -> String:
	if not BetaScope.report_bundle_offered():
		return Lang.t("Things can fail.\n\nIf you uninstall the app or clear its data, your games are erased.\n\nOnline games are being built and will be switched on soon.") + "\n\n" + Lang.t("The app keeps automatic copies of each game's last 5 saves on this device, but uninstalling erases them too.") + "\n\n" + Lang.t("Found a bug or have an idea? Open Settings > About, press Public report, then Open the bug form: it goes to the project's GitHub Issues page.")
	return Lang.t("Things can fail.\n\nIf you uninstall the app or clear its data, your games are erased. Back them up first with Settings > About > Send the report.\n\nOnline games are being built and will be switched on soon.") + "\n\n" + Lang.t("The app keeps automatic copies of each game's last 5 saves on this device, but uninstalling erases them too. Before you uninstall, or update to a build signed with a different key, export your games with Settings > About > Send the report.")


## Opens the dialog. `on_backup` (optional) runs after it closes when the player taps "Back up my games"; `on_close` after any answer.
static func open(owner: Node, on_backup := Callable(), on_close := Callable()) -> Control:
	var actions: Array = [{"text": Lang.t("OK"), "kind": "primary", "cancel": true, "name": "ok", "on": func():
		if on_close.is_valid():
			on_close.call()}]
	if on_backup.is_valid():
		actions.insert(0, {"text": Lang.t("Back up my games"), "name": "backup", "on": func():
			if on_close.is_valid():
				on_close.call()
			on_backup.call()})
	return UI.choice(Lang.t("This is an alpha"), body(), actions, {"name": "beta_notice_dialog", "owner": owner})
