// SPDX-License-Identifier: GPL-3.0-or-later

// FireRed (English) rev0, BPRE: the generators' config (tools/gen-tables.mjs, gen-expected.mjs, gen-pairs.mjs).
// It is BPEE's config (tools/games/bpee.mjs) with FireRed's differences applied on top, so the shape the client reads is
// the same. What FireRed has no counterpart for is NOT invented: it is left out of the tables and listed in `pending`
// (printed into lua/data/bpre/symbols.lua) with the work that fills it.
// LeafGreen and rev1 are the same file with another `.sym` and ROM hash.
import bpee from './bpee.mjs';

// ---------------------------------------------------------------- symbols
// Emerald name used by the client -> the pret name in pokefirered.sym. The key stays (Lua and the stub read ADDR_<key>).
// `review`: the counterpart does the same job but the stub's use of it must be re-read against its body against the stub's use of it.
const alias = {
  // the pixel OBS styles (lib/obs.lua): the Normal font's glyphs and widths are file statics in FireRed
  gFontNormalLatinGlyphs: 'sFontNormalLatinGlyphs',
  gFontNormalLatinGlyphWidths: 'sFontNormalLatinGlyphWidths',
  // names of the hook's own functions (hooks.caller/callee are resolved through this table too)
  BattleSetup_StartTrainerBattle: 'StartTrainerBattle',
  BattleSetup_StartWildBattle: 'StartWildBattle',
  // the end of the story: FireRed's Hall of Fame script runs `special EnterHallOfFame` where Emerald's runs `special GameClear`
  // (flag, ribbons, respawn, then the Hall of Fame screen and the credits); the lock-step barrier holds that special on both
  GameClear: 'EnterHallOfFame',
  // symbols
  sSavedLinkPlayers: 'gSavedLinkPlayers',                       // review: a global array in FireRed, a static in Emerald
  // ChooseHalfPartyForBattle would overwrite gMain.savedCallback: the stub sets its own and calls the screen directly
  InitChooseHalfPartyForBattle: 'InitChooseMonsForBattle',      // (CHOOSE_MONS_FOR_CABLE_CLUB_BATTLE = 0: HP > 0, any count)
  CopyMonToPC: 'SendMonToPC',                                   // review: static in FireRed, returns the same box result
  GetItemHoldEffect: 'ItemId_GetHoldEffect',                    // review
  GetItemImportance: 'ItemId_GetImportance',                    // review
  SetStandardWindowBorderStyle: 'SetStdWindowBorderStyle',
  Task_HandleMultichoiceInput: 'Task_MultichoiceMenu_HandleInput', // review: static, same role
  gText_SavingDontTurnOff: 'gText_SavingDontTurnOffThePower',   // what SaveDialogCB_PrintSavingDontTurnOffPower prints
  EventScript_EndSmash: 'EventScript_RockSmashNoEncounter',     // "releaseall; end": the script a cancelled battle jumps to
  sMoveSlotToReplace: 'sMoveSwapCursorPos',                     // the static GetMoveSlotToReplace returns
  // statics that share their name with other controllers' copies: 'Name@Neighbor' picks the one nearest to Neighbor
  OppIntro_WaitForShinyAnimAndHealthbox: 'Intro_WaitForShinyAnimAndHealthbox@OpponentBufferRunCommand',
  OppIntro_DelayAndEnd: 'Intro_DelayAndEnd@OpponentBufferRunCommand',
  LinkOpp_CompleteOnBattlerSpriteCallbackDummy: 'CompleteOnBattlerSpriteCallbackDummy@LinkOpponentBufferRunCommand',
  GenerateFishingWildMon: 'GenerateFishingEncounter',           // new-shape hook (wild_gen_fish): extra rod parameter
  CreateWildMon: 'GenerateWildMon',                             // new-shape: FireRed adds the slot parameter
  ItemUseInBattle_PokeBall: 'BattleUseFunc_PokeBallEtc',        // new-shape hook (wild_ball_use): another item-use framework
  SaveSavingMessageCallback: 'SaveDialogCB_PrintSavingDontTurnOffPower', // new-shape hook (save_message)
  // the start menu the bench drives (harness/scenarios/joint-save.mjs saveFromMenu): the actions shown, how many
  sCurrentStartMenuActions: 'sStartMenuOrder',
  sNumStartMenuActions: 'sNumStartMenuItems',
  gBackupMapLayout: 'VMap',                                     // the same struct BackupMapLayout (lib/follow.lua)
  // the bench's battle controllers: four statics share the name, the player controller's is the one the bench waits on
  HandleInputChooseAction: 'HandleInputChooseAction@PlayerBufferRunCommand',
  // the player controller's return from the bag (the stub's ball_controllers swaps it for the Ball's target choice); the
  // Pokedude and link-partner controllers have their own static copy, and the last one in the .sym file is not the player's
  CompleteWhenChoseItem: 'CompleteWhenChoseItem@PlayerBufferRunCommand',
  // the shared scenes' menus (lib/screen.lua, the parallel pick in lib/coop.lua): the script yes/no task (data[2] is the
  // same 5-frame timer), script_menu.c's input delay, and menu.c's struct Menu (+2 cursorPos), one of several sMenu statics
  Task_HandleYesNoInput: 'Task_YesNoMenu_HandleInput',
  sProcessInputDelay: 'sDelay',
  'sMenu#3': 'sMenu@sYesNoWindowId',
  // the tweaks (lib/tweaks.lua): Emerald's function names for FireRed's
  EncounterOddsCheck: 'DoWildEncounterRateDiceRoll',
  gTMHMLearnsets: 'sTMHMLearnsets',                             // the same table, static in FireRed (8 bytes a species)
  ItemUseOutOfBattle_EvolutionStone: 'FieldUseFunc_EvoItem',
  ItemUseOutOfBattle_CannotUse: 'FieldUseFunc_OakStopsYou',     // the "cannot use" pointer every key item holds
};
// Emerald's tweak sites (lib/tweaks.lua `Func+0xOFF`) -> FireRed's `Func+0xOFF`, found by disassembling both bodies
// The same function and offset, or the offset it moved to. A site not listed is not on FireRed (false).
const sameSites = {
  ChooseWildMonIndex_Land: [0xa, 0x14, 0x16],
  ChooseWildMonIndex_WaterRock: [0xa, 0x14, 0x16],
  ChooseWildMonIndex_Fishing: [0x32, 0x3a, 0x42, 0x48, 0x50, 0x56, 0x5e, 0x66, 0x6c, 0x74, 0x7a, 0x82, 0x88, 0x8e, 0x90],
  Cmd_getexp: [0x154, 0x25a], MonGainEVs: [0x42, 0x48], Task_LearnedMove: [0x32], IsHMMove2: [0x1e], IsMoveHm: [0x18],
  Cmd_tryKO: [0x198, 0x210], IsRunningDisallowed: [0x10], TryProduceOrHatchEgg: [0x5e],
};
for (const [fn, offs] of Object.entries(sameSites)) for (const o of offs) alias[`${fn}+0x${o.toString(16)}`] = `${fn}+0x${o.toString(16)}`;
Object.assign(alias, {
  'EncounterOddsCheck+0x10': 'DoWildEncounterRateDiceRoll+0x10', 'EncounterOddsCheck+0x12': 'DoWildEncounterRateDiceRoll+0x12',
  'Cmd_getexp+0x33e': 'Cmd_getexp+0x342',
  'Overworld_IsBikingAllowed+0xc': 'Overworld_IsBikingAllowed+0x8',
  'PlayerNotOnBikeMoving+0x76': 'PlayerNotOnBikeMoving+0x62',
  'EnterSafariMode+0x12': 'EnterSafariMode+0xe', 'EnterSafariMode+0x1a': 'EnterSafariMode+0x16', 'SafariZoneTakeStep+0x12': 'SafariZoneTakeStep+0xe',
  'Cmd_trygivecaughtmonnick+0xda': 'Cmd_trygivecaughtmonnick+0xd2', 'Cmd_trygivecaughtmonnick+0xfa': 'Cmd_trygivecaughtmonnick+0xf2',
  'PokemonUseItemEffects+0x454': 'PokemonUseItemEffects+0x450', 'PokemonUseItemEffects+0x456': 'PokemonUseItemEffects+0x452',
});

