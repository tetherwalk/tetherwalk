# SPDX-License-Identifier: GPL-3.0-or-later

# Device smoke, test C (tools/device-smoke/qr-roundtrip.sh): renders the join QR the portal shows (QR.image over QR.wifi_text) to PNG files
# and prints what the joiner's parser makes of the same text. Run: godot --headless --path portal/project --script <this file> -- <outdir>
extends SceneTree

const QR := preload("res://qr.gd")

# [name, ssid, password]
const CASES := [
	["plain", "DIRECT-Tetherwalk-7Q", "s3cretpass"],
	["open", "OpenNet", ""],
	["special", "My;Net,1:\"x\"", "p;w:d,\\z"],
	["spaces", "Phone hotspot 5G", "two words here"],
	["utf8", "Café-Ñ", "contraseña1"],
]


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "."
	DirAccess.make_dir_recursive_absolute(out)
	for c in CASES:
		var text: String = QR.wifi_text(c[1], c[2])
		var img: Image = QR.image(text, 8)
		img.save_png(out.path_join("%s.png" % c[0]))
		FileAccess.open(out.path_join("%s.txt" % c[0]), FileAccess.WRITE).store_string(text)
		var p: Dictionary = QR.wifi_parse(text)
		print("QRCASE %s %s" % [c[0], JSON.stringify({"ssid": c[1], "password": c[2], "parsed": p})])
	quit(0)
