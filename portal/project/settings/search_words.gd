# SPDX-License-Identifier: GPL-3.0-or-later

# The words a player types in the settings search in their own language, and the search word of option_meta.gd each one stands for.
# The options' names are translated already; this covers the other everyday word for the same thing ("letra" for the UI size).
# An entry is "beginning=word": the beginning is written without accents and in small letters (settings_nav.gd plain), so one entry
# answers the plural and the other endings; one of three letters or fewer answers only itself ("ei" is not in "einfach"). ANY is read in
# every language.
extends RefCounted

const ANY := "twitch=stream youtube=stream streaming=stream streamer=stream xbox=controller playstation=controller joystick=stick bluetooth=controller nuzlocke=nuzlocke"
const WORDS := {
	"en": "hard=difficulty easy=difficulty mobile=phone letters=font brightness=contrast blind=contrast shake=vibration cash=money die=nuzlocke louder=loud",
	"es": "dific=difficulty facil=difficulty sonido=sound pantalla=screen mando=controller telefono=phone movil=phone vibra=vibration distancia=distance lejos=distance experiencia=experience dinero=money boton=touch voz=voice muerte=nuzlocke morir=nuzlocke aleatori=random azar=random velocidad=speed rapid=speed variocolor=shiny letra=font fuente=font color=colour brillo=contrast daltoni=contrast oscuro=dark directo=stream aviso=notice guardar=save imagen=picture huevo=egg curar=heal rival=enemy entrenador=enemy salir=quit silenci=silent logro=achievement combate=battle companer=partner repart=split contrasena=password animaci=animation",
	"fr": "diffic=difficulty facile=difficulty son=sound sons=sound ecran=screen manette=controller telephone=phone vibr=vibration distance=distance experience=experience argent=money bouton=touch voix=voice mort=nuzlocke aleatoire=random hasard=random vitesse=speed rapide=speed chromatique=shiny police=font lettre=font couleur=colour luminosite=contrast daltoni=contrast sombre=dark direct=stream avis=notice sauvegard=save image=picture oeuf=egg soin=heal soigner=heal rival=enemy dresseur=enemy quitter=quit muet=silent succes=achievement combat=battle partenaire=partner partag=split",
	"de": "schwierig=difficulty schwer=difficulty leicht=difficulty ton=sound tone=sound klang=sound bildschirm=screen handy=phone telefon=phone vibration=vibration abstand=distance entfernung=distance erfahrung=experience geld=money taste=touch knopf=touch stimme=voice sprach=voice tod=nuzlocke sterben=nuzlocke zufall=random zufallig=random geschwindigkeit=speed schnell=speed schillernd=shiny schrift=font buchstabe=font farbe=colour helligkeit=contrast farbenblind=contrast dunkel=dark hinweis=notice speicher=save bild=picture ei=egg eier=egg heilen=heal gegner=enemy trainer=enemy beenden=quit stumm=silent erfolg=achievement kampf=battle partner=partner teilen=split passwort=password",
	"it": "diffic=difficulty facile=difficulty suono=sound audio=sound schermo=screen telefono=phone cellulare=phone vibra=vibration distanza=distance lontan=distance esperienza=experience soldi=money denaro=money pulsant=touch tast=touch voce=voice morte=nuzlocke casual=random caso=random velocita=speed veloce=speed cromatico=shiny caratter=font letter=font color=colour luminosita=contrast daltoni=contrast scuro=dark diretta=stream avvis=notice salva=save immagine=picture uovo=egg uova=egg curare=heal rivale=enemy allenatore=enemy uscire=quit muto=silent obiettiv=achievement lotta=battle compagno=partner divid=split",
	"pt": "dific=difficulty facil=difficulty som=sound sons=sound tela=screen controle=controller comando=controller celular=phone telefone=phone telemovel=phone vibra=vibration distancia=distance longe=distance experiencia=experience dinheiro=money bota=touch boto=touch voz=voice morte=nuzlocke morrer=nuzlocke aleatori=random acaso=random velocidade=speed rapid=speed brilhante=shiny letra=font fonte=font cor=colour cores=colour brilho=contrast daltoni=contrast escuro=dark aviso=notice salvar=save guardar=save imagem=picture ovo=egg curar=heal rival=enemy treinador=enemy sair=quit mudo=silent silenci=silent conquista=achievement batalha=battle parceir=partner dividi=split senha=password",
	"pl": "trudn=difficulty latw=difficulty dzwiek=sound glosn=loud ekran=screen kontroler=controller telefon=phone komork=phone wibracj=vibration odleglosc=distance dystans=distance doswiadczen=experience pieniadz=money kasa=money przycisk=touch glos=voice smierc=nuzlocke losow=random szybk=speed predkosc=speed czcionk=font litery=font kolor=colour jasnosc=contrast daltoni=contrast ciemn=dark transmisj=stream powiadom=notice zapis=save obraz=picture jajk=egg leczen=heal rywal=enemy trener=enemy wyjsc=quit wycisz=silent osiagnie=achievement walk=battle partner=partner podzial=split haslo=password",
	"tr": "zorluk=difficulty zor=difficulty kolay=difficulty ses=sound sesli=voice ekran=screen kol=controller kolu=controller oyun=game telefon=phone titresim=vibration mesafe=distance uzak=distance deneyim=experience tecrube=experience para=money dugme=touch tus=touch konusma=voice olum=nuzlocke rastgele=random hiz=speed hizi=speed hizli=speed parlak=shiny yazi=font harf=font renk=colour parlaklik=contrast koyu=dark karanlik=dark yayin=stream bildirim=notice kayit=save resim=picture goruntu=picture yumurta=egg iyiles=heal rakip=enemy egitmen=enemy cikis=quit sessiz=silent basari=achievement savas=battle partner=partner paylas=split sifre=password",
	"id": "kesulitan=difficulty sulit=difficulty susah=difficulty mudah=difficulty suara=sound layar=screen kontroler=controller stik=controller ponsel=phone hp=phone getar=vibration jarak=distance jauh=distance pengalaman=experience uang=money tombol=touch mati=nuzlocke kematian=nuzlocke acak=random kecepatan=speed cepat=speed huruf=font tulisan=font warna=colour kecerahan=contrast buta=contrast gelap=dark siaran=stream pemberitahuan=notice notifikasi=notice simpan=save gambar=picture telur=egg sembuh=heal lawan=enemy musuh=enemy pelatih=enemy keluar=quit senyap=silent bisu=silent pencapaian=achievement pertarungan=battle rekan=partner bagi=split sandi=password",
	"ru": "сложн=difficulty легк=difficulty звук=sound громк=loud экран=screen геймпад=controller джойстик=controller контроллер=controller телефон=phone вибрац=vibration расстоян=distance дистанц=distance далеко=distance опыт=experience деньг=money денег=money кнопк=touch голос=voice смерт=nuzlocke случайн=random рандом=random скорост=speed быстр=speed шайни=shiny сияющ=shiny шрифт=font букв=font цвет=colour яркост=contrast дальтон=contrast темн=dark трансляц=stream стрим=stream уведомлен=notice сохран=save картинк=picture изображен=picture яйц=egg лечен=heal соперник=enemy тренер=enemy выход=quit выйти=quit тишин=silent достижен=achievement бой=battle битв=battle напарник=partner делит=split пароль=password",
}

static var _read := {} # language -> [[beginning, word], ...]


# The search words a typed word stands for in this language. From four letters on, the start of an entry is enough while the player types.
static func of(code: String, typed: String) -> PackedStringArray:
	if not _read.has(code):
		var rows: Array = []
		for e in ("%s %s" % [ANY, WORDS.get(code, "")]).split(" ", false):
			rows.append(e.split("="))
		_read[code] = rows
	var out: PackedStringArray = []
	for r in _read[code]:
		if (typed == r[0] or (r[0].length() > 3 and typed.begins_with(r[0])) or (typed.length() >= 4 and r[0].begins_with(typed))) and not out.has(r[1]):
			out.append(r[1])
	return out
