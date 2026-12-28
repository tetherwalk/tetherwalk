# SPDX-License-Identifier: GPL-3.0-or-later

## Self-update, the screens (design in; the logic is update_check.gd).
## 
## The rules this class keeps:
##   - The automatic check runs once per launch, only when an update source is set, and says NOTHING unless a newer version exists
##     (no update, offline, a broken answer, a dev run, a platform with no file: all quiet). Settings > About > Check for updates is the
##     manual one and answers every case.
##   - It never updates silently and never during a game: an offer waits while a game runs and is made when the lobby is back; a download
##     starts only from the "Update" button; the installer (Android) or the restart (Windows) is the player's own tap.
##   - A file whose SHA-256 differs from the manifest's is deleted and nothing is installed.
##   - On Linux nothing is downloaded, installed or written: the card links the download page and writes its address.
extends RefCounted

const UC := preload("res://update_check.gd")
const UI := preload("res://ui.gd")
const Lang := preload("res://lang.gd")
const BuildInfo := preload("res://build_info.gd")
const CrashLog := preload("res://crash_log.gd")
const InviteLink := preload("res://invite_link.gd")

const MB := 1048576.0
const DOWNLOAD_PAGE := InviteLink.SITE + "/#download"

var host: Node # main.gd: cfg, lobby, _game_running
var pending := {} # the last "newer" answer
var declined := "" # the version the player said "Later" to, this run
var busy := false
var started := false
var plugin: Object = null # tests hand a fake LocalHotspot here
var quit_on_apply := true
var build_override := -1 # tests: the running build number
var platform_override := "" # tests: "android" | "windows" | "linux"
var shell_open := Callable() # test seam: (url) -> int, instead of OS.shell_open


func _init(h: Node) -> void:
	host = h


func _tree() -> SceneTree:
	return host.get_tree()


func _check() -> Dictionary:
	return await UC.check(_tree(), host.cfg, _build(), _platform())


func _build() -> int:
	return build_override if build_override >= 0 else int(BuildInfo.info().build)


func _platform() -> String:
	return platform_override if platform_override != "" else UC.platform_id()


## Once per launch, quiet. Called from main.gd after the lobby is up.
func start() -> void:
	if started:
		return
	started = true
	if UC.settings(host.cfg).source == "off":
		return # no source: nothing is asked, nothing is drawn
	var r := await _check()
	if r.state == UC.NEWER:
		pending = r
		offer()


## The Settings button: every outcome is said.
func manual() -> void:
	if busy:
		return
	if _build() <= 0:
		_notice(Lang.t("A development build does not check for updates."))
		return
	if UC.settings(host.cfg).source == "off":
		_notice(Lang.t("Updates are not set up in this build."))
		return
	busy = true
	var r := await _check()
	busy = false
	match r.state:
		UC.NEWER:
			pending = r
			declined = ""
			offer()
		UC.NONE:
			_notice(Lang.t("You have the latest version."))
		UC.DISABLED:
			_notice(Lang.t("Updates are not set up in this build."))
		_:
			_notice(Lang.t("Could not check for updates. Try again later."))


func can_offer() -> bool:
	if pending.is_empty() or busy or declined == str(pending.version):
		return false
	if host._game_running():
		return false # never in the middle of a game: the lobby offers it when it is back
	return true


## The "a new version exists" question. Not shown while a game runs.
func offer() -> void:
	if not can_offer():
		return
	var v := str(pending.version)
	var body := Lang.t("Version %s is available. Your saves and settings are kept.") % v
	var notes := str(pending.get("notes", "")).strip_edges()
	if notes != "":
		body += "\n\n" + notes
	var main_action := {"text": Lang.t("Update"), "kind": "primary", "name": "update_now", "on": _download}
	if _platform() == UC.NOTICE_ONLY:
		# the address is in the card too: a Steam Deck in game mode has no browser
		body += "\n\n" + Lang.t("The download page: %s") % DOWNLOAD_PAGE
		main_action = {"text": Lang.t("Open the download page"), "kind": "primary", "name": "update_page", "on": _open_page.bind(v)}
	UI.choice(Lang.t("A new version is available"), body, [
		main_action,
		{"text": Lang.t("Later"), "cancel": true, "name": "update_later", "on": func(): declined = v},
	], {"name": "update_offer_dialog"})


func _open_page(v: String) -> void:
	declined = v # the page was asked for: the lobby does not offer it again this run
	var err: int = shell_open.call(DOWNLOAD_PAGE) if shell_open.is_valid() else OS.shell_open(DOWNLOAD_PAGE)
	if err != OK:
		_notice(Lang.t("Could not open a web browser. Open this address in one: %s") % DOWNLOAD_PAGE)