// -> lua/data/bpre/tweaks.lua (lib/tweaks.lua, lib/randomizer.lua): what differs from Emerald's rule besides the address. The
// sites (alias above) keep Emerald's rule; `sites` replace the original halfword and values of one, `add` are sites FireRed has and
// Emerald does not (fn + offset, resolved from the .sym), `drop` Emerald sites with no FireRed counterpart. `counts`: table sizes.
const tweaks = {
  rate: { div: 1600, orig: [0x21C8, 0x00C9] }, // MAX_ENCOUNTER_RATE 1600 (Emerald: 2880); the table is computed from it
  sites: {
    'PlayerNotOnBikeMoving+0x76': { orig: 0xD029, map: { true: 0xD129 } },       // beq (walk without B) -> bne
    'EnterSafariMode+0x1a': { orig: 0x0092, map: { 1000: 0x00D2 } },             // lsls #2 (600 steps) -> lsls #3 (1200)
  },
  add: [ // egg hatch: the step counter (a u8, hatch at 255) is cut to 7 bits and compared with 127: every 128 steps
    { fn: 'TryProduceOrHatchEgg', off: 0x7c, orig: 0x0600, key: 'egg_hatch', map: { 200: 0x0640 } },
    { fn: 'TryProduceOrHatchEgg', off: 0x7e, orig: 0x0E00, key: 'egg_hatch', map: { 200: 0x0E40 } },
    { fn: 'TryProduceOrHatchEgg', off: 0x80, orig: 0x28FF, key: 'egg_hatch', map: { 200: 0x287F } },
    // reusable TMs: FireRed's teaching animation has two callbacks of its own that remove the TM, besides Task_LearnedMove
    // (which Emerald has too, and which only the animation cut short with B reaches): the same bhi made unconditional
    { fn: 'CB2_UseItem', off: 0x5e, orig: 0xD803, key: 'tm_reusable', map: { true: 0xE003 } },
    { fn: 'CB2_UseTMHMAfterForgettingMove', off: 0x76, orig: 0xD803, key: 'tm_reusable', map: { true: 0xE003 } },
  ],
  counts: { trainers: 743, items: 375, money: 105 },
  // lib/coop.lua level_cap = "boss" (5a): the party (pret's sParty_ name; a list = the highest of them) whose strongest Pokemon is the
  // cap for 0..8 badges. Emerald's table is the default in lib/coop.lua; the generator reads each level from pret's trainer_parties.h.
  // lib/challenge.lua one encounter per area (5a): FireRed has nine spare flags for 197 map sections, so the marks are a 32-byte
  // bitmap by section at SaveBlock1.unused + off (lib/solo.lua uses +0, lib/randomizer.lua +0x168)
  areas: { off: 0x40 },
  boss: ['LeaderBrock', 'LeaderMisty', 'LeaderLtSurge', 'LeaderErika', 'LeaderKoga', 'LeaderSabrina', 'LeaderBlaine', 'LeaderGiovanni',
    ['ChampionFirstSquirtle', 'ChampionFirstBulbasaur', 'ChampionFirstCharmander']],
  // FireRed's Pokedex has an unused byte (0xDA) before nationalMagic, so the magic is one byte later than Emerald's +0x1A
  dex: { magic: 0x1B },
  // The National Pokedex during a first playthrough (lib/tweaks.lua, lib/gamerules.lua). `special`: the special the map scripts
  // ask; `none`: a special that only answers FALSE, whose slot the first one borrows until the Hall of Fame. The rest is what
  // puts back a save that talked to Celio during Bill's first trip: his variable, the trip's, and the marks of the meteorite delivered
  dexStory: {
    special: 'IsNationalPokedexEnabled', none: 'ReadTrainerTowerAndValidate',
    celio: 'VAR_MAP_SCENE_ONE_ISLAND_POKEMON_CENTER_1F', trip: 'VAR_MAP_SCENE_CINNABAR_ISLAND',
    delivered: ['FLAG_GOT_MOON_STONE_FROM_JOYFUL_GAME_CORNER', 'FLAG_NO_ROOM_FOR_JOYFUL_GAME_CORNER_MOON_STONE'],
  },
  // lib/randomizer.lua: the tables' sizes and layouts on this ROM. Oak's lab has no sStarterMon: each ball's script holds the player's
  // species (+0x0a) and the rival's counter (+0x0f) as the u16 of a setvar; `slot` is the starter (Bulbasaur 1, Squirtle 2, Charmander 3)
  // the address stands for. `rival`: species 1-9 of a rival class trainer follow the starters (species -> slot; stage = (s - 1) % 3).
  // poolMax: FireRed cancels an evolution into a species above Mew while the National Pokedex is off, so nothing above 251 is drawn.
  rnd: {
    species: 412, trainers: 743, groups: 43, itemGfx: 92, itemMax: 374, keyPocket: 2, tutorMask: [0xFF, 0x7F], poolMax: 251,
    starterTypes: [12, 11, 10], // GRASS, WATER, FIRE: the ball order
    starters: [
      ['Bulbasaur', 0x0a, 1], ['Squirtle', 0x0a, 2], ['Charmander', 0x0a, 3],
      ['Bulbasaur', 0x0f, 3], ['Squirtle', 0x0f, 1], ['Charmander', 0x0f, 2],
    ].map(([b, off, slot]) => ({ fn: `PalletTown_ProfessorOaksLab_EventScript_${b}Ball`, off, slot })),
    rival: { classes: [81, 89, 90], slots: [1, 1, 1, 3, 3, 3, 2, 2, 2] },
  },
};

// [key or hook, status, the work that fills it, why]. Status: absent = no counterpart in FireRed; new-shape = a counterpart
// exists but the hook or the call must be written again; review = mapped above, to be re-read.
const pendingSyms = [
  ['AddItemIconSprite', 'absent', 'F3', 'FireRed calls it AddItemIconObject'],
  ['TrySetLinkBattleTowerEnemyPartyLevel', 'absent', 'F3', 'the multi-partner start has no counterpart in FireRed'],
  ['gTrainerBattleOpponent_B', 'absent', 'F3', 'FireRed has no second opponent (no BATTLE_TYPE_TWO_OPPONENTS)'],
  ['GetFrontierTrainerName', 'absent', 'F3', 'Battle Frontier; the stub reads the real trainer'],
  ['GetFrontierOpponentClass', 'absent', 'F3', 'as above'],
  ['GetFrontierTrainerFrontSpriteId', 'absent', 'F3', 'as above'],
  ['CopyFrontierTrainerText', 'absent', 'F3', 'as above'],
  ['PartyBoxPal_ParnterOrDisqualifiedInArena', 'new-shape', 'F3', 'inlined in GetPartyBoxPaletteFlags'],
  ['CurrentBattlePyramidLocation', 'absent', 'F3', 'Battle Pyramid'],
  ['FindLinkBattleMaster', 'absent', 'F3', 'part of the multi-partner start'],
  ['DisplayDadsAdviceCannotUseItemMessage', 'absent', 'F6', 'Emerald tutorial message; the wild-ball path in the bag differs'],
  ['FieldCB_ReturnToFieldNoScriptCheckMusic', 'new-shape', 'F3', 'the stub uses FieldCB_WarpExitFadeFromBlack (GAME_EVOLUTION_FIELD_CB)'],
  ['BattleScript_FrontierLinkBattleLost', 'absent', 'F3', 'Battle Frontier'],
  ['Task_FadeAndCloseBagMenu', 'new-shape', 'F3', 'wild_ball_use closes the bag with Bag_BeginCloseWin0Animation + ItemMenu_StartFadeToExitCallback'],
  ['DisplayItemMessage', 'new-shape', 'F3', 'wild_ball_use calls DisplayItemMessageInBag'],
  ['CloseItemMessage', 'new-shape', 'F6', 'as above'],
  ['SetUpMassOutbreakEncounter', 'absent', 'F6', 'Emerald-only (mass outbreaks)'],
  ['sWildFeebas', 'absent', 'F6', 'Emerald-only (Feebas tiles)'],
  ['QuizLadyOpenBagMenu', 'absent', 'F6', 'Emerald-only; the trade bag is the PC give bag in FireRed (tr_bag_open)'],
  ['InitMenuInUpperLeftCornerNormal', 'new-shape', 'F6', 'menu helpers differ (InitMenu, InitMenuDefaultCursorHeight)'],
  ['DisplayTextAndGetWidth', 'absent', 'F6', 'no counterpart (GetStringWidth exists)'],
  ['ConvertPixelWidthToTileWidth', 'absent', 'F6', 'no counterpart'],
  ['ScriptMenu_AdjustLeftCoordFromWidth', 'absent', 'F6', 'no counterpart'],
  ['Route101_EventScript_BirchsBag', 'absent', 'F5', 'Emerald starter scene; FireRed uses Oak\'s lab scripts (PalletTown_ProfessorOaksLab_*)'],
  ['Task_HandleStarterChooseInput', 'absent', 'F5', 'FireRed chooses the starter in a script, not in a task'],
  ['ShowSaveMessage', 'new-shape', 'F3', 'save_message is written on SaveDialogCB_* (patches/games/frlg.c)'],
  ['SaveDoSaveCallback', 'new-shape', 'F3', 'save_message is written on SaveDialogCB_* (patches/games/frlg.c)'],
  ['HideSaveInfoWindow', 'new-shape', 'F3', 'save_message is written on SaveDialogCB_* (patches/games/frlg.c)'],
  ['HideSaveMessageWindow', 'new-shape', 'F3', 'save_message is written on SaveDialogCB_* (patches/games/frlg.c)'],
];
// Mapped by alias, same job, but the stub's use of them must be re-read against FireRed's body
const review = ['sSavedLinkPlayers', 'CopyMonToPC', 'GetItemHoldEffect', 'GetItemImportance',
  'Task_HandleMultichoiceInput'].map((k) => [k, alias[k]]);
