# Settings reference

This document lists every setting of the pairs mode and of the portal: its key, its values, its default and what it does.

Nothing here has to be set up. The game is the original story, played together, and every rule and challenge is an option:
challenges such as Nuzlocke or Soul Link start off, and so do the harder difficulty levels, the cheats and the conveniences. The
few defaults that differ from a solo game are what co-op needs (how pair battles work, extra pair EXP, the Final Duel
invitation between two champions), and each can be changed.

There are two kinds of settings:

- **Game rules** change how the game plays. They live in one Lua table, `lua/lib/rules.lua` (each key has a default and a list of
  legal values), and are shown in the portal on three pages: **Common**, **Convenience** and **Cheats**. Both games read the same
  table. In a pair battle the master sends its own table (message `ps`) and the slave adopts it before the battle starts, so a
  battle never runs with two different rule sets.
- **Portal preferences** change the portal only (language, interface, sound, controls, overlays). They are stored in
  `portal.cfg` and never reach the game, the partner or the save.

## Pages and the save flag

| Page | Holds | Flags the save |
|---|---|---|
| Common | Pair rules, variants that make the game harder or easier, conveniences taken from later official games, challenges, the randomizer | No |
| Convenience | Infinite Repel, heal anywhere, PC anywhere, Rare Candies up to the level cap | No |
| Cheats | Whatever creates resources or breaks a rule | Yes, permanently |

Cheat mode is enabled by typing "enable cheat mode" and accepting a warning. The save keeps a permanent flag and a log of which
cheats were used and when.

Common-page options are grouped in sections A to K (A Story and progress, B Pair battles, C Wild Pokémon and captures,
D EXP and levels, E Money, F Items and trades, G Pokédex, H Difficulty, I Quality of life, J Challenges and randomizer,
K Final Duel). Each section header shows the number of options in it and can be collapsed; the collapsed state is remembered per
page and section (`[settings_ui]` in `portal.cfg`). A search field at the top filters by label and key. Each option shows a
one-line description, a "Shared: the host decides" marker where it applies, and a **Default** button while the value differs from the
default. **Reset this page** asks first.

## Who decides

**Player 1, the room's host, owns the shared settings.**

- **Shared** settings change how both games play together: capture, experience, legendaries, friendly fire, story mode, the Final
  Duel, Pokémon per player, fleeing, items, the last Pokémon in turns, the together radius, the prize split, the Pokédex "seen"
  rule and the rest of the Common page. In a room the host's values are in force in both games. A player alone, with no partner,
  plays with their own.
- **Personal** settings change only one player's own game: Convenience (`conv_*`), Cheats (`cheat_*`) and the comfort options
  (`own_*`). Each player changes their own, whatever their role.

In code a rule is personal when its key starts with `conv_`, `cheat_` or `own_`; every other key is shared (`rules.is_shared`).

How a change to a shared setting travels:

1. The host changes it; it is applied in the host's game and broadcast to the guest in `ru`. The guest's game uses the host's
   values, also as the start of the rules of any pair battle it begins. The guest's own preferences are kept for when they play
   alone.
2. The guest can open the same screens and sees the host's real values. A change the guest makes does not apply: it is sent to the
   host as a request (`rq`, `Coop:request_rule`) and shows as pending.
3. The host's Menu shows a badge with the number of waiting requests (Esc on a keyboard, the Menu key on a phone) and lists each
   as "setting: current value -> asked value" with **Accept** and **Reject** (`Coop:answer_request`). Accepting applies it in both
   games and in the host's saved settings. Either way the guest is told (`ra`).
4. One request per setting is kept; a new one replaces the old one, and asking for the value already in force withdraws it.
   Requests are dropped when either player leaves or the connection is lost.

**Rule lock.** Once a game has started, changing a challenge rule (`permadeath`, `first_encounter`, `dupes_clause`,
`shiny_clause`, `nickname`, `wipe`, `soul_link`, `mono_p1`, `mono_p2`, `species_clause`, `centers`, `unique_type`, `lives`,
`lives_badge`; `rules.LOCKED`) needs the partner's yes. The host's change goes to the guest as an `rq` with `lock`. A yes applies it
and marks the save "modified" (shown in the settings note and as `modified` in the OBS feed). A no, or an absent partner, leaves
the rule as it was. Playing alone asks nothing. The difficulty keys (`ai_level`, `ai_cat_*`) are locked the same way.

## Save slots and where values are stored

