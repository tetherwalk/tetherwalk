# SPDX-License-Identifier: GPL-3.0-or-later

extends SceneTree

const Backdrop := preload("res://backdrop.gd")
const Themes := preload("res://bg_themes.gd")
const UiPrefs := preload("res://ui_prefs.gd")
const Lang := preload("res://lang.gd")

var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("BG %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func _initialize() -> void:
	Lang.set_code("en")
	UiPrefs.load_from(ConfigFile.new(), "user://check_backdrop.cfg")
	_looks()
	_veil()
	_motion()
	await _build_and_draw()
	await _modes()
	print("BG done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func _looks() -> void:
	ok("emerald_all_languages", Themes.for_game("BPEE") == "emerald" and Themes.for_game("BPES") == "emerald" and Themes.for_game("BPEI") == "emerald")
	ok("firered_all_languages", Themes.for_game("BPRE") == "firered" and Themes.for_game("BPRD") == "firered" and Themes.for_game("BPRS") == "firered")
	ok("leafgreen_all_languages", Themes.for_game("BPGE") == "leafgreen" and Themes.for_game("BPGF") == "leafgreen")
	ok("radical_red_has_its_own_look", Themes.for_game("BPRE", "rr41") == "radicalred")
	ok("another_hack_takes_its_base_look", Themes.for_game("BPRE") == "firered" and Themes.for_game("BPEE", "other") == "emerald")
	ok("no_game_or_unknown_rom_is_the_brand", Themes.for_game("") == "brand" and Themes.for_game("XXXX") == "brand" and Themes.for_game("BP") == "brand")
	ok("five_looks_each_with_data", Themes.IDS.size() == 5 and Themes.IDS.all(func(id): return Themes.THEMES.has(id)))
	ok("an_unknown_id_falls_back_to_the_brand", Themes.theme("nope") == Themes.theme("brand"))
	ok("no_cover_mode_left", not Backdrop.new().has_method("set_cover"))


func _veil() -> void:
	var dark := Backdrop.VEIL_DARK
	ok("veil_header_band", is_equal_approx(Backdrop.veil_alpha(dark, 0.0), 0.64))
	ok("veil_middle", is_equal_approx(Backdrop.veil_alpha(dark, 0.4), 0.45))
	ok("veil_foot", is_equal_approx(Backdrop.veil_alpha(dark, 1.0), 0.8))
	ok("veil_light_theme_stronger", is_equal_approx(Backdrop.veil_alpha(Backdrop.VEIL_LIGHT, 0.0), 0.86) and is_equal_approx(Backdrop.veil_alpha(Backdrop.VEIL_LIGHT, 1.0), 0.92))
	ok("veil_high_contrast_flat", is_equal_approx(Backdrop.veil_alpha(Backdrop.VEIL_HIGH, 0.0), 0.92) and is_equal_approx(Backdrop.veil_alpha(Backdrop.VEIL_HIGH, 0.5), 0.92))


func _layer_of(id: String, view: Vector2) -> Dictionary:
	var b := Backdrop.new()
	b.size = view
	var L := b._make_layer(id)
	b.free()
	return L


# Largest per-frame step, in screen pixels, of the motif and of every particle over 3 s at 60 fps
func _motion() -> void:
	for id in Themes.IDS:
		for view in [Vector2(1280, 720), Vector2(390, 844)]:
			var L := _layer_of(id, view)
			var th: Dictionary = L.th
			var motif := 0
			var worst := 0
			var prev_off: Vector2i = Backdrop.motif_offset(th, 0.0)
			var prev_q := {}
			for f in range(1, 181):
				var t := f / 60.0
				var off: Vector2i = Backdrop.motif_offset(th, t)
				motif = maxi(motif, maxi(absi(off.x - prev_off.x), absi(off.y - prev_off.y)))
				prev_off = off
				var q_now := {}
				for e in th.emitters.size():
					for i in int(L.counts[e]):
						var q := Backdrop.particle(L, e, i, t)
						if q.is_empty():
							continue
						var key: int = e * 1000 + i
						q_now[key] = Vector2i(q[3], q[4])
						if prev_q.has(key):
							var d: Vector2i = q_now[key] - prev_q[key]
							if absi(d.x) < L.w * 2 and absi(d.y) < L.h * 2: # a wrap round the view is not a step
								worst = maxi(worst, maxi(absi(d.x), absi(d.y)))
				prev_q = q_now
			var limit := 5 if id == "radicalred" else 2
			ok("motion_motif_%s_%dx%d" % [id, view.x, view.y], motif <= 1, "%d px per frame" % motif)
			ok("motion_particles_%s_%dx%d" % [id, view.x, view.y], worst <= limit, "%d px per frame (limit %d)" % [worst, limit])
	# the cost of one frame's particle maths on this machine
	var big := _layer_of("firered", Vector2(1920, 1080))
	var t0 := Time.get_ticks_usec()
	var n := 0
	for f in 120:
		for e in big.th.emitters.size():
			for i in int(big.counts[e]):
				Backdrop.particle(big, e, i, f / 60.0)
				n += 1
	var ms := (Time.get_ticks_usec() - t0) / 1000.0 / 120.0
	print("BG cost_firered_1080p_particles_ms_per_frame=%.3f (%d particles)" % [ms, n / 120])
	ok("cost_particle_maths_is_small", ms < 3.0, "%.3f ms" % ms)


# Every look builds and goes through _draw at a desktop and a phone size, with its textures at the size asked
func _build_and_draw() -> void:
	for view in [Vector2(1280, 720), Vector2(844, 390)]:
		var b := Backdrop.new()
		b.size = view
		root.add_child(b)
		b.size = view
		for id in Themes.IDS:
			b.set_theme_id(id)
			b._process(1.0) # past a fade
			await process_frame
			await process_frame
			var L: Dictionary = b._layer
			ok("builds_%s_%dx%d" % [id, view.x, view.y], not L.is_empty() and L.id == id and L.w == ceili(b.size.x / Backdrop.PX) and L.h == ceili(b.size.y / Backdrop.PX)
				and L.ground.get_height() == L.h and L.veil.get_height() == L.h and L.tile.get_width() == L.tile_px.x, str(L.keys()))
		b.queue_free()
		await process_frame


func _modes() -> void:
	var b := Backdrop.new()
	root.add_child(b)
	b.size = Vector2(1280, 720)
	await process_frame
	ok("mode_default_is_animated_and_runs", b.mode() == "animated" and b.visible and b.is_processing())
	b.set_active(false)
	ok("the_game_hides_and_stops_it", not b.visible and not b.is_processing())
	b.set_active(true)
	ok("back_in_the_lobby_it_runs", b.visible and b.is_processing())
	b.set_covered(true)
	ok("an_opaque_screen_hides_and_stops_it", not b.visible and not b.is_processing())
	UiPrefs.set_value("background", "still")
	b.set_covered(false)
	ok("closing_the_screen_reads_the_setting", b.mode() == "still" and b.visible and not b.is_processing())
	UiPrefs.set_value("background", "off")
	b.refresh()
	ok("off_draws_a_flat_ground_and_does_not_run", b.mode() == "off" and b.visible and not b.is_processing())
	await process_frame
	UiPrefs.set_value("background", "animated")
	UiPrefs.set_value("reduce_motion", true)
	b.refresh()
	ok("reduce_motion_forces_still", b.mode() == "still" and not b.is_processing())
	UiPrefs.set_value("reduce_motion", false)
	UiPrefs.set_contrast("high")
	b.refresh()
	ok("high_contrast_forces_still", b.mode() == "still" and not b.is_processing())
	UiPrefs.set_value("background", "off")
	b.refresh()
	ok("off_stays_off_under_high_contrast", b.mode() == "off")
	UiPrefs.set_contrast("standard")
	UiPrefs.set_value("background", "animated")
	b.refresh()
	ok("animated_again", b.mode() == "animated" and b.is_processing())
	# a window out of focus, then back
	b.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	ok("an_unfocused_window_stops_it", not b.is_processing())
	b.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	ok("focus_back_runs_it", b.is_processing())
	# 60 s without input: it keeps its frame; input wakes it
	b._process(Backdrop.IDLE_STILL + 1.0)
	ok("idle_settles_on_the_frame", not b.is_processing())
	b._input(InputEventKey.new())
	ok("input_wakes_it", b.is_processing())
	# a look change fades (even in the still mode), then stops running
	UiPrefs.set_value("background", "still")
	b.refresh()
	b.set_theme_id("firered")
	b.set_theme_id("emerald")
	ok("a_look_change_fades_in_still_mode", b.is_processing() and b._fade_left > 0.0)
	await process_frame
	b._process(Backdrop.FADE_STILL + 0.05)
	ok("the_fade_ends_and_it_stops", b._fade_left == 0.0 and b._prev.is_empty() and not b.is_processing())
	b.queue_free()
	await process_frame
	UiPrefs.set_value("background", "animated")
