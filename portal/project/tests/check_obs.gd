# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const ObsPrefs := preload("res://obs_prefs.gd")
const ObsState := preload("res://obs_state.gd")
const ObsServer := preload("res://obs_server.gd")
const ObsControl := preload("res://obs_control.gd")
const ObsPage := preload("res://obs_page.gd")
const ObsAssets := preload("res://obs_assets.gd")
const PL := preload("res://pokelink_feed.gd")
const ExtrasPrefs := preload("res://extras_prefs.gd")
const BetaScope := preload("res://beta_scope.gd")
const ObsImport := preload("res://obs_import.gd")
const ObsSetup := preload("res://obs_setup.gd")
const ObsThemes := preload("res://obs_themes.gd")
const Notices := preload("res://notices.gd")
const RouteGuideData := preload("res://route_guide_data.gd")
const Catalog := preload("res://achievements_catalog.gd")

var failed := 0
var control: Node = null


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("OBS %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# One HTTP exchange with the server, pumping the server between reads (it is polled by hand here: no frames run in this script)
func http(port: int, raw: String) -> Dictionary:
	var c := StreamPeerTCP.new()
	if c.connect_to_host("127.0.0.1", port) != OK:
		return {"code": 0, "error": "connect"}
	var sent := false
	var buf := PackedByteArray()
	for _i in 600:
		control.server.poll()
		c.poll()
		var st := c.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED and not sent:
			c.put_data(raw.to_utf8_buffer())
			sent = true
		var n := c.get_available_bytes() if st == StreamPeerTCP.STATUS_CONNECTED else 0
		if n > 0:
			buf.append_array(c.get_data(n)[1])
		elif sent and st != StreamPeerTCP.STATUS_CONNECTED:
			break
		elif sent and not buf.is_empty() and st == StreamPeerTCP.STATUS_CONNECTED:
			pass
		OS.delay_msec(3)
	var text := buf.get_string_from_utf8()
	var split := text.find("\r\n\r\n")
	if split < 0:
		return {"code": 0, "error": "no response", "raw": text}
	var lines := text.substr(0, split).split("\r\n")
	var headers := {}
	for i in range(1, lines.size()):
		var kv := lines[i].split(": ", true, 1)
		headers[kv[0].to_lower()] = kv[1] if kv.size() > 1 else ""
	return {"code": int(lines[0].split(" ")[1]), "headers": headers, "body": text.substr(split + 4)}


func get_(port: int, path: String, extra := "") -> Dictionary:
	return http(port, "GET %s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n%s\r\n" % [path, port, extra])


func refused(ip: String, port: int) -> bool:
	var c := StreamPeerTCP.new()
	if c.connect_to_host(ip, port) != OK:
		return true
	for _i in 100:
		if is_instance_valid(control):
			control.server.poll()
		c.poll()
		if c.get_status() != StreamPeerTCP.STATUS_CONNECTING:
			break
		OS.delay_msec(10)
	var res := c.get_status() != StreamPeerTCP.STATUS_CONNECTED
	c.disconnect_from_host()
	return res


func sample_status() -> Dictionary:
	var nm := {"12": "Butterfree", "25": "Pikachu"}
	var am := {"16": "Route 101", "17": "Route 102", "18": "Route 103"}
	var me := {"p": [{"s": 12, "l": 14, "h": 5, "m": 40, "st": 8, "n": "Wing", "pv": 4294967295, "g": 1, "it": 13, "ty": [6, 2], "nt": 5}, {"s": 25, "l": 9, "h": 0, "m": 22}], "b": 5, "t": 90, "a": 16,
		"z": [[17, 12, 3, 0], [18, 25, 4, 1]], "d": [[25, 4, 18, "Zap", 77, 0, 20]], "nm": nm, "am": am, "tn": {"6": "Bug", "2": "Flying"}, "nn": {"5": "Bold"}, "im": {"13": "Oran Berry"}}
	var peer := {"p": [{"s": 25, "l": 7, "h": 12, "m": 22, "ty": [13], "nt": 0}], "b": 1, "t": 80, "a": 17, "z": [[17, 25, 5, 0]], "d": [], "nm": nm, "am": am,
		"tn": {"13": "Electric"}, "nn": {"0": "Hardy"}}
	return {"room": "ABCD1234", "in_room": true, "host": true, "settings": {"shared": {"soul_link": true, "permadeath": true}},
		"x": {"ob": {"me": me, "peer": peer}}}


func _init() -> void:
	BetaScope.active = false # these checks cover every game and option the code keeps; the public release's own offer is checked in ui/check_ui_core.gd (beta_scope_checks)
	var cfg := ConfigFile.new()
	# ---- off by default ----
	var pr := ObsPrefs.new()
	ok("off_by_default_prefs", not pr.enabled and pr.port == ObsPrefs.DEFAULT_PORT)
	ok("off_by_default_after_loading_an_empty_cfg", (func():
		var p := ObsPrefs.new()
		p.load_from(ConfigFile.new())
		return not p.enabled).call())
	ok("extras_call_has_no_ob_unless_asked", not ExtrasPrefs.new().lua_call().contains("ob") and ExtrasPrefs.new().lua_call(true).contains("ob=true"))
	control = ObsControl.new()
	root.add_child(control)
	control.setup(cfg, "")
	ok("server_not_listening_by_default", not control.is_on() and not control.wants_data() and not control.server.running())
	ok("assets_ship", FileAccess.file_exists("res://obs/index.html") and FileAccess.file_exists("res://obs/obs.js") and FileAccess.file_exists("res://obs/obs.css"))

	# ---- the source never binds anything but the loopback ----
	var src := FileAccess.get_file_as_string("res://obs_server.gd")
	var listens := src.count(".listen(")
	ok("source_listens_once_on_the_loopback_constant", listens == 1 and src.contains("listen(p, ObsPrefs.HOST)") and ObsPrefs.HOST == "127.0.0.1")
	ok("source_has_no_wildcard_address", not src.contains('"0.0.0.0"') and not src.contains('"*"') and not src.contains("connect_to_host"))

	# ---- prefs ----
	var bad := ConfigFile.new()
	bad.set_value("obs", "style", "neon")
	bad.set_value("obs", "scale", "9")
	bad.set_value("obs", "f_hp", "yes")
	bad.set_value("obs", "port", 80)
	bad.set_value("obs", "enabled", "true")
	bad.set_value("obs", "name_me", "  A very long name that goes beyond twenty characters  ")
	var p2 := ObsPrefs.new()
	p2.load_from(bad)
	ok("bad_cfg_values_become_defaults", p2.value("style") == "broadcast" and p2.value("scale") == "1" and p2.value("f_hp") == true and p2.port == ObsPrefs.DEFAULT_PORT and not p2.enabled,
		str(p2.values))
	ok("name_is_trimmed_and_capped", p2.name_me.length() <= 20 and not p2.name_me.begins_with(" "))
	p2.set_value("style", "modern")
	p2.set_value("scale", "2")
	p2.set_value("transparent", false)
	p2.set_value("f_hp", false)
	ok("url_carries_only_what_differs", p2.query() == "style=modern&scale=2&bg=solid&hp=false", p2.query())
	var p4 := ObsPrefs.new()
	p4.set_value("style", "orb")
	p4.set_value("slots", "3x2")
	ok("url_carries_the_style_and_the_party_slots", p4.query() == "style=orb&slots=3x2", p4.query())
	ok("view_url_is_loopback", p2.url("party").begins_with("http://127.0.0.1:%d/view/party?" % ObsPrefs.DEFAULT_PORT))
	# 5e: theme, slot style, scene options and the streamer's own words (plain text, capped, URL-encoded)
	var p5 := ObsPrefs.new()
	p5.set_value("theme", "carbon")
	p5.set_value("slot", "capsule")
	p5.set_value("theme", "neon")
	p5.set_value("title", "  <b>Soul\nLink</b> & co  ")
	p5.set_value("cta", 42)
	ok("text_is_cleaned_and_capped", p5.value("title") == "<b>Soul Link</b> & co" and p5.value("cta") == "" and ObsPrefs.clean_text("x".repeat(80)).length() == ObsPrefs.TEXT_MAX
		and ObsPrefs.clean_text("a\u0007b\tc") == "a b c", str(p5.values))
	ok("bad_theme_falls_back_to_none", p5.value("theme") == "none" and not p5.query().contains("theme="))
	ok("url_encodes_the_text_params", p5.query().contains("slot=capsule") and p5.query().contains("title=%3Cb%3ESoul%20Link%3C%2Fb%3E%20%26%20co") and not p5.query().contains("cta="), p5.query())
	ok("scene_is_a_view", ObsPrefs.VIEWS.has("scene") and p5.url("scene").contains("/view/scene?"))
	# The vertical scene is the scene's address plus format=vertical; the landscape scene carries no format; the choices are the page's
	var p6 := ObsPrefs.new()
	ok("ms3_landscape_scene_url_is_unchanged", p6.url("scene") == "http://127.0.0.1:%d/view/scene" % ObsPrefs.DEFAULT_PORT and not p6.query().contains("format"), p6.url("scene"))
	ok("ms3_vertical_url_is_the_scene_with_format_vertical", p6.url_vertical() == "http://127.0.0.1:%d/view/scene?format=vertical" % ObsPrefs.DEFAULT_PORT, p6.url_vertical())
	p6.set_value("screen", "ds")
	p6.set_value("mirror", true)
	p6.set_skin("neon") # a skin sets its bundled options, so the theme is chosen after it
	p6.set_value("theme", "carbon")
	p6.set_value("cta", "Follow")
	ok("ms3_vertical_url_carries_the_screen_mirror_theme_skin_and_text", p6.url_vertical() == "http://127.0.0.1:%d/view/scene?format=vertical&skin=neon&theme=carbon&screen=ds&mirror=true&cta=Follow" % ObsPrefs.DEFAULT_PORT, p6.url_vertical())
	ok("ms3_format_is_landscape_or_vertical_and_not_a_setting", ObsPrefs.FORMAT_DEFAULT == "landscape" and ObsPrefs.FORMAT_VERTICAL == "vertical" and not p6.values.has("format"))
	var saved := ConfigFile.new()
	p2.enabled = true
	p2.save_to(saved)
	var p3 := ObsPrefs.new()
	p3.load_from(saved)
	ok("prefs_round_trip", p3.enabled and p3.value("style") == "modern" and p3.value("f_hp") == false)

	# ---- the feed (pure) ----
	var st := sample_status()
	var feed := ObsState.build(st, ObsPrefs.new())
	ok("feed_live", feed.live == true and feed.me.party.size() == 2 and feed.partner.party.size() == 1)
	ok("feed_party_fields", feed.me.party[0].name == "Butterfree" and feed.me.party[0].nick == "Wing" and feed.me.party[0].hp == 5 and feed.me.party[0].status == ["psn"])
	ok("feed_badges_time_area", feed.me.badges == 2 and feed.partner.badges == 1 and feed.me.minutes == 90 and feed.me.area == "Route 101" and feed.partner.area == "Route 102")
	ok("feed_links_join_by_area", feed.links.size() == 2 and feed.links[0].me.name == "Butterfree" and feed.links[0].partner.name == "Pikachu"
		and feed.links[1].partner.is_empty() and feed.links[1].me.fallen == true and feed.links[0].area == "Route 102", str(feed.links))
	ok("feed_graveyard_and_deaths", feed.graveyard.size() == 1 and feed.graveyard[0].nick == "Zap" and feed.graveyard[0].side == "me" and feed.deaths.total == 1 and feed.deaths.partner == 0)
	# Personality, gender and held item (a snapshot without them, an older game, reads as 0 / "" / 0)
	var pa0: Dictionary = feed.me.party[0]
	var pa1: Dictionary = feed.me.party[1]
	ok("feed_party_pid_gender_item", pa0.pid == 4294967295 and pa0.gender == "female" and pa0.held_item == 13, str(pa0))
	ok("feed_party_types_nature_item_name", pa0.type_ids == [6, 2] and pa0.types == ["Bug", "Flying"] and pa0.nature_id == 5 and pa0.nature == "Bold" and pa0.item_name == "Oran Berry", str(pa0))
	ok("feed_party_without_types_nature_item_name_reads_as_unknown", pa1.type_ids == [] and pa1.types == [] and pa1.nature_id == -1 and pa1.nature == "" and pa1.item_name == "", str(pa1))
	ok("feed_party_without_the_new_fields_reads_as_unknown", pa1.pid == 0 and pa1.gender == "" and pa1.held_item == 0 and feed.partner.party[0].gender == "", str(pa1))
	var y0: Dictionary = feed.graveyard[0]
	ok("feed_graveyard_pid_gender_item", y0.pid == 77 and y0.gender == "male" and y0.held_item == 20 and y0.nick == "Zap", str(y0))
	var st_gender := sample_status()
	st_gender.x.ob.me.p[0].g = 2
	st_gender.x.ob.me.p[1].g = 3
	st_gender.x.ob.me.d = [[25, 4, 18, "Old"], [25, 4, 18, "New", 5, 3, 0]]
	var fg := ObsState.build(st_gender, ObsPrefs.new())
	ok("feed_gender_codes", fg.me.party[0].gender == "genderless" and fg.me.party[1].gender == "" and fg.graveyard[0].pid == 0 and fg.graveyard[0].gender == ""
		and fg.graveyard[1].pid == 5 and fg.graveyard[1].gender == "" and ObsState.gender_name("x") == "" and ObsState.gender_name(-1) == "" and ObsState.gender_name(0) == "male")
	pl_checks()
	ok("feed_challenge_flags", feed.challenge.soul_link and feed.challenge.permadeath)
	ok("feed_privacy_room_and_names_hidden", feed.room == "" and feed.me.label == "You" and feed.partner.label == "Partner" and not JSON.stringify(feed).contains("ABCD1234"))
	var open := ObsPrefs.new()
	open.set_value("show_room", true)
	open.set_value("show_names", true)
	open.name_me = "Player1"
	open.name_partner = "Player2"
	var f2 := ObsState.build(st, open)
	ok("feed_privacy_on_request", f2.room == "ABCD1234" and f2.me.label == "Player1" and f2.partner.label == "Player2")
	var st2 := sample_status()
	st2.x.ob.me.b = 7
	st2.x.ob.me.p[0].h = 30
	st2.x.ob.me.d.append([12, 14, 17, "Wing"])
	var f3 := ObsState.build(st2, ObsPrefs.new())
	ok("feed_follows_badge_hp_and_death_changes", f3.me.badges == 3 and f3.me.party[0].hp == 30 and f3.deaths.me == 2 and f3.graveyard.size() == 2)
	ok("feed_empty_without_a_game", not ObsState.build({}, ObsPrefs.new()).live)
	var st3 := sample_status()
	st3.x.ob.peer = {"p": [], "z": [], "d": [], "nm": [], "am": [], "b": 0, "t": 0, "a": 0} # Lua's json: an empty table is []
	ok("feed_tolerates_lua_empty_tables", ObsState.build(st3, ObsPrefs.new()).partner.party.is_empty())
	ok("status_bits", ObsState.status_names(0x03) == ["slp"] and ObsState.status_names(0x08) == ["psn"] and ObsState.status_names(0x40) == ["par"] and ObsState.status_names(0x88) == ["psn", "tox"])

	# ---- party icons: from the player's ROM (lib/obs.lua O:icon), decoded in memory, never on disk ----
	var px := ObsState.icon_png(test_icon())
	var im := Image.new()
	var loaded := im.load_png_from_buffer(px) == OK
	ok("icon_decodes_tiles_and_palette", loaded and im.get_width() == 32 and im.get_height() == 32
		and im.get_pixel(0, 0).is_equal_approx(Color(1, 0, 0, 1)) and im.get_pixel(1, 0).is_equal_approx(Color(0, 0, 1, 1))
		and im.get_pixel(2, 0).a == 0.0 and im.get_pixel(0, 8).a == 0.0)
	ok("icon_rejects_bad_input", ObsState.icon_png("zz").is_empty() and ObsState.icon_png(test_icon().replace("1f00", "1g00")).is_empty()
		and ObsState.icon_png(42).is_empty() and ObsState.icon_png(test_icon() + "00").is_empty())
	var cache := {}
	ObsState.take_icons({"x": {"ob": {"ic": {"12": test_icon(), "0": test_icon(), "x": test_icon(), "25": "bad", "5000": test_icon()}}}}, cache)
	ok("icons_are_cached_by_species_and_bad_ones_dropped", cache.keys() == [12])
	ok("feed_lists_the_icons_it_has", ObsState.build(st, ObsPrefs.new(), [25, 12]).icons == [12, 25] and ObsState.build(st, ObsPrefs.new()).icons == [])
	# the slot colour comes from the same icon bytes: the most used colour that is not too dark (pure blue is) nor too light
	ok("icon_tint_from_the_palette", ObsState.icon_tint(test_icon()) == "#ff0000" and ObsState.icon_tint("zz") == "" and ObsState.icon_tint(7) == "", ObsState.icon_tint(test_icon()))
	var grey_icon := "21" + "11".repeat(511) + "0000" + "1042" + "e003" + "0000".repeat(13) # almost all grey, two green pixels
	ok("icon_tint_prefers_a_colour_to_the_grey_outline", ObsState.icon_tint(grey_icon) == "#00ff00", ObsState.icon_tint(grey_icon))
	var tints := {}
	ObsState.take_icons({"x": {"ob": {"ic": {"12": test_icon(), "25": "bad"}}}}, {}, tints)
	ok("tints_cached_with_the_icons", tints == {12: "#ff0000"}, str(tints))
	var ft := ObsState.build(st, ObsPrefs.new(), [12], {12: "#ff0000", 25: "#00ff00"}, ["art1", "evil", "logo"])
	ok("feed_tints_only_for_icons_it_has_and_art_by_known_name", ft.tints == {"12": "#ff0000"} and ft.art == ["logo", "art1"], str([ft.tints, ft.art]))
	ok("feed_has_no_lives_without_the_rule", not feed.me.has("lives") and not feed.partner.has("lives"))
	var stl := sample_status()
	stl.x.ob.me["lives"] = 25
	stl.x.ob.me["lives_max"] = 20
	stl.x.ob.peer["lives"] = 7
	stl.x.ob.peer["lives_max"] = 0
	var fl := ObsState.build(stl, ObsPrefs.new())
	ok("feed_lives_pass_through_clamped", fl.me.lives == 20 and fl.me.lives_max == 20 and not fl.partner.has("lives"), str(fl.me))

	# ---- the server on the loopback ----
	var port := 40000 + (OS.get_process_id() % 5000)
	control.set_port(port)
	control.set_enabled(true)
	ok("turning_on_starts_the_server", control.is_on() and control.wants_data() and control.server.port == port and control.last_error == OK)
	control.on_status(st)
	var pages_ok := true
	var json_ok := true
	for v in ObsPrefs.VIEWS:
		var r := get_(port, "/view/" + v + "?style=modern")
		if r.code != 200 or not str(r.headers.get("content-type", "")).begins_with("text/html") or not r.body.contains('id="obs-root"'):
			pages_ok = false
			print("OBS   page %s -> %s" % [v, str(r.get("code"))])
		var j := get_(port, "/api/" + v)
		var data: Variant = JSON.parse_string(j.body) if j.code == 200 else null
		if not str(j.get("headers", {}).get("content-type", "")).begins_with("application/json") or not data is Dictionary or data.get("v") != 1:
			json_ok = false
			print("OBS   json %s -> %s" % [v, str(j.get("code"))])
	ok("every_view_serves_html", pages_ok)
	ok("every_view_serves_json", json_ok)
	ok("root_serves_the_all_view", get_(port, "/").code == 200)
	var js := get_(port, "/obs.js")
	var css := get_(port, "/obs.css")
	ok("assets_served", js.code == 200 and js.body.contains("parseParams") and str(js.headers["content-type"]).contains("javascript") and css.code == 200 and str(css.headers["content-type"]).begins_with("text/css"))
	var fnt := get_(port, "/obs-pixel.woff2")
	ok("pixel_font_served", fnt.code == 200 and str(fnt.headers["content-type"]) == "font/woff2" and fnt.body.begins_with("wOF2") and css.body.contains("/obs-pixel.woff2") and FileAccess.file_exists("res://obs/pixelify-sans-OFL.txt"))
	var state := get_(port, "/api/state")
	var sd: Dictionary = JSON.parse_string(state.body)
	ok("api_state_is_the_feed", sd.live == true and sd.me.party.size() == 2 and sd.links.size() == 2 and sd.graveyard.size() == 1)
	ok("api_party_is_smaller", not JSON.parse_string(get_(port, "/api/party").body).has("links"))
	var sti := sample_status()
	sti.x.ob.ic = {"12": test_icon()}
	control.on_status(sti)
	var icon := get_(port, "/icon/12.png")
	ok("icon_served_from_memory", icon.code == 200 and icon.headers.get("content-type") == "image/png" and int(icon.headers.get("content-length", "0")) == ObsState.icon_png(test_icon()).size()
		and icon.headers.get("cache-control") == "no-store", str(icon.get("headers")))
	feed_api_routes(port, "icon")
	ok("icon_listed_in_the_feed", JSON.parse_string(get_(port, "/api/party").body).icons == [12.0] and JSON.parse_string(get_(port, "/api/state").body).icons == [12.0])
	ok("icon_unknown_or_bad_is_404", get_(port, "/icon/25.png").code == 404 and get_(port, "/icon/x.png").code == 404 and get_(port, "/icon/12.gif").code == 404
		and get_(port, "/icon/../obs.js").code == 404)
	ok("no_icon_file_on_disk", not DirAccess.dir_exists_absolute("user://icons") and not FileAccess.file_exists("user://12.png"))
	ok("party_json_carries_the_tints", JSON.parse_string(get_(port, "/api/party").body).tints == {"12": "#ff0000"})
	ok("scene_json_is_the_whole_feed", JSON.parse_string(get_(port, "/api/scene").body).has("graveyard") and ObsServer.view_json("scene", ft) == ft)
	var stg := sample_status()
	stg.x["rg"] = {"g": 0, "m": 16, "sec": 16, "a": "Test Road", "sp": true, "it": [{"k": 1, "i": 13, "q": 2, "n": "Item A", "c": 1}, {"k": 2, "i": 4, "q": 1, "n": "Item B", "c": 0}],
		"en": [{"m": "land", "r": 20, "s": [{"s": 12, "n": "Mon A", "lo": 2, "hi": 4, "p": 60}, {"s": 25, "n": "Mon B", "lo": 3, "hi": 3, "p": 40}]}]}
	var revealed := {}
	control.guide_revealed = revealed
	control.on_status(stg)
	var gj: Dictionary = JSON.parse_string(get_(port, "/api/guide").body)
	var g: Dictionary = gj.get("guide", {})
	ok("guide_json_is_small", gj.has("labels") and gj.has("icons") and not gj.has("links") and not gj.has("me"), str(gj.keys()))
	ok("guide_feed_hides_everything_by_default", g.get("area") == "Test Road" and g.get("spent") == true and g.get("items_n") == 2.0 and g.get("items_got") == 1.0
		and g.get("items") == [] and g.get("wild", []).size() == 1 and g.wild[0].n == 2.0 and g.wild[0].mons == [] and not get_(port, "/api/guide").body.contains("Item A") and not get_(port, "/api/guide").body.contains("Item B")
		and not get_(port, "/api/state").body.contains("Mon A"), str(g))
	revealed["0:16"] = {"i0": true, "land-25": true}
	g = JSON.parse_string(get_(port, "/api/guide").body).guide
	ok("guide_feed_shows_only_the_revealed", g.items.size() == 1 and g.items[0].name == "Item A" and g.items[0].got == true and g.items[0].qty == 2.0
		and g.wild[0].mons.size() == 1 and g.wild[0].mons[0].name == "Mon B" and g.wild[0].mons[0].lv == "Lv. 3", str(g))
	stg.x.rg["sh"] = [[{"i": 4, "p": 200, "n": "Item S"}, {"i": 13, "p": 1500, "n": "Item T"}]]
	stg.x.rg["gf"] = [{"k": 1, "i": 13, "q": 3, "n": "Item G", "c": 1}, {"k": 2, "i": 25, "q": 5, "n": "Mon G", "m": 1}]
	revealed.clear()
	control.on_status(stg)
	var body: String = get_(port, "/api/guide").body
	g = JSON.parse_string(body).guide
	ok("guide_feed_hides_shops_and_gifts_by_default", g.shops_n == 2.0 and g.gifts_n == 2.0 and g.gifts_got == 1.0 and g.shops == [] and g.gifts == []
		and not body.contains("Item S") and not body.contains("Item G") and not body.contains("Mon G"), str(g))
	revealed["0:16"] = {"s0-1": true, "g0": true, "g1": true}
	g = JSON.parse_string(get_(port, "/api/guide").body).guide
	ok("guide_feed_shows_the_revealed_shops_and_gifts", g.shops.size() == 1 and g.shops[0].name == "Item T" and g.shops[0].price == 1500.0
		and g.gifts.size() == 2 and g.gifts[0].qty == 3.0 and g.gifts[0].got == true and g.gifts[1].lv == "Lv. 5" and g.gifts[1].may == true
		and not get_(port, "/api/guide").body.contains("Item S"), str(g))
	ok("guide_view_page", get_(port, "/view/guide").code == 200 and ObsPrefs.VIEWS.has("guide") and ObsPrefs.LABELS.has("view_guide"))
	control.guide_revealed = {}
	control.on_status(sti)
	ok("guide_feed_empty_without_the_guide", JSON.parse_string(get_(port, "/api/guide").body).guide == {})
	# the streamer's own pictures: fixed names, PNG signature, size cap; nothing else is served
	var art_dir := "user://check-obs-art"
	DirAccess.make_dir_recursive_absolute(art_dir)
	control.art_dir = art_dir
	var logo := FileAccess.open(art_dir.path_join("logo.png"), FileAccess.WRITE)
	logo.store_buffer(ObsState.icon_png(test_icon()))
	logo.close()
	var fake := FileAccess.open(art_dir.path_join("art1.png"), FileAccess.WRITE)
	fake.store_string("<script>alert(1)</script> not a png")
	fake.close()
	var junk := FileAccess.open(art_dir.path_join("other.png"), FileAccess.WRITE)
	junk.store_buffer(ObsState.icon_png(test_icon()))
	junk.close()
	var art := get_(port, "/art/logo.png")
	ok("art_served_by_its_fixed_name", art.code == 200 and art.headers.get("content-type") == "image/png" and int(art.headers.get("content-length", "0")) == ObsState.icon_png(test_icon()).size())
	feed_api_routes(port, "art")
	ok("art_not_a_png_or_unknown_is_404", get_(port, "/art/art1.png").code == 404 and get_(port, "/art/other.png").code == 404 and get_(port, "/art/art2.png").code == 404
		and get_(port, "/art/../logo.png").code == 404 and get_(port, "/art/logo.gif").code == 404)
	ok("feed_lists_the_art_on_disk", JSON.parse_string(get_(port, "/api/scene").body).art == ["logo"])
	for f in ["logo.png", "art1.png", "other.png"]:
		DirAccess.remove_absolute(art_dir.path_join(f))
	DirAccess.remove_absolute(art_dir)
	control.art_dir = ObsPrefs.ART_DIR
	check_skins(port)
	check_frame_and_import(port)
	# the feed follows the game
	control.on_status(st2)
	var sd2: Dictionary = JSON.parse_string(get_(port, "/api/state").body)
	ok("served_feed_follows_changes", sd2.me.badges == 3 and sd2.me.party[0].hp == 30 and sd2.deaths.total == 2)
	ok("served_feed_hides_the_room", not state.body.contains("ABCD1234"))
	control.game_left()
	ok("feed_waits_when_the_game_is_left", JSON.parse_string(get_(port, "/api/state").body).live == false)
	ok("icons_forgotten_when_the_game_is_left", get_(port, "/icon/12.png").code == 404 and control.icons.is_empty())
	var hdr: Dictionary = js.headers
	ok("security_headers", hdr.get("cache-control") == "no-store" and hdr.get("x-content-type-options") == "nosniff" and str(hdr.get("content-security-policy", "")).contains("default-src 'self'")
		and not hdr.has("access-control-allow-origin"), str(hdr))
	ok("unknown_path_404", get_(port, "/etc/passwd").code == 404 and get_(port, "/view/bogus").code == 404 and get_(port, "/api/bogus").code == 404 and get_(port, "/../project.godot").code == 404)
	ok("post_is_405", http(port, "POST /api/state HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nContent-Length: 0\r\n\r\n" % port).code == 405)
	ok("head_has_no_body", (func():
		var r := http(port, "HEAD /api/state HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n\r\n" % port)
		return r.code == 200 and r.body == "").call())
	ok("foreign_host_header_403", http(port, "GET /api/state HTTP/1.1\r\nHost: evil.example:%d\r\n\r\n" % port).code == 403 and http(port, "GET /api/state HTTP/1.1\r\n\r\n").code == 403)
	ok("localhost_name_is_accepted", http(port, "GET /api/state HTTP/1.1\r\nHost: localhost:%d\r\n\r\n" % port).code == 200)
	ok("garbage_is_400", http(port, "NONSENSE\r\n\r\n").code == 400)
	ok("huge_head_is_refused", http(port, "GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nX: %s" % [port, "a".repeat(9000)]).code == 431)
	var other := ""
	for a in IP.get_local_addresses():
		if a.count(".") == 3 and not a.begins_with("127.") and not a.begins_with("169.254."):
			other = a
			break
	if other == "":
		ok("other_interface_refused", true, "no non-loopback IPv4 on this machine: skipped")
	else:
		ok("other_interface_refused", refused(other, port), other)
	ok("ipv6_loopback_is_not_served", refused("::1", port))

	# ---- the Pokélink WebSocket: off unless the pref is on, the Origin allowlist, the v2 handshake, rate and socket cap ----
	var srv: RefCounted = control.server
	var up := func(extra: String, path := "/", ver := "13", key := "dGhlIHNhbXBsZSBub25jZQ==", host := "127.0.0.1:%d" % port) -> int:
		return srv.upgrade("GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: keep-alive, Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: %s\r\n%s\r\n"
			% [path, host, key, ver, extra]).code
	ok("ws_rfc6455_accept_vector", ObsServer.ws_accept("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", ObsServer.ws_accept("dGhlIHNhbXBsZSBub25jZQ=="))
	ok("ws_off_by_default_is_404", not srv.pokelink and up.call("Origin: https://assets.pokelink.xyz\r\n") == 404 and srv.ws_last_refusal.get("why") == "off")
	control.set_pokelink(true)
	ok("ws_origin_allowlist", srv.pokelink and up.call("Origin: https://assets.pokelink.xyz\r\n") == 101 and up.call("Origin: null\r\n") == 403
		and up.call("Origin: https://evil.example\r\n") == 403 and up.call("Origin: http://127.0.0.1:%d\r\n" % port) == 403 and up.call("") == 403
		and up.call("Origin: https://assets.pokelink.xyz.evil.example\r\n") == 403 and srv.ws_last_refusal.get("why") == "origin", str(srv.ws_last_refusal))
	# row 12 of the 2026-12 security study: "null" (any sandboxed iframe sends it) is accepted only behind the "local theme" setting
	ok("ws_null_origin_refused_by_default", not srv.local_theme and not control.prefs.local_theme and up.call("Origin: null\r\n") == 403 and srv.ws_last_refusal.get("why") == "origin", str(srv.ws_last_refusal))
	control.set_local_theme(true)
	ok("ws_null_origin_with_local_theme", srv.local_theme and control.prefs.local_theme and up.call("Origin: null\r\n") == 101 and up.call("Origin: https://evil.example\r\n") == 403)
	control.set_local_theme(false)
	ok("ws_null_origin_refused_again_when_off", not srv.local_theme and up.call("Origin: null\r\n") == 403)
	var sti2 := sample_status()
	sti2.x.ob.ic = {"12": test_icon()}
	control.on_status(sti2)
	var ic_pk := get_(port, "/icon/12.png", "Origin: https://assets.pokelink.xyz\r\n")
	var ic_ev := get_(port, "/icon/12.png", "Origin: https://evil.example\r\n")
	ok("icon_cors_only_for_pokelink_origin_when_on", ic_pk.code == 200 and ic_pk.headers.get("access-control-allow-origin") == "https://assets.pokelink.xyz" and ic_pk.headers.get("vary") == "Origin"
		and not ic_ev.headers.has("access-control-allow-origin") and not get_(port, "/icon/12.png").headers.has("access-control-allow-origin"), str(ic_pk.get("headers")))
	var pk := "Origin: https://assets.pokelink.xyz\r\n"
	ok("ws_host_version_key_path_refused", up.call(pk, "/", "13", "dGhlIHNhbXBsZSBub25jZQ==", "evil.example:%d" % port) == 403 and up.call(pk, "/", "8") == 426
		and up.call(pk, "/", "13", "short") == 400 and up.call(pk, "/api/state") == 404 and up.call(pk + "Origin: null\r\n") == 400
		and srv.upgrade("GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n%s\r\n" % [port, pk]).code == 400)
	ok("ws_426_names_version_13", srv.upgrade("GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 8\r\n%s\r\n"
		% [port, pk]).bytes.get_string_from_utf8().contains("Sec-WebSocket-Version: 13"))
	var f125 := ObsServer.ws_frame(2, ws_bytes(125))
	ok("ws_frame_lengths", f125.size() == 127 and f125[0] == 0x82 and f125[1] == 125 and ObsServer.ws_frame(2, ws_bytes(126)).slice(0, 4) == PackedByteArray([0x82, 126, 0, 126])
		and ObsServer.ws_frame(2, ws_bytes(65536)).slice(0, 10) == PackedByteArray([0x82, 127, 0, 0, 0, 0, 0, 1, 0, 0]) and ObsServer.ws_frame(2, ws_bytes(65536)).size() == 65546
		and ObsServer.ws_close_frame(1001, "é".repeat(300)).size() <= 127 and ObsServer.ws_close_frame(1001, "é".repeat(300))[1] <= 125)
	# a real socket on the loopback, against a fixed co-op feed (the game was left above: the provider is swapped for these rows)
	var wsfeed := pl_feed()
	srv.feed_provider = func() -> Dictionary: return wsfeed
	var w := ws_open(port, "https://assets.pokelink.xyz")
	ok("ws_upgrade_101_with_the_accept_key", w.code == 101 and w.accept == ObsServer.ws_accept(w.key), str([w.code, w.accept]))
	ws_send(w, 1, JSON.stringify({"handshake": {"version": 2, "client": "WebSource", "dataType": "Protobuf", "gzip": false}}).to_utf8_buffer())
	ws_pump(w, 1500, func(x: Dictionary) -> bool: return ws_binary(x).size() >= 6)
	var got := ws_binary(w)
	ok("ws_handshake_gets_the_feed_p1_party_first", got.size() == 6 and got[0] == "P1 client:party:updated" and got[3] == "P2 client:party:updated" and srv.ws_live() == 1, str(got))
	ws_send(w, 9, "hi".to_utf8_buffer())
	ws_pump(w, 1000, func(x: Dictionary) -> bool: return ws_ops(x).has(10))
	ok("ws_ping_gets_a_pong", ws_ops(w).has(10))
	# the rate: eight changes in about 120 ms leave at most one push per 250 ms, the last value included
	var before := ws_binary(w).size()
	var t0 := Time.get_ticks_msec()
	for hp in [3, 4, 5, 6, 7, 8, 9, 10]:
		wsfeed.me.party[0].hp = hp
		ws_pump(w, 15)
	ws_pump(w, 700)
	var parties := 0
	for m in ws_binary(w).slice(before):
		parties += 1 if m == "P1 client:party:updated" else 0
	var span := Time.get_ticks_msec() - t0
	ok("ws_push_rate_is_capped", parties >= 1 and parties <= 1 + span / ObsServer.WS_PUSH_MS and parties < 8, "%d pushes in %d ms" % [parties, span])
	# a newer handshake is refused with 1008 and remembered for the settings page
	var w3 := ws_open(port, "https://assets.pokelink.xyz")
	ws_send(w3, 1, JSON.stringify({"handshake": {"version": 3, "client": "WebSource", "dataType": "Protobuf", "gzip": false}}).to_utf8_buffer())
	ws_pump(w3, 1000, func(x: Dictionary) -> bool: return x.closed)
	ok("ws_handshake_version_3_closes_1008", w3.code == 101 and ws_close_code(w3) == 1008 and ws_binary(w3).is_empty() and srv.ws_last_refusal == {"why": "version", "detail": "3"}, str([ws_ops(w3), srv.ws_last_refusal]))
	# an unmasked frame from the page is a protocol error (RFC 6455 5.1)
	var w4 := ws_open(port, "https://assets.pokelink.xyz")
	ws_send(w4, 1, "{}".to_utf8_buffer(), false)
	ws_pump(w4, 1000, func(x: Dictionary) -> bool: return x.closed)
	ok("ws_unmasked_frame_closes_1002", ws_close_code(w4) == 1002, str(ws_ops(w4)))
	# a close from the page is echoed
	var w5 := ws_open(port, "https://assets.pokelink.xyz")
	ws_send(w5, 8, PackedByteArray([0x03, 0xE8]))
	ws_pump(w5, 1000, func(x: Dictionary) -> bool: return x.closed)
	ok("ws_close_is_echoed", ws_close_code(w5) == 1000, str(ws_ops(w5)))
	# the socket cap: WS_MAX open, the next one is 503
	var many: Array = []
	for i in ObsServer.WS_MAX - 1:
		many.append(ws_open(port, "https://assets.pokelink.xyz"))
	var opened := 0
	for m in many:
		opened += 1 if m.code == 101 else 0
	var over := ws_open(port, "https://assets.pokelink.xyz")
	ok("ws_socket_cap_503", srv.sockets.size() == ObsServer.WS_MAX and opened == ObsServer.WS_MAX - 1 and over.code == 503 and srv.ws_last_refusal.get("why") == "full",
		str([srv.sockets.size(), opened, over.code]))
	# the switch off: every socket gets 1001 and the next upgrade is a 404
	control.set_pokelink(false)
	ws_pump(w, 500, func(x: Dictionary) -> bool: return x.closed)
	ok("ws_switch_off_closes_1001", ws_close_code(w) == 1001 and srv.sockets.is_empty() and ws_open(port, "https://assets.pokelink.xyz").code == 404, str(ws_ops(w)))
	control.on_status(sti2)
	ok("icon_no_cors_when_pokelink_off", get_(port, "/icon/12.png", "Origin: https://assets.pokelink.xyz\r\n").code == 200 and not get_(port, "/icon/12.png", "Origin: https://assets.pokelink.xyz\r\n").headers.has("access-control-allow-origin"))
	for m in many:
		(m.peer as StreamPeerTCP).disconnect_from_host()
	srv.feed_provider = control.feed
	var pl_cfg := ConfigFile.new()
	control.prefs.save_to(pl_cfg)
	var plr := ObsPrefs.new()
	plr.pokelink = true
	plr.save_to(pl_cfg)
	var plr2 := ObsPrefs.new()
	plr2.load_from(pl_cfg)
	var plbad := ConfigFile.new()
	plbad.set_value("obs", "pokelink", "yes")
	var plr3 := ObsPrefs.new()
	plr3.load_from(plbad)
	ok("ws_pref_off_by_default_round_trips_and_has_no_ui", not ObsPrefs.new().pokelink and plr2.pokelink and not plr3.pokelink and not control.prefs.pokelink
		and not plr2.values.has("pokelink") and not plr.query().contains("pokelink"))

	var gl := "0060" + "00".repeat(62) # row 0 of the top-left tile: pixel 0 ink (1), pixel 1 shadow (2)
	var pic_pal := "0000" + "1f00" + "00".repeat(28) # colour 1 is pure red
	var badge_hex := "10".repeat(1024) + pic_pal # pixel 0 colour 0 (clear), pixel 1 colour 1 (red), all the way
	var lead_hex := "10".repeat(2048) + pic_pal
	var pxs := ObsAssets.new()
	ok("pixel_default_is_empty", pxs.info().glyphs.is_empty() and pxs.info().badges == -1 and pxs.info().leaders.is_empty() and not pxs.has_font())
	var bad_f := [["AB", 6, gl], ["C", 40, gl], ["D", 6, "zz"], ["E", 6, gl.substr(2)], [1, 6, gl], ["F", "6", gl], "junk", ["G", 6, "gg".repeat(64)]]
	ok("pixel_bad_glyphs_dropped", not pxs.take({"x": {"ob": {"as": {"f": bad_f}}}}) and pxs.glyphs.is_empty())
	ok("pixel_bad_shapes_dropped", not pxs.take({}) and not pxs.take({"x": {"ob": {"as": "no"}}}) and not pxs.take({"x": {"ob": {"as": {"b": {"s": 5, "h": badge_hex}}}}})
		and not pxs.take({"x": {"ob": {"as": {"l": {"i": 9, "n": "X", "h": lead_hex}}}}}) and not pxs.take({"x": {"ob": {"as": {"l": {"i": 1, "n": "X", "h": "00"}}}}}))
	ok("pixel_glyph_accepted_in_order", pxs.take({"x": {"ob": {"as": {"f": [["A", 6, gl], ["B", 7, gl], ["A", 9, gl]]}}}}) and pxs.info().glyphs == {"A": [0, 6], "B": [1, 7]} and pxs.version == 1,
		str(pxs.info()))
	var ink := Image.new()
	ink.load_png_from_buffer(pxs.font_png(true))
	var shade := Image.new()
	shade.load_png_from_buffer(pxs.font_png(false))
	ok("pixel_atlas_ink_and_shadow_split", ink.get_width() == 256 and ink.get_height() == 16 and ink.get_pixel(0, 0).a == 1.0 and ink.get_pixel(1, 0).a == 0.0
		and shade.get_pixel(1, 0).a == 1.0 and shade.get_pixel(0, 0).a == 0.0 and ink.get_pixel(16, 0).a == 1.0, "%s %s" % [ink.get_size(), ink.get_pixel(0, 0)])
	var ink2 := Image.new()
	ink2.load_png_from_buffer(pxs.font_png(true, 2))
	ok("pixel_atlas_scales_by_whole_pixels", ink2.get_width() == 512 and ink2.get_pixel(0, 0).a == 1.0 and ink2.get_pixel(1, 1).a == 1.0 and ink2.get_pixel(2, 0).a == 0.0
		and pxs.font_png(true, 9) == pxs.font_png(true, 4))
	ok("pixel_badges_and_leaders_decode", pxs.take({"x": {"ob": {"as": {"b": {"s": 1, "h": badge_hex}}}}}) and pxs.info().badges == 1
		and pxs.take({"x": {"ob": {"as": {"l": {"i": 8, "n": "tate&liza <b>", "h": lead_hex}}}}}) and pxs.info().leaders == [{"n": 8, "name": "tate&liza <b>"}])
	var bi := Image.new()
	bi.load_png_from_buffer(pxs.badges_png())
	var li := Image.new()
	li.load_png_from_buffer(pxs.leader_png(8))
	ok("pixel_images_have_the_game_sizes_and_clear_colour_zero", bi.get_size() == Vector2i(128, 16) and bi.get_pixel(0, 0).a == 0.0 and bi.get_pixel(1, 0) == Color(1, 0, 0, 1)
		and li.get_size() == Vector2i(64, 64) and pxs.leader_png(3).is_empty(), str([bi.get_size(), li.get_size()]))
	pxs.clear()
	ok("pixel_clear_forgets_everything", not pxs.has_font() and pxs.badges_png().is_empty() and pxs.leader_png(8).is_empty() and pxs.font_png(true).is_empty())
	var psrc := FileAccess.get_file_as_string("res://obs_assets.gd")
	ok("pixel_assets_stay_in_memory", not psrc.contains("FileAccess") and not psrc.contains("save_png(") and not psrc.contains("user://") and not psrc.contains("res://"))
	var pf0 := get_(port, "/font/ink.png")
	ok("pixel_routes_404_before_the_game_sends_anything", pf0.code == 404 and get_(port, "/badges.png").code == 404 and get_(port, "/leader/1.png").code == 404)
	var pst := sample_status()
	pst.x.ob["as"] = {"f": [["A", 6, gl]]}
	control.on_status(pst)
	pst.x.ob["as"] = {"b": {"s": 0, "h": badge_hex}}
	control.on_status(pst)
	pst.x.ob["as"] = {"l": {"i": 1, "n": "ROXANNE", "h": lead_hex}}
	control.on_status(pst)
	var ping := get_(port, "/font/ink.png?u=2&v=3")
	var pbd: PackedByteArray = control.server.handle("GET /badges.png HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n\r\n" % port)
	ok("pixel_routes_serve_png_from_memory", ping.code == 200 and ping.headers.get("content-type") == "image/png" and ping.headers.get("cache-control") == "no-store"
		and get_(port, "/font/shadow.png").code == 200 and get_(port, "/font/ink.png?u=99").code == 200 and get_(port, "/badges.png").code == 200 and get_(port, "/leader/1.png").code == 200
		and pbd.size() > 100)
	ok("pixel_routes_refuse_the_rest", get_(port, "/leader/2.png").code == 404 and get_(port, "/leader/x.png").code == 404 and get_(port, "/leader/1.gif").code == 404
		and get_(port, "/font/other.png").code == 404 and get_(port, "/font/../obs.js").code == 404 and get_(port, "/badges.gif").code == 404)
	var b1 := get_(port, "/badge/1.png")
	var b1i := Image.new()
	var b1png := ObsServer.badge_png(control.assets.badges_png(), 1)
	b1i.load_png_from_buffer(b1png)
	var b1raw: PackedByteArray = control.server.handle("GET /badge/1.png HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n\r\n" % port)
	ok("pixel_badge_route_cuts_one_badge", b1.code == 200 and b1png.size() > 50 and b1raw.slice(b1raw.size() - b1png.size()) == b1png and b1.headers.get("content-type") == "image/png" and b1i.get_size() == Vector2i(16, 16) and b1i.get_pixel(1, 0) == Color(1, 0, 0, 1)
		and get_(port, "/badge/8.png").code == 200 and get_(port, "/badge/0.png").code == 404 and get_(port, "/badge/9.png").code == 404 and get_(port, "/badge/01.png").code == 404
		and get_(port, "/badge/x.png").code == 404 and get_(port, "/badge/1.gif").code == 404 and ObsServer.badge_png(PackedByteArray(), 1).is_empty(), str([b1.code, b1i.get_size()]))
	var pfeed: Dictionary = JSON.parse_string(get_(port, "/api/state").body)
	ok("feed_carries_the_pixel_map", int(pfeed.pixel.glyphs.A[0]) == 0 and int(pfeed.pixel.glyphs.A[1]) == 6 and pfeed.pixel.badges == 0 and pfeed.pixel.leaders.size() == 1 and pfeed.pixel.leaders[0].n == 1 and pfeed.pixel.leaders[0].name == "ROXANNE" and pfeed.pixel.cols == 16)
	feed_api_v1(port)
	var every := true
	for v in ObsPrefs.VIEWS:
		var vd: Variant = JSON.parse_string(get_(port, "/api/" + v).body)
		if not vd is Dictionary or not vd.has("pixel"):
			every = false
	ok("every_view_json_has_the_pixel_map", every)
	ok("the_pixel_map_holds_no_picture_or_secret", not get_(port, "/api/state").body.contains(gl) and not get_(port, "/api/state").body.contains(lead_hex))
	control.game_left()
	ok("pixel_assets_forgotten_when_the_game_is_left", get_(port, "/font/ink.png").code == 404 and get_(port, "/badges.png").code == 404 and get_(port, "/leader/1.png").code == 404
		and JSON.parse_string(get_(port, "/api/state").body).pixel.glyphs.is_empty())

	# ---- the pixel look's editor: saved and reloaded like the other OBS prefs; broadcast and smooth stay the defaults ----
	var ed := ObsPrefs.new()
	ok("editor_defaults_are_broadcast_smooth", ed.value("style") == "broadcast" and ed.value("look") == "smooth" and ed.query() == "" and ed.value("pxfg") == "" and ed.value("pn_party") == true)
	ed.set_value("look", "pixel")
	ed.set_value("pxtext", "3")
	ed.set_value("pxborder", "double")
	ed.set_value("pxfg", "#FFAA00")
	ed.set_value("pxbg", "nonsense")
	ed.set_value("pxedge", "102030")
	ed.set_value("pn_grave", false)
	ok("editor_url_carries_the_changes", ed.query() == "look=pixel&pxtext=3&pxborder=double&pxfg=ffaa00&pxedge=102030&pn_grave=false", ed.query())
	ed.set_value("look", "neon")
	ed.set_value("pxborder", "wavy")
	ok("editor_bad_values_fall_back", ed.value("look") == "smooth" and ed.value("pxborder") == "step" and ed.value("pxbg") == "")
	ed.set_value("look", "pixel")
	ed.set_value("pxborder", "plain")
	var ecfg := ConfigFile.new()
	ed.save_to(ecfg)
	var ed2 := ObsPrefs.new()
	ed2.load_from(ecfg)
	ok("editor_round_trip", ed2.value("look") == "pixel" and ed2.value("pxtext") == "3" and ed2.value("pxborder") == "plain" and ed2.value("pxfg") == "ffaa00" and ed2.value("pn_grave") == false and ed2.query() == ed.query())
	var ecfg2 := ConfigFile.new()
	ecfg2.set_value("obs", "pxfg", "red")
	ecfg2.set_value("obs", "look", 3)
	var ed3 := ObsPrefs.new()
	ed3.load_from(ecfg2)
	ok("editor_hand_edited_cfg_is_cleaned", ed3.value("pxfg") == "" and ed3.value("look") == "smooth")
	var epage := VBoxContainer.new()
	root.add_child(epage)
	ObsPage.fill(epage, func(): pass)
	var skin_opt: Variant = epage.find_child("ObsSkin", true, false)
	ok("page_has_the_skin_choice_and_the_rights_note", skin_opt is OptionButton and skin_opt.item_count >= ObsPrefs.SKIN_ORDER.size() and epage.find_child("ObsSkinNote", true, false) is Label
		and epage.find_child("ObsSkinNote", true, false).text.contains("yours to have the right to use") and epage.find_child("ObsSkinNote", true, false).text.contains("never sent to your partner"))
	ok("editor_page_has_the_colour_fields_and_the_asset_note", epage.find_child("Text_pxfg", true, false) is LineEdit and epage.find_child("Text_pxedge", true, false).max_length == 7
		and epage.find_child("PixelAssets", true, false) is Label)

	# ---- The Pokélink section of the page ----
	var plp := VBoxContainer.new()
	root.add_child(plp)
	ObsPage.fill(plp, func(): pass)
	var plsw: Variant = plp.find_child("PokelinkSwitch", true, false)
	ok("pl_page_has_the_switch_off_by_default_and_the_credit", plsw is CheckBox and not plsw.button_pressed and plp.find_child("PokelinkUrl_me", true, false) == null
		and plp.find_child("PokelinkCredit", true, false).text.begins_with("Pokélink themes: Pokélink (pokelink.app) is a free fan-made streaming tool by the Pokélink team.")
		and plp.find_child("PokelinkCredit", true, false).text.ends_with("includes none of their code or art."))
	control.server.ws_last_refusal = {} # the ws_* rows above left one
	control.set_pokelink(true)
	var plp2 := VBoxContainer.new()
	root.add_child(plp2)
	ObsPage.fill(plp2, func(): pass)
	var pu: Array = []
	for side in ["me", "partner", "both"]:
		var te: Variant = plp2.find_child("PokelinkUrl_" + side, true, false)
		pu.append(te.text if te is TextEdit else "")
	var plbase := "https://assets.pokelink.xyz/v2/themes/%s/?server=127.0.0.1&port=%d&users=%s&useLocalSprites=true"
	ok("pl_page_urls_name_loopback_port_and_both_users", pu[0] == plbase % ["basic-card", port, "P1"] and pu[1] == plbase % ["basic-card", port, "P2"]
		and pu[2] == plbase % ["mass-multiplayer", port, "P1,P2"], str(pu))
	var plcopies: Array = []
	find_names(plp2, "PokelinkCopy_", plcopies)
	ok("pl_page_has_three_copy_buttons_and_the_privacy_note", plcopies.size() == 3 and plp2.find_child("PokelinkLive", true, false).text == "Themes connected now: 0"
		and plp2.find_child("PokelinkRefusal", true, false) == null)
	ok("pl_url_follows_the_port_and_the_typed_names", control.prefs.pokelink_url("basic-card", ["me"]).contains("port=%d" % port) and not control.prefs.pokelink_url("basic-card", ["me"]).contains("password")
		and control.prefs.pokelink_url("basic-card", ["me"]).begins_with("https://assets.pokelink.xyz/v2/themes/basic-card/?server=127.0.0.1&port="))
	control.prefs.set_value("show_names", true)
	control.prefs.name_me = "Ana B"
	control.prefs.name_partner = "Luis"
	ok("pl_url_users_are_the_feed_user_names_encoded", control.prefs.pokelink_url("mass-multiplayer", ["me", "partner"]).contains("&users=Ana%20B,Luis&"), control.prefs.pokelink_url("mass-multiplayer", ["me", "partner"]))
	control.prefs.set_value("show_names", false)
	control.prefs.name_me = ""
	control.prefs.name_partner = ""
	control.server.ws_last_refusal = {"why": "version", "detail": "3"}
	var plp3 := VBoxContainer.new()
	root.add_child(plp3)
	ObsPage.fill(plp3, func(): pass)
	var plrefusal: Variant = plp3.find_child("PokelinkRefusal", true, false)
	ok("pl_page_says_the_last_refusal_in_words", plrefusal is Label and plrefusal.text.contains("version 3") and plrefusal.text.contains("speaks 2")
		and ObsPrefs.pokelink_refusal({"why": "origin", "detail": "https://x.example"}).contains("https://x.example")
		and ObsPrefs.pokelink_refusal({"why": "full", "detail": "8"}).contains("(8)") and ObsPrefs.pokelink_refusal({"why": "off", "detail": ""}).contains("are off")
		and ObsPrefs.pokelink_refusal({}) == "" and ObsPrefs.pokelink_refusal({"why": "nonsense"}) == "")
	control.server.ws_last_refusal = {}
	control.set_pokelink(false)
	var plp4 := VBoxContainer.new()
	root.add_child(plp4)
	ObsPage.fill(plp4, func(): pass)
	ok("pl_page_hides_the_addresses_again_when_off", plp4.find_child("PokelinkUrl_me", true, false) == null and not plp4.find_child("PokelinkSwitch", true, false).button_pressed)

	# ---- the settings page ----
	var box := VBoxContainer.new()
	root.add_child(box)
	ObsPage.fill(box, func(): pass)
	var copies: Array = []
	find_names(box, "Copy_", copies)
	ok("page_lists_every_view_url_with_a_copy_button_when_on", copies.size() == ObsPrefs.VIEWS.size() + 1 and box.find_child("ObsSwitch", true, false).button_pressed, str(copies.size()))
	# The vertical scene gets its own address (the scene's, with format=vertical) and its own Copy button, with the canvas size in words
	var vu: Variant = box.find_child("ObsVerticalUrl", true, false)
	ok("ms3_page_offers_the_vertical_scene_url_with_a_copy_button", vu is TextEdit and vu.text == control.prefs.url_vertical() and vu.text.contains("/view/scene?format=vertical")
		and box.find_child("Copy_scene_vertical", true, false) is Button and box.find_child("Copy_scene", true, false) is Button, str(vu.text if vu is TextEdit else vu))
	ok("ms3_page_says_the_canvas_size", ObsPrefs.VERTICAL_SIZE == "1080 x 1920" and (ObsPrefs.labels().obs_vertical_view % ObsPrefs.VERTICAL_SIZE).contains("1080 x 1920"))
	# The address boxes follow what is typed on the page, without a redraw (which would take the focus)
	var was_names := [control.prefs.name_me, control.prefs.value("title")]
	control.set_value("title", "Zed run")
	control.set_text("name_me", "Zedname")
	var boxes := box.find_children("*", "TextEdit", true, false)
	var urls := boxes.filter(func(t): return t.text.contains("/view/"))
	ok("page_address_boxes_follow_a_typed_title", urls.size() == ObsPrefs.VIEWS.size() + 1 and urls.all(func(t): return t.text.contains("Zed%20run")), str(urls.map(func(t): return t.text)))
	ok("page_vertical_box_follows_too", vu.text == control.prefs.url_vertical())
	control.set_value("title", was_names[1])
	control.set_text("name_me", was_names[0])
	# A Copy button says that it copied, for two seconds
	var cp: Button = box.find_child("Copy_scene", true, false)
	await process_frame # this far the script runs before the tree does: the button's clock needs it
	var label := cp.text
	cp.pressed.emit()
	ok("page_copy_button_says_copied", cp.text == "Copied" and cp.accessibility_live == AccessibilityServer.LIVE_POLITE, cp.text)
	await create_timer(2.3).timeout
	ok("page_copy_button_says_copy_again", cp.text == label, cp.text)
	# First-time streamer: what could show private things is said on the page, and the page reads in the order of doing it
	var cap: Variant = box.find_child("ObsCaptureNote", true, false)
	ok("ft_page_warns_that_the_game_capture_shows_the_whole_window", cap is Label and cap.text.contains("room code") and cap.text.contains("address"))
	var air: Variant = box.find_child("ObsOnAirNote", true, false)
	var go: Variant = box.find_child("ObsPrepare", true, false)
	ok("ft_prepare_says_what_goes_on_air_before_its_button", air is Label and air.text.contains("camera") and air.get_index() < go.get_index())
	ok("ft_pokelink_address_comes_before_the_field_that_takes_it", box.find_child("PokelinkSwitch", true, false).get_index() < box.find_child("ObsAutoHead", true, false).get_index())
	# A theme address that cannot be used is said, and neither the stored theme nor OBS is touched
	control.set_theme_url("https://themes.example/mine")
	var thu: LineEdit = box.find_child("ObsThemeUrl", true, false)
	thu.text = "themes.example/other"
	thu.focus_exited.emit()
	ok("theme_a_refused_address_keeps_the_stored_one", control.prefs.theme_url == "https://themes.example/mine", control.prefs.theme_url)
	var said: Dictionary = await ObsPage.prepare(box, control, thu)
	ok("theme_a_refused_address_is_said", said.get("body", "").contains("http://") and thu.text == "themes.example/other", str(said))
	thu.text = ""
	thu.focus_exited.emit()
	ok("theme_an_empty_field_takes_the_theme_away", control.prefs.theme_url == "")
	var chn: Variant = box.find_child("ObsChoicesNote", true, false)
	var skin: Node = box.find_child("ObsSkin", true, false)
	while skin != null and chn is Label and skin.get_parent() != chn.get_parent():
		skin = skin.get_parent() # each choice sits in a box of its own: the box is what comes after the note
	ok("ft_choices_say_to_copy_the_address_again", chn is Label and chn.text.contains("Copy") and skin != null and chn.get_index() < skin.get_index())
	for why in ["version", "origin", "full", "format", "handshake", "protocol"]:
		var line := ObsPrefs.pokelink_refusal({"why": why, "detail": "1"})
		ok("ft_pokelink_refusal_says_what_to_do_" + why, ["Pick ", "turn on", "Close ", "Paste "].any(func(w): return line.contains(w)), line)
	var tf: Variant = box.find_child("Text_title", true, false)
	ok("page_has_capped_text_fields", tf is LineEdit and tf.max_length == ObsPrefs.TEXT_MAX and box.find_child("Text_cta", true, false) is LineEdit)
	# AUD-FIX2: the page's drop-downs scroll like UI4's: opened with more items than fit, the popup gets a maximum size from the view
	var win := Window.new() # a view of its own (as UI4's check): the test root is a 100 px square
	win.size = Vector2i(800, 360)
	root.add_child(win)
	await process_frame
	var wbox := VBoxContainer.new()
	win.add_child(wbox)
	ObsPage.fill(wbox, func(): pass)
	var opts: Array = wbox.find_children("*", "OptionButton", true, false)
	ok("page_has_its_choice_drop_downs", opts.size() >= 3, str(opts.size()))
	var capped := true
	for o: OptionButton in opts:
		for n in 40:
			o.add_item("extra item %d" % n)
		var pm := o.get_popup()
		pm.about_to_popup.emit()
		capped = capped and pm.max_size.y > 0 and pm.max_size.y < 360 and pm.max_size.x < 800
	ok("page_drop_downs_get_a_max_popup_size_from_the_view", capped, str(win.size))
	win.queue_free()
	control.set_enabled(false)
	ok("turning_off_stops_the_server", not control.is_on() and not control.wants_data() and refused("127.0.0.1", port))
	var box2 := VBoxContainer.new()
	root.add_child(box2)
	ObsPage.fill(box2, func(): pass)
	var none: Array = []
	find_names(box2, "Copy_", none)
	ok("page_shows_no_urls_when_off", none.is_empty() and not box2.find_child("ObsSwitch", true, false).button_pressed)
	# a port that is taken: the start fails and the switch stays off
	var squat := TCPServer.new()
	squat.listen(port + 1, "127.0.0.1")
	control.set_port(port + 1)
	control.set_enabled(true)
	ok("taken_port_leaves_it_off", not control.is_on() and control.last_error != OK and not control.prefs.enabled)
	squat.stop()
	control.free()
	ok("freeing_the_node_stops_everything", refused("127.0.0.1", port + 1))
	check_theme_slots()
	print("OBS done failed=%d" % failed)
	quit(1 if failed else 0)


static func overlap(a: Dictionary, b: Dictionary) -> bool:
	return a.x < b.x + b.w - 0.5 and b.x < a.x + a.w - 0.5 and a.y < b.y + b.h - 0.5 and b.y < a.y + a.h - 0.5


static func within(a: Dictionary, b: Dictionary) -> bool:
	return a.x >= b.x - 0.5 and a.y >= b.y - 0.5 and a.x + a.w <= b.x + b.w + 0.5 and a.y + a.h <= b.y + b.h + 0.5


# The Pokelink themes in our slots: the table, where each pick goes in every layout, the sources OBS gets and the old setting's migration
func check_theme_slots() -> void:
	var bad := ""
	for id in ObsThemes.THEMES:
		var t: Dictionary = ObsThemes.THEMES[id]
		var b: Array = t.box
		if b.size() != 4 or b[0] < 0 or b[1] < 0 or b[2] <= 0 or b[3] <= 0 or b[0] + b[2] > ObsThemes.PAGE[0] or b[1] + b[3] > ObsThemes.PAGE[1]:
			bad += " box:" + id
		if not t.slot in ["strip", "column"] or ObsThemes.SMALL_OR_BROKEN.has(id):
			bad += " slot:" + id
		# the default layout has room for every theme offered, at one scale on both axes
		var p := ObsSetup.place({"picks": {"me": id, "partner": id}, "has_camera": true})
		for side in ["me", "partner"]:
			if not p.sides.has(side) or p.sides[side].column != (t.slot == "column"):
				bad += " room:%s:%s" % [id, side]
	ok("themes_every_offered_one_has_a_box_a_slot_and_a_fitting_scale", bad == "", bad)

	var rs := ObsSetup.rects("landscape", "gba", false, "side", true)
	var one := ObsSetup.place({"has_camera": true, "picks": {"me": "gameboy"}})
	ok("themes_stand_in_the_slots_of_rects", one.sides.me.frame == rs.side)
	var picks: Array = [""] + ObsThemes.THEMES.keys()
	var wrong := {}
	var placed := 0
	for format in ["landscape", "vertical"]:
		for screen in ["gba", "ds"]:
			for mirror in [false, true]:
				for preset in ObsSetup.PRESETS:
					for has_cam in [false, true]:
						var rc := ObsSetup.rects(format, screen, mirror, preset, has_cam)
						var taken: Array = [rc.game]
						if has_cam:
							taken.append(rc.cam)
						if screen == "ds": # the second screen's zone, where obs.css puts it
							if format == "landscape":
								var side_x: float = 14.4 if mirror else 14.4 + rc.game.w + 12.0
								var side_w: float = 1920.0 - 28.8 - 12.0 - rc.game.w
								var top: float = rc.cam.y + rc.cam.h + 14.4 if has_cam and preset == "side" else 14.4
								taken.append({"x": side_x + side_w * 0.09, "y": top, "w": side_w * 0.82, "h": side_w * 0.82 * 0.75})
						for me in picks:
							for partner in picks:
								var p := ObsSetup.place({"format": format, "screen": screen, "mirror": mirror, "preset": preset, "has_camera": has_cam,
									"picks": {"me": me, "partner": partner}})
								var all: Array = []
								for side in p.sides:
									var f: Dictionary = p.sides[side]
									placed += 1
									all.append(f.frame)
									var cw: float = ObsThemes.PAGE[0] - f.crop.left - f.crop.right
									var ch: float = ObsThemes.PAGE[1] - f.crop.top - f.crop.bottom
									if not within(f.rect, f.frame) or not within(f.frame, rc.canvas):
										wrong["outside"] = [format, screen, preset, me, partner]
									if absf(f.rect.w / cw - f.rect.h / ch) > 0.0001 or f.scale < ObsSetup.MIN_SCALE:
										wrong["distorted"] = [me, partner, f]
								for side in p.own:
									all.append(p.own[side])
								for i in all.size():
									for t in taken:
										if overlap(all[i], t):
											wrong["covers"] = [format, screen, mirror, preset, has_cam, me, partner, all[i], t]
									for j in range(i + 1, all.size()):
										if overlap(all[i], all[j]):
											wrong["on_each_other"] = [format, screen, mirror, preset, me, partner, all[i], all[j]]
	ok("themes_never_cover_the_game_the_camera_or_each_other_and_never_stretch", wrong.is_empty() and placed > 0, str(wrong))

	# what OBS is told: a cut, scaled source per themed player and one for the badges, with our page told where they are
	var prefs := ObsPrefs.new()
	prefs.pokelink = true
	prefs.theme_me = "sword-shield-team"
	prefs.theme_partner = "gameboy"
	var sp := ObsSetup.spec({"os": "Linux", "kinds": ["xcomposite_input", "v4l2_input", "browser_source"], "canvas": {"w": 1280, "h": 720},
		"overlay_url": "http://127.0.0.1:1/view/scene", "picks": prefs.picks(), "pick_urls": prefs.pick_urls()})
	var by := {}
	for it in sp.items:
		by[it.key] = it
	ok("themes_sources_one_per_player", by.has("theme me") and by["theme me"].enabled and by["theme partner"].enabled
		and not by["theme"].enabled, str(by.keys()))
	ok("themes_source_addresses", by["theme me"].settings.url.contains("/themes/sword-shield-team/") and by["theme partner"].settings.url.contains("/themes/gameboy/"))
	var u: String = by["overlay"].settings.url
	ok("themes_the_page_is_told", u.contains("?plf_me=") and u.contains("&plf_partner=") and u.contains("&plp_partner=") and not u.contains("plp_me=")
		and u.contains("&plcol=true"), u)
	var tr := ObsSetup.transform_of(by["theme me"])
	var kept_w: float = ObsThemes.PAGE[0] - tr.cropLeft - tr.cropRight
	var kept_h: float = ObsThemes.PAGE[1] - tr.cropTop - tr.cropBottom
	ok("themes_transform_cuts_and_scales_evenly", tr.boundsType == ObsSetup.BOUNDS_INNER and absf(tr.boundsWidth / kept_w - tr.boundsHeight / kept_h) < 0.0001, str(tr))
	prefs.pokelink = false
	ok("themes_none_while_the_switch_is_off", prefs.picks().me == "" and prefs.pick_urls().me == "")
	# both scenes in OBS at once, each with the largest mix, stay under the feed's connection limit
	ok("themes_largest_mix_fits_the_feed", 2 * 2 <= ObsServer.WS_MAX, str(ObsServer.WS_MAX))

	# the old single theme address (it covered the whole canvas) moves into both slots; other addresses stay
	var old := func(url: String) -> ObsPrefs:
		var cfg := ConfigFile.new()
		cfg.set_value(ObsPrefs.SECTION, "theme_url", url)
		var p := ObsPrefs.new()
		p.load_from(cfg)
		return p
	var m: ObsPrefs = old.call("https://assets.pokelink.xyz/v2/themes/gameboy/?server=127.0.0.1&port=38125&users=a,b")
	ok("themes_old_setting_moves_into_both_slots", m.theme_me == "gameboy" and m.theme_partner == "gameboy" and m.theme_url == "", m.theme_url)
	var m2: ObsPrefs = old.call("https://assets.pokelink.xyz/v2/themes/friday/?users=a,b")
	ok("themes_old_unreadable_one_leaves_our_teams", m2.theme_me == "" and m2.theme_partner == "" and m2.theme_url == "")
	var m3: ObsPrefs = old.call("https://themes.example/mine")
	ok("themes_old_other_address_stays", m3.theme_me == "" and m3.theme_url == "https://themes.example/mine")
	var saved := ConfigFile.new()
	m.theme_partner = ""
	m.save_to(saved)
	var again := ObsPrefs.new()
	again.load_from(saved)
	ok("themes_picks_are_saved", again.theme_me == "gameboy" and again.theme_partner == "")


# A 32x32 icon as lib/obs.lua sends it: pixel (0,0) is colour 1 (pure red in BGR555), (1,0) colour 2 (pure blue), the rest colour 0


# ---- Skins. Presets (prefs), the streamer's own skin folders (served under the plan's caps) ----
func check_skins(port: int) -> void:
	# defaults unchanged: old prefs, old URLs
	var d := ObsPrefs.new()
	var dc := ConfigFile.new()
	dc.set_value("obs", "style", "modern") # an old cfg with no skin key
	var old := ObsPrefs.new()
	old.load_from(dc)
	ok("skin_defaults_unchanged", d.value("skin") == "default" and d.query() == "" and d.url("all").ends_with("/view/all") and old.value("skin") == "default" and old.query() == "style=modern",
		d.query() + " | " + old.query())
	var base_ok := true
	for id in ObsPrefs.SKIN_BUNDLED:
		for e in ObsPrefs.CATALOG:
			if e.id == id:
				base_ok = base_ok and ObsPrefs.SKINS["default"][id] == e.default
	ok("skin_default_bundle_is_the_catalog_defaults", base_ok)
	# each built-in skin applies: its bundle goes into the options, the URL needs only skin=
	var all_apply := true
	var detail := ""
	for name in ObsPrefs.SKIN_ORDER:
		var p := ObsPrefs.new()
		p.set_skin(name)
		var want := "" if name == "default" else "skin=" + name
		var bundle_ok := true
		for id in ObsPrefs.SKIN_BUNDLED:
			bundle_ok = bundle_ok and p.value(id) == ObsPrefs.SKINS[name][id]
		var colours_ok: bool = ObsPrefs.skin_colours(name).keys() == ObsPrefs.SKIN_COLOUR_KEYS
		if not (bundle_ok and colours_ok and p.query() == want and p.value("skin") == name):
			all_apply = false
			detail += " %s:%s" % [name, p.query()]
	ok("each_builtin_skin_applies_its_bundle_and_names_its_colours", all_apply and ObsPrefs.SKIN_ORDER.size() == ObsPrefs.SKINS.size(), detail)
	var sw := ObsPrefs.new()
	sw.set_skin("retro")
	sw.set_value("style", "modern") # a refinement after the skin
	var sw2 := ObsPrefs.new()
	sw2.set_skin("retro")
	sw2.set_value("style", "broadcast") # the default value, but not the skin's: it must be carried
	sw.set_skin("default") # one click back to today's look
	ok("skin_refinements_are_carried_and_default_resets_the_bundle", sw2.query() == "skin=retro&style=broadcast" and sw.query() == "" and sw.value("look") == "smooth", sw2.query() + " | " + sw.query())
	var bad := ObsPrefs.new()
	for v in ["../x", "Neon", "a_b", "x".repeat(25), "", 3, null]:
		bad.set_value("skin", v)
		if bad.value("skin") != "default":
			ok("skin_bad_value_is_the_default", false, str(v))
	bad.set_skin("my-skin")
	var rt := ConfigFile.new()
	bad.save_to(rt)
	var back := ObsPrefs.new()
	back.load_from(rt)
	ok("skin_bad_values_are_the_default_and_an_own_skin_round_trips", bad.value("skin") == "my-skin" and back.value("skin") == "my-skin" and back.query() == "skin=my-skin" and (func():
		var h := ObsPrefs.new()
		h.set_skin("../../x")
		return h.value("skin") == "default").call())
	ok("skin_names_and_files_are_validated", ObsPrefs.skin_name_ok("a-1") and ObsPrefs.skin_name_ok("x".repeat(24)) and not ObsPrefs.skin_name_ok("x".repeat(25)) and not ObsPrefs.skin_name_ok("")
		and not ObsPrefs.skin_name_ok("A") and not ObsPrefs.skin_name_ok("a.b") and not ObsPrefs.skin_name_ok("a/b") and not ObsPrefs.skin_name_ok("..")
		and ObsPrefs.skin_file_ok("skin.css") and ObsPrefs.skin_file_ok("Pic_1-b.png") and not ObsPrefs.skin_file_ok("skin.js") and not ObsPrefs.skin_file_ok("a.b.png")
		and not ObsPrefs.skin_file_ok("../a.png") and not ObsPrefs.skin_file_ok(".png") and not ObsPrefs.skin_file_ok("a.png.js") and not ObsPrefs.skin_file_ok("SKIN.CSS"))

	# the streamer's own skins on disk
	var root_dir := "user://check-obs-skins"
	for sub in ["mine", "bigcss", "toomany", "bad", "empty"]:
		DirAccess.make_dir_recursive_absolute(root_dir.path_join(sub))
	control.skin_dir = root_dir
	var png := ObsState.icon_png(test_icon())
	_write(root_dir.path_join("mine/skin.css"), "body { color: red; }".to_utf8_buffer())
	_write(root_dir.path_join("mine/pic.png"), png)
	_write(root_dir.path_join("mine/Big_One.png"), png)
	_write(root_dir.path_join("mine/evil.js"), "alert(1)".to_utf8_buffer())
	_write(root_dir.path_join("mine/skin.css.map"), "{}".to_utf8_buffer())
	_write(root_dir.path_join("mine/notpng.png"), "<script>alert(1)</script> not a png".to_utf8_buffer())
	var big := PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10])
	big.resize(ObsPrefs.SKIN_PNG_MAX + 1)
	_write(root_dir.path_join("mine/huge.png"), big)
	var limit := PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10])
	limit.resize(ObsPrefs.SKIN_PNG_MAX)
	_write(root_dir.path_join("mine/limit.png"), limit)
	var css_big := PackedByteArray()
	css_big.resize(ObsPrefs.SKIN_CSS_MAX + 1)
	css_big.fill(32)
	_write(root_dir.path_join("bigcss/skin.css"), css_big)
	var css_max := PackedByteArray()
	css_max.resize(ObsPrefs.SKIN_CSS_MAX)
	css_max.fill(32)
	_write(root_dir.path_join("bad/skin.css"), css_max)
	for i in 17:
		_write(root_dir.path_join("toomany/p%02d.png" % i), png)
	_write(root_dir.path_join("toomany/skin.css"), "a{}".to_utf8_buffer())
	DirAccess.make_dir_recursive_absolute(root_dir.path_join("mine/sub"))
	_write(root_dir.path_join("mine/sub/skin.css"), "x{}".to_utf8_buffer())
	var css := get_(port, "/skin/mine/skin.css")
	ok("skin_css_is_served_as_css", css.code == 200 and css.headers.get("content-type") == "text/css; charset=utf-8" and css.body == "body { color: red; }"
		and str(css.headers.get("content-security-policy", "")).contains("default-src 'self'") and css.headers.get("x-content-type-options") == "nosniff", str(css))
	var pic := get_(port, "/skin/mine/pic.png")
	ok("skin_png_is_served_as_a_png", pic.code == 200 and pic.headers.get("content-type") == "image/png" and int(pic.headers.get("content-length", "0")) == png.size() and get_(port, "/skin/mine/Big_One.png").code == 200)
	ok("skin_head_has_no_body", (func():
		var r := http(port, "HEAD /skin/mine/skin.css HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n\r\n" % port)
		return r.code == 200 and r.body == "").call())
	var refusals := {
		"a_js_file": "/skin/mine/evil.js", "a_map_file": "/skin/mine/skin.css.map", "a_png_that_is_not_a_png": "/skin/mine/notpng.png", "a_png_over_2_mb": "/skin/mine/huge.png",
		"a_css_over_64_kb": "/skin/bigcss/skin.css", "an_unknown_skin": "/skin/nothere/skin.css", "an_unknown_file": "/skin/mine/missing.png",
		"upper_case_name": "/skin/Mine/skin.css", "a_dot_in_the_name": "/skin/mi.ne/skin.css", "a_name_of_25_characters": "/skin/" + "a".repeat(25) + "/skin.css",
		"an_underscore_name": "/skin/my_skin/skin.css", "traversal_dotdot": "/skin/../project.godot", "traversal_in_the_file": "/skin/mine/../mine/skin.css",
		"traversal_encoded": "/skin/mine/%2e%2e/mine/skin.css", "traversal_encoded_slash": "/skin/mine%2fskin.css", "traversal_to_the_user_folder": "/skin/mine/..%2f..%2fportal.cfg",
		"a_sub_folder": "/skin/mine/sub/skin.css", "no_file": "/skin/mine", "no_file_slash": "/skin/mine/", "nothing": "/skin/", "skin_css_upper": "/skin/mine/SKIN.CSS",
		"backslash": "/skin/mine/..\\skin.css", "a_query_does_not_help": "/skin/mine/evil.js?skin.css", "css_name_as_png": "/skin/mine/skin.css.png",
		"a_name_with_a_space": "/skin/my%20skin/skin.css", "a_17th_png": "/skin/toomany/p16.png"}
	var all_404 := true
	var first_bad := ""
	for k in refusals:
		var r := get_(port, refusals[k])
		if r.code != 404:
			all_404 = false
			first_bad += " %s=%d" % [k, r.code]
	ok("skin_every_refusal_is_a_404", all_404, first_bad)
	ok("skin_the_first_16_png_files_are_served", get_(port, "/skin/toomany/p00.png").code == 200 and get_(port, "/skin/toomany/p15.png").code == 200 and control.skin_pngs("toomany").size() == 16)
	ok("skin_png_at_exactly_2_mb_is_served_css_at_exactly_64_kb_too", get_(port, "/skin/mine/limit.png").code == 200 and get_(port, "/skin/bad/skin.css").code == 200)
	ok("skin_list_has_only_skins_that_would_be_served", control.skin_list() == ["bad", "mine", "toomany"], str(control.skin_list()))
	ok("skin_post_is_405", http(port, "POST /skin/mine/skin.css HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nContent-Length: 0\r\n\r\n" % port).code == 405)
	ok("skin_foreign_host_403", http(port, "GET /skin/mine/skin.css HTTP/1.1\r\nHost: evil.example:%d\r\n\r\n" % port).code == 403)
	ok("skin_server_ignores_the_route_for_other_assets", get_(port, "/obs.css").code == 200 and get_(port, "/obs.js").code == 200 and get_(port, "/view/all?skin=neon").code == 200)
	# the page lists the streamer's skins
	var sbox := VBoxContainer.new()
	root.add_child(sbox)
	ObsPage.fill(sbox, func(): pass)
	var so: OptionButton = sbox.find_child("ObsSkin", true, false)
	ok("page_lists_the_builtin_and_the_streamers_skins", so != null and so.item_count == ObsPrefs.SKIN_ORDER.size() + 3, str(so.item_count if so else -1))
	sbox.queue_free()
	control.set_skin("mine")
	ok("control_saves_an_own_skin_and_a_builtin_one_sets_the_bundle", control.prefs.value("skin") == "mine" and control.prefs.query() == "skin=mine" and (func():
		control.set_skin("neon")
		return control.prefs.value("style") == "broadcast" and control.prefs.value("palette") == "night" and control.prefs.query() == "skin=neon").call())
	control.set_skin("default")
	for sub in ["mine/sub", "mine", "bigcss", "toomany", "bad", "empty"]:
		var dir := root_dir.path_join(sub)
		for f in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir.path_join(f))
		DirAccess.remove_absolute(dir)
	DirAccess.remove_absolute(root_dir)
	control.skin_dir = ObsPrefs.SKIN_DIR


