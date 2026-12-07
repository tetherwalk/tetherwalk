# SPDX-License-Identifier: GPL-3.0-or-later

# The portal's "Send the report" button posts to the bugs-and-ideas web page when [portal] report_web_url is set. Runs the REAL
# settings screen headless (no ROM, no emulation) against the local web stack started by a private test.
# Args after "--": --url=<page address, may be empty> --mode=sent|limited|unreachable|empty. Prints "REPORT name=ok|FAIL detail" and "REPORT done failed=N".
# COOP_PORTAL_CFG should point to a scratch cfg (this script writes it).
extends SceneTree

const SettingsScreen := preload("res://settings_screen.gd")
const Settings := preload("res://settings.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")
const ReportBundle := preload("res://report_bundle.gd")
const ReportWeb := preload("res://report_web.gd")
const Lang := preload("res://lang.gd")
const BetaScope := preload("res://beta_scope.gd")

var failed := 0


class FakeShare:
	extends RefCounted
	var calls: Array = []

	func share_file(path: String, mime: String) -> String:
		calls.append([path, mime])
		return ""


func ok(name: String, cond: bool, detail := "") -> void:
	print("REPORT %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail.substr(0, 300)])
	if not cond:
		failed += 1


func dlg(prefix: String) -> Control:
	for d in ChoiceDialog.pending():
		if str(d.name).begins_with(prefix) and d.is_inside_tree():
			return d
	return null


func wait_dialog(prefix: String, seconds := 20.0) -> Control:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < seconds * 1000.0:
		var d := dlg(prefix)
		if d != null:
			return d
		await process_frame
	return null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	BetaScope.active = false # this check covers what the code keeps (the zip report), not the release offer (ui/check_ui_core.gd beta_scope_checks)
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	var mode: String = args.get("mode", "sent")
	var cfg_path := OS.get_environment("COOP_PORTAL_CFG")
	if cfg_path == "":
		cfg_path = "user://fe8b.cfg"
	var cfg := ConfigFile.new()
	ok("key_is_empty_by_default", ReportWeb.url(cfg) == "")
	if str(args.get("url", "")) != "":
		cfg.set_value("portal", "report_web_url", str(args.url) + "/") # a trailing slash is tolerated
	var share := FakeShare.new()
	var b := ReportBundle.new()
	b.config_path = cfg_path
	b.reports_dir = cfg_path.get_base_dir() + "/fe8b-reports"
	b.backups_dir = cfg_path.get_base_dir() + "/fe8b-backups"
	var sc := SettingsScreen.new()
	root.add_child(sc)
	sc.bundle = b
	sc.share_plugin = share
	sc.setup(Settings.new(), cfg, cfg_path, {}, false)
	await process_frame
	ok("the_report_button_exists", sc.about_box != null and sc.about_box.find_child("report_send", true, false) != null)
	sc.send_report()
	await process_frame
	var confirm := dlg("report_send_dialog")
	ok("send_asks_first", confirm != null)
	confirm.confirm()
	match mode:
		"empty": # today's behaviour exactly: the file goes to the share sheet, nothing is posted
			await process_frame
			ok("empty_url_shares_the_file", share.calls.size() == 1 and dlg("report_shared_dialog") != null and dlg("report_web") == null, str(share.calls))
		"sent":
			var pv := await wait_dialog("report_web_preview_dialog")
			ok("shows_the_exact_text_before_sending", pv != null and "Platform:" in "".join(pv.find_children("*", "Label", true, false).map(func(l): return l.text)), "no preview dialog")
			ok("nothing_sent_before_the_confirm", dlg("report_web_sent_dialog") == null and share.calls.is_empty())
			if pv != null:
				pv.confirm()
			var d := await wait_dialog("report_web_sent_dialog")
			ok("shows_sent", d != null, "no sent dialog; open: " + str(ChoiceDialog.pending().map(func(x): return x.name)))
			ok("a_post_does_not_share_the_file", share.calls.is_empty())
		"limited":
			var pv := await wait_dialog("report_web_preview_dialog")
			if pv != null:
				pv.confirm()
			var d := await wait_dialog("report_web_failed_dialog_")
			ok("shows_rate_limited", d != null and str(d.name).ends_with(ReportWeb.RATE_LIMITED), str(d.name) if d != null else "no dialog")
			ok("rate_limited_says_so", d != null and Lang.t("Too many reports were sent in the last hour. Try again later.") in "".join(d.find_children("*", "Label", true, false).map(func(l): return l.text)))
		"unreachable":
			var pv := await wait_dialog("report_web_preview_dialog")
			if pv != null:
				pv.confirm()
			var d := await wait_dialog("report_web_failed_dialog_")
			ok("shows_unreachable", d != null and str(d.name).ends_with(ReportWeb.UNREACHABLE), str(d.name) if d != null else "no dialog")
			d.confirm() # "Send the file instead": the old route
			await process_frame
			ok("unreachable_offers_the_file_route", share.calls.size() == 1 and share.calls[0][1] == "application/zip", str(share.calls))
	print("REPORT done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
