# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Util := preload("res://patch_util.gd")
const Apply := preload("res://patch_apply.gd")
const Ips := preload("res://patch_ips.gd")
const Ups := preload("res://patch_ups.gd")
const Bps := preload("res://patch_bps.gd")
const RomLibrary := preload("res://rom_library.gd")
const HackLibrary := preload("res://hack_library.gd")
const ModifiedLibrary := preload("res://modified_library.gd")
const BetaScope := preload("res://beta_scope.gd")

const SIZE := 16777216

var failed := 0


func ok(name: String, cond: bool, detail: String = "") -> void:
	print("PATCH %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


# ---- test-side encoders (written from the formats' descriptions) ----

func vint(x: int) -> PackedByteArray:
	var out := PackedByteArray()
	while true:
		var b := x & 0x7F
		x >>= 7
		if x == 0:
			out.append(0x80 | b)
			return out
		out.append(b)
		x -= 1
	return out


func u32le(x: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(4)
	b.encode_u32(0, x)
	return b


# An independent bitwise CRC-32, for small buffers only (the code under test reads it from a gzip stream).
func slow_crc(data: PackedByteArray) -> int:
	var c := 0xFFFFFFFF
	for byte in data:
		c ^= byte
		for _k in 8:
			c = (c >> 1) ^ (0xEDB88320 if (c & 1) else 0)
	return c ^ 0xFFFFFFFF


func with_crcs(body: PackedByteArray, src_crc: int, dst_crc: int) -> PackedByteArray:
	var p := body.duplicate()
	p.append_array(u32le(src_crc))
	p.append_array(u32le(dst_crc))
	p.append_array(u32le(Util.crc32(p)))
	return p


# A stand-in ROM: zeros, a fake game code "TEST" and revision 0 in the header, and some bytes so no two regions look alike.
func make_rom() -> PackedByteArray:
	var rom := PackedByteArray()
	rom.resize(SIZE)
	for i in 8192:
		rom[i] = (i * 37 + (i >> 5) * 11 + 5) & 0xFF
	for i in 4096:
		rom[5000000 + i] = (i * 13 + 7) & 0xFF
	for i in 4:
		rom[0xAC + i] = "TEST".unicode_at(i)
	rom[0xBC] = 0
	return rom


func bytes(s: String) -> PackedByteArray:
	return s.to_ascii_buffer()


# BPS patch of `src` using all four commands, with the expected result built alongside.
func make_bps(src: PackedByteArray) -> Dictionary:
	var acts := PackedByteArray()
	var want := PackedByteArray()
	var src_rel := 0
	# SourceRead 1000
	acts.append_array(vint(((1000 - 1) << 2) | 0))
	want.append_array(src.slice(0, 1000))
	# TargetRead "HELLO"
	acts.append_array(vint(((5 - 1) << 2) | 1))
	acts.append_array(bytes("HELLO"))
	want.append_array(bytes("HELLO"))
	# SourceCopy 300 bytes from +5000 (relative to the source cursor, which starts at 0)
	acts.append_array(vint(((300 - 1) << 2) | 2))
	acts.append_array(vint((5000 << 1) | 0))
	src_rel = 5000
	want.append_array(src.slice(src_rel, src_rel + 300))
	src_rel += 300
	# SourceCopy 100 bytes from 2000 bytes BEHIND the cursor (negative relative offset)
	acts.append_array(vint(((100 - 1) << 2) | 2))
	acts.append_array(vint((2000 << 1) | 1))
	src_rel -= 2000
	want.append_array(src.slice(src_rel, src_rel + 100))
	src_rel += 100
	# TargetCopy 50 bytes from output offset 1000 (the cursor starts at 0): "HELLO" and what follows it
	acts.append_array(vint(((50 - 1) << 2) | 3))
	acts.append_array(vint((1000 << 1) | 0))
	var dst_rel := 1000
	want.append_array(want.slice(dst_rel, dst_rel + 50))
	dst_rel += 50
	# TargetCopy 64 bytes starting at the last byte written: overlaps its own output, so it repeats that byte
	var at := want.size()
	var rel := (at - 1) - dst_rel # may be negative or positive; here positive-or-zero is not guaranteed, encode the sign
	acts.append_array(vint(((64 - 1) << 2) | 3))
	acts.append_array(vint((absi(rel) << 1) | (1 if rel < 0 else 0)))
	var last := want[at - 1]
	for _i in 64:
		want.append(last)
	# SourceRead the rest of the ROM, then TargetRead 1024 bytes: the result is bigger than the source
	var rest := SIZE - want.size()
	acts.append_array(vint(((rest - 1) << 2) | 0))
	want.append_array(src.slice(want.size(), SIZE))
	var tail := PackedByteArray()
	tail.resize(1024)
	for i in 1024:
		tail[i] = (i * 3 + 1) & 0xFF
	acts.append_array(vint(((1024 - 1) << 2) | 1))
	acts.append_array(tail)
	want.append_array(tail)
	var body := bytes("BPS1")
	body.append_array(vint(src.size()))
	body.append_array(vint(want.size()))
	body.append_array(vint(4))
	body.append_array(bytes("meta"))
	body.append_array(acts)
	return {"patch": with_crcs(body, Util.crc32(src), Util.crc32(want)), "want": want}


# UPS patch: three changed spots and an extension of 4096 bytes past the end.
func make_ups(src: PackedByteArray) -> Dictionary:
	var want := src.duplicate()
	var spots := [[100, bytes("ABCDEFGHIJ")], [5000000, PackedByteArray([1, 2, 3])], [SIZE, null]]
	var ext := PackedByteArray()
	ext.resize(4096)
	for i in 4096:
		ext[i] = (i % 250) + 1
	spots[2][1] = ext
	want.resize(SIZE + 4096)
	var hunks := PackedByteArray()
	var cur := 0
	for s in spots:
		var pos: int = s[0]
		var nb: PackedByteArray = s[1]
		hunks.append_array(vint(pos - cur))
		for i in nb.size():
			var old := want[pos + i]
			var nv := nb[i]
			if nv == old: # the format cannot spell "no change" inside a hunk
				nv = (nv + 1) & 0xFF
			want[pos + i] = nv
			hunks.append(old ^ nv)
		hunks.append(0)
		cur = pos + nb.size() + 1
	var body := bytes("UPS1")
	body.append_array(vint(src.size()))
	body.append_array(vint(want.size()))
	body.append_array(hunks)
	return {"patch": with_crcs(body, Util.crc32(src), Util.crc32(want)), "want": want}


func be3(x: int) -> PackedByteArray:
	return PackedByteArray([(x >> 16) & 0xFF, (x >> 8) & 0xFF, x & 0xFF])


func be2(x: int) -> PackedByteArray:
	return PackedByteArray([(x >> 8) & 0xFF, x & 0xFF])


# IPS patch: a literal, a run, a record at the very end (offsets are 24 bits: IPS cannot reach past 16 MiB); optionally a truncation length after "EOF".
func make_ips(src: PackedByteArray, cut := -1, with_eof := true) -> Dictionary:
	var want := src.duplicate()
	var p := bytes("PATCH")
	p.append_array(be3(0x100))
	p.append_array(be2(4))
	p.append_array(bytes("WXYZ"))
	for i in 4:
		want[0x100 + i] = "WXYZ".unicode_at(i)
	p.append_array(be3(0x2000))
	p.append_array(be2(0))
	p.append_array(be2(300))
	p.append(0xAA)
	for i in 300:
		want[0x2000 + i] = 0xAA
	p.append_array(be3(SIZE - 3))
	p.append_array(be2(3))
	p.append_array(PackedByteArray([7, 8, 9]))
	want[SIZE - 3] = 7
	want[SIZE - 2] = 8
	want[SIZE - 1] = 9
	if with_eof:
		p.append_array(bytes("EOF"))
		if cut >= 0:
			p.append_array(be3(cut))
			want.resize(cut)
	return {"patch": p, "want": want}


func code_of(r: Dictionary) -> String:
	return str(r.get("code", "ok"))


func _init() -> void:
	BetaScope.active = false # these checks cover every game and option the code keeps; the public release's own offer is checked in ui/check_ui_core.gd (beta_scope_checks)
	var tmp := OS.get_environment("COOP_PATCH_TMP")
	if tmp == "":
		printerr("check_patch: set COOP_PATCH_TMP to a scratch folder (node portal/check.mjs ui does)")
		quit(2)
		return
	var t0 := Time.get_ticks_msec()

	# ---- the checksum and the number encoding ----
	ok("crc32_known_vector", Util.crc32(bytes("123456789")) == 0xCBF43926, "%x" % Util.crc32(bytes("123456789")))
	var sample := PackedByteArray()
	for i in 3000:
		sample.append((i * 7 + (i >> 3)) & 0xFF)
	ok("crc32_matches_the_bitwise_one", Util.crc32(sample) == slow_crc(sample), "%x vs %x" % [Util.crc32(sample), slow_crc(sample)])
	ok("crc32_of_zeros_16mib", Util.crc32(PackedByteArray([0, 0, 0, 0])) == 0x2144DF1C)
	var varints_ok := true
	for v in [0, 1, 127, 128, 129, 16383, 16384, 1048576, 33554432, 1 << 35]:
		var e := vint(v)
		var d := Util.varint(e, 0, e.size())
		if d[0] != v or d[1] != e.size():
			varints_ok = false
	ok("varint_round_trip", varints_ok)
	ok("varint_cut_short_is_refused", Util.varint(PackedByteArray([0x01, 0x02]), 0, 2)[0] == -1)

	# ---- each format applies ----
	var rom := make_rom()
	var rom_crc := Util.crc32(rom)
	var bps := make_bps(rom)
	var ups := make_ups(rom)
	var ips := make_ips(rom)
	var ips_cut := make_ips(rom, 12345)
	ok("detect_formats", Apply.detect(bps.patch) == "bps" and Apply.detect(ups.patch) == "ups" and Apply.detect(ips.patch) == "ips"
		and Apply.detect(PackedByteArray([0xD6, 0xC3, 0xC4, 0, 0])) == "xdelta" and Apply.detect(bytes("nothing here")) == "")
	for fmt in [["bps", bps], ["ups", ups], ["ips", ips], ["ips_with_cut", ips_cut]]:
		var r := Apply.apply(rom, fmt[1].patch)
		ok("%s_applies" % fmt[0], r.has("data") and r.data == fmt[1].want, "%s %s" % [code_of(r), r.get("error", "")])
	var src_copy := rom.duplicate()
	Apply.apply(rom, bps.patch)
	Apply.apply(rom, ups.patch)
	Apply.apply(rom, ips.patch)
	ok("source_buffer_is_not_modified", Util.crc32(rom) == rom_crc and rom == src_copy)

	# ---- a wrong source ----
	var wrong := rom.duplicate()
	wrong[777777] = wrong[777777] ^ 0x55
	ok("bps_wrong_source_refused", code_of(Apply.apply(wrong, bps.patch)) == "source_checksum")
	ok("ups_wrong_source_refused", code_of(Apply.apply(wrong, ups.patch)) == "source_checksum")
	var short := rom.slice(0, SIZE - 1)
	ok("bps_wrong_size_refused", code_of(Apply.apply(short, bps.patch)) == "source_size")
	ok("ups_wrong_size_refused", code_of(Apply.apply(short, ups.patch)) == "source_checksum")
	ok("ups_given_its_own_output_says_already_patched", code_of(Apply.apply(ups.want, ups.patch)) == "already_patched")

	# ---- a corrupt patch: one flipped byte in the middle (the patch's own checksum catches it) ----
	for fmt in [["bps", bps], ["ups", ups]]:
		var bad: PackedByteArray = fmt[1].patch.duplicate()
		bad[bad.size() / 2] = bad[bad.size() / 2] ^ 0x01
		ok("%s_corrupt_patch_refused" % fmt[0], code_of(Apply.apply(rom, bad)) == "patch_checksum")
	# a valid patch checksum over a wrong target: re-seal a patch whose result CRC lies
	var lie: PackedByteArray = bps.patch.slice(0, bps.patch.size() - 12)
	lie.append_array(u32le(Util.crc32(rom)))
	lie.append_array(u32le(0xDEADBEEF))
	lie.append_array(u32le(Util.crc32(lie)))
	ok("bps_lying_target_checksum_refused", code_of(Apply.apply(rom, lie)) == "target_checksum")
	var lie2: PackedByteArray = ups.patch.slice(0, ups.patch.size() - 12)
	lie2.append_array(u32le(Util.crc32(rom)))
	lie2.append_array(u32le(0xDEADBEEF))
	lie2.append_array(u32le(Util.crc32(lie2)))
	ok("ups_lying_target_checksum_refused", code_of(Apply.apply(rom, lie2)) == "target_checksum")
	# a result shorter than its source: the format's hunks still carry the source's cut-off bytes (XORed with nothing)
	var ups_long := bytes("ABCDEFGHIJKLMNOP")
	var ups_cut := ups_long.slice(0, 8)
	ups_cut[2] = ups_cut[2] ^ 0x20
	var ups_shrink := bytes("UPS1")
	ups_shrink.append_array(vint(ups_long.size()))
	ups_shrink.append_array(vint(ups_cut.size()))
	ups_shrink.append_array(vint(2))
	ups_shrink.append_array(PackedByteArray([0x20, 0]))
	ups_shrink.append_array(vint(8 - 4))
	ups_shrink.append_array(ups_long.slice(8))
	ups_shrink.append(0)
	var ups_res := Apply.apply(ups_long, with_crcs(ups_shrink, Util.crc32(ups_long), Util.crc32(ups_cut)))
	ok("ups_shorter_result_applies", ups_res.get("data") == ups_cut, code_of(ups_res))
	var ups_past := bytes("UPS1") # both 8 bytes long, a byte written at 10: past the source and the result
	ups_past.append_array(vint(ups_cut.size()))
	ups_past.append_array(vint(ups_cut.size()))
	ups_past.append_array(vint(10))
	ups_past.append_array(PackedByteArray([1, 0]))
	ok("ups_write_past_both_ends_refused", code_of(Apply.apply(ups_cut, with_crcs(ups_past, Util.crc32(ups_cut), Util.crc32(ups_cut)))) == "corrupt")
	var ips_bad: PackedByteArray = ips.patch.duplicate()
	ips_bad.append_array(bytes("junk")) # data after the end mark
	ok("ips_data_after_eof_refused", code_of(Apply.apply(rom, ips_bad)) == "corrupt")
	var wild: PackedByteArray = bytes("PATCH")
	wild.append_array(be3(0xFFFFFF))
	wild.append_array(be2(0xFFFF))
	wild.append_array(bytes("x"))
	ok("ips_record_past_the_cartridge_refused", Apply.apply(rom, wild).has("error"))

	# ---- a truncated patch ----
	for fmt in [["bps", bps], ["ups", ups], ["ips", ips]]:
		var p: PackedByteArray = fmt[1].patch
		var all_refused := true
		for cutn in [1, 5, 13, 40, p.size() / 2, p.size() - 3]:
			if cutn >= p.size():
				continue
			var r := Apply.apply(rom, p.slice(0, p.size() - cutn))
			if not r.has("error"):
				all_refused = false
		ok("%s_truncated_patch_refused_at_every_cut" % fmt[0], all_refused)
	ok("ips_without_eof_is_truncated", code_of(Apply.apply(rom, make_ips(rom, -1, false).patch)) == "truncated")
	ok("empty_and_tiny_patches_refused", Apply.apply(rom, PackedByteArray()).has("error") and Apply.apply(rom, bytes("BPS1")).has("error")
		and Apply.apply(rom, bytes("UPS1")).has("error") and Apply.apply(rom, bytes("PATCH")).has("error"))
	ok("xdelta_refused_by_name", "xdelta" in str(Apply.apply(rom, PackedByteArray([0xD6, 0xC3, 0xC4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])).get("error", "")))
	ok("unknown_format_refused", code_of(Apply.apply(rom, bytes("this is not a patch file at all"))) == "format")

	# ---- the portal flow (pure part) ----
	var base := {"code": "TEST", "revision": 0, "sha1": RomLibrary.sha1_of(rom), "name": "Test Original"}
	var out_sha: String = RomLibrary.sha1_of(bps.want)
	var rec := {"id": "testhack", "name": "Test Hack 1.0", "code": "TEST", "revision": 0, "sha1": out_sha, "base": base.sha1, "format": "bps"}
	var id := HackLibrary.identify(rom, bps.patch, [rec], [base])
	ok("flow_identifies_a_known_hack", id.has("record") and id.record.id == "testhack" and id.sha1 == out_sha and id.base == base.sha1 and id.format == "bps", str(id.get("error", "")))
	var unk := HackLibrary.identify(rom, ups.patch, [rec], [base])
	ok("flow_refuses_an_unknown_result", code_of(unk) == "unknown_hack" and "is not supported" in unk.error, str(unk))
	ok("flow_refuses_when_no_hacks_exist", code_of(HackLibrary.identify(rom, bps.patch, [], [base])) == "unknown_hack")
	var shipped_ok := true
	for h in preload("res://rom_hacks.gd").HACKS: # every shipped record is complete and patches a supported original
		var known_base := RomLibrary.SUPPORTED.any(func(b): return b.sha1 == h.get("base", ""))
		if not (h.get("id", "") != "" and h.get("name", "") != "" and String(h.get("sha1", "")).length() == 40 and known_base
				and h.get("format", "") in ["ips", "ups", "bps"] and String(h.get("code", "")).length() == 4 and h.has("revision")):
			shipped_ok = false
	ok("flow_shipped_records_are_complete", shipped_ok)
	ok("flow_refuses_a_rom_that_is_not_an_original", code_of(HackLibrary.identify(rom, bps.patch, [rec], [])) == "base")
	var stray := rom.duplicate()
	stray[0x2000] = 9 # same size and header, other hash: not any supported original
	ok("flow_refuses_an_unsupported_dump", code_of(HackLibrary.identify(stray, bps.patch, [rec], [base])) == "base")
	var rec_np := rec.duplicate()
	rec_np.playable = false
	var np := HackLibrary.identify(rom, bps.patch, [rec_np], [base])
	ok("flow_refuses_a_hack_without_mod_data", code_of(np) == "not_playable" and "cannot play it yet" in np.error)
	var rec_wb := rec.duplicate()
	rec_wb.base = "0000000000000000000000000000000000000000"
	ok("flow_refuses_a_hack_made_for_another_original", code_of(HackLibrary.identify(rom, bps.patch, [rec_wb], [base])) == "base")
	var ipsrec := rec.duplicate()
	ipsrec.sha1 = RomLibrary.sha1_of(ips.want)
	ipsrec.format = "ips"
	ok("flow_identifies_an_ips_result_by_its_hash", HackLibrary.identify(rom, ips.patch, [ipsrec], [base]).has("record"))
	ok("flow_ips_on_the_wrong_rom_is_refused_by_the_hash", code_of(HackLibrary.identify(wrong, ips.patch, [ipsrec], [base])) == "base")

	# ---- the flow on disk: nothing derived from the ROM is written, the ROM file is not touched ----
	DirAccess.make_dir_recursive_absolute(tmp)
	var tree := tmp.path_join("flow")
	if DirAccess.dir_exists_absolute(tree):
		remove_tree(tree)
	DirAccess.make_dir_recursive_absolute(tree)
	var picked := tree.path_join("original.gba")
	var pf := FileAccess.open(picked, FileAccess.WRITE)
	pf.store_buffer(rom)
	pf.close()
	var patch_file := tree.path_join("hack.bps")
	var hf := FileAccess.open(patch_file, FileAccess.WRITE)
	hf.store_buffer(bps.patch)
	hf.close()
	var unk_file := tree.path_join("other.ups")
	var uf := FileAccess.open(unk_file, FileAccess.WRITE)
	uf.store_buffer(ups.patch)
	uf.close()
	var before := file_sha1(picked)
	var before_patch := file_sha1(patch_file)

	var lib := RomLibrary.new()
	lib.dir = tree.path_join("roms")
	lib.saves_dir = tree.path_join("saves")
	lib.validator = func(d: PackedByteArray) -> String: return "" if RomLibrary.sha1_of(d) == base.sha1 else "not the test ROM"
	var hl := HackLibrary.new()
	hl.patches_dir = tree.path_join("patches")
	hl.index_dir = tree.path_join("hacks")
	hl.hacks = [rec]
	hl.bases = [base]
	ok("disk_patch_before_any_rom_is_refused", hl.add_patch(lib, patch_file).has("error") and "Add the original ROM first" in hl.add_patch(lib, patch_file).error)
	var imp := lib.import_file(picked)
	ok("disk_original_imported", imp.has("sha1") and imp.sha1 == base.sha1, str(imp))
	var bad_file := hl.add_patch(lib, tree.path_join("missing.bps"))
	ok("disk_missing_patch_file_refused", bad_file.has("error"))
	var unknown_add := hl.add_patch(lib, unk_file)
	ok("disk_unknown_hack_refused_and_nothing_stored", unknown_add.has("error") and "is not supported" in unknown_add.error
		and not DirAccess.dir_exists_absolute(hl.patches_dir) and not DirAccess.dir_exists_absolute(hl.index_dir), str(unknown_add))
	# every refusal says why and what to do next
	ok("disk_unknown_hack_names_what_the_app_plays", str(rec.name) in str(unknown_add.error), str(unknown_add))
	var cut_file := tree.path_join("cut.bps")
	var cf := FileAccess.open(cut_file, FileAccess.WRITE)
	cf.store_buffer(bps.patch.slice(0, bps.patch.size() - 3))
	cf.close()
	var cut_add := hl.add_patch(lib, cut_file)
	ok("disk_damaged_patch_says_what_to_do", cut_add.get("reason", "") == "bad_patch" and "download the patch again" in str(cut_add.get("why", "")), str(cut_add))
	# a UPS or BPS cut short is told so itself, never only the general refusal: its checksum is read before its original
	var cut_ups := tree.path_join("cut.ups")
	var cuf := FileAccess.open(cut_ups, FileAccess.WRITE)
	cuf.store_buffer(ups.patch.slice(0, ups.patch.size() - 3))
	cuf.close()
	var cut_ups_add := hl.add_patch(lib, cut_ups)
	ok("disk_damaged_ups_says_why", cut_ups_add.get("reason", "") == "bad_patch" and "checksum does not match" in str(cut_ups_add.get("why", ""))
		and "download the patch again" in str(cut_ups_add.get("why", "")), str(cut_ups_add))
	var text_file := tree.path_join("notes.bps")
	var nf := FileAccess.open(text_file, FileAccess.WRITE)
	nf.store_string("not a patch at all")
	nf.close()
	var text_add := hl.add_patch(lib, text_file)
	ok("disk_not_a_patch_says_what_to_choose", "IPS, UPS or BPS patch file" in str(text_add.get("why", "")), str(text_add))
	var other_rom := tree.path_join("another.gba")
	var of := FileAccess.open(other_rom, FileAccess.WRITE)
	of.store_buffer(wrong)
	of.close()
	var other_lib := RomLibrary.new()
	other_lib.dir = tree.path_join("roms-other")
	other_lib.saves_dir = tree.path_join("saves-other")
	other_lib.validator = func(_d: PackedByteArray) -> String: return ""
	other_lib.import_file(other_rom)
	var known_rec: Dictionary = rec.duplicate()
	known_rec.patch_sha1 = RomLibrary.sha1_of(bps.patch)
	var hl2 := HackLibrary.new()
	hl2.patches_dir = tree.path_join("patches-other")
	hl2.index_dir = tree.path_join("hacks-other")
	hl2.hacks = [known_rec]
	# the ROM in that library is another original of the app, as every ROM a player has added is: one that is in no list is refused
	# before the patch is read, and nothing says what the patch was made for
	var another := {"code": str(base.code), "revision": 0, "sha1": RomLibrary.sha1_of(wrong), "name": "Another original", "crc": Util.crc32(wrong)}
	hl2.bases = [another, base]
	var other_add := hl2.add_patch(other_lib, patch_file)
	ok("disk_patch_for_another_rom_names_the_one_it_needs", other_add.get("reason", "") == "other_rom" and other_add.get("needs", "") == base.name, str(other_add))
	# a UPS or BPS names its original by CRC-32: one the app supports is named and offered, whatever hack the patch is
	var first := base.duplicate()
	first["crc"] = Util.crc32(rom)
	hl2.bases = [another, first]
	hl2.hacks = [rec]
	var missing := hl2.add_patch(other_lib, unk_file)
	ok("disk_patch_for_a_missing_original_names_it", missing.get("needs", "") == base.name and not missing.has("why"), str(missing))
	var for_another := tree.path_join("for-another.bps")
	var af := FileAccess.open(for_another, FileAccess.WRITE)
	af.store_buffer(make_bps(wrong).patch)
	af.close()
	var have_add := hl.add_patch(lib, for_another) # every original the app plays is in: nothing to add, only another patch
	ok("disk_patch_for_another_rom_with_the_original_added_asks_for_the_patch", have_add.get("reason", "") == "other_rom"
		and not have_add.has("needs") and "patch file" in str(have_add.get("why", "")), str(have_add))
	# the same when every hack's original is in and the patch is for another supported game: the player has the first, not the second
	var second := {"code": str(base.code), "revision": 1, "sha1": RomLibrary.sha1_of(wrong), "name": "Second game", "crc": Util.crc32(wrong)}
	hl.bases = [base, second]
	var for_second := hl.add_patch(lib, for_another)
	ok("disk_patch_for_a_supported_game_not_added_offers_it", for_second.get("needs", "") == "Second game" and not for_second.has("why"), str(for_second))
	# never a game the player already has, whatever failed: a patch that names the stored original but another size
	var odd := bytes("BPS1")
	for v in [1024, 1024, 0]:
		odd.append_array(vint(v))
	var odd_file := tree.path_join("odd-size.bps")
	var od := FileAccess.open(odd_file, FileAccess.WRITE)
	od.store_buffer(with_crcs(odd, first.crc, 0))
	od.close()
	hl.bases = [first]
	var odd_add := hl.add_patch(lib, odd_file)
	ok("disk_patch_never_names_a_game_already_added", odd_add.get("reason", "") == "other_rom" and not odd_add.has("needs")
		and "patch file" in str(odd_add.get("why", "")), str(odd_add))
	# the same when the stored ROM itself is not taken as an original any more
	hl.bases = [second]
	var untaken := hl.add_patch(lib, for_another)
	ok("disk_patch_over_an_untaken_copy_adds_nothing", untaken.get("reason", "") == "other_rom" and not untaken.has("needs")
		and "patch file" in str(untaken.get("why", "")), str(untaken))
	# a supported game that no hack of the app is made on is still worth offering: once it is added, a patch over it that the app does
	# not know is taken as a modified game (screens/rom_screen.gd, modified_library.gd), not refused
	var emerald := make_rom()
	for i in 4:
		emerald[0xAC + i] = "BPEE".unicode_at(i)
	emerald[0xB2] = 0x96
	var em := {"code": "BPEE", "revision": 0, "sha1": RomLibrary.sha1_of(emerald), "name": "Made-up Emerald", "crc": Util.crc32(emerald)}
	var em_gba := tree.path_join("emerald.gba")
	var em_bps := tree.path_join("on-emerald.bps")
	for made in [[em_gba, emerald], [em_bps, make_bps(emerald).patch]]:
		var ef := FileAccess.open(made[0], FileAccess.WRITE)
		ef.store_buffer(made[1])
		ef.close()
	var em_lib := RomLibrary.new()
	em_lib.dir = tree.path_join("roms-emerald")
	em_lib.saves_dir = tree.path_join("saves-emerald")
	em_lib.validator = func(_d: PackedByteArray) -> String: return ""
	em_lib.import_file(picked) # some ROM is in, not this patch's
	hl.bases = [base, em]
	var unadded := hl.add_patch(em_lib, em_bps)
	ok("disk_patch_over_a_game_with_no_hack_names_it", unadded.get("needs", "") == em.name, str(unadded))
	em_lib.import_file(em_gba)
	var after := hl.add_patch(em_lib, em_bps)
	var mods := ModifiedLibrary.new(em_lib)
	mods.offered = [em]
	ok("disk_and_once_added_it_is_a_modified_game", after.get("reason", "") == "unsupported_hack" and mods.patch_candidates(em_bps).size() == 1, str(after))
	hl.bases = [base]
	var t1 := Time.get_ticks_msec()
	var added := hl.add_patch(lib, patch_file)
	ok("disk_known_hack_added", added.has("sha1") and added.sha1 == out_sha and added.new, str(added))
	var t2 := Time.get_ticks_msec()
	ok("disk_hack_is_listed", hl.list().size() == 1 and hl.list()[0].sha1 == out_sha and hl.exists(out_sha) and not hl.exists("x"))
	var img := hl.image(lib, out_sha)
	ok("disk_image_rebuilt_in_memory_matches", img.has("data") and img.data == bps.want and RomLibrary.sha1_of(img.data) == out_sha, str(img.get("error", "")))
	ok("disk_adding_twice_is_not_new", not hl.add_patch(lib, patch_file).new)
	var biggest := 0
	var derived := false
	# The only other big files: the ROMs this check brought in and the libraries' copies of them, each at its own path and still that ROM
	var roms := [base.sha1, another.sha1, em.sha1]
	var rom_files := [picked, lib.rom_path(base.sha1), other_rom, other_lib.rom_path(another.sha1), em_gba, em_lib.rom_path(base.sha1), em_lib.rom_path(em.sha1)]
	for f in all_files(tree):
		var sz := FileAccess.get_file_as_bytes(f).size()
		if rom_files.has(f) and roms.has(file_sha1(f)):
			continue
		if f == hl.cache_path(out_sha) or f == ProjectSettings.globalize_path(hl.cache_path(out_sha)):
			continue # The one derived file there is, the patched-image cache inside the hacks folder
		biggest = maxi(biggest, sz)
		if sz >= 1000000 or f.ends_with(out_sha + ".gba"):
			derived = true
	ok("disk_no_patched_image_written_anywhere_but_the_cache", not derived and biggest < 1000000, "largest other file %d bytes" % biggest)
	ok("disk_cache_is_the_patched_image", hl.cache_bytes(out_sha) == bps.want.size() and hl.cached_image(out_sha) == bps.want)
	ok("disk_original_file_unchanged", file_sha1(picked) == before and file_sha1(lib.rom_path(base.sha1)) == before)
	ok("disk_patch_file_unchanged", file_sha1(patch_file) == before_patch)
	var stored_patch := hl.patch_path(RomLibrary.sha1_of(bps.patch), "bps")
	ok("disk_patch_copy_is_the_patch", FileAccess.file_exists(stored_patch) and file_sha1(stored_patch) == before_patch)
	# the patch copy rots: the image is refused, not played
	var rot := FileAccess.open(stored_patch, FileAccess.READ_WRITE)
	rot.seek(40)
	rot.store_8(0x99)
	rot.close()
	DirAccess.remove_absolute(hl.cache_path(out_sha)) # With the cache a damaged copy is not read at all
	ok("disk_damaged_patch_copy_is_refused", hl.image(lib, out_sha).has("error"))
	# delete
	hl.delete(out_sha)
	ok("disk_delete_removes_the_hack_and_its_patch_keeps_the_rom", not hl.exists(out_sha) and not FileAccess.file_exists(stored_patch)
		and FileAccess.file_exists(lib.rom_path(base.sha1)) and hl.list().is_empty())
	ok("disk_image_of_a_deleted_hack_is_refused", hl.image(lib, out_sha).has("error"))
	remove_tree(tree)

	var real_rom := OS.get_environment("COOP_ROM")
	var real_patch := OS.get_environment("COOP_PATCH")
	if real_rom != "" and real_patch != "":
		var rb := FileAccess.get_file_as_bytes(real_rom)
		var pb := FileAccess.get_file_as_bytes(real_patch)
		var shipped: Array = preload("res://rom_hacks.gd").HACKS
		var tr := Time.get_ticks_msec()
		var got := HackLibrary.identify(rb, pb, shipped)
		var real_ms := Time.get_ticks_msec() - tr
		var named := ""
		for h in shipped:
			if h.get("patch_sha1", "") == RomLibrary.sha1_of(pb):
				named = h.name
		var recognised: bool = got.has("record") or (code_of(got) == "not_playable" and named != "" and named in got.error)
		ok("real_hack_recognised", recognised, "%s %s" % [named, got.get("error", "accepted")])
		print("PATCH info real_hack=%s %s (%d ms)" % [named if named != "" else "?", "playable" if got.has("record") else "refused: " + str(got.get("error", "")), real_ms])
		ok("real_hack_unknown_without_its_record", code_of(HackLibrary.identify(rb, pb, [])) == "unknown_hack")
		var cut := pb.slice(0, pb.size() - 1)
		ok("real_hack_damaged_patch_refused", HackLibrary.identify(rb, cut, shipped).has("error"))

	# ---- the emulator takes the patched image as bytes (only when the extension is built: portal/build.sh) ----
	if ClassDB.class_exists("MgbaCore"):
		var emu_dir := tmp.path_join("emu")
		DirAccess.make_dir_recursive_absolute(emu_dir)
		var emu_img: PackedByteArray = bps.want.slice(0, SIZE) # a header the core accepts: ARM branch, logo start, 0x96 at 0xB2
		emu_img[3] = 0xEA
		var logo := [0x24, 0xFF, 0xAE, 0x51, 0x69, 0x9A, 0xA2, 0x21, 0x3D, 0x84, 0x82, 0x0A]
		for i in logo.size():
			emu_img[4 + i] = logo[i]
		emu_img[0xB2] = 0x96
		var core = ClassDB.instantiate("MgbaCore")
		var sav := ProjectSettings.globalize_path(emu_dir.path_join("test.sav"))
		ok("emu_loads_a_rom_from_bytes", core.has_method("load_rom_bytes") and core.load_rom_bytes(emu_img, sav))
		core.run_frame()
		core.unload()
		var names := DirAccess.get_files_at(emu_dir)
		ok("emu_writes_only_the_save_beside", names.size() <= 1 and (names.is_empty() or names[0] == "test.sav"), str(names))
		ok("emu_refuses_an_empty_image", not core.load_rom_bytes(PackedByteArray(), sav))
		remove_tree(emu_dir)

	# ---- speed (printed, not asserted: it depends on the machine) ----
	var tp := Time.get_ticks_msec()
	Apply.apply(rom, ups.patch)
	var ups_ms := Time.get_ticks_msec() - tp
	tp = Time.get_ticks_msec()
	Apply.apply(rom, bps.patch)
	var bps_ms := Time.get_ticks_msec() - tp
	var big := bps_many(rom, 20000)
	tp = Time.get_ticks_msec()
	var rb := Apply.apply(rom, big.patch)
	var many_ms := Time.get_ticks_msec() - tp
	ok("speed_bps_20000_actions_correct", rb.has("data") and rb.data == big.want, code_of(rb))
	var hu := ups_big(rom, 1000000)
	tp = Time.get_ticks_msec()
	var ru := Apply.apply(rom, hu.patch)
	var xor_ms := Time.get_ticks_msec() - tp
	ok("speed_ups_1m_xor_bytes_correct", ru.has("data") and ru.data == hu.want, code_of(ru))
	print("PATCH info ups_small=%d ms bps_small=%d ms bps_20000_actions=%d ms ups_1M_xor_bytes=%d ms add_patch=%d ms" % [ups_ms, bps_ms, many_ms, xor_ms, t2 - t1])
	print("PATCH done failed=%d" % failed)
	quit(1 if failed else 0)


# BPS with `n` small actions alternating SourceRead and TargetRead, then the rest of the source.
func bps_many(src: PackedByteArray, n: int) -> Dictionary:
	var acts := PackedByteArray()
	var want := PackedByteArray()
	for i in n:
		if i % 2 == 0:
			acts.append_array(vint((7 << 2) | 0)) # SourceRead 8
			want.append_array(src.slice(want.size(), want.size() + 8))
		else:
			acts.append_array(vint((3 << 2) | 1)) # TargetRead 4
			acts.append_array(PackedByteArray([i & 0xFF, 1, 2, 3]))
			want.append_array(PackedByteArray([i & 0xFF, 1, 2, 3]))
	var rest := SIZE - want.size()
	acts.append_array(vint(((rest - 1) << 2) | 0))
	want.append_array(src.slice(want.size(), SIZE))
	var body := bytes("BPS1")
	body.append_array(vint(src.size()))
	body.append_array(vint(want.size()))
	body.append_array(vint(0))
	body.append_array(acts)
	return {"patch": with_crcs(body, Util.crc32(src), Util.crc32(want)), "want": want}


# UPS with one hunk of `n` XOR bytes (the heavy case: a hack that rewrites a megabyte of data).
func ups_big(src: PackedByteArray, n: int) -> Dictionary:
	var want := src.duplicate()
	var h := PackedByteArray()
	h.append_array(vint(2000))
	for i in n:
		var x := (i % 255) + 1
		want[2000 + i] = want[2000 + i] ^ x
		h.append(x)
	h.append(0)
	var body := bytes("UPS1")
	body.append_array(vint(src.size()))
	body.append_array(vint(want.size()))
	body.append_array(h)
	return {"patch": with_crcs(body, Util.crc32(src), Util.crc32(want)), "want": want}


func all_files(dir: String) -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(dir):
		out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		out.append_array(all_files(dir.path_join(d)))
	return out


func remove_tree(dir: String) -> void:
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		remove_tree(dir.path_join(d))
	DirAccess.remove_absolute(dir)


func file_sha1(path: String) -> String:
	return RomLibrary.sha1_of(FileAccess.get_file_as_bytes(path))