const pendingKeys = new Set(pendingSyms.map(([k]) => k));
// FireRed's own symbols for patches/games/frlg.c (true = Thumb code): design A's start and presentation,
// and the rewritten hooks' callees
const frSyms = {
  AddItemIconObject: true, // FireRed's name for Emerald's AddItemIconSprite (the Final Duel's crown)
  RunTasks: true, AnimateSprites: true, BuildOamBuffer: true, IsLinkTaskFinished: true, CB2_InitBattleInternal: true,
  SetCloseLinkCallback: true, SetLinkBattleEndCallbacks: true, // patches/coop_battle_sync.h close_again
  // a block of the cable goes whole (patches/coop_pair_battle.h cable_more): the engine's own step and what says a block is on its way
  LinkMain2: true, LinkCB_BlockSendBegin: true, LinkCB_BlockSend: true, gLinkCallback: false, gLinkStatus: false,
  GetBlockReceivedStatus: true, SendBlock: true, BitmaskAllOtherLinkPlayers: true,
  GetMultiplayerId: true, gBlockRecvBuffer: false, gReceivedRemoteLinkPlayers: false,
  IsDma3ManagerBusyWithBgCopy: true, ShowBg: true, BattleInterfaceSetWindowPals: true, BufferPartyVsScreenHealth_AtStart: true,
  SetPlayerBerryDataInBattleStruct: true, ResetBlockReceivedFlags: true, SetAllPlayersBerryData: true, InitLinkBattleVsScreen: true,
  CalculatePlayerPartyCount: true, CalculateEnemyPartyCount: true, InitBattleControllers: true, BattleInitAllSprites: true,
  BattleMainCB1: true, BattleMainCB2: true, gPreBattleCallback1: false,
  LinkOpponentBufferRunCommand: true, OpponentBufferRunCommand: true, SetControllerToOpponent: true, SetControllerToLinkOpponent: true,
  CB2_PreInitMultiBattle: true, CB2_HandleStartMultiBattle: true, InitLinkBtlControllers: true,
  SpriteCallbackDummy: true, IsCryPlayingOrClearCrySongs: true, FreeSpriteTilesByTag: true, FreeSpritePaletteByTag: true,
  m4aMPlayContinue: true, gMPlayInfo_BGM: false, m4aMPlayVolumeControl: true,
  gHealthboxSpriteIds: false, gBattlerSpriteIds: false, gBattleSpritesDataPtr: false, gBattlerPositions: false,
  OpponentHandleDrawTrainerPic: true, OpponentHandleTrainerSlide: true, LinkOpponentHandleDrawTrainerPic: true,
  OpponentBufferExecCompleted: true, PrepareBufferDataTransferLink: true,
  OppIntro_WaitForShinyAnimAndHealthbox: true, OppIntro_DelayAndEnd: true, LinkOpp_CompleteOnBattlerSpriteCallbackDummy: true,
  BattleAI_SetupAIData: true, gBattleResources: false, AI_TrySwitchOrUseItem: true, OpponentHandleChoosePokemon: true,
  GetBattlerPosition: true,
  BattleStringExpandPlaceholders: true, gDisplayedStringBattle: false, sText_TwoLinkTrainersWantToBattle: false,
  BeginBattleIntro: true, BattleIntroGetMonsData: true, BattleIntroPrepareBackgroundSlide: true, BtlController_EmitGetMonData: true, // intro_mons
  CB2_InitEndLinkBattle: true, CB2_EndLinkBattle: true, // the VS screen a link battle ends on (end_link)
  GetPartyBoxPaletteFlags: true, TryGenerateWildMon: true, HandleEndTurn_FinishBattle: true, gCurrentActionFuncId: false,
  Cmd_displaydexinfo: true, Cmd_givecaughtmon: true, Cmd_forcerandomswitch: true,
  PrintNotTheTimeToUseThat: true, IsPlayerPartyAndPokemonStorageFull: true, IsPokemonStorageFull: true,
  DisplayItemMessageInBag: true, Task_ReturnToBagFromContextMenu: true, Bag_BeginCloseWin0Animation: true,
  ItemMenu_StartFadeToExitCallback: true,
  GetStringWidth: true, MultichoiceList_PrintItems: true, Menu_InitCursor: true, // the trade menu (tr_menu)
  // the trade bag (tr_bag_open, tr_bag_pc): the Pokemon Storage PC's give bag, back to the script; the hook's copy of
  // CB2_ReturnToPokeStorage's first 8 bytes calls ResetTasks and loads gStorage
  GoToBagMenu: true, CB2_ReturnToFieldContinueScript: true, CB2_ReturnToPokeStorage: true, gStorage: false,
  gBagMenuState: false, // the bench's bag: struct BagStruct, the open pocket a u16 at +6 (Emerald's gBagPosition)
  SaveQuestLogData: true, PrintSaveTextWithFollowupFunc: true, SaveDialogCB_DoSave: true, CloseSaveStatsWindow_: true,
  CloseSaveMessageWindow: true, FieldCB_WarpExitFadeFromBlack: true,
  // the Quest Log ("Previously on your quest...", played on CONTINUE): non-zero while it records or plays a scene. Its playback
  // replays the recorded field input, a talk to the partner included (lib/trade.lua ignores that talk)
  gQuestLogState: false,
  // the help screen L or R opens (help_system.c): 1 from its opening until it has closed. It halts every callback of the game, the
  // stub's too, so the client reads this byte to tell it from a game that has stopped (lib/coop/frame.lua)
  sInHelpSystem: false,
  // no code of ours reads this one: a single function names sInHelpSystem, and this byte, two before it and named by three, is the
  // second witness port-syms asks for
  gHelpSystemToggleWithRButtonDisabled: false,
  Task_ListMenuHandleInput: true, // the script list menu's input task (field_specials.c; special ShowScrollableMultichoice): the bot's list answer
  CB2_HofIdle: true, // the Hall of Fame screen's idle callback (hall_of_fame.c; Emerald's is CB2_HallOfFame): the bench's long scene
  // the Pokemon Center nurse's heal effect (field_effect.c), replayed on the partner's screen (patches/games/frlg.c svc_tick)
  FldEff_PokecenterHeal: true, Task_PokecenterHeal: true,
  FieldEffectStart: true, sSpritePaletteTags: false,
  sMapNames: false, // the route guide's area names (GetMapName reads sMapNames[mapsec - KANTO_MAPSEC_START]); Emerald's are gRegionMapEntries
};
const syms = { ...Object.fromEntries(Object.entries(bpee.syms).filter(([k]) => !pendingKeys.has(k))), ...frSyms,
  ItemUseCB_EvolutionStone: true, Task_DoUseItemAnim: true, gPartyMenu: true };

