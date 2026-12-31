# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "settings_words" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files): the settings search
# answers the words a player types in their own language, also when the option's name uses another one ("streaming" for the OBS view,
# "dificultad" for the opponents' AI), and the option each word is about is among the hits.
extends "res://tests/ui/ui_base.gd"

const OptionMeta := preload("res://option_meta.gd")

# what the player wants -> the hits that answer it (one is enough); the words follow the same order in every language
const WANTED := [
	["difficulty", ["trainer_ai", "ai_level", "level_scale"]],
	["sound", ["sound/volume_game", "sound/on", "sound/volume_ui"]],
	["volume", ["sound/volume_game", "sound/volume"]],
	["full screen", ["sound/fullscreen"]],
	["controller", ["phone/controller", "pad/layout"]],
	["phone", ["phone/add"]],
	["vibration", ["touch/haptic_ms", "touch/haptic"]],
	["distance", ["leash_tiles", "together_tiles"]],
	["experience", ["exp_share", "exp_mult", "exp"]],
	["money", ["money_mult"]],
	["buttons", ["touch/style", "pad/layout", "touch/menu_back"]],
	["voice", ["sound/volume_voice"]],
	["death", ["permadeath"]],
	["random", ["rnd_wild"]],
	["speed", ["own_text_speed"]],
	["shiny", ["shiny"]],
	["letters", ["ui/text_scale"]],
	["colours", ["ui/theme", "touch/color", "overlay/palette"]],
	["fast forward", ["extras/fast_forward"]],
	["skin", ["own_skin"]],
	["run", ["own_autorun"]],
	["starters", ["rnd_starters"]],
	["online", ["ui/online_rooms"]],
	["lose", ["wipe"]],
	["double", ["wild_pairs", "per_player"]],
	["team", ["extras/party_hp"]],
	["catch", ["catch_mult", "capture"]],
	["evolve", ["trade_evo"]],
	["cheats", ["rare_candies", "money"]],
	["emotes", ["extras/signals"]],
	["record", ["video/clips"]],
	["arrow", ["partner/arrow"]],
	["shop", ["shop_price"]],
	["wait", ["free_mode"]],
	["watch", ["own_watchable"]],
]
const WORDS := {
	"en": "difficulty|sound|volume|full screen|controller|phone|vibration|distance|experience|money|buttons|voice|death|random|speed|shiny|font|colour|turbo|skin|run|starters|online|lose|double|team|catch|evolve|cheats|emotes|record|arrow|shop|wait|watch",
	"es": "dificultad|sonido|volumen|pantalla completa|mando|móvil|vibración|distancia|experiencia|dinero|botones|voz|muerte|aleatorio|velocidad|shiny|letra|color|acelerar|piel|correr|iniciales|internet|perder|dobles|equipo|capturar|evolucionar|trucos|gestos|grabar|flecha|tienda|esperar|espectador",
	"fr": "difficulté|son|volume|plein écran|manette|téléphone|vibration|distance|expérience|argent|boutons|voix|mort|aléatoire|vitesse|shiny|police|couleur|accélérer|peau|courir|starters|internet|perdre|double|équipe|capturer|évoluer|triche|emotes|enregistrer|flèche|boutique|attendre|regarder",
	"de": "Schwierigkeit|Ton|Lautstärke|Vollbild|Controller|Handy|Vibration|Abstand|Erfahrung|Geld|Tasten|Stimme|Tod|Zufall|Geschwindigkeit|schillernd|Schrift|Farbe|Zeitraffer|Haut|rennen|Starter|online|verlieren|Doppelkampf|Team|fangen|entwickeln|Cheats|Emotes|aufnehmen|Pfeil|Laden|warten|zuschauen",
	"it": "difficoltà|suono|volume|schermo intero|controller|telefono|vibrazione|distanza|esperienza|soldi|pulsanti|voce|morte|casuale|velocità|cromatico|carattere|colore|accelerare|pelle|correre|starter|online|perdere|doppia|squadra|catturare|evolvere|trucchi|emote|registrare|freccia|negozio|aspettare|guardare",
	"pt": "dificuldade|som|volume|tela cheia|controle|celular|vibração|distância|experiência|dinheiro|botões|voz|morte|aleatório|velocidade|shiny|letra|cor|acelerar|pele|correr|iniciais|online|perder|duplas|equipe|capturar|evoluir|trapaça|emotes|gravar|seta|loja|esperar|assistir",
	"pl": "trudność|dźwięk|głośność|pełny ekran|pad|telefon|wibracje|odległość|doświadczenie|pieniądze|przyciski|głos|śmierć|losowe|szybkość|shiny|czcionka|kolor|przyspieszenie|skóra|bieganie|startery|online|przegrana|podwójne|drużyna|łapanie|ewolucja|kody|emotki|nagrywanie|strzałka|sklep|czekać|oglądać",
	"tr": "zorluk|ses|ses düzeyi|tam ekran|oyun kolu|telefon|titreşim|mesafe|deneyim|para|düğmeler|sesli|ölüm|rastgele|hız|parlak|yazı|renk|hızlandırma|ten|koşma|başlangıç|çevrimiçi|kaybetmek|çiftli|takım|yakalama|evrim|hile|ifade|kaydetmek|ok|mağaza|beklemek|izlemek",
	"id": "kesulitan|suara|volume|layar penuh|kontroler|ponsel|getaran|jarak|pengalaman|uang|tombol|suara|mati|acak|kecepatan|shiny|huruf|warna|percepat|kulit|lari|starter|online|kalah|ganda|tim|tangkap|evolusi|curang|emote|rekam|panah|toko|tunggu|tonton",
	"ru": "сложность|звук|громкость|полный экран|геймпад|телефон|вибрация|расстояние|опыт|деньги|кнопки|голос|смерть|случайный|скорость|шайни|шрифт|цвет|ускорение|кожа|бег|стартовый|онлайн|проиграть|двойной|команда|поймать|эволюция|читы|эмоции|запись|стрелка|магазин|ждать|смотреть",
	"ko": "난이도|소리|음량|전체 화면|컨트롤러|휴대폰|진동|거리|경험치|돈|버튼|음성|죽음|랜덤|속도|이로치|글꼴|색상|배속|스킨|달리기|스타팅|온라인|패배|더블|파티|포획|진화|치트|이모티콘|녹화|화살표|상점|대기|관전",
}


