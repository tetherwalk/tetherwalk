# SPDX-License-Identifier: GPL-3.0-or-later

## The generation 3 move table (id 1-354: English name and type index) for the reserve command card. The beaten fighter's game sends
## only move ids and PP in `bc`, so the portal resolves the names and types itself. Names are the games' own nouns and stay English; the type
## index is the games' (0 Normal, 1 Fighting, 2 Flying, 3 Poison, 4 Ground, 5 Rock, 6 Bug, 7 Ghost, 8 Steel, 9 ???, 10 Fire, 11 Water,
## 12 Grass, 13 Electric, 14 Psychic, 15 Ice, 16 Dragon, 17 Dark). An id beyond the table (a hack's own move) has no name and no type.
extends RefCounted

const Lang := preload("res://lang.gd")

const COUNT := 354
const RAW: Array[String] = [
	"Pound:0;Karate Chop:1;DoubleSlap:0;Comet Punch:0;Mega Punch:0;Pay Day:0;",
	"Fire Punch:10;Ice Punch:15;ThunderPunch:13;Scratch:0;ViceGrip:0;Guillotine:0;",
	"Razor Wind:0;Swords Dance:0;Cut:0;Gust:2;Wing Attack:2;Whirlwind:0;",
	"Fly:2;Bind:0;Slam:0;Vine Whip:12;Stomp:0;Double Kick:1;",
	"Mega Kick:0;Jump Kick:1;Rolling Kick:1;Sand-Attack:4;Headbutt:0;Horn Attack:0;",
	"Fury Attack:0;Horn Drill:0;Tackle:0;Body Slam:0;Wrap:0;Take Down:0;",
	"Thrash:0;Double-Edge:0;Tail Whip:0;Poison Sting:3;Twineedle:6;Pin Missile:6;",
	"Leer:0;Bite:17;Growl:0;Roar:0;Sing:0;Supersonic:0;",
	"SonicBoom:0;Disable:0;Acid:3;Ember:10;Flamethrower:10;Mist:15;",
	"Water Gun:11;Hydro Pump:11;Surf:11;Ice Beam:15;Blizzard:15;Psybeam:14;",
	"BubbleBeam:11;Aurora Beam:15;Hyper Beam:0;Peck:2;Drill Peck:2;Submission:1;",
	"Low Kick:1;Counter:1;Seismic Toss:1;Strength:0;Absorb:12;Mega Drain:12;",
	"Leech Seed:12;Growth:0;Razor Leaf:12;SolarBeam:12;PoisonPowder:3;Stun Spore:12;",
	"Sleep Powder:12;Petal Dance:12;String Shot:6;Dragon Rage:16;Fire Spin:10;ThunderShock:13;",
	"Thunderbolt:13;Thunder Wave:13;Thunder:13;Rock Throw:5;Earthquake:4;Fissure:4;",
	"Dig:4;Toxic:3;Confusion:14;Psychic:14;Hypnosis:14;Meditate:14;",
	"Agility:14;Quick Attack:0;Rage:0;Teleport:14;Night Shade:7;Mimic:0;",
	"Screech:0;Double Team:0;Recover:0;Harden:0;Minimize:0;SmokeScreen:0;",
	"Confuse Ray:7;Withdraw:11;Defense Curl:0;Barrier:14;Light Screen:14;Haze:15;",
	"Reflect:14;Focus Energy:0;Bide:0;Metronome:0;Mirror Move:2;Selfdestruct:0;",
	"Egg Bomb:0;Lick:7;Smog:3;Sludge:3;Bone Club:4;Fire Blast:10;",
	"Waterfall:11;Clamp:11;Swift:0;Skull Bash:0;Spike Cannon:0;Constrict:0;",
	"Amnesia:14;Kinesis:14;Softboiled:0;Hi Jump Kick:1;Glare:0;Dream Eater:14;",
	"Poison Gas:3;Barrage:0;Leech Life:6;Lovely Kiss:0;Sky Attack:2;Transform:0;",
	"Bubble:11;Dizzy Punch:0;Spore:12;Flash:0;Psywave:14;Splash:0;",
	"Acid Armor:3;Crabhammer:11;Explosion:0;Fury Swipes:0;Bonemerang:4;Rest:14;",
	"Rock Slide:5;Hyper Fang:0;Sharpen:0;Conversion:0;Tri Attack:0;Super Fang:0;",
	"Slash:0;Substitute:0;Struggle:0;Sketch:0;Triple Kick:1;Thief:17;",
	"Spider Web:6;Mind Reader:0;Nightmare:7;Flame Wheel:10;Snore:0;Curse:9;",
	"Flail:0;Conversion 2:0;Aeroblast:2;Cotton Spore:12;Reversal:1;Spite:7;",
	"Powder Snow:15;Protect:0;Mach Punch:1;Scary Face:0;Faint Attack:17;Sweet Kiss:0;",
	"Belly Drum:0;Sludge Bomb:3;Mud-Slap:4;Octazooka:11;Spikes:4;Zap Cannon:13;",
	"Foresight:0;Destiny Bond:7;Perish Song:0;Icy Wind:15;Detect:1;Bone Rush:4;",
	"Lock-On:0;Outrage:16;Sandstorm:5;Giga Drain:12;Endure:0;Charm:0;",
	"Rollout:5;False Swipe:0;Swagger:0;Milk Drink:0;Spark:13;Fury Cutter:6;",
	"Steel Wing:8;Mean Look:0;Attract:0;Sleep Talk:0;Heal Bell:0;Return:0;",
	"Present:0;Frustration:0;Safeguard:0;Pain Split:0;Sacred Fire:10;Magnitude:4;",
	"DynamicPunch:1;Megahorn:6;DragonBreath:16;Baton Pass:0;Encore:0;Pursuit:17;",
	"Rapid Spin:0;Sweet Scent:0;Iron Tail:8;Metal Claw:8;Vital Throw:1;Morning Sun:0;",
	"Synthesis:12;Moonlight:0;Hidden Power:0;Cross Chop:1;Twister:16;Rain Dance:11;",
	"Sunny Day:10;Crunch:17;Mirror Coat:14;Psych Up:0;ExtremeSpeed:0;AncientPower:5;",
	"Shadow Ball:7;Future Sight:14;Rock Smash:1;Whirlpool:11;Beat Up:17;Fake Out:0;",
	"Uproar:0;Stockpile:0;Spit Up:0;Swallow:0;Heat Wave:10;Hail:15;",
	"Torment:17;Flatter:17;Will-O-Wisp:10;Memento:17;Facade:0;Focus Punch:1;",
	"SmellingSalt:0;Follow Me:0;Nature Power:0;Charge:13;Taunt:17;Helping Hand:0;",
	"Trick:14;Role Play:14;Wish:0;Assist:0;Ingrain:12;Superpower:1;",
	"Magic Coat:14;Recycle:0;Revenge:1;Brick Break:1;Yawn:0;Knock Off:17;",
	"Endeavor:0;Eruption:10;Skill Swap:14;Imprison:14;Refresh:0;Grudge:7;",
	"Snatch:17;Secret Power:0;Dive:11;Arm Thrust:1;Camouflage:0;Tail Glow:6;",
	"Luster Purge:14;Mist Ball:14;FeatherDance:2;Teeter Dance:0;Blaze Kick:10;Mud Sport:4;",
	"Ice Ball:15;Needle Arm:12;Slack Off:0;Hyper Voice:0;Poison Fang:3;Crush Claw:0;",
	"Blast Burn:10;Hydro Cannon:11;Meteor Mash:8;Astonish:7;Weather Ball:0;Aromatherapy:12;",
	"Fake Tears:17;Air Cutter:2;Overheat:10;Odor Sleuth:0;Rock Tomb:5;Silver Wind:6;",
	"Metal Sound:8;GrassWhistle:12;Tickle:0;Cosmic Power:14;Water Spout:11;Signal Beam:6;",
	"Shadow Punch:7;Extrasensory:14;Sky Uppercut:1;Sand Tomb:4;Sheer Cold:15;Muddy Water:11;",
	"Bullet Seed:12;Aerial Ace:2;Icicle Spear:15;Iron Defense:8;Block:0;Howl:0;",
	"Dragon Claw:16;Frenzy Plant:12;Bulk Up:1;Bounce:2;Mud Shot:4;Poison Tail:3;",
	"Covet:0;Volt Tackle:13;Magical Leaf:12;Water Sport:11;Calm Mind:14;Leaf Blade:12;",
	"Dragon Dance:16;Rock Blast:5;Shock Wave:13;Water Pulse:11;Doom Desire:8;Psycho Boost:14",
]

