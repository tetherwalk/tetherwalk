# SPDX-License-Identifier: GPL-3.0-or-later

# Where the game dials (lobby_play.gd dial, portal.gd parse_server): a plain address takes exactly the path it always took (no
# bridge, the same calls), a tls:// one goes to this device's end of the bridge. No network: run portal/online-dial.test.mjs.
extends SceneTree

const Portal := preload("res://portal.gd")
const ReachProbe := preload("res://reach_probe.gd")
const LobbyPlay := preload("res://screens/lobby_play.gd")
const Notices := preload("res://notices.gd")
const Friends := preload("res://friends.gd")
const LinkQuality := preload("res://link_quality.gd")

var fails := 0


class Shell:
	var bridge: RefCounted = null
	var bridge_roots: X509Certificate = null


func _row(name: String, ok: bool, detail := "") -> void:
	print("OD %s=%s %s" % [name, "PASS" if ok else "FAIL", detail])
	if not ok:
		fails += 1


func _init() -> void:
	var shell := Shell.new()
	var ctl: RefCounted = LobbyPlay.new(shell)
	# the calls the game got before this feature, written out
	for c: Array in [["192.168.1.20:7777", 'coop.host("192.168.1.20", 7777)'], ["relay.example", 'coop.host("relay.example", 7777)'],
			["127.0.0.1:5000", 'coop.host("127.0.0.1", 5000)'], ["host.example:443", 'coop.host("host.example", 443)']]:
		var srv := Portal.parse_server(c[0])
		var d: Dictionary = ctl.dial(srv)
		_row("plain " + c[0], is_same(d, srv) and shell.bridge == null and srv.tls == false and Portal.connect_call(d.host, d.port, "") == c[1],
			Portal.connect_call(d.host, d.port, ""))
	_row("bad", Portal.parse_server('a"b').has("error") and Portal.parse_server("tls://a:0").has("error"))
	var t := Portal.parse_server("TLS://relay.example")
	_row("tls_parse", t.get("host") == "relay.example" and t.get("port") == 443 and t.get("tls") == true, str(t))
	var one: Dictionary = ctl.dial(t)
	var made: RefCounted = shell.bridge
	_row("tls_dial", one.host == "127.0.0.1" and one.port > 0 and made != null and made.serves("relay.example", 443), str(one))
	_row("tls_reused", ctl.dial(t).port == one.port and shell.bridge == made)
	var two: Dictionary = ctl.dial(Portal.parse_server("tls://other.example:7778"))
	_row("tls_other_server", shell.bridge != made and two.port > 0 and made.local_port() == 0, str(two))
	shell.bridge.stop()
	_sentences()
	_failures()
	_reach_why()
	_slow()
	_meet()
	quit(1 if fails > 0 else 0)


# One sentence and a next step per failure; the relay's code itself never shows
func _sentences() -> void:
	var seen := {}
	for reason: String in ["update_required", "maintenance", "too_many_attempts", "anything_else"]:
		var m := Notices.from_event({"code": "server_refused", "reason": reason})
		var text := str(m.get("note", ""))
		if m.has("id"):
			var sp := Notices.spec(str(m.id), m.p)
			text = "%s. %s" % [sp.title, sp.body]
		_row("refused " + reason, text != "" and not (reason.contains("_") and text.contains(reason)) and not seen.has(text), text)
		seen[text] = true
	for p: Array in [["D54", {"why": "tls"}], ["D13", {"online": true, "where": "a:443"}], ["D13", {"where": "1.2.3.4:7777"}]]:
		var sp := Notices.spec(p[0], p[1])
		var text := "%s. %s" % [sp.title, sp.body]
		_row("dialog %s %s" % p, sp.title != "" and not seen.has(text) and not text.contains("tls_"), text)
		seen[text] = true
	_row("plain D13 as before", Notices.spec("D13", {"where": "1.2.3.4:7777"}).title == "Could not reach the other device")


func _failures() -> void:
	var seen := {}
	for reason: String in ["dns_failed", "connect_failed", "tls_failed"]:
		var m := Notices.bridge_notice(reason)
		var sp := Notices.spec(str(m.get("id", "")), m.get("p", {}))
		var text := "%s. %s" % [sp.title, sp.body]
		_row("bridge " + reason, sp.title != "" and not seen.has(text) and not text.contains("_"), text)
		seen[text] = true
	_row("bridge timeouts are no answer", Notices.bridge_notice("connect_timeout") == Notices.bridge_notice("connect_failed")
		and Notices.bridge_notice("tls_timeout") == Notices.bridge_notice("connect_failed"))
	_row("bridge ordinary ends say nothing", Notices.bridge_notice("server_closed").is_empty() and Notices.bridge_notice("local_closed").is_empty())
	var off := Notices.spec("D13", {"online": true, "why": "offline"})
	_row("no network has its words", not seen.has("%s. %s" % [off.title, off.body]) and off.body.contains("not connected"), off.body)
	_row("offline addresses", ReachProbe.offline(PackedStringArray(["127.0.0.1", "0:0:0:0:0:0:0:1", "fe80:0:0:0:1:2:3:4", "169.254.3.4"]))
		and not ReachProbe.offline(PackedStringArray(["127.0.0.1", "192.168.1.5"])) and not ReachProbe.offline(PackedStringArray(["2001:db8:0:0:0:0:0:1"])))


# The probe says why it got no answer
func _reach_why() -> void:
	for c: Array in [["127.0.0.1", "no_answer"], ["no-such-host.invalid", "dns"]]:
		var probe := ReachProbe.new()
		probe.start(c[0], 1)
		var until := Time.get_ticks_msec() + 5000
		while probe.poll() == "" and Time.get_ticks_msec() < until:
			OS.delay_msec(10)
		_row("probe " + c[1], probe.result == "no" and probe.why == c[1], "%s %s" % [probe.result, probe.why])


# Frames of round trip: three slow answers in a row turn the notice on, three good ones off; in between nothing moves
func _slow() -> void:
	var q := LinkQuality.new()
	var seen := ""
	for f: int in [-1, 2, 40, 40, 2, 40, 40, 40, 25, 40, 10, 10, 25, 10, 10, 10]:
		q.add(f)
		seen += "1" if q.slow else "0"
	_row("slow link hysteresis", seen == "0000000111111110", seen)
	_row("slow link sampling", q.due(1000) and not q.due(5999) and q.due(6000))
	_row("slow link cleared out of a room", not q.clear() and q.add(40) == false)


# The pair's secret stays with the pair's entry, over a new play and a restart of the app; only an online entry asks to meet
func _meet() -> void:
	var f := Friends.new()
	var secret := "0123456789abcdef".repeat(4)
	f.remember("tls://a:443", "ABCD", "day 1")
	_row("meet without a secret", f.meet_request(0, 1).is_empty())
	_row("secret refused when malformed", not f.set_secret("tls://a:443", "ABCD", "1234"))
	_row("secret kept", f.set_secret("tls://a:443", "ABCD", secret))
	f.remember("tls://a:443", "ABCD", "day 2")
	var cfg := ConfigFile.new()
	f.save_to(cfg)
	var g := Friends.new()
	g.load_from(cfg)
	_row("meet request", g.meet_request(0, 7) == {"t": "meet", "k": secret, "v": 7})
	f.remember("", "", "day 3", true)
	_row("meet not for a local game", f.meet_request(0, 1).is_empty())
