# SPDX-License-Identifier: GPL-3.0-or-later

# Portal UI checks, group "settings_words" (run by `node portal/check.mjs ui` with the other check_ui_*.gd files): the settings search
# answers the words a player types in their own language, also when the option's name uses another one ("streaming" for the OBS view,
# "dificultad" for the opponents' AI), and the option each word is about is among the hits.
extends "res://tests/ui/ui_base.gd"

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
]
const WORDS := {
	"en": "difficulty|sound|volume|full screen|controller|phone|vibration|distance|experience|money|buttons|voice|death|random|speed|shiny|font|colour",
	"es": "dificultad|sonido|volumen|pantalla completa|mando|móvil|vibración|distancia|experiencia|dinero|botones|voz|muerte|aleatorio|velocidad|shiny|letra|color",
	"fr": "difficulté|son|volume|plein écran|manette|téléphone|vibration|distance|expérience|argent|boutons|voix|mort|aléatoire|vitesse|shiny|police|couleur",
	"de": "Schwierigkeit|Ton|Lautstärke|Vollbild|Controller|Handy|Vibration|Abstand|Erfahrung|Geld|Tasten|Stimme|Tod|Zufall|Geschwindigkeit|schillernd|Schrift|Farbe",
	"it": "difficoltà|suono|volume|schermo intero|controller|telefono|vibrazione|distanza|esperienza|soldi|pulsanti|voce|morte|casuale|velocità|cromatico|carattere|colore",
	"pt": "dificuldade|som|volume|tela cheia|controle|celular|vibração|distância|experiência|dinheiro|botões|voz|morte|aleatório|velocidade|shiny|letra|cor",
	"pl": "trudność|dźwięk|głośność|pełny ekran|pad|telefon|wibracje|odległość|doświadczenie|pieniądze|przyciski|głos|śmierć|losowe|szybkość|shiny|czcionka|kolor",
	"tr": "zorluk|ses|ses düzeyi|tam ekran|oyun kolu|telefon|titreşim|mesafe|deneyim|para|düğmeler|sesli|ölüm|rastgele|hız|parlak|yazı|renk",
	"id": "kesulitan|suara|volume|layar penuh|kontroler|ponsel|getaran|jarak|pengalaman|uang|tombol|suara|mati|acak|kecepatan|shiny|huruf|warna",
	"ru": "сложность|звук|громкость|полный экран|геймпад|телефон|вибрация|расстояние|опыт|деньги|кнопки|голос|смерть|случайный|скорость|шайни|шрифт|цвет",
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
	finish_run()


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