static var _table: Array = []


static func _load() -> void:
	if not _table.is_empty():
		return
	_table.append(["", -1])
	for e: String in "".join(RAW).split(";", false):
		var i := e.rfind(":")
		_table.append([e.substr(0, i), int(e.substr(i + 1))])


## The move's name: the table's, or "Move 400" for an id the table lacks
static func name_of(id: int) -> String:
	_load()
	if id >= 1 and id < _table.size():
		return _table[id][0]
	return Lang.t("Move %d") % id


## The type index of a move, -1 when unknown
static func type_of(id: int) -> int:
	_load()
	if id >= 1 and id < _table.size():
		return _table[id][1]
	return -1


## The translated type word of an index, "" when unknown
static func type_word(t: int) -> String:
	var words: Array = [Lang.t("Normal"), Lang.t("Fighting"), Lang.t("Flying"), Lang.t("Poison"), Lang.t("Ground"), Lang.t("Rock"), Lang.t("Bug"), Lang.t("Ghost"), Lang.t("Steel"), "???", Lang.t("Fire"), Lang.t("Water"), Lang.t("Grass"), Lang.t("Electric"), Lang.t("Psychic"), Lang.t("Ice"), Lang.t("Dragon"), Lang.t("Dark")]
	return words[t] if t >= 0 and t < words.size() else ""

## The name of a battle item the reserve's bag lists (lua/lib/reserve.lua ITEM_LIST), translated; "Item 99" for an id outside it
static func item_name(id: int) -> String:
	match id:
		13:
			return Lang.t("Potion")
		22:
			return Lang.t("Super Potion")
		21:
			return Lang.t("Hyper Potion")
		20:
			return Lang.t("Max Potion")
		19:
			return Lang.t("Full Restore")
		26:
			return Lang.t("Fresh Water")
		27:
			return Lang.t("Soda Pop")
		28:
			return Lang.t("Lemonade")
		29:
			return Lang.t("Moomoo Milk")
		14:
			return Lang.t("Antidote")
		15:
			return Lang.t("Burn Heal")
		16:
			return Lang.t("Ice Heal")
		17:
			return Lang.t("Awakening")
		18:
			return Lang.t("Parlyz Heal")
		23:
			return Lang.t("Full Heal")
		24:
			return Lang.t("Revive")
		25:
			return Lang.t("Max Revive")
		75:
			return Lang.t("X Attack")
		76:
			return Lang.t("X Defend")
		77:
			return Lang.t("X Speed")
		78:
			return Lang.t("X Accuracy")
		79:
			return Lang.t("X Special")
		74:
			return Lang.t("Dire Hit")
		73:
			return Lang.t("Guard Spec")
	return Lang.t("Item %d") % id