# ---- OBS-SKIN: the frame choice, "Import a theme..." (a .zip, a folder or one .png) and the refusals that write nothing ----
func _zip(path: String, entries: Array) -> void: # entries: [[name, bytes], ...]
	var z := ZIPPacker.new()
	z.open(path)
	for e in entries:
		z.start_file(e[0])
		z.write_file(e[1])
		z.close_file()
	z.close()


func _tree(root_dir: String) -> Array: # every file and folder below root_dir, sorted: what a refused import must leave unchanged
	var out: Array = []
	if not DirAccess.dir_exists_absolute(root_dir):
		return out
	for d in DirAccess.get_directories_at(root_dir):
		out.append(d + "/")
		for f in DirAccess.get_files_at(root_dir.path_join(d)):
			out.append(d + "/" + f)
	for f in DirAccess.get_files_at(root_dir):
		out.append(f)
	out.sort()
	return out


func _rm_all(dir: String) -> void:
	for d in DirAccess.get_directories_at(dir):
		_rm_all(dir.path_join(d))
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)


func check_frame_and_import(port: int) -> void:
	# the option: on top by default, "instead" is carried in the address, a bad value is the default
	var fp := ObsPrefs.new()
	ok("frame_defaults_to_on_top_and_adds_nothing_to_the_address", fp.value("frame") == "over" and fp.query() == "" and fp.url_vertical() == "http://127.0.0.1:%d/view/scene?format=vertical" % fp.port)
	fp.set_skin("mine")
	fp.set_value("frame", "instead")
	ok("frame_instead_is_carried_in_both_scene_addresses", fp.query() == "skin=mine&frame=instead" and fp.url("scene").ends_with("/view/scene?skin=mine&frame=instead")
		and fp.url_vertical().ends_with("/view/scene?format=vertical&skin=mine&frame=instead"), fp.query())
	fp.set_value("frame", "sideways")
	ok("frame_bad_value_is_on_top", fp.value("frame") == "over")
	var fc := ConfigFile.new()
	fp.set_value("frame", "instead")
	fp.save_to(fc)
	var fq := ObsPrefs.new()
	fq.load_from(fc)
	ok("frame_choice_round_trips_the_config", fq.value("frame") == "instead")

	var root_dir := "user://check-obs-import"
	_rm_all_safe(root_dir)
	var skins := root_dir.path_join("skins")
	var src := root_dir.path_join("src")
	DirAccess.make_dir_recursive_absolute(src)
	control.skin_dir = skins
	var png := ObsState.icon_png(test_icon())
	var css := "body { color: red; }".to_utf8_buffer()

	# every message exists: each refusal code the importer can give has its words, in LABELS
	var codes := {}
	var imp := FileAccess.get_file_as_string("res://obs_import.gd")
	var rx := RegEx.new()
	rx.compile("_no\\(\"(\\w+)\"")
	for m in rx.search_all(imp):
		codes[m.get_string(1)] = true
	var words := true
	for cd in codes:
		if not ObsPrefs.LABELS.has("import_err_" + cd):
			words = false
			print("OBS missing words for ", cd)
	ok("every_import_refusal_has_its_words", words and codes.size() >= 12, str(codes.keys()))

	# a zip: skin.css and two pictures, the frame among them
	_zip(src.path_join("My Theme!.zip"), [["skin.css", css], ["frame.png", png], ["frame-vertical.png", png], ["badge.png", png]])
	var r: Dictionary = control.import_theme(src.path_join("My Theme!.zip"))
	ok("import_zip_makes_a_valid_skin_and_selects_it", r.ok and r.name == "my-theme" and _tree(skins) == ["my-theme/", "my-theme/badge.png", "my-theme/frame-vertical.png", "my-theme/frame.png", "my-theme/skin.css"]
		and control.prefs.value("skin") == "my-theme" and control.skin_list() == ["my-theme"] and control.skin_file("my-theme", "frame.png") == png and control.skin_file("my-theme", "skin.css") == css, str(r) + str(_tree(skins)))
	# the same zip again does not overwrite: it becomes my-theme-2; a built-in name is never reused
	var r2: Dictionary = control.import_theme(src.path_join("My Theme!.zip"))
	_zip(src.path_join("neon.zip"), [["frame.png", png]])
	var r3: Dictionary = control.import_theme(src.path_join("neon.zip"))
	ok("import_never_overwrites_and_never_takes_a_builtin_name", r2.ok and r2.name == "my-theme-2" and r3.ok and r3.name == "neon-2" and control.skin_list() == ["my-theme", "my-theme-2", "neon-2"], str([r2, r3]))
	# a zip made from a folder (one folder at the top) is read inside it
	_zip(src.path_join("wrapped.zip"), [["wrapped/", PackedByteArray()], ["wrapped/skin.css", css], ["wrapped/logo.png", png], ["__MACOSX/wrapped/._skin.css", css], ["wrapped/.DS_Store", css]])
	var r4: Dictionary = control.import_theme(src.path_join("wrapped.zip"))
	ok("import_zip_with_a_top_folder_and_system_junk", r4.ok and r4.name == "wrapped" and _tree(skins.path_join("wrapped")) == ["logo.png", "skin.css"], str(r4))
	# an OS path, as the file dialog gives it
	_zip(src.path_join("os.zip"), [["skin.css", css]])
	var r5: Dictionary = control.import_theme(ProjectSettings.globalize_path(src.path_join("os.zip")))
	ok("import_takes_an_os_path", r5.ok and r5.name == "os", str(r5))

	# a folder
	var fdir := src.path_join("Folder Theme")
	DirAccess.make_dir_recursive_absolute(fdir)
	_write(fdir.path_join("skin.css"), css)
	_write(fdir.path_join("frame.png"), png)
	var r6: Dictionary = control.import_theme(ProjectSettings.globalize_path(fdir) + "/")
	ok("import_folder_makes_a_valid_skin", r6.ok and r6.name == "folder-theme" and _tree(skins.path_join("folder-theme")) == ["frame.png", "skin.css"] and control.prefs.value("skin") == "folder-theme", str(r6))
	# a folder inside a folder (a theme unpacked by hand from a zip)
	var odir := src.path_join("outer")
	DirAccess.make_dir_recursive_absolute(odir.path_join("inner"))
	_write(odir.path_join("inner/frame.png"), png)
	var r7: Dictionary = control.import_theme(odir)
	ok("import_folder_with_a_single_folder_inside_reads_inside_it", r7.ok and r7.name == "outer" and _tree(skins.path_join("outer")) == ["frame.png"], str(r7))

	# one PNG: becomes a skin with only frame.png; it is listed and served
	_write(src.path_join("My Frame.PNG"), png)
	var r8: Dictionary = control.import_theme(src.path_join("My Frame.PNG"))
	ok("import_single_png_makes_a_frame_only_skin", r8.ok and r8.name == "my-frame" and _tree(skins.path_join("my-frame")) == ["frame.png"] and control.skin_list().has("my-frame")
		and control.skin_file("my-frame", "frame.png") == png and control.prefs.value("skin") == "my-frame" and control.prefs.query() == "skin=my-frame", str(r8))
	ok("a_frame_only_folder_made_by_hand_is_listed", (func():
		DirAccess.make_dir_recursive_absolute(skins.path_join("byhand"))
		_write(skins.path_join("byhand/frame-vertical.png"), png)
		var listed: bool = control.skin_list().has("byhand")
		DirAccess.remove_absolute(skins.path_join("byhand/frame-vertical.png"))
		DirAccess.remove_absolute(skins.path_join("byhand"))
		return listed).call())
	ok("the_frame_png_is_served_by_the_skin_route", get_(port, "/skin/my-frame/frame.png").code == 200 and get_(port, "/skin/my-frame/frame.png").headers.get("content-type") == "image/png"
		and get_(port, "/skin/my-frame/frame-vertical.png").code == 404)

	# every refusal leaves the skins folder exactly as it was, and nothing appears next to it either
	var big_png := PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10])
	big_png.resize(ObsPrefs.SKIN_PNG_MAX + 1)
	var big_css := PackedByteArray()
	big_css.resize(ObsPrefs.SKIN_CSS_MAX + 1)
	big_css.fill(32)
	var many: Array = [["skin.css", css]]
	for i in 17:
		many.append(["p%02d.png" % i, png])
	var nul_css := PackedByteArray([97, 0, 98])
	var bad_zips := {
		"traversal_dotdot_file": [[["../evil.css", css], ["skin.css", css]], "path"],
		"traversal_in_the_middle": [[["a/../../evil.png", png], ["skin.css", css]], "path"],
		"traversal_inside_a_folder": [[["x/../../skin.css", css]], "path"],
		"absolute_path": [[["/tmp/evil.png", png], ["skin.css", css]], "path"],
		"drive_path": [[["C:/evil.png", png], ["skin.css", css]], "path"],
		"backslash_path": [[["..\\evil.png", png], ["skin.css", css]], "path"],
		"png_over_2_mb": [[["skin.css", css], ["frame.png", big_png]], "png_size"],
		"css_over_64_kb": [[["skin.css", big_css], ["frame.png", png]], "css_size"],
		"empty_css": [[["skin.css", PackedByteArray()], ["frame.png", png]], "css_size"],
		"css_with_a_nul": [[["skin.css", nul_css]], "css_size"],
		"a_js_file": [[["skin.css", css], ["run.js", "alert(1)".to_utf8_buffer()]], "bad_file"],
		"a_html_file": [[["skin.css", css], ["index.html", css]], "bad_file"],
		"a_svg_file": [[["skin.css", css], ["a.svg", css]], "bad_file"],
		"a_png_with_a_dot_name": [[["skin.css", css], ["a.b.png", png]], "bad_file"],
		"an_upper_case_extension": [[["skin.css", css], ["a.PNG", png]], "bad_file"],
		"17_pictures": [many, "png_count"],
		"a_file_in_a_sub_folder": [[["skin.css", css], ["art/pic.png", png]], "subfolder"],
		"a_png_that_is_not_a_png": [[["skin.css", css], ["frame.png", "<script>alert(1)</script> not a png".to_utf8_buffer()]], "png_bad"],
		"nothing_but_junk": [[["__MACOSX/x", css], [".DS_Store", css]], "empty"],
		"only_pictures_no_frame_no_css": [[["a.png", png]], "empty"],
		"a_zip_with_nothing": [[], "empty"],
		"the_same_file_twice": [[["skin.css", css], ["frame.png", png], ["frame.png", png]], "dup"],
	}
	var seen_codes := {}
	var all_refused := true
	var detail := ""
	var tree0 := _tree(skins)
	for k in bad_zips:
		var zp: String = src.path_join(k + ".zip")
		_zip(zp, bad_zips[k][0])
		var skin_before: Variant = control.prefs.value("skin")
		var rr: Dictionary = control.import_theme(zp)
		seen_codes[rr.get("code", "")] = true
		var line := ObsControl.import_message(rr)
		if line.contains("%") or line.length() < 20:
			all_refused = false
			detail += " words(%s)=%s" % [k, line]
		if rr.ok or rr.code != bad_zips[k][1] or _tree(skins) != tree0 or control.prefs.value("skin") != skin_before:
			all_refused = false
			detail += " %s=%s" % [k, str(rr)]
	ok("every_bad_zip_is_refused_with_its_reason_and_writes_nothing", all_refused, detail)
	ok("no_zip_wrote_outside_its_skin_folder", not FileAccess.file_exists(root_dir.path_join("evil.css")) and not FileAccess.file_exists("user://evil.css") and not FileAccess.file_exists(skins.path_join("evil.css"))
		and not FileAccess.file_exists("/tmp/evil.png") and _tree(root_dir.path_join("skins")) == tree0)
	# a file that is not a zip, a zip over the cap, other kinds
	_write(src.path_join("garbage.zip"), "this is not a zip file at all".to_utf8_buffer())
	var big_zip := PackedByteArray()
	big_zip.resize(ObsImport.ZIP_MAX + 1)
	_write(src.path_join("huge.zip"), big_zip)
	_write(src.path_join("script.js"), "alert(1)".to_utf8_buffer())
	_write(src.path_join("theme.rar"), css)
	var misc := {"garbage.zip": "zip_bad", "huge.zip": "zip_big", "script.js": "kind", "theme.rar": "kind", "missing.zip": "read", "missing-folder": "read"}
	var misc_ok := true
	var misc_detail := ""
	for k in misc:
		var mr: Dictionary = control.import_theme(src.path_join(k))
		if mr.ok or mr.code != misc[k] or _tree(skins) != tree0:
			misc_ok = false
			misc_detail += " %s=%s" % [k, str(mr)]
	ok("a_non_zip_a_huge_zip_other_kinds_and_missing_paths_are_refused", misc_ok, misc_detail)
	# a zip whose declared size is small but whose inflated size would be larger is read only up to the declared size (ZIPReader); a lie in
	# the other direction (declared big) is refused before reading. Here: a PNG that is 3 MB of zeros packs to a few KB yet is refused by size.
	var zeros := PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10])
	zeros.resize(3 * 1024 * 1024)
	_zip(src.path_join("bomb.zip"), [["frame.png", zeros]])
	var br: Dictionary = control.import_theme(src.path_join("bomb.zip"))
	ok("a_small_zip_that_inflates_past_the_cap_is_refused", not br.ok and br.code == "png_size" and _tree(skins) == tree0 and FileAccess.open(src.path_join("bomb.zip"), FileAccess.READ).get_length() < 100000, str(br))
	# a zip packed with a method that cannot be inflated (14, LZMA): refused as a bad zip, not as a picture over its size limit
	_zip(src.path_join("lzma.zip"), [["frame.png", png]])
	var lz := FileAccess.get_file_as_bytes(src.path_join("lzma.zip"))
	lz.encode_u16(8, 14) # the local header's method
	for i in lz.size() - 12:
		if lz.decode_u32(i) == 0x02014b50:
			lz.encode_u16(i + 10, 14) # the central directory's
	_write(src.path_join("lzma.zip"), lz)
	var lr: Dictionary = control.import_theme(src.path_join("lzma.zip"))
	ok("a_zip_packed_with_an_unsupported_method_is_a_bad_zip", not lr.ok and lr.code == "zip_bad" and _tree(skins) == tree0, str(lr))
	# bad folders
	var bf := src.path_join("badfolder")
	DirAccess.make_dir_recursive_absolute(bf)
	_write(bf.path_join("skin.css"), css)
	_write(bf.path_join("run.js"), css)
	var bf2 := src.path_join("manypngs")
	DirAccess.make_dir_recursive_absolute(bf2)
	for i in 17:
		_write(bf2.path_join("p%02d.png" % i), png)
	_write(bf2.path_join("skin.css"), css)
	var bf3 := src.path_join("subs")
	DirAccess.make_dir_recursive_absolute(bf3.path_join("deeper"))
	_write(bf3.path_join("skin.css"), css)
	_write(bf3.path_join("deeper/pic.png"), png)
	var bf4 := src.path_join("emptyfolder")
	DirAccess.make_dir_recursive_absolute(bf4)
	var fold := {"badfolder": "bad_file", "manypngs": "png_count", "subs": "subfolder", "emptyfolder": "empty"}
	var fold_ok := true
	var fold_detail := ""
	for k in fold:
		var fr: Dictionary = control.import_theme(src.path_join(k))
		if fr.ok or fr.code != fold[k] or _tree(skins) != tree0:
			fold_ok = false
			fold_detail += " %s=%s" % [k, str(fr)]
	ok("bad_folders_are_refused_and_write_nothing", fold_ok, fold_detail)
	_write(src.path_join("fake.png"), "not a png".to_utf8_buffer())
	var fk: Dictionary = control.import_theme(src.path_join("fake.png"))
	ok("a_fake_png_is_refused", not fk.ok and fk.code == "png_bad" and _tree(skins) == tree0, str(fk))
	var fake2 := PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
	_write(src.path_join("fake2.png"), fake2)
	var fk2: Dictionary = control.import_theme(src.path_join("fake2.png"))
	ok("a_png_without_the_signature_is_refused", not fk2.ok and fk2.code == "png_bad" and _tree(skins) == tree0, str(fk2))
	ok("a_name_is_made_safe", ObsImport.theme_name("My Theme!") == "my-theme" and ObsImport.theme_name("../../x") == "x" and ObsImport.theme_name("###") == "theme" and ObsImport.theme_name("A".repeat(40)).length() == 24
		and ObsPrefs.skin_name_ok(ObsImport.theme_name("Ünï cödé 1")) and ObsImport.theme_name("-a--b-") == "a-b")

	# the Settings page: the buttons, the notice with the result, the themes folder
	var ibox := VBoxContainer.new()
	root.add_child(ibox)
	ObsPage.fill(ibox, func(): pass)
	ok("page_has_the_three_theme_buttons_and_the_frame_choice", ibox.find_child("ObsImportFile", true, false) is Button and ibox.find_child("ObsImportFolder", true, false) is Button
		and ibox.find_child("ObsOpenThemes", true, false) is Button)
	var opened := []
	control.shell_open = func(p: String) -> int:
		opened.append(p)
		return OK
	ok("open_themes_folder_makes_it_and_opens_it", control.open_themes_folder() == OK and opened == [ProjectSettings.globalize_path(skins)] and DirAccess.dir_exists_absolute(skins), str(opened))
	control.shell_open = Callable()
	var redraws := []
	var pr: Dictionary = ObsPage.import_picked(ibox, control, src.path_join("os.zip"), func(): redraws.append(1))
	# (the dialog itself needs a live tree, which this script does not have while it runs: the words it shows are checked here)
	var msg_ok := ObsControl.import_message(pr)
	ok("a_pick_is_imported_selected_and_the_result_is_said_in_words", pr.ok and pr.name == "os-2" and control.prefs.value("skin") == "os-2" and msg_ok.contains("os-2")
		and Notices.spec("D45", {"title": ObsPrefs.labels().import_title, "body": msg_ok}).title == ObsPrefs.labels().import_title, msg_ok)
	var pr2: Dictionary = ObsPage.import_picked(ibox, control, src.path_join("a_js_file.zip"), func(): pass)
	var msg_no := ObsControl.import_message(pr2)
	ok("a_refusal_is_said_with_its_reason_and_changes_nothing", not pr2.ok and msg_no.contains("run.js") and msg_no.begins_with(ObsPrefs.labels().import_refused.substr(0, 20)) and control.prefs.value("skin") == "os-2", msg_no)
	ibox.queue_free()
	control.set_skin("default")
	control.skin_dir = ObsPrefs.SKIN_DIR
	_rm_all_safe(root_dir)
	ok("the_import_check_cleaned_up", not DirAccess.dir_exists_absolute(root_dir))


