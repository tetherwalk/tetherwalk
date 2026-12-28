# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const AndroidPlugin := preload("res://android_plugin.gd")
const UC := preload("res://update_check.gd")
const UpdateFlow := preload("res://update_flow.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")

var failed := 0


class FakeHost:
	extends Node
	var cfg := ConfigFile.new()
	var running := false

	func _game_running() -> bool:
		return running


class FakePlugin:
	extends RefCounted
	var calls: Array = []
	var says := "" # what the phone answers

	func install_apk(path: String) -> String:
		calls.append(path)
		return says


## A plugin as the engine hands it over on a phone (JNISingleton): has_method() knows none of its Java methods, has_java_method() does
class JavaPlugin:
	extends RefCounted
	func has_java_method(name: StringName) -> bool:
		return name == &"install_apk"


func ok(name: String, cond: bool, detail := "") -> void:
	print("UPD %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


## A release as GitHub's list gives it: the tag is for people, the build number is in the file names
func gh_release(tag: String, build: int, pre := true, draft := false, body := "notes") -> Dictionary:
	var assets := []
	for n in ["Tetherwalk-build%d.apk" % build, "Tetherwalk-build%d-windows.zip" % build, "Tetherwalk-build%d-linux.tar.gz" % build]:
		assets.append({"name": n, "browser_download_url": "https://github.com/o/r/releases/download/%s/%s" % [tag, n], "digest": "sha256:" + "c".repeat(64), "size": 9})
	return {"tag_name": tag, "name": "Tetherwalk %s (build %d)" % [tag, build], "body": body, "draft": draft, "prerelease": pre, "assets": assets}


func arg(k: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % k):
			return a.substr(k.length() + 3)
	return ""


func dialogs() -> int:
	return (1 if ChoiceDialog.current() != null else 0) + ChoiceDialog.pending().size()


func button(n: String) -> Button:
	return null if ChoiceDialog.current() == null else ChoiceDialog.current().find_child(n, true, false)


func press(n: String) -> void:
	var b := button(n)
	if b != null:
		b.pressed.emit()


func shown_text() -> String:
	var d := ChoiceDialog.current()
	return "" if d == null else str(d.body_text)


func user_files(folder := "user://") -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(folder):
		if not folder.path_join(f).begins_with("user://logs"):
			out.append(folder.path_join(f))
	for d in DirAccess.get_directories_at(folder):
		if d != "logs":
			out.append_array(user_files(folder.path_join(d)))
	out.sort()
	return out


## The app at launch: main.gd starts the check from its own _ready, while the root window is still adding its children
class BootHost:
	extends FakeHost
	var flow: RefCounted

	func _ready() -> void:
		flow = UpdateFlow.new(self)
		flow.build_override = 5
		flow.platform_override = "android"
		flow.start()


var boot := BootHost.new()


func _initialize() -> void:
	UC.public_key_override = arg("pub")
	boot.running = true # the answer is kept, no dialog is drawn
	boot.cfg.set_value("portal", "update_source", "local")
	boot.cfg.set_value("portal", "update_url", arg("base") + "/good/manifest.json")
	root.add_child(boot)
	_run.call_deferred()


func _run() -> void:
	var base := arg("base")
	var closed := arg("closed")
	var sha := arg("sha")
	UC.public_key_override = arg("pub") # the test server signs with a throwaway key made for this run

	# ---- version compare
	ok("cmp_newer", UC.compare(2410, 2409) == 1 and UC.compare("2410", 2409) == 1)
	ok("cmp_equal", UC.compare("2410", 2410) == 0 and UC.compare("2410.0", "2410") == 0)
	ok("cmp_older", UC.compare(99, 100) == -1)
	ok("cmp_numeric_not_text", UC.compare("1000", "999") == 1 and UC.compare("2410.10", "2410.9") == 1)
	ok("cmp_dotted", UC.compare("2410.1", "2410") == 1)
	ok("cmp_garbage_is_null", UC.compare("abc", 5) == null and UC.compare("", 5) == null and UC.compare("1.x", 1) == null and UC.compare("-3", 1) == null)
	ok("is_newer", UC.is_newer("v2411", 2410) and not UC.is_newer(2410, 2410) and not UC.is_newer(2409, 2410) and not UC.is_newer("junk", 1))

	# ---- manifest parse
	var good := '{"version": 2410, "name": "build 2410", "notes": "n", "files": {"android": {"url": "a.apk", "sha256": "%s", "size": 3}, "windows": {"url": "https://x.example/w.zip", "sha256": "%s"}}}' % ["a".repeat(64), "B".repeat(64)]
	var m := UC.parse_manifest(good, "http://10.0.0.5:8099/manifest.json")
	ok("manifest_ok", m.ok and m.version == "2410" and m.files.android.url == "http://10.0.0.5:8099/a.apk" and m.files.windows.url == "https://x.example/w.zip", str(m))
	ok("manifest_sha_lowercased", m.files.windows.sha256 == "b".repeat(64))
	ok("manifest_https_only", not UC.parse_manifest(good, "http://10.0.0.5:8099/manifest.json", true).ok)
	ok("manifest_no_sha_refused", not UC.parse_manifest('{"version": 1, "files": {"android": {"url": "http://h/a.apk"}}}').ok)
	ok("manifest_short_sha_refused", not UC.parse_manifest('{"version": 1, "files": {"android": {"url": "http://h/a.apk", "sha256": "abc"}}}').ok)
	ok("manifest_no_version", not UC.parse_manifest('{"files": {}}').ok and not UC.parse_manifest('{"version": "x", "files": {}}').ok)
	ok("manifest_not_json", not UC.parse_manifest("<html>").ok and not UC.parse_manifest("").ok and not UC.parse_manifest("[]").ok)
	ok("manifest_relative_escape_refused", not UC.parse_manifest(good.replace('"a.apk"', '"../a.apk"'), "http://h/m.json").ok)
	var rows := UC.parse_manifest("[" + good + "]", "http://h/m.json", false)
	ok("manifest_supabase_row", rows.ok and rows.version == "2410", str(rows))

	# ---- the manifest signature (a throwaway key made here)
	ok("sig_native_class", ClassDB.class_exists("ManifestSig"), "no ManifestSig in the extension (sh portal/build.sh)")
	var seed := Crypto.new().generate_random_bytes(32)
	var other := Crypto.new().generate_random_bytes(32)
	var pub_hex := ManifestSig.public_key(seed).hex_encode()
	var saved_override := UC.public_key_override
	UC.public_key_override = pub_hex
	var sig_hex := ManifestSig.sign(seed, UC.signed_message(m.version, m.files)).hex_encode()
	ok("sig_valid", UC.verify_manifest(m, sig_hex) == "", UC.verify_manifest(m, sig_hex))
	ok("sig_missing_refused", UC.verify_manifest(m, "") == "unsigned")
	var flipped := ("0" if sig_hex[0] != "0" else "1") + sig_hex.substr(1)
	ok("sig_bad_refused", UC.verify_manifest(m, flipped) == "bad signature")
	ok("sig_malformed_refused", UC.verify_manifest(m, "abc") == "bad signature" and UC.verify_manifest(m, "zz".repeat(64)) == "bad signature")
	ok("sig_wrong_key_refused", UC.verify_manifest(m, ManifestSig.sign(other, UC.signed_message(m.version, m.files)).hex_encode()) == "bad signature")
	var tampered := UC.parse_manifest(good.replace("2410", "2411"), "http://10.0.0.5:8099/manifest.json")
	ok("sig_tampered_version_refused", UC.verify_manifest(tampered, sig_hex) == "bad signature")
	var tampered_sha := UC.parse_manifest(good.replace("a".repeat(64), "d".repeat(64)), "http://10.0.0.5:8099/manifest.json")
	ok("sig_tampered_sha_refused", UC.verify_manifest(tampered_sha, sig_hex) == "bad signature")
	ok("sig_url_not_signed", UC.verify_manifest(UC.parse_manifest(good.replace("a.apk", "z.apk"), "http://10.0.0.5:8099/manifest.json"), sig_hex) == "")
	ok("sig_from_manifest_field", UC.signature_of('{"version": 1, "signature": "%s"}' % sig_hex) == sig_hex and UC.signature_of("[{\"signature\": \"%s\"}]" % sig_hex) == sig_hex and UC.signature_of("<html>") == "")
	var row_signed := "[" + good.trim_suffix("}") + ', "signature": "%s"}]' % sig_hex
	var row_parsed := UC.parse_manifest(row_signed, "https://p.example.co/rest/v1/app_releases", true)
	ok("sig_supabase_row_verifies", row_parsed.ok and UC.verify_manifest(row_parsed, UC.signature_of(row_signed)) == "", str(row_parsed))
	var row_unsigned := "[" + good + "]"
	ok("sig_supabase_row_unsigned_refused", UC.verify_manifest(UC.parse_manifest(row_unsigned, "https://p.example.co/r", true), UC.signature_of(row_unsigned)) == "unsigned")
	var row_tampered := row_signed.replace("2410", "2411")
	ok("sig_supabase_row_tampered_refused", UC.verify_manifest(UC.parse_manifest(row_tampered, "https://p.example.co/r", true), UC.signature_of(row_tampered)) == "bad signature")
	ok("sig_from_github_notes", UC.signature_of('{"body": "notes\\nsignature: %s\\n"}' % sig_hex, true) == sig_hex and UC.signature_of('{"body": "no line"}', true) == "")
	UC.public_key_override = ""
	ok("sig_baked_key_is_real_and_enforced", UC.signing_enforced() and UC.PUBLIC_KEY_HEX.length() == 64 and UC.PUBLIC_KEY_HEX.is_valid_hex_number(false) and UC.PUBLIC_KEY_HEX != "0".repeat(64))
	ok("sig_baked_key_refuses_throwaway", UC.verify_manifest(m, sig_hex) == "bad signature")
	UC.public_key_override = "0".repeat(64)
	ok("sig_placeholder_key_means_not_enforced", not UC.signing_enforced())
	ok("sig_placeholder_key_verifies_nothing", UC.verify_manifest(m, sig_hex) != "")
	UC.public_key_override = saved_override

	# ---- the adapters
	var a1 := gh_release("v0.1.0-alpha.1", 11)
	var a2 := gh_release("v0.1.0-alpha.2", 12)
	var final := gh_release("v0.1.0", 14, false)
	var alphas := JSON.stringify([a2, a1])
	var g := UC.parse_github(alphas)
	ok("github_prerelease_read", g.ok and g.version == "12" and g.files.has("android") and g.files.has("windows") and g.files.android.url.ends_with("/Tetherwalk-build12.apk"), str(g))
	ok("github_newer_alpha", UC.decide(g, 11, "android").state == UC.NEWER and UC.decide(g, 11, "windows").state == UC.NEWER)
	ok("github_same_version", UC.decide(g, 12, "android").state == UC.NONE)
	ok("github_older_version", UC.decide(g, 13, "android").state == UC.NONE)
	var after := UC.parse_github(JSON.stringify([a1, final, a2])) # the list's order does not matter
	ok("github_final_after_alphas", after.version == "14" and UC.decide(after, 12, "android").state == UC.NEWER and UC.decide(after, 14, "android").state == UC.NONE, str(after))
	ok("github_draft_ignored", UC.parse_github(JSON.stringify([gh_release("v0.2.0", 20, false, true), a2])).version == "12")
	var other_files := {"tag_name": "relay-99", "assets": [{"name": "relay.zip", "digest": "sha256:" + "c".repeat(64)}]}
	ok("github_other_files_ignored", UC.parse_github(JSON.stringify([other_files, a1])).version == "11" and not UC.parse_github(JSON.stringify([other_files])).ok)
	ok("github_no_release", not UC.parse_github("[]").ok and not UC.parse_github("<html>").ok)
	var told := gh_release("v0.1.0-alpha.2", 12, true, false, "Play from **two homes**.\r\nUpdate both devices.\r\n\r\n---\r\n\r\nTetherwalk, build 12\r\n**Install:** open this page")
	var told_notes := str(UC.parse_github(JSON.stringify(told)).get("notes", "?"))
	ok("github_notes_are_the_summary", told_notes == "Play from two homes.\nUpdate both devices.", told_notes)
	ok("github_notes_without_a_summary_stay_out", UC.parse_github(JSON.stringify(a2)).get("notes", "?") == "")
	var no_digest := gh_release("v0.1.0-alpha.3", 13)
	no_digest.assets[1].erase("digest")
	ok("github_no_digest_not_offered", not UC.parse_github(JSON.stringify([no_digest])).files.has("windows"))
	var signed := JSON.stringify([gh_release("v0.1.0-alpha.1", 11, true, false, "signature: " + "1".repeat(128)), gh_release("v0.1.0-alpha.2", 12, true, false, "signature: " + "2".repeat(128))])
	ok("github_signature_of_the_picked_release", UC.signature_of(signed, true) == "2".repeat(128))
	var cfg := ConfigFile.new()
	ok("source_default_off", UC.settings(cfg, "res://nope.txt").source == "off")
	cfg.set_value("portal", "update_source", "github")
	ok("source_needs_url", UC.settings(cfg, "res://nope.txt").source == "off")
	cfg.set_value("portal", "update_url", "owner/repo")
	ok("github_request", UC.request_for(UC.settings(cfg, "res://nope.txt")).url == "https://api.github.com/repos/owner/repo/releases?per_page=5")
	cfg.set_value("portal", "update_url", "owner/repo/../x")
	ok("github_bad_repo_refused", UC.request_for(UC.settings(cfg, "res://nope.txt")).url == "")
	cfg.set_value("portal", "update_source", "supabase")
	cfg.set_value("portal", "update_url", "https://p.example.co")
	ok("supabase_needs_key", UC.request_for(UC.settings(cfg, "res://nope.txt")).url == "")
	cfg.set_value("portal", "update_key", "KEYNAME")
	var sr := UC.request_for(UC.settings(cfg, "res://nope.txt"))
	ok("supabase_request", sr.url.begins_with("https://p.example.co/rest/v1/app_releases") and sr.url.contains("files,signature") and sr.headers.has("apikey: KEYNAME"))
	cfg.set_value("portal", "update_source", "local")
	cfg.set_value("portal", "update_url", "ftp://x")
	ok("local_needs_http", UC.request_for(UC.settings(cfg, "res://nope.txt")).url == "")

	# ---- decide: no update / offline / broken stay quiet
	var parsed := UC.parse_manifest(good, "http://h/m.json")
	ok("decide_newer", UC.decide(parsed, 2409, "android").state == UC.NEWER)
	ok("decide_same_none", UC.decide(parsed, 2410, "android").state == UC.NONE)
	ok("decide_older_none", UC.decide(parsed, 3000, "android").state == UC.NONE)
	ok("decide_offline", UC.decide({"unreachable": true}, 5, "android").state == UC.OFFLINE)
	ok("decide_broken", UC.decide({"ok": false, "error": "x"}, 5, "android").state == UC.BROKEN)
	ok("decide_dev_disabled", UC.decide(parsed, 0, "android").state == UC.DISABLED)
	ok("decide_no_platform_file", UC.decide(UC.parse_manifest('{"version": 9, "files": {}}'), 5, "android").state == UC.DISABLED)

	# ---- live: the real HTTP path against the test server
	var live := ConfigFile.new()
	live.set_value("portal", "update_source", "local")
	live.set_value("portal", "update_url", base + "/good/manifest.json")
	var r: Dictionary = await UC.check(self, live, 5, "android")
	ok("live_newer", r.state == UC.NEWER and r.version == "99999" and r.file.url == base + "/good/Tetherwalk-build99999.apk", str(r))
	live.set_value("portal", "update_url", base + "/same/manifest.json")
	r = await UC.check(self, live, 99999, "android")
	ok("live_same_quiet", r.state == UC.NONE, str(r))
	live.set_value("portal", "update_url", closed + "/good/manifest.json")
	r = await UC.check(self, live, 5, "android")
	ok("live_offline_quiet", r.state == UC.OFFLINE, str(r))
	live.set_value("portal", "update_url", base + "/missing/manifest.json")
	r = await UC.check(self, live, 5, "android")
	ok("live_404_quiet", r.state == UC.OFFLINE, str(r))
	live.set_value("portal", "update_url", base + "/junk/manifest.json")
	r = await UC.check(self, live, 5, "android")
	ok("live_junk_quiet", r.state == UC.BROKEN, str(r))

	for bad in ["unsigned", "wrongkey", "tampered"]:
		live.set_value("portal", "update_url", base + "/%s/manifest.json" % bad)
		r = await UC.check(self, live, 5, "android")
		ok("live_%s_refused" % bad, r.state == UC.BROKEN and str(r.error).begins_with("manifest not trusted"), str(r))
	var real_key := UC.public_key_override
	UC.public_key_override = "0".repeat(64) # the all-zero key: as before signing, a missing, wrong or tampered signature changes nothing
	for lenient in ["unsigned", "wrongkey", "tampered", "good"]:
		live.set_value("portal", "update_url", base + "/%s/manifest.json" % lenient)
		r = await UC.check(self, live, 5, "android")
		ok("live_placeholder_%s_offered" % lenient, r.state == UC.NEWER, str(r))
	UC.public_key_override = real_key
	live.set_value("portal", "update_url", base + "/good/manifest.json")
	r = await UC.check(self, live, 5, "android")
	ok("live_signed_by_node_verifies_in_godot", r.state == UC.NEWER, str(r))

	# ---- download: the good sha lands, a bad sha is refused and deleted
	live.set_value("portal", "update_url", base + "/good/manifest.json")
	r = await UC.check(self, live, 5, "android")
	var d: Dictionary = await UC.download(self, r.file, "good.apk")
	ok("download_good", d.ok and UC.verify(d.path, sha, 0) == "", str(d))
	live.set_value("portal", "update_url", base + "/badsha/manifest.json")
	r = await UC.check(self, live, 5, "android")
	d = await UC.download(self, r.file, "bad.apk")
	ok("download_bad_sha_refused", not d.ok and d.error == "bad_sha" and not FileAccess.file_exists(UC.dir().path_join("bad.apk")) and not FileAccess.file_exists(UC.dir().path_join("bad.apk.part")), str(d))
	d = await UC.download(self, {"url": base + "/good/Tetherwalk-build99999.apk", "sha256": sha, "size": 1}, "size.apk")
	ok("download_wrong_size_refused", not d.ok and d.error == "size", str(d))
	d = await UC.download(self, {"url": base + "/nothing", "sha256": sha}, "none.apk")
	ok("download_404", not d.ok and d.error == "download", str(d))

	# ---- the check main.gd starts while the window is still being set up does go out
	for i in 300:
		if not boot.flow.pending.is_empty():
			break
		await create_timer(0.02).timeout
	ok("launch_check_goes_out", str(boot.flow.pending.get("version", "")) == "99999", str(boot.flow.pending))
	boot.queue_free()

	# ---- the flow: quiet cases draw nothing, an offer never appears during a game, a bad sha installs nothing
	var host := FakeHost.new()
	root.add_child(host)
	host.cfg.set_value("portal", "update_source", "local")
	host.cfg.set_value("portal", "update_url", closed + "/good/manifest.json")
	var plugin := FakePlugin.new()
	var flow := UpdateFlow.new(host)
	flow.build_override = 5
	flow.platform_override = "android"
	flow.plugin = plugin
	await flow.start()
	ok("flow_offline_quiet", dialogs() == 0 and flow.pending.is_empty())
	var off := FakeHost.new()
	root.add_child(off)
	var flow_off := UpdateFlow.new(off)
	flow_off.build_override = 5
	flow_off.platform_override = "android"
	await flow_off.start()
	ok("flow_off_quiet", dialogs() == 0)
	host.cfg.set_value("portal", "update_url", base + "/same/manifest.json")
	flow = UpdateFlow.new(host)
	flow.build_override = 99999
	flow.platform_override = "android"
	flow.plugin = plugin
	await flow.start()
	ok("flow_no_update_quiet", dialogs() == 0)
	host.cfg.set_value("portal", "update_url", base + "/good/manifest.json")
	host.running = true
	flow = UpdateFlow.new(host)
	flow.build_override = 5
	flow.platform_override = "android"
	flow.plugin = plugin
	await flow.start()
	ok("flow_no_offer_during_game", dialogs() == 0 and not flow.pending.is_empty())
	host.running = false
	flow.offer()
	await process_frame
	ok("flow_offer_after_game", ChoiceDialog.current() != null and ChoiceDialog.current().name == "update_offer_dialog", str(ChoiceDialog.current()))
	ok("flow_nothing_installed_by_offer", plugin.calls.is_empty())
	ChoiceDialog.reset()
	# a bad sha through the flow's own button: nothing reaches the installer
	host.cfg.set_value("portal", "update_url", base + "/badsha/manifest.json")
	flow = UpdateFlow.new(host)
	flow.build_override = 5
	flow.platform_override = "android"
	flow.plugin = plugin
	await flow.start()
	await flow._download()
	ok("flow_bad_sha_installs_nothing", plugin.calls.is_empty())
	ChoiceDialog.reset()
	# a good one reaches the installer exactly once, with the verified path
	host.cfg.set_value("portal", "update_url", base + "/good/manifest.json")
	flow = UpdateFlow.new(host)
	flow.build_override = 5
	flow.platform_override = "android"
	flow.plugin = plugin
	await flow.start()
	await flow._download()
	ok("flow_good_installs_once", plugin.calls.size() == 1 and UC.verify(plugin.calls[0].replace(ProjectSettings.globalize_path("user://"), "user://"), sha) == "", str(plugin.calls))
	ChoiceDialog.reset()

	# the first time, Android asks whether this app may install: the notice has the Update button its text speaks of, and pressing it hands
	# over the same file. After the app is closed and opened again nothing is downloaded twice (the address here answers nothing)
	plugin.calls.clear()
	plugin.says = "need_permission"
	await flow._download()
	var again: Button = null if ChoiceDialog.current() == null else ChoiceDialog.current().find_child("update_again", true, false)
	ok("flow_permission_notice_has_update", plugin.calls.size() == 1 and again != null, str(ChoiceDialog.current()))
	plugin.says = ""
	if again != null:
		again.pressed.emit()
	await process_frame
	ok("flow_update_again_same_file", plugin.calls.size() == 2 and plugin.calls[0] == plugin.calls[-1] and dialogs() == 0, "%s dialogs=%d" % [plugin.calls, dialogs()])
	var kept: String = str(plugin.calls[-1]).replace(ProjectSettings.globalize_path("user://"), "user://")
	d = await UC.download(self, {"url": closed + "/none.apk", "sha256": sha, "size": 28}, kept.get_file())
	ok("download_not_twice", d.ok and d.path == kept, str(d))
	d = await UC.download(self, {"url": closed + "/none.apk", "sha256": "e".repeat(64), "size": 28}, kept.get_file())
	ok("download_other_file_is_not_taken", not d.ok and d.path == "", str(d))
	# an install the phone refuses says so and offers the download page
	plugin.says = "other|no uri"
	var pages: Array = []
	flow.set("shell_open", func(u: String) -> int:
		pages.append(u)
		return OK)
	flow._hand_off(kept)
	ok("flow_install_refused_offers_the_page", button("update_page") != null and button("update_ok") != null, str(ChoiceDialog.current()))
	press("update_page")
	await process_frame
	ok("flow_install_refused_opens_the_page", pages == [UpdateFlow.DOWNLOAD_PAGE] and dialogs() == 0, "%s dialogs=%d" % [pages, dialogs()])
	plugin.says = ""
	DirAccess.remove_absolute(kept)
	ChoiceDialog.reset()

	var java := JavaPlugin.new()
	ok("java_method_is_found", AndroidPlugin.has(java, "install_apk") and not AndroidPlugin.has(java, "share_file") and not java.has_method("install_apk"))
	ok("stand_in_and_no_plugin", AndroidPlugin.has(plugin, "install_apk") and not AndroidPlugin.has(null, "install_apk"))

	# ---- a slow line finishes, a stalled one gives up, and the dialog shows how far it is (the limit is on silence, not on length)
	UC.stall_s = 1.0
	var t0 := Time.get_ticks_msec()
	d = await UC.download(self, {"url": base + "/slow/file.apk", "sha256": sha, "size": 28}, "slow.apk")
	ok("download_slow_line_finishes", d.ok and Time.get_ticks_msec() - t0 > 2000, str(d))
	t0 = Time.get_ticks_msec()
	d = await UC.download(self, {"url": base + "/stall/file.apk", "sha256": sha, "size": 28}, "stall.apk")
	ok("download_stall_gives_up", not d.ok and d.error == "download" and Time.get_ticks_msec() - t0 < 10000 and not FileAccess.file_exists(UC.dir().path_join("stall.apk.part")), str(d))
	UC.stall_s = 30.0
	host.cfg.set_value("portal", "update_url", base + "/slow/manifest.json")
	flow = UpdateFlow.new(host)
	flow.build_override = 5
	flow.platform_override = "android"
	flow.plugin = plugin
	await flow.start()
	ChoiceDialog.reset()
	plugin.calls.clear()
	flow._download() # not awaited: the dialog is read while it runs
	var shown := ""
	for i in 600:
		await create_timer(0.02).timeout
		var sizes: Node = ChoiceDialog.current().find_child("update_size", true, false) if ChoiceDialog.current() != null else null
		if sizes != null and (sizes as Label).text.contains("MB"):
			shown = (sizes as Label).text
			break
	ok("flow_download_shows_progress", shown.contains(" of ") and ChoiceDialog.current().find_child("update_bar", true, false) != null, shown)
	if ChoiceDialog.current() != null:
		ChoiceDialog.current().cancel()
	for i in 20:
		await process_frame
	ok("flow_cancel_is_quiet", not flow.busy and dialogs() == 0 and plugin.calls.is_empty(), "busy=%s dialogs=%d" % [flow.busy, dialogs()])
	ChoiceDialog.reset()

	# ---- Linux: the same check, but the card only sends the player to the download page; nothing is downloaded or written
	var page := "https://tetherwalk.com/#download"
	ok("linux_platform_named", OS.get_name() != "Linux" or UC.platform_id() == "linux", UC.platform_id())
	ok("linux_newer_without_a_file", UC.decide(parsed, 5, "linux").state == UC.NEWER and not parsed.files.has("linux"), str(UC.decide(parsed, 5, "linux")))
	ok("linux_same_and_older_none", UC.decide(parsed, 2410, "linux").state == UC.NONE and UC.decide(parsed, 3000, "linux").state == UC.NONE)
	ok("linux_offline_and_broken", UC.decide({"unreachable": true}, 5, "linux").state == UC.OFFLINE and UC.decide({"ok": false, "error": "x"}, 5, "linux").state == UC.BROKEN)
	ok("unshipped_platform_quiet", UC.decide(parsed, 5, "macos").state == UC.DISABLED)
	var opened: Array = []
	var files_before := user_files()
	host.running = false
	var linux := func(manifest_base: String, build := 5, answer := OK) -> RefCounted:
		ChoiceDialog.reset()
		host.cfg.set_value("portal", "update_url", manifest_base + "/manifest.json")
		var f := UpdateFlow.new(host)
		f.build_override = build
		f.platform_override = "" if OS.get_name() == "Linux" else "linux" # on a Linux PC, the app's own answer
		f.set("shell_open", func(u: String) -> int:
			opened.append(u)
			return answer)
		return f
	flow = linux.call(base + "/good")
	await flow.start()
	await process_frame
	ok("linux_card", button("update_page") != null and button("update_later") != null and button("update_now") == null, str(ChoiceDialog.current()))
	ok("linux_card_writes_the_address", shown_text().contains(page) and shown_text().contains("99999"), shown_text())
	press("update_page")
	await process_frame
	ok("linux_opens_the_download_page", opened == [page] and dialogs() == 0, "%s dialogs=%d" % [opened, dialogs()])
	flow.offer()
	ok("linux_not_offered_again_after_opening", dialogs() == 0)

	opened.clear()
	flow = linux.call(base + "/good", 5, FAILED)
	await flow.start()
	await process_frame
	press("update_page")
	await process_frame
	ok("linux_no_browser_shows_the_address", button("update_ok") != null and shown_text().contains(page), shown_text())

	flow = linux.call(base + "/good")
	await flow.start()
	await process_frame
	press("update_later")
	await process_frame
	flow.offer()
	ok("linux_later_is_kept", dialogs() == 0 and flow.declined == "99999", flow.declined)

	host.running = true
	flow = linux.call(base + "/good")
	await flow.start()
	ok("linux_never_during_a_game", dialogs() == 0 and not flow.pending.is_empty())
	host.running = false
	flow.offer()
	await process_frame
	ok("linux_offered_back_in_the_lobby", button("update_page") != null)

	for c in [["same", base + "/same", 99999, "You have the latest version."], ["older", base + "/good", 100000, "You have the latest version."],
			["offline", closed + "/good", 5, "Could not check for updates. Try again later."], ["unsigned", base + "/unsigned", 5, "Could not check for updates. Try again later."],
			["badly_signed", base + "/wrongkey", 5, "Could not check for updates. Try again later."]]:
		flow = linux.call(c[1], c[2])
		await flow.start()
		ok("linux_%s_quiet_at_launch" % c[0], dialogs() == 0, shown_text())
		await flow.manual()
		await process_frame
		ok("linux_%s_manual_answers" % c[0], button("update_ok") != null and shown_text().contains(c[3]), shown_text())
	flow = linux.call(base + "/good")
	await flow.manual()
	await process_frame
	ok("linux_manual_newer", button("update_page") != null)
	ok("linux_writes_nothing", user_files() == files_before, "%s -> %s" % [files_before, user_files()])
	ChoiceDialog.reset()

	var fl := UC.flatten(["Tetherwalk/", "Tetherwalk/Tetherwalk.exe", "Tetherwalk/data/a.bin"])
	ok("flatten_strips_one_folder", fl["Tetherwalk/Tetherwalk.exe"] == "Tetherwalk.exe" and fl["Tetherwalk/data/a.bin"] == "data/a.bin", str(fl))
	fl = UC.flatten(["Tetherwalk.exe", "data/a.bin"])
	ok("flatten_keeps_flat", fl["data/a.bin"] == "data/a.bin")
	ok("safe_entry", UC.safe_entry("data/a.bin") and not UC.safe_entry("../x") and not UC.safe_entry("/x") and not UC.safe_entry("a\\b") and not UC.safe_entry("C:x"))
	var script := UC.windows_script(4242, "C:\\u\\staged", "C:\\Games\\Tw's", "Tetherwalk.exe")
	ok("windows_script", script.contains("Wait-Process -Id 4242") and script.contains("'C:\\Games\\Tw''s'") and script.contains("Start-Process"), script)
	ok("windows_script_tries_again_and_always_starts", script.contains("catch { Start-Sleep") and script.count("{") == script.count("}") and script.strip_edges().get_slice("\n", script.strip_edges().count("\n")).begins_with("Start-Process"), script)

	print("UPD done failed=%d" % failed)
	quit(1 if failed > 0 else 0)