func _notice(text: String) -> void:
	UI.choice(Lang.t("Updates"), text, [{"text": Lang.t("OK"), "name": "update_ok"}], {"name": "update_notice_dialog"})


func _download() -> void:
	if busy or host._game_running():
		return
	busy = true
	var holder := {}
	var state := {"over": false, "cancelled": false}
	var progress := VBoxContainer.new()
	var bar := ProgressBar.new()
	bar.name = "update_bar"
	bar.theme_type_variation = "ThinBar" # the engine's own fill is white: nothing to see on the light theme
	bar.max_value = 1.0
	bar.show_percentage = false
	bar.custom_minimum_size.y = 12
	progress.add_child(bar)
	var sizes := UI.label("", "", true)
	sizes.name = "update_size"
	progress.add_child(sizes)
	var wait := UI.choice(Lang.t("Updates"), Lang.t("Downloading the update..."), [
		{"text": Lang.t("Cancel"), "cancel": true, "name": "update_cancel", "on": _cancel_download.bind(holder, state)},
	], {"name": "update_progress_dialog", "content": progress})
	var on_progress := func(received: int, total: int):
		if not is_instance_valid(bar):
			return
		bar.visible = total > 0
		if total > 0:
			bar.value = float(received) / total
			sizes.text = Lang.t("%.1f of %.1f MB") % [received / MB, total / MB]
		else:
			sizes.text = Lang.t("%.1f MB received") % (received / MB)
	var res := await UC.download(_tree(), pending.file, "Tetherwalk-update-%s.%s" % [str(pending.version), "apk" if _platform() == "android" else "zip"], holder, on_progress)
	state.over = true
	if is_instance_valid(wait):
		wait.cancel()
	busy = false
	if state.cancelled:
		return # the player's own choice needs no error
	if not res.ok:
		_notice(_why(str(res.error)))
		return
	_hand_off(str(res.path))


func _cancel_download(holder: Dictionary, state: Dictionary) -> void:
	if not state.over and holder.has("request") and is_instance_valid(holder.request):
		state.cancelled = true
		var req := holder.request as HTTPRequest
		req.cancel_request() # it emits nothing itself: the awaiting download is released by hand
		req.request_completed.emit(HTTPRequest.RESULT_REQUEST_FAILED, 0, PackedStringArray(), PackedByteArray())


func _why(code: String) -> String:
	if code == "bad_sha" or code == "size":
		return Lang.t("The download arrived incomplete or changed. It was deleted and nothing was installed. Your saved games are not affected. Try again from Settings, then About, then Check for updates.")
	return Lang.t("The update could not be downloaded. Your saved games are not affected. Try again from Settings, then About, then Check for updates.")


# The verified file goes to the platform's installer; each branch ends with the player's own tap.
func _hand_off(path: String) -> void:
	if _platform() == "android":
		var code := UC.install_android(path, plugin)
		if code == "":
			return # the system installer is open
		if code == "need_permission":
			# Android's own page is open over the app: the same checked file is handed over again from here, without a second download
			UI.choice(Lang.t("Updates"), Lang.t("Allow Tetherwalk to install apps in the screen that opens, then press Update again."), [
				{"text": Lang.t("Update"), "kind": "primary", "name": "update_again", "on": _hand_off.bind(path)},
				{"text": Lang.t("Later"), "cancel": true, "name": "update_again_later"},
			], {"name": "update_permission_dialog"})
		else:
			CrashLog.note("update", "install: " + code) # the reason is in the report the player can send
			UI.choice(Lang.t("Updates"), Lang.t("The update could not be installed. Your saved games are not affected. Try again from Settings, then About, then Check for updates."), [
				{"text": Lang.t("Open the download page"), "kind": "primary", "name": "update_page", "on": _open_page.bind(str(pending.get("version", "")))},
				{"text": Lang.t("OK"), "cancel": true, "name": "update_ok"},
			], {"name": "update_notice_dialog"})
		return
	var st := UC.stage_windows(path)
	if not st.ok:
		_notice(Lang.t("The update could not be installed. Your saved games are not affected. Try again from Settings, then About, then Check for updates."))
		return
	UI.choice(Lang.t("Updates"), Lang.t("The update is ready. Tetherwalk restarts to finish it."), [
		{"text": Lang.t("Restart now"), "kind": "primary", "name": "update_restart", "on": _restart},
		{"text": Lang.t("Later"), "cancel": true, "name": "update_restart_later"},
	], {"name": "update_ready_dialog"})


func _restart() -> void:
	var why := UC.apply_windows()
	if why != "":
		_notice(Lang.t("The update could not be installed. Your saved games are not affected. Try again from Settings, then About, then Check for updates."))
		return
	if quit_on_apply:
		_tree().quit()