// ---------------------------------------------------------------- hooks
// The 38 same-shape hooks of.2 (hook mechanics and `orig_*` prologue carry over; only the address changes).
// Then the 9 new-shape ones, rewritten in patches/games/frlg.c, and design A's 11. The 6 absent ones
// (Emerald's multi-partner start and Battle Frontier accessors) stay in `pending`: design A replaces them.
const sameShape = new Set([
  'vlink_main1', 'vlink_mp_id', 'pair_trainer_battle', 'pool_has_no_mons', 'pool_is_multi', 'pool_cant_switch', 'pool_party_order',
  'lvl_getexp', 'lvl_learn', 'lvl_stop', 'lvl_box', 'turn_choose', 'show_intro_text', 'pair_wild_battle', 'wild_intro', 'wild_run',
  'wild_run_check', 'wild_ball', 'catch_dex', 'catch_nick', 'catch_count', 'lvl_traded', 'ot_check', 'ball_emit', 'ball_anim',
  'ball_anim_partner', 'ball_task', 'link_send', 'link_recv', 'gift_additem', 'gift_removeitem', 'gift_givemon', 'gift_giveegg',
  'trade_talk', 'ff_first', 'ff_next', 'hm_knows', 'hm_surf', 'evo_item',
]);
const hooks = [
  ...bpee.hooks.filter((h) => sameShape.has(h.name)),
  { name: 'evo_item_cb', kind: 'entry', fn: 'ItemUseCB_EvolutionStone' }, // trade items as stones: see patches/coop_starters.h
  // new-shape: same job, FireRed's function (an entry hook with its own orig_* copy, or rewritten whole)
  { name: 'pool_force_switch', kind: 'entry', fn: 'Cmd_forcerandomswitch' },
  { name: 'pool_partner_pal', kind: 'entry', fn: 'GetPartyBoxPaletteFlags' },
  { name: 'wild_gen_land', kind: 'entry', fn: 'TryGenerateWildMon' },
  { name: 'wild_gen_fish', kind: 'entry', fn: 'GenerateFishingWildMon' },
  { name: 'wild_finish', kind: 'entry', fn: 'HandleEndTurn_FinishBattle' },
  { name: 'end_link', kind: 'word', caller: 'SetLinkBattleEndCallbacks', callee: 'CB2_InitEndLinkBattle' },
  { name: 'wild_ball_use', kind: 'entry', fn: 'ItemUseInBattle_PokeBall' },
  { name: 'catch_dexinfo', kind: 'entry', fn: 'Cmd_displaydexinfo' },
  { name: 'catch_give', kind: 'entry', fn: 'Cmd_givecaughtmon' },
  { name: 'save_message', kind: 'entry', fn: 'SaveSavingMessageCallback' },
  // design A. 'word': the one literal-pool word in `caller` holding `callee`|1 points at the stub (pass-through outside a pair battle)
  { name: 'pre_init', kind: 'word', caller: 'CB2_InitBattle', callee: 'CB2_PreInitMultiBattle' },
  { name: 'start_multi', kind: 'word', caller: 'CB2_InitBattleInternal', callee: 'CB2_HandleStartMultiBattle' },
  { name: 'intro_mons', kind: 'word', caller: 'BeginBattleIntro', callee: 'BattleIntroGetMonsData' },
  { name: 'ctrl_link_opp', kind: 'word', caller: 'InitLinkBtlControllers', callee: 'SetControllerToLinkOpponent' },
  { name: 'opp_exec_completed', kind: 'entry', fn: 'OpponentBufferExecCompleted' },
  { name: 'opp_intro_wait', kind: 'entry', fn: 'OppIntro_WaitForShinyAnimAndHealthbox' },
  { name: 'pic_draw_opp', kind: 'entry', fn: 'OpponentHandleDrawTrainerPic' },
  { name: 'pic_slide_opp', kind: 'entry', fn: 'OpponentHandleTrainerSlide' },
  { name: 'pic_draw_link', kind: 'entry', fn: 'LinkOpponentHandleDrawTrainerPic' },
  { name: 'ai_setup', kind: 'entry', fn: 'BattleAI_SetupAIData' },
  { name: 'ai_switch', kind: 'entry', fn: 'AI_TrySwitchOrUseItem' },
  { name: 'opp_choose_mon', kind: 'entry', fn: 'OpponentHandleChoosePokemon' },
  // the trade bag: the PC give bag's TM Case and Berry Pouch return to the PC; during the trade bag, to our script
  { name: 'tr_bag_pc', kind: 'entry', fn: 'CB2_ReturnToPokeStorage' },
];
const pendingHooks = [
  ['pair_enemy_level', 'absent', 'F3', 'multi-partner start (replaced by design A)'],
  ['wild_link_master', 'absent', 'F3', 'multi-partner start'],
  ['show_trainer_name', 'absent', 'F3', 'Battle Frontier accessor (design A reads the trainer table)'],
  ['show_trainer_class', 'absent', 'F3', 'as above'],
  ['show_trainer_pic', 'absent', 'F3', 'as above'],
  ['show_trainer_text', 'absent', 'F3', 'as above'],
];

// ---------------------------------------------------------------- literals
// Same two literals, FireRed's flag names (one hit each: 0x00080982 in Cmd_getexp, 0x00000902 in HandleTurnActionSelectionState)
const literals = [
  { name: 'getexp_mask', fn: 'Cmd_getexp',
    value: '(BATTLE_TYPE_LINK | BATTLE_TYPE_TRAINER_TOWER | BATTLE_TYPE_BATTLE_TOWER | BATTLE_TYPE_SAFARI | BATTLE_TYPE_EREADER_TRAINER)',
    clear: '(BATTLE_TYPE_LINK | BATTLE_TYPE_BATTLE_TOWER)' },
  { name: 'items_mask', fn: 'HandleTurnActionSelectionState',
    value: '(BATTLE_TYPE_LINK | BATTLE_TYPE_BATTLE_TOWER | BATTLE_TYPE_EREADER_TRAINER)',
    clear: '(BATTLE_TYPE_LINK | BATTLE_TYPE_BATTLE_TOWER)' },
];

