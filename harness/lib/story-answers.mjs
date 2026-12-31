// SPDX-License-Identifier: GPL-3.0-or-later

// Per-row answers for the story sweep's bot: what each player answers at the row's script
// menus and what the row's script checks for before it gets to its menu (an item, the lead Pokemon's species or friendship).
// Without them the bot answers YES / the first item and the row's script stops at "you don't have ..." (a NO_OUTCOME that is the
// bench's, not the game's).
//
//   A, B     the answers of Player 1 and Player 2 at each menu they meet, in order (yes/no: 1 YES, 0 NO; multiple choice: the
//            item, 127 B; 'alt': the other answer). B defaults to A's list; once a list is spent the bot answers YES / the first item.
//   lead     fields over the strong lead Pokemon both players get (harness/lib/story-case.mjs STRONG): species, friendship, moves
//   items    item ids (or [id, count]) put in both bags before the case (harness/lib/game.mjs giveItem)
//   money    the money both players hold before the case (a row whose script checks it before its menu)
//   second   true: a second strong Pokemon in party slot 1 (the double battles of Tate and Liza need two that can fight); a species id: that species there (the Sealed Chamber's back wall: the lead a Wailord, the last Pokemon a Relicanth)
//   flags    flag ids set in both games before the case (a row whose done flag closes a series: the Cape Brink tutor's third move)
//   alt      flag ids that count as the row's outcome too (a legendary the bot beats instead of catching: it flew away)
//   outcome  a payload ({ kind: 'flag', id, value } or { kind: 'var', id, value }) the case waits for instead of the row's own
//            (the row's own depends on record data the bench cannot fill: the artist's museum patrons)
//   dex      N: the first N species are seen and caught in both games' Pokedex (Oak's aides count them)
//   vars     { varId: value } written in both games before the case (a map's arrival scene already seen, so the bench's
//            teleport onto the map does not start it)
//   door     number of the map's warp event: both players arrive through it (the scene starts on arrival, as for a player who
//            walked in) instead of being teleported next to the trigger
//   sb1      [[offset, u16]] written into SaveBlock1 in both games (record data the row's script reads, such as saved paintings)
//   stage1   [x, y] where player 1 loads the map to read its tiles and objects (default: the trigger's own tile; a door mat must
//            not be it; an NPC the map's scripts moved is only live near where it stands)
//   lend     false: a trainer-battle row does not get the badge that makes every level obey (harness/lib/story-case.mjs), so the
//            lead fights at the level the state's badges allow
//   skip     a class code: the sweep skips the row with it (a defect of the bench's own Pokemon, not of the game)
//   budget   frames the case may play (default 9000, battles 36000): the Hall of Fame goes on through the credits, the reset and
//            the title to the CONTINUE of the game it saved
//   copy     { sb1, len, to }: len bytes of SaveBlock1 from offset sb1 copied to the RAM address to() in both games (a record the
//            row's script reads from RAM that only an earlier screen fills: the contest winner the artist paints)
//   tempFlags true: the plan's temp flags (0x00-0x1F, cleared by every map load) are written again after the players are placed
//   leaveShop true: the bot leaves a shop's buy screen with B (it never buys; the script's "please come again" follows)
//   leaveParty true: the bot leaves every party menu with B (a view-only menu whose slots all refuse)
//   via      { label, payload }: the row is reached only through another row's scene (its var is set by that scene's own
//            specials, never by hand): the sweep plays the case of row `label` (its pre-state, placement, act and answers) and
//            checks this row's payload ({ kind: 'var', id, value }: the var took that value) under this row's name
//
// Species and item ids are the Gen 3 internal ones (pret constants, reference only); the same in every Gen 3 ROM of a language.
import { REC, sym, K, PLACE, flagId } from './addr.mjs';

// SaveBlock1.contestWinners (13 records of 32 bytes): 0x2E90 on Emerald; a rebuilt game's data say where
const WINNERS = K.SB1_CONTEST_WINNERS ?? 0x2E90;
const MEW = 151;
const ITEM = { HARBOR_MAIL: 122, COIN_CASE: 260, BASEMENT_KEY: 271, METEORITE: 280, ROOM_1_KEY: 281, ROOM_2_KEY: 282, ROOM_4_KEY: 283, ROOM_6_KEY: 284,
  STORAGE_KEY: 285, ROOT_FOSSIL: 286, DEVON_SCOPE: 288, OLD_SEA_MAP: 376 };