func _initialize() -> void:
	if not start_run():
		return
	await process_frame
	var lang_was := Lang.code
	for code: String in WORDS:
		OS.set_environment("COOP_PORTAL_LANG", code)
		Lang.set_code(code)
		await words_of(code)
	OS.set_environment("COOP_PORTAL_LANG", "en")
	Lang.set_code(lang_was)
	await lobby_search()
	ok("every_option_has_search_words", OptionMeta.META.keys().all(func(k): return OptionMeta.keywords_of(k) != ""),
		str(OptionMeta.META.keys().filter(func(k): return OptionMeta.keywords_of(k) == "")))
	finish_run()


# Settings opened from the home screen, with no save file chosen: a rule is found and leads to the list of save files, the player's own
# options come first, and two options with the same name say their page
func lobby_search() -> void:
	var pv := probe_view(Vector2(1366, 768))
	var main = load("res://main.tscn").instantiate()
	pv[1].add_child(main)
	await settle_layout()
	main._open_settings()
	await settle_layout()
	var s: Node = settings_screen_of(main)
	s.set_level("advanced")
	ok("lobby_opens_on_the_players_own_options", s.page_buttons.get_child(s.tabs.current_tab).name == s.PAGE_MYGAME and s.rows.has("own_text_speed"))
	var titles: Array = s.secs.values().filter(func(x): return x.header.is_visible_in_tree()).map(func(x): return x.header.text)
	ok("the_section_titles_are_whole", titles.size() == 2 and titles[0].begins_with(Lang.t("Text, battles and looks"))
		and titles[1].begins_with(Lang.t("Moving around")), str(titles))
	var hits := func(word: String) -> Dictionary:
		s.search_field.text = word
		s.search_field.text_changed.emit(word)
		var out := {}
		for b in s.tabs.get_child(s.search_page).get_child(0).get_children():
			out[str(b.name)] = b
		return out
	var got: Dictionary = hits.call("nuzlocke")
	ok("lobby_finds_the_rules", got.has("hit_permadeath") and got.hit_permadeath.text.ends_with(Lang.t("Rules of a save file")), str(got.keys().slice(0, 6)))
	got = hits.call("style")
	ok("same_names_say_their_page", got.has("hit_touch_style") and got.has("hit_overlay_style") and got.hit_touch_style.text != got.hit_overlay_style.text,
		str(got.values().map(func(b): return b.text)))
	got = hits.call("new game") # in the header of the rules, which is not drawn while another category is open
	ok("lobby_finds_the_starting_settings", got.has("hit_ui_default_profile"), str(got.keys().slice(0, 6)))
	if got.has("hit_ui_default_profile"):
		got.hit_ui_default_profile.pressed.emit()
		await settle_layout()
		var at: Control = s.get_viewport().gui_get_focus_owner()
		ok("it_leads_to_the_starting_settings", s.page_buttons.get_child(s.tabs.current_tab).name == Settings.PAGE_COMMON and at is OptionButton
			and at.name != "save_pick" and s.rules_head.is_ancestor_of(at), str(at))
	got = hits.call("nuzlocke")
	if got.has("hit_permadeath"):
		got.hit_permadeath.pressed.emit()
		await settle_layout()
		ok("a_rule_leads_to_the_save_files", s.page_buttons.get_child(s.tabs.current_tab).name == Settings.PAGE_COMMON and s.query == "")
	pv[0].queue_free()
	await process_frame