// ---------------------------------------------------------------- constants
// key -> FireRed expression (the key is what the client reads; the expression is what pret calls it in FireRed)
const swap = {
  GFX_BRENDAN: 'OBJ_EVENT_GFX_RED_NORMAL',     // the two player sprites: Red (boy) and Leaf (girl)
  GFX_MAY: 'OBJ_EVENT_GFX_GREEN_NORMAL',
  FLAG_SYS_PC_LANETTE: 'FLAG_SYS_NOT_SOMEONES_PC', // review: "the PC is Bill's, not Someone's" is the FireRed counterpart
  // The client's own vars. Unused in FireRed: nothing in src, include, data or asm references them (the generator re-checks it
  // on every run). 0x40DB, 0x40DC and 0x40F7-0x40FF are the same ids as Emerald; 0x40B8 and 0x40BB are referenced in FireRed,
  // so the Final Duel pair moves to 0x40C0-0x40C1.
  VAR_COOP_SAVE: 'VAR_0x40DB', VAR_COOP_QIN: 'VAR_0x40DC',
  VAR_COOP_CHEAT: 'VAR_0x40F7', VAR_COOP_CHEAT_LOG: 'VAR_0x40F8', VAR_COOP_CHEAT_N: 'VAR_0x40FF',
  VAR_COOP_DUELS: 'VAR_0x40C0', VAR_COOP_DUEL_WINS: 'VAR_0x40C1',
  // the rival's starter line (R + 1; 0 = vanilla), per player. Unreferenced in pret (the generator's var scan re-checks it).
  VAR_COOP_RIVAL: 'VAR_0x40C2',
  // the home town, where the Final Duel is offered (pret MAP_PALLET_TOWN: group 3, map 0; lib/duel.lua)
  HOME_GROUP: 3, HOME_MAP: 0,
  // the two players' own front pictures (Red and Leaf)
  TRAINER_PIC_PARTNER_M: 'TRAINER_PIC_RED', TRAINER_PIC_PARTNER_F: 'TRAINER_PIC_LEAF',
  // the mailbox: free EWRAM above FireRed's saveblocks, up to MB_SIZE
  MAILBOX: 0x0203F780,
  // below the mailbox is newlib's impure_data (not zero); from the mailbox on nothing writes
  FREE_EWRAM: 0x0203F780,
  // metatile attributes (pokefirered include/fieldmap.h, global.fieldmap.h): 640 primary metatiles, the attributes after the
  // callback in struct Tileset, a u32 each with the behavior in bits 0-8
  METATILES_PRIMARY: 640, TILESET_ATTRS: 0x14, METATILE_ATTR_BYTES: 4, METATILE_BEHAVIOR_MASK: 0x1FF,
  // SaveBlock layout (pret pokefirered include/global.h, the structs' own offset comments; each one is read on the bench). The
  // unused area is SaveBlock1 unused_348C (400 bytes; Emerald's is unused_3598).
  SB1_FLAGS: 0xEE0, SB1_VARS: 0x1000, SB1_MONEY: 0x290, SB2_KEY: 0xF20, SB1_GAME_STATS: 0x1200, SB1_DAYCARE: 0x2F80, SB1_BAG: 0x310,
  SB1_SEEN1: 0x5F8, SB1_SEEN2: 0x3A18, SB1_UNUSED: 0x348C, SB1_UNUSED_BYTES: 400,
  // struct Bag in FireRed: 42 items, 30 key items, 13 balls, 58 TMs and HMs, 43 berries (4 bytes a slot, in that order)
  BAG_ITEMS_AT: 0, BAG_ITEMS_N: 42, BAG_KEY_AT: 0xA8, BAG_KEY_N: 30, BAG_BALLS_AT: 0x120, BAG_BALLS_N: 13,
  BAG_TMS_AT: 0x154, BAG_TMS_N: 58, BAG_BERRIES_AT: 0x23C, BAG_BERRIES_N: 43,
  // EnableNationalPokedex in FireRed (src/event_data.c): another magic and var value than Emerald's
  NAT_MAGIC: 0xB9, NAT_VALUE: 0x6258,
  // FireRed's struct Pokedex has an unused byte at +2: nationalMagic is at +3 (SaveBlock2 + 0x1B)
  SB2_DEX_MAGIC: 0x1B,
  // the route guide (lib/guide.lua): a hidden item packs { u8 flag offset, quantity | underfoot << 7 } at +10 (pret macros/map.inc),
  // and the area names are sMapNames, one pointer per section from KANTO_MAPSEC_START (MAPSEC_PALLET_TOWN 0x58) to MAPSEC_NONE
  // (0xC5): 109 (its size 0x1B4 / 4 in pokefirered.sym; region_map_sections.h is generated, so the numbers are written here)
  HIDDEN_ITEM_PACKED: 1, MAP_NAMES_FIRST: 0x58, MAP_NAMES_N: 109,
  // the pixel OBS styles (lib/obs.lua): Kanto's badge set, and the eight Gym Leaders in badge order (Boulder ... Earth)
  BADGE_SET: 1,
  GYM_LEADER_1: 'TRAINER_LEADER_BROCK', GYM_LEADER_2: 'TRAINER_LEADER_MISTY', GYM_LEADER_3: 'TRAINER_LEADER_LT_SURGE',
  GYM_LEADER_4: 'TRAINER_LEADER_ERIKA', GYM_LEADER_5: 'TRAINER_LEADER_KOGA', GYM_LEADER_6: 'TRAINER_LEADER_SABRINA',
  GYM_LEADER_7: 'TRAINER_LEADER_BLAINE', GYM_LEADER_8: 'TRAINER_LEADER_GIOVANNI',
};
const dropConsts = [
  ['BT_TWO_OPPONENTS', 'absent', 'F3', 'bit 15 is BATTLE_TYPE_GHOST in FireRed (see BT_GHOST)'],
  ['BT_TOWER_LINK_MULTI', 'absent', 'F3', 'Battle Frontier'],
  ['GYM5_VAR', 'absent', 'F3', 'the counter of the Petalburg gym'],
  ['GYM5_BEATEN', 'absent', 'F3', 'the counter of the Petalburg gym'],
  ['GYM5_HIDE_GUIDE', 'absent', 'F3', 'the counter of the Petalburg gym'],
  ['GYM5_MART', 'absent', 'F3', 'the counter of the Petalburg gym'],
  ['FACILITY_MULTI_OR_EREADER', 'absent', 'F3', 'Battle Frontier'],
  ['FRONTIER_PLAYER_WON_TEXT', 'absent', 'F3', 'Battle Frontier'],
];
const dropKeys = new Set(dropConsts.map(([k]) => k));
const keyOf = (e) => (typeof e === 'string' ? e : e[0]);
// GYM5_*: Emerald's fifth gym counts badges (lua/lib/gamerules.lua), no gym here does
const consts = bpee.consts.filter((e) => !dropKeys.has(keyOf(e)) && !keyOf(e).startsWith('GYM5_')).map((e) => (swap[keyOf(e)] !== undefined ? [keyOf(e), swap[keyOf(e)]] : e));
consts.push(['VAR_COOP_RIVAL', swap.VAR_COOP_RIVAL],
  ['BT_GHOST', 'BATTLE_TYPE_GHOST'], ['BT_TRAINER_TOWER', 'BATTLE_TYPE_TRAINER_TOWER'], // FireRed-only flags the port needs
  ['BT_IS_MASTER', 'BATTLE_TYPE_IS_MASTER'], ['BT_LINK_IN_BATTLE', 'BATTLE_TYPE_LINK_IN_BATTLE'], 'SPECIES_UNOWN', 'FADE_FROM_BLACK',
  ['SB1_DAYCARE_5', 0x3C98]); // route5DayCareMon, the day care of one place on Route 5

// Deliveries also given to the partner (lua/lib/gifts.lua). Drawn from FireRed's gym and key-item scripts.
const giftConsts = ['POCKET_KEY_ITEMS', 'ITEM_HM01', 'ITEM_HM08', 'ITEM_BICYCLE',
  // the 8 Gym Leaders' TMs: Rock Tomb, Water Pulse, Shock Wave, Giga Drain, Toxic, Psychic-type TM04, Fire Blast, Earthquake
  'ITEM_TM39', 'ITEM_TM03', 'ITEM_TM34', 'ITEM_TM19', 'ITEM_TM06', 'ITEM_TM04', 'ITEM_TM38', 'ITEM_TM26', 'OBJ_EVENT_GFX_ITEM_BALL'];
const tradeConsts = ['ITEM_ORANGE_MAIL', 'ITEM_RETRO_MAIL'];
// symbols.lua `gifts` (tools/games/bpee.mjs). FireRed has one bike (a key item like any other, nothing to swap). The gift Pokemon
// each player picks for themselves (default): Oak's three starters (FireRed gives the starter with
// givemon, so without this the partner would get the same one) and the Fighting Dojo's Hitmonlee / Hitmonchan choice.
const gifts = {
  leaderTm: ['ITEM_TM39', 'ITEM_TM03', 'ITEM_TM34', 'ITEM_TM19', 'ITEM_TM06', 'ITEM_TM04', 'ITEM_TM38', 'ITEM_TM26'],
  bikes: ['ITEM_BICYCLE'],
  ownChoice: ['SPECIES_BULBASAUR', 'SPECIES_SQUIRTLE', 'SPECIES_CHARMANDER', 'SPECIES_HITMONLEE', 'SPECIES_HITMONCHAN'],
  // key items each player picks for themselves (the Mt. Moon fossils): neither given nor taken from the partner
  ownItems: ['ITEM_HELIX_FOSSIL', 'ITEM_DOME_FOSSIL'],
};

const pendingConsts = [
  ...dropConsts,
  ['FLAG_RESCUED_BIRCH', 'absent', 'F5', 'named flag of the Emerald story; the FireRed start is Oak\'s lab (FLAG_SYS_POKEMON_GET stays per player)'],
  ['FLAG_RECEIVED_BIKE', 'new-shape', 'F5', 'FireRed gives a voucher (FLAG_GOT_BIKE_VOUCHER) and the item ITEM_BICYCLE'],
  ['SPECIES_CHIKORITA, SPECIES_CYNDAQUIL, SPECIES_TOTODILE', 'absent', 'F6', 'the Emerald dex-upgrade gift list has no FireRed counterpart (gifts.ownChoice has FireRed\'s own draft)'],
];

// The one-time gift Pokemon and eggs, each player's own (tools/games/bpee.mjs giftOnce). FireRed's hidden Eevee ball is never
// shown again by the game
const giftOnce = [
  [1, 53, 'FLAG_GOT_LAPRAS_FROM_SILPH'], // Silph Co. 7F
  [10, 11, 'FLAG_GOT_EEVEE', 'FLAG_HIDE_EEVEE_BALL'], // Celadon Condominiums roof room
  [16, 0, 'FLAG_BOUGHT_MAGIKARP'], // Route 4 Pokemon Center
  [3, 55, 'FLAG_GOT_TOGEPI_EGG'], // Five Island Water Labyrinth
];