func _rm_all_safe(dir: String) -> void:
	if DirAccess.dir_exists_absolute(dir):
		_rm_all(dir)


func _all_text(n: Node) -> String:
	var t := ""
	if n is Label:
		t += n.text + " "
	elif n is RichTextLabel:
		t += n.get_parsed_text() + " "
	elif n is Button:
		t += n.text + " "
	for c in n.get_children():
		t += _all_text(c)
	return t


func _write(path: String, data: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


func test_icon() -> String:
	var frame := "21" + "00".repeat(511)
	var pal := "0000" + "1f00" + "007c" + "0000".repeat(13)
	return frame + pal


func find_names(n: Node, prefix: String, out: Array) -> void:
	if str(n.name).begins_with(prefix):
		out.append(n)
	for c in n.get_children():
		find_names(c, prefix, out)

# ---- a WebSocket client for the ws_* rows: raw frames over StreamPeerTCP, the server pumped by hand like http() ----
func ws_bytes(n: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(n)
	return b


# Opens a socket with this Origin ("" sends none): {peer, code, accept, key, buf, frames: [[op, payload]], closed}
func ws_open(port: int, origin: String) -> Dictionary:
	var c := StreamPeerTCP.new()
	var key := Marshalls.raw_to_base64(Crypto.new().generate_random_bytes(16))
	var w := {"peer": c, "code": 0, "accept": "", "key": key, "buf": PackedByteArray(), "frames": [], "closed": false}
	if c.connect_to_host("127.0.0.1", port) != OK:
		return w
	var req := "GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n%s\r\n" % [
		port, key, ("Origin: %s\r\n" % origin) if origin != "" else ""]
	var sent := false
	for _i in 300:
		control.server.poll()
		c.poll()
		var st := c.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED and not sent:
			c.put_data(req.to_utf8_buffer())
			sent = true
		var n := c.get_available_bytes() if st == StreamPeerTCP.STATUS_CONNECTED else 0
		if n > 0:
			w.buf.append_array(c.get_data(n)[1])
		var end: int = ObsServer._head_end(w.buf)
		if end >= 0:
			var lines: PackedStringArray = (w.buf as PackedByteArray).slice(0, end).get_string_from_utf8().split("\r\n")
			w.code = int(lines[0].get_slice(" ", 1))
			for l in lines:
				if l.to_lower().begins_with("sec-websocket-accept:"):
					w.accept = l.substr(21).strip_edges()
			w.buf = w.buf.slice(end + 4)
			break
		if sent and st != StreamPeerTCP.STATUS_CONNECTED:
			w.closed = true
			break
		OS.delay_msec(3)
	return w


# A frame from the page: FIN set, masked unless told otherwise (payloads under 126 bytes here)
func ws_send(w: Dictionary, op: int, payload: PackedByteArray, masked := true) -> void:
	var out := PackedByteArray([0x80 | op, (0x80 if masked else 0) | payload.size()])
	if masked:
		var mask := Crypto.new().generate_random_bytes(4)
		out.append_array(mask)
		for i in payload.size():
			out.append(payload[i] ^ mask[i % 4])
	else:
		out.append_array(payload)
	(w.peer as StreamPeerTCP).put_data(out)


# Pumps the server and reads frames for up to ms, or until until_fn(w) holds
func ws_pump(w: Dictionary, ms: int, until_fn := Callable()) -> void:
	var c: StreamPeerTCP = w.peer
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		control.server.poll()
		c.poll()
		var st := c.get_status()
		var n := c.get_available_bytes() if st == StreamPeerTCP.STATUS_CONNECTED else 0
		if n > 0:
			w.buf.append_array(c.get_data(n)[1])
		while w.buf.size() >= 2:
			var len := int(w.buf[1]) & 0x7F
			var at := 2
			if len == 126:
				if w.buf.size() < 4:
					break
				len = (int(w.buf[2]) << 8) | int(w.buf[3])
				at = 4
			elif len == 127:
				if w.buf.size() < 10:
					break
				len = 0
				for i in 8:
					len = (len << 8) | int(w.buf[2 + i])
				at = 10
			if w.buf.size() < at + len:
				break
			w.frames.append([int(w.buf[0]) & 0x0F, w.buf.slice(at, at + len)])
			w.buf = w.buf.slice(at + len)
		if st != StreamPeerTCP.STATUS_CONNECTED:
			w.closed = true
		if w.closed or (until_fn.is_valid() and until_fn.call(w)):
			return
		OS.delay_msec(3)


func ws_ops(w: Dictionary) -> Array:
	var out: Array = []
	for f in w.frames:
		out.append(f[0])
	return out


# The binary messages so far as "user channel" (their Base fields 2 and 1)
func ws_binary(w: Dictionary) -> Array:
	var out: Array = []
	for f in w.frames:
		if f[0] == 2:
			var fl := pb(f[1])
			out.append("%s %s" % [(pb_one(fl, 2, PackedByteArray()) as PackedByteArray).get_string_from_utf8(), (pb_one(fl, 1, PackedByteArray()) as PackedByteArray).get_string_from_utf8()])
	return out


func ws_close_code(w: Dictionary) -> int:
	for f in w.frames:
		if f[0] == 8 and (f[1] as PackedByteArray).size() >= 2:
			return (int(f[1][0]) << 8) | int(f[1][1])
	return -1


# ---- The Pokélink v2 adapter (pokelink_feed.gd). portal/pokelink.test.mjs decodes the same bytes with its own decoder. ----

# A co-op feed for the adapter: this player on a current build (personality, gender, item), the partner on a build older than
# (no personality: pid 0, the fallback key), two identical old graves on the partner's side (the repeat suffix)
func pl_status() -> Dictionary:
	var nm := {"12": "BUTTERFREE", "25": "PIKACHU", "4": "CHARMANDER", "129": "MAGIKARP"}
	var am := {"16": "Route 101", "17": "Route 102", "18": "Route 103"}
	var me := {"p": [{"s": 25, "l": 14, "h": 30, "m": 40, "st": 8, "n": "Zappy", "pv": 3735928559, "g": 1, "it": 13, "sh": 1, "ty": [13], "nt": 5},
		{"s": 4, "l": 9, "h": 0, "m": 22, "st": 128, "pv": 77, "g": 0},
		{"s": 129, "l": 5, "h": 18, "m": 18, "st": 3, "pv": 2147483648, "g": 2, "e": 1}],
		"b": 133, "t": 90, "a": 16, "z": [], "d": [[25, 4, 18, "Zap", 77, 0, 20]], "nm": nm, "am": am,
		"tn": {"13": "Electric"}, "nn": {"5": "Bold"}, "im": {"13": "Oran Berry"}}
	var peer := {"p": [{"s": 25, "l": 7, "h": 12, "m": 22}, {"s": 12, "l": 11, "h": 30, "m": 31, "n": "Wing"}], "b": 1, "t": 80, "a": 17,
		"z": [], "d": [[12, 5, 17, ""], [12, 5, 17, ""]], "nm": nm, "am": am}
	return {"room": "ABCD1234", "in_room": true, "settings": {"shared": {"soul_link": true, "permadeath": true}}, "x": {"ob": {"me": me, "peer": peer}}}


func pl_feed() -> Dictionary:
	return ObsState.build(pl_status(), ObsPrefs.new(), [25], {25: "#f8d030"})


# A minimal protobuf reader for the rows below: [[field, wire, value]] (value an int for varints, bytes otherwise), [] if malformed
func pb(b: PackedByteArray) -> Array:
	var out: Array = []
	var i := 0
	while i < b.size():
		var k := pb_varint(b, i)
		if k[1] < 0:
			return []
		i = k[1]
		var field: int = k[0] >> 3
		var wire: int = k[0] & 7
		if wire == 0:
			var v := pb_varint(b, i)
			if v[1] < 0:
				return []
			out.append([field, 0, v[0]])
			i = v[1]
		elif wire == 2:
			var n := pb_varint(b, i)
			if n[1] < 0 or n[1] + n[0] > b.size():
				return []
			out.append([field, 2, b.slice(n[1], n[1] + n[0])])
			i = n[1] + n[0]
		elif wire == 1 or wire == 5:
			var w := 8 if wire == 1 else 4
			if i + w > b.size():
				return []
			out.append([field, wire, b.slice(i, i + w)])
			i += w
		else:
			return []
	return out


func pb_varint(b: PackedByteArray, i: int) -> Array:
	var v := 0
	var shift := 0
	while i < b.size() and shift < 70:
		var c := b[i]
		v |= (c & 0x7F) << shift
		i += 1
		shift += 7
		if c < 0x80:
			return [v, i]
	return [0, -1]


# The values of one field number, in order
func pb_all(fields: Array, n: int) -> Array:
	var out: Array = []
	for x in fields:
		if x[0] == n:
			out.append(x[2])
	return out


func pb_one(fields: Array, n: int, fallback: Variant = null) -> Variant:
	var a := pb_all(fields, n)
	return a[0] if a.size() == 1 else fallback


func pl_checks() -> void:
	ok("pl_varint_vectors", PL.varint(0).hex_encode() == "00" and PL.varint(1).hex_encode() == "01" and PL.varint(127).hex_encode() == "7f"
		and PL.varint(128).hex_encode() == "8001" and PL.varint(300).hex_encode() == "ac02" and PL.varint(4294967295).hex_encode() == "ffffffff0f"
		and PL.varint(-1).hex_encode() == "ffffffffffffffffff01" and pb_varint(PL.varint(-1), 0)[0] == -1, PL.varint(300).hex_encode())
	ok("pl_tags_and_length_delimited", PL.enc_varint(1, 150).hex_encode() == "089601" and PL.enc_string(2, "testing").hex_encode() == "120774657374696e67"
		and PL.enc_varint(37, 1).hex_encode() == "a80201" and PL.enc_bytes(3, PackedByteArray()).hex_encode() == "1a00" and PL.enc_bool(22, true).hex_encode() == "b00101")
	ok("pl_double_and_float_little_endian", PL.enc_double(6, 1.5).hex_encode() == "31000000000000f83f" and PL.enc_float(36, 1.5).hex_encode() == "a5020000c03f"
		and PL.enc_double(6, -2.25).hex_encode() == "3100000000000002c0", PL.enc_double(6, 1.5).hex_encode())
	var src := FileAccess.get_file_as_string("res://pokelink_feed.gd")
	ok("pl_field_table_names_the_upstream_commit", PL.UPSTREAM.contains("7f9e2f18") and src.contains("7f9e2f18cab9eed9ef581574fdb9245197f570fc")
		and PL.FIELDS.Pokemon.pid == 1 and PL.FIELDS.Pokemon.uid == 37 and PL.FIELDS.Base.channel == 1 and PL.FIELDS.Base.username == 2)
	ok("pl_adapter_is_pure", not src.contains("FileAccess") and not src.contains("StreamPeer") and not src.contains("TCPServer") and not src.contains("extends Node"))

	var feed := pl_feed()
	var msgs := PL.messages(feed)
	var order: Array = []
	for m in msgs:
		order.append("%s %s" % [m.user, m.channel])
	ok("pl_messages_both_players_in_order", order == ["P1 client:party:updated", "P1 client:badges:updated", "P1 client:graveyard:updated",
		"P2 client:party:updated", "P2 client:badges:updated", "P2 client:graveyard:updated"], str(order))
	var base_ok := true
	for m in msgs:
		var top := pb(m.bytes)
		base_ok = base_ok and top.size() >= 2 and top[0][0] == 1 and top[0][2].get_string_from_utf8() == m.channel and top[1][0] == 2 and top[1][2].get_string_from_utf8() == m.user
	ok("pl_every_message_starts_with_base", base_ok)
	var me_party := pb(msgs[0].bytes)
	var slots := pb_all(me_party, 3)
	var filled := 0
	for sl in slots:
		if pb_one(pb(sl), 1) != null:
			filled += 1
	ok("pl_party_has_six_slots_and_empties_have_no_pokemon", slots.size() == 6 and filled == 3, "%d %d" % [slots.size(), filled])
	var m0 := pb(pb_one(pb(slots[0]), 1, PackedByteArray()))
	var hp := pb(pb_one(m0, 7, PackedByteArray()))
	ok("pl_party_pokemon_fields", pb_one(m0, 1) == 3735928559 and pb_one(m0, 2) == 25 and pb_one(m0, 3) == 14 and pb_one(hp, 1) == 40 and pb_one(hp, 2) == 30
		and pb_one(m0, 12) == 1 and pb_one(m0, 18).get_string_from_utf8() == "Zappy" and pb_one(m0, 19) == 13 and pb_one(m0, 20) == 1 and pb_one(m0, 25) == 1
		and pb_one(m0, 22) == 0 and pb_one(m0, 37).get_string_from_utf8() == "3735928559" and pb_one(m0, 15).get_string_from_utf8() == "#f8d030"
		and pb_one(m0, 16).get_string_from_utf8() == "$POKELINK_HOST/icon/25.png", str(m0))
	var tr := pb(pb_one(m0, 13, PackedByteArray()))
	var en := pb(pb_one(tr, 1, PackedByteArray()))
	var lo := pb(pb_one(tr, 2, PackedByteArray()))
	ok("pl_translations_always_both", pb_one(en, 1).get_string_from_utf8() == "PIKACHU" and pb_one(lo, 1).get_string_from_utf8() == "PIKACHU"
		and pb_one(en, 2).get_string_from_utf8() == "Poisoned")
	var non_en := pb(pb(PL.pokemon(feed.me.party[0], "x", false)).filter(func(x): return x[0] == 13)[0][2])
	ok("pl_non_english_rom_leaves_the_english_name_empty", pb_all(non_en, 1).size() == 1 and pb_all(non_en, 2).size() == 1 and pb(pb_one(non_en, 1)).filter(func(x): return x[0] == 1).is_empty()
		and pb_one(pb(pb_one(non_en, 2)), 1).get_string_from_utf8() == "PIKACHU")
	# Feed API v1.1: types, nature and the held item's name where the themes read them
	var rich := {"species": 12, "name": "Butterfree", "level": 14, "hp": 5, "max": 40, "status": [], "pid": 7, "held_item": 13, "type_ids": [6, 2], "types": ["Bicho", "Volador"],
		"nature_id": 5, "nature": "Osada", "item_name": "Baya Zidra"}
	var rp := pb(PL.pokemon(rich, "u1"))
	var rtr := pb(rp.filter(func(x): return x[0] == 13)[0][2])
	var ren := pb(pb_one(rtr, 1, PackedByteArray()))
	var rlo := pb(pb_one(rtr, 2, PackedByteArray()))
	var en_types: Array = pb_all(ren, 3).map(func(b): return b.get_string_from_utf8())
	var lo_types: Array = pb_all(rlo, 3).map(func(b): return b.get_string_from_utf8())
	ok("pl_types_nature_item_name_in_translations", en_types == ["Bug", "Flying"] and lo_types == ["Bicho", "Volador"]
		and pb_one(ren, 12).get_string_from_utf8() == "Bold" and pb_one(rlo, 12).get_string_from_utf8() == "Osada"
		and pb_one(ren, 5).get_string_from_utf8() == "Baya Zidra" and pb_one(rlo, 5).get_string_from_utf8() == "Baya Zidra"
		and pb_one(rp, 24) == 5, str(rp))
	var rn := pb(pb(PL.pokemon(rich, "u1", false)).filter(func(x): return x[0] == 13)[0][2])
	ok("pl_non_english_rom_sends_the_item_name_only_as_locale", pb_one(pb(pb_one(rn, 1)), 5) == null and pb_one(pb(pb_one(rn, 2)), 5).get_string_from_utf8() == "Baya Zidra"
		and pb_all(pb(pb_one(rn, 1)), 3).size() == 2)
	var bare := pb(PL.pokemon({"species": 25, "name": "PIKACHU", "level": 5, "status": []}, "u2"))
	var btr := pb(bare.filter(func(x): return x[0] == 13)[0][2])
	ok("pl_unknown_types_nature_item_are_left_out", pb_all(pb(pb_one(btr, 1)), 3).is_empty() and pb_one(pb(pb_one(btr, 1)), 12) == null and pb_one(bare, 24) == null
		and pb_one(pb(pb_one(btr, 1)), 5) == null)
	var m1 := pb(pb_one(pb(slots[1]), 1, PackedByteArray()))
	var m2 := pb(pb_one(pb(slots[2]), 1, PackedByteArray()))
	ok("pl_status_and_gender_enums", pb_one(m1, 12) == 6 and pb_one(m1, 20) == 0 and pb_one(m2, 12) == 2 and pb_one(m2, 20) == 2 and pb_one(m2, 22) == 1
		and pb_one(m2, 1) == 2147483648, str(m2))
	ok("pl_no_item_is_sent_as_zero", pb_one(m1, 19) == 0 and pb_all(m1, 18).is_empty(), str(m1))
	# the partner on an older build: pid 0 -> the fallback key (slot plus species), never 0, and gender left out (unknown is not male)
	var p0 := pb(pb_one(pb(pb_all(pb(msgs[3].bytes), 3)[0]), 1, PackedByteArray()))
	var p1 := pb(pb_one(pb(pb_all(pb(msgs[3].bytes), 3)[1]), 1, PackedByteArray()))
	ok("pl_pid_zero_gets_the_slot_and_species_key", pb_one(p0, 37).get_string_from_utf8() == "slot0-25" and pb_one(p0, 1) == (PL.fnv1a("slot0-25") | 0x80000000)
		and pb_one(p1, 37).get_string_from_utf8() == "slot1-12" and pb_one(p0, 1) != pb_one(p1, 1) and pb_one(p0, 1) != 0 and pb_all(p0, 20).is_empty(), str(p0))
	ok("pl_fnv1a_vectors", PL.fnv1a("") == 0x811c9dc5 and PL.fnv1a("a") == 0xe40c292c and PL.fnv1a("foobar") == 0xbf9cf968)
	# badges
	var bl := pb_all(pb(msgs[1].bytes), 3)
	var got: Array = []
	for b in bl:
		got.append(pb_one(pb(b), 4, 0))
	var b0 := pb(bl[0])
	ok("pl_badges_eight_from_the_mask", bl.size() == 8 and got == [1, 0, 1, 0, 0, 0, 0, 1] and pb_one(b0, 1).get_string_from_utf8() == "1"
		and pb_one(b0, 3).get_string_from_utf8() == "Badge 1" and pb_one(b0, 5).get_string_from_utf8() == "$POKELINK_HOST/badge/1.png", str(got))
	# graves
	var gm := PL.graves(feed, "me")
	var gp := PL.graves(feed, "partner")
	ok("pl_grave_ids_unique_and_keyed", gm.size() == 1 and gm[0].grave_id == "me-77" and gp.size() == 2 and gp[0].grave_id == "partner-12-5-Route 102"
		and gp[1].grave_id == "partner-12-5-Route 102-2", str(gp))
	# a Ninjask and the Shedinja that came with it share the personality: two cards, two graves, whichever fell first
	var ninjask := {"side": "me", "species": 302, "pid": 88}
	var shedinja := {"side": "me", "species": 303, "pid": 88}
	var both: Array = [[ninjask, shedinja], [shedinja, ninjask]].map(func(y): return PL.graves({"graveyard": y}, "me").map(func(e): return e.grave_id))
	ok("pl_shedinja_has_its_own_key", PL.party_uid(ninjask, 0) == "88" and PL.party_uid(shedinja, 1) == "88-303"
		and both == [["me-88", "me-88-303"], ["me-88-303", "me-88"]], str(both))
	var g0 := pb(pb_all(pb(msgs[2].bytes), 3)[0])
	var meta := pb(pb_one(g0, 32, PackedByteArray()))
	ok("pl_grave_pokemon", pb_one(g0, 1) == 77 and pb_one(g0, 2) == 25 and pb_one(g0, 31) == 4 and pb_one(meta, 2).get_string_from_utf8() == "me-77"
		and pb_one(g0, 37).get_string_from_utf8() == "me-77" and pb_one(g0, 18).get_string_from_utf8() == "Zap" and pb_one(g0, 19) == 20
		and pb_one(pb(pb_one(pb(pb_one(g0, 13)), 2)), 11).get_string_from_utf8() == "Route 103", str(g0))
	var gq := pb(pb_all(pb(msgs[5].bytes), 3)[1])
	ok("pl_old_grave_gets_a_fallback_pid", pb_one(gq, 1) == (PL.fnv1a("partner-12-5-Route 102-2") | 0x80000000))
	var ch := PL.grave_changes(["me-77", "me-gone"], gm)
	var ch0 := PL.grave_changes([], gp)
	ok("pl_grave_changes", ch.died.is_empty() and ch.revived == ["me-gone"] and ch.ids == ["me-77"] and ch0.died.size() == 2 and ch0.revived.is_empty())
	var dth := pb(PL.death(gm[0], "P1"))
	var rev := PL.revive("me-77", "P1")
	ok("pl_death_and_revive", pb_one(dth, 1).get_string_from_utf8() == "client:party:death" and pb_one(pb(pb_one(dth, 3)), 37).get_string_from_utf8() == "me-77"
		and rev.hex_encode() == (PL.enc_string(1, "client:party:revive") + PL.enc_string(2, "P1") + PL.enc_string(3, "me-77")).hex_encode())
	# user names and privacy
	var pn := ObsPrefs.new()
	pn.name_me = "Ash"
	var dflt := PL.username("me", pn) == "P1" and PL.username("partner", null) == "P2"
	pn.set_value("show_names", true)
	ok("pl_user_names_only_when_shown", dflt and PL.username("me", pn) == "Ash" and PL.username("partner", pn) == "P2")
	var shown := ObsPrefs.new()
	shown.set_value("show_room", true)
	var leak := false
	for m in PL.messages(ObsState.build(pl_status(), shown)):
		leak = leak or m.bytes.hex_encode().contains("ABCD1234".to_utf8_buffer().hex_encode())
	ok("pl_room_code_never_in_the_bytes", not leak)
	var only_me := pl_status()
	only_me.x.ob.erase("peer")
	ok("pl_no_partner_no_partner_messages", PL.messages(ObsState.build(only_me, ObsPrefs.new())).size() == 3 and PL.messages(ObsState.build({}, ObsPrefs.new())).is_empty())
	pl_golden(feed, msgs)


# portal/pokelink.golden.json: the fixture feed and our bytes, decoded by portal/pokelink.test.mjs. This row fails when the encoder's
# output changes; POKELINK_GOLDEN_WRITE=1 rewrites the file (then the Node test says whether the new bytes still read back right).
func pl_golden(feed: Dictionary, msgs: Array) -> void:
	var gm := PL.graves(feed, "me")
	var data := {"upstream": PL.UPSTREAM, "feed": {"me": feed.me, "partner": feed.partner, "graveyard": feed.graveyard, "tints": feed.tints},
		"messages": [], "death": PL.death(gm[0], "P1", true, feed.tints).hex_encode(), "revive": PL.revive(gm[0].grave_id, "P1").hex_encode()}
	for m in msgs:
		data.messages.append({"side": m.side, "user": m.user, "channel": m.channel, "hex": m.bytes.hex_encode()})
	var path := ProjectSettings.globalize_path("res://").path_join("../pokelink.golden.json").simplify_path()
	if OS.get_environment("POKELINK_GOLDEN_WRITE") == "1":
		var w := FileAccess.open(path, FileAccess.WRITE)
		w.store_string(JSON.stringify(data, "  ") + "\n")
		w.close()
	var old: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var same: bool = old is Dictionary and old.get("messages") is Array and old.messages.size() == data.messages.size() and old.get("death") == data.death and old.get("revive") == data.revive
	if same:
		for i in data.messages.size():
			same = same and old.messages[i].get("hex") == data.messages[i].hex and old.messages[i].get("user") == data.messages[i].user
	ok("pl_golden_bytes_match", same, "run with POKELINK_GOLDEN_WRITE=1 and check node --test portal/pokelink.test.mjs")


# ---- Feed API v1 (docs/feed-api.md): portal/feed-api-v1.json pins every key a plugin may read, with its JSON type. A removed key or a
# changed type fails here. New keys are allowed (v1 only grows). FEED_DUMP=1 prints the paths and types of the fixture feed (to write the file).
func feed_api_v1(port: int) -> void:
	var st := sample_status()
	st.x.ob.me["lives"] = 2
	st.x.ob.me["lives_max"] = 3
	st.x["rg"] = {"g": 0, "m": 16, "sec": 16, "a": "Test Road", "sp": true, "it": [{"k": 1, "i": 13, "q": 2, "n": "Item A", "c": 1}],
		"en": [{"m": "land", "r": 20, "s": [{"s": 261, "n": "Mon A", "lo": 2, "hi": 4, "p": 55}]}],
		"sh": [[{"i": 4, "p": 200, "n": "Item S", "u": 1}]],
		"gf": [{"k": 1, "i": 13, "q": 3, "n": "Item G", "c": 1}, {"k": 2, "i": 25, "q": 5, "n": "Mon G", "m": 1}]}
	var rev := {}
	RouteGuideData.reveal(rev, "0:16", ["i0", "land-261", "s0-0", "g0", "g1"])
	var open := ObsPrefs.new()
	open.set_value("show_room", true)
	open.set_value("show_names", true)
	open.set_value("show_achievement", true)
	var aid: String = Catalog.IDS.em[0]
	var rich := ObsState.build(st, open, [12], {12: "#f8d030"}, ["logo"], rev, control.assets.info(), {"id": aid, "as": false, "t": 1700000000})
	var feed: Variant = JSON.parse_string(JSON.stringify(rich)) # what a plugin reads: JSON types (every number is a float)
	var idle: Variant = JSON.parse_string(JSON.stringify(ObsState.build({}, ObsPrefs.new())))
	if OS.get_environment("FEED_DUMP") == "1":
		var paths := {}
		feed_paths(feed, "", paths)
		for k in paths:
			print("FEEDPATH %s %s" % [k, paths[k]])
		var ip := {}
		for k in idle:
			ip[k] = feed_type(idle[k])
		print("IDLEPATH %s" % JSON.stringify(ip))
	var contract: Variant = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../feed-api-v1.json").simplify_path()))
	ok("feed_api_contract_file_loads", contract is Dictionary and contract.get("version") == 1 and contract.get("feed") is Dictionary and contract.get("idle") is Dictionary and contract.get("routes") is Array)
	if not contract is Dictionary:
		return
	var bad: Array = []
	for path in contract.feed:
		var got := feed_resolve(feed, path)
		if got != contract.feed[path]:
			bad.append("%s: pinned %s, now %s" % [path, contract.feed[path], got])
	ok("feed_api_v1_every_pinned_key_keeps_its_type", bad.is_empty() and contract.feed.size() > 100, "\n".join(bad))
	bad = []
	for k in contract.idle:
		if not (idle is Dictionary and idle.has(k) and feed_type(idle[k]) == contract.idle[k]):
			bad.append("idle %s: pinned %s" % [k, contract.idle[k]])
	ok("feed_api_v1_idle_feed_keeps_its_top_level_keys", bad.is_empty() and contract.idle.size() >= 12, "\n".join(bad))
	# the same document over HTTP, and the routes a plugin reads (those that need a game are served by the checks above and below with their own rows)
	var over: Dictionary = get_(port, "/api/state")
	var over_feed: Variant = JSON.parse_string(over.body)
	bad = []
	for k in contract.idle:
		if not (over_feed is Dictionary and over_feed.has(k) and feed_type(over_feed[k]) == contract.idle[k]):
			bad.append(k)
	ok("feed_api_v1_http_state_matches_the_contract", over.code == 200 and over.headers.get("content-type") == "application/json; charset=utf-8" and over_feed is Dictionary and bad.is_empty(), str(bad))
	feed_api_routes(port, "always")
	feed_api_routes(port, "pixel")


# The routes of the contract that are live at this point of the run (an icon, a picture and the pixel assets exist only after the game sent them)
func feed_api_routes(port: int, when: String) -> void:
	var contract: Variant = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../feed-api-v1.json").simplify_path()))
	var bad: Array = []
	var n := 0
	for r in contract.routes:
		if r.when != when:
			continue
		n += 1
		var res: Dictionary = get_(port, r.sample)
		if res.code != int(r.status) or res.headers.get("content-type") != r.content_type:
			bad.append("%s: %s %s" % [r.sample, res.code, res.headers.get("content-type")])
	ok("feed_api_v1_routes_%s_answer_as_pinned" % when, n > 0 and bad.is_empty(), "\n".join(bad))


func feed_type(v: Variant) -> String:
	if v is String:
		return "string"
	if v is float or v is int:
		return "number"
	if v is bool:
		return "boolean"
	if v is Array:
		return "array"
	if v is Dictionary:
		return "object"
	return "null"


# "me.party[].species": "[]" steps into the first element of an array. "" when the path does not exist.
func feed_resolve(feed: Variant, path: String) -> String:
	var cur: Variant = feed
	for seg in path.split("."):
		var arr: bool = seg.ends_with("[]")
		var key: String = seg.trim_suffix("[]")
		if not (cur is Dictionary and cur.has(key)):
			return ""
		cur = cur[key]
		if arr:
			if not (cur is Array and not cur.is_empty()):
				return ""
			cur = cur[0]
	return feed_type(cur)


func feed_paths(v: Variant, prefix: String, out: Dictionary) -> void:
	if v is Dictionary:
		for k in v:
			var p: String = (prefix + "." if prefix != "" else "") + str(k)
			out[p] = feed_type(v[k])
			if p in ["tints", "labels", "pixel.glyphs"]:
				continue # maps keyed by data, pinned as objects
			feed_paths(v[k], p, out)
	elif v is Array and not v.is_empty():
		out[prefix + "[]"] = feed_type(v[0])
		feed_paths(v[0], prefix + "[]", out)