func words_of(code: String) -> void:
	var pv := probe_view(Vector2(1366, 768))
	var main = load("res://main.tscn").instantiate()
	pv[1].add_child(main)
	await settle_layout()
	main._open_slot_settings()
	await settle_layout()
	var s: Node = settings_screen_of(main)
	if s == null:
		ok(code + "_opens", false)
		pv[0].queue_free()
		return
	s.set_level("advanced")
	var list: PackedStringArray = WORDS[code].split("|")
	ok(code + "_has_every_word", list.size() == WANTED.size(), str(list.size()))
	for i in list.size():
		s.search_field.text = list[i]
		s.search_field.text_changed.emit(list[i])
		var hits: Array = s.tabs.get_child(s.search_page).get_child(0).get_children().map(func(c): return str(c.name).trim_prefix("hit_"))
		var found: bool = WANTED[i][1].any(func(k): return k.replace("/", "_") in hits)
		ok("%s_%s" % [code, WANTED[i][0].replace(" ", "_")], found, "%s: %s" % [list[i], str(hits.slice(0, 6))])
	var boxes := WANTED.map(func(w): return w[0]).find("starters")
	if boxes >= 0 and boxes < list.size(): # the word for the starters also finds the three boxes that choose them
		s.search_field.text = list[boxes]
		s.search_field.text_changed.emit(list[boxes])
		var names: Array = s.tabs.get_child(s.search_page).get_child(0).get_children().map(func(c): return str(c.name).trim_prefix("hit_"))
		ok(code + "_starter_boxes", ["starter_1", "starter_2", "starter_3"].all(func(k): return k in names), "%s: %s" % [list[boxes], str(names)])
	if code == "es": # a word no name, keyword or synonym has is looked for in the descriptions
		s.search_field.text = "hierba"
		s.search_field.text_changed.emit("hierba")
		var hits: Array = s.tabs.get_child(s.search_page).get_child(0).get_children().map(func(c): return str(c.name))
		ok("es_word_of_a_description", not hits.is_empty() and not ("no_match" in hits), str(hits.slice(0, 6)))
		s.search_field.text = "einfach"
		s.search_field.text_changed.emit("einfach")
		ok("es_nonsense_still_says_so", s.find_child("no_match", true, false) != null)
	s.search_field.text = ""
	s.search_field.text_changed.emit("")
	pv[0].queue_free()
	await process_frame
