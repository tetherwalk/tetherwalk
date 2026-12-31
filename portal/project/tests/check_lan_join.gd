# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const UITheme := preload("res://ui_theme.gd")
const Portal := preload("res://portal.gd")
const Relay := preload("res://relay.gd")
const InviteLink := preload("res://invite_link.gd")
const LocalGame := preload("res://local_game.gd")
const LanFind := preload("res://lan_find.gd")
const LanBeacon := preload("res://lan_beacon.gd")
const Lang := preload("res://lang.gd")
const QR := preload("res://qr.gd")
const ChoiceDialog := preload("res://choice_dialog.gd")

const NEVER := "192.0.2.1" # TEST-NET-1: a gateway that is not the host and never answers

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("LANJOIN %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# Stands in for the Android plugin: the network info it reports is the simulated topology. gateway() answers what the shipped plugin's
# gateway() answers there (the IPv4 gateway of the first Wi-Fi network); wifi_links() what LocalHotspot.wifi_links() does.
class FakePlugin extends RefCounted:
	signal started(ssid: String, password: String)
	signal failed(reason: String)
	signal stopped
	signal scanned(text: String)
	signal scan_failed(reason: String)
	signal wifi_joined(gateway: String)
	signal wifi_failed(reason: String)
	var links: Array = [] # [{gateway, internet}] of each Wi-Fi network this phone is on

	func _init(wifi_links_now: Array) -> void:
		links = wifi_links_now

	func gateway() -> String:
		return str(links[0].gateway) if not links.is_empty() else ""

	func wifi_links() -> String:
		return JSON.stringify(links)

	func scan() -> void:
		pass

	func join_wifi(_ssid: String, _password: String, _security: String) -> void:
		pass

	func start() -> void:
		pass

	func release_wifi() -> void:
		pass


# The host phone's game: a client of its own relay that created the room and pings like the Lua client
class HostGame extends RefCounted:
	var peer := StreamPeerTCP.new()
	var sent := false
	var buf := ""
	var room := ""
	var _pinged := 0

	func _init(port: int, at := "127.0.0.1") -> void:
		peer.connect_to_host(at, port)

	func poll() -> void:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		if not sent:
			peer.put_data('{"t":"create"}\n'.to_utf8_buffer())
			sent = true
		if Time.get_ticks_msec() - _pinged > 200:
			_pinged = Time.get_ticks_msec()
			peer.put_data('{"t":"ping"}\n'.to_utf8_buffer())
		var n := peer.get_available_bytes()
		if n > 0:
			buf += peer.get_utf8_string(n)
		while buf.find("\n") >= 0:
			var j := JSON.new()
			if j.parse(buf.substr(0, buf.find("\n"))) == OK and j.data is Dictionary and j.data.get("t") == "joined":
				room = str(j.data.room)
			buf = buf.substr(buf.find("\n") + 1)

	func drop() -> void:
		peer.disconnect_from_host()


# One host: its relay, its game in it and its beacon, all on this machine
class Host extends RefCounted:
	var relay := Relay.new()
	var beacon := LanBeacon.new()
	var game: HostGame

	func _init(beacon_bind := "127.0.0.1", at := "127.0.0.1") -> void:
		relay.single_room_join = true
		relay.listen(0, at)
		beacon.listen(0, relay.port(), beacon_bind, false) # another device's beacon: this process is the joiner
		game = HostGame.new(relay.port(), at)

	func poll() -> void:
		relay.poll()
		beacon.poll()
		game.poll()

	func stop() -> void:
		game.drop()
		beacon.stop()
		relay.stop()


func _initialize() -> void:
	Lang.set_code("en")
	await _run()
	print("LANJOIN done failed=%d" % failed)
	quit(failed)


func pump(hosts: Array, until: Callable, ms := 6000) -> bool:
	var t_end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < t_end:
		for h in hosts:
			h.poll()
		if until.call():
			return true
		await process_frame
	return until.call()


func joiner(plugin: Object, host: Host, last_server := "") -> LocalGame:
	var s := LocalGame.new()
	s.poll_s = 0.1
	s.reach_timeout_ms = 500
	if host != null:
		s.join_port = host.relay.port()
		s.find_port = host.beacon.port()
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.setup(func(): return "", func(_i): pass, last_server, plugin)
	root.add_child(s)
	return s


func _run() -> void:
	logic()
	tunnels()
	windows_adapters()
	await router_join()
	await router_stale_server()
	await hotspot_join()
	await quick_look()
	await nobody_found()
	await gives_up_once()
	await far_join()
	await far_address_left_over()
	await far_nobody()
	await host_choice()
	await host_choice_on_a_phone()
	await host_choice_phone()
	await networks_change_while_hosting()
	await link_in_the_server_field()


# The pure parts: what the plugin's network info means, where an ask goes, what the host shows
func logic() -> void:
	var router := [{"gateway": "192.168.0.1", "internet": true}]
	var phone := [{"gateway": "192.168.49.1", "internet": false}]
	ok("router_gateway_is_not_a_host", LanFind.phone_gateway(router) == "", LanFind.phone_gateway(router))
	ok("hotspot_gateway_is_the_host", LanFind.phone_gateway(phone) == "192.168.49.1")
	ok("hotspot_found_among_two_wifis", LanFind.phone_gateway(router + phone) == "192.168.49.1")
	ok("prefill_router_empty", LocalGame.prefill(router, "192.168.0.1", "") == "", LocalGame.prefill(router, "192.168.0.1", ""))
	ok("prefill_router_keeps_a_lan_server", LocalGame.prefill(router, "192.168.0.1", "192.168.0.42:7777") == "192.168.0.42:7777")
	ok("prefill_router_drops_an_online_server", LocalGame.prefill(router, "192.168.0.1", "relay.example.org:7777") == "")
	ok("prefill_hotspot_is_the_gateway", LocalGame.prefill(phone, "192.168.49.1", "192.168.0.42:7777") == "192.168.49.1:%d" % Portal.LOCAL_PORT)
	ok("prefill_older_plugin_uses_gateway", LocalGame.prefill(null, "192.168.49.1", "") == "192.168.49.1:%d" % Portal.LOCAL_PORT)
	ok("prefill_no_wifi", LocalGame.prefill([], "", "") == "")
	var t := LanFind.targets(PackedStringArray(["192.168.0.23", "10.4.5.6", "192.168.0.99"]))
	ok("find_targets", t == PackedStringArray(["255.255.255.255", "192.168.0.255", "10.4.5.255"]), str(t))
	var vpn_up := [{"name": "tun0", "friendly": "tun0", "addresses": ["100.90.1.2"]}, {"name": "wlan0", "addresses": ["192.168.0.23"]}]
	ok("android_hotspot_is_never_a_virtual_network", (LocalGame as GDScript).call("is_far", "192.168.49.1", vpn_up) == false)
	ok("virtual_address_is_still_far", (LocalGame as GDScript).call("is_far", "100.90.1.2", vpn_up) == true)
	ok("a_full_game_is_named_so", LocalGame.give_up("full", false).title == "That game is full" and LocalGame.give_up("full", false).steps.size() == 2, str(LocalGame.give_up("full", false)))
	ok("private_ipv4", Portal.is_private_ipv4("192.168.0.1") and Portal.is_private_ipv4("172.20.1.1") and not Portal.is_private_ipv4("172.32.0.1")
		and not Portal.is_private_ipv4("8.8.8.8") and not Portal.is_private_ipv4("relay.example.org"))
	# the host phone kept its home Wi-Fi while its hotspot is open: both addresses, the hotspot's first, mobile data left out
	var addrs := Portal.lan_addresses_of([{"name": "wlan0", "addresses": ["192.168.0.42", "fe80::1"]}, {"name": "rmnet_data0", "addresses": ["10.99.0.7"]},
		{"name": "ap0", "addresses": ["192.168.49.1"]}])
	ok("host_addresses_hotspot_then_home", addrs == PackedStringArray(["192.168.49.1", "192.168.0.42"]), str(addrs))
	# a PC with containers and virtual machines: their networks go nowhere from another device, and the QR code carries the first address
	var pc := [{"name": "docker0", "addresses": ["172.17.0.1"]}, {"name": "br-0a1b2c", "addresses": ["172.18.0.1"]},
		{"name": "tun0", "addresses": ["10.8.0.2"]}, {"name": "enp8s0", "addresses": ["192.168.0.27"]}]
	ok("pc_real_network_first", Portal.lan_addresses_of(pc) == PackedStringArray(["192.168.0.27", "10.8.0.2"]), str(Portal.lan_addresses_of(pc)))
	var win := [{"name": "{A1}", "friendly": "vEthernet (WSL (Hyper-V firewall))", "addresses": ["172.28.0.1"]}, {"name": "{B2}", "friendly": "VirtualBox Host-Only Network", "addresses": ["192.168.56.1"]},
		{"name": "{C3}", "friendly": "vEthernet (External)", "addresses": ["192.168.0.30"]}]
	ok("windows_real_network_only", Portal.lan_addresses_of(win) == PackedStringArray(["192.168.0.30"]), str(Portal.lan_addresses_of(win)))
	ok("only_inner_networks_still_listed", Portal.lan_addresses_of(pc.slice(0, 2)) == PackedStringArray(["172.17.0.1", "172.18.0.1"]))
	var lines := LocalGame.hotspot_lines("AndroidShare_1", "pw", addrs)
	ok("host_shows_its_home_address", lines.size() == 2 and str(lines[1]).contains("192.168.49.1:") and str(lines[1]).contains("192.168.0.42:%d" % Portal.LOCAL_PORT), str(lines))
	ok("host_steps_are_one_numbered_list", lines.size() == 2 and str(lines[0]).begins_with("1. ") and str(lines[1]).begins_with("2. ") and not str(lines).contains("  "), str(lines))
	ok("host_steps_name_the_partners_buttons", str(lines[1]).contains("Join with a code > Scan the QR") and not str(lines).contains("Local game"), str(lines))
	var alone := LocalGame.hotspot_lines("AndroidShare_1", "pw", PackedStringArray(["192.168.49.1"]))
	ok("host_hotspot_only_shows_no_home_line", alone.size() == 2 and not str(alone).contains("192.168.0."), str(alone))
	ok("beacon_parse_rejects_junk", LanBeacon.parse("x".to_utf8_buffer()).is_empty() and LanBeacon.parse(("{\"t\":\"find\"}" + " ".repeat(600)).to_utf8_buffer()).is_empty()
		and LanBeacon.parse('{"t":"find"}'.to_utf8_buffer()) == {"t": "find"})
	var asked := LanBeacon.new()
	asked.pair_lookup = func(_pair: String) -> Dictionary: return {"room": "ABCD"}
	for odd in ["[1]", "{}", "null"]:
		var got: Variant = asked.answer(LanBeacon.parse(('{"t":"find","pair":"p1","alone":%s}' % odd).to_utf8_buffer()), "10.0.0.2")
		ok("beacon_answers_an_odd_alone_%s" % odd, got is Dictionary and got.get("room") == "ABCD", str(got))


# Windows: Godot's `name` is the adapter's GUID and `friendly` comes empty; the names are the registry's (win_adapters.gd)
func windows_adapters() -> void:
	const W := preload("res://win_adapters.gd")
	var cards := [["192.168.0.27", "Ethernet", "Realtek PCIe GbE Family Controller"], ["10.147.17.5", "Ethernet 2", "ZeroTier Virtual Port"],
		["10.0.0.2", "casa", "WireGuard Tunnel"], ["100.92.0.1", "wt0", "WireGuard Tunnel"], ["25.1.2.3", "Ethernet 3", "LogMeIn Hamachi Virtual Ethernet Adapter"],
		["172.30.0.1", "Conexión de área local", "VirtualBox Host-Only Ethernet Adapter"]]
	var ifaces: Array = []
	var network := "" # what `reg query /s` prints for each of the two keys, CRLF
	var devices := "ERROR: Access is denied.\r\n"
	for i in cards.size():
		var guid := "{AAAAAAAA-0000-0000-0000-00000000000%d}" % i
		ifaces.append({"name": guid, "friendly": "", "addresses": [cards[i][0]]})
		network += "\r\nHKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Network\\%s\\%s\\Connection\r\n    Name    REG_SZ    %s\r\n" % [W.NET, guid, cards[i][1]]
		var key := "HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Class\\%s\\%04d" % [W.NET.to_lower(), i]
		devices += "\r\n%s\r\n    DriverDesc    REG_SZ    %s\r\n    NetCfgInstanceId    REG_SZ    %s\r\n\r\n%s\\Ndi\r\n    DriverDesc    REG_SZ    not this one\r\n" % [key, cards[i][2], guid.to_lower(), key]
	var parsed: Dictionary = W.parse(network + devices)
	ok("registry_parsed", parsed.size() == cards.size() and parsed["{aaaaaaaa-0000-0000-0000-000000000005}"] == {"friendly": "Conexión de área local", "description": "VirtualBox Host-Only Ethernet Adapter"}
		and parsed["{aaaaaaaa-0000-0000-0000-000000000001}"].description == "ZeroTier Virtual Port", str(parsed))
	ok("registry_junk", W.parse("").is_empty() and W.parse("ERROR: Access is denied.\r\n").is_empty() and W.parse("\u0001 garbage REG_SZ\n    Name    REG_SZ    x\nHKEY_").is_empty())
	var was := W.os_name
	W.os_name = "Windows"
	W.reader = func() -> String: return ""
	# the registry could not be read: private addresses stay listed, virtual ranges count, so there is still a way in
	var bare := Portal.lan_networks_of(ifaces.slice(0, 5))
	ok("windows_no_names", bare.map(func(n: Dictionary) -> String: return n.name) == ["", "VPN", "Hamachi"] # 25/8 names itself
		and bare[0].addresses == PackedStringArray(["192.168.0.27", "10.147.17.5", "10.0.0.2"]) and bare[1].addresses == PackedStringArray(["100.92.0.1"]), str(bare))
	W.reader = func() -> String: return network + devices
	var got := Portal.lan_networks_of(ifaces)
	ok("windows_guid_names", got.map(func(n: Dictionary) -> String: return n.name) == ["", "ZeroTier", "WireGuard", "NetBird", "Hamachi"]
		and got[0].addresses == PackedStringArray(["192.168.0.27"]), str(got))
	W.reader = func() -> String: return "" # every GUID is known now: not read again
	ok("windows_names_cached", Portal.lan_networks_of(ifaces) == got)
	ifaces.append({"name": "{BBBBBBBB-0000-0000-0000-000000000000}", "friendly": "Radmin VPN", "addresses": ["26.1.2.3"]}) # a system that does give the name
	ok("windows_given_name_kept", Portal.lan_networks_of(ifaces)[-1].name == "Radmin VPN")
	W.os_name = was
	W.reader = Callable()


# A virtual network (Tailscale, ZeroTier, Radmin VPN, Hamachi, WireGuard): made-up interfaces as each system names them
func tunnels() -> void:
	var home := {"name": "enp8s0", "addresses": ["192.168.0.27"]}
	var cases := {
		"linux_tailscale": [{"name": "tailscale0", "addresses": ["100.101.102.103"]}, "100.101.102.103"],
		"linux_zerotier": [{"name": "ztabcdefgh", "addresses": ["10.147.17.5"]}, "10.147.17.5"],
		"linux_wireguard": [{"name": "wg0", "addresses": ["10.0.0.2"]}, "10.0.0.2"],
		"linux_hamachi": [{"name": "ham0", "addresses": ["25.33.44.55"]}, "25.33.44.55"],
		"windows_tailscale": [{"name": "{T1}", "friendly": "Tailscale", "addresses": ["100.90.1.2"]}, "100.90.1.2"],
		"windows_zerotier": [{"name": "{Z1}", "friendly": "ZeroTier One [8056c2e21c]", "addresses": ["172.23.1.2"]}, "172.23.1.2"],
		"windows_radmin": [{"name": "{R1}", "friendly": "Radmin VPN", "addresses": ["26.10.20.30"]}, "26.10.20.30"],
		"windows_hamachi": [{"name": "{H1}", "friendly": "Hamachi", "addresses": ["25.1.2.3"]}, "25.1.2.3"],
		"android_tun": [{"name": "tun0", "addresses": ["100.77.1.9"]}, "100.77.1.9"],
		"macos_tailscale": [{"name": "utun4", "addresses": ["100.90.1.3"]}, "100.90.1.3"],
		"macos_zerotier": [{"name": "feth2345", "addresses": ["10.147.17.6"]}, "10.147.17.6"],
		"windows_wireguard_named": [{"name": "{W1}", "friendly": "wg-home", "addresses": ["100.66.0.2"]}, "100.66.0.2"],
		"linux_openvpn_tap": [{"name": "tap0", "addresses": ["100.66.0.3"]}, "100.66.0.3"],
		"windows_openvpn_tap": [{"name": "{O1}", "friendly": "OpenVPN TAP-Windows6", "addresses": ["100.66.0.4"]}, "100.66.0.4"],
		"windows_openvpn_dco": [{"name": "{O2}", "friendly": "OpenVPN Data Channel Offload", "addresses": ["100.66.0.5"]}, "100.66.0.5"],
		"linux_netbird": [{"name": "wt0", "addresses": ["100.92.0.1"]}, "100.92.0.1"],
		"windows_netbird": [{"name": "{N1}", "friendly": "wt0", "addresses": ["100.92.0.2"]}, "100.92.0.2"],
		"macos_netbird": [{"name": "utun100", "addresses": ["100.92.0.3"]}, "100.92.0.3"],
		"windows_netmaker": [{"name": "{M1}", "friendly": "netmaker", "addresses": ["100.66.0.6"]}, "100.66.0.6"],
		"windows_nebula": [{"name": "{B1}", "friendly": "nebula1", "addresses": ["100.66.0.7"]}, "100.66.0.7"],
		"linux_nebula": [{"name": "nebula1", "addresses": ["192.168.100.2"]}, "192.168.100.2"],
		"windows_easytier": [{"name": "{E1}", "friendly": "et_1", "addresses": ["100.66.0.8"]}, "100.66.0.8"],
		"linux_softether": [{"name": "vpn_vpn", "addresses": ["100.66.0.9"]}, "100.66.0.9"],
		"windows_softether": [{"name": "{S1}", "friendly": "VPN - VPN Client", "addresses": ["100.66.0.10"]}, "100.66.0.10"],
		"linux_nord_meshnet": [{"name": "nordlynx", "addresses": ["100.100.0.1"]}, "100.100.0.1"],
		"windows_nord_meshnet": [{"name": "{D1}", "friendly": "NordLynx", "addresses": ["100.100.0.2"]}, "100.100.0.2"],
		"windows_warp": [{"name": "{C1}", "friendly": "CloudflareWARP", "addresses": ["100.96.0.9"]}, "100.96.0.9"],
		"linux_n2n": [{"name": "edge0", "addresses": ["100.66.0.11"]}, "100.66.0.11"],
		"windows_unknown_vpn": [{"name": "{U1}", "friendly": "Acme VPN Adapter", "addresses": ["100.66.0.12"]}, "100.66.0.12"],
	}
	for k in cases:
		var got := Portal.lan_addresses_of([home, cases[k][0]])
		ok("tunnel_%s" % k, got == PackedStringArray(["192.168.0.27", cases[k][1]]), str(got))
	# the same ranges on a plain network card are public or carrier addresses: not a host's address
	var bare := Portal.lan_addresses_of([home, {"name": "eth1", "addresses": ["25.1.2.3", "26.1.2.3", "100.70.0.1", "8.8.8.8"]}, {"name": "tun0", "addresses": ["8.8.4.4", "100.128.0.1"]}])
	ok("virtual_ranges_need_a_tunnel", bare == PackedStringArray(["192.168.0.27"]), str(bare))
	# a plain card stays a plain card whatever its name: cable, Wi-Fi, mobile data, a Hyper-V switch or a bridge that carries the network
	for card in ["eth0", "enp3s0", "eno1", "en0", "wlan0", "wlp2s0", "wwan0", "usb0", "pdp_ip0", "nm-bridge", "bond0",
			"Ethernet", "Ethernet 2", "Wi-Fi", "Cellular", "Local Area Connection", "vEthernet (External)", "vEthernet (VPN)"]:
		var plain := Portal.lan_addresses_of([home, {"name": "{P}" if card.contains(" ") else card, "friendly": card, "addresses": ["100.70.0.1", "25.1.2.3", "26.1.2.3", "8.8.8.8"]}])
		ok("plain_card_%s" % card.validate_node_name().replace(" ", "_"), plain == PackedStringArray(["192.168.0.27"]), str(plain))
	var named := {"{N}|wt0|100.92.0.2": "NetBird", "utun100|utun100|100.92.0.3": "NetBird", "feth12|feth12|10.147.17.6": "ZeroTier",
		"{M}|netmaker|10.101.0.2": "Netmaker", "nebula1|nebula1|192.168.100.2": "Nebula", "{E}|et_1|10.144.144.2": "EasyTier",
		"{S}|VPN - VPN Client|192.168.30.10": "SoftEther", "vpn_se|vpn_se|192.168.30.11": "SoftEther", "{O}|OpenVPN Wintun|10.8.0.6": "OpenVPN",
		"nordlynx|nordlynx|100.100.0.1": "NordVPN Meshnet", "{C}|CloudflareWARP|100.96.0.9": "Cloudflare WARP", "edge0|edge0|10.0.0.9": "n2n",
		"{U}|Acme VPN Adapter|100.66.0.12": "VPN", "wg-acme|wg-acme|100.66.0.13": "WireGuard", "{U}|Acme VPN|10.5.0.2": "VPN"}
	for k: String in named:
		var p := k.split("|")
		var label := Portal.network_name({"name": p[0], "friendly": p[1]}, p[2])
		ok("label_%s" % p[1].replace(" ", "_"), label == named[k], label)
	# Linux: a tunnel the user named is told by the kernel's own files
	var sys := OS.get_cache_dir().path_join("lanjoin-sys-%d" % OS.get_process_id())
	for f: Array in [["casa", "tun_flags", "0x1001"], ["oficina", "uevent", "DEVTYPE=wireguard\nINTERFACE=oficina"], ["lan7", "uevent", "DEVTYPE=wlan"]]:
		DirAccess.make_dir_recursive_absolute(sys.path_join(f[0]))
		FileAccess.open(sys.path_join(f[0]).path_join(f[1]), FileAccess.WRITE).store_string(f[2])
	var was := Portal.sys_net
	Portal.sys_net = sys
	for k: Array in [["casa", true], ["oficina", true], ["lan7", false]]:
		var got := Portal.lan_networks_of([home, {"name": k[0], "addresses": ["100.66.1.1"]}])
		ok("sysfs_%s" % k[0], got.size() == (2 if k[1] else 1) and (not k[1] or got[1].name == "VPN"), str(got))
		for leaf in ["tun_flags", "uevent"]:
			DirAccess.remove_absolute(sys.path_join(k[0]).path_join(leaf))
		DirAccess.remove_absolute(sys.path_join(k[0]))
	DirAccess.remove_absolute(sys)
	Portal.sys_net = was
	if FileAccess.file_exists("/sys/class/net/lo/uevent"): # a real one says it is a page long: only its lines are read, not the filler behind them
		var lo := Portal._system_text("/sys/class/net/lo/uevent")
		ok("sysfs_real_file_is_only_its_text", lo.contains("INTERFACE=lo") and lo.length() < 200, "%d characters" % lo.length())
	var two := Portal.lan_networks_of([home, {"name": "{R1}", "friendly": "Radmin VPN", "addresses": ["26.10.20.30"]}, {"name": "tun0", "addresses": ["10.8.0.2"]}])
	ok("networks_named", two.map(func(n: Dictionary) -> String: return n.name) == ["", "Radmin VPN", "VPN"], str(two))
	ok("network_guess_by_range", Portal.network_name({"name": "tun0"}, "100.77.1.9") == "Tailscale" and Portal.network_name({"name": "tun0"}, "25.1.1.1") == "Hamachi")
	ok("one_network_one_group", Portal.lan_networks_of([home, {"name": "ap0", "addresses": ["192.168.49.1"]}]).size() == 1)
	ok("targets_virtual_broadcast", LanFind.targets(PackedStringArray(["26.1.2.3", "100.77.1.9"])) == PackedStringArray(["255.255.255.255", "26.255.255.255"]),
		str(LanFind.targets(PackedStringArray(["26.1.2.3", "100.77.1.9"]))))
	ok("prefill_keeps_a_virtual_server", LocalGame.prefill([], "", "100.77.1.9:7777") == "100.77.1.9:7777" and LocalGame.prefill([], "", "26.1.2.3:7777") == "26.1.2.3:7777"
		and LocalGame.prefill([], "", "8.8.8.8:7777") == "")
	var me := [{"name": "wlan0", "addresses": ["192.168.0.5"]}, {"name": "zt1", "addresses": ["10.147.17.9"]}]
	ok("far_address", Portal.far_address("100.77.1.9", []) and Portal.far_address("10.147.17.5", me) and not Portal.far_address("192.168.0.9", me)
		and not Portal.far_address("192.168.0.9", [me[0]]) and not Portal.far_address("8.8.8.8", me) and not Portal.far_address("relay.example.org", me))


func router_join() -> void:
	var host := Host.new()
	ok("router_host_ready", await pump([host], func(): return host.game.room != ""), "no room")
	var s := joiner(FakePlugin.new([{"gateway": "192.168.0.1", "internet": true}]), host)
	await process_frame
	ok("router_prefill_is_not_the_router", not s.server_edit.text.begins_with("192.168.0.1:"), s.server_edit.text)
	s.room_edit.text = host.game.room
	s._join_typed()
	ok("router_join_waits", s.waiting and s.wait_host.text == "Looking for the host on this Wi-Fi...", s.wait_host.text)
	s._on_look({"state": "waiting", "why": ""})
	ok("guest_told_who_starts_the_game", s.wait_note.text == "Your partner has to choose Start the game on their device.", s.wait_note.text)
	ok("router_join_looks_away_from_the_router", str(s._look_host.get("host", "")) != "192.168.0.1", str(s._look_host))
	ok("router_join_finds_the_host", await pump([host], func(): return s.host_ready), "%s | %s" % [s._look_host, s.wait_note.text])
	ok("router_join_at_the_host", s._pair.get("server") == "127.0.0.1:%d" % host.relay.port() and s.wait_host.text.contains("127.0.0.1"), str(s._pair))
	s.queue_free()
	host.stop()
	await process_frame


# A server field that holds the router or an old game's address (the last server, typed by hand): the look there fails, discovery
# moves the waiting screen to the host
func router_stale_server() -> void:
	var host := Host.new()
	await pump([host], func(): return host.game.room != "")
	var s := joiner(FakePlugin.new([{"gateway": "192.168.0.1", "internet": true}]), host)
	await process_frame
	s.server_edit.text = "%s:%d" % [NEVER, host.relay.port()]
	s._join_typed()
	ok("stale_server_moves_to_the_host", await pump([host], func(): return s.host_ready, 8000), "%s | %s" % [s._look_host, s.wait_note.text])
	ok("stale_server_pairing_is_the_host", s.pairing.get("server") == "127.0.0.1:%d" % host.relay.port(), str(s.pairing))
	s.queue_free()
	host.stop()
	await process_frame


# The joiner on the host phone's own Wi-Fi: the gateway is the host (prefill), the scanned-QR join goes there, and a second beacon
# on the network never pulls a join away from a server that answers.
func hotspot_join() -> void:
	var host := Host.new()
	await pump([host], func(): return host.game.room != "")
	var other := LanBeacon.new() # another host on the network, same port: a reachable server is never second-guessed
	other.listen(0, host.relay.port(), "127.0.0.2", false)
	var fake := FakePlugin.new([{"gateway": "192.168.49.1", "internet": false}])
	var s := joiner(fake, host)
	s.find_port = other.port()
	s.find_to = PackedStringArray(["127.0.0.2"])
	await process_frame
	ok("hotspot_prefill_is_the_gateway", s.server_edit.text == "192.168.49.1:%d" % Portal.LOCAL_PORT, s.server_edit.text)
	fake.wifi_joined.emit("127.0.0.1") # Android joined the scanned Wi-Fi: its gateway is the host
	var both := [host, other]
	ok("hotspot_join_reaches_the_host", await pump(both, func(): return s.host_ready), "%s | %s" % [s._look_host, s.wait_note.text])
	await pump(both, func(): return false, 600) # the other beacon has answered by now
	ok("hotspot_join_stays_at_the_gateway", str(s._look_host.host) == "127.0.0.1" and s._pair.server == "127.0.0.1:%d" % host.relay.port(), str(s._pair))
	s.queue_free()
	other.stop()
	host.stop()
	await process_frame


# The host presses Start while the joiner waits. With the game's secret the joiner sees it at the next quick look, also after more looks
# than the relay takes as wrong codes; without it, a look keeps its slow pace.
func quick_look() -> void:
	var host := Host.new()
	host.relay.loopback_is_local = false # this joiner is another device
	await pump([host], func(): return host.game.room != "")
	var room := host.game.room
	var s := joiner(null, host)
	s.poll_s = 1.0
	s._look_host = {"key": ""}
	ok("look_without_the_secret_is_slow", s.look_pause({"state": "waiting"}) == 1.0)
	s._look_host = {"key": "x"}
	ok("look_at_nobody_is_slow", s.look_pause({"state": "unreachable"}) == 1.0)
	var kept: Dictionary = host.relay.rooms[room]
	host.relay.rooms.erase(room) # the host has not started
	s._join("127.0.0.1:%d" % host.relay.port(), Portal.with_key(room, str(kept.key)))
	await pump([host], func(): return false, 6500)
	ok("waited_past_the_wrong_code_limit", not s.host_ready and host.relay._misses.size() == 1 and host.relay._misses.values()[0].n >= Relay.MAX_MISSES, str(host.relay._misses))
	host.relay.rooms[room] = kept
	var began := Time.get_ticks_msec()
	await pump([host], func(): return s.host_ready, 3000)
	var took := Time.get_ticks_msec() - began
	ok("start_is_seen_at_once", s.host_ready and took < 700, "%d ms" % took)
	s.queue_free()
	host.stop()
	await process_frame


# Nobody answers (the host is on its own hotspot and the joiner on the router, or the router keeps devices apart): the waiting screen
# gives up and says so, and this device's own beacon (it hosted earlier in this run) is never taken for the host.
func nobody_found() -> void:
	var mine := Host.new()
	mine.beacon.stop()
	mine.beacon = LanBeacon.new()
	mine.beacon.listen(0, mine.relay.port(), "127.0.0.1") # this device's own beacon
	await pump([mine], func(): return mine.game.room != "")
	var s := joiner(FakePlugin.new([{"gateway": "192.168.0.1", "internet": true}]), mine)
	s.wait_limit_s = 1.5
	await process_frame
	s._join_typed()
	ok("own_beacon_is_not_the_host", not await pump([mine], func(): return s.host_ready or str(s._look_host.host) != "", 1200), str(s._look_host))
	ok("nobody_found_gives_up", await pump([mine], func(): return s.fail.visible and s.look_again.visible, 3000), s.wait_title.text)
	ok("nobody_found_stops_asking", s._find == null and not s.is_processing())
	s.queue_free()
	mine.stop()
	await process_frame


# The same on Join with a code, whose page keeps running after it has given up: one notice, which closes, and the focus stays where it is put
func gives_up_once() -> void:
	var host := Host.new()
	await pump([host], func(): return host.game.room != "")
	var s := _far_joiner(host)
	s.wait_limit_s = 0.5
	var at := "127.0.0.1:%d" % host.relay.port()
	host.stop()
	await process_frame
	ChoiceDialog.reset()
	s._join(at, host.game.room)
	ok("by_code_gives_up", await pump([], func(): return s.look_again.visible, 4000), s.wait_title.text)
	await pump([], func(): return false, 400)
	var said := ChoiceDialog.current()
	ok("by_code_one_notice", said != null and said.name == "D29" and ChoiceDialog.pending().size() <= 1, str(ChoiceDialog.pending().size()))
	if said != null:
		(said.find_child("cancel", true, false) as Button).pressed.emit()
	await pump([], func(): return false, 200)
	ok("by_code_notice_closes", ChoiceDialog.current() == null)
	var cancel: Button = s.wait_box.find_child("wait_cancel", true, false)
	cancel.grab_focus()
	await pump([], func(): return false, 200)
	ok("by_code_focus_stays", root.gui_get_focus_owner() == cancel, str(root.gui_get_focus_owner()))
	s._look_again()
	ok("by_code_looks_again", s.waiting and not s.look_again.visible and s.is_processing())
	ChoiceDialog.reset()
	s.queue_free()
	await process_frame


# The host in another home: 127.0.0.2 stands for its address on the virtual network. No broadcast reaches it (the joiner's own
# network is 127.0.0.1, where nobody is); typed in Join with a code, the code finds it and the join goes through.
func _far_joiner(host: Host) -> LocalGame:
	var s := LocalGame.new()
	s.poll_s = 0.1
	s.reach_timeout_ms = 500
	s.find_limit_s = 1.0
	s.far_limit_s = 3.0
	s.join_only = true
	s.join_port = host.relay.port()
	s.find_port = host.beacon.port()
	s.find_to = PackedStringArray(["127.0.0.1"])
	s.setup(func(): return "", func(_i): pass, "", null)
	root.add_child(s)
	return s


func far_join() -> void:
	var host := Host.new("127.0.0.2", "127.0.0.2")
	ok("far_host_ready", await pump([host], func(): return host.game.room != ""), "no room")
	host.beacon.lookup = func(code: String) -> Dictionary:
		return {"key": host.relay.room_key(code), "name": "Ana", "game": ""} if code == host.game.room else {}
	var s := _far_joiner(host)
	await process_frame
	var box: Control = s.find_child("far_box", true, false)
	ok("far_field_folded", box != null and not box.visible)
	(s.find_child("far_fold", true, false) as Button).pressed.emit()
	ok("far_field_unfolds", box.visible)
	s.room_edit.text = host.game.room
	s._join_typed() # without the address nothing is found
	ok("far_code_alone_finds_nothing", await pump([host], func(): return s.wait_title.text.begins_with("No game with the code"), 4000), s.wait_title.text)
	s._cancel_wait()
	s.far_edit.text = "127.0.0.2:%d" % host.relay.port()
	s._join_typed()
	ok("far_join_reaches_the_host", await pump([host], func(): return s.host_ready, 6000), "%s | %s | %s" % [s.wait_title.text, s.wait_note.text, s._look_host])
	ok("far_join_at_the_typed_address", str(s._pair.get("server", "")) == "127.0.0.2:%d" % host.relay.port(), str(s._pair))
	s.queue_free()
	await process_frame
	s = _far_joiner(host) # the same host from a scanned QR: no Wi-Fi in it, the virtual address
	await process_frame
	s._on_scanned(QR.join_text({"ssid": "", "server": "127.0.0.2:%d" % host.relay.port(), "room": host.game.room, "key": host.relay.room_key(host.game.room)}))
	ok("far_qr_join_reaches_the_host", await pump([host], func(): return s.host_ready, 6000), "%s | %s" % [s.wait_note.text, s._look_host])
	s.queue_free()
	host.stop()
	await process_frame


# The address of the last game over a virtual network stays in its field; a partner who is on this Wi-Fi today is found all the same
func far_address_left_over() -> void:
	for folded: bool in [false, true]:
		var host := Host.new("127.0.0.2", "127.0.0.2")
		await pump([host], func(): return host.game.room != "")
		host.beacon.lookup = func(code: String) -> Dictionary:
			return {"key": host.relay.room_key(code), "name": "Ana", "game": ""} if code == host.game.room else {}
		var s := _far_joiner(host)
		s.find_to = PackedStringArray(["127.0.0.2"])
		await process_frame
		(s.find_child("far_box", true, false) as Control).visible = not folded
		s.far_edit.text = "127.0.0.3:%d" % host.relay.port()
		s.room_edit.text = host.game.room
		s._join_typed()
		ok("wifi_is_asked_too_with_an_old_address_%s" % ("folded" if folded else "shown"), await pump([host], func(): return s.host_ready, 5000), "%s | %s" % [s.wait_title.text, s.wait_note.text])
		s.queue_free()
		host.stop()
		await process_frame


func far_nobody() -> void:
	var host := Host.new()
	var s := _far_joiner(host)
	s.far_limit_s = 1.0
	await process_frame
	(s.find_child("far_fold", true, false) as Button).pressed.emit()
	s.far_edit.text = "127.0.0.3"
	s.room_edit.text = "ABCD"
	s._join_typed()
	ok("far_nobody_says_what_to_check", await pump([host], func(): return s.wait_title.text.begins_with("No answer from 127.0.0.3"), 4000), s.fail.text())
	ok("far_nobody_offers_again", s.look_again.visible and not s.searching)
	s._cancel_wait() # the quiet look that goes on behind the card (_search_failed) ends with it
	ok("far_nobody_cancel_stops_looking", s._find == null)
	s.far_edit.text = "not an address!"
	s._join_typed()
	ok("far_bad_address", not s.searching and s.join_status.text != "")
	s.queue_free()
	host.stop()
	await process_frame


const HOME := {"name": "wlan0", "addresses": ["192.168.0.27"]}
const VPN := {"name": "tailscale0", "addresses": ["100.90.1.2"]}


func _hoster(plugin: Object, nets: Array, said: Array, host_only: bool) -> LocalGame:
	var s := LocalGame.new()
	s.net_file = "user://check_local_net.cfg"
	s.host_only = host_only
	if host_only:
		var made := [0]
		s.reserve_room = func() -> String:
			made[0] += 1
			return "ROOM%d" % made[0]
	s.setup(func(): return "", func(i): said.append(i), "", plugin)
	s._host.ifaces = func() -> Array: return nets
	root.add_child(s)
	return s


func _buttons(s: LocalGame) -> Array:
	var row: Node = s.find_child("host_networks", true, false)
	return [] if row == null else row.get_children()


# The words of the network buttons wider than the room their text has (the box and the tick taken off): the wrap splits them. Measured on
# the least width the row may give the button, so it holds in every card, not only in this one
func _broken_words(s: LocalGame) -> String:
	var broken := ""
	for b: Button in _buttons(s):
		var room: float = b.get_combined_minimum_size().x - b.get_theme_stylebox("normal").get_minimum_size().x - b.icon.get_width() - b.get_theme_constant("h_separation")
		for word in b.text.split(" "):
			var w: float = b.get_theme_font("font").get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x
			if w > room:
				broken += "%s %.1f in %.1f; " % [word, w, room]
	return broken


# The two networks on an upright phone: in no language may a caption push the page past the screen's edge
func host_choice_on_a_phone() -> void:
	var look := UITheme.build()
	for code in ["en", "es", "pt", "de", "fr", "it", "ru", "pl", "id", "tr", "ko"]:
		DirAccess.remove_absolute("user://check_local_net.cfg")
		Lang.set_code(code)
		var vp := SubViewport.new()
		vp.size = Vector2i(360, 800)
		root.add_child(vp)
		var back := Control.new()
		back.theme = look
		back.set_anchors_preset(Control.PRESET_FULL_RECT)
		vp.add_child(back)
		var s := _hoster(null, [HOME, VPN], [], true)
		s.reparent(back, false)
		s.set_anchors_preset(Control.PRESET_FULL_RECT)
		for i in 6:
			await process_frame
		var cut := ""
		for b: Button in _buttons(s):
			var r := b.get_global_rect()
			if r.position.x < 0.0 or r.end.x > 360.5:
				cut += "%s %s " % [b.text, r]
		var title: Label = s._title # a size asked for before the theme existed was left out of it: another font, and measured at every turn anew it never settled
		ok("title_keeps_its_font_%s" % code, title.get_theme_font("font") == look.get_font("font", "HeadingLabel"), title.theme_type_variation)
		var page: Control = s.host_box
		ok("networks_fit_a_phone_%s" % code, _buttons(s).size() == 2 and cut == "" and page.get_global_rect().end.x <= 360.5, "%s page %s" % [cut, page.get_global_rect()])
		ok("network_words_stay_whole_%s" % code, _broken_words(s) == "", _broken_words(s))
		back.theme = null # the choice drawn before the app's look reaches it, as on a real phone: Godot's own font and box are narrower
		s._host._present()
		for i in 3:
			await process_frame
		back.theme = look
		for i in 3:
			await process_frame
		ok("network_words_whole_when_the_look_comes_later_%s" % code, _buttons(s).size() == 2 and _broken_words(s) == "", _broken_words(s))
		vp.queue_free() # and the page in it
		for i in 3:
			await process_frame
	Lang.set_code("en")


# The host on a PC: one network changes nothing on screen; two give the choice, which changes the address and is remembered
func host_choice() -> void:
	DirAccess.remove_absolute("user://check_local_net.cfg")
	var said: Array = []
	var s := _hoster(null, [HOME], said, false)
	s._host_here()
	ok("single_network_no_choice", _buttons(s).is_empty() and str(said[-1].server).begins_with("192.168.0.27:"), str(said))
	s.queue_free()
	said = []
	s = _hoster(null, [HOME], said, true)
	await process_frame
	ok("no_network_still_offers_the_two_homes_steps", s.find_child("homes_host_page", true, false) != null)
	s.queue_free()
	said = []
	s = _hoster(null, [VPN], said, true)
	await process_frame
	ok("a_virtual_network_alone_shows_its_address", s.find_child("host_address", true, false) != null)
	s.queue_free()
	said = []
	s = _hoster(null, [HOME, VPN], said, true)
	await process_frame
	await process_frame
	var b := _buttons(s)
	ok("two_networks_give_a_choice", b.size() == 2 and b[0].text == "Same Wi-Fi" and b[1].text == "Virtual network (Tailscale)" and b[0].button_pressed, str(b.map(func(x): return x.text)))
	var on := b[0] as Button
	ok("chosen_network_is_marked", on.theme_type_variation == "ChoiceButton" and on.icon == UITheme.tick(true) and (b[1] as Button).icon == UITheme.tick(false))
	ok("choice_starts_on_the_wifi", str(said[-1].server).begins_with("192.168.0.27:") and s.find_child("host_address", true, false) == null, str(said))
	var label: Label = s.find_child("host_networks_label", true, false)
	ok("choice_has_a_label", label != null and label.text == "Your partner is on:")
	var end: Button = s.find_child("end_hosting", true, false)
	ok("hosting_hides_the_create_button", not s.host_button.visible)
	var go: Button = s.find_child("host_start", true, false)
	ok("start_is_the_primary_button", go != null and go.theme_type_variation == "PrimaryButton", str(go))
	ok("hosting_can_be_ended_there", end != null and end.text == "End the local game")
	var steps: Label = s.find_child("host_how", true, false)
	ok("on_the_wifi_the_code_can_be_typed", steps != null and steps.text == "Your partner scans the code, or types it in Join with a code.", "" if steps == null else steps.text)
	var code := s.room_code
	(b[1] as Button).pressed.emit()
	var how: Label = s.find_child("host_address", true, false)
	ok("choice_changes_the_address", str(said[-1].server).begins_with("100.90.1.2:") and how != null and how.text.contains("100.90.1.2:"), str(said[-1]))
	steps = s.find_child("host_how", true, false)
	ok("on_a_virtual_network_the_code_alone_is_not_offered", steps != null and steps.text == "On a phone or tablet, your partner can also choose Join with a code, then Scan the QR.", "" if steps == null else steps.text)
	ok("a_far_host_is_told_of_an_older_partner", s.find_child("host_older_partner", true, false) != null)
	ok("and_where_the_newest_version_is", str(s.find_child("host_older_partner", true, false).text).contains(Portal.SITE_NAME))
	ok("choice_changes_the_qr", s.find_child("host_qr", true, false) != null and str(s.join_info("", "", str(said[-1].server)).server).begins_with("100.90.1.2:"))
	var start: Control = s.find_child("host_start", true, false)
	ok("host_page_start_is_not_page_wide", start != null and start.size.x <= LocalGame.WAIT_MAX + 0.5, "" if start == null else str(start.size.x))
	ok("mark_moves_with_the_choice", _buttons(s)[1].icon == UITheme.tick(true) and _buttons(s)[0].icon == UITheme.tick(false))
	ok("choice_keeps_the_code", s.room_code == code and s.find_child("host_code", true, false).text == code, "%s %s" % [code, s.room_code])
	s.queue_free()
	said = []
	s = _hoster(null, [HOME, VPN], said, false)
	s._host_here()
	ok("choice_remembered", str(said[-1].server).begins_with("100.90.1.2:") and _buttons(s)[1].button_pressed, str(said))
	s.queue_free()
	said = []
	s = _hoster(null, [HOME], said, false)
	s._host_here()
	ok("gone_network_falls_back", str(said[-1].server).begins_with("192.168.0.27:") and _buttons(s).is_empty(), str(said))
	s.queue_free()
	DirAccess.remove_absolute("user://check_local_net.cfg")
	await process_frame


class CountingPlugin extends FakePlugin:
	var starts := 0

	func start() -> void:
		starts += 1


# The host on a phone: the hotspot as before; once the virtual network was picked, no hotspot is opened under it
func host_choice_phone() -> void:
	DirAccess.remove_absolute("user://check_local_net.cfg")
	var plugin := CountingPlugin.new([])
	var said: Array = []
	var s := _hoster(plugin, [HOME, VPN], said, false)
	s._create_on_phone()
	ok("phone_opens_the_hotspot", plugin.starts == 1)
	ok("phone_opening_its_wifi_is_hosting", s.hosting())
	s._on_hotspot_started("AndroidShare_1", "pw")
	ok("phone_with_its_wifi_is_hosting", s.hosting())
	ok("phone_choice_over_the_hotspot", _buttons(s).size() == 2 and str(said[-1].ssid) == "AndroidShare_1", str(said))
	(_buttons(s)[1] as Button).pressed.emit()
	ok("phone_virtual_drops_the_wifi_code", str(said[-1].ssid) == "" and str(said[-1].server).begins_with("100.90.1.2:"), str(said[-1]))
	s.queue_free()
	said = []
	s = _hoster(plugin, [VPN], said, false) # only the virtual network (mobile data): the hotspot is still offered
	s._create_on_phone()
	ok("phone_remembered_virtual_opens_no_hotspot", plugin.starts == 1 and str(said[-1].server).begins_with("100.90.1.2:") and _buttons(s).size() == 2, "%d %s" % [plugin.starts, said])
	(_buttons(s)[0] as Button).pressed.emit()
	ok("phone_back_to_the_wifi_opens_it", plugin.starts == 2)
	s.queue_free()
	DirAccess.remove_absolute("user://check_local_net.cfg")
	await process_frame


# A virtual network turned on or off with the host screen open: the choice, the address and the copy button follow, the code stays
func networks_change_while_hosting() -> void:
	DirAccess.remove_absolute("user://check_local_net.cfg")
	var cfg := ConfigFile.new()
	cfg.set_value("local", "network", "Tailscale") # picked the last time
	cfg.save("user://check_local_net.cfg")
	var nets := [HOME]
	var said: Array = []
	var s := _hoster(null, nets, said, true)
	await process_frame
	await process_frame
	var code := s.room_code
	var start: Button = s.find_child("host_start", true, false)
	start.grab_focus()
	ok("before_the_network_no_copy", _buttons(s).is_empty() and s.find_child("host_copy", true, false) == null)
	nets.append(VPN)
	ok("network_turned_on_shows_up", await pump([], func(): return s.find_child("host_copy", true, false) != null), str(said))
	ok("network_turned_on_updates_the_address", str(said[-1].server).begins_with("100.90.1.2:") and _buttons(s).size() == 2, str(said[-1]))
	ok("network_change_keeps_the_code", s.room_code == code and s.find_child("host_code", true, false).text == code, "%s %s" % [code, s.room_code])
	await process_frame
	var held := root.gui_get_focus_owner()
	ok("network_change_keeps_the_focus", held != null and held.name == "host_start", str(held))
	var count := said.size()
	await create_timer(2.5).timeout
	ok("same_networks_redraw_nothing", said.size() == count, "%d %d" % [count, said.size()])
	var other: Button = _buttons(s).filter(func(b: Button) -> bool: return not b.button_pressed)[0]
	var picked := other.text
	other.grab_focus()
	other.button_pressed = true
	other.pressed.emit() # what a controller's A does
	await process_frame
	await process_frame
	held = root.gui_get_focus_owner()
	ok("picking_a_network_keeps_the_focus", held is Button and held.text == picked, "%s %s" % [picked, str(held)])
	s._open_two_homes()
	await process_frame
	var guide: Node = s.two_homes
	var in_guide := root.gui_get_focus_owner()
	nets.remove_at(1)
	var drawn := said.size()
	await create_timer(2.5).timeout
	ok("network_change_leaves_the_guide_open", guide != null and s.two_homes == guide and root.gui_get_focus_owner() == in_guide and said.size() == drawn, str(root.gui_get_focus_owner()))
	s._close_two_homes()
	ok("network_turned_off_goes", await pump([], func(): return s.find_child("host_copy", true, false) == null and _buttons(s).is_empty()), str(said[-1]))
	ok("network_turned_off_updates_the_address", str(said[-1].server).begins_with("192.168.0.27:") and s.room_code == code, str(said[-1]))
	s.queue_free()
	DirAccess.remove_absolute("user://check_local_net.cfg")
	await process_frame


# The whole link pasted where the server goes: address and code are taken from it, as in the other fields
func link_in_the_server_field() -> void:
	var s := joiner(null, null)
	await process_frame
	var link := InviteLink.make_far("100.101.102.103:8765", "ZQ7K", "")
	s.server_edit.text = link
	s.server_edit.text_changed.emit(link)
	ok("link_in_the_server_field_is_taken", s.server_edit.text == "100.101.102.103:8765" and s.room_edit.text == "ZQ7K", "%s / %s" % [s.server_edit.text, s.room_edit.text])
	s.server_edit.text = "192.168.0.5"
	s.server_edit.text_changed.emit("192.168.0.5")
	ok("a_typed_server_is_left_alone", s.server_edit.text == "192.168.0.5" and s.room_edit.text == "ZQ7K")
	s.queue_free()
	await process_frame
