# SPDX-License-Identifier: GPL-3.0-or-later

# Headless check of "Prepare OBS" (phase OBS-AUTO, run by portal/check.mjs and, in driver mode, by
# portal/obs-ws.test.mjs. Two modes:
#  - no OBSWS_CASES: the pure checks (protocol helpers, the overlay's rectangles, the scene plan, the page) with no OBS at all. Prints
#    "OBSWS name=ok|FAIL detail" and "OBSWS done failed=N". COOP_PORTAL_CFG must point at a scratch cfg (check.mjs sets it).
#  - OBSWS_CASES=<json file>: the driver. Runs the cases against the fake obs-websocket servers the Node test started and prints one
#    "OBSWS_RESULT <json>" line per run, which the Node test then judges. Needs no cfg and touches no setting.
extends SceneTree

const ObsPrefs := preload("res://obs_prefs.gd")
const ObsWs := preload("res://obs_ws.gd")
const ObsSetup := preload("res://obs_setup.gd")
const ObsControl := preload("res://obs_control.gd")
const ObsPage := preload("res://obs_page.gd")
const BetaScope := preload("res://beta_scope.gd")

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("OBSWS %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func near(a: float, b: float, eps := 0.01) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	BetaScope.active = false
	var cases := OS.get_environment("OBSWS_CASES")
	if cases != "":
		await drive(cases)
	else:
		await checks()
		print("OBSWS done failed=%d" % failed)
	quit(0)


# ---- the driver (portal/obs-ws.test.mjs) -----------------------------------------------------------------------------------------------

# cases: [{id, op: "prepare" | "cameras" | "open" | "auth" | "rects" | "request", runs: [overrides, ...], ...options}]. One result line per run:
# the case is run once per entry of `runs` (default: once), each entry's keys replacing the case's own for that run.
func drive(path: String) -> void:
	var cases: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not cases is Array:
		print("OBSWS_RESULT %s" % JSON.stringify({"id": "?", "error": "bad cases file"}))
		return
	for base in cases:
		var runs: Array = base.get("runs", [{}])
		for run in runs.size():
			var c: Dictionary = base.duplicate()
			c.merge(runs[run], true)
			var out := {"id": c.id, "run": run}
			match str(c.op):
				"auth":
					out["result"] = {"secret": ObsWs.secret(c.password, c.salt), "auth": ObsWs.auth_string(c.password, c.salt, c.challenge)}
				"rects":
					var table := {}
					for fmt in ObsSetup.FORMATS:
						for screen in ["gba", "ds"]:
							for mirror in [false, true]:
								for preset in ObsSetup.PRESETS:
									table["%s|%s|%s|%s" % [fmt, screen, mirror, preset]] = ObsSetup.rects(fmt, screen, mirror, preset)
					out["result"] = table
				"open":
					var ws := ObsWs.new()
					var r: Dictionary = await ws.open(int(c.port), str(c.get("password", "")))
					if r.ok:
						var v: Dictionary = await ws.request("GetVersion")
						r["version_ok"] = v.ok
					ws.close()
					out["result"] = r
				"request":
					var ws2 := ObsWs.new()
					var r2: Dictionary = await ws2.open(int(c.port), str(c.get("password", "")))
					if r2.ok:
						r2 = await ws2.request(str(c.type), c.get("data", {}), int(c.get("timeout", 3000)))
					ws2.close()
					out["result"] = r2
				"cameras":
					out["result"] = await ObsSetup.list_cameras(options(c))
				"prepare":
					out["result"] = await ObsSetup.prepare(options(c))
				_:
					out["error"] = "unknown op"
			print("OBSWS_RESULT %s" % JSON.stringify(out))


func options(c: Dictionary) -> Dictionary:
	var prefs := ObsPrefs.new()
	prefs.port = int(c.get("scene_port", ObsPrefs.DEFAULT_PORT))
	prefs.set_value("screen", c.get("screen", "gba"))
	prefs.set_value("mirror", c.get("mirror", false) == true)
	for k in c.get("prefs", {}):
		prefs.set_value(k, c.prefs[k])
	return {"port": int(c.port), "password": str(c.get("password", "")), "format": str(c.get("format", "landscape")), "preset": str(c.get("preset", "side")),
		"camera_device": str(c.get("camera_device", "")), "theme_url": str(c.get("theme_url", "")), "os": str(c.get("os", "Windows")), "prefs": prefs}


# ---- the pure checks -------------------------------------------------------------------------------------------------------------------

func rect_in(inner: Dictionary, outer: Dictionary) -> bool:
	return inner.x >= outer.x - 0.01 and inner.y >= outer.y - 0.01 and inner.x + inner.w <= outer.x + outer.w + 0.01 and inner.y + inner.h <= outer.y + outer.h + 0.01


func overlap(a: Dictionary, b: Dictionary) -> bool:
	return a.x < b.x + b.w - 0.01 and b.x < a.x + a.w - 0.01 and a.y < b.y + b.h - 0.01 and b.y < a.y + a.h - 0.01


# A fake scene list: applies SetSceneItemIndex requests like OBS does (the item moves to that index, the others shift)
func apply_order(items: Array, reqs: Array) -> Array:
	var list: Array = items.duplicate(true)
	list.sort_custom(func(a, b): return int(a.sceneItemIndex) < int(b.sceneItemIndex))
	for r in reqs:
		var from := -1
		for i in list.size():
			if int(list[i].sceneItemId) == int(r.requestData.sceneItemId):
				from = i
		var moved: Dictionary = list.pop_at(from)
		list.insert(int(r.requestData.sceneItemIndex), moved)
	return list


func checks() -> void:
	# ---- the handshake's proof (the same vector portal/obs-ws.test.mjs checks against node's crypto) ----
	ok("auth_vector", ObsWs.secret("supersecretpassword", "lM1GncleQOaCu9lT1yeUZhFYnqhsLLP1G5lAGo3ixaI=") == "H1IfVz1pSREUQzbFTVnX/Tyb+gMhMik5x7yUBCY0PTs="
		and ObsWs.auth_string("supersecretpassword", "lM1GncleQOaCu9lT1yeUZhFYnqhsLLP1G5lAGo3ixaI=", "+IxH4CnCiqpX1rZDXWmcA4+vBJmp9sNQVJAkkM4mR1I=") == "7BqtQEPd2Zs7kPP/eigiD8ZA24qx0AtupHYbJ2VHoyE=")
	ok("auth_vector_unicode", ObsWs.auth_string("pässwörd ✓", "saltsalt", "challenge") == "sIM0nXZGmfsQHun22pi9FOVGON6tB9+/vCc4RgC94Po=")
	ok("major_of_a_version", ObsWs.major("5.5.2") == 5 and ObsWs.major("4.9.1") == 4 and ObsWs.major("") == 0 and ObsWs.major("x") == 0 and ObsWs.major(5) == 5)
	ok("every_error_code_has_words", ObsWs.CODES.all(func(code): return ObsPrefs.labels().has("auto_err_" + code)))
	# ---- the rectangles, in layout pixels ----
	var r := ObsSetup.rects("landscape", "gba", false, "side")
	ok("rects_landscape_side", near(r.game.x, 14.4) and near(r.game.y, 84.0) and near(r.game.w, 1280.0) and near(r.game.h, 853.28) and near(r.cam.x, 1306.4) and near(r.cam.y, 14.4)
		and near(r.cam.w, 599.2) and near(r.cam.h, 337.05) and r.canvas.w == 1920 and r.canvas.h == 1080, JSON.stringify(r))
	var rm := ObsSetup.rects("landscape", "gba", true, "side")
	ok("rects_landscape_mirror", near(rm.game.x, 625.6) and near(rm.cam.x, 14.4), JSON.stringify(rm))
	var rc := ObsSetup.rects("landscape", "gba", false, "top-left")
	ok("rects_corner_top_left", near(rc.cam.x, 46.4) and near(rc.cam.y, 116.0) and near(rc.cam.w, 400.0) and near(rc.cam.h, 225.0), JSON.stringify(rc))
	var rv := ObsSetup.rects("vertical", "gba", false, "side")
	ok("rects_vertical_side", near(rv.game.w, 1080.0) and near(rv.game.h, 720.0) and rv.canvas.h == 1920 and near(rv.cam.x, 14.4) and rv.cam.y > 720.0, JSON.stringify(rv))
	var all_ok := true
	var bad := ""
	for fmt in ObsSetup.FORMATS:
		for screen in ["gba", "ds"]:
			for mirror in [false, true]:
				for preset in ObsSetup.PRESETS:
					var q := ObsSetup.rects(fmt, screen, mirror, preset)
					var fits := rect_in(q.cam, q.canvas) and rect_in(q.game, q.canvas)
					if preset != "side":
						fits = fits and rect_in(q.cam, q.game) # a corner webcam sits inside the Game frame
					elif fmt == "landscape":
						fits = fits and not overlap(q.cam, q.game)
					if not fits:
						all_ok = false
						bad = "%s %s %s %s" % [fmt, screen, mirror, preset]
	ok("rects_every_combination_fits", all_ok, bad)
	# ---- the scene plan ----
	var kinds_win := ["browser_source", "window_capture", "dshow_input", "xcomposite_input", "v4l2_input", "av_capture_input", "macos-avcapture"]
	var sp := ObsSetup.spec({"format": "landscape", "preset": "top-right", "os": "Windows", "kinds": kinds_win, "overlay_url": "http://127.0.0.1:38125/view/scene?cam=top-right",
		"theme_url": "https://example.com/t", "camera_device": "cam-1"})
	ok("spec_names_and_order", sp.ok and sp.scene == "Tetherwalk" and sp.items.map(func(i): return i.name) == ["Tetherwalk game", "Tetherwalk camera", "Tetherwalk overlay", "Tetherwalk theme", "Tetherwalk theme me", "Tetherwalk theme partner"], JSON.stringify(sp))
	ok("spec_windows_kinds", sp.items[0].kind == "window_capture" and sp.items[0].settings.method == 2 and sp.items[1].kind == "dshow_input" and sp.items[1].settings.video_device_id == "cam-1"
		and sp.items[2].kind == "browser_source" and sp.items[3].kind == "browser_source")
	ok("spec_overlay_is_the_whole_canvas", sp.items[2].rect.w == 1920 and sp.items[2].rect.h == 1080 and sp.items[2].settings.width == 1920 and sp.items[2].settings.url.contains("cam=top-right"))
	ok("spec_game_is_fitted_inside", sp.items[0].bounds == ObsSetup.BOUNDS_INNER and near(sp.items[0].rect.w, 1280.0))
	var sp_mac := ObsSetup.spec({"format": "vertical", "os": "macOS", "kinds": ["browser_source", "window_capture", "av_capture_input"], "camera_device": "x"})
	ok("spec_macos_and_vertical", sp_mac.ok and sp_mac.scene == "Tetherwalk vertical" and sp_mac.items[1].kind == "av_capture_input" and sp_mac.items[2].settings.height == 1920)
	var sp_lin := ObsSetup.spec({"format": "landscape", "os": "Linux", "kinds": ["browser_source", "xcomposite_input", "v4l2_input"], "camera_device": "/dev/video0"})
	ok("spec_linux_kinds", sp_lin.ok and sp_lin.items[0].kind == "xcomposite_input" and sp_lin.items[1].kind == "v4l2_input" and sp_lin.items[1].settings.device_id == "/dev/video0")
	var sp_none := ObsSetup.spec({"format": "landscape", "os": "Windows", "kinds": kinds_win})
	ok("spec_no_camera_no_theme_are_off", sp_none.ok and not sp_none.items[1].enabled and not sp_none.items[3].enabled and sp_none.items[0].enabled and sp_none.items[2].enabled)
	var sp_small := ObsSetup.spec({"format": "landscape", "os": "Windows", "kinds": kinds_win, "canvas": {"w": 1280, "h": 720}, "camera_device": "c"})
	ok("spec_scales_to_a_smaller_canvas", sp_small.ok and near(sp_small.scale, 2.0 / 3.0, 0.0001) and sp_small.items[2].rect.w == 1280 and near(sp_small.items[0].rect.w, 1280.0 * 2.0 / 3.0))
	var sp_bad := ObsSetup.spec({"format": "vertical", "os": "Windows", "kinds": kinds_win, "canvas": {"w": 1920, "h": 1080}})
	ok("spec_refuses_the_wrong_canvas", not sp_bad.ok and sp_bad.error == "canvas" and sp_bad.detail == "1920x1080|1080x1920")
	ok("spec_refuses_a_missing_kind", ObsSetup.spec({"os": "Windows", "kinds": ["browser_source"]}).error == "no_kind"
		and ObsSetup.spec({"os": "Windows", "kinds": ["browser_source", "window_capture"], "camera_device": "x"}).detail == "camera")
	# ---- the first batch ----
	var empty := ObsSetup.create_requests(sp, {})
	var types: Array = empty.requests.map(func(q): return q.requestType)
	ok("create_all_from_nothing", types == ["CreateScene", "CreateInput", "CreateInput", "CreateInput", "CreateInput"], str(types))
	var have := {"Tetherwalk game": "window_capture", "Tetherwalk camera": "dshow_input", "Tetherwalk overlay": "browser_source", "Tetherwalk theme": "browser_source"}
	var in_scene := {"Tetherwalk game": 1, "Tetherwalk camera": 2, "Tetherwalk overlay": 3, "Tetherwalk theme": 4}
	var again := ObsSetup.create_requests(sp, {"scene_exists": true, "inputs": have, "scene_items": in_scene})
	ok("create_nothing_when_it_exists", again.requests.all(func(q): return q.requestType == "SetInputSettings"), str(again))
	var lost := ObsSetup.create_requests(sp, {"scene_exists": true, "inputs": have, "scene_items": {"Tetherwalk game": 1}})
	ok("create_puts_a_lost_item_back", lost.requests.filter(func(q): return q.requestType == "CreateSceneItem").size() == 3 and lost.requests.all(func(q): return q.requestType != "CreateInput"))
	var taken := ObsSetup.create_requests(sp, {"scene_exists": true, "inputs": {"Tetherwalk game": "image_source"}, "scene_items": {}})
	ok("create_refuses_a_foreign_source_with_our_name", taken.get("error") == "name_taken" and taken.detail == "Tetherwalk game")
	var no_cam := ObsSetup.create_requests(sp_none, {})
	ok("create_skips_what_is_not_wanted", no_cam.requests.size() == 3 and no_cam.requests.all(func(q): return q.requestType != "CreateInput" or q.requestData.inputName != "Tetherwalk camera"))
	var off_now := ObsSetup.create_requests(sp_none, {"scene_exists": true, "inputs": have, "scene_items": in_scene})
	ok("create_leaves_an_unwanted_existing_source_alone", off_now.requests.all(func(q): return q.requestData.get("inputName", "") != "Tetherwalk camera"))
	# ---- placing ----
	var wide := ObsSetup.transform_of(sp.items[1], {"w": 1920, "h": 1080})
	ok("transform_wide_camera_is_cropped_at_the_sides", wide.boundsType == ObsSetup.BOUNDS_STRETCH and wide.cropLeft == wide.cropRight and wide.cropLeft == 0 and wide.cropTop == 0, JSON.stringify(wide))
	var square := ObsSetup.transform_of(sp.items[1], {"w": 1000, "h": 1000})
	ok("transform_square_camera_is_cropped_top_and_bottom", square.cropLeft == 0 and square.cropTop == square.cropBottom and square.cropTop == 219, JSON.stringify(square))
	var tall := ObsSetup.transform_of(ObsSetup.spec({"format": "landscape", "preset": "side", "os": "Windows", "kinds": kinds_win, "camera_device": "c"}).items[1], {"w": 1920, "h": 1080})
	ok("transform_a_16_9_hole_with_a_16_9_camera_is_not_cropped", tall.cropLeft + tall.cropRight + tall.cropTop + tall.cropBottom <= 2, JSON.stringify(tall))
	var unknown := ObsSetup.transform_of(sp.items[1])
	ok("transform_unknown_size_scales_to_outer_bounds_and_crops", unknown.boundsType == ObsSetup.BOUNDS_OUTER and unknown.cropToBounds == true)
	var gt := ObsSetup.transform_of(sp.items[0])
	ok("transform_game_is_scaled_inside", gt.boundsType == ObsSetup.BOUNDS_INNER and gt.alignment == 5 and near(gt.positionX, 14.4) and near(gt.boundsWidth, 1280.0) and not gt.has("cropToBounds"))
	var fit := ObsSetup.fit_requests(sp, {"Tetherwalk game": 1, "Tetherwalk overlay": 3})
	ok("fit_only_what_is_in_the_scene", fit.size() == 4 and fit.all(func(q): return [1, 3].has(q.requestData.sceneItemId)))
	# ---- the order ----
	var rev: Array = []
	var names := ["Tetherwalk theme", "My chat", "Tetherwalk overlay", "My alert", "Tetherwalk camera", "Tetherwalk game"]
	for i in names.size():
		rev.append({"sceneItemId": 10 + i, "sceneItemIndex": i, "sourceName": names[i]})
	var oreq := ObsSetup.order_requests(sp, rev)
	var after := apply_order(rev, oreq).map(func(x): return x.sourceName)
	var mine_after := after.filter(func(n): return n.begins_with("Tetherwalk"))
	var user_after := after.filter(func(n): return n.begins_with("My"))
	ok("order_fixes_our_items", mine_after == ["Tetherwalk game", "Tetherwalk camera", "Tetherwalk overlay", "Tetherwalk theme"] and user_after == ["My chat", "My alert"], str(after))
	var fine: Array = []
	var good := ["Tetherwalk game", "My chat", "Tetherwalk camera", "Tetherwalk overlay", "My alert", "Tetherwalk theme"]
	for i in good.size():
		fine.append({"sceneItemId": 20 + i, "sceneItemIndex": i, "sourceName": good[i]})
	ok("order_does_nothing_when_it_is_right", ObsSetup.order_requests(sp, fine).is_empty())
	ok("order_nothing_when_nothing_of_ours", ObsSetup.order_requests(sp, [{"sceneItemId": 1, "sceneItemIndex": 0, "sourceName": "x"}]).is_empty())
	# ---- the address of the overlay ----
	var prefs := ObsPrefs.new()
	prefs.set_value("style", "modern")
	ok("url_side_has_no_cam", not ObsSetup.overlay_url(prefs, "landscape", "side", true).contains("cam=") and ObsSetup.overlay_url(prefs, "landscape", "side", true).contains("style=modern"))
	ok("url_corner", ObsSetup.overlay_url(prefs, "landscape", "bottom-left", true).ends_with("cam=bottom-left") and ObsSetup.overlay_url(prefs, "landscape", "bottom-left", true).contains("style=modern"))
	ok("url_no_camera_is_off", ObsSetup.overlay_url(prefs, "landscape", "top-left", false).ends_with("cam=off"))
	var vu := ObsSetup.overlay_url(prefs, "vertical", "top-left", true)
	ok("url_vertical", vu.contains("format=vertical") and vu.contains("cam=top-left") and vu.count("cam=") == 1, vu)
	prefs.set_value("cam", "top-right")
	ok("url_replaces_the_pages_own_cam", ObsSetup.overlay_url(prefs, "landscape", "side", true).count("cam=") == 0 and ObsSetup.overlay_url(prefs, "landscape", "bottom-right", true).count("cam=") == 1)
	ok("pick_window", ObsSetup.pick_window([{"itemName": "Notes", "itemValue": "a"}, {"itemName": "Tetherwalk (DEBUG)", "itemValue": "b:c:d"}]) == "b:c:d" and ObsSetup.pick_window([{"itemName": "x", "itemValue": "y"}]) == "")
	# ---- the saved fields ----
	ok("clean_ws_port", ObsPrefs.clean_ws_port(4455) == 4455 and ObsPrefs.clean_ws_port(0) == 4455 and ObsPrefs.clean_ws_port(70000) == 4455 and ObsPrefs.clean_ws_port("x") == 4455 and ObsPrefs.clean_ws_port(1.0) == 1)
	ok("clean_theme_url", ObsPrefs.clean_theme_url("https://a.b/c?d=1") == "https://a.b/c?d=1" and ObsPrefs.clean_theme_url("javascript:alert(1)") == "" and ObsPrefs.clean_theme_url("https://a b") == ""
		and ObsPrefs.clean_theme_url("file:///x") == "" and ObsPrefs.clean_theme_url(" https://a.b ") == "https://a.b" and ObsPrefs.clean_theme_url("https://" + "a".repeat(600)) == "" and ObsPrefs.clean_theme_url(5) == "")
	var sv := ObsPrefs.new()
	sv.ws_port = 4466
	sv.cam_device = "dev-1"
	sv.cam_name = "My camera"
	sv.setup_format = "vertical"
	sv.theme_url = "https://x.y/z"
	sv.set_value("cam", "bottom-right")
	var cfg := ConfigFile.new()
	sv.save_to(cfg)
	var back := ObsPrefs.new()
	back.load_from(cfg)
	ok("prefs_round_trip", back.ws_port == 4466 and back.cam_device == "dev-1" and back.cam_name == "My camera" and back.setup_format == "vertical" and back.theme_url == "https://x.y/z" and back.value("cam") == "bottom-right")
	ok("prefs_have_no_password", not cfg.encode_to_text().to_lower().contains("password"))
	var hand := ConfigFile.new()
	hand.set_value("obs", "ws_port", "x")
	hand.set_value("obs", "setup_format", "sideways")
	hand.set_value("obs", "theme_url", "ftp://x")
	hand.set_value("obs", "cam", "middle")
	var hp := ObsPrefs.new()
	hp.load_from(hand)
	ok("prefs_hand_edited_cfg_is_cleaned", hp.ws_port == 4455 and hp.setup_format == "landscape" and hp.theme_url == "" and hp.value("cam") == "side")
	ok("cam_is_a_url_choice", ObsPrefs.new().query() == "" and (func():
		var p := ObsPrefs.new()
		p.set_value("cam", "top-left")
		return p.query() == "cam=top-left").call())
	# ---- the words ----
	var L := ObsPrefs.labels()
	var msgs_ok := true
	for code in ObsWs.CODES:
		var m := ObsControl.setup_message({"ok": false, "error": code, "detail": ""})
		msgs_ok = msgs_ok and m.title == L.auto_err_title and m.body == L["auto_err_" + code]
	ok("message_per_error_code", msgs_ok)
	var mc := ObsControl.setup_message({"ok": false, "error": "canvas", "detail": "1920x1080|1080x1920"})
	var mr := ObsControl.setup_message({"ok": false, "error": "request", "detail": "CreateInput|601|Already exists"})
	var mn := ObsControl.setup_message({"ok": false, "error": "name_taken", "detail": "Tetherwalk game"})
	var mk := ObsControl.setup_message({"ok": false, "error": "no_kind", "detail": "camera"})
	ok("message_with_details", mc.body.contains("1920x1080") and mc.body.contains("1080x1920") and mr.body.contains("CreateInput") and mr.body.contains("601") and mn.body.contains("Tetherwalk game") and mk.body == L.auto_err_no_kind_camera
		and ObsControl.setup_message({"ok": false, "error": "something_new"}).body == L.auto_err_closed)
	var done := ObsControl.setup_message({"ok": true, "scene": "Tetherwalk", "created": ["Tetherwalk", "Tetherwalk game"], "updated": [], "notes": ["window", "camera_size"]})
	ok("message_done", done.title == L.auto_done_title and done.body.contains("Tetherwalk game") and done.body.contains(L.auto_none) and done.body.contains(L.auto_note_window) and done.body.contains(L.auto_note_camera_size))
	ok("ft_done_says_to_pick_the_scene_and_when_to_air_it", done.body.contains("Scenes list") and done.body.contains("room code"), done.body)
	ok("ft_no_camera_found_says_what_to_do", ObsControl.setup_message({"ok": false, "error": "no_camera"}).body.contains("Find cameras"))
	ok("ft_missing_source_kind_says_what_to_do", mk.body.contains("Video Capture Device") and ObsControl.setup_message({"ok": false, "error": "no_kind", "detail": "game"}).body.contains("by hand")
		and mr.body.contains("by hand"), mk.body)
	# ---- nothing listens: OBS is not running ----
	var ws := ObsWs.new()
	var un: Dictionary = await ws.open(9, "")
	ok("open_unreachable_when_nothing_listens", not un.ok and un.error == "unreachable", JSON.stringify(un))
	ok("cameras_unreachable_is_an_error_not_a_crash", (await ObsSetup.list_cameras({"port": 9})).error == "unreachable")
	# ---- the page ----
	var control := ObsControl.new()
	root.add_child(control)
	control.setup(ConfigFile.new(), "")
	control.set_port(38127)
	control.set_enabled(true)
	control.setup_os = "Windows"
	var box := VBoxContainer.new()
	root.add_child(box)
	ObsPage.fill(box, func(): pass)
	var info: Variant = box.find_child("ObsAutoInfo", true, false)
	var wsp: Variant = box.find_child("ObsWsPort", true, false)
	var pw: Variant = box.find_child("ObsWsPassword", true, false)
	var cam: Variant = box.find_child("ObsCamera", true, false)
	var pos: Variant = box.find_child("ObsCamPosition", true, false)
	var fmt: Variant = box.find_child("ObsCanvas", true, false)
	var th: Variant = box.find_child("ObsThemeUrl", true, false)
	var go: Variant = box.find_child("ObsPrepare", true, false)
	var find: Variant = box.find_child("ObsFindCameras", true, false)
	ok("page_has_the_prepare_section", info is Button and wsp is SpinBox and pw is LineEdit and cam is OptionButton and pos is OptionButton and fmt is OptionButton and th is LineEdit and go is Button and find is Button)
	if not (info is Button and wsp is SpinBox and pw is LineEdit and cam is OptionButton and pos is OptionButton and fmt is OptionButton and th is LineEdit and go is Button and find is Button):
		return
	ok("page_info_button_and_no_inline_explanation", info.text == "i" and box.find_child("ObsAutoHead", true, false) is HBoxContainer and go.text == L.auto_button and not (box.find_children("*", "Label", true, false).any(func(l): return l.text == L.auto_info)))
	ok("page_password_is_secret_and_default_port", pw.secret and pw.text == "" and wsp.value == 4455 and wsp.min_value == 1 and wsp.max_value == 65535)
	ok("page_camera_starts_with_no_camera", cam.item_count == 1 and cam.get_item_text(0) == L.auto_no_camera and cam.selected == 0)
	ok("page_position_has_the_five_presets", pos.item_count == 5 and pos.get_item_text(0) == Lang_t("Beside the game") and pos.get_item_text(4) == Lang_t("Over the game, bottom right") and pos.selected == 0)
	ok("page_canvas_has_both", fmt.item_count == 2 and fmt.selected == 0)
	ok("page_cam_choice_is_drawn_once", box.find_children("*", "OptionButton", true, false).filter(func(o): return o.get_item_count() == 5 and o.get_item_text(0) == Lang_t("Beside the game")).size() == 1)
	# picking things on the page reaches the controller
	pos.item_selected.emit(2)
	ok("page_position_reaches_the_prefs", control.prefs.value("cam") == "top-right")
	fmt.item_selected.emit(1)
	wsp.value_changed.emit(4466.0)
	ok("page_format_and_port_reach_the_prefs", control.prefs.setup_format == "vertical" and control.prefs.ws_port == 4466)
	pw.text_changed.emit("secret!")
	ok("page_password_stays_in_memory", control.ws_password == "secret!" and not control.prefs.has_method("password"))
	control.set_theme_url("https://example.com/theme")
	ok("controller_theme_and_camera", control.prefs.theme_url == "https://example.com/theme")
	control.set_camera("dev-9", "Cam nine")
	ok("controller_camera", control.prefs.cam_device == "dev-9" and control.prefs.cam_name == "Cam nine")
	var rebuilt := VBoxContainer.new()
	root.add_child(rebuilt)
	ObsPage.fill(rebuilt, func(): pass)
	var cam2: OptionButton = rebuilt.find_child("ObsCamera", true, false)
	ok("page_keeps_a_saved_camera_visible", cam2.item_count == 2 and cam2.get_item_text(1) == "Cam nine" and cam2.selected == 1)
	# pressing the button with nothing listening gives words, never a crash
	control.set_ws_port(9)
	var res: Dictionary = await control.prepare_obs()
	var msg := ObsControl.setup_message(res)
	ok("prepare_without_obs_says_why", not res.ok and res.error == "unreachable" and msg.title == L.auto_err_title and msg.body == L.auto_err_unreachable and not control.setup_busy)
	var again_res: Dictionary = await control.find_cameras()
	ok("find_cameras_without_obs_says_why", not again_res.ok and again_res.error == "unreachable" and control.cameras.is_empty())
	var off := VBoxContainer.new()
	root.add_child(off)
	control.set_enabled(false)
	ObsPage.fill(off, func(): pass)
	ok("page_without_the_view_asks_to_turn_it_on", off.find_child("ObsPrepare", true, false) == null and off.find_child("ObsAutoInfo", true, false) is Button)


func Lang_t(s: String) -> String:
	return preload("res://lang.gd").t(s)
