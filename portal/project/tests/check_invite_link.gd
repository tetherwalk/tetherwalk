# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

# The invitation link of an online room (invite_link.gd), headless with no ROM and no scene: round trips, the default relay and one of
# one's own, hostile texts, the newer version, the missing game's words and the command line.
# Run: godot --headless --path portal/project --script res://tests/check_invite_link.gd   (node --test portal/invite-link.test.mjs does). Exit 1 on a failure.

const InviteLink := preload("res://invite_link.gd")
const JoinGame := preload("res://join_game.gd")
const RomLibrary := preload("res://rom_library.gd")
const RomHacks := preload("res://rom_hacks.gd")
const Portal := preload("res://portal.gd")
const QR := preload("res://qr.gd")

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("INV %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	var sha := str(RomLibrary.SUPPORTED[0].sha1)
	var info := {"room": "AB23CD", "relay": "", "game": sha, "players": 2, "secret": "SEKRET", "pair": "0a1b2c3d", "name": "Somebody"}
	var link := InviteLink.make(info)
	ok("default_link", link == "https://tetherwalk.com/join#v=1&r=AB23CD&g=%s&n=2" % sha, link)
	ok("no_secret_pair_or_name", not link.contains("SEKRET") and not link.contains("0a1b2c3d") and not link.contains("Somebody"))
	var got := InviteLink.parse(link)
	ok("round_trip", got == {"room": "AB23CD", "game": sha, "players": 2, "relay": ""}, str(got))
	ok("default_relay_left_out", InviteLink.make(info.merged({"relay": Portal.DEFAULT_SERVER}, true)) == link)
	ok("app_scheme_same_payload", InviteLink.parse(InviteLink.APP_PREFIX + link.get_slice("#", 1)) == got)
	ok("spaces_around_are_dropped", InviteLink.parse("  %s\n" % link) == got)
	ok("unknown_field_is_left_unread", InviteLink.parse(link + "&zz=10.0.0.2:7777") == got)

	var app := InviteLink.APP_PREFIX + link.get_slice("#", 1)
	ok("web_page_slash_form", InviteLink.parse(link.replace("/join#", "/join/#")) == got)
	ok("app_slash_form", InviteLink.parse(app.replace("join#", "join/#")) == got)
	var longest := link + "&zz=" + "a".repeat(InviteLink.MAX_LEN - link.length() - 4)
	ok("longest_link_with_the_slash", longest.length() == InviteLink.MAX_LEN and InviteLink.parse(longest.replace("/join#", "/join/#")) == got, str(longest.length()))
	for bad: String in [link.replace("/join#", "/join//#"), link.replace("/join#", "/joinx#"), app.replace("join#", "join//#"), app.replace("join#", "joinx#")]:
		ok("near_misses_refused", InviteLink.parse(bad).has("error"), bad)
	var far := InviteLink.make_far("100.64.0.9:7777", "AB23CD", sha)
	var far_got := {"addr": "100.64.0.9:7777", "room": "AB23CD"}
	ok("far_slash_forms", InviteLink.parse_far(far) == far_got and InviteLink.parse_far(far.replace("/join#", "/join/#")) == far_got
		and InviteLink.parse_far(InviteLink.APP_PREFIX.replace("join#", "join/#") + far.get_slice("#", 1)) == far_got, far)
	ok("far_near_misses_refused", InviteLink.parse_far(far.replace("/join#", "/join//#")).is_empty() and InviteLink.parse_far(far.replace("/join#", "/joinx#")).is_empty())

	# an app that passes a link on may add a query before "#" ("?fbclid=..."): the same link, and no longer for it
	var query := "?fbclid=" + "a".repeat(200)
	for form: String in [link.replace("/join#", "/join" + query + "#"), link.replace("/join#", "/join/" + query + "#"), app.replace("join#", "join" + query + "#")]:
		ok("query_before_the_fragment_is_ignored", InviteLink.parse(form) == got, form)
	ok("far_query_before_the_fragment", InviteLink.parse_far(far.replace("/join#", "/join?fbclid=abc#")) == far_got
		and InviteLink.parse_far("Join me: %s." % far.replace("/join#", "/join/?x=1&y=2#")) == far_got)
	for stranger: String in ["https://tetherwalk.com.evil.tld/join#", "https://tetherwalk.com.evil.tld/join?x=1#", "https://evil.tld/?x=tetherwalk.com/join#",
			"https://tetherwalk.com/joinx#", "https://tetherwalk.com/joinx?y=1#", "https://tetherwalk.com/join//?y=1#"]:
		ok("strangers_refused", InviteLink.parse(stranger + link.get_slice("#", 1)).has("error") and InviteLink.parse_far(stranger + far.get_slice("#", 1)).is_empty(), stranger)
	ok("broken_link_says_to_ask_again", str(InviteLink.parse("https://tetherwalk.com/join").get("error", "")).contains("send the link again"))

	for relay: String in ["tls://relay.example.org", "tls://relay.example.org:8443"]:
		var own := InviteLink.make(info.merged({"relay": relay, "players": 3}, true))
		var back := InviteLink.parse(own)
		ok("custom_relay_round_trip", back.get("relay", "") == relay and back.get("players", 0) == 3 and not own.contains("tls://"), "%s -> %s" % [own, back])
	ok("plain_relay_makes_no_link", InviteLink.make(info.merged({"relay": "192.168.1.20:7777"}, true)) == "")
	ok("bad_room_makes_no_link", InviteLink.make(info.merged({"room": "ab~KEY"}, true)) == "")
	ok("no_game_makes_no_link", InviteLink.make(info.merged({"game": ""}, true)) == "")
	ok("a_relay_too_long_for_the_qr_makes_no_link", InviteLink.make(info.merged({"relay": "tls://" + "a".repeat(200)}, true)) == "")
	for h: Dictionary in RomHacks.HACKS:
		var made := InviteLink.make(info.merged({"game": str(h.id)}, true))
		ok("every_hack_id_fits", InviteLink.parse(made).get("game", "") == str(h.id), str(h.id))
	ok("fits_the_qr", not QR.encode(InviteLink.make(info.merged({"relay": "tls://relay.example.org:8443"}, true))).is_empty())

	var head := InviteLink.WEB_PREFIX
	var good := "v=1&r=AB23CD&g=%s&n=2" % sha
	var junk := InviteLink.parse("junk").get("error", "") as String
	var hostile: Array[String] = [
		"", "junk", "https://tetherwalk.com/join", head, "http://tetherwalk.com/join#" + good, "https://tetherwalk.com.evil.org/join#" + good,
		"https://evil.org/join#" + good, "https://tetherwalk.com/join?" + good, "javascript://tetherwalk.com/join#" + good,
		head + good + "&X-y=1", head + good + "&=1", head + good + "&x", head + good + "&r=ZZ", head + good + "&", head + good + "a".repeat(400),
		head + "r=AB23CD&g=%s&n=2" % sha, head + "v=x&r=AB&g=x&n=2", head + "v=1&g=%s&n=2" % sha, head + "v=1&r=AB23CD&n=2", head + "v=1&r=AB23CD&g=%s" % sha,
		head + good.replace("AB23CD", "ab23cd"), head + good.replace("AB23CD", "ABCDEFGHJ"), head + good.replace("AB23CD", "AB~KEY"),
		head + good.replace("AB23CD", "AB%20"), head + good.replace("AB23CD", "AB\n"), head + good.replace("AB23CD", ""),
		head + good.replace("n=2", "n=4"), head + good.replace("n=2", "n=+2"), head + good.replace(sha, "../../x"), head + good.replace(sha, "A B"),
		head + good + "&s=", head + good + "&s=tls://relay.example.org", head + good + "&s=@relay.example.org", head + good + "&s=relay.example.org/path",
		head + good + "&s=relay.example.org:0", head + good + "&s=relay.example.org:70000", head + good + "&s=relay.example.org:+5",
		head + good + "&s=relay.example.org:1:2", head + good + "&s=rel\"ay", head + good + "&s=a)os.exit(",
		head + good.replace("v=1", "v=1=1"),
	]
	var through: Array[String] = []
	for text in hostile:
		if InviteLink.parse(text).get("error", "") != junk:
			through.append(text)
	ok("hostile_links_refused (%d)" % hostile.size(), hostile.size() >= 20 and junk != "" and through.is_empty(), str(through))
	var newer := str(InviteLink.parse(head + "v=2&zz=1").get("error", ""))
	ok("newer_version_says_update", newer != junk and newer.contains("Update"), newer)

	var lacks := InviteLink.parse(InviteLink.make(info.merged({"game": "0".repeat(40)}, true)))
	ok("unknown_game_has_words", lacks.has("game") and not JoinGame.missing_steps(lacks.game).is_empty())
	ok("missing_game_is_named", str(JoinGame.missing_steps(got.game)).contains(str(RomLibrary.SUPPORTED[0].name)))

	ok("command_line_link_found", InviteLink.from_args(PackedStringArray(["--x", InviteLink.APP_PREFIX + good])) == InviteLink.APP_PREFIX + good)
	ok("command_line_without_a_link", InviteLink.from_args(PackedStringArray(["--path", "portal/project"])) == "")

	ipv6_addresses()
	ipv6_link(sha)

	print("INV done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


# A virtual network that gives only IPv6 addresses (Nebula or ZeroTier set so): the address is typed, shown and carried in brackets
func ipv6_addresses() -> void:
	for c: Array in [["[fd7a:115c:a1e0::1]:7779", "fd7a:115c:a1e0::1", 7779], ["[fd00::1]", "fd00::1", 7777], ["fd00:0:0:0:0:0:0:1", "fd00:0:0:0:0:0:0:1", 7777], ["::1", "::1", 7777]]:
		var got := Portal.parse_server(c[0])
		ok("v6_address_read", got == {"host": c[1], "port": c[2], "tls": false}, "%s -> %s" % [c[0], got])
	var tls := Portal.parse_server("tls://[2001:db8::1]:8443")
	ok("v6_tls_address_read", tls == {"host": "2001:db8::1", "port": 8443, "tls": true}, str(tls))
	var through: Array[String] = []
	for text: String in ["1:2:3", "192.168.1.20:7777:1", "[192.168.1.20]:7777", "[fd00::1", "[fd00::1]x", "fd00::1::2", "[fd00::1]:0", "[fd00::1]:", "fe80::1%wlan0", ":::",
			"[]:7777", "fd00:12345::1", "1:2:3:4:5:6:7:8:9", ":1:2:3:4:5:6:7", "[host]:7777"]:
		if not Portal.parse_server(text).has("error"):
			through.append(text)
	ok("v6_junk_refused", through.is_empty(), str(through))
	var names := func(ifaces: Array) -> String: return str(Portal.lan_networks_of(ifaces))
	var home := {"name": "eth0", "addresses": ["192.168.0.2", "fd00:0:0:0:0:0:0:9", "fe80:0:0:0:0:0:0:9"]}
	var only6 := {"name": "zt0", "addresses": ["fe80:0:0:0:0:0:0:5", "fd12:0:0:0:0:0:0:5", "2001:db8:0:0:0:0:0:5"]}
	var got6 := Portal.lan_networks_of([home, only6])
	ok("v6_only_network_offered", got6.size() == 2 and got6[1].name == "ZeroTier" and got6[1].addresses == PackedStringArray(["fd12:0:0:0:0:0:0:5"]) and got6[0].addresses == PackedStringArray(["192.168.0.2"]), names.call([home, only6]))
	var both := Portal.lan_addresses_of([home, {"name": "tailscale0", "addresses": ["fd7a:115c:a1e0:0:0:0:0:1", "100.70.0.1"]}])
	ok("v4_chosen_when_both", both == PackedStringArray(["192.168.0.2", "100.70.0.1"]), str(both))
	ok("v6_far_address", Portal.far_address("fd12::5", []) and Portal.far_address("FC00::1", []) and not Portal.far_address("2001:db8::1", []) and not Portal.far_address("::1", []))
	var off := Portal.far_fail("fd12::5", "", [home])
	ok("v6_without_the_network_says_so", str(off.title).contains("not on the virtual network"), str(off))
	ok("v6_written_in_brackets", Portal.join_address("fd00::1", 7777) == "[fd00::1]:7777" and Portal.join_address("10.0.0.1", 80) == "10.0.0.1:80")


# The link carries the IPv6 address bare, with the port apart: brackets are not link characters, and a chat app may cut a link at one
func ipv6_link(sha: String) -> void:
	var addr := "[fd12:0:0:0:0:0:0:5]:7779"
	var link := InviteLink.make_far(addr, "AB23CD", sha)
	ok("v6_link_made", link != "" and not link.contains("[") and link.contains("&a=fd12:0:0:0:0:0:0:5&p=7779"), link)
	ok("v6_link_read", InviteLink.parse_far(link) == {"addr": addr, "room": "AB23CD"}, str(InviteLink.parse_far(link)))
	ok("v6_link_in_a_message", InviteLink.parse_far("Here: %s. Bye" % link) == {"addr": addr, "room": "AB23CD"})
	ok("v6_link_fits_the_qr", link != "" and link.length() <= InviteLink.MAX_LEN and not QR.encode(link).is_empty(), str(link.length()))
	var head := InviteLink.WEB_PREFIX + "v=1&r=AB23CD&a="
	var through: Array[String] = []
	for tail: String in ["fd00::1", "fd00::1&p=0", "fd00::1&p=70000", "fd00::1&p=x", "1:2:3&p=7777", "[fd00::1]:7777", "fd00::1%25eth0&p=7777"]:
		if not InviteLink.parse_far(head + tail).is_empty():
			through.append(tail)
	ok("v6_link_junk_refused", through.is_empty(), str(through))
