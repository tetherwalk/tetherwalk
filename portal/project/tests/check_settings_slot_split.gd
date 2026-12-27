# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const BetaScope := preload("res://beta_scope.gd")

const RomLibrary := preload("res://rom_library.gd")
const SlotStore := preload("res://slot_store.gd")
const Settings := preload("res://settings.gd")
const Profiles := preload("res://profiles.gd")

const ROOT := "user://g2_settings_check"
const SHA_A := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
const SHA_B := "964f951a0fdaf209e4ea1344883ef0d557bb3a80"
const SHA_N := "b4776b82a4c7915d0fadeaa27e013523f99dfd94" # a game never played

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("G2 %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	BetaScope.active = false # this check covers what the code keeps, not the public release's offer (BetaScope; the offer is pinned in ui/check_ui_core.gd beta_scope_checks)
	_wipe(ROOT)
	owner_field()
	var env := make_device()
	migrated(env)
	path(env)
	profiles(env)
	support()
	repair(env)
	_wipe(ROOT)
	print("G2 done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func _wipe(path_: String) -> void:
	if not DirAccess.dir_exists_absolute(path_):
		return
	for d in DirAccess.get_directories_at(path_):
		_wipe(path_.path_join(d))
	for f in DirAccess.get_files_at(path_):
		DirAccess.remove_absolute(path_.path_join(f))
	DirAccess.remove_absolute(path_)


func _sav(seed_: int) -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var b := PackedByteArray()
	b.resize(0x20000)
	for i in b.size():
		b[i] = rng.randi() & 0xFF
	b.encode_u32(0xFF8, 0x08012025)
	return b


func _put(path_: String, data: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path_.get_base_dir())
	var f := FileAccess.open(path_, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()


# The first legal value of a choice entry that is not its default (the check does not guess the catalog's words)
func alt(id: String) -> Variant:
	var e := Settings.new().entry(id)
	for pair in e.values:
		if pair[0] != e.default:
			return pair[0]
	return e.default


func make_device() -> Dictionary:
	var lib := RomLibrary.new()
	lib.saves_dir = ROOT.path_join("dev/saves")
	lib.checkpoints_dir = ROOT.path_join("dev/checkpoints")
	DirAccess.make_dir_recursive_absolute(lib.saves_dir)
	DirAccess.make_dir_recursive_absolute(lib.checkpoints_dir)
	_put(lib.save_path(SHA_A), _sav(1))
	_put(lib.save_path(SHA_A, 2), _sav(2))
	_put(lib.save_path(SHA_B), _sav(3))
	var cfg := ConfigFile.new()
	cfg.set_value("settings", "capture", alt("capture"))
	cfg.set_value("settings", "exp", alt("exp"))
	cfg.set_value("settings", "rnd_wild", alt("rnd_wild"))
	cfg.set_value("settings", "rnd_seed", 7)
	cfg.set_value("settings", "own_text_speed", alt("own_text_speed"))
	cfg.set_value("settings", "money_mult", 200)
	cfg.set_value("settings", "friendly_fire", false)
	cfg.set_value("settings", "preset", "nuzlocke")
	cfg.set_value("settings", "profile", "nuzlocke")
	cfg.set_value("settings", "cheats_activated", true)
	cfg.set_value("settings", "cheats_log", [{"at": "2026-10-01 10:00", "what": "cheat mode enabled"}])
	cfg.set_value("settings", "money", true)
	cfg.set_value("settings_solo", "capture", "one")
	cfg.set_value("settings_solo", "ai_level", alt("ai_level"))
	cfg.set_value("settings_solo", "lives", 3)
	cfg.set_value("settings_solo", "own_text_speed", alt("own_text_speed"))
	var old1 := Settings.new() # an older build's readers, before the store exists
	old1.load_from(cfg)
	var old2 := Settings.new()
	old2.slot = 2
	old2.load_from(cfg)
	var st := SlotStore.new(lib)
	for sha in [SHA_A, SHA_B]:
		st.load_store(sha, cfg) # the boot migration (main.gd _migrate_slots)
	return {"lib": lib, "cfg": cfg, "st": st, "old1": old1, "old2": old2}


# ------------------------------------------------------------------------------------------------------------------------------

func owner_field() -> void:
	var s := Settings.new()
	var slot_n := 0
	var portal_n := 0
	var bad: Array = []
	for e in s.catalog:
		var o: String = e.get("owner", "")
		if o == Settings.OWNER_SLOT:
			slot_n += 1
		elif o == Settings.OWNER_PORTAL:
			portal_n += 1
		else:
			bad.append(e.id)
		if (o == Settings.OWNER_PORTAL) != e.id.begins_with("own_"):
			bad.append(e.id + ":owner")
	ok("owner_every_entry", bad.is_empty(), str(bad))
	ok("owner_counts", portal_n == 10 and slot_n == s.catalog.size() - 10, "%d/%d/%d" % [slot_n, portal_n, s.catalog.size()])
	ok("owner_ids_partition", s.slot_ids().size() == s.catalog.size() - 10 and s.portal_ids().size() == 10 and s.owner_of("own_text_speed") == "portal" and s.owner_of("exp") == "slot")
	ok("owner_conveniences_cheats_are_slot", s.owner_of("repel") == "slot" and s.entry("money").get("group") == "cheats" and s.owner_of("money") == "slot")
	ok("owner_text_speed_is_portal", s.is_portal_owned("own_text_speed"))
	ok("owner_unknown_and_added_entries_are_slot", s.owner_of("no_such_id") == "slot")


func migrated(env: Dictionary) -> void:
	var cfg: ConfigFile = env.cfg
	var st: SlotStore = env.st
	for pair in [[1, env.old1, "together"], [2, env.old2, "alone"]]:
		var n: int = pair[0]
		var old: Settings = pair[1]
		var s := Settings.new()
		s.load_from(cfg)
		var err := s.bind_slot(st, SHA_A, n, "alone" if n == 2 else "together", cfg)
		ok("mig_bind_%d" % n, err == "" and s.sha1 == SHA_A and s.slot == n and s.kind == pair[2], err)
		var diff: Array = []
		for id in s.slot_ids():
			if s.values[id] != old.values[id]:
				diff.append("%s %s!=%s" % [id, s.values[id], old.values[id]])
		ok("mig_reads_today_values_%d" % n, diff.is_empty(), str(diff))
		ok("mig_cheats_preset_profile_%d" % n, s.cheats_activated == old.cheats_activated and s.preset == old.preset and s.profile == old.profile
			and s.cheats_log == old.cheats_log, "%s %s %s" % [s.cheats_activated, s.preset, s.profile])
		ok("mig_own_text_speed_from_personal_fallback_%d" % n, s.values.own_text_speed == alt("own_text_speed"), str(s.values.own_text_speed))
		s.unbind(cfg)
	var rec: Dictionary = st.get_slot(SHA_A, 1, cfg)
	var patched: Dictionary = rec.settings.duplicate()
	patched["own_text_speed"] = "bogus"
	st.update(SHA_A, 1, {"settings": patched}, cfg)
	var s2 := Settings.new()
	s2.load_from(cfg)
	s2.bind_slot(st, SHA_A, 1, "together", cfg)
	ok("mig_record_own_values_ignored", s2.values.own_text_speed == alt("own_text_speed"))
	s2.unbind(cfg)
	# [personal] wins over [settings] once it exists
	cfg.set_value("personal", "own_text_speed", "option")
	var s3 := Settings.new()
	s3.load_from(cfg)
	ok("mig_personal_wins", s3.values.own_text_speed == "option")
	cfg.erase_section("personal")


func path(env: Dictionary) -> void:
	var cfg: ConfigFile = env.cfg
	var st: SlotStore = env.st
	var legacy_before := {"settings": cfg.get_section_keys("settings").size(), "capture": cfg.get_value("settings", "capture"),
		"solo_capture": cfg.get_value("settings_solo", "capture")}
	var s := Settings.new()
	s.load_from(cfg)
	s.bind_slot(st, SHA_A, 1, "together", cfg)
	s.set_value("capture", "free", "now")
	s.set_value("own_text_speed", "option", "now")
	s.save_to(cfg)
	ok("path_record_updated", st.get_slot(SHA_A, 1, cfg).settings.capture == "free")
	ok("path_legacy_sections_untouched", cfg.get_value("settings", "capture") == legacy_before.capture and cfg.get_value("settings_solo", "capture") == "one"
		and cfg.get_section_keys("settings").size() == legacy_before.settings)
	ok("path_personal_written", cfg.get_value("personal", "own_text_speed", "") == "option" and st.get_slot(SHA_A, 1, cfg).settings.get("own_text_speed", "") != "option")
	# for_client: rules from the record, own_* from [personal]
	var fc := s.for_client()
	ok("path_for_client_slot_value", fc.rules.capture == "free")
	ok("path_for_client_personal_value", fc.rules.own_text_speed == "option")
	# a second slot of the same game keeps its own values
	var s2 := Settings.new()
	s2.load_from(cfg)
	s2.bind_slot(st, SHA_A, 2, "alone", cfg)
	ok("path_two_slots_independent", s2.values.capture == "one" and st.get_slot(SHA_A, 1, cfg).settings.capture == "free")
	ok("path_personal_shared_by_slots", s2.values.own_text_speed == "option")
	# unbind: the device's view is back and a bound edit never leaks into it
	s2.set_value("capture", "free", "now")
	s2.unbind(cfg)
	ok("path_unbind_device_view", s2.sha1 == "" and s2.store == null and s2.slot == 2 and s2.values.capture == "one", str(s2.values.capture))
	ok("path_unbind_record_kept", st.get_slot(SHA_A, 2, cfg).settings.capture == "free")
	s.unbind(cfg)
	ok("path_unbind_slot_one", s.slot == 1 and s.values.capture == legacy_before.capture)
	# a new record from the device's view (a player who set the rules in Settings before "Play")
	var s3 := Settings.new()
	s3.load_from(cfg)
	s3.values["capture"] = "one"
	ok("path_new_slot_created", s3.bind_slot(st, SHA_N, 1, "together", cfg) == "" and st.get_slot(SHA_N, 1, cfg).kind == "together"
		and st.get_slot(SHA_N, 1, cfg).settings.capture == "one" and st.get_slot(SHA_N, 1, cfg).origin == "created")
	# PAIR_ONLY follows the kind, not the number
	s3.values["soul_link"] = true
	s3.save_to(cfg)
	var s4 := Settings.new()
	s4.load_from(cfg)
	ok("path_alone_slot_3", s4.bind_slot(st, SHA_N, 3, "alone", cfg) == "" and s4.is_alone() and s4.unavailable.has("soul_link") and s4.slot == 3)
	s4.values["soul_link"] = true
	ok("path_alone_slot_3_for_client", s4.for_client().rules.soul_link == false)
	ok("path_alone_listed_by_kind", not s4.is_listed("exp_pair") and s4.is_alone())
	ok("path_alone_record_has_no_soul_link", st.get_slot(SHA_N, 3, cfg).settings.get("soul_link", false) == false)
	ok("path_together_slot_4", s4.bind_slot(st, SHA_N, 4, "together", cfg) == "" and not s4.is_alone() and not s4.unavailable.has("soul_link"))
	ok("path_together_slot_2", s4.bind_slot(st, SHA_N, 2, "together", cfg) == "" and not s4.is_alone(), "a slot 2 made together")
	ok("path_bad_slot", s4.bind_slot(st, SHA_N, 7, "together", cfg) == "bad_request" and s4.bind_slot(st, SHA_N, 5, "wrong", cfg) == "bad_request")
	s4.unbind(cfg)
	# typing a seed marks it; the room's seed (0) is random again
	var s5 := Settings.new()
	s5.load_from(cfg)
	s5.bind_slot(st, SHA_N, 5, "together", cfg)
	s5.set_value("rnd_seed", 42, "now")
	s5.save_to(cfg)
	ok("path_seed_typed", st.get_slot(SHA_N, 5, cfg).seed_random == false)
	s5.set_value("rnd_seed", 0, "now")
	s5.save_to(cfg)
	ok("path_seed_random", st.get_slot(SHA_N, 5, cfg).seed_random == true)
	s5.unbind(cfg)
	# the unscoped view still behaves as every older build (no store)
	var legacy := Settings.new()
	legacy.load_from(cfg)
	legacy.values["capture"] = "one"
	legacy.save_to(cfg)
	ok("path_legacy_unscoped_writes_sections", cfg.get_value("settings", "capture") == "one" and cfg.get_value("personal", "own_text_speed", "") != "")
	Settings.copy_together_to_alone(cfg)
	ok("path_d41_sections", cfg.get_value("settings_solo", "capture") == "one")


func profiles(env: Dictionary) -> void:
	var cfg: ConfigFile = env.cfg
	var st: SlotStore = env.st
	var lib: RomLibrary = env.lib
	var s := Settings.new()
	s.kind = "together"
	# a new slot seeded with a challenge: the profile's values, the preset, the profile
	var r := Profiles.seed_slot(st, s, SHA_N, 6, "together", "nuzlocke", cfg)
	ok("prof_seed_new_slot", r.get("slot", 0) == 6, str(r))
	var rec: Dictionary = st.get_slot(SHA_N, 6, cfg)
	ok("prof_seed_values", rec.settings.get("permadeath", false) == true and rec.preset == "nuzlocke" and rec.profile == "nuzlocke" and rec.kind == "together", str(rec))
	# a profile that counts as a challenge seeds the slot as that challenge, as the settings screen does
	var tc := Profiles.template(s, "soul_link_encounters")
	ok("prof_template_counts_as", tc.preset == "soul_link" and tc.profile == "soul_link_encounters", str([tc.preset, tc.profile]))
	# an empty slot with a record takes a second profile on top
	var r2 := Profiles.seed_slot(st, s, SHA_N, 6, "together", "recommended", cfg)
	var rec2: Dictionary = st.get_slot(SHA_N, 6, cfg)
	ok("prof_seed_empty_slot", r2.get("slot", 0) == 6 and rec2.settings.get("tm_reusable", false) == true and rec2.settings.get("permadeath", false) == true, str(r2))
	# the own_* a profile names are the portal's: not in the slot
	var t := Profiles.template(s, "recommended")
	ok("prof_personal_apart", t.personal.has("own_text_speed") and t.personal.has("own_indoors") and not t.values.has("own_text_speed") and not t.values.has("own_indoors"), str(t))
	var no_own := true
	for k in rec2.settings:
		if str(k).begins_with("own_"):
			no_own = false
	ok("prof_record_has_no_own", no_own)
	ok("prof_template_cheats_and_hidden_left_out", not Profiles.template(s, "original").values.has("money"))
	# a started slot: the store refuses, the plan skips everything
	_put(lib.save_path(SHA_N, 6), _sav(9))
	var before: Dictionary = st.get_slot(SHA_N, 6, cfg).duplicate(true)
	var r3 := Profiles.seed_slot(st, s, SHA_N, 6, "together", "hardcore_nuzlocke", cfg)
	var after: Dictionary = st.get_slot(SHA_N, 6, cfg)
	ok("prof_started_slot_refused", r3.get("error", "") == "has_game" and after.settings == before.settings and after.preset == before.preset and after.profile == before.profile, str(r3))
	var a_before: Dictionary = st.get_slot(SHA_A, 1, cfg).duplicate(true)
	var r4 := Profiles.seed_slot(st, s, SHA_A, 1, "together", "original", cfg)
	ok("prof_migrated_started_slot_refused", r4.get("error", "") == "has_game" and st.get_slot(SHA_A, 1, cfg).settings == a_before.settings, str(r4))
	var plan := Profiles.plan(s, Profiles.values_of(s, "relaxed"), func(e): return e.default, false, false, true)
	ok("prof_plan_started_skips_all", plan.changes.is_empty() and plan.skipped.size() == Profiles.values_of(s, "relaxed").size())
	var plan2 := Profiles.plan(s, Profiles.values_of(s, "relaxed"), func(e): return e.default, false, false)
	ok("prof_plan_unstarted_changes", plan2.changes.size() > 0)
	ok("prof_unknown_profile", Profiles.seed_slot(st, s, SHA_N, 3, "together", "nope", cfg).get("error", "") == "unknown_profile")
	# a profile never changes the slot's kind
	var r5 := Profiles.seed_slot(st, s, SHA_N, 3, "alone", "nuzlocke", cfg)
	ok("prof_alone_slot_kind", r5.get("slot", 0) == 3 and st.get_slot(SHA_N, 3, cfg).kind == "alone")
	# a template keeps pair-only options out of an alone slot
	var sa := Settings.new()
	sa.kind = "alone"
	sa.unavailable["soul_link"] = "x"
	ok("prof_template_alone_no_soul_link", not Profiles.template(sa, "soul_link").values.has("soul_link"))


func support() -> void:
	var s := Settings.new()
	s.game_name = "Test Hack"
	s.kind = "together"
	var all := s.support_table()
	var live := s.catalog.filter(func(e): return e.live and not e.get("custom", false)).size()
	ok("sup_table_covers_live", all.size() == live and not s.unsupported_ids().has("exp"), "%d/%d" % [all.size(), live])
	ok("sup_plain_supported", s.support_of("exp").supported and s.support_of("exp").kind == "" and s.support_of("exp").template == "")
	s.lacks = ["friendly_fire", "candy_cap"]
	var f := s.support_of("friendly_fire")
	ok("sup_lacks", not f.supported and f.kind == "lacks" and f.template == Settings.NOT_SUPPORTED and f.by == "Test Hack", str(f))
	ok("sup_template_formats", (f.template as String) % f.by == "Not supported by Test Hack")
	var c := s.support_of("candies")
	ok("sup_needs", not c.supported and c.kind == "needs" and c.template == Settings.NOT_SUPPORTED, str(c))
	s.unavailable["money_mult"] = "later"
	var u := s.support_of("money_mult")
	ok("sup_unavailable", not u.supported and u.kind == "unavailable" and u.template == "", str(u))
	ok("sup_not_offered", not s.support_of("rnd_ours").supported and s.support_of("rnd_ours").kind == "not_offered", str(s.support_of("rnd_ours")))
	ok("sup_unsupported_ids", s.unsupported_ids().has("friendly_fire") and s.unsupported_ids().has("candies") and s.unsupported_ids().has("money_mult") and not s.unsupported_ids().has("exp"))
	s.values["friendly_fire"] = false
	ok("sup_lacked_sent_as_default", s.for_client().rules.friendly_fire == s.entry("friendly_fire").default)
	var a := Settings.new()
	a.kind = "alone"
	a._set_pair_only()
	var sl := a.support_of("soul_link")
	ok("sup_alone", not sl.supported and sl.kind == "alone" and sl.why != "", str(sl))
	ok("sup_unknown_id", s.support_of("no_such_id").supported)


func repair(env: Dictionary) -> void:
	var cfg: ConfigFile = env.cfg
	var st: SlotStore = env.st
	var wild: Variant = alt("rnd_wild")
	# a migrated, started slot 1 whose record holds the device's randomizer values: the save says otherwise
	var s := Settings.new()
	s.load_from(cfg)
	s.bind_slot(st, SHA_B, 1, "together", cfg)
	ok("rep_precondition", s.values.rnd_wild == wild and s.values.rnd_seed == 7 and not s.repaired and st.get_slot(SHA_B, 1, cfg).origin == "migrated")
	ok("rep_not_started_noop", s.repair_from_run({"started": false, "rnd": {}}, cfg).is_empty() and s.values.rnd_wild == wild and not s.repaired)
	ok("rep_no_report_noop", s.repair_from_run({}, cfg).is_empty())
	var changed := s.repair_from_run({"started": true, "rnd": {"rnd_seed": 7}, "hack": {"mode": "classic"}}, cfg)
	ok("rep_changed_ids", changed == ["rnd_wild"], str(changed))
	var rec: Dictionary = st.get_slot(SHA_B, 1, cfg)
	ok("rep_record_corrected", rec.settings.rnd_wild == "off" and rec.settings.rnd_seed == 7 and rec.repaired == true and rec.hack.mode == "classic", str(rec))
	ok("rep_typed_seed_kept", rec.seed_random == false)
	ok("rep_once", s.repaired and s.repair_from_run({"started": true, "rnd": {"rnd_wild": wild}}, cfg).is_empty() and st.get_slot(SHA_B, 1, cfg).settings.rnd_wild == "off")
	s.unbind(cfg)
	# a reloaded slot knows it was repaired
	var s2 := Settings.new()
	s2.load_from(cfg)
	s2.bind_slot(st, SHA_B, 1, "together", cfg)
	ok("rep_flag_persisted", s2.repaired and s2.repair_from_run({"started": true, "rnd": {}}, cfg).is_empty())
	s2.unbind(cfg)
	# a slot made by the player (origin created) is never repaired from a save
	var s3 := Settings.new()
	s3.load_from(cfg)
	s3.bind_slot(st, SHA_N, 5, "together", cfg)
	ok("rep_created_slot_untouched", s3.repair_from_run({"started": true, "rnd": {}}, cfg).is_empty() and s3.values.rnd_wild == wild)
	s3.unbind(cfg)
	# the report in a status line
	var st_line := {"settings": {"rnd_fixed": true, "rnd_cfg": {"rnd_wild": wild}, "run_hack": {"digest": "0a1b2c3d", "late": false, "hack_config": "hack"}}}
	var rep := Settings.run_report_of(st_line)
	ok("rep_report_of", rep.started == true and rep.rnd.rnd_wild == wild and rep.hack.digest == "0a1b2c3d" and rep.hack.hack_config == "hack", str(rep))
	ok("rep_report_not_from_x_run", not Settings.run_report_of({"settings": {"rnd_fixed": true, "rnd_cfg": {}}, "x": {"run": {"hack": {"mode": "classic"}}}}).has("hack"))
	ok("rep_report_absent", Settings.run_report_of({"settings": {"rnd_fixed": true}}).is_empty() and Settings.run_report_of({}).is_empty())