A game has up to six slots. Each slot is one run: a save, its checkpoints and its configuration. Slot 1 uses
`saves/<sha1>.sav` and `checkpoints/<sha1>/`, slot 2 uses `saves/<sha1>.solo.sav` and `checkpoints/<sha1>.solo/`, slots 3 to 6 use
`saves/<sha1>.s3.sav` to `.s6.sav`. A slot's kind, **together** (the pair's game, played through a room, the Local game or joining)
or **alone** (the player's own), is chosen when the game is created and stays. The slot configurations are kept in
`saves/<sha1>.slots.json`.

Every catalog entry has a keeper:

- **`slot`** (the large majority): the value belongs to one run and is saved in that slot's record. These are every shared rule, the
  challenges, the randomizer, the difficulty, the EXP and money rules, the conveniences (`repel`, `heal`, `pc`, `candies`) and the
  cheats. Cheat mode itself, its log, the applied profile and the applied named challenge are part of the record too.
- **`portal`**: the personal comfort keys `own_indoors`, `own_text_speed`, `own_text_auto`, `own_battle_anim`, `own_autorun`,
  `own_repel_renew`, `own_achievements` and `own_watchable`. One value per device for every game and slot, kept in the `[personal]`
  section of `portal.cfg`.

Controls, touch, overlays, extras, the language and the other device preferences are not in the catalog and stay on the portal.

Where each page is opened:

- **Settings on the portal's home** (no game entered) hold the portal-owned values only (`own_*`).
- **Settings of one slot** hold every slot-owned value and save into that slot's record at once. Once the slot holds a started game
  the page shows the values read-only, and the locked rules stay locked.

**Solo story.** A game started from an alone slot always plays the story as "individual", whatever the stored `free_mode` value is
(the alone slot hides that setting): its room has no partner, and a "together" story would wait for one forever.

**The game slots screen.** A game's card in the lobby has a "Games..." button that lists its six slots with their kind, last play
time and whether they hold a game. An empty slot creates a game: the player picks the kind and a profile as the template. A slot with
a game offers "Continue", "Settings of this game...", "Copy settings" (into an empty slot), "New game with the same settings" (clears
the save and keeps the configuration) and "Delete game"; each asks first. The first time an alone slot is played while empty and a
together slot holds a game, the portal asks once whether to start from scratch or copy the pair's game (the save and the settings).

**Picking the game before playing.** The play entry and "Play again" open the same list in pick mode ("Which game?"). One card is
preselected: the slot this pair last played together, else the most recently played, else the newest save, else the first free
slot. When a guest joins, the slot it plays in takes the host's shared settings; when the two games were set up differently the
portal says so once and offers another game.

## Game support and the "Why?" tag

A setting the selected game cannot honour is never silently ignored and its row never disappears. The row stays on its page, greyed
or selectable, and a small **Why?** button under it says what the game does instead and why. Picking a value the game limits opens
a short notice with the same text. The choice is kept and saved, but the game receives the default for an option it does not have.
The texts live in `Settings.WHY` in `portal/project/settings.gd`, keyed `<scope>/<id>` for a whole option and `<scope>/<id>=<value>`
for one value; the scope is a ROM record id (`rr41`), a family (`emerald`, `frlg`), `frlg_game` (the original FireRed and
LeafGreen as opposed to their hacks), `alone` or `android`.

- Rows that need a partner are not listed in an alone slot (one line says so); `soul_link` stays visible with its reason.
- On a game with its own randomizer the `rnd_*` rows are replaced by one **Randomizer** row, "This game's own". On Radical Red the
  section opens with `rnd_ours` ("The mod's randomizer instead of the game's"); with it on, the mod's `rnd_*` rows show, except
  `rnd_moves` and `rnd_tms`, which stay listed with a "Why?" tag and are sent as off.
- On Android the OBS page is not offered.
- `siblings` is available on FireRed, LeafGreen and Radical Red, and limited with a reason on Emerald and the other games.
- All options work on FireRed and LeafGreen, which run the same code with per-ROM data. `both_bikes` does not apply there (no
  Acro/Mach bike pair) and is hidden; the Original profile skips it.
- **Hack configuration** (Radical Red 4.1). Three slot-owned keys: `hack_config` (`portal` or `hack`; locked once the run has
  started), `hack_mode` (`ask` or the hack's mode id) and `hack_rnd` (`-1` asks; otherwise the bit mask of the hack's own randomizer
  switches). "Portal configuration" shows a mode picker and the switches; "Hack configuration" greys the keys the hack decides
  (`rules.owned`) with the reason "Set by <hack>". On any other game the three keys go out as their defaults and no card is shown.

## Common settings

### A. Story and progress

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Story mode | `free_mode` | `false` (together) | `true` is individual: the story no longer needs both players. Each player has their own story (no story flag is synced), HMs, TMs, key items and gift Pokémon are each player's own, and a solo trainer battle gives the full prize. A Reunite makes the stories one again; setting back to `false` is refused while they differ. Not a cheat; never flags the save. Wild 2v2, trades and pair battles still need nearness. A together-slot save that was last the guest of a host playing "together" and is now alone in a room stays together |
| Together radius | `together_tiles` | `6` | `0` to `12` tiles (`0` = same map, any distance). Drives wild 2v2, the gate of one-time events and the pair-battle invitation |
| Tether | `leash_tiles` | `0` (off) | `0` or `2` to `12` tiles. Nobody may walk more than N tiles (Chebyshev distance) from another player: a step is refused only if it leaves the walker more than N tiles from a player and farther than now, so a stretched tether can always shrink. With three players every pair stays within N. With a value at or under `together_tiles` the players always count as together. Doors, warps, Fly and a blackout take the partner along; the Menu offers "Go to my partner" once the tether has been stretched for a while. Hidden for "Play alone" |
| Tether shape | `leash_shape` | `"radius"` | `"box"`: the screen box of the "One view" layout. A partner may not end a step outside 6 tiles left or right and from 3 tiles above to 4 below Player 1; Player 1 is held too when a partner stands at the trailing edge. With three players each partner is checked against Player 1. Needs `leash_tiles` 2 to 12 (N is then only the switch) |
| Dialogue | `dialogue` | `"both"` | `"both"`: a text box of a shared scene advances once both players pressed on it; each reads at their own pace and sees "..." until the partner presses. `"either"`: either player skips, one press advances the box in both games. Menus of a shared scene always wait for both answers. Applies only while together |
| Answers that differ | `answer_conflict` | `"agree"` | `"agree"`: both must answer the same; otherwise neither applies, both are told "You must both answer the same" and answer again. `"host"`: the host's answer counts in both games and the other player is told. A menu of a shared scene waits for both answers while together; an NPC menu that only one game runs does not wait |
| Story moments | `story_follow` | `"auto"` | `"auto"`: every story moment is one scene in both games or waits (the partner's game must be free and on the same map). A story door opens only with the partner on screen; the partner's character walks to it and takes it, and whoever went first waits held on the far side. `"ask"`: also nothing starts without the partner's Go ("Waiting for Player 2 to accept..."; the partner is asked "Player 1 wants to go on with the story (zone). Go on?"). An arrival scene that continues a crossing needs no second Go. Story mode "together" only |
| Siblings (FireRed, LeafGreen, Radical Red) | `siblings` | `"same"` | `"same"`: the second player takes the first one's gender in the intro. `"mixed"`: each keeps the gender they choose and the partner's small overworld sprite follows the partner's real gender. Shown with a "Why?" tag on Emerald and the other games, where the client ignores it. The intro reads it at connect |

### B. Pair battles

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Pokémon per player | `per_player` | `3` | `1` or `2`: the game's own choose-half screen lets each player pick up to 3, and only the first N picks battle (the player is told); a wild pair battle takes the first N standing. More than 3 is impossible: the engine's multi battle has 3 slots per player |
| Last Pokémon turn by turn | `last_mon_turns` | `false` | `false`: the player on whose side the Pokémon stands chooses every turn, and a player with no Pokémon left watches. `true`: when the pair has one Pokémon left, a different player chooses its action each turn |
| Friendly fire | `friendly_fire` | `true` | `true`: Earthquake, Magnitude, Explosion, Self-Destruct and Teeter Dance hit the partner, as in the original (Surf never does in Gen 3). `false`: those moves skip the attacker's partner; the opponents' own spread moves still hit their partner |
| Fleeing (wild pair battles) | `pair_flee` | `"anyone"` | `"anyone"`: if the game's formula succeeds for either player, the battle ends for both. `"both"`: a player choosing RUN while the partner chose something else fails ("Can't escape!") and the turn goes on; when both choose RUN each gets the game's try |
| Bag items in pair battles | `items` | `"yes"` | `"wild_only"`: against trainers the bag is closed ("Items can't be used now"); wild pair battles keep the bag, Poké Balls included |

### C. Wild Pokémon and captures

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Capture with two wild Pokémon | `capture` | `"free"` | `"free"`: either player throws at either wild Pokémon and chooses the target as with a move. `"one"`: fourth-generation rule, no throw while two wild Pokémon stand. The caught Pokémon goes to whoever throws the Ball |
| Wild pairs | `wild_pairs` | `100` | `0` to `100` in steps of 10: the chance that a wild encounter met together is a 2v2; the rest are the finder's original 1 against 1 |
| Shiny odds | `shiny` | `"gen3"` (1/8192) | `"gen6"` (1/4096) and `"charm"` (1/1365): the stub rerolls the personality of wild Pokémon (grass, water, caves, Rock Smash, fishing) up to 1 or 5 more times while not shiny. Outbreaks, static encounters and the first Feebas keep 1/8192 |
| Encounter rate | `encounter_rate` | `100` | `25` to `300` % in steps of 25: scales the game's encounter roll |
| Even tables | `wild_even` | `false` | `true`: every slot of an area's table (and of each rod) equally likely |
| Catch bonus | `catch_mult` | `100` | `100`, `150` or `200` %: each species' catch rate, at most 255 |
| Wild levels | `wild_level` | `0` | `-5` to `+10` levels on every wild table (clamped to 1-100); Feebas, outbreaks and static encounters keep theirs |
| Wild levels scaled to the party | `wild_scaled` | `"off"` | `"average"` or `"highest"` of this game's party: wild tables are raised to it, never lowered, plus `wild_level` |

### D. EXP and levels

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Experience | `exp` | `"original"` | `"original"`: split among participants as in the game, switch trick included. `"half"`: the total is split 50/50 per player, then among each one's participants |
| Exp. Share | `exp_share` | `"held"` | `"none"`: the held Exp. Share does nothing. `"party"`: every Pokémon in the battle gains EXP (and EVs) as if it held an Exp. Share, with nothing to hold; Eggs, fainted and level 100 Pokémon gain nothing. Those who fought share half of the EXP, the whole party shares the other half, so the total is the game's own. As a pair, only the Pokémon each player brought to the battle. As a pair, a holder splits only its own player's share; the partner's fighters keep theirs |
| EXP multiplier | `exp_mult` | `100` | `25` to `200` % in steps of 25, applied where the game computes each Pokémon's EXP, alone and as a pair |
| Pair EXP | `exp_pair` | `175` | `100` to `200` % in steps of 25, only in pair battles. At `100` a pair player gets about half of a solo player's EXP per battle; `175` keeps the pair within about one level of a solo player at every leader |
| EXP per player | `exp_p1`, `exp_p2` | `100` | `50` to `200` % in steps of 25: each player's EXP in every battle, on top of the multiplier |
| Level cap | `level_cap` | `"off"` | `"boss"`: the cap is the strongest Pokémon of the next leader, Elite Four member or Champion (Roxanne 15 up to the Champion 58 with 8 badges; none after the game is cleared), each game by its own badges |
| Level cap margin | `level_cap_margin` | `0` | `-5` to `+5` levels added to the cap |
| Level cap effect | `level_cap_effect` | `"half"` | `"half"` or `"quarter"`: EXP is multiplied by 0.5 or 0.25 at the cap. `"hard"`: no EXP past the cap |
| EVs | `evs` | `"original"` | `"none"`, or `"double"` (Pokérus doubles on top) |
| Trade evolutions | `trade_evo` | `"trade"` | `"also"`: Kadabra, Machoke, Graveler and Haunter also evolve at level 37, and the trade items (King's Rock, Metal Coat, Dragon Scale, Up-Grade, Deep Sea Tooth and Scale) can also be used like a stone |
| Traded EXP bonus | `traded_bonus` | `true` (x1.5) | `false` removes the bonus |

### E. Money

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Prize split | `prize_split` | `50` | `0` to `100` in steps of 10: Player 1's (the host's) share of the prize money and of Pay Day; Player 2 gets the rest |
| Money multiplier | `money_mult` | `100` | `50` to `200` % in steps of 25: trainers' prize money, alone and as a pair |
| Money lost | `money_loss` | `50` | `0` to `100` % in steps of 25 of the original loss (which is half the money): what a lost pair battle costs |
| Shop prices | `shop_price` | `100` | `50` to `200` % in steps of 25: every item's price; selling still gives half of it |

Each game keeps its own wallet; `prize_split` and `money_mult` balance the two.

### F. Items, legendaries and trades

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Unique legendaries | `legendaries` | `"each"` | `"each"`: each player can catch their own, like the fossils. `"thrower"`: only the one of whoever captures or defeats it; the encounter closes for both. Outside battle the host's rule applies |
| Reusable TMs | `tm_reusable` | `false` | `true`: a TM is not used up when taught (move tutors were never items) |
| Forgettable HMs | `hm_forget` | `false` | `true`: HM moves can be replaced like any other, in battle, on evolution and in the summary |
| HMs from the bag | `hm_bag` | `false` | `true`: Cut, Rock Smash, Strength, Surf, Waterfall and Dive work with the HM in the bag and no Pokémon knowing it; badges are still needed. Fly and Flash still need a party Pokémon |
| Both bikes | `both_bikes` | `false` | `true`: a player with one bike gets the other. Not available on FireRed and LeafGreen |
| Trades | `trades` | `"both"` | `"items"`, `"pokemon"` or `"off"`: what the trade menu offers; duels and Reunite stay |
| Held item restored | `held_restore` | `false` | `true`: a held item used up in a battle is back on its Pokémon afterwards |

Items on the ground and gift Pokémon always go to whoever picks them up or is given them.

### G. Pokédex

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Pokédex "seen" | `seen` | `"viewer"` | `"viewer"`: in a wild pair battle both see both wild Pokémon; in a 1 against 1 only the one who fights. `"shared"`: while together in a room, every species either game marks "seen" reaches the partner's Pokédex too (message `dx`); Spinda's and Unown's seen form is not carried. "Caught" always stays the thrower's |
| National Pokédex | `national_dex` | `false` | `true`: from the start. Off takes it back only before the game is cleared |

### H. Difficulty

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Trainer level | `trainer_level` | `0` | `-10` to `+10` levels on every trainer's Pokémon (clamped to 1-100); the `boss` level cap follows it |
| Levels scaled to the party | `level_scale` | `"off"` | `"average"` or `"highest"` of this game's party: trainer parties are raised to it, never lowered, plus `trainer_level` |
| Opponent AI | `trainer_ai` | `"original"` | `"smart"` (bad-move, faint and viability checks for every trainer) or `"random"` (as a wild Pokémon). Wins over `ai_level` while it is not `"original"`. In an Emerald pair battle each opponent runs its own trainer's flags plus the doubles script (`original` = own flags + 0x80, `smart` = 0x87, `random` = 0x80); FireRed has no doubles script |
| Battle style | `battle_style` | `"option"` | `"set"`: Set style is forced |
| Battle clauses | `clause_ohko`, `clause_evasion` | `false` | One-hit KO moves always fail; Double Team and Minimize do nothing. Both sides |
| Opponent level | `ai_level` | `"original"` | `very_easy`, `easy`, `original`, `hard`, `extreme`, `custom`. Writes each trainer's AI flags from the level and the trainer's category (`lua/data/**/trainer_cats.lua`). On Radical Red a branch of the game's trainer-AI lookup is removed while the level is not Original. See "Opponent levels" below |
| Opponent level by category | `ai_cat_route`, `ai_cat_gym`, `ai_cat_leader`, `ai_cat_rival`, `ai_cat_evil`, `ai_cat_elite`, `ai_cat_post` | `"original"` | The values of `ai_level` except `custom`; read only when `ai_level` is `custom` |
| Extreme+ in pair battles | `ai_plus` | `true` | When the level is Extreme, pair (2v2) battles use the improved AI; `false` plays Extreme in every battle. Experimental. Offered on every Emerald, FireRed and LeafGreen dump the mod supports, in every language, and on Radical Red 4.1; not listed in an alone slot because it acts in pair battles only |

**Opponent levels.** The levels each game really has:

| Game | Real levels | Levels the game limits (and what it plays) |
|---|---|---|
| Emerald | Very Easy, Easy, Original, Hard, Extreme, and Extreme+ in pair battles | None |
| FireRed and LeafGreen | Very Easy, Original, Hard, Extreme, and Extreme+ in pair battles | Easy plays Original |
| Radical Red 4.1 | Very Easy, Easy, Original, and Extreme+ in pair battles | Hard plays Original. Extreme plays the game's own AI in single battles and Extreme+ in pair battles (the Custom categories on Extreme play Original) |

A level a game does not have stays on the row, can be picked and opens a notice with the reason; the Custom categories follow the same
table.

**Hard badge.** A run that plays the game's top real level the whole way earns a badge, shown on the Saves screen's run card, on the
slot's line of the library card and as a tag on the game's cover. The top level is Hard on Emerald, FireRed and LeafGreen. On Radical
Red 4.1 the top real level is Original, so the badge (and its two achievements, the 4-badges one and the Champion one) is earned only
by a run that played Extreme+ in its pair battles the whole way; the Extreme+ achievement also needs the partner in the room when the
Champion falls. A save that begins at the top level carries a small run record (`lua/lib/runrec.lua`) written on both hosts at the
first pair battle; when the credits roll it decides the badge:

| What happened | Badge |
|---|---|
| The top level from the first battle to the credits, nothing lowered | `Hard` |
| The level was lowered on the way, a rule was made easier, or the hack mode changed | `Hard*` |
| A cheat was ever on, or the game was not started from the first frame | none |
| A manual load of a save (Checkpoint menu, a request the host accepted, a pick in the load list) | none |
| An automatic reload (reconnecting after a drop, Continue, the wipe retry) | kept |

### I. Quality of life

The `own_*` options are personal and stored per device. The rest are shared.

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Run and bike indoors | `own_indoors` | `"original"` | `"run"`, or `"both"` (run and ride the bike indoors) |
| Text speed | `own_text_speed` | `"option"` (the game's Options menu) | `"slow"`, `"mid"`, `"fast"`. Fast is instant on Radical Red. Shared across slots |
| Automatic text advance | `own_text_auto` | `0` (off) | `0` to `5` seconds; field text boxes only, never in a shared scene |
| Battle animations | `own_battle_anim` | `"option"` (the game's Battle Scene option) | `"off"` |
| Auto-run | `own_autorun` | `false` | `true`: the character runs by default and B walks |
| Renew Repel | `own_repel_renew` | `false` | `true`: a Repel about to end is renewed from the bag, same kind |
| Watchable battles | `own_watchable` | `true` | `true`: the partner may watch this player's solo battles (the viewer's panel shows the fighter's lead Pokémon, HP and result). `false`: the partner is told the player does not want to be watched |
| Achievements | `own_achievements` | `true` | Records this player's achievements. Not shown in the portal |
| Heal cooldown | `conv_heal_cooldown` | `300` | `0` to `900` seconds in steps of 5 between two heals of "Heal the party anywhere" |
| Egg hatching | `egg_hatch` | `100` | `100` or `200` % |
| Egg probability | `egg_rate` | `100` | `100` or `150` % |
| Safari Zone steps | `safari_steps` | `500` | `500`, `1000` or `0` (unlimited) |
| Safari Zone Balls | `safari_balls` | `30` | `30` or `60` |

### J. Challenges

Challenge settings are decided at creation: they can change freely until the game has started, then the rule lock above applies.

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Permadeath | `permadeath` | `false` | A fallen Pokémon goes to the box of the fallen; on Radical Red it stays in the party at 0 HP, and you may leave it in the PC |
| One encounter per area | `first_encounter` | `false` | Per player, from the first Poké Ball. Flees and static encounters spend the area at the battle start. With Soul Link, an area where a wild battle ended without a catch is failed for the pair, kept in the save and sent to the partner, whose Pokémon met there is buried as linked |
| Gifts count as encounters | `gifts_count` | `false` | A Pokémon that joins the party outside a battle spends its met area (never before the first Poké Ball) |
| Duplicates clause | `dupes_clause` | `false` | A species the player already has cannot be caught again |
| Shiny clause | `shiny_clause` | `false` | Shiny Pokémon are exempt from the one-encounter rule |
| Mandatory nickname | `nickname` | `false` | The naming screen after every catch |
| Species clause between parties | `species_clause` | `false` | No species repeated between the two players' parties |
| Unique primary type | `unique_type` | `false` | A wild Pokémon whose primary type a party Pokémon of this player or of the partner has cannot be caught |
| Monotype | `mono_p1`, `mono_p2` | `"any"` | One type per player (`"any"` or any of the 17 types); applies to catches only |
| Whole-party faint | `wipe` | `"whiteout"` | `"retry"`: when both parties faint in a pair battle, retry from the last save together (pair battles only) |
| Pokémon Centers | `centers` | `"unlimited"` | `"none"`; `"limit"`: the heal is undone once the save's own Pokémon Center counter is over `centers_max`; `"city"`: one heal per town |
| Center limit | `centers_max` | `10` | `0` to `30`, used by `centers` = `"limit"` |
| Lives | `lives` | `0` (off) | `0` to `50`: every fallen Pokémon costs one life (counted from the fallen marks, never stored). At 0 one notice is shown and the game goes on. The OBS feed carries `lives` and `lives_max` |
| Lives per badge | `lives_badge` | `0` | `0` to `5`: lives added per badge |
| Soul Link | `soul_link` | `false` | Pokémon are bonded by met area; when one falls, its linked Pokémon falls too. Unavailable in an alone slot. Includes the box of the fallen |

### K. Final Duel

| Setting | Key | Default | Values and effect |
|---|---|---|---|
| Final Duel | `final_duel` | `true` | Two champions in Littleroot Town can invite each other to a duel. It can be declined and repeated; there is no prize or penalty, and a private win counter. `false`: never offered |
| First duel a double | `final_duel_first_double` | `true` | The first duel (of either player) is mandatorily a double. `false`: it is chosen too |

## Randomizer

The randomizer (`lua/lib/randomizer.lua`) is a challenge setting decided at creation: its keys change only before the first Pokémon is
received. Afterwards the save keeps them and a change (or a guest's request) is refused with "The randomizer is fixed once the game
has started". Both games plan the same tables from the same seed with a PRNG of their own; nothing is written at the defaults. All
keys default to `"off"`.

| Key | Values and effect |
|---|---|
| `rnd_wild` | `total`: each species of a wild table becomes another. `similar`: base stat total within 10 %. `scaled`: a base stat total that fits the table's level band (ceiling `240 + 8 x` the highest level, floor 55 % of it); Emerald and FireRed only |
| `rnd_wild_style` | On top of `rnd_wild`: `zone_type` (one type per area), `global` (a 1:1 map), `all` (every species at least once) |
| `rnd_legend` | `on`: a legendary is replaced only by a legendary (needs `rnd_wild`) |
| `rnd_starters` | `total`, or `types` (a Grass, a Fire and a Water first stage that evolves). The rival's starter follows |
| `rnd_trainers` | `total`, or `similar`: every trainer Pokémon |
| `rnd_leaders` | `type`: leaders and the Elite Four keep a themed type (needs `rnd_trainers`) |
| `rnd_held` | `on`: trainers' held items (needs `rnd_items`) |
| `rnd_abilities` | `total`, or `family` (an evolution line keeps the same pair) |
| `rnd_types` | `total`, or `family`; a single-type Pokémon stays single-type |
| `rnd_moves` | Level-up moves: `total`, or `type` (half of them of the Pokémon's own types) |
| `rnd_tms` | TM and tutor compatibility: `random`, or `full` (every Pokémon learns all). HMs never change |
| `rnd_evos` | `random`: evolution targets of similar base stat total, same method and level |
| `rnd_evo_type`, `rnd_evo_stages`, `rnd_evo_change` | `on` each, on top of `rnd_evos`: an evolution shares a type with its source; a line keeps its number of stages; impossible evolutions (trade, items) are made reachable |
| `rnd_stats` | `shuffle` within an evolution line, or `random` with the same total |
| `rnd_items` | Items on the ground, shuffled: `balls`, or `hidden` (hidden items too). Key items and HMs stay |
| `rnd_seed` | `0`: the room's seed (drawn by the host into `rnd_room`); `1` to `999`: the players' own number |
| `rnd_ours` | `on`: the mod's randomizer instead of the hack's own (Radical Red) |

Species of legendaries and Shedinja never come out of a draw unless `rnd_legend` is on.

Implemented in the engine but not offered in the portal (their entries are hidden, never sent, and played at their defaults): `rnd_start_moves`
(`damaging`: four damaging moves at the start), `rnd_ban_moves` (`on`: no OHKO move, Dragon Rage or Sonic Boom drawn),
`rnd_metronome` (`on`: Metronome only), `rnd_trades` (`given`, or `both`: each NPC trade gives, and optionally asks for, another
Pokémon), `rnd_tm_moves` (`on`: the 50 TM moves are shuffled among TM01-50), `rnd_statics` (`gifts`, or `all`: gifts, eggs and, with
`all`, static battles get another species, the same in both games) and `rnd_shops` (`on`: every Poké Mart sells other items, never a
key item, an HM or a free item). `ai_pair` (`level`, or one level for all pair battles) is also hidden.

The randomizer's **spoiler log** (`randomizer.lua` `M.log`) is a plain text built from the rules in force, the plan and the original
tables: the starters, in-game trades, wild Pokémon of each encounter table, each trainer's party, changed types and evolutions. Two
players with the same rules read the same bytes. The portal shows it from Settings > Common settings > "Spoiler log..." (only while the client
reports a non-empty `rnd_log`), behind a warning the player must confirm.

## Convenience

None of these flag the save. They are personal; the portal calls `Coop:heal_party()`, `Coop:open_pc(items)` and
`Coop:set_rule(key, value)`.

| Setting | Key in `rules.lua` | Default | Effect |
|---|---|---|---|
| Heal the party anywhere | `conv_heal` (cooldown `conv_heal_cooldown`, default 300 s) | Off | The game's native heal with its jingle; refused during the cooldown |
| Infinite Repel | `conv_repel` | Off | The Repel counter is kept up while the rule is on |
| PC from anywhere | `conv_pc` | Off | The native Pokémon storage and item storage |
| Rare Candies up to the level cap | `conv_candies` | Off | 99 Rare Candies while `level_cap` is on; a candy does nothing at or over the cap. Only offered with the level cap active |

The catalog keys of these rows are `heal`, `pc`, `repel` and `candies` (Convenience group `convenience`).

## Cheats

Cheats create resources from nothing or break a rule. They need cheat mode and flag the save permanently. A setting belongs here when
it creates resources, skips a game requirement, tilts a roll beyond the official range or edits Pokémon data outside the game's
mechanisms. Many numeric Common settings stop at a ceiling with official precedent (EXP x2, shiny 1/1365, money x2, 100 % prize
split); going past it would be a cheat.

| Setting | Key | Effect |
|---|---|---|
| Cheat mode | `Coop:enable_cheat_mode(text, accepted)` | Type "enable cheat mode" and accept the warning |
| Unlimited Rare Candies, no cap | `cheat_candies` (catalog key `rare_candies`) | Keeps 99 in the bag. With the level cap active, use the Convenience candies instead |
| Money | `cheat_money(amount, add)` (catalog key `money`) | Give or set money |
| Guaranteed fleeing | `cheat_flee` (catalog key `flee`) | Running from a wild battle always works; wild battles only |
| Give items | `cheat_give_item(id, n)` | Any item, any quantity |
| Infinite Poké Balls | `cheat_balls` | Keeps 99 each of Poké Balls, Great Balls and Ultra Balls |
| Badges | `cheat_badge(i, on)` | Give or take one badge at a time |

## Profiles

A profile is a named group of values for catalog entries (`portal/project/profiles.gd`), applied from the **Profiles** card at the
top of the Common page with **Apply profile...**. Applying always opens a confirmation that lists every option that changes (name,
current value, new value) and the values the profile leaves out, with the reason; nothing changes before the player confirms.

- Only live catalog keys apply. A key that is not in the catalog or not live is skipped and listed; a number out of range is clamped.
- The host applies shared keys directly; a guest sends the host a request for each shared key. `own_*` keys are the player's own.
- A profile is a template. It seeds the values of a slot nobody has started: a new slot starts from it, and an empty slot takes it on
  top of what it holds. It never changes a slot whose game has started. The `own_*` values a profile names belong to the portal, not
  the slot.
- "At creation" keys (`rnd_*`) are skipped with the reason "fixed once the game has started" once the game has started.
- Cheat profiles appear only when cheat mode is already on; applying one never turns it on.
- **Original** puts every live key of the Common and Convenience pages back at its default.

| Profile | Values it names |
|---|---|
| Original | Every live Common and Convenience key at its default |
| Recommended co-op | `tm_reusable`, `hm_forget`, `hm_bag` on; `own_indoors` run; `own_text_speed` fast; `own_repel_renew` on; `exp_pair` 175 |
| Relaxed | Recommended, plus `friendly_fire` off; `shiny` `gen6`; `encounter_rate` 50; `exp_mult` 150; `money_mult` 150; `evs` none; `money_loss` 0; `trainer_level` -3; `own_autorun` on |
| Challenge | `level_cap` boss with the `half` effect; `trainer_level` +3 and `ai_level` hard; `items` wild only; `battle_style` set; `clause_ohko`, `clause_evasion` on; `exp_share` none |
| Soul Link | `soul_link`, `permadeath`, `first_encounter`, `dupes_clause`, `shiny_clause`, `nickname` on; `trades` items; `items` wild only; `level_cap` boss with the `hard` effect; `wipe` retry |
| Soul Link, randomized | Soul Link, plus the ten `rnd_*` options on (`total`, `random`) and `rnd_seed` 0 |
| Easy | `trainer_level` -3; `ai_level` easy; `money_loss` 25 |
| Hard | `trainer_level` +3; `ai_level` hard; `battle_style` set |
| Nuzlocke | `permadeath`, `first_encounter`, `dupes_clause`, `shiny_clause`, `nickname` |
| Hardcore Nuzlocke | Nuzlocke, plus `items` wild only; `battle_style` set; `level_cap` boss, `hard` effect, margin 0 |
| Randomlocke | Nuzlocke, plus the ten `rnd_*` options (total, random) and `rnd_seed` 0 |
| Monolocke | Nuzlocke (the players pick `mono_p1` and `mono_p2`) |
| Super Nuzlocke (lives) | `lives` 20, `first_encounter`, the ten `rnd_*` options, `rnd_seed` 0 |
| IronMON Standard | `permadeath`, `first_encounter`, the ten `rnd_*` options, `rnd_seed` 0, `rnd_items` balls |
| IronMON Ultimate | Standard, plus `battle_style` set |
| IronMON Kaizo | Ultimate (its own rules are honor rules) |
| IronMON Survival | Kaizo, plus `centers` limit, `centers_max` 10 |
| Apprentice short on time (cheats) | `rare_candies`, `money` |
| Sandbox (cheats) | `rare_candies`, `money`, `flee` |

The named challenges (profiles marked `"challenge": true`) carry the community's name, a `credit` line and an `honor` list: the
canonical rules no software enforces. The card shows the description, the credit, the honor checklist and the line "Community
challenge names; not affiliated with their creators." Every one is also the start of a custom configuration (apply, change,
export). The applied preset's id is stored with the settings (`preset`) so the card, the OBS feed's `honor` list and the portal
agree. "Balls only against leaders, Elite Four and champion" has no option of its own; Challenge and Soul Link use `items` "wild
only", which is stricter.

### Exporting and importing configurations

The Profiles card has **Export...** and **Import...** buttons.

- **The file** is a JSON with `schema` (an integer that only goes up if the structure changes; currently 1), `catalog` (the
  version of the settings catalog), `game`, `name`, two blocks `common` (the Common and Convenience keys) and `cheats`, and
  `integrity.sha256`. Only values that differ from the defaults are written, so an export of the defaults is empty. The `cheats`
  block is written only when cheat mode is already on.
- **The string** is `MJ1:` plus base64url (no padding) of the deflated JSON, to paste in a chat. The dialog also draws a QR code
  (`qr.gd`) when the string is short enough. A plain JSON pasted instead of the string is accepted too.
- **On import** nothing changes before the player confirms a list of the changes. Unknown keys are ignored with a notice; a key the
  file does not name keeps its default (an import replaces the Common and Convenience settings); an out-of-range number is clamped
  with a notice; a `schema` greater than the portal's is rejected ("comes from a newer version"); a damaged string (cut, edited, bad
  hash, too big to inflate) is rejected with a sentence.
- Shared and "at creation" keys behave as in profiles: a guest's shared keys become requests to the host, and `rnd_*` keys are
  skipped once the game has started.
- A non-empty `cheats` block is never applied silently. With cheat mode off only the common part is offered ("Import without the
  cheats") and the cheats are named. With cheat mode on the import asks a second time, naming the cheats. An import never turns cheat
  mode on.
- `integrity.sha256` detects a damaged file; it is not a security measure.

## Portal preferences

These settings change the portal only. They are stored in `portal.cfg` (under `user://`), never reach the game or the partner, and
never flag the save. A window on seat 2 or 3 keeps its own `portal.cfg` (see "Players on this computer").

### Language

| Setting | Values | Default |
|---|---|---|
| Language (`[portal] language`) | Automatic, English, Spanish, French, German, Italian, Russian, Portuguese (Brazil), Polish, Turkish, Indonesian | Automatic |

Automatic follows the system language (`OS.get_locale_language()`) when the app has it and uses English otherwise (any Portuguese
gets the Brazilian table; old Android's `in` counts as Indonesian). Each
player picks their own; two players may read the portal in different languages in the same room. A change applies without a restart.
Every language but English and Spanish is a machine translation: the picker shows "Machine translation" after their names, the language row shows
a tag when one is active, and About repeats it. About has a "Report a translation" button in every language but English, which
opens the issue form (`.github/ISSUE_TEMPLATE/translation.yml`) in the browser with `language` and `screen` filled in; the
portal sends nothing itself.

Every label, button, message, notice, settings row, profile name, alert and OBS page label is translated. Staying in English: the
crash report body, the OBS server's HTTP replies, the relay protocol and its reasons, log lines, ROM and hack names, and the
on-screen key labels. A missing translation shows English. `node portal/lang.mjs check` and `node portal/check.mjs ui` fail on a
missing or extra key, a placeholder mismatch, an untranslated string not in `portal/project/lang/same.json`, a character the pixel
font cannot draw, or a label that does not fit at the smallest windows (720x480 and 720x1600 logical). Tests pin the language with
`COOP_PORTAL_LANG=<code>`.

The in-game messages (`lua/data/text/`) follow the ROM's language, not this setting: an app in Russian with an English ROM shows
English messages inside the game.

**Fonts.** The reading face, Atkinson Hyperlegible Next, covers Latin; Cyrillic comes from Noto Sans cut down to what Atkinson lacks
(`fonts/NotoSansCyrillic-*.ttf`, made by `tools/subset-font.py`). The pixel face (`pixel_font.gd`) is drawn by hand.

**Adding a language**, in this order:

1. `node portal/lang.mjs extract`, then copy `project/lang/en.json` to `project/lang/<code>.json` and translate the values. Keep
   `%s` and `%d` in their order, leading and trailing spaces and line breaks; there are no plural forms, so word around counts. A
   word that is the same as in English goes into `project/lang/same.json`.
2. Add the code to `CODES`, `MACHINE` (until a native speaker has read it) and `NAMES` in `project/lang.gd`, to `CODES` in
   `lang.mjs`, to `LANGUAGE_NAMES` in `project/report_link.gd`, and its texts to `TEXT` in `project/phone/pad.js`.
3. Draw the characters `node portal/lang.mjs check` reports as missing in `project/pixel_font.gd`. If the reading face lacks the
   script too, add a fallback font in `ui_theme.gd`, with its licence in `licenses/`, `NOTICE.txt` and `export.sh`.
4. Run `node portal/lang.mjs check`, `node --test portal/lang.test.mjs` and `node portal/check.mjs ui`; shorten any label that does
   not fit.

**Corrections from a native reader** come through "Report a translation" (Settings > About) or an issue: the screen, the text shown
and the text it should be. The fix is the value in `project/lang/<code>.json` (the key is the English text); run the checks of step
4. Once a native speaker has read a whole table, take its code out of `MACHINE`.

### UI size, theme and look

| Setting | Key | Values | Default |
|---|---|---|---|
| UI size | `[portal] ui_size` | `small` (x0.75), `normal` (x1.0), `large` (x1.5) | `normal` on a phone or tablet, `small` on a PC |
| Theme | `[ui] theme` | `system`, `dark`, `light` | `system` (falls back to dark where the OS gives no answer) |
| Contrast | `[ui] contrast` | `standard`, `high` | `standard` |
| Text scale, style | `[ui] text_scale`, `style` | Style: Modern, Pixel or Full pixel | Own rows in Settings |
| Settings level | `[ui] settings_level` | Basic, Advanced | Own row in Settings |
| Setup | `[portal] setup`, `[portal] default_profile` | `done` or `skipped` once the first-run assistant ended; the starting profile it picked | Not set. No row: Settings > About > "Run setup again" |
| Tutorial seen | `[portal] tutorial_seen` | Set once the tutorial slideshow was seen; it gates nothing | Not set. No row: Settings > About > "Show the tutorial again" |

- UI size multiplies the PC scale (`ui_scale.gd` `desktop_px_per_unit`: one screen pixel per UI unit at 96 dpi, times the monitor's
  density, times this value, never fewer than 1366x768 units when the window has the pixels). It applies live and is per device. A
  stored pick is kept; with no stored value the device default applies (`ui_size_v2` marks that). An unknown value reads as the
  device default. Any text is at least 14 units.
- On phones and tablets the same three values move in steps of 0.5 device pixels per unit (`ui_scale.gd` `handheld_steps`); Large
  stops where the short side would show fewer than 320 units, and on some phones Normal and Large are equal.
- `COOP_UI_THEME` and `COOP_UI_CONTRAST` override the stored theme and contrast (for headless runs and tests).
- Every Settings drop-down limits its popup to the view's height, so a long list scrolls.
- The story panel (progress and what to do next) sits over the game picture as a narrow card in the top-right corner ("Story
  40% / 55%", you first); on an upright phone it is the full card in the strip under the picture. It follows the partner
  indicator's place option, where only "top" becomes the corner.

### Device options

Each has a row at the level shown (Basic or Advanced) with an info button.

| Setting | Key | Values | Default | Page, level |
|---|---|---|---|---|
| Spacing | `[ui] density` | `comfortable`, `compact` (spacing 8/8/10/10 instead of 12/12/16/16) | `comfortable` | General, Advanced |
| Date format | `[ui] date_format` | `locale`, `iso` (save lists) | `locale` | General, Advanced |
| Reduce motion | `[ui] reduce_motion` | on/off | off | General, Advanced |
| Background | `[ui] background` | `animated`, `still` (one frame), `off` (a flat ground); Reduce motion and high contrast turn `animated` into `still` | `animated` | General, Advanced |
| Notice time | `[ui] toast_secs` | 2-8 s, step 1 | 3 | General, Advanced |
| Ask before leaving a game | `[portal] confirm_quit` | on/off | on | General, Advanced |
| Offer a room code from the clipboard | `[portal] clipboard_code` | on/off (only when the whole clipboard is a code) | on | Network, Advanced |
| Achievement notices | `[achievements] toasts` | on/off (the record is kept either way) | on | My game, Advanced |
| Starting settings of a new game | `[portal] default_profile` | none or a profile without cheats | none | Rules head, Advanced |
| Picture size | `[video] scale` | `fit`, `integer` | `integer` on a PC, `fit` on a handheld | Sound and window, Basic |
| Picture edges | `[video] filter` | `sharp`, `smooth` | `sharp` | Sound and window, Advanced |
| Screen filter (from the release after 0.1.0-alpha.1) | `[video] screen_filter` | `none`, `lcd` (LCD grid), `scanlines`, `soft` (softer pixels), `gba` (GBA screen colors), `warm` (warmer light) | `none` | Sound and window, Basic |
| Screen filter strength (from the release after 0.1.0-alpha.1) | `[video] filter_strength` | 20-100 %, step 10 | 60 | Sound and window, Advanced |
| Picture position on a tall screen | `[video] position` | `top`, `centre` | `top` | Sound and window, Advanced |
| Keep the screen on | `[video] keep_screen_on` | on/off | on | Sound and window, Advanced |
| Clips of the last moments, without sound | `[video] clips` | `off`, `15`, `30` (seconds "Save a clip" keeps in memory; 0 MB, 23 MB, 46 MB) | `15` on a PC, `off` on a phone | Sound and window, Advanced |
| Mute in the background | `[audio] mute_background` | on/off (a seat that listens in all windows keeps its sound) | on | Sound and window, Advanced |
| Mute while fast-forwarding | `[audio] mute_fast` | on/off | off | Sound and window, Advanced |
| Haptic length | `[touch] haptic_ms` | 5-60 ms, step 5 | 20 | Touch controls, Advanced |
| Hold to open the menu | `[gamepad] menu_hold_s` | 0.4-2.0 s, step 0.1 | 0.8 | Controller, Advanced |
| Wait when assigning a button | `[gamepad] listen_s` | 4-15 s | 8 | Controller, Advanced |
| Axis press threshold | `[gamepad] axis_on` | 30-90 %, step 5 | 50 | Controller, Advanced |
| Axis pick when assigning | `[gamepad] axis_assign` | 40-90 %, step 5 | 60 | Controller, Advanced |

### Sound and window

The **Sound and window** page (between Extras and OBS view) is stored in the `[sound]` section of the window's own `portal.cfg`, so a
window on seat 2 or 3 keeps its own under `user://seat<N>/`. It is not part of a profile export.

| Setting | Key | Values | Default |
|---|---|---|---|
| Sound output device of this window | `device` | The audio server's list | "Default" (a saved device that is gone falls back to it quietly; its name stays in the file) |
| Mute this window's sound | `mute` | on/off | off |
| Volume | `volume` | 0-100 % (the Master bus, in dB) | 100 |
| Game volume | `volume_game` | 0-100 %, step 5 (the game's sound, each seat's and a phone seat's included) | 20, so voice chat is heard over it |
| Interface sounds volume | `volume_ui` | 0-100 %, step 5 (the alert tones) | 100 |
| Voice chat volume | `volume_voice` | 0-100 %, step 5 (the remote voices after their gain, combined with the per-player 0-200 % volume) | 100 |
| Full screen (desktop only) | `fullscreen` | on/off. F11 toggles and remembers it; it does nothing on Android | off |

The three volumes are buses (`GameVol`, `UiVol`, `VoiceVol`) that send to Master, so Volume and Mute apply to all three; the
microphone test is outside them. The in-game Menu has a **Mute this window** / **Unmute this window** button that flips `mute`.

### Screen filters and borders

From the release after 0.1.0-alpha.1. Both change only how this device shows the game: the game, the save and your partner are not touched, and saved pictures and clips stay clean.

- **Screen filter** is drawn over the game picture only (not over menus, notices or the keys). With `none` the picture is exactly the game's. The grid and the scanlines are at full strength from two screen pixels per game pixel and fade out below that.
- **Borders** (the button under the picture settings) is your own library of pictures drawn around the game. It is kept in `user://library/` (`library.json` and one folder per border), for every seat of the device. Deleted borders are moved to `user://library/removed/` (the last 5). An unreadable `library.json` is renamed and the list is made again from the files.

| Limit | Value |
|---|---|
| Picture file | PNG, JPG or WebP, up to 16 MB, 16 to 4096 pixels on each side |
| `.zip` | up to 40 MB, 100 entries, 64 MB unpacked, no password; a libretro overlay `.cfg` with `overlay0_overlay`, not marked `overlay0_full_screen = false` |

### Controller

Bindings live in the `[gamepad]` section of `portal.cfg`.

- **Speed button** (the one-tap x1-x2-x3-x4 cycle):
  - Keyboard: `speed_key`, a key name (default `Tab`). Pick Assign and press a key; Esc cancels. The keys the game already uses (by
    default X, Z, S, A, the arrows, Enter, Backspace) and Esc are refused and the old key stays. The key does nothing while a dialog
    or a screen is open. "Reset to default" puts Tab back.
  - Pad: a "Speed" row stored per controller model like the GBA keys (`maps[guid].Speed`, default `b:8`, the right-stick click).
    Any button, trigger or stick direction other than the left stick; a button that already holds a GBA key is allowed (the press does
    both).
- **Menu**: a "Menu" row stored per controller model (`maps[guid].Menu`, default `b:5`, Guide/Home). Select + Start held 0.8 s opens
  the menu whatever the assignment.
- **Keyboard map**: the ten GBA keys can be moved to other keys, kept in a `[keyboard]` section (`map`: GBA key -> `k:<physical
  keycode>`, only what differs from the defaults X Z Backspace Enter S A and the arrows). A key already used by the Speed key, and Esc,
  are refused.
- The menus' accept and back buttons are the pad's GBA A and B: with the default layout the right button presses.
- **Button layout texts** (`layout`): `position` (default) reads "Nintendo way: Circle accepts, Cross goes back", `label` reads
  "Sony and Xbox way: Cross accepts, Circle goes back". Only the names shown change, not the bindings.
- A configuration without these entries loads with Tab, R3 and the default Menu button and keeps every other binding.

### Players on this computer (desktop only)

- **This window listens to every controller** (on by default in the first window). Untick it to choose which connected pads this
  window plays with; the ticks last for the session and are not stored. The phone controller and the keyboard are unchanged.
- **Open another window** starts another portal process, called a seat. Seat 1 keeps every file where it always was; seats 2 and 3
  keep their own `portal.cfg`, saves, checkpoints, reports and logs under `user://seat2/` and `user://seat3/`, starting from seat
  1's language and UI size. The ROM, hack and cover libraries are shared. A fourth window is refused.
- **Two players, one window** (Controller page) splits the window into two seats. Layout: Auto, Side by side or Stacked. Each
  connected pad goes to a seat (the first press of an unassigned pad claims the next free one); the keyboard belongs to one seat.
  Sound: both, only player 1 or only player 2. **Play together on this PC** makes seat 1 host a Local game and seat 2 join it with
  no room code. **Quit both** saves and closes both. F9 shows or hides the panel. Not stored in `portal.cfg`.
- **View** (the F9 panel): "Split screen" (default) or "One view", where Player 1's game is the window and another seat gets a
  small window only while it needs one. **Add a third player** adds seat 3. The matching rule is **Tether shape** = box.

### Partner indicator, overlays and extras

The Partner page (`[partner]`, `portal/project/partner_prefs.gd`):

| Option | Key | Values | Default |
|---|---|---|---|
| When it shows | `show` | `invite` (only while a story invitation is on), `always` (whenever the partner is off screen), `never` | `invite` |
| Arrow | `arrow` | on/off | on |
| Zone name | `zone` | on/off | on |

`show` goes to this player's own client (`coop.client:set_hint_mode`) when a game starts and when it changes; `arrow` and `zone` only
change what the portal draws (both off: no indicator).

**Room code in the status band** (`band_room`, Overlays page, `portal/project/overlay_prefs.gd`): off by default, so a stream or
screenshot does not show the code. Off: the band reads "Partner: connected"; on: it also carries the room code. The in-game Menu's
room page always shows the code. `[overlay] band_room_v2` marks that a stored value is the player's own choice.

**Extras page** (`[extras]`, `portal/project/extras_prefs.gd`): six options of this player and device. All are off by default and
at the defaults the game, the portal and the messages are unchanged.

| Option | Key | Values | What it does |
|---|---|---|---|
| Story progress bar | `progress` | off; story percent; next milestone; both | An overlay (placed with the partner indicator): the story percent of each player (`5 x first Pokémon + 10 x badges + 15 x Champion`, 0-100) and the text of the next milestone |
| Partner's party HP | `party_hp` | on/off | One small bar per Pokémon of the partner's party (green over half, amber, red under a fifth) |
| Pair statistics | `stats` | on/off | A "Together" section in the in-game Menu: steps together, pair battles won, Pokémon caught by each, time together, faints of each. Counted by the client from the first Pokémon on and kept per pair next to the checkpoints; the option only shows or hides them |
| Quick signals | `signals` | on/off | A row of five buttons in the Menu ("Come here", "Wait", "Let's go", "Look!", "Thanks") and the partner's signal shown as a notice (message `qs`). "Come here" and "Wait" can also be sent with a key (1 and 2) or a controller button (none by default), from the game, at most one a second |
| Alerts | `alerts` | off; sound; vibration; both | The partner arrives at a story moment or invites this player, disconnects or reconnects, has a Pokémon faint, or sends a quick signal. The sound is a 0.16 s tone generated in the portal; the vibration is Android's `Input.vibrate_handheld` and needs the `VIBRATE` permission (the touch pad's haptic option needs it too) |
| Fast-forward | `fast_forward` | off; x2; x3; x4 | This player's game runs faster by itself and slows back to normal in shared scenes, lock-step, pair battles, trades, saves, while the partner waits and while a panel covers the game. While the players can see each other, both run at the lower of their two choices |

### OBS, privacy and security

- **Allow a local theme file** (`[obs] local_theme`, OBS page, off by default): the OBS WebSocket accepts the Pokelink site's origin
  only; with this on it also accepts the `null` origin of a theme opened from a local file. Turning it off closes the open sockets.
- The phone pad's code backs an address off after a wrong code (1, 2, 4... s, up to 300 s; a right code clears it).
- About has a **Licenses and notices** button (the packed NOTICE.txt and licenses, read-only). Data stays on the device and reports
  are sent only on Send. The Local game's join secret is described in `docs/protocol.md`.

### Voice chat

The Voice section of the Network page (`portal/project/voice_prefs.gd`) stores device preferences in the `[voice]` section. The
protocol and codec are in `docs/protocol.md` ("Voice").

| Setting | Key | Values | Default |
|---|---|---|---|
| Voice chat | `[voice] on` | on/off | off |
| Microphone mode | `[voice] mode` | `open` (sends when you speak), `ptt` (only while the V key or the room page's Talk button is held) | `open` |
| Show who is talking | `[voice] show_talking` | on/off (the box over the game that names who is talking and says when the own microphone is being sent) | on |
| Player 1, 2, 3 volume | `[voice] vol_1`, `vol_2`, `vol_3` | 0-200 %, step 5 (0 = muted) | 100 |
| Test microphone | not stored | A button and a level bar | |

- Voice chat is PC only for now. The section shows in a Local game across two devices, and in online rooms where those are offered.
- The privacy text is shown once, on the first enable (`[voice] privacy_seen`); the encryption has no key verification between players.
- The Android app does not declare `RECORD_AUDIO`. The code asks for it the first time voice is enabled (or the microphone test is
  pressed) only in a build that declares it; a refusal keeps voice off and shows why.
- While the chat is on, a small box over the game shows one line per player who is talking and one while the own microphone is being
  sent; with neither, it is not there. It takes no click and keeps off the touch keys.
- The room page has a Voice chat block: the state, one line per other player (talking or silent), a Talk button in push-to-talk mode, and "Talk on Discord / WhatsApp" whenever the
  chat is not on. It opens WhatsApp's share screen or copies the invitation and opens Discord; nothing is sent from the portal.

### Phone as controller

Where to find it: **Settings > Controls > Controller**. The rail lists the categories, a separator, then the pages of the chosen category (Controls has Touch controls and Controller); a compact window shows those pages as a drop-down under the label "Pages". The settings search finds the rows by "phone", "mobile", "controller" and the translated words (for example "móvil", "teléfono", "mando").

Each seat has a "Phone as controller" row (`portal/project/phone_row.gd`). **Connect a phone** starts a server on one private LAN
IPv4 (never 0.0.0.0) and shows a QR code with a link carrying a 128-bit token and a 4-character fallback code. The phone steers
the seat; the picture stays on the PC. **Disconnect phone** renews the token and code; **Turn off** stops the server. **Add a phone
player** makes the phone a second player on this PC.

- Nothing is stored on the PC. The code is renewed after 3 wrong attempts, and peers outside private ranges are refused.
- One phone per seat, one port per seat, at most two phone seats plus the PC.
- A lost connection holds the seat still and the same page rejoins by itself.
- The phone shows the game picture (240x160) with sound. D-pad is the arrows, A accepts, B cancels; Start and Select held for
  about a second open the in-game Menu. A button on the phone page switches between 60 fps (default) and 30 fps for a weak Wi-Fi.

### Modified games

From the release after 0.1.0-alpha.1. A modified version of a supported game is played alone with none of the game's settings,
challenges or cheats: the app loads nothing into it. These preferences still apply: touch controls, controller and keyboard
bindings, picture filter, size, position and keep-screen-on, game volume and mute choices, and fast forward. One flag is stored
(`[portal] modified_notice`): the explanation shown the first time was seen.

## Limits of the engine

Not available as settings:

- More than 3 Pokémon per player in a pair battle (the engine's multi battle has 3 slots per player).
- New content (later-generation Pokémon, moves, abilities, types, Mega Evolutions) and data rebalances.
- A shared wallet or bag: each game keeps its own money and items in its own save.
- A bigger bag (the pockets are fixed arrays in the save) and several registered key items (SELECT holds one item id).
- A sleep clause, free-text chat, a shared clock and instant text.
- Egg hatching x1.5 (the steps are counted in a u8 counter, so only whole divisions fit).
- Release-style permadeath, Wedlocke, Egglocke, Draftlocke and similar variants: only as honor rules the portal cannot enforce.
- Randomized statics and gifts change the give or battle command, the cry, the picture and the name; the overworld sprite, the NPC
  lines and the battle music stay the original's. Gifts whose species is a variable and the own-choice gifts are never touched.
  Shuffled TMs keep the item name ("TM01").
- The Safari Zone is each player's own and roaming Latios and Latias are 1 against 1.

## Relay server settings

The Node relay (`server/index.mjs`) reads these environment variables at start. They are server settings, not game settings. Each is
optional, an unset or invalid value keeps the default, and `0` turns a limit off where it makes sense. Full behaviour:
`docs/protocol.md`, "Public-server limits" and "Relay memory bounds".

| Variable | Default | Meaning |
|---|---|---|
| `MAX_ROOMS` | 1000 | Open rooms at once (`server_busy` past it) |
| `MAX_SLOTS` | 400 | Voice seats on the UDP forwarder (the rest wait in its queue) |
| `MAX_QUEUE_ITEMS` | 2000 | Unconfirmed `gf` deliveries held per seat |
| `MAX_QUEUE_KB` | 1024 | Their total size per seat, in KiB |
| `MAX_BACKLOG_KB` | 4096 | Bytes waiting on one socket before the slow socket is closed, in KiB |
| `STATS_S` | 60 | Seconds between the counters lines (0 = off) |
