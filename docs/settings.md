# Settings reference

Every option of the app, with the name the app shows. Nothing has to be set up: by default the game is the original story,
played together, and challenges, harder difficulty levels, conveniences and cheats are off.

**Where to look.** In the app, open Settings and use the search field. Here, pick a part below:

- [Before you read](#before-you-read)
- [Rules: Common settings](#rules-common-settings): [story](#a-story-and-progress), [pair battles](#b-pair-battles),
  [wild Pokémon](#c-wild-pokémon-and-captures), [EXP](#d-exp-and-levels), [money](#e-money-and-rewards),
  [items and trades](#f-items-gifts-and-trades), [Pokédex](#g-pokédex-and-information), [difficulty](#h-difficulty),
  [quality of life](#i-quality-of-life), [challenges](#j-challenges), [Final Duel](#k-final-duel), [randomizer](#l-randomizer)
- [Rules: Convenience and Cheats](#rules-convenience-and-cheats)
- [Profiles](#profiles)
- [My game](#my-game), [General](#general), [Controls](#controls), [Picture and sound](#picture-and-sound),
  [On screen](#on-screen), [Streaming](#streaming-obs-view), [Network](#network)
- [Games and modified games](#games-and-modified-games)
- [Limits of the engine](#limits-of-the-engine), [Relay server settings](#relay-server-settings)

## Before you read

- **Whose option is it.** Options under Rules belong to one save file. Player 1, the room's host, owns them for both players;
  Player 2 sees the host's values and can ask for a change, which the host accepts or rejects in the Menu. Options marked
  "Yours" change only your own game. Everything outside Rules belongs to this device.
  If Player 1's connection drops, the room's values stay in force until Player 1 is back; your own apply again only once
  Player 1 or you leave the room.
- **Changing mid-game.** Options change while you play, except as marked: "Locked" (once a game has started, changing it needs
  your partner's yes and marks the save as modified) and "Start" (fixed once the game has started).
- **"Two"** marks an option that needs a partner: a game played alone does not list it.
- A game that cannot honour an option keeps it visible with a **Why?** button, and runs with the default
  (see [Games](#games-and-modified-games)).
- The **Default** button of an option puts it back; **Reset this page** asks first.

## Rules: Common settings

### A. Story and progress

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Player 2's gender | `siblings` | Each their own | Each their own (`mixed`): every player is the boy or girl they chose in the intro. Same (`same`): Player 2 takes Player 1's gender. Player 1 decides. |
| Story | `free_mode` | Together | Together: the story needs both players. Individual: it does not wait for your partner. Two. |
| Text boxes of a shared scene | `dialogue` | Wait for both | Either player skips, or a box advances once both have pressed. Two. |
| When your answers differ | `answer_conflict` | Must match | Both are asked again until the answers match, or the host's answer counts. Two. |
| Together at a story moment | `story_follow` | Either goes on | The partner's game follows at once, or is asked first. Two. |
| "Together" radius | `together_tiles` | 6 tiles | 0 to 12: how close counts as being together. Two. |
| Tether | `leash_tiles` | 0 (off) | 0 to 12: the farthest you can walk from your partner. Two. |
| Tether shape | `leash_shape` | Radius | Radius, or screen box (your partner stays on Player 1's screen). Two. |

### B. Pair battles

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Friendly fire | `friendly_fire` | On | Earthquake, Explosion and the like hit your partner too. |
| Pokémon per player in a pair battle | `per_player` | 3 | 1 to 3. Two. |
| Last Pokémon turn by turn | `last_mon_turns` | Off | When each side is down to its last Pokémon, turns are taken one at a time. |

### C. Wild Pokémon and captures

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Capture with two wild Pokémon | `capture` | Free | Free: throw at either one. 4th-generation rule: no throw while two are standing. Two. |
| Second catch | `second_catch` | Off | When one player catches a wild Pokémon and the other one still stands, the other player meets it alone right after. With "One encounter per area" that is the other player's own encounter of the area, and with Soul Link the two are linked if both are caught (if the second one is not, the area fails for the pair). No effect with the 4th-generation capture rule. Both players need a version that has it. Two. |
| Running from a wild pair battle | `pair_flee` | Either player | Either player running ends it for both, or both must choose Run. |
| Wild encounters met together that become a 2v2 | `wild_pairs` | 100% | 0 to 100%. Two. |
| Shiny odds of wild Pokémon | `shiny` | 1/8192 | 1/8192 (original), 1/4096 or 1/1365. |
| Wild encounter frequency | `encounter_rate` | 100% | 25 to 300%. |
| Every wild Pokémon of an area equally likely | `wild_even` | Off | Rare ones appear as often as common ones. |
| Catch rate | `catch_mult` | 100% | 100 to 200%. |
| Hardest Pokémon to catch | `catch_min` | Off | Off: the game's own rates. 90: no Pokémon has a catch rate under 90 (easier). 150: under 150 (much easier). 255: every Pokémon has the highest rate the game knows; a ball can still fail. Applied after Catch rate. Radical Red: offered only with the mod's settings instead of the hack's. |
| Wild Pokémon level | `wild_level` | 0 | -5 to +10 levels. |
| Wild levels scaled to the party | `wild_scaled` | Off | Off, to your party's average level, or to its highest. |

### D. EXP and levels

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Experience | `exp` | Original | Original: split among participants. Half: 50/50 between players first. Two. |
| Exp. Share | `exp_share` | Held item | Held item as in the game, no Exp. Share, or the whole party. |
| EXP multiplier | `exp_mult` | 100% | 25 to 200%. |
| Level cap | `level_cap` | Off | Caps levels at the next leader's strongest Pokémon (the Champion's with 8 badges). |
| Level cap margin | `level_cap_margin` | 0 | -5 to +5 levels over or under the cap. |
| At the level cap | `level_cap_effect` | EXP x0.5 | EXP x0.5, x0.25, or none. |
| EXP in pair battles | `exp_pair` | 175% | 100 to 200%. Two. |
| Player 1's EXP | `exp_p1` | 100% | 50 to 200%. Two. |
| Player 2's EXP | `exp_p2` | 100% | 50 to 200%. Two. |
| Effort values (EVs) | `evs` | Original | Original, none or double. |
| Evolutions by trade | `trade_evo` | Trade only | Only by trading, or also by level or item. |
| x1.5 EXP for traded Pokémon | `traded_bonus` | On | The game's own bonus. |

### E. Money and rewards

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Prize money | `money_mult` | 100% | 50 to 200% of what trainers pay. |
| Money lost when a pair battle is lost | `money_loss` | 50% | 0 to 100% of what the original takes (which is half your money). Two. |
| Shop prices | `shop_price` | 100% | 50 to 200%. |
| Player 1's share of the prize money | `prize_split` | 50% | 0 to 100%. Two. |

### F. Items, gifts and trades

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Unique legendaries | `legendaries` | Each player | Each player can catch their own, or only the thrower and the encounter closes for both. Two. |
| TMs are not used up | `tm_reusable` | Off | As in later games. |
| HM moves can be forgotten | `hm_forget` | Off | No Move Deleter needed. |
| Use HMs from the bag | `hm_bag` | Off | No Pokémon has to learn them. |
| Both bikes at once | `both_bikes` | Off | Emerald only: the other games have one bike. |
| Leader TMs reach both | `leader_tm_late` | Off | A Gym Leader's TM also goes to a friend who was somewhere else or joined later. TMs missed before it was on are not given back. In Radical Red, only while both are connected. Both players need a version that has it. Two. |
| Trades with the partner | `trades` | Pokémon and items | Both, items only, Pokémon only, or off. Two. |
| Held items come back after a battle | `held_restore` | Off | Used or stolen held items return. |

### G. Pokédex and information

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Pokédex "seen" | `seen` | Whoever sees it | Shared: what either player sees, both have. Two. |
| National Pokédex from the start | `national_dex` | Off | The randomizer turns it on by itself when wild Pokémon, starters (random or chosen), evolutions, trades or gift Pokémon are random. |

### H. Difficulty

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Bag items in pair battles | `items` | Allowed | Every pair battle, or only against wild Pokémon. |
| Trainer Pokémon level | `trainer_level` | 0 | -10 to +10 levels. |
| Trainer levels scaled to the party | `level_scale` | Off | Off, to your party's average level, or to its highest. |
| Opponent AI | `trainer_ai` | Original | Each trainer's own, every trainer as a good one, or random moves. |
| Battle style | `battle_style` | Options menu | Each player's own Shift or Set, or Set for both. |
| One-hit KO clause | `clause_ohko` | Off | No one-hit KO moves. |
| Evasion clause | `clause_evasion` | Off | No evasion moves. |
| Opponent level | `ai_level` | Original | Very Easy, Easy, Original, Hard, Extreme or Custom (one per trainer group, below). Locked. |
| Opponent level: Route trainers | `ai_cat_route` | Original | With Custom. Locked. |
| Opponent level: Gym trainers | `ai_cat_gym` | Original | With Custom. Locked. |
| Opponent level: Gym Leaders | `ai_cat_leader` | Original | With Custom. Locked. |
| Opponent level: Rival | `ai_cat_rival` | Original | With Custom. Locked. |
| Opponent level: Villain team | `ai_cat_evil` | Original | With Custom. Locked. |
| Opponent level: Elite Four and Champion | `ai_cat_elite` | Original | With Custom. Locked. |
| Opponent level: Post-game and rematches | `ai_cat_post` | Original | With Custom. Locked. |
| Extreme+ in pair battles | `ai_plus` | On | On Extreme, the two trainers plan together. Experimental. Two, Locked. |
| Configuration | `hack_config` | App configuration | Radical Red only: the app's difficulty options or the hack's own. Locked. |
| Hack difficulty mode | `hack_mode` | Ask in the game | Radical Red only: the hack's own modes. |
| Hack randomizer switches | `hack_rnd` | Ask | Radical Red only: the hack's own randomizer. |

On Emerald and on the original FireRed and LeafGreen, Extreme on single trainers plays about as Hard does, and on FireRed and
LeafGreen Easy differs from Original only for bosses; the Why? button gives the figures for your game.

### I. Quality of life

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Egg hatching speed | `egg_hatch` | 100% | 100 or 200%. |
| Day Care egg chance | `egg_rate` | 100% | 100 or 150%. |
| Safari Zone steps | `safari_steps` | 500 | 0 (no limit), 500 or 1000. |
| Safari Balls | `safari_balls` | 30 | 30 or 60. |

### J. Challenges

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Permadeath: the box of the fallen | `permadeath` | Off | A fainted Pokémon is gone for good: it moves to the last PC box. On Radical Red it stays in the party at 0 HP, and you may leave it in the PC. Locked. |
| One encounter per area | `first_encounter` | Off | Only the first wild Pokémon of an area can be caught. Each player has their own: in a two-on-two wild battle only one Pokémon can be caught, so it uses the thrower's encounter of the area and the other player's is still to come. With Soul Link, an area that fails for one player fails for the pair; the two starters are left alone. Locked. |
| Duplicates clause | `dupes_clause` | Off | Species you already have do not use up the encounter. Locked. |
| Shiny clause | `shiny_clause` | Off | A shiny may always be caught. Locked. |
| Mandatory nickname | `nickname` | Off | Locked. |
| When the pair loses a battle | `wipe` | Back to the Center | Or retry from the last save together. Two, Locked. |
| Soul Link | `soul_link` | Off | Each of your Pokémon is linked to one of your partner's and they share their fate. The two starters are linked to each other, not to the area they were received in: a failed or fallen encounter on Route 101 (Pallet Town in FireRed, LeafGreen and Radical Red) does not touch them, and a starter that falls takes only the partner's starter. A gift is linked by the area it was received in, like a catch. Two, Locked. |
| Player 1's type | `mono_p1` | Any type | Player 1 uses one type only. Locked. |
| Player 2's type | `mono_p2` | Any type | Player 2 uses one type only. Two, Locked. |
| Species clause between the two | `species_clause` | Off | The two of you cannot both have a species. Two, Locked. |
| Pokémon Centers | `centers` | Unlimited | Unlimited, none, limited, or one per town. Locked. |
| Pokémon Center heals allowed | `centers_max` | 10 | 0 to 30, with Limited. Locked. |
| Gifts spend the encounter | `gifts_count` | Off | Locked. |
| Unique primary type | `unique_type` | Off | No two Pokémon of the same first type. Locked. |
| Lives | `lives` | 0 (off) | 0 to 50. Locked. |
| Lives gained per badge | `lives_badge` | 0 | 0 to 5. Locked. |
| No held items | `no_held_items` | Off | What a party Pokémon holds goes back to the bag (Mail stays; with a full bag it stays held and is tried again). Locked. |
| Cage match | `cage_match` | Off | After each gym badge the two players fight one against one at level 50, when both say yes; the loser's Pokémon is dead (includes Permadeath). A cut or a draw kills nobody. Each Pokémon enters two at most. Not when playing alone or with three players, and with a partner on an older version no match is played and nothing dies by this rule. If one player goes back to an earlier save, that badge may give no second match. Locked. |

A save from a version before this rule, where a failed encounter in the starter's area made both starters count as fallen, gets them back
once, when both players are connected with Soul Link on: the mark is taken off and a notice says so. A starter in the box of the fallen
stays there until you take it out. If the starter had really fallen as well, it comes back too. This does not happen on Radical Red.

### K. Final Duel

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Final Duel between the two champions | `final_duel` | On | An invitation to battle each other once both are champions: the first in the home town, after that wherever the two are together. Both see the count and who holds the crown. After the League, one hint in the home town says somebody close is waiting. |
| First Final Duel is a double | `final_duel_first_double` | On | |
| The winner of the Final Duel wears a crown | `final_duel_crown` | On | A small crown with a ruby and sapphires on the head of whoever won the last duel, in both games. A map with no free color for it shows none. |

### L. Randomizer

Offered on Emerald, FireRed, LeafGreen and Radical Red. All of them are **Start** options. Radical Red has a randomizer of its own,
and only one of the two acts at a time: there these options work only with **The mod's randomizer instead of the game's** (`rnd_ours`)
on, which is off until you turn it on. Its own randomizer is then switched off. A game already started keeps the randomizer it began
with. On Radical Red the app's randomizer leaves out moves and TMs, gift and static Pokémon, in-game trades, shops, trainers'
evolution and the chosen starters.

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Random wild Pokémon | `rnd_wild` | Off | Total, similar strength, or scaled to the area's level. |
| Random wild Pokémon variant | `rnd_wild_style` | Off | One type per area, each species always the same one, or every species at least once. |
| Legendaries only by legendaries | `rnd_legend` | Off | |
| Random starters | `rnd_starters` | Off | Total, or keeping Grass, Fire and Water. |
| First starter | `starter_1` | Game's own (0) | The Pokémon in the first ball from the left, by National Dex number (0-386). A filled ball wins over Random starters; an empty one is drawn at random with it on. Fixed once the game has started. |
| Second starter | `starter_2` | Game's own (0) | The second ball from the left. |
| Third starter | `starter_3` | Game's own (0) | The third ball from the left. |
| Random trainer Pokémon | `rnd_trainers` | Off | Total or similar strength. A replaced Pokémon knows its new species' moves by level. |
| Gym Leaders keep a type | `rnd_leaders` | Off | One type each. |
| Random trainer held items | `rnd_held` | Off | |
| Trainers' Pokémon evolve | `rnd_evolved` | Off | With their level: each trainer Pokémon is evolved as far as its level allows. From level 30, 40 or 50: at that level it is also fully evolved. See below. |
| Random abilities | `rnd_abilities` | Off | Total, or one per evolution line. |
| Random types | `rnd_types` | Off | Total, or one per evolution line. |
| Random base stats | `rnd_stats` | Off | Shuffled, or random with the same total. |
| Random level-up moves | `rnd_moves` | Off | Total, or favouring the Pokémon's types. |
| TM and tutor compatibility | `rnd_tms` | Off | Random (half), or every Pokémon learns all. |
| Random evolutions | `rnd_evos` | Off | |
| Random evolutions share a type | `rnd_evo_type` | Off | |
| Random evolutions keep the stages | `rnd_evo_stages` | Off | |
| Random evolutions always change | `rnd_evo_change` | Off | |
| Random items on the ground | `rnd_items` | Off | Item balls, or item balls and hidden items. |
| Randomizer seed | `rnd_seed` | 0 | 0 to 999: the same seed gives the same game. |
| The mod's randomizer instead of the game's | `rnd_ours` | Off | Radical Red only: use the app's randomizer and switch the game's own off. Choose before the first Pokémon. |

Trainers' Pokémon evolve: the level is the one the game gives the Pokémon, before "trainer level" and level scaling. A level
evolution asks its own level; friendship counts as level 25, a stone as 32, a trade (with or without an item) as 37 and beauty as
30. The evolution table in force is followed (the random one with random evolutions on), two steps at most. A branched line
(Wurmple, Eevee, Gloom...) is picked by the seed. The rival's starter follows its own stages, and a themed leader keeps the type.

Chosen starters: the boxes follow the game's own order of starters (Emerald: Grass, Fire, Water; FireRed and LeafGreen: Grass,
Water, Fire). They are shared settings (the host's are in force), fixed once the game has started. The rival takes one of the
three as in the original game and his Pokémon follows that line's evolutions. With random starters on, a filled box wins and an
empty one is drawn; with it off, an empty box keeps the game's own. The same Pokémon never appears twice: a box that repeats one
takes the first of the game's own three that is still free. While a partner has another version of the app and the game has not
started, the choice is off for everybody and the players are told. A filled box counts as an easier option.

## Rules: Convenience and Cheats

Yours: they change only your own game, and belong to the save file. Convenience does not mark the save.

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Infinite Repel | `repel` | Off | No wild encounters while on. |
| Heal the party anywhere | `heal` | Off | From the Menu, with the wait below. |
| Wait between two heals | `conv_heal_cooldown` | 300 s | 0 to 900: how long after a heal from the Menu before the next one. |
| PC from anywhere | `pc` | Off | |
| Rare Candies up to the level cap | `candies` | Off | Not on Radical Red. |

**Cheats** create resources or break rules and mark the save permanently. To turn them on, type exactly `enable cheat mode`
and accept the warning.

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Unlimited Rare Candies, no level cap | `rare_candies` | Off | |
| Money: set to 999,999 when a game starts | `money` | Off | |
| Guaranteed fleeing from wild Pokémon | `flee` | Off | |

## Profiles

A profile fills in many rules at once. **Apply profile...**, at the top of Common settings, lists every change before anything
happens. A profile never turns cheat mode on and never touches the options a started game has fixed. Put your own changes on
top afterwards.

| Profile | What it sets |
|---|---|
| Original | Every Common and Convenience option at its default |
| Recommended co-op | Reusable TMs, forgettable HMs used from the bag, running indoors, fast text, Repel renewal, pair EXP 175% |
| Relaxed | Recommended, and no friendly fire, more shinies, half the encounters, more EXP and money, no EVs, no money loss, easier trainers |
| Challenge | Level cap, stronger and smarter trainers, no bag items against trainers, set battle style, both clauses, no Exp. Share |
| Nuzlocke, Hardcore Nuzlocke, Randomlocke, Monolocke, Super Nuzlocke (lives) | The community challenges of those names |
| Cagelocke | Nuzlocke plus the cage match; the winner's reward and the other rules of the challenge are an honor list |
| Soul Link; Soul Link, randomized; Soul Link, random encounters | Linked Pokémon with the Nuzlocke rules; "random encounters" draws only the wild and the trainers' Pokémon |
| IronMON Standard, Ultimate, Kaizo, Survival | The community rule sets of those names |
| Classic randomizer, Chaos, Random Nuzlocke, Scaled randomizer | Randomizer mixes |
| Easy, Hard | Trainer level and opponent level |
| Apprentice short on time, Sandbox | Cheat profiles, listed only with cheat mode on |

Challenge profiles show their creators' credit and a checklist of the rules that no software can enforce ("honor rules"). The
names are the community's; the project is not affiliated with their creators.

**Export... and Import...** save your configuration as a file or as a text starting with `MJ1:` that you can paste in a chat.
Importing lists every change and asks before applying. Cheats in an imported configuration are only applied with cheat mode on
and after a second confirmation.

## My game

Save files: a game keeps up to six. Each is one run, **together** or **alone**, with its own save, copies and Rules options.
From 0.1.0-alpha.2 on, the app calls them "Save files".

The options of this page are yours only and apply to every save file you play, also in the middle of a game. They need no yes
from your partner.

**Game language**

| Setting | Key | When it shows | What it does |
|---|---|---|---|
| Game language | `own_game_language` | Only for an original game you have also added in another language (Emerald, FireRed and LeafGreen are three games; Japanese copies, ROM hacks and modified games never show it). | Copies the saved game of one save file into a free save file of your other copy and picks that copy. The original stays as it is. Checkpoints and autosaves stay behind; box names and Pokémon names do not change. To play together, both need the same language, unless both turn on **Each player in their own language** (below). English and Spanish Emerald and FireRed (first release) are the tested pairs; any other says it is untested. Off while a game or a room is open. |

**Text, battles and looks**

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Text speed | `own_text_speed` | Options menu | The game's option, slow, mid or fast. |
| Automatic text advance | `own_text_auto` | 0 s | 0 (off) to 5 seconds. |
| Battle animations | `own_battle_anim` | Options menu | The game's option, or off. |
| Skin tone | `own_skin` | As in the game | The game's own, light, tan, brown or dark: only the skin colours of your character, on the map and in battle. Your partner sees it too when their version has this setting; an older one sees the game's own. Your partner keeps their own tone on your screen, except where a map needs that palette for another character. In a room for three the others are on your map with their tone and clothes colour while both chose the same, and otherwise in the game's own colours. The front picture changes in Emerald only; FireRed and LeafGreen's trainer card keeps the game's. Nothing changes in a game whose characters are not the original ones. |
| Clothes color | `own_clothes` | As in the game | The game's own, red, blue, green, yellow, purple, orange, pink or teal: only the colored clothes of your character (cap or hat, bag, top), on the map and in battle. What is said of the skin tone above goes for it too: who sees it, a room for three, the games where nothing changes. A partner on a version older than orange, pink and teal sees the game's own clothes for those three. |
| Hair color | `own_hair` | As in the game | The game's own, black, blond, red, blue or silver: the hair of May (Emerald) and Leaf (FireRed and LeafGreen), on the map and in battle; a few outlines next to the hair take the color with it. Brendan's and Red's hair is drawn in the same colors as their outlines, so it stays. Your partner sees it on the map when their game draws you there as May or Leaf. An older version shows the game's own. |
| Let my partner watch my battles | `own_watchable` | On | Two. |
| Let my partner see my screen | `own_screen` | Off | Two. While you battle alone, your partner sees your game screen live if they choose to watch you, and can take a screenshot of it. The picture goes through the room server and is not end-to-end encrypted: whoever runs that server could see it. A sign tells you while you are seen, with a button to stop. Switch it on while your partner is in your game: it holds for that partner. Another one, somebody who comes in with the room code alone or another room finds it off again, and so does whoever comes in after you switched it on with nobody there. It needs "Let my partner watch my battles" on. |
| Each player in their own language | `own_language` | Off | Experimental and on trial: no pair of languages has been played through in a real game yet. For FireRed or LeafGreen (not one of each) in two or three different languages, turned on on every device. Each game shows its own texts, each player turns their own pages and the game waits at the end of a message; watching a battle shows no battle text. A join by code, QR, Wi-Fi or invitation then uses this device's copy of the same game, and keeps its save files there. Emerald, hacks and modified copies need the same file as before. The switch is this device's own: no settings code carries it, and no code or profile turns it on or off. An older Tetherwalk needs the same language. Off: nothing changes. |

**Moving around**

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Auto-run | `own_autorun` | Off | |
| Running and cycling indoors | `own_indoors` | Original | Original, running everywhere, or running and bike everywhere. |
| Renew Repel from the bag | `own_repel_renew` | Off | Offers another Repel when one wears off. |

**Game speed**

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Game speed (fast-forward) | `extras/fast_forward` | Off | x2, x3, x4 or x8. x8 needs a fast device: one that cannot keep up goes back to x4 by itself. The battles you fight alone run at that speed too. A pair battle runs faster only while your partner fast-forwards too (chosen or held), at the slower of your speeds; it drops to normal speed as soon as one of you stops or the connection stalls. It goes back to normal speed in full-screen menus, in shared scenes (unless "Speed up shared scenes" is on for every player) and when your partner waits for you; while you can see each other, both play at the same speed. |
| Speed up shared scenes | `extras/fast_scenes` | Off | A story scene you share plays at your fast-forward speed while every player in it fast-forwards and has this on, at the slowest speed asked. Nothing is skipped. |

**Achievements**

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Record achievements | `own_achievements` | On | Shown as the Achievements switch. |
| Achievement notices | `ui/achievement_toasts` | On | A notice when you earn one. |

## General

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Language | `ui/language` | Automatic | Follows the system, or English. English, Spanish, French, German and Italian; from 0.1.0-alpha.2 on also Russian, Portuguese (Brazil), Polish, Turkish and Indonesian; then Korean, which no native speaker has read yet. All but English and Spanish are machine translations. In-game messages follow the game's own language. |
| UI size | `ui/text_scale` | Small on a computer; Normal on a phone, a Steam Deck and other small screens; Large on a television in Steam's Big Picture | Small, Normal or Large. |
| Theme | `ui/theme` | System | System, Dark theme or Light theme. |
| Contrast | `ui/contrast` | Standard | Standard or High. |
| Style | `ui/style` | Full pixel | Full pixel, or Modern for easier reading. |
| Spacing | `ui/density` | Comfortable | Compact fits more on a small screen. |
| Date format | `ui/date_format` | Language's own | Or ISO (year-month-day). |
| Reduce motion | `ui/reduce_motion` | Off | Fewer animations. |
| Background | `ui/background` | Animated | Animated, still or off. |
| How long a notice stays | `ui/toast_secs` | 3 s | In seconds. |
| Ask before leaving a game | `ui/confirm_quit` | On | |
| Hide codes on screen | `ui/hide_codes` | Off | Covers room codes and addresses, for streaming. From 0.1.0-alpha.3 on. |
| Starting settings of a new game | `ui/default_profile` | None | A profile (not a cheat one) for new save files. Also shown in Common settings, under Profiles, at the Advanced level. |
| Level of detail | `ui/settings_level` | Basic | Basic or Advanced: how many options are listed. At the top of the settings screen. |

**Run setup again** repeats the first-run steps.

## Controls

### Touch controls

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Direction control | `touch/kind` | D-pad | D-pad or analog stick. |
| Floating stick | `touch/floating` | Off | The stick appears where your thumb lands. |
| Dead zone of the D-pad and the stick | `touch/deadzone` | 25% | 10 to 50%. |
| Allow diagonals | `touch/diagonals` | On | |
| Style | `touch/style` | Pixel art | Pixel art or modern. |
| Opacity | `touch/opacity` | 100% | 20 to 100%. |
| Color | `touch/color` | White | White, mint, sky, rose, amber or violet. |
| Size of all the controls | `touch/scale` | 100% | 60 to 160%. |
| Vibrate on press | `touch/haptic` | Off | |
| How long a press vibrates | `touch/haptic_ms` | 20 ms | 5 to 60 ms. |
| Double tap on the game picture opens the menu | `touch/menu_double_tap` | On | |
| The Android back button or gesture opens the menu | `touch/menu_back` | On | |
| Menu handle | `touch/menu_handle` | Fades | A small key at the top: off, fading or always shown. |

### Controller

Every button can be reassigned here, as can the keyboard keys of the game, of the speed and of the quick signals. From 0.1.0-alpha.2 on, "Come here" and "Wait" can be sent with a key or a controller button. Esc always opens the menu.

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Button layout | `pad/layout` | Nintendo way | By position (Nintendo), or Cross accepts (Sony and Xbox). |
| Hide the touch keys while a controller is in use | `pad/hide_touch` | On | Touching the screen shows them again. |
| Dead zone of the left stick | `pad/deadzone` | 50% | 20 to 80%. |
| Hold Select + Start this long to open the menu | `pad/menu_hold_s` | 0.8 s | 0.4 to 2 s. |
| Wait this long for a press when assigning a button | `pad/listen_s` | 8 s | 4 to 15 s. |
| How far a trigger or stick axis is pushed to count as pressed | `pad/axis_on` | 50% | 30 to 90%. |
| How far an axis is pushed to be taken when assigning a button | `pad/axis_assign` | 60% | 40 to 90%. |

A second or third player on the same computer plays from the Two players panel, with their own controller. Three players are
experimental. A phone can also be used as a controller for a computer.

## Picture and sound

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Sound output device of this window | `sound/device` | Default | |
| Mute this window's sound | `sound/mute` | Off | |
| Volume | `sound/volume` | 100% | 0 to 100%. |
| Game volume | `sound/volume_game` | 20% | 0 to 100%. |
| Interface sounds volume | `sound/volume_ui` | 100% | 0 to 100%. |
| Voice chat volume | `sound/volume_voice` | 100% | 0 to 100%. |
| Full screen | `sound/fullscreen` | Off | F11 toggles it. |
| Mute the game while this window is in the background | `audio/mute_background` | On | |
| Mute the game while fast-forwarding | `audio/mute_fast` | Off | |
| Picture size | `video/scale` | Sharp on a computer, Fit on a phone | As large as fits, or whole multiples with bars around. |
| Picture edges | `video/filter` | Sharp pixels | Sharp or smooth. |
| Screen filter | `video/screen_filter` | None | LCD grid, scanlines, softer pixels, GBA screen colors or warmer light. From 0.1.0-alpha.2 on. Two more redraw the pixels at your screen's resolution: smooth outlines (rounds the corners and slopes of the game's pixels) and smooth curves (rounder still, and needs a faster device). If your device cannot draw one, the picture is shown without it. With those two, "Picture edges" does nothing, and smooth outlines too costs several times as much to draw as a plain picture. |
| Screen filter strength | `video/filter_strength` | 60% | 20 to 100%. From 0.1.0-alpha.2 on. With the two that redraw the pixels, less than 100% lets the original pixels show through, clearly so only in the lower half. |
| Picture position on a tall screen | `video/position` | Top | At the top, or in the middle of the room above the keys. |
| Keep the screen on while playing | `video/keep_screen_on` | On | |
| Clips of the last moments | `video/clips` | 15 s on a computer, off on a phone | No clips, 15 or 30 seconds, without sound. From 0.1.0-alpha.2 on. |

**Borders**, on the same page: add your own pictures to frame the game, turn them on or off and preview them. From the release
after 0.1.0-alpha.1.

## On screen

### Partner

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Partner indicator: when it shows | `partner/show` | Story invitation | During a story invitation, whenever your partner is off the screen, or never. |
| Arrow towards your partner | `partner/arrow` | On | |
| Name of your partner's zone | `partner/zone` | On | |

### Overlays

The positions can be top-right corner, top center, center, bottom, or where you placed them (**Place the overlays**).

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Style | `overlay/style` | Pixel art | Pixel art or modern. |
| Colors | `overlay/palette` | Game text box | Game text box, Emerald, night, sky, rose or amber. |
| Size of the text and the buttons | `overlay/size` | Normal | Normal, large or extra large. |
| Opacity | `overlay/opacity` | 90% | 30 to 100%. |
| Place of the invitations | `overlay/pos_invite` | Top center | Where invitations sit. |
| Place of the notices | `overlay/pos_notice` | Top center | Where notices sit. |
| Place of the partner indicator | `overlay/pos_hint` | Top center | Where the indicator sits. |
| An invitation hides after | `overlay/invite_secs` | 0 (stays) | 0 to 60 s; the menu still lists it. |
| A notice hides after | `overlay/notice_secs` | 6 s | 0 to 30 s. |
| The partner indicator hides after | `overlay/hint_secs` | 0 (stays) | 0 to 60 s. |
| Status band during play | `overlay/show_band` | Off | "Partner: connected" during play; with the menu open it always shows. |
| Room code in the status band | `overlay/band_room` | Off | |
| Partner indicator | `overlay/show_hint` | On | When and how it shows is on the Partner page. |
| Notices in the game's own text box | `overlay/game_box` | Off | Your partner's load requests too, instead of a panel. |

### Extras

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Story progress bar | `extras/progress` | Off | Story percent of each player, the next milestone, or both. |
| Your partner's party HP | `extras/party_hp` | Off | One small bar per Pokémon. |
| Pair statistics in the Menu | `extras/stats` | Off | Steps, battles, catches, time, faints. |
| Quick signals | `extras/signals` | Off | Send them from the Menu and see your partner's. |
| Partner alerts | `extras/alerts` | Off | Sound, vibration (Android) or both, when your partner reaches a story moment or invites you, disconnects, reconnects or has a Pokémon faint. |

## Streaming: OBS view

Computer only. A web page served by the app that you add to OBS. The phone app has its own team panel instead.

### Phone team panel

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Team panel over the game | `stream/on` | Off | For streaming a phone's screen. Experimental. |
| Whose game | `stream/side` | Both players | Both, only mine or only my partner's. |
| Panel layout | `stream/form` | Full | Full (names, levels, HP) or compact. |
| Title | `stream/title` | Empty | For example "Soul Link Nuzlocke". |
| Name on the panel | `stream/plate` | Empty | Instead of "You". |
| Call-to-action band | `stream/cta` | Empty | For example "Subscribe". |

### Look of the OBS view

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Skin | `obs/skin` | Default | One choice that sets style, drawing, colors and shapes; the options below refine it. |
| Style | `obs/style` | Broadcast | Broadcast, cards, orbs, pixel art or modern. |
| Colors | `obs/palette` | Game text box | Six palettes. |
| Size | `obs/scale` | Normal | Small to extra large. |
| Theme pack | `obs/theme` | None | Carbon fiber, blueprint, parchment, minimal dark or casino. |
| Colorway of the theme pack | `obs/tone` | First | First or second. |
| Drawing | `obs/look` | Smooth | Smooth, or pixel art with the game's own font and badges. |
| Pixel look: size of one game pixel | `obs/pxtext` | 1 | 1 to 4. |
| Pixel look: border | `obs/pxborder` | Stepped | Stepped, double, square or none. |
| Pixel look: text color | `obs/pxfg` | Palette's | Six hex digits. |
| Pixel look: text shadow color | `obs/pxshadow` | Palette's | |
| Pixel look: panel color | `obs/pxbg` | Palette's | |
| Pixel look: border color | `obs/pxedge` | Palette's | |
| Transparent background | `obs/transparent` | On | Off: a solid dark background. |
| Also let a theme saved as a file on this device read the OBS view | `obs/local_theme` | Off | For a Pokélink theme kept as a file. |
| Your team | `obs/pl_me` | Our own team | Or a Pokélink theme that stayed readable in our layout. Shown while Pokélink themes and the OBS view are on. |
| Your partner's team | `obs/pl_partner` | Our own team | The same choice for your partner's slot. |

### Team

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Layout | `obs/layout` | One under the other | Or side by side. |
| Party slots | `obs/slots` | Automatic | A bar of six, a column of six, three by two or two by three. |
| Slot style | `obs/slot` | The style's own | The shape of each Pokémon's box. |
| Nickname as big text | `obs/hero` | Off | Outline, shadow or gradient. |
| Nickname written top to bottom | `obs/vertical` | Off | |
| Badges | `obs/badges` | Gems | Gems, emblems or numbered chips. |
| Graveyard | `obs/grave` | A list | A list, or headstones. |
| Lives counter shape | `obs/lives` | Burst | Shown when the challenge has lives. |

### Scene

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Game frame | `obs/screen` | One screen | One or two screens. |
| Webcam on the left | `obs/mirror` | Off | |
| Camera position | `obs/cam` | Beside the game | Beside the game, over a corner of it, or off. |
| Your frame picture | `obs/frame` | On top | Over our frame or instead of it (a `frame.png` of your own skin). |
| Title | `obs/title` | Empty | |
| Name on the webcam plate | `obs/name` | Empty | |
| Second name on the plate | `obs/name2` | Empty | For a collab. |
| Call-to-action band | `obs/cta` | Empty | |
| Whose game | `obs/side` | Both players | Both, only mine or only my partner's. |

### What the views show

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Nicknames | `obs/f_nick` | On | |
| Levels | `obs/f_level` | On | |
| HP bars | `obs/f_hp` | On | |
| Status | `obs/f_status` | On | Asleep, poisoned and so on. |
| Areas | `obs/f_area` | On | Current, and where each Pokémon was met. |
| Progress: badges, time, deaths | `obs/pn_progress` | On | |
| Gym Leaders under the badges | `obs/pn_leaders` | On | Pixel look. |
| Lives | `obs/pn_lives` | On | |
| Parties | `obs/pn_party` | On | |
| Soul Link pairs | `obs/pn_links` | On | |
| Graveyard | `obs/pn_grave` | On | |

### Privacy and achievements

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Show the room code | `obs/show_room` | Off | Everyone watching can read it. |
| Show names for the players | `obs/show_names` | Off | The two names above. |
| Show my last achievement | `obs/show_achievement` | Off | |

## Network

This version plays together in a **Local game**: two devices on one Wi-Fi or hotspot, or two windows of one computer.

From 0.1.0-alpha.2 on, two homes can also play over a virtual network you set up (experimental). Connection
tested on Linux with Tailscale, WireGuard and Hamachi, and on one Android tablet with Tailscale; not yet with a phone, on Windows or with other programs.
Both devices need the same version.

The page also has the **Local game server** field.

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Play over the internet | `ui/online_rooms` | Off | Experimental. The lobby offers **Create a room**, the room code and **Join**, through the game server of this page. It needs a server: with no address written, the app says so. Not offered inside a game. |
| Offer a room code from the clipboard | `ui/clipboard_code` | On | **Join with a code** fills in the code or the invitation you copied, when it opens and when you come back to the app. You still press **Join**. |
| Voice chat | `voice/on` | Off | Talk with your microphone. Experimental: only in a Local game between two devices, never between windows of one computer. |
| Microphone mode | `voice/mode` | Open microphone | Open microphone, or push to talk (while the V key is held, or between Talk and Stop talking on the room page). |
| Show who is talking | `voice/show_talking` | On | |
| Player 1 volume | `voice/vol_1` | 100% | 0 (muted) to 200%. |
| Player 2 volume | `voice/vol_2` | 100% | 0 (muted) to 200%. |
| Player 3 volume | `voice/vol_3` | 100% | 0 (muted) to 200%. |

## Games and modified games

The app lists Emerald, FireRed, LeafGreen and Radical Red. FireRed and LeafGreen run the same code. What a game cannot honour
keeps its row with a **Why?** button:

- **Both bikes at once** needs Emerald.
- **Radical Red** does not take: wild level and scaling, evolutions by trade, forgettable HMs, reusable TMs, Exp. Share, EVs,
  friendly fire, one-hit KO clause, egg hatching speed, Safari steps and balls, auto-run, fast text, Rare Candies up to the
  level cap, and part of the randomizer (moves and TMs, gift and static Pokémon, in-game trades, shops, trainers' evolution,
  chosen starters).
- A game played alone has no options about a partner.
- On Android there is no OBS view.

**Modified games.** From 0.1.0-alpha.2 on. A modified version of a supported game can be added. The app checks
it: some can be played together, the rest only alone, and its row says which and why. None is promised to work. One that is
only played alone gets none of the game's settings, challenges or cheats: the app loads nothing into it. These preferences
still apply to it: touch controls, controller and keyboard bindings, picture filter, size, position and keep-screen-on, game
volume and mute choices, and fast forward.

## Limits of the engine

Not available as settings:

- More than 3 Pokémon per player in a pair battle.
- New content (later-generation Pokémon, moves, abilities, types, Mega Evolutions) or rebalanced data.
- A shared wallet or bag, a bigger bag, or several registered key items.
- A sleep clause, free-text chat, a shared clock or instant text.
- Egg hatching at 1.5x.
- Wedlocke, Egglocke, Draftlocke and similar variants: only as honor rules.
- Randomized gifts and static Pokémon keep the original overworld sprite, dialogue and music; shuffled TMs keep their item
  name.
- The Safari Zone is each player's own, and roaming Latios and Latias are fought alone.

## Relay server settings

For whoever runs a relay server (`server/index.mjs`); players set none of these. Environment variables read at start; an unset
or invalid value keeps the default. Details: [protocol.md](protocol.md).

| Variable | Default | Meaning |
|---|---|---|
| `MAX_ROOMS` | 1000 | Open rooms at once |
| `MAX_SLOTS` | 400 | Voice seats (the rest wait in line) |
| `MAX_QUEUE_ITEMS` | 2000 | Unconfirmed deliveries held per seat |
| `MAX_QUEUE_KB` | 1024 | Their total size per seat, in KiB |
| `MAX_BACKLOG_KB` | 4096 | Data waiting on a slow connection before it is closed, in KiB |
| `STATS_S` | 60 | Seconds between counter log lines (0 = off) |