// ---------------------------------------------------------------- flag and var policy (draft)
const flags = {
  // the two Mt. Moon fossil flags too: each player keeps the fossil they picked, and Cinnabar's lab
  // and Fuchsia's warden read which one this player has
  perPlayer: ['FLAG_SYS_POKEMON_GET', 'FLAG_SYS_POKEDEX_GET', 'FLAG_SYS_NATIONAL_DEX', 'FLAG_GOT_DOME_FOSSIL', 'FLAG_GOT_HELIX_FOSSIL',
    // written when the Cable Club floor loads, from this save's own Wonder Card: synced, it held a player alone at the escalator
    'FLAG_HIDE_MG_DELIVERYMEN'],
  // the Fighting Dojo's and Mt. Moon's "already picked" flag and the two objects' hide flags: each player picks for themselves, so
  // a partner who was not there still can (lib/coop/pick.lua _field_answer). Written as not synced only: the script analysis
  // still reads them as story flags, which is what keeps the ball scripts in the one-time table and gives each pick its done flag
  ownPick: ['FLAG_GOT_HITMON_FROM_DOJO', 'FLAG_HIDE_DOJO_HITMONLEE_BALL', 'FLAG_HIDE_DOJO_HITMONCHAN_BALL',
    'FLAG_GOT_FOSSIL_FROM_MT_MOON', 'FLAG_HIDE_DOME_FOSSIL', 'FLAG_HIDE_HELIX_FOSSIL',
    // the gift Pokemon and eggs (giftOnce)
    'FLAG_GOT_LAPRAS_FROM_SILPH', 'FLAG_GOT_EEVEE', 'FLAG_HIDE_EEVEE_BALL', 'FLAG_BOUGHT_MAGIKARP', 'FLAG_GOT_TOGEPI_EGG',
    'FLAG_NO_ROOM_FOR_TOGEPI_EGG'],
  transient: [ // session or console state, not story
    'FLAG_SYS_FLASH_ACTIVE', 'FLAG_SYS_USE_STRENGTH', 'FLAG_SYS_ON_CYCLING_ROAD', 'FLAG_SYS_SAFARI_MODE', 'FLAG_SYS_CRUISE_MODE',
    'FLAG_SYS_RESET_RTC_ENABLE', 'FLAG_SYS_MYSTERY_GIFT_ENABLED', 'FLAG_SYS_RIBBON_GET', 'FLAG_SHOWN_BOX_WAS_FULL_MESSAGE',
    'FLAG_SYS_SPECIAL_WILD_BATTLE', 'FLAG_SYS_QL_DEPARTED', 'FLAG_SYS_VS_SEEKER_CHARGING', 'FLAG_SYS_WHITE_FLUTE_ACTIVE',
    'FLAG_SYS_BLACK_FLUTE_ACTIVE', 'FLAG_SYS_NOT_SOMEONES_PC', 'FLAG_SYS_INFORMED_OF_LOCAL_WIRELESS_PLAYER',
    'FLAG_SYS_PC_STORAGE_DISABLED', 'FLAG_SYS_SET_TRAINER_CARD_PROFILE', 'FLAG_SYS_SAW_HELP_SYSTEM_INTRO',
  ],
  // unique legendaries: the encounter closers (FOUGHT) and the map object that shows them (HIDE_)
  legend: [
    'FLAG_FOUGHT_ARTICUNO', 'FLAG_FOUGHT_ZAPDOS', 'FLAG_FOUGHT_MOLTRES', 'FLAG_FOUGHT_MEWTWO', 'FLAG_FOUGHT_DEOXYS',
    'FLAG_FOUGHT_LUGIA', 'FLAG_FOUGHT_HO_OH',
    'FLAG_HIDE_ARTICUNO', 'FLAG_HIDE_ZAPDOS', 'FLAG_HIDE_MOLTRES', 'FLAG_HIDE_MEWTWO', 'FLAG_HIDE_DEOXYS', 'FLAG_HIDE_LUGIA',
    'FLAG_HIDE_HO_OH',
  ],
  // FireRed has no *_STATE flags; the map-object toggles follow the same HIDE_ rule
  skip: bpee.flags.skip,
  toggle: String.raw`^FLAG_(HIDE_|.*_(SWITCH\d*|TOGGLE)$)`,
  tempCount: bpee.flags.tempCount,
  // ground and hidden items, per player: FireRed's item balls hide with FLAG_HIDE_<MAP>_<ITEM> flags scattered among the
  // story's, so they are read from the maps (an item ball whose script is <Map>_EventScript_Item*), plus the hidden items
  items: { names: '^FLAG_HIDDEN_ITEM_', balls: '_EventScript_Item' },
  // the flags a new game sets (never a one-time scene's "done" mark, tools/gen-tables.mjs)
  preset: { file: 'data/event_scripts.s', label: 'EventScript_ResetAllMapFlags' },
  // flags the client reads by name: the badges and the game clear (FLAG_RESCUED_BIRCH and FLAG_RECEIVED_BIKE: see pending)
  named: ['FLAG_BADGE01_GET', 'FLAG_BADGE02_GET', 'FLAG_BADGE03_GET', 'FLAG_BADGE04_GET',
    'FLAG_BADGE05_GET', 'FLAG_BADGE06_GET', 'FLAG_BADGE07_GET', 'FLAG_BADGE08_GET', 'FLAG_SYS_GAME_CLEAR', 'FLAG_SYS_B_DASH',
    // the progression gifts the reunite hands to the game that adopts a story (lua/lib/reunite.lua ITEMS_NAMED)
    'FLAG_GOT_HM01', 'FLAG_GOT_HM02', 'FLAG_GOT_HM03', 'FLAG_GOT_HM04', 'FLAG_GOT_HM05', 'FLAG_GOT_HM06', 'FLAG_GOT_OLD_ROD',
    'FLAG_GOT_GOOD_ROD', 'FLAG_GOT_SUPER_ROD', 'FLAG_GOT_COIN_CASE', 'FLAG_GOT_SS_TICKET', 'FLAG_GOT_BICYCLE', 'FLAG_GOT_POKE_FLUTE',
    'FLAG_GOT_ITEMFINDER', 'FLAG_GOT_VS_SEEKER', 'FLAG_HIDE_SILPH_SCOPE', 'FLAG_HIDE_CELADON_ROCKETS'],
};
const vars = {
  count: bpee.vars.count,
  tempCount: bpee.vars.tempCount,
  // the story state vars of FireRed are VAR_MAP_SCENE_*; the ones below are minigames or per-player
  shared: '^VAR_MAP_SCENE_',
  notShared: ['VAR_MAP_SCENE_TRAINER_TOWER', 'VAR_MAP_SCENE_FUCHSIA_CITY_SAFARI_ZONE_ENTRANCE',
    'VAR_MAP_SCENE_CINNABAR_ISLAND_POKEMON_LAB_EXPERIMENT_ROOM_REVIVE_STATE',
    'VAR_MAP_SCENE_POKEMON_CENTER_TEALA', 'VAR_MAP_SCENE_INDIGO_PLATEAU_EXTERIOR',
    'VAR_VERMILION_CITY_TICKET_CHECK_TRIGGER', 'VAR_MAP_SCENE_ROUTE16', 'VAR_MAP_SCENE_PEWTER_CITY_MUSEUM_1F'], // the last three: the side of a guard, a gate or a counter this player is on (tools/latch-scan.mjs)
  // each player's own, never held for the partner: the Cable Club's own tutorial on the first visit upstairs, and the credits, which only
  // the winner's own game sets, after its Hall of Fame (src/hall_of_fame.c SetWarpsToRollCredits)
  ownScenes: ['VAR_MAP_SCENE_POKEMON_CENTER_TEALA', 'VAR_MAP_SCENE_INDIGO_PLATEAU_EXTERIOR'],
  // story in the versions up to 0.1.0-alpha.5: a room with one still compares them
  onceShared: ['VAR_MAP_SCENE_INDIGO_PLATEAU_EXTERIOR', 'VAR_VERMILION_CITY_TICKET_CHECK_TRIGGER', 'VAR_MAP_SCENE_ROUTE16',
    'VAR_MAP_SCENE_PEWTER_CITY_MUSEUM_1F'],
  // the S.S. Anne, as Emerald's boats (tools/games/bpee.mjs): its own state is the side of the pier's ticket guard this player stands on.
  // With the partner aboard whoever lost there and woke up in the city shows the ticket alone; the boarding from the city is for both.
  // `open`: once she has left (var 3), the same pier tiles only sail to the Sevii Islands, and each player goes their own way
  ferries: [{ state: ['VAR_VERMILION_CITY_TICKET_CHECK_TRIGGER'], shores: ['^SSAnne_'], open: { VAR_MAP_SCENE_VERMILION_CITY: 3 } }],
  extraShared: [],
  unused: '^VAR_UNUSED',  // none in FireRed: the VAR_COOP_* picks are verified by a scan of pret instead
};

