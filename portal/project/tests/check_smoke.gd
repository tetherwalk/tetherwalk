# SPDX-License-Identifier: GPL-3.0-or-later

# The device smoke's launch flag (smoke.gd) is read only when asked for, exactly. Run: godot --headless --script res://tests/check_smoke.gd
extends SceneTree

const Smoke := preload("res://smoke.gd")
var failed := 0


func ck(name: String, got: Variant, want: Variant) -> void:
	var ok: bool = got == want
	print("SMK %s=%s" % [name, "ok" if ok else "FAIL (got %s)" % str(got)])
	if not ok:
		failed += 1


func _init() -> void:
	ck("no args", Smoke.action(PackedStringArray()), "")
	ck("other args", Smoke.action(PackedStringArray(["--seat=2", "--probe-open"])), "")
	ck("local-host", Smoke.action(PackedStringArray(["--smoke=local-host"])), "local-host")
	ck("with others", Smoke.action(PackedStringArray(["--seat=2", "--smoke=local-host"])), "local-host")
	ck("unknown value", Smoke.action(PackedStringArray(["--smoke=format-disk"])), "")
	ck("empty value", Smoke.action(PackedStringArray(["--smoke="])), "")
	ck("bare flag", Smoke.action(PackedStringArray(["--smoke"])), "")
	ck("not at the start", Smoke.action(PackedStringArray(["x--smoke=local-host"])), "")
	ck("save-make", Smoke.action(PackedStringArray(["--smoke=save-make"])), "save-make")
	ck("save-resume", Smoke.action(PackedStringArray(["--seat=2", "--smoke=save-resume"])), "save-resume")
	ck("a save action that is not one", Smoke.action(PackedStringArray(["--smoke=save-roundtrip"])), "")
	ck("state path", Smoke.state_path(PackedStringArray(["--smoke=save-make", "--smoke-state=/x/a.raw"])), "/x/a.raw")
	ck("no state path", Smoke.state_path(PackedStringArray(["--smoke=save-make"])), "")
	ck("state flag alone is no action", Smoke.action(PackedStringArray(["--smoke-state=/x/a.raw"])), "")
	ck("money line", Smoke.set_money_lua().contains("12345"), true)
	ck("cp-make", Smoke.action(PackedStringArray(["--smoke=cp-make"])), "cp-make")
	ck("cp-load", Smoke.action(PackedStringArray(["--smoke=cp-load"])), "cp-load")
	ck("cp action that is not one", Smoke.action(PackedStringArray(["--smoke=cp-delete"])), "")
	ck("pad-probe", Smoke.action(PackedStringArray(["--smoke=pad-probe"])), "pad-probe")
	ck("tick device", Smoke.tick_device(PackedStringArray(["--smoke=pad-probe", "--smoke-tick=1"])), 1)
	ck("no tick", Smoke.tick_device(PackedStringArray(["--smoke=pad-probe"])), -1)
	ck("bad tick", Smoke.tick_device(PackedStringArray(["--smoke-tick=x"])), -1)
	ck("changed money differs", Smoke.CHANGED_MONEY != Smoke.MONEY and Smoke.set_money_lua(Smoke.CHANGED_MONEY).contains("54321"), true)
	ck("solo id", Smoke.solo_id('{"v":1,"pairs":{},"solo":[{"id":"solo-3","t":5}]}'), "solo-3")
	ck("the hand save first", Smoke.solo_id('{"solo":[{"id":"solo-3"}],"hand":[{"id":"solo-4"}]}'), "solo-4")
	ck("no solo entry", Smoke.solo_id('{"v":1,"pairs":{},"solo":[]}'), "")
	ck("no solo key", Smoke.solo_id('{"v":1,"pairs":{}}'), "")
	ck("broken index", Smoke.solo_id("{nope"), "")
	ck("a pair id is no solo id", Smoke.solo_id('{"solo":[{"id":"0a0b0c0d-1"}]}'), "")
	ck("an id that would break the Lua string", Smoke.solo_id('{"solo":[{"id":"solo-1\\")x"}]}'), "")
	ck("load call", Smoke.cp_load_lua("solo-2").contains('cp_load("solo-2")'), true)
	print("SMK done %d failed" % failed)
	quit(1 if failed > 0 else 0)