export const ANSWERS = [
  // move tutors: "teach it?" YES, "it can only be learned once" YES, then the party screen; Mew learns every tutor move and the
  // lead has two moves, so the move is learned without the "forget a move" screens
  { match: /_EventScript_\w*Tutor$/, A: [1, 1], lead: { species: MEW } },
  // in-game trades need no row here: the bot picks the party slot of the species the trader asks for (harness/lib/bot.mjs prepare)
  // rows whose script checks the bag before its menu
  { match: 'FallarborTown_CozmosHouse_EventScript_ProfCozmo', A: [1], items: [ITEM.METEORITE] },
  { match: 'MauvilleCity_House2_EventScript_Woman', A: [1], items: [ITEM.HARBOR_MAIL] },
  { match: 'FortreeCity_EventScript_Kecleon', A: [1], items: [ITEM.DEVON_SCOPE] },
  { match: 'RustboroCity_DevonCorp_2F_EventScript_FossilScientist', A: [1], items: [ITEM.ROOT_FOSSIL] },
  { match: 'MauvilleCity_GameCorner_EventScript_PokefanM', items: [ITEM.COIN_CASE] },
  { match: 'NewMauville_Entrance_EventScript_Door', A: [1], items: [ITEM.BASEMENT_KEY] },
  // the Abandoned Ship's locked doors open with their key (checkitem, then removeitem and the flag)
  { match: 'AbandonedShip_HiddenFloorCorridors_EventScript_Room1Door', items: [ITEM.ROOM_1_KEY] },
  { match: 'AbandonedShip_HiddenFloorCorridors_EventScript_Room2Door', items: [ITEM.ROOM_2_KEY] },
  { match: 'AbandonedShip_HiddenFloorCorridors_EventScript_Room4Door', items: [ITEM.ROOM_4_KEY] },
  { match: 'AbandonedShip_HiddenFloorCorridors_EventScript_Room6Door', items: [ITEM.ROOM_6_KEY] },
  { match: 'AbandonedShip_Corridors_B1F_EventScript_StorageRoomDoor', items: [ITEM.STORAGE_KEY] },
  // the ferry's row writes FLAG_SHOWN_OLD_SEA_MAP: the event path that shows the Old Sea Map (a distribution item, never found
  // in the game) and sails to Faraway Island; without the item the attendant only offers the usual trips
  { match: 'LilycoveCity_Harbor_EventScript_FerryAttendant', items: [ITEM.OLD_SEA_MAP] },
  { match: 'MauvilleCity_EventScript_Wally', A: [0] },
  // the museum reporter's row outcome is FLAG_OCEANIC_MUSEUM_MET_REPORTER, set before the interview request; YES opens the Easy Chat
  // screen (an interview, vanilla UI the bot cannot drive: 1200 frames on one screen = SOFTLOCK, solo too). Both answer NO
  { match: 'SlateportCity_OceanicMuseum_1F_EventScript_Reporter', A: [0] },
  // the Sootopolis Mystery Events house's basement scene is an ON_FRAME script of the room itself (VAR_TEMP_1 = 0 on arrival): both
  // players arrive through the room's warp, there is no tile to teleport to (the scan's (0,0) is a placeholder); the e-Reader
  // trainer's battle follows (the same row as Seven Island's on FireRed)
  { match: 'SootopolisCity_MysteryEventsHouse_B1F_EventScript_BattleVisitingTrainer', door: 0, budget: 36000 },
  // the Braille wall opens the Regi doors only for Wailord first and Relicanth last in the party (pret CheckRelicanthWailord)
  { match: 'SealedChamber_InnerRoom_EventScript_BrailleBackWall', lead: { species: 314 }, second: 381 },
  // double battles: the gym refuses a player with one Pokemon
  { match: 'MossdeepCity_Gym_EventScript_TateAndLiza', second: true },
  // the lead's friendship is read before the gift (GetLeadMonFriendshipScore: 150 and up)
  { match: 'SlateportCity_PokemonFanClub_EventScript_SootheBellWoman', lead: { friendship: 200 } },
  // Phoebe's team is Ghost: Tackle (Normal) never hits it and the battle never ends; Bite (Dark) does
  { match: 'EverGrandeCity_PhoebesRoom_EventScript_Phoebe', lead: { moves: [[44, 25], [45, 40]] } },
  // Steven's team in his cave is Steel and Rock: Tackle hardly scratches it and the pair battle outlasts its budget; Flamethrower
  // (Fire, extra PP so it never runs out) does
  { match: 'MeteorFalls_StevensCave_EventScript_Steven', lead: { moves: [[53, 99], [44, 25]] } },
  // Wallace gives HM07 once Archie and Maxie left (VAR_SOOTOPOLIS_CITY_STATE 5 in the game). The row's plan sets only the flag,
  // the city stays in an earlier state, ON_TRANSITION does not move Wallace off the Cave of Origin's entrance and he shares (31,18)
  // with the expert: A at that tile talks to the expert (the first object there), never to Wallace. State 5 puts him in front of
  // the gym (31,33), off the screen of his template tile: stage 1 loads the map next to him.
  { match: 'SootopolisCity_EventScript_Wallace', vars: { 0x405E: 5 }, stage1: [30, 34] },
  // Norman: VAR_PETALBURG_GYM_STATE 6 (four badges) is the battle; the solver's plan leaves the var at what the chain's gym scripts
  // added up to, and below 6 OnTransition parks him at the entrance (4,107), outside the window stage 1 reads. The badges too: without them the client takes the var back (lua/lib/gamerules.lua _fifth_gym)
  { match: 'PetalburgCity_Gym_EventScript_Norman', stage1: [4, 3], vars: { 0x4085: 6 }, flags: [0x867, 0x868, 0x869, 0x86A], outcome: { kind: 'flag', id: 0x86B, value: 1 } }, // VAR_PETALBURG_GYM_STATE 6: four badges, Norman waits at his template tile
  // "Where is Rayquaza?": only the third item (Sky Pillar) leaves the question; the others ask it again for ever
  { match: 'CaveOfOrigin_B1F_EventScript_Wallace', A: [2] },
  // the museum's second floor walks the player through the exhibit hall on the first visit (VAR_LILYCOVE_MUSEUM_2F_STATE 0)
  // the curator thanks a player whose five museum paintings are all in (SaveBlock1.contestWinners[8..12], 32 bytes each from 0x2E90,
  // the species at +8 is what CountPlayerMuseumPaintings counts), then gives the glass ornament
  { match: 'LilycoveCity_LilycoveMuseum_2F_EventScript_Curator', vars: { 0x4094: 1 }, sb1: [0, 1, 2, 3, 4].map((i) => [WINNERS + (8 + i) * 32 + 8, 277]) },
  // the Contest Hall's scene (VAR_CONTEST_HALL_STATE 1) plays the contest the receptionist entered (TryEnterContestMon: the
  // contestants and round 1's points, then the state and the warp): a state written by hand starts it on empty contest records
  // (the core jumped to an invalid address). Its only way in is the receptionist's: that case, played to the scene's last
  // setvar (state 2, the contest over) in both games
  { match: 'ContestHall_EventScript_Contest', via: { label: 'LilycoveCity_ContestLobby_EventScript_ContestReceptionist', payload: { kind: 'var', id: 0x4086, value: 2 } } },
  // the contest artist (lobby state 1, set only after a Master Rank win with 800 points) paints gCurContestWinner, a RAM record
  // the results screen fills (32 bytes, not saved): the bench copies the save's first contest winner there (a default record of
  // a new game). The row's own outcome (the planner's: a museum patron's flag cleared) needs a museum count the bench's empty
  // record never makes: the case waits for the painting's own flag instead (FLAG_COOL_PAINTING_MADE: the default answers take the
  // painting to the museum and VAR_CONTEST_CATEGORY is 0, cool). The artist comes only once the museum's 2F is open
  // (FLAG_HIDE_LILYCOVE_MUSEUM_CURATOR, 0x307; without it the scene only clears the state). The link artist (state 2) is the same scene after a link contest.
  { match: /^LilycoveCity_ContestLobby_EventScript_TryDo(Link)?ContestArtist$/, copy: { sb1: WINNERS, len: 32, to: () => sym('gCurContestWinner') }, outcome: { kind: 'flag', id: 0xA0, value: 1 }, flags: [0x307] },
  // scenes that start when the map loads (a temp var, cleared on every load): both players arrive through the map's first warp
  // (the Hall of Fame then runs to the end: its screen, the credits, the reset, the title and CONTINUE: about 20000 frames)
  { match: /^EverGrandeCity_(ChampionsRoom|HallOfFame)_EventScript_Enter/, door: 0, budget: 40000, vars: { 0x409C: 4 } }, // past the four members: at 0 it is a League put back by a whiteout
  // the FireRed family's League rooms (Champion's room 1.79, Hall of Fame 1.80): the scene ends in `special GameClear`, which saves and
  // resets, so the script's own closing setvar never runs in a game that played to its end. The outcome is the game-clear flag the
  // special sets (found by name); the case runs on through FireRed's Hall of Fame screen, the credits, the reset and CONTINUE
  ...(/^(rr41|bp[rg])/.test(REC.id) ? [
    { match: /^PokemonLeague_(ChampionsRoom|HallOfFame)_EventScript_Enter|^0x[0-9a-f]+@1\.(79|80)$/, budget: 90000, outcome: { kind: 'flag', id: flagId('FLAG_SYS_GAME_CLEAR'), value: 1 }, vars: { 0x4068: 4 } },
    // the Hall of Fame room's frame script: a (0,0) teleport lands on a wall tile there, so both players arrive through the room's warp
    { match: /^PokemonLeague_(ChampionsRoom|HallOfFame)_EventScript_Enter|^0x[0-9a-f]+@1\.80$/, door: 0 },
  ] : []),
  // the bosses CFRU lets the player catch: at 0 HP the game opens the bag for a ball (the bot presses A on it), so both bags hold a Master Ball
  { match: /^0x09e9892e@1\.90$|^0x09e6ea79@1\.1$|^0x09eaebb3@1\.37$/, items: [[1, 5]], screens: true },
  { match: '0x09e8d220@1.108', budget: 90000, screens: true },
  // the party menu a row opens to pick Pokemon (the bot picks the slots and confirms)
  { match: /^0x09e604b7@3\.7$|^0x09e5de17@3\.29$|^0x09e5d9ba@3\.29$|^0x09e5f4db@3\.7$/, screens: true },
  // the trigger is the door mat (2,8): stage 1 lands on the tile in front of it instead
  { match: 'LittlerootTown_MaysHouse_1F_EventScript_GoSeeRoom', stage1: [3, 6] },
  // Birch's bag: the whole rescue scene (Birch's talk, the starter pick, the first battle) takes 5958 frames at 0 ms and past the
  // default 9000 at 80/30 (siblings-pages-story-beats saw CTRL_TIMEOUT:budget there while both players were still in the scene)
  { match: 'Route101_EventScript_BirchsBag', budget: 18000 },
  // the 1F coord triggers fire when a player stands on their tile: wait on a tile that is none of them
  { match: /^LittlerootTown_MaysHouse_1F_EventScript_MeetRival/, stage1: [3, 6] },

  // ---- FireRed (BPRE). Species are national numbers and item ids FireRed's own (pret constants, reference only)
  // Oak's aides ask for 10 to 60 Pokemon seen or caught (GetPokedexCount): the first 151 species are both
  { match: /EventScript_Aide$/, A: [1], dex: 151 },
  { match: /^0x[0-9a-f]{8}@(15\.2|22\.1|25\.2|21\.0)$/, A: [1], dex: 151 },   // the aides of Route 2, 11, 15 and 16 (no label of their own)
  // the Mimic tutor takes a Poke Doll; the Cape Brink tutor teaches a starter at full friendship its ultimate move
  { match: 'SaffronCity_CopycatsHouse_2F_EventScript_Copycat', A: [1, 1], items: [80], lead: { species: MEW } },
  // (FLAG_LEARNED_ALL_MOVES_AT_CAPE_BRINK is the row's done flag: it closes with the third move, so the other two are known)
  { match: 'TwoIsland_CapeBrink_House_EventScript_StarterTutor', A: [1, 1], lead: { species: 3, friendship: 255 }, flags: [0x2DF, 0x2E0] },
  { match: 'NavelRock_Base_EventScript_Lugia', alt: [0x2F5] },
  { match: 'NavelRock_Summit_EventScript_HoOh', alt: [0x2F6] },
  { match: 'PokemonTower_6F_EventScript_MarowakGhost', items: [359] },
  // one drink (Fresh Water) for the thirsty girl: YES, then the drink menu's first item (the default once the list is spent;
  // [1, 1] chose its second item, Exit, whenever no other menu had taken the second answer); a Lemonade for the Memorial Pillar
  { match: 'CeladonCity_DepartmentStore_Roof_EventScript_ThirstyGirl', A: [1], items: [26] },
  { match: 'FiveIsland_MemorialPillar_EventScript_Memorial', A: [1], items: [28] },
  // Oak in the vanilla games: the scan's solved payload is FLAG_OAK_SAW_DEX_COMPLETION (0x2F4), the postgame rating of a full National
  // Pokedex, which is not the beat this row serves (the delivery talk: Oak takes the Parcel and hands over the Pokedex, "take these
  // with you"). That branch is taken with VAR 0x4055 = 0 (the solver left it at 9, the rating's value) and VAR 0x4057 = 1, and ends
  // with FLAG_SYS_POKEDEX_GET (0x829) and VAR 0x407C = 1
  ...(REC.id !== 'rr41' ? [{ match: 'PalletTown_ProfessorOaksLab_EventScript_ProfOak', vars: { 0x4055: 0, 0x4057: 1 },
    outcome: { kind: 'flag', id: 0x829, value: 1 } }] : []),
  // a game whose own Pokémon obey by badges (PLACE.obeyBadges: Radical Red): a player at the League holds the eighth badge, which the
  // solved state of a League row does not set; without it the lead is held at level 10 and loses the Elite Four's fights
  { match: /^PokemonLeague_/, flags: PLACE.obeyBadges ? [PLACE.obeyBadges[0][0]] : undefined },
  // FireRed and LeafGreen's Agatha leads with Ghost-types (Gengar, Haunter): the bot's Tackle does nothing to them and the pair loses; Bite
  // (Dark) hits them, as for Phoebe above. Radical Red's chain row passes as it is and is left unchanged.
  ...(REC.id !== 'rr41' ? [{ match: 'PokemonLeague_AgathasRoom_EventScript_Agatha', lead: { moves: [[44, 25], [45, 40]] } }] : []),
  // FireRed and LeafGreen's Elite Four rooms each open with a corridor scene (the room's frame script on VAR_MAP_SCENE_POKEMON_LEAGUE,
  // 0x4068: Lorelei 0, Bruno 1, Agatha 2, Lance 3; its last setvar moves the var on). A boss row places both players beside the boss,
  // past the corridor, so the var holds the value the corridor leaves. Left at the corridor's value, the scene stayed due: once the
  // CONTINUE after the stretch (and the Quest Log recap) gave the field back, Lance's corridor walk ran from the boss's tile and took
  // both players off the map, (-2,12).
  ...(/^bp[rg]/.test(REC.id) ? [['Lorelei', 1], ['Bruno', 2], ['Agatha', 3], ['Lance', 4]].map(([n, v]) => ({ match: `PokemonLeague_${n}sRoom_EventScript_${n}`, vars: { 0x4068: v } })) : []),
  // CFRU's longer fights (PLACE.fightMax): Radical Red's Lance, a pair battle on six Pokémon, is won at frame 35910 of the case and
  // his closing text runs past the battle default of 36000 (measured)
  { match: 'PokemonLeague_LancesRoom_EventScript_Lance', budget: PLACE.fightMax ? 45000 : undefined },
  // Radical Red's Giovanni in the Rocket Hideout beats a level 10 lead (stats 999) as a pair; a player there holds Erika's badge (the
  // fourth; Celadon's gym is open before the Hideout), which lets a level 50 lead obey
  { match: 'RocketHideout_B4F_EventScript_Giovanni', flags: PLACE.obeyBadges ? [PLACE.obeyBadges[2][0]] : undefined },
  // Radical Red's own service NPCs check the money or an item before their menu (checkmoney / checkitem; the solver takes either
  // branch for free, the game took "not enough"): the item ids are the script's own checkitem arguments
  ...(REC.id === 'rr41' ? [
    // egg sellers (5000), the Play Rough seller (15000, it sells TM 438: holding one ends the script), the Audino service (10000)
    ...['0x0905b848@3.2', '0x0905bb30@3.5', '0x0905b9c7@7.2', '0x09046723@10.14', '0x09044e77@10.2'].map((match) => ({ match, money: 999999 })),
    // the Game Corner bet battle's Metronome-only lead can draw Revival Blessing (move 780), whose battle script is broken in the
    // hack itself: its `various` skips 3 bytes, its 0xB4 6 and the next command (0x82) then reads a pointer 1 byte off, so the
    // game jumps into 0x0102023e whichever way 0xB4 goes. An upstream defect, not the mod's
    { match: '0x09046723@10.14', skip: 'UPSTREAM_RR_REVIVAL_BLESSING' },
    // the egg sellers set their row's flag only around giveegg (setflag, giveegg, clearflag): the lasting flag is the "you took
    // my egg" one the script checks first
    { match: '0x0905b848@3.2', outcome: { kind: 'flag', id: 0x99e, value: 1 } },
    { match: '0x0905bb30@3.5', outcome: { kind: 'flag', id: 0x97f, value: 1 } },
    { match: '0x0905b9c7@7.2', outcome: { kind: 'flag', id: 0x97e, value: 1 } },
    // the hack's move tutors (Earth Power, Rock Polish, Dragon Dance, Liquidation: free the first time, the fee after): the
    // party screen needs a Pokémon that learns the move, as at the vanilla tutors
    ...['0x0904a4ad@3.7', '0x0905106b@6.0', '0x0905a7e4@1.40', '0x090547f4@14.8'].map((match) => ({ match, A: [1], lead: { species: MEW } })),
    { match: /^0x090461(0f|e7)@10\.19$/, items: [353] }, // the Celadon pair: "You got a Mega Ring don't you?"
    { match: '0x09054340@3.26', items: [353, 639] }, // Mega Ring, Bottle Cap
    { match: '0x09048a98@14.0', items: [267] }, // Z-Power Ring
    { match: '0x09055ef3@14.4', items: [[29, 2], 136, 137] }, // the cake: 2 Moomoo Milk, a Rawst and an Aspear Berry
    // "show me a Pokémon" (special 0x9F, then the species compared): the lead is the first species the script accepts
    { match: '0x0905829c@25.2', lead: { species: 3 } }, // a Mega-capable Kanto starter: Venusaur
    { match: '0x09047c06@12.4', lead: { species: 407 } }, // the legendary the stones belong to (species 407 of the image)
    { match: '0x09048389@12.4', lead: { species: 698 } }, // a Pokémon whose form the item changes (species 698 of the image)
    // Cerulean Gym: Picnicker Diana (trainer 150) sees the tile before Misty that the solver places the players on, so her pair
    // battle started instead of Misty's; a player who reaches Misty has walked past her (her trainer flag, 0x500 + 150)
    { match: '0x09046aa9@7.5', flags: [0x500 + 150] },
    // Radical Red 4.1: the choose-half-party special (0xf5) opens a party menu the bot did not drive
    { match: /^0x09047557@1.74$|^0x090577a3@1.57$/, screens: true },
    // Silph 11F ae sets VAR 0x5040 to 0, its default: the case starts at 1 so the write shows (a3 sets 1); same half-party menu
    { match: '0x090577ae@1.57', screens: true, vars: { 20544: 1 } },
    // Radical Red 4.1 cry quiz needs the naming-screen keyboard (specials 0x2c/0x2d), which the bot cannot type on: preset the quiz-passed flag
    { match: '0x09049f9e@11.9', flags: [0x1096] },
    // Name entry: the script reads a typed cheat code; the bench has no keyboard typing and no flag skips it (the outcome flag is the code's result).
    { match: '0x0905006f@4.1', skip: 'BENCH_NAME_ENTRY' },
    // Radical Red 4.1 scene on map 1.124 (0x0905665f): special 0x4d returns (free-running timer TM3 >= 6), so the scene plays only when the
    // 16-bit timer reads 0-5 (about 6 in 65536 chances); otherwise the script takes its warp-away branch and never writes VAR 0x512E
    { match: '0x0905665f@1.124', skip: 'UPSTREAM_RR_TIMER_RARE_SCENE' },
    // Radical Red 4.1 Puzzle Battle (5.2 and 7.8, same script): the row's outcome, flag 0x1048, is set only around the "view your
    // team" party menu (multichoice item 0: setflag 0x1048, special 0xf5, waitstate, clearflag 0x1048), where it makes every slot
    // "Not Able" by design, so that menu is left with B. YES to try, item 0 (view), B on the menu that comes back, YES to quit
    { match: /^0x09051abf@5\.2$|^0x09051c54@7\.8$/, A: [1, 0, 127, 1], leaveParty: true },
    // an ON_FRAME script of a map with no tile of its own (Radical Red's map 1.125): both players arrive through its warp, with its
    // var at the trigger value (the case's plan holds the var off it, and an arrival has no step that sets it)
    { match: '0x0905158a@1.125', door: 0, vars: { 20787: 0 }, budget: 36000 },
    // Vermilion Gym's trash can (9.6): the gym trainer 220 stands beside the solved tile (2,11, sight 3), so his pair battle took the
    // case instead of the can; a player who reaches the can has walked past him (his trainer flag, 0x500 + 220)
    { match: '0x0905a61d@9.6', flags: [0x500 + 220] },
    // the ground item at 1.53: trainer 342 sees player 2's tile beside it, the pair battle took the case's budget (traced)
    { match: '0x0904b960@1.53', flags: [0x500 + 342] },
    // One Island's harbor arrival: the warp lands on 3.12, whose frame script (var 0x5107 == 0) is the hack's own 0x0904DEB4: a walk
    // and four lines, then trainer 40's battle (trainerbattle 3, no intro: his trainer flag does not stop it), then `setvar 0x5107, 1`.
    // The scan saw no trainer in the row, so it had the non-battle budget of 9000 and timed out mid-battle at 80/30
    // (CTRL_TIMEOUT:budget). The scene is the row's real chain, so it keeps it: the case ends at frame 43092 at 80/30
    { match: 'OneIsland_Harbor_EventScript_PlayerEnterHarborFirstTime', budget: 72000 },
    // the wild legendaries 2.63, 1.87, 1.123, 1.101, 1.40 and 2.64 were skipped as CFRU_OBEDIENCE_BENCH_LEAD until the obedience handling existed: the
    // lead fought at level 100 above CFRU's obedience cap (24 with badge 8 alone) and loafed around every turn; it now fights at its
    // game's cap (PLACE.obeyCap, lib/story-case.mjs), so they are played
    // Three Island's Bikers: two pair battles (527 + 528, then 529 + 742) on five Pokémon of the image each; the bench's trace
    // KO'd the tenth at frame ~35900 of the case, the battle default of 36000; 1.5 times that holds both battles and the scene after
    { match: /^ThreeIsland_EventScript_BattleBikersTrigger/, budget: 54000 },
    // battles that outlast the default 36000 frames: the Snorlax of Route 12, the Silph Co. 11F Giovanni pair battle and
    // the Route 23 row; the lead's Tackle needs 36000+ frames against their teams in this hack
    { match: /^(Route12_EventScript_Snorlax|SilphCo_11F_EventScript_GiovanniTrigger(Left|Right)|0x09053868@3\.42)$/, budget: 72000 },
    // the starter tutor battles a team of starters only, then asks "which move?" again until one is taught: the lead is a
    // starter that learns the first one (Frenzy Plant: Venusaur)
    { match: '0x0905a0f3@33.0', A: [1], lead: { species: 3 } },
    // Route 22's early rival (trainerbattle mode 9, a battle the player may lose): with the lent eighth badge the lead fought at
    // level 100 against the rival's level 5 team and the action menu stopped taking A (WAIT_STUCK, 21 runs); at the level the
    // state's badges allow (10) the three rows pass at 2196-2520 frames, as before the badge was lent
    { match: /^Route22_EventScript_EarlyRivalTrigger/, lend: false },
    // Oak: the row's own payload is FLAG_OAK_SAW_DEX_COMPLETION (0x2F4), Oak's rating of a full Pokédex of the hack's own
    // count, which the bench cannot fill; the hack's own branch first checks item 267 (checkitem 0x10B), then two pair battles,
    // an item and its done flag 0x107D. A player there is the Champion (the eighth badge: the lead obeys at every level)
    { match: 'PalletTown_ProfessorOaksLab_EventScript_ProfOak', items: [267], flags: PLACE.obeyBadges ? [PLACE.obeyBadges[0][0]] : undefined,
      outcome: { kind: 'flag', id: 0x107D, value: 1 } },
  ] : []),
  // the FireRed-family answers below are the vanilla scripts of Kanto: first written for Radical Red, the same rows fail
  // for the same reasons on FireRed and LeafGreen
  ...(/^(rr41|bp[rg])/.test(REC.id) ? [
    // Vermilion's ship-exit trigger (the two tiles north of the ticket check) fires on VAR_TEMP_1 == 0 and its whole script is
    // `setvar VAR_VERMILION_CITY_TICKET_CHECK_TRIGGER, 0`: it only shows when the var holds what the ticket check left (1, "flashed the
    // ticket"), so the case starts there and waits for the 0
    { match: 'VermilionCity_EventScript_ExitedTicketCheck', vars: { 16467: 1 }, outcome: { kind: 'var', id: 16467, value: 0 } },
    // the ferry sailor (rainbow-pass branch, the plan sets it): the Mystic Ticket in the bag makes him show it (FLAG_SHOWN_MYSTIC_TICKET, the
    // row's flag) before the destination menu; the menu is answered "cancel" so the case ends on the pier
    { match: 'VermilionCity_EventScript_FerrySailor', items: [370], A: [2] },
    // Bill's PC in the Sea Cottage reads FLAG_TEMP_2 ("Bill is in the teleporter"), which the map load cleared
    { match: 'Route25_SeaCottage_EventScript_Computer', tempFlags: true },
    // Pallet Town's sign lady: her talk and her trigger tile read VAR_TEMP_2 (SIGN_LADY_READY), which the map load cleared; the plan has
    // it at 1, written again once both stand in place. Without it the player walks on to Oak's trigger one tile north (the full sweep of
    // FireRed and LeafGreen)
    { match: /^PalletTown_EventScript_SignLady(Trigger)?$/, tempFlags: true },
    // Vermilion Gym's fifteen trash cans: two of them hold the switches, drawn at random on every map load into VAR_TEMP_0 (the first) and
    // VAR_TEMP_1 (the second); the flag the row writes (FLAG_FOUND_BOTH_VERMILION_GYM_SWITCHES) is set only by the second can after the
    // first one (FLAG_TEMP_1, the plan has it). So each can's case starts with the first switch found and this can as the second
    ...Array.from({ length: 15 }, (_, i) => ({ match: `VermilionCity_Gym_EventScript_TrashCan${i + 1}`, vars: { 0x4001: i + 1 }, tempFlags: true })),
    // The shop state is recomputed from flags by the map's transition (its var is overwritten at every load): the Hoenn-link flag
    // plus the three earlier shop steps make it state 4, whose first visit sets the row's flag 672
    { match: 'TwoIsland_EventScript_Clerk', flags: [0x844, 0x29D, 0x29E, 0x29F] /* SYS_CAN_LINK_WITH_RS, SHOP_INTRODUCED, EXPANDED_1, EXPANDED_2 */, leaveShop: true },
    // the Water Labyrinth gentleman gives the egg only to a lead with maximum friendship (GetLeadMonFriendship = 6), else "hmm, I see"
    { match: 'FiveIsland_WaterLabyrinth_EventScript_EggGentleman', lead: { friendship: 255 } },
    // the trigger tile starts the warehouse admin's own trainer battle (the scan does not see it: the script is only a turn
    // and a var write, the battle comes from the object's sight); it takes past the default 9000 frames to win
    { match: 'FiveIsland_RocketWarehouse_EventScript_Admin2Trigger', budget: 36000 },
    // the Seven Island house's e-Reader trainer scene is an ON_FRAME script of the room itself (var VAR_TEMP_1 = 0 on arrival): both
    // players arrive through the room's warp, there is no tile to teleport to (the row's (0,0) was the scan's placeholder)
    { match: 'SevenIsland_House_Room2_EventScript_BattleVisitingTrainer', door: 0, budget: 36000 },
  ] : []),
];