// ---------------------------------------------------------------- trainer pairings (a draft)
const pairs = {
  ...bpee.pairs,
  boss: ['TRAINER_CLASS_LEADER', 'TRAINER_CLASS_ELITE_FOUR', 'TRAINER_CLASS_CHAMPION', 'TRAINER_CLASS_RIVAL_EARLY',
    'TRAINER_CLASS_RIVAL_LATE', 'TRAINER_CLASS_BOSS'],
  rival: '^TRAINER_RIVAL_',
  doc: {
    title: 'Trainer pairings (FireRed draft)',
    excluded: ' and the Trainer Tower (another mode).',
    gymScript: 'Common_EventScript_SetGymTrainers',
    rival: '6. **The rival** (`TRAINER_RIVAL_*`) is never paired with anyone in this draft. How the rival\'s party is shared between the two players is not decided yet; the rows are only marked.\n',
    rivalSummary: 'rival battles (marked)',
    rivalKind: 'rival',
    rivalLua: 'the rival',
    draft: '> **DRAFT.** The rule is Emerald\'s, applied unchanged to FireRed\'s trainers and maps. Nothing here has been reviewed for FireRed: gym leaders with 5-6 Pokémon, the Rocket and League bosses and the Safari/Trainer Tower trainers are the open questions. The client cannot read it yet (no stub for FireRed).\n\n',
  },
};

// (tools/trainer-cats.mjs): FireRed's classes. The rival is RIVAL_EARLY / RIVAL_LATE; the Champion has one id per starter the
// rival picked (CHAMPION_FIRST_*), the Elite Four and Champion second round (TRAINER_ELITE_FOUR_*_2, CHAMPION_REMATCH_*) is post-game;
// the only evil boss is Giovanni (BOSS), the Rocket grunts stay route trainers.
const cats = {
  classes: {
    leader: ['TRAINER_CLASS_LEADER'], elite: ['TRAINER_CLASS_ELITE_FOUR'], champion: ['TRAINER_CLASS_CHAMPION'],
    rival: ['TRAINER_CLASS_RIVAL_EARLY', 'TRAINER_CLASS_RIVAL_LATE'],
    evil: ['TRAINER_CLASS_BOSS'],
  },
  postName: '_REMATCH_|^TRAINER_ELITE_FOUR_\\w+_2$',
  rematch: { file: 'src/vs_seeker.c', row: '\\{\\s*\\{([^}]*)\\}\\s*,\\s*MAP\\(' },
  personStrip: '_(SQUIRTLE|BULBASAUR|CHARMANDER)$',
  expect: { leader: 8, elite: 4, champion: 1 },
};

// The small Red and Leaf (lib/art.lua). The partner is drawn as a smaller copy of the player's
// own character: two rows of the torso are cut from every frame (the head and the feet stay pixel for pixel), as Emerald's
// small Brendan and May. The row maps are ours, the pixels are the game's and are made at start from the ROM in memory.
// Red and Leaf are 'Red' and 'Green' in pret. The spare ids are Ruby/Sapphire's Brendan and May, drawn only for a Ruby or
// Sapphire link partner (this mod has none): object event graphics 14 and 15, back pictures 2 and 3.
// cut: the rows removed (0 = top); head: the last row of the head; shift: per frame, how much lower the frame's head stands than
// the sheet's reference frame (the hat's top row minus the reference's); crop: the figure runs off the frame's bottom edge.
const sprites = (() => {
  const STEP = [0, 0, 0, 1, 1, 1, 1, 1, 1];
  const kinds = (who) => [
    { kind: 'normal', sym: 'Normal', size: 0x900, w: 16, h: 32, cut: [25, 27], head: 22, shift: STEP },
    { kind: 'surfrun', sym: 'SurfRun', size: 0xE00, w: 16, h: 32, cut: [25, 27], head: 22,
      shift: who === 'red' ? [0, 0, 0, 0, 1, 1, 0, 1, 1, 0, 1, 1, 1, 1] : [0, 0, 0, -2, 0, 0, 0, 1, 1, 0, 1, 1, 1, 1] },
    { kind: 'fieldmove', sym: 'Item', size: 0x900, w: 16, h: 32, cut: [25, 27], head: 22, shift: [0, 1, 0, 0, 0, 0, 0, 0, 0] },
    { kind: 'bike', sym: 'Bike', size: 0x1200, w: 32, h: 32, cut: [21, 23], head: 18, shift: [1, 0, 0, 1, 1, 0, 0, 0, 0] },
    { kind: 'fishing', sym: 'Fish', size: 0x1800, w: 32, h: 32, cut: [25, 27], head: 22, shift: [1, 0, 1, 0, -4, 2, -1, -1, -2, -8, -6, -9] },
    { kind: 'vsbike', sym: 'VSSeekerBike', size: 0xC00, w: 32, h: 32, cut: [22, 24], head: 19, shift: [0, 1, 0, 0, 0, 0] },
  ];
  const who = [
    { who: 'red', pfx: 'Red', gfx: 0, spare: 14, back: 0, spareBack: 2, spareName: 'RSBrendan', backName: 'Red' },
    { who: 'leaf', pfx: 'Green', gfx: 7, spare: 15, back: 1, spareBack: 3, spareName: 'RSMay', backName: 'Leaf' },
  ];
  const sheets = [], chars = [];
  for (const c of who) {
    for (const k of kinds(c.who)) {
      sheets.push({ name: `${c.who}-overworld-${k.kind}`, sym: `gObjectEventPic_${c.pfx}${k.sym}`, size: k.size, w: k.w, h: k.h,
        cut: k.cut, head: k.head, shift: k.shift, pal: 'gObjectEventPal_Player' });
    }
    sheets.push({ name: `${c.who}-battle-back`, sym: `gTrainerBackPic_${c.backName}`, size: 0x2800, w: 64, h: 64,
      cut: [56, 57, 58, 59, 60, 61, 62, 63], head: 40, crop: true, pal: `gTrainerPalette_${c.backName}BackPic`, palLz: true });
    const info = (n) => `gObjectEventGraphicsInfo_${c.pfx}${n}`;
    chars.push({
      who: c.who,
      gfx: [
        { id: c.gfx + 0, info: info('Normal'), n: 20, kinds: ['normal', 'surfrun'] },
        { id: c.gfx + 1, info: info('Bike'), n: 9, kinds: ['bike'] },
        { id: c.gfx + 2, info: info('Surf'), n: 12, kinds: ['surfrun'] },
        { id: c.gfx + 3, info: info('FieldMove'), n: 9, kinds: ['fieldmove'] },
        { id: c.gfx + 4, info: info('Fish'), n: 12, kinds: ['fishing'] },
        { id: c.gfx + 5, info: info('VSSeeker'), n: 9, kinds: ['fieldmove'] },
        { id: c.gfx + 6, info: info('VSSeekerBike'), n: 6, kinds: ['vsbike'] },
      ],
      spare: { id: c.spare, info: `gObjectEventGraphicsInfo_${c.spareName}` },
      back: { pic: c.back, n: 5, images: `gTrainerBackPicTable_${c.backName}`, anims: `sBackAnims_${c.backName}`, pal: `gTrainerPalette_${c.backName}BackPic` },
      spare_back: { pic: c.spareBack, images: `gTrainerBackPicTable_${c.spareName}`, anims: `sBackAnims_${c.spareName}`, pal: `gTrainerPalette_${c.spareName}1` },
    });
  }
  return {
    // gLinkPlayers[].version of this game's own players (lib/art.lua turns it into Ruby's for the partner in a pair battle)
    ownVersion: 4,
    partner: { host: [14, 15], guest: [14, 15] }, // by the partner's gender (0 Red, 1 Leaf)
    sheets, chars,
    tables: { GFX_INFO_PTRS: 'gObjectEventGraphicsInfoPointers', BACK_TEMPLATES: 'sTrainerBackSpriteTemplates', BACK_ANIMS: 'gTrainerBackAnimsPtrTable', BACK_PALS: 'gTrainerBackPicPaletteTable' },
  };
})();

const config = {
  ...bpee,
  id: 'bpre', code: 'BPRE', revision: 0, target: 'BPRE rev0',
  cli: ' --game bpre',
  pret: { name: 'pokefirered', sym: 'pokefirered.sym' },
  rom: { sha1: '41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc', size: 0x1000000 },
  // game_syms.h for the stub (patches/build.sh builds lua/data/bpre/stub.lua from it)
  out: { dir: 'lua/data/bpre', header: 'lua/data/bpre/game_syms.h', pairsDoc: 'trainer-pairings-bpre.md' },
  // The free tail of the ROM starts at 0x08EB0B20; our regions sit above it. The stub gets 0x5000
  // (BPEE: 0x4000): FireRed's first stub is already 16,180 bytes.
  // The stub starts 0x400 lower than on the other builds (the ghost's movement queue and surf blob did not fit: 20,480 of 0x5000 bytes); the end, the
  // table and the art stay. The other FireRed/LeafGreen builds and the ports keep the old place (portLayout): their free tails differ.
  // The table sits at 0x08EB8000 (as on LeafGreen English and
  // the language dumps) and the stub gets 0x7400; the art starts after the table (lib/art.lua), 0x2000 higher. The
  // regions still span 0x08EB0C00..0x08FF0000, all 0xFF in rev 0 and rev 1. bpre1 takes this layout too.
  layout: { stubBase: 0x08EB0C00, tableBase: 0x08EB8000, tableMax: 0x2000, stubMax: 0x7400 },
  portLayout: { stubBase: 0x08EB1000, tableBase: 0x08EB6000, tableMax: 0x2000, stubMax: 0x5000 },
  alias, tweaks, sprites,
  syms, literals, hooks, veneer: 'LinkTestScreen',
  headers: bpee.headers.filter((h) => !['constants/battle_frontier.h', 'constants/frontier_util.h'].includes(h)),
  giftConsts, tradeConsts, gifts, giftOnce, consts,
  flags, vars, pairs, cats,
  // Oak's three balls are one exclusive pick (tools/gen-tables.mjs "exclusive picks"): the first to
  // confirm a ball has it. The host picks first, the guest waits, and the rival takes
  // the third ball in both games ('third'); his starter line is redirected in the 30 rival-script compares, VAR_STARTER_MON stays each
  // player's own. gate_value: the lab var while the balls are open; rival_window / rival_sites: where and how many compares the scan
  // finds (sizes, not addresses). The CFRU hacks keep the rule ('own': the rival counters each player's own pick).
  // groups: two more picks that work like the starters: the Fighting Dojo's
  // Hitmonlee / Hitmonchan balls and Mt. Moon's Dome / Helix fossils. Their scripts keep no index in a var, so each group is
  // named here as its root scripts in index order; the confirm, the park and the done flag are read from the script text.
  story: {
    ...bpee.story,
    // the specials that carry this player over the sea: a script that only sails is each player's own (tools/gen-tables.mjs isSailing)
    sailings: ['DoSeagallopFerryScene'],
    picks: {
      rival: 'third', gate_value: 2, rival_window: 0x10000, rival_sites: 30,
      groups: [
        ['SaffronCity_Dojo_EventScript_HitmonleeBall', 'SaffronCity_Dojo_EventScript_HitmonchanBall'],
        ['MtMoon_B2F_EventScript_DomeFossil', 'MtMoon_B2F_EventScript_HelixFossil'],
      ],
    },
  },
  // FireRed's message box is 26 tiles (208 px) and its FONT_NORMAL is wider than Emerald's (space 6 px, '!' 6 px). The gender
  // message of the synced intro is 212 px on its first line here: FireRed prints intro.gender_narrow.
  text: {
    boxPx: 208, font: { 0x00: 6, 0xbb: 6, 0xd5: 6, 0xab: 6 },
    notYet: {
      ...Object.fromEntries(['', '_girl', '_host', '_host_girl'].map((x) => [`intro.gender${x}`,
        'never on FireRed: intro.gender_narrow* is printed instead (lua/data/bpre/intro.lua gender.text)'])),
      'story.wait_clock': 'never on FireRed (no wall clock: story.STEPS finds no CB2_*WallClock in its names.lua)',
    },
  },
  // BPEE address -> this ROM's, for harness/lib/addr.mjs: resolved by pret name from the index tools/port-syms builds
  pinned: { index: 'tools/port-syms-index.json' },
  // lua/data/bpre/names.lua (lib/names.lua) by pret name; a name FireRed lacks is false: the work that brings it, by name. The generated notes list which features that turns off. The title, main menu and intro names
  // moved out of lib/screen.lua: FireRed's are in `intro` below (lua/data/bpre/intro.lua).
  names: {},
  // lua/data/bpre/intro.lua (lib/screen.lua; the shape is BPEE's, tools/games/bpee.mjs `intro`;).
  // The title is one callback2 for every scene: Task_TitleScreenMain's data[0] tells them (3 RUN waits for A/START, 5 CRY is
  // the title left for the main menu). Without a save the main menu starts a new game without being shown (menu.auto).
  // Oak's speech runs in task slot 0 under CB2_NewGameScene from the controls guide on; the guide's pages and Pikachu's wait
  // for A without a box (B goes back a page there: taken off while synced). Each player confirms two names (theirs, then
  // their rival's); the rival's YES prints Oak's next message on the same frame (restart).
  intro: {
    stages: [
      { stage: 1, cb2: ['CB2_InitCopyrightScreenAfterBootup', 'CB2_WaitFadeBeforeSetUpIntro', 'CB2_SetUpIntro', 'CB2_Intro', 'CB2_InitCopyrightScreenAfterTitleScreen'] },
      { stage: 2, cb2: ['CB2_InitTitleScreen'] },
      { stage: 3, cb2: ['CB2_TitleScreenRun'], task: 'Task_TitleScreenMain', data: [0, 3] },
      { stage: 4, cb2: ['CB2_TitleScreenRun'], task: 'Task_TitleScreenMain', data: [0, 5] },
      { stage: 2, cb2: ['CB2_TitleScreenRun'] },
      { stage: 4, cb2: ['CB2_InitMainMenu', 'CB2_MainMenu'] },
      { stage: 5, cb2: ['CB2_NewGameScene'], speech: true },
      { stage: 5, cb2: ['CB2_LoadNamingScreen', 'CB2_NamingScreen', 'CB2_ReturnFromNamingScreen'], after: 5 },
    ],
    nostart: ['CB2_InitTitleScreen'],
    menu: { cb2: 'CB2_MainMenu', input: 'Task_HandleMenuInput', pressed: 'Task_ExecuteMainMenuSelection', auto: true },
    speech: { cb2: 'CB2_NewGameScene', first: 'Task_NewGameScene', last: 'Task_OakSpeech_FreeResources' },
    press: [
      { task: 'Task_ControlsGuide_HandleInput', fade: true, nob: true, pages: true },
      { task: 'Task_PikachuIntro_HandleInput', state: 0x438, value: 1, nob: true, pages: true },
    ],
    gender: {
      ask: 'Task_OakSpeech_AskPlayerGender', choose: 'Task_OakSpeech_HandleGenderInput',
      tell: ['Task_OakSpeech_ShowGenderOptions', 'Task_OakSpeech_HandleGenderInput'],
      menu: ['Task_OakSpeech_HandleGenderInput'],
      text: 'intro.gender_narrow', // intro.gender is 212 px on its first line in FireRed's 208 px box
    },
    names: [
      { yesno: 'Task_OakSpeech_HandleConfirmNameInput', yes: 'Task_OakSpeech_FadeOutPlayerPic', text: 'intro.wait_name', restart: true },
      { yesno: 'Task_OakSpeech_HandleConfirmNameInput', yes: 'Task_OakSpeech_FadeOutRivalPic', text: 'intro.wait_rival', restart: true },
    ],
  },
  pending: [
    ...pendingHooks.map(([name, status, phase, why]) => ({ kind: 'hook', name, status, phase, why })),
    ...pendingSyms.map(([name, status, phase, why]) => ({ kind: 'symbol', name, status, phase, why })),
    ...pendingConsts.map(([name, status, phase, why]) => ({ kind: 'const', name, status, phase, why })),
    ...review.map(([name, to]) => ({ kind: 'symbol', name, status: 'review', phase: 'F3', why: `mapped to ${to}; same job, re-read the body` })),
  ],
};
// The damage oracle (tools/games/bpee.mjs oracle: same names and the same top-of-EWRAM block in FireRed), not
// enumerable either, so bpge, bpre1 and the hacks' reference builds that spread this config do not inherit it
Object.defineProperty(config, 'oracle', { value: bpee.oracle });
export default config;