// The merged answers of one row label ({} when none)
export function answersFor(label) {
  const out = {};
  for (const a of ANSWERS) {
    if (typeof a.match === 'string' ? a.match !== label : !a.match.test(label ?? '')) continue;
    if (a.A) out.A = a.A;
    if (a.B) out.B = a.B;
    if (a.lead) out.lead = { ...(out.lead ?? {}), ...a.lead };
    if (a.second) out.second = a.second;
    if (a.screens) out.screens = true;
    if (a.leaveShop) out.leaveShop = true;
    if (a.leaveParty) out.leaveParty = true;
    if (a.door !== undefined) out.door = a.door;
    if (a.budget) out.budget = a.budget;
    if (a.skip) out.skip = a.skip;
    if (a.stage1) out.stage1 = a.stage1;
    if (a.sb1) out.sb1 = [...(out.sb1 ?? []), ...a.sb1];
    if (a.dex) out.dex = a.dex;
    if (a.alt) out.alt = a.alt;
    if (a.outcome) out.outcome = a.outcome;
    if (a.flags) out.flags = [...(out.flags ?? []), ...a.flags];
    if (a.vars) out.vars = { ...(out.vars ?? {}), ...a.vars };
    if (a.items) out.items = [...(out.items ?? []), ...a.items];
    if (a.money) out.money = a.money;
    if (a.lend === false) out.lend = false;
    if (a.copy) out.copy = a.copy;
    if (a.tempFlags) out.tempFlags = true;
    if (a.via) out.via = a.via;
  }
  return out;
}
