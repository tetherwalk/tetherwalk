// SPDX-License-Identifier: GPL-3.0-or-later

// Per-game data for the generators (tools/gen-tables.mjs, gen-expected.mjs, gen-pairs.mjs): everything that differs between
// games lives here, so adding a ROM revision is a new config, not a new branch in the generators.
// BPEE rev0 is the base: its lists are the ones the Lua client and the Thumb stub were written against, with Emerald's pret
// names. Other games derive from this file (tools/games/bpre.mjs).

const syms = {
  gMain: false, gSaveBlock1Ptr: false, gSaveBlock2Ptr: false,
  gObjectEvents: false, gPlayerAvatar: false,
  sGlobalScriptContext: false, sGlobalScriptContextStatus: false,
  CB1_Overworld: true, CB2_Overworld: true,
  SpawnSpecialObjectEventParameterized: true, ObjectEventSetHeldMovement: true,
  ObjectEventClearHeldMovementIfFinished: true, ObjectEventTurn: true,
  MoveObjectEventToMapCoords: true, RemoveObjectEvent: true, SetTrainerMovementType: true,
  GetObjectEventScriptPointerByObjectEventId: true,
  FlagGet: true, FlagSet: true, FlagClear: true,
  UnlockPlayerFieldControls: true,
  // virtual cable
  LinkMain1: true, Rfu_GetMultiplayerId: true, TrySetLinkBattleTowerEnemyPartyLevel: true,
  sLinkOpen: false, gLastRecvQueueCount: false, gWirelessCommType: false,
  gSavedLinkPlayerCount: false, sSavedLinkPlayers: false, gLinkPlayers: false, gLinkType: false,
  gReceivedRemoteLinkPlayers: false, gBlockReceivedStatus: false,
  // the wireless task of a Pokemon Center's ground floor (lib/pair.lua end_union_room)
  Task_InitUnionRoom: false, sWirelessLinkMain: false,
  // pair battle
  gBattleTypeFlags: false, gTrainerBattleOpponent_A: false, gTrainerBattleOpponent_B: false,
  gEnemyParty: false, gPlayerParty: false, gPlayerPartyCount: false, gBattleOutcome: false,
  CreateNPCTrainerParty: true, GetTrainerBattleTransition: true, GetBattleBGM: true,
  CreateBattleStartTask: true, LockPlayerFieldControls: true, CB2_EndWildBattle: true,
  // pair trainer battles, 3+3 choice, defeat
  DoTrainerBattle: true, CB2_EndTrainerBattle: true, InitChooseHalfPartyForBattle: true, CreateTask: true,
  DestroyTask: true, FadeScreen: true, FadeInFromBlack: true, VarSet: true, CB2_ReturnToField: true, HealPlayerParty: true,
  gFieldCallback: false, gPaletteFade: false, gSelectedOrderFromParty: false, gMultiPartnerParty: false,
  sTrainerBattleMode: false, sLockFieldControls: false,
  // items in battle (the local change by whoever uses it is sent to the other game)
  BattleMainCB2: true, gBattleMons: false, gBattlerPartyIndexes: false,
  // Watching the partner's battle: the battle text feed
  gDisplayedStringBattle: false,
  // shared party of 6
  HasNoMonsToSwitch: true, IsMultiBattle: true, gBattleStruct: false, gAbsentBattlerFlags: false,
  // battle cancelled when one drops (clean return to the overworld from any point of the battle)
  SetMainCallback2: true, CB2_InitBattle: true, gPreBattleCallback1: false, CloseLink: true, ResetPaletteFade: true,
  ResetTasks: true, ResetSpriteData: true, FreeAllWindowBuffers: true, FreeMonSpritesGfx: true, FreeBattleSpritesData: true,
  FreeBattleResources: true, m4aSongNumStop: true, ScriptContext_SetupScript: true, EventScript_EndSmash: false,
  Overworld_PlaySpecialMapMusic: true,
  // the pair battle's start without the parade of both parties (patches/games/emerald.c pre_init)
  CB2_PreInitMultiBattle: true, CB2_InitBattleInternal: true, RunTasks: true, AnimateSprites: true, BuildOamBuffer: true,
  IsLinkTaskFinished: true,
  // asking again for the cable to be closed when a queued block replaced the request (patches/coop_battle_sync.h)
  SetCloseLinkCallback: true, SetLinkBattleEndCallbacks: true,
  GetFrontierTrainerName: true, GetFrontierOpponentClass: true, GetFrontierTrainerFrontSpriteId: true,
  CopyFrontierTrainerText: true, StringExpandPlaceholders: true, gTrainers: false, gStringVar4: false,
  // Baton Pass, Roar and Whirlwind with the shared party of 6
  Cmd_jumpifcantswitch: true, Cmd_forcerandomswitch: true, TryDoForceSwitchOut: true, SwitchPartyOrderLinkMulti: true,
  Random: true, GetBattlerForBattleScript: true, gBattlescriptCurrInstr: false, gActiveBattler: false, gBattlerTarget: false,
  gStatuses3: false, UpdatePartyToBattleOrder: true, gBattlerInMenuId: false, gBattlePartyCurrentOrder: false,
  // levelling up and learning in the local player's game; the last Pokémon, by turns
  Cmd_getexp: true, Cmd_yesnoboxlearnmove: true, Cmd_yesnoboxstoplearningmove: true, Cmd_drawlvlupbox: true,
  GetMoveSlotToReplace: true, IsHMMove2: true, GetMonData3: true, UpdateHealthboxAttribute: true,
  gBattleScripting: false, gMoveToLearn: false, sMoveSlotToReplace: false, gBattleResources: false,
  gHealthboxSpriteIds: false, gBattlerAttacker: false, gBattlerFainted: false, gBattleResults: false,
  BtlController_EmitChooseAction: true, PlayerBufferRunCommand: true, LinkPartnerBufferRunCommand: true,
  gBattleBufferA: false, gBattlerControllerFuncs: false, gBattleControllerExecFlags: false,
  // cosmetics (a lone trainer, once in the intro; party slots without the "partner" colour)
  BufferStringBattle: true, PartyBoxPal_ParnterOrDisqualifiedInArena: true,
  // wild pair battles
  TryGenerateWildMon: true, GenerateFishingWildMon: true, DoStandardWildBattle: true, GetWildBattleTransition: true,
  CurrentBattlePyramidLocation: true, FreezeObjectEvents: true, StopPlayerAvatar: true, ZeroEnemyPartyMons: true,
  SetWildMonHeldItem: true, HandleSetPokedexFlag: true, SpeciesToNationalPokedexNum: true, FindLinkBattleMaster: true,
  BattleIntroDrawTrainersOrMonsSprites: true, HandleEndTurn_FinishBattle: true, BtlController_EmitEndLinkBattle: true,
  MarkBattlerForControllerExec: true, HandleAction_Run: true, IsRunningFromBattleImpossible: true,
  ItemUseInBattle_PokeBall: true, DisplayDadsAdviceCannotUseItemMessage: true, Cmd_handleballthrow: true,
  Cmd_trysetcaughtmondexflags: true, Cmd_displaydexinfo: true, Cmd_trygivecaughtmonnick: true, Cmd_givecaughtmon: true,
  CalculatePlayerPartyCount: true, VarGet: true, GetBoxNamePtr: true, GiveMonToPlayer: true,
  GetEvolutionTargetSpecies: true, BeginEvolutionScene: true, ExecuteTableBasedItemEffect_: true, FieldCB_ReturnToFieldNoScriptCheckMusic: true,
  FuncIsActiveTask: true, CreateTasksForSendRecvLinkBuffers: true, Task_HandleCopyReceivedLinkBuffersData: true,
  gBattlerPositions: false, gCurrentActionFuncId: false, gBattleCommunication: false, gBattlerByTurnOrder: false,
  gCurrentTurnActionNumber: false, gStringVar1: false, gStringVar2: false, gLeveledUpInBattle: false,
  gCB2_AfterEvolution: false, gLastUsedItem: false,
  BattleScript_PayDayMoneyAndPickUpItems: false, BattleScript_LocalBattleLostPrintWhiteOut: false,
  BattleScript_FrontierLinkBattleLost: false, BattleScript_LinkBattleWonOrLost: false, BattleScript_SuccessBallThrow: false,
  // choosing which wild Pokémon to throw at, the Ball from whoever throws it, experience, full box, exact capture
  CompleteWhenChoseItem: true, PlayerBufferExecCompleted: true, gDoingBattleAnim: false, PrepareBufferDataTransfer: true,
  SpriteCB_ShowAsMoveTarget: true, SpriteCB_HideAsMoveTarget: true, PlaySE: true, AddBagItem: true, RemoveBagItem: true, PokemonUseItemEffects: true,
  IsPokemonStorageFull: true, IsTradedMon: true, IsOtherTrainer: true, InitAndLaunchSpecialAnimation: true,
  PlayerHandleBallThrowAnim: true, LinkPartnerHandleBallThrowAnim: true, LinkPartnerBufferExecCompleted: true,
  BtlController_EmitBallThrowAnim: true, AnimTask_ThrowBall: true, Task_FadeAndCloseBagMenu: true,
  DisplayItemMessage: true, CloseItemMessage: true, CopyMon: true, CopyMonToPC: true, IsDestinationBoxFull: true,
  GetPCBoxToSendMon: true, GetItemHoldEffect: true, __udivsi3: true, Cmd_pickup: true,
  SetUpMassOutbreakEncounter: true, CreateWildMon: true, ChooseWildMonLevel: true,
  gBattleBufferB: false, gSprites: false, gBattlerSpriteIds: false, gSpecialVar_ItemId: false, gBattleSpritesDataPtr: false,
  gSentPokesToOpponent: false, gText_BoxFull: false, gStringVar3: false, gSpeciesInfo: false, gExpShareExp: false,
  gBattleMoveDamage: false, gPaydayMoney: false, gTasks: false, sWildFeebas: false,
  // the master does not wait for the slave on commands that are only displayed
  PrepareBufferDataTransferLink: true, sLinkReceiveTaskId: false, gLinkBattleRecvBuffer: false,
  // deliveries for both players
  ScriptGiveMon: true, ScriptGiveEgg: true, CheckBagHasItem: true, MonKnowsMove: true, GetPocketByItemId: true,
  RemoveObjectEventByLocalIdAndMap: true, gMapHeader: false,
  // trades and gifts between the players
  ChoosePartyMon: true, QuizLadyOpenBagMenu: true, DoInGameTradeScene: true, CB2_InGameTrade: true,
  CreateWindowFromRect: true, SetStandardWindowBorderStyle: true, PrintMenuTable: true, InitMenuInUpperLeftCornerNormal: true,
  ScheduleBgCopyTilemapToVram: true, DisplayTextAndGetWidth: true, ConvertPixelWidthToTileWidth: true,
  ScriptMenu_AdjustLeftCoordFromWidth: true, Task_HandleMultichoiceInput: true, ScriptContext_Enable: true,
  HideFieldMessageBox: true, CheckBagHasSpace: true, GetItemImportance: true, ZeroMonData: true, CompactPartySlots: true,
  ZeroBoxMonAt: true, SetMonData: true,
  sProcessInputDelay: false, gSpecialVar_Result: false, gSpecialVar_0x8004: false, gSpecialVar_0x8005: false,
  gSpecialVar_MonBoxId: false, gSpecialVar_MonBoxPos: false, gItems: false,
  // the starters in order and Player 2 as Player 1's character
  Route101_EventScript_BirchsBag: false, Task_HandleStarterChooseInput: true, PlayerAvatarTransition_Normal: true,
  // joint save and going back to it
  ShowSaveMessage: true, SaveDoSaveCallback: true, HideSaveInfoWindow: true, HideSaveMessageWindow: true,
  gText_SavingDontTurnOff: false, TrySavingData: true, SaveMapView: true, IncrementGameStat: true, DoSoftReset: true,
  gDifferentSaveFile: false, gSaveAttemptStatus: false,
  // PC from anywhere (convenience) and guaranteed fleeing (cheat)
  ShowPokemonStorageSystemPC: true, PlayerPC: true, gBattlersCount: false,
  // Rules as settings: running needs both players
  gChosenActionByBattler: false, ClearFuryCutterDestinyBondGrudge: true, BattleScript_PrintFailedToRunString: false,
  // EXP settings: the growth-rate table the stub reads
  gExperienceTables: false,
  // the pair battle's own AI flags per opponent (patches/games/emerald.c ai_setup)
  BattleAI_SetupAIData: true,
  // a lone trainer's single portrait (patches/games/emerald.c pic_draw_opp, pic_draw_link)
  OpponentHandleDrawTrainerPic: true, LinkOpponentHandleDrawTrainerPic: true,
  // the Pokemon Center nurse's heal effect (field_effect.c), replayed on the partner's screen (patches/games/emerald.c svc_tick);
  // m4aMPlayContinue/gMPlayInfo_BGM resume the music a cancelled replay stopped
  FldEff_PokecenterHeal: true, Task_PokecenterHeal: true, m4aMPlayContinue: true, gMPlayInfo_BGM: false,
  // the replay starts through the engine's field effect script, which loads the effect's sprite palettes first; the palette
  // tags are what npc-animation-sync reads
  FieldEffectStart: true, sSpritePaletteTags: false,
  // the surf blob under the partner's ghost, the game's own field effect (patches/coop.c CMD_BLOB); Lua tells a blob
  // sprite by its callback (lib/coop.lua _ghost_blob)
  FldEff_SurfBlob: true, gFieldEffectArguments: false, DestroySprite: true, UpdateSurfBlobFieldEffect: true,
  // the busy icon over the partner's ghost, the game's own question mark (patches/coop.c CMD_ICON)
  FldEff_QuestionMarkIcon: true,
  // the Strength dust under a pushed boulder in the partner's game (patches/coop.c CMD_DUST)
  FldEff_Dust: true,
  FieldAnimateDoorOpen: true, FieldAnimateDoorClose: true, // the door animation for a ghost that walked into one
  // the Final Duel's opening (lib/duelshow.lua): the portrait the game's mugshot transition puts on top and its banner colours
  sMugshotsTrainerPicIDsTable: false, sOpponentMugshotsPals: false,
  // the Final Duel's crown (patches/coop_field.h CMD_CROWN): the game's own item icon, and the sprite tag calls around it
  AddItemIconSprite: true, GetSpriteTileStartByTag: true, FreeSpriteTilesByTag: true, FreeSpritePaletteByTag: true,
  IndexOfSpritePaletteTag: true,
};

const literals = [
  // Cmd_getexp: no experience in LINK|BATTLE_TOWER|... battles -> with experience
  { name: 'getexp_mask', fn: 'Cmd_getexp',
    value: '(BATTLE_TYPE_LINK | BATTLE_TYPE_RECORDED_LINK | BATTLE_TYPE_TRAINER_HILL | BATTLE_TYPE_FRONTIER | BATTLE_TYPE_SAFARI | BATTLE_TYPE_BATTLE_TOWER | BATTLE_TYPE_EREADER_TRAINER)',
    clear: '(BATTLE_TYPE_LINK | BATTLE_TYPE_BATTLE_TOWER)' },
  // HandleTurnActionSelectionState: "items cannot be used here" in LINK|FRONTIER_NO_PYRAMID|... -> they can
  { name: 'items_mask', fn: 'HandleTurnActionSelectionState',
    value: '(BATTLE_TYPE_LINK | BATTLE_TYPE_FRONTIER_NO_PYRAMID | BATTLE_TYPE_EREADER_TRAINER | BATTLE_TYPE_RECORDED_LINK)',
    clear: '(BATTLE_TYPE_LINK | BATTLE_TYPE_BATTLE_TOWER)' },
];
// Hooks. 'bl': the only call from `caller` to `callee` is changed to a call to a veneer;
// 'entry': the entry of `fn` is replaced (8 bytes, ldr+bx). The own code is the function `name` of patches/coop.c.
// The veneers live in LinkTestScreen, link.c test code that the game never calls (UNUSED in pret).
const hooks = [
  { name: 'vlink_main1', kind: 'bl', caller: 'HandleLinkConnection', callee: 'LinkMain1' },
  { name: 'vlink_mp_id', kind: 'entry', fn: 'GetMultiplayerId' },
  { name: 'pair_enemy_level', kind: 'bl', caller: 'CB2_HandleStartMultiPartnerBattle', callee: 'TrySetLinkBattleTowerEnemyPartyLevel' },
  { name: 'pair_trainer_battle', kind: 'bl', caller: 'BattleSetup_StartTrainerBattle', callee: 'DoTrainerBattle' },
  { name: 'pool_has_no_mons', kind: 'entry', fn: 'HasNoMonsToSwitch' },
  { name: 'pool_is_multi', kind: 'bl', caller: 'TrySwitchInPokemon', callee: 'IsMultiBattle' },
  { name: 'show_trainer_name', kind: 'entry', fn: 'GetFrontierTrainerName' },
  { name: 'show_trainer_class', kind: 'entry', fn: 'GetFrontierOpponentClass' },
  { name: 'show_trainer_pic', kind: 'entry', fn: 'GetFrontierTrainerFrontSpriteId' },
  { name: 'show_trainer_text', kind: 'entry', fn: 'CopyFrontierTrainerText' },
  { name: 'pool_cant_switch', kind: 'entry', fn: 'Cmd_jumpifcantswitch' },
  { name: 'pool_force_switch', kind: 'entry', fn: 'Cmd_forcerandomswitch' },
  { name: 'pool_party_order', kind: 'entry', fn: 'UpdatePartyToBattleOrder' },
  { name: 'lvl_getexp', kind: 'entry', fn: 'Cmd_getexp' },
  { name: 'lvl_learn', kind: 'entry', fn: 'Cmd_yesnoboxlearnmove' },
  { name: 'lvl_stop', kind: 'entry', fn: 'Cmd_yesnoboxstoplearningmove' },
  { name: 'lvl_box', kind: 'entry', fn: 'Cmd_drawlvlupbox' },
  { name: 'turn_choose', kind: 'entry', fn: 'BtlController_EmitChooseAction' },
  { name: 'show_intro_text', kind: 'entry', fn: 'BufferStringBattle' },
  { name: 'pool_partner_pal', kind: 'bl', caller: 'GetPartyBoxPaletteFlags', callee: 'PartyBoxPal_ParnterOrDisqualifiedInArena' },
  // wild pair battles
  { name: 'pair_wild_battle', kind: 'bl', caller: 'BattleSetup_StartWildBattle', callee: 'DoStandardWildBattle' },
  { name: 'wild_gen_land', kind: 'entry', fn: 'TryGenerateWildMon' },
  { name: 'wild_gen_fish', kind: 'entry', fn: 'GenerateFishingWildMon' },
  { name: 'wild_link_master', kind: 'bl', caller: 'CB2_HandleStartMultiPartnerBattle', callee: 'FindLinkBattleMaster' },
  { name: 'wild_intro', kind: 'entry', fn: 'BattleIntroDrawTrainersOrMonsSprites' },
  { name: 'wild_finish', kind: 'entry', fn: 'HandleEndTurn_FinishBattle' },
  { name: 'wild_run', kind: 'entry', fn: 'HandleAction_Run' },
  { name: 'wild_run_check', kind: 'bl', caller: 'HandleTurnActionSelectionState', callee: 'IsRunningFromBattleImpossible' },
  { name: 'wild_ball_use', kind: 'entry', fn: 'ItemUseInBattle_PokeBall' },
  { name: 'wild_ball', kind: 'entry', fn: 'Cmd_handleballthrow' },
  { name: 'catch_dex', kind: 'entry', fn: 'Cmd_trysetcaughtmondexflags' },
  { name: 'catch_dexinfo', kind: 'entry', fn: 'Cmd_displaydexinfo' },
  { name: 'catch_nick', kind: 'entry', fn: 'Cmd_trygivecaughtmonnick' },
  { name: 'catch_give', kind: 'entry', fn: 'Cmd_givecaughtmon' },
  { name: 'catch_count', kind: 'entry', fn: 'CalculatePlayerPartyCount' },
  // wild pair battles, part 2
  { name: 'lvl_traded', kind: 'bl', caller: 'Cmd_getexp', callee: 'IsTradedMon' },
  { name: 'ot_check', kind: 'entry', fn: 'IsOtherTrainer' },
  { name: 'ball_emit', kind: 'entry', fn: 'BtlController_EmitBallThrowAnim' },
  { name: 'ball_anim', kind: 'bl', caller: 'PlayerHandleBallThrowAnim', callee: 'InitAndLaunchSpecialAnimation' },
  { name: 'ball_anim_partner', kind: 'entry', fn: 'LinkPartnerHandleBallThrowAnim' },
  { name: 'ball_task', kind: 'entry', fn: 'AnimTask_ThrowBall' },
  { name: 'link_send', kind: 'entry', fn: 'PrepareBufferDataTransferLink' },
  { name: 'link_recv', kind: 'entry', fn: 'Task_HandleCopyReceivedLinkBuffersData' },
  // what a script gives or takes away (additem/removeitem/givemon/giveegg), to give it to the partner too
  { name: 'gift_additem', kind: 'bl', caller: 'ScrCmd_additem', callee: 'AddBagItem' },
  { name: 'gift_removeitem', kind: 'bl', caller: 'ScrCmd_removeitem', callee: 'RemoveBagItem' },
  { name: 'gift_givemon', kind: 'bl', caller: 'ScrCmd_givemon', callee: 'ScriptGiveMon' },
  { name: 'gift_giveegg', kind: 'bl', caller: 'ScrCmd_giveegg', callee: 'ScriptGiveEgg' },
  // talking to the partner's avatar (it has no template, so no script of its own) opens our trade menu
  { name: 'trade_talk', kind: 'bl', caller: 'GetInteractedObjectEventScript', callee: 'GetObjectEventScriptPointerByObjectEventId' },
  // the start menu's "SAVING..." step; with a partner the native save waits for the partner's game
  { name: 'save_message', kind: 'entry', fn: 'SaveSavingMessageCallback' },
  // Rules as settings: friendly fire off
  { name: 'ff_first', kind: 'entry', fn: 'Cmd_selectfirstvalidtarget' },
  { name: 'ff_next', kind: 'entry', fn: 'Cmd_jumpifnexttargetvalid' },
  // an HM in the bag counts in the field checks of the moves
  { name: 'hm_knows', kind: 'bl', caller: 'ScrCmd_checkpartymove', callee: 'MonKnowsMove' },
  { name: 'hm_surf', kind: 'bl', caller: 'PartyHasMonWithSurf', callee: 'MonKnowsMove' },
  // trade_evo "also": the trade items used from the bag work like a stone (their ids are above the item effect table)
  { name: 'evo_item', kind: 'entry', fn: 'ExecuteTableBasedItemEffect_' },
  // each opponent of a pair battle runs its own trainer's AI flags plus the doubles script
  { name: 'ai_setup', kind: 'entry', fn: 'BattleAI_SetupAIData' },
  // a trainer who battles the pair alone shows one portrait, as in a double battle against one trainer
  { name: 'pic_draw_opp', kind: 'entry', fn: 'OpponentHandleDrawTrainerPic' },
  { name: 'pic_draw_link', kind: 'entry', fn: 'LinkOpponentHandleDrawTrainerPic' },
  // the pair battle's start without the parade ('word': CB2_InitBattle's one pool word holding CB2_PreInitMultiBattle|1)
  { name: 'pre_init', kind: 'word', caller: 'CB2_InitBattle', callee: 'CB2_PreInitMultiBattle' },
];

// which deliveries are also given to the partner (lua/lib/gifts.lua)
const giftConsts = ['POCKET_KEY_ITEMS', 'ITEM_HM01', 'ITEM_HM08', 'ITEM_MACH_BIKE', 'ITEM_ACRO_BIKE',
  // the TMs of the 8 Gym Leaders: Water Pulse, Calm Mind, Bulk Up, Shock Wave, Rock Tomb, Aerial Ace, Facade, Overheat
  'ITEM_TM03', 'ITEM_TM04', 'ITEM_TM08', 'ITEM_TM34', 'ITEM_TM39', 'ITEM_TM40', 'ITEM_TM42', 'ITEM_TM50', 'SPECIES_CHIKORITA', 'SPECIES_CYNDAQUIL', 'SPECIES_TOTODILE', 'OBJ_EVENT_GFX_ITEM_BALL'];
// The same deliveries as lists (symbols.lua "gifts", read by lua/lib/gifts.lua and lib/gamerules.lua, so no game's names are
// written in lua/lib): the 8 Gym Leaders' TMs (both players get them); the bikes (a pair is swapped: each keeps their own, and
// with one the other is not given; one bike is just a key item); the gift Pokemon each player chooses for themselves.
const gifts = {
  leaderTm: ['ITEM_TM03', 'ITEM_TM04', 'ITEM_TM08', 'ITEM_TM34', 'ITEM_TM39', 'ITEM_TM40', 'ITEM_TM42', 'ITEM_TM50'],
  bikes: ['ITEM_MACH_BIKE', 'ITEM_ACRO_BIKE'],
  ownChoice: ['SPECIES_CHIKORITA', 'SPECIES_CYNDAQUIL', 'SPECIES_TOTODILE'],
};
// The one-time gift Pokemon and eggs: each player's own, so a partner who was not there can still get theirs from the same
// giver, and one who is sent it (lua/lib/gifts.lua) has it marked done. [map group, map number, done flag, flag that hides the
// ball, flag under which the game itself shows the ball again]; maps as pret's data/maps/map_groups.json numbers them
const giftOnce = [
  [14, 7, 'FLAG_RECEIVED_BELDUM', 'FLAG_HIDE_MOSSDEEP_CITY_STEVENS_HOUSE_BELDUM_POKEBALL', 'FLAG_SYS_GAME_CLEAR'], // Steven's house
  [32, 1, 'FLAG_RECEIVED_CASTFORM'], // Weather Institute 2F
  [0, 12, 'FLAG_RECEIVED_LAVARIDGE_EGG'], // Lavaridge Town
];
// Pokémon holding mail cannot be traded or given (the mail lives in the sender's save)
const tradeConsts = ['ITEM_ORANGE_MAIL', 'ITEM_RETRO_MAIL'];

// ---------------------------------------------------------------- flag and var policy (lua/data/flags.lua)
// Values written: '0' not synced, '1' shared (union on join), '2' shared (the host wins on join).
const perPlayerFlags = [
  'FLAG_SYS_POKEMON_GET', 'FLAG_SYS_POKEDEX_GET', 'FLAG_SYS_NATIONAL_DEX',
  'FLAG_RECEIVED_POKEDEX_FROM_BIRCH', 'FLAG_ADVENTURE_STARTED',
];
// A contest's results are each player's own: the museum paintings live in that player's SaveBlock1.contestWinners
// (SaveMuseumContestPainting), and the museum's 2F frames and the lobby's patrons follow these flags. Shared, they put a frame on
// the partner's wall over an empty record.
const contestFlags = [
  'FLAG_COOL_PAINTING_MADE', 'FLAG_BEAUTY_PAINTING_MADE', 'FLAG_CUTE_PAINTING_MADE', 'FLAG_SMART_PAINTING_MADE', 'FLAG_TOUGH_PAINTING_MADE',
  'FLAG_HIDE_LILYCOVE_MUSEUM_PATRON_1', 'FLAG_HIDE_LILYCOVE_MUSEUM_PATRON_2', 'FLAG_HIDE_LILYCOVE_MUSEUM_PATRON_3',
  'FLAG_HIDE_LILYCOVE_MUSEUM_PATRON_4', 'FLAG_HIDE_LILYCOVE_MUSEUM_TOURISTS',
];
const transientFlags = [ // session or console state, not story
  'FLAG_SYS_USE_FLASH', 'FLAG_SYS_USE_STRENGTH', 'FLAG_SYS_WEATHER_CTRL', 'FLAG_SYS_CYCLING_ROAD',
  'FLAG_SYS_SAFARI_MODE', 'FLAG_SYS_CRUISE_MODE', 'FLAG_SYS_CHAT_USED', 'FLAG_SYS_MIX_RECORD',
  'FLAG_SYS_CLOCK_SET', 'FLAG_SYS_RESET_RTC_ENABLE', 'FLAG_SYS_CTRL_OBJ_DELETE',
  'FLAG_SYS_PC_LANETTE', 'FLAG_SYS_MYSTERY_EVENT_ENABLE', 'FLAG_SYS_MYSTERY_GIFT_ENABLE',
  'FLAG_SYS_ENC_UP_ITEM', 'FLAG_SYS_ENC_DOWN_ITEM', 'FLAG_SYS_SHOAL_TIDE', 'FLAG_SYS_SHOAL_ITEM',
  'FLAG_SYS_RIBBON_GET', 'FLAG_SYS_FRONTIER_PASS', 'FLAG_IS_CHAMPION', 'FLAG_NURSE_UNION_ROOM_REMINDER',
  'FLAG_SHOWN_BOX_WAS_FULL_MESSAGE',
];
// Unique legendaries: with the rule `legendaries = "each"` (default) these flags are not
// shared (lib/flagpolicy.lua); with "thrower" they follow the normal policy. The ones that close the encounter (DEFEATED/CAUGHT) and those
// of the map object that shows it (HIDE_).
const legendFlags = [
  'FLAG_DEFEATED_REGIROCK', 'FLAG_DEFEATED_REGICE', 'FLAG_DEFEATED_REGISTEEL', 'FLAG_DEFEATED_RAYQUAZA',
  'FLAG_DEFEATED_KYOGRE', 'FLAG_DEFEATED_GROUDON', 'FLAG_DEFEATED_LATIAS_OR_LATIOS', 'FLAG_CAUGHT_LATIAS_OR_LATIOS',
  'FLAG_DEFEATED_MEW', 'FLAG_CAUGHT_MEW', 'FLAG_DEFEATED_DEOXYS', 'FLAG_DEFEATED_LUGIA', 'FLAG_CAUGHT_LUGIA',
  'FLAG_DEFEATED_HO_OH', 'FLAG_CAUGHT_HO_OH',
  'FLAG_HIDE_REGIROCK', 'FLAG_HIDE_REGICE', 'FLAG_HIDE_REGISTEEL', 'FLAG_HIDE_SKY_PILLAR_TOP_RAYQUAZA_STILL',
  'FLAG_HIDE_MARINE_CAVE_KYOGRE', 'FLAG_HIDE_TERRA_CAVE_GROUDON', 'FLAG_HIDE_MEW', 'FLAG_HIDE_DEOXYS',
  'FLAG_HIDE_BIRTH_ISLAND_DEOXYS_TRIANGLE', 'FLAG_HIDE_LUGIA', 'FLAG_HIDE_HO_OH',
];
const notSharedVars = [ // per-player states, minigames or unrelated to the story
  // a day counter each game moves on from its own clock (src/time_events.c UpdateBirchState): two games never agree on it
  'VAR_BIRCH_STATE',
  'VAR_FRONTIER_GAMBLER_STATE', 'VAR_CONTEST_HALL_STATE', 'VAR_CABLE_CLUB_STATE',
  'VAR_SAFARI_ZONE_STATE', 'VAR_CYCLING_CHALLENGE_STATE', 'VAR_LILYCOVE_CONTEST_LOBBY_STATE',
  'VAR_DEX_UPGRADE_JOHTO_STARTER_STATE', 'VAR_FOSSIL_RESURRECTION_STATE', 'VAR_CABLE_CLUB_TUTORIAL_STATE',
  'VAR_TRICK_HOUSE_ENTRANCE_STATE', 'VAR_TRICK_HOUSE_BEING_WATCHED_STATE', 'VAR_REGISTER_BIRCH_STATE',
  'VAR_SLATEPORT_MUSEUM_1F_STATE', // paid at the museum's counter on this visit: each player's own ticket (tools/latch-scan.mjs)
  'VAR_CABLE_CAR_STATION_STATE', // which way this player rides (see rideVars)
  'VAR_BIRCH_STATE', // where Birch stands to rate the Pokédex: each game's own clock turns it a day at a time
];
// written by a building's arrival script from this save's own state or as a map mark: synced, the arrival counted as story and a
// player alone was held at the door or the escalator of a Pokémon Center
const arrivalFlags = [
  'FLAG_HIDE_POKEMON_CENTER_2F_MYSTERY_GIFT_MAN', 'FLAG_HIDE_LILYCOVE_POKEMON_CENTER_CONTEST_LADY_MON',
  'FLAG_LANDMARK_POKEMON_LEAGUE',
];
const flagPolicy = {
  // the gift Pokemon and eggs (giftOnce): not synced, the script analysis still reads them as story flags
  ownPick: ['FLAG_RECEIVED_BELDUM', 'FLAG_HIDE_MOSSDEEP_CITY_STEVENS_HOUSE_BELDUM_POKEBALL', 'FLAG_RECEIVED_CASTFORM', 'FLAG_RECEIVED_LAVARIDGE_EGG'],
  perPlayer: [...perPlayerFlags, ...contestFlags, ...arrivalFlags], transient: transientFlags, legend: legendFlags,
  // regexes as strings (the config is data): flags that are never synced / flags that are toggles (the host wins)
  skip: '^FLAG_(TEMP_|UNUSED_|DAILY_|SYS_TV_|SYS_(TOWER|DOME|PALACE|ARENA|FACTORY|PIKE|PYRAMID)_(SILVER|GOLD)|WONDER_CARD)',
  toggle: String.raw`^FLAG_(HIDE_|.*_(STATE|SWITCH\d*|TOGGLE|BARRIERS_STATE)$)`,
  tempCount: 0x20,  // flags below this id are temporary (cleared on every map load)
  // ground and hidden items: per player, never synced (lua/data/flags.lua `items`, lib/flagpolicy.lua). Emerald's
  // FLAG_HIDDEN_ITEMS_START block and the FLAG_ITEM_* block, unused slots included
  items: { ranges: [[0x1F4, 0x263], [0x3E8, 0x492]] },
  // flags the client reads by name (lua/data/flags.lua `named`)
  named: ['FLAG_BADGE01_GET', 'FLAG_BADGE02_GET', 'FLAG_BADGE03_GET', 'FLAG_BADGE04_GET',
    'FLAG_BADGE05_GET', 'FLAG_BADGE06_GET', 'FLAG_BADGE07_GET', 'FLAG_BADGE08_GET', 'FLAG_SYS_GAME_CLEAR',
    'FLAG_RESCUED_BIRCH', 'FLAG_RECEIVED_BIKE', 'FLAG_SYS_B_DASH'],
};
// Per-player states whose map scenes (ON_FRAME entries and trigger tiles on the var) are each player's own, never a shared
// lock-step scene (contest entry and puzzle state are per player): the partner's
// game holds no such state (no contest set up, no painting to show), so dragging it into the scene ran the script on empty
// records. Each must also be in notShared. lua/data/flags.lua `own_vars`, lib/flagpolicy.lua `own_var`, lib/follow.lua.
const ownSceneVars = [
  'VAR_CONTEST_HALL_STATE', 'VAR_LILYCOVE_CONTEST_LOBBY_STATE',
  'VAR_TRICK_HOUSE_ENTRANCE_STATE', 'VAR_TRICK_HOUSE_BEING_WATCHED_STATE',
  'VAR_CABLE_CLUB_TUTORIAL_STATE', 'VAR_CABLE_CAR_STATION_STATE',
];
// The travel state of a ride that anybody takes at any time: set on boarding, back to 0 on the walk out at the other end. Shared, the
// attendant was a story scene and served nobody whose partner was elsewhere, and the cable car is the one way back up to Lavaridge.
// A script that writes one of these and nothing shared is kind 0 in the one-time table: never held, never in lock-step.
const rideVars = ['VAR_CABLE_CAR_STATION_STATE'];
// The boats that are the one way between two shores. Held for a partner over the sea, neither of the two could ever cross: with a
// partner on another shore, a script that writes nothing of the shared story but the boat's own state runs for whoever asks, alone.
// shores: regexes on the map's name, the first that fits; a map none fits is the last shore. lua/data/flags.lua `ferries`,
// lib/flagpolicy.lua `apart`, lib/coop/lockstep.lua.
const ferries = [
  { // Mr. Briney's: Route 104, Dewford and Slateport's side, until Surf
    state: ['VAR_BOARD_BRINEY_BOAT_STATE', 'FLAG_HIDE_ROUTE_104_MR_BRINEY', 'FLAG_HIDE_BRINEYS_HOUSE_MR_BRINEY', 'FLAG_HIDE_BRINEYS_HOUSE_PEEKO',
      'FLAG_HIDE_MR_BRINEY_DEWFORD_TOWN', 'FLAG_HIDE_ROUTE_109_MR_BRINEY', 'FLAG_HIDE_ROUTE_104_MR_BRINEY_BOAT',
      'FLAG_HIDE_MR_BRINEY_BOAT_DEWFORD_TOWN', 'FLAG_HIDE_ROUTE_109_MR_BRINEY_BOAT'],
    shores: [String.raw`^(LittlerootTown|OldaleTown|PetalburgCity|PetalburgWoods|RustboroCity|RusturfTunnel|Route(101|102|103|104|115|116))(_|$)`,
      String.raw`^(DewfordTown|GraniteCave|Route(106|107))(_|$)`],
  },
  { // the S.S. Tidal: whoever is aboard, and everybody else
    state: ['VAR_SS_TIDAL_STATE', 'FLAG_HIDE_SS_TIDAL_ROOMS_SNATCH_GIVER'],
    shores: ['^SSTidal(Corridor|LowerDeck|Rooms)$'],
  },
];
const varPolicy = {
  count: 0x100,     // 0x4000-0x40FF, the range saved in SaveBlock1 (feasibility section 2)
  tempCount: 0x10,  // vars below this index are temporary
  shared: String.raw`_STATE(_\d)?$`, notShared: notSharedVars, ownScenes: ownSceneVars, rides: rideVars, onceShared: [...rideVars, 'VAR_SLATEPORT_MUSEUM_1F_STATE'], ferries, extraShared: ['VAR_SCOTT_PETALBURG_ENCOUNTER', 'VAR_WHICH_FOSSIL_REVIVED'],
  unused: '_UNUSED|^VAR_UNUSED',  // never synced
};

// ---------------------------------------------------------------- trainer pairings (tools/gen-pairs.mjs)
const pairs = {
  files: { opponents: 'include/constants/opponents.h', money: 'src/battle_main.c', parties: 'src/data/trainer_parties.h', trainers: 'src/data/trainers.h' },
  // Story bosses: they battle alone even if someone is nearby (a Hiker does not accompany a Team Magma admin)
  boss: ['TRAINER_CLASS_LEADER', 'TRAINER_CLASS_ELITE_FOUR', 'TRAINER_CLASS_CHAMPION', 'TRAINER_CLASS_RIVAL',
    'TRAINER_CLASS_AQUA_ADMIN', 'TRAINER_CLASS_AQUA_LEADER', 'TRAINER_CLASS_MAGMA_ADMIN', 'TRAINER_CLASS_MAGMA_LEADER'],
  rival: '^TRAINER_(MAY|BRENDAN)_',
  leaderClass: 'TRAINER_CLASS_LEADER',
  // prose of.md that names game content
  doc: {
    title: 'Trainer pairings',
    excluded: ' and the Pyramid and the Hill (other modes).',
    gymScript: 'Common_EventScript_SetGymTrainers',
    rival: "6. **The rival** (`TRAINER_MAY_*`, `TRAINER_BRENDAN_*`) is never paired with anyone. The official rival and the small rival split the rival's original party in its order: the first half (rounded up) for the rival, the rest for the small rival, who does not talk. With a single Pokémon (Route 103) the rival battles alone.\n",
    rivalSummary: 'rival battles (with the small rival)',
    rivalKind: 'rival + small rival (party split in order)',
    rivalLua: 'the rival (party split in order with the small rival)',
    draft: '',
  },
};

// the Custom difficulty categories by trainer class. The rival is
// Brendan, May and Wally only (Steven shares the class: post-game). Grunts stay route trainers: the study's evil category is "admins and
// bosses". rematch: where pret lists the rematch ids (every id after the first of a row is "post"); personStrip: the part of a
// trainer constant that tells variants of one person apart (TRAINER_ROXANNE_2 -> ROXANNE).
const cats = {
  classes: {
    leader: ['TRAINER_CLASS_LEADER'], elite: ['TRAINER_CLASS_ELITE_FOUR'], champion: ['TRAINER_CLASS_CHAMPION'],
    rival: ['TRAINER_CLASS_RIVAL'],
    evil: ['TRAINER_CLASS_AQUA_ADMIN', 'TRAINER_CLASS_AQUA_LEADER', 'TRAINER_CLASS_MAGMA_ADMIN', 'TRAINER_CLASS_MAGMA_LEADER'],
  },
  rivalName: '^TRAINER_(MAY|BRENDAN|WALLY)_',
  ids: { post: ['TRAINER_STEVEN'] },
  rematch: { file: 'src/battle_setup.c', row: 'REMATCH\\(([^)]*)\\)' },
  personStrip: '(?!)',
  expect: { leader: 8, elite: 4, champion: 1 },
};

// the damage oracle (patches/oracle.c, lua/lib/aiplus.lua): the game's own
// AI_CalcDmg and TypeCalc, the globals they write (saved and put back around each call) and the move table. ORACLE is its 64-byte
// request block, the top of the free EWRAM span (Emerald 0x0203CF64-0x0203FFFF, FireRed 0x0203F780-0x0203FFFF), clear of every
// mailbox. A config without this key builds no oracle (its game_syms.h has no GAME_ORACLE). The key is not enumerable, so a config
// that spreads this one (bpre, the reference builds of the hacks) does not inherit it: each game opts in by itself.
const oracle = {
  syms: {
    AI_CalcDmg: true, TypeCalc: true, gBattleMoveDamage: false, gCurrentMove: false, gDynamicBasePower: false,
    gBattleMovePower: false, gLastUsedAbility: false, gCritMultiplier: false, gBattleMoves: false,
    gTypeEffectiveness: false, // the bench only (harness/scenarios/damage-oracle.mjs reads the type chart in table order, as TypeCalc applies it)
    gSideStatuses: false, // the bench only: the reference check requires that no Reflect / Light Screen is up
    gBattleWeather: false, // the bench only: the reference check requires that no weather is up
    // the bench-only decision hook holds the AI
    // battler's controller on BattleControllerDummy while the turn selection (HandleTurnActionSelectionState) waits for it, answers
    // its choice itself or hands it back to OpponentBufferRunCommand (the native choice); it reads the chosen move, the disabled /
    // encored moves and the last moves back. Data only: the stub uses none of them, so it stays byte for byte the same.
    BattleControllerDummy: true, OpponentBufferRunCommand: true, HandleTurnActionSelectionState: true, gBattleMainFunc: false,
    gChosenMoveByBattler: false, gDisableStructs: false, gLastMoves: false,
  },
  consts: [['ORACLE', 0x0203FFC0]],
};

// the addresses the difficulty runner reads (lua/lib/tune.lua addresses(): the turn selection, the move table, the
// type chart, the disable structs and the last moves). All of them belong to the oracle group above, so a game with the oracle
// has them already; a game without it (bpge, bpre1, bpge1) opts in to this group alone and gets the plain addresses, no oracle
// (no ORACLE constant, no GAME_ORACLE). Not enumerable for the same reason as the oracle.
export const tune = {
  syms: {
    gBattleMoves: false, gTypeEffectiveness: false, HandleTurnActionSelectionState: true, gBattleMainFunc: false,
    gDisableStructs: false, gLastMoves: false,
  },
};

const config = {
  id: 'bpee', code: 'BPEE', revision: 0, target: 'BPEE rev0',
  cli: '',  // extra command-line flags that select this game (shown in the generated pairing doc)
  pret: { name: 'pokeemerald', sym: 'pokeemerald.sym' },
  rom: { sha1: 'f3ae088181bf583e55daf962a92bb46f4f1d07b7', size: 0x1000000 },
  // where the generated files go. dir: Lua data folder; header: the stub's game_syms.h (null = not generated: no stub yet);
  // pairsDoc: the readable pairing table, a file name in the maintainer data folder's notes folder (see maintainer-data.mjs); skipped when that folder is absent
  out: { dir: 'lua/data', header: 'patches/game_syms.h', pairsDoc: 'trainer-pairings.md' },
  // our own regions in the ROM (patches/coop.ld, lua/lib/loader.lua): all must be 0xFF in the original ROM
  // the stub gets 0x6000 (the damage oracle did not fit in 0x4000; the soul starters left 160 bytes in 0x5000), so the
  // one-time table and the art after it start 0x2000 later than at first. The data end at 0x08E3CF64 in every language, so
  // the stub cannot move down; the art has room to spare before 0x08FF0000.
  layout: { stubBase: 0x08E3D000, tableBase: 0x08E43000, tableMax: 0x2000, stubMax: 0x6000 },
  syms, literals, hooks, veneer: 'LinkTestScreen',
  // headers evaluated by the C preprocessor, and the constants the Lua client and the stub read:
  // 'NAME' (key = pret name) or [key, pret expression or number]
  headers: [
    'constants/flags.h', 'constants/vars.h', 'constants/opponents.h', 'constants/event_objects.h',
    'constants/event_object_movement.h', 'constants/trainer_types.h', 'constants/global.h',
    'constants/battle_setup.h', 'constants/battle.h', 'constants/battle_frontier.h', 'constants/field_weather.h', 'constants/songs.h', 'constants/trainers.h', 'constants/frontier_util.h', 'constants/items.h', 'constants/battle_script_commands.h',
    'constants/battle_string_ids.h', 'constants/species.h', 'constants/hold_effects.h', 'constants/item.h', 'constants/game_stat.h', 'constants/event_bg.h',
  ],
  giftConsts, tradeConsts, gifts, giftOnce,
  consts: [
    'TRAINER_FLAGS_START',
    ['MAP_OFFSET', 7],
    // struct BaseStats (pret include/pokemon.h, 28 bytes a species): genderRatio is the u8 at +16 (the OBS snapshot's gender;
    // 0 always male, 254 always female, 255 genderless, else the personality's low byte decides). Reference only, not a copy of pret's data
    ['INFO_GENDER', 16],
    // the home town, where the Final Duel is offered (pret MAP_LITTLEROOT_TOWN: group 0, map 9; lib/duel.lua)
    ['HOME_GROUP', 0], ['HOME_MAP', 9],
    ['GFX_BRENDAN', 'OBJ_EVENT_GFX_BRENDAN_NORMAL'],
    ['GFX_MAY', 'OBJ_EVENT_GFX_MAY_NORMAL'],
    'DIR_SOUTH',
    'DIR_NORTH',
    'DIR_WEST',
    'DIR_EAST',
    ['FACE_DOWN', 'MOVEMENT_ACTION_FACE_DOWN'],
    ['FACE_UP', 'MOVEMENT_ACTION_FACE_UP'],
    ['FACE_LEFT', 'MOVEMENT_ACTION_FACE_LEFT'],
    ['FACE_RIGHT', 'MOVEMENT_ACTION_FACE_RIGHT'],
    ['WALK_DOWN', 'MOVEMENT_ACTION_WALK_NORMAL_DOWN'],
    ['WALK_UP', 'MOVEMENT_ACTION_WALK_NORMAL_UP'],
    ['WALK_LEFT', 'MOVEMENT_ACTION_WALK_NORMAL_LEFT'],
    ['WALK_RIGHT', 'MOVEMENT_ACTION_WALK_NORMAL_RIGHT'],
    ['RUN_DOWN', 'MOVEMENT_ACTION_WALK_FAST_DOWN'],
    ['RUN_UP', 'MOVEMENT_ACTION_WALK_FAST_UP'],
    ['RUN_LEFT', 'MOVEMENT_ACTION_WALK_FAST_LEFT'],
    ['RUN_RIGHT', 'MOVEMENT_ACTION_WALK_FAST_RIGHT'],
    // movement types a driven NPC copy is held in; the class of each type is data/npc.lua
    ['MT_FACE_DOWN', 'MOVEMENT_TYPE_FACE_DOWN'],
    ['MT_FACE_UP', 'MOVEMENT_TYPE_FACE_UP'],
    ['MT_FACE_LEFT', 'MOVEMENT_TYPE_FACE_LEFT'],
    ['MT_FACE_RIGHT', 'MOVEMENT_TYPE_FACE_RIGHT'],
    ['BADGE1_FLAG', 'FLAG_BADGE01_GET'],
    // the fifth Leader fights only when his gym's counter says four badges (lua/lib/gamerules.lua _fifth_gym): 2 from Wally's lesson, 1 more
    // from each of the first four Leaders' scripts, 7 once he is beaten; and what the fourth badge's script opens
    ['GYM5_VAR', 'VAR_PETALBURG_GYM_STATE'], ['GYM5_BEATEN', 'FLAG_DEFEATED_PETALBURG_GYM'],
    ['GYM5_HIDE_GUIDE', 'FLAG_HIDE_PETALBURG_GYM_GREETER'], ['GYM5_MART', 'FLAG_PETALBURG_MART_EXPANDED_ITEMS'],
    ['BT_DOUBLE', 'BATTLE_TYPE_DOUBLE'],
    ['BT_LINK', 'BATTLE_TYPE_LINK'],
    ['BT_TRAINER', 'BATTLE_TYPE_TRAINER'],
    ['BT_MULTI', 'BATTLE_TYPE_MULTI'],
    ['BT_BATTLE_TOWER', 'BATTLE_TYPE_BATTLE_TOWER'],
    ['BT_TWO_OPPONENTS', 'BATTLE_TYPE_TWO_OPPONENTS'],
    ['BT_TOWER_LINK_MULTI', 'BATTLE_TYPE_TOWER_LINK_MULTI'],
    'PARTY_SIZE',
    'MULTI_PARTY_SIZE',
    ['TB_SINGLE', 'TRAINER_BATTLE_SINGLE'],
    ['TB_CONTINUE_SCRIPT_NO_MUSIC', 'TRAINER_BATTLE_CONTINUE_SCRIPT_NO_MUSIC'],
    ['TB_CONTINUE_SCRIPT', 'TRAINER_BATTLE_CONTINUE_SCRIPT'],
    ['TB_SINGLE_NO_INTRO_TEXT', 'TRAINER_BATTLE_SINGLE_NO_INTRO_TEXT'],
    ['TB_DOUBLE', 'TRAINER_BATTLE_DOUBLE'],
    ['TB_CONTINUE_SCRIPT_DOUBLE', 'TRAINER_BATTLE_CONTINUE_SCRIPT_DOUBLE'],
    ['TB_CONTINUE_SCRIPT_DOUBLE_NO_MUSIC', 'TRAINER_BATTLE_CONTINUE_SCRIPT_DOUBLE_NO_MUSIC'],
    'VAR_FRONTIER_FACILITY',
    'FACILITY_MULTI_OR_EREADER',
    'FADE_TO_BLACK',
    'SE_LOW_HEALTH',
    'B_OUTCOME_RAN',
    'FRONTIER_PLAYER_WON_TEXT',
    'PLAYER_NAME_LENGTH',
    'ITEM_AMULET_COIN',
    // the Final Duel: its music and crown (the stub), and the two pictures a partner can have (lib/duelshow.lua)
    'MUS_VS_CHAMPION', 'ITEM_KINGS_ROCK', ['TRAINER_PIC_PARTNER_M', 'TRAINER_PIC_BRENDAN'], ['TRAINER_PIC_PARTNER_F', 'TRAINER_PIC_MAY'],
    'STATUS2_FOCUS_ENERGY',
    'SWITCH_IGNORE_ESCAPE_PREVENTION',
    'STATUS2_WRAPPED',
    'STATUS2_ESCAPE_PREVENTION',
    'STATUS3_ROOTED',
    'STRINGID_INTROMSG',
    'STRINGID_INTROSENDOUT',
    'FLAG_SYS_PC_LANETTE',
    'VAR_PC_BOX_TO_SEND_MON',
    'B_OUTCOME_WON',
    'B_OUTCOME_CAUGHT',
    'MULTISTRING_CHOOSER',
    'STRINGID_PLAYERUSEDITEM',
    'SPECIES_FEEBAS',
    'HOLD_EFFECT_EXP_SHARE',
    'HOLD_EFFECT_LUCKY_EGG',
    'SE_SELECT',
    'ITEM_MASTER_BALL',
    'ITEM_PREMIER_BALL',
    'SE_FAILURE',
    'VAR_STARTER_MON',
    'FLAG_SYS_POKEMON_GET',
    'SE_SAVE',
    'GAME_STAT_SAVED_GAME',
    ['VAR_COOP_SAVE', 'VAR_UNUSED_0x40DB'],
    ['VAR_COOP_QIN', 'VAR_UNUSED_0x40DC'],
    ['VAR_COOP_CHEAT', 'VAR_UNUSED_0x40F7'],
    ['VAR_COOP_CHEAT_LOG', 'VAR_UNUSED_0x40F8'],
    ['VAR_COOP_CHEAT_N', 'VAR_UNUSED_0x40FF'],
    ['VAR_COOP_DUELS', 'VAR_UNUSED_0x40B8'],
    ['VAR_COOP_DUEL_WINS', 'VAR_UNUSED_0x40BB'],
    'VAR_REPEL_STEP_COUNT',
    // gBattleCommunication[battler] once its choice is in: the anonymous enum in src/battle_main.c (pokeemerald starts it with
    // STATE_TURN_START_RECORD, pokefirered does not), so each game's tree gives its own value (harness/scenarios/pair-battle-switches.mjs)
    ['STATE_WAIT_ACTION_CONFIRMED_STANDBY', { enum: 'src/battle_main.c', name: 'STATE_WAIT_ACTION_CONFIRMED_STANDBY' }],
    ['STATE_WAIT_ACTION_CONFIRMED', { enum: 'src/battle_main.c', name: 'STATE_WAIT_ACTION_CONFIRMED' }],
    'SE_USE_ITEM',
    'ITEM_RARE_CANDY',
    'ITEM_POKE_BALL',
    'ITEM_GREAT_BALL',
    'ITEM_ULTRA_BALL',
    'FLAG_BADGE08_GET',
    // where the mod's mailbox lives (patches/mailbox.h MB_ADDR; lua/lib/mailbox.lua): free EWRAM above the saveblocks
    ['MAILBOX', 0x0203CF80],
    // the first byte of the free EWRAM the mailbox sits in, up to 0x0203FFFF (coop.ramcheck: zero except the mailbox)
    ['FREE_EWRAM', 0x0203CF64],
    // the metatile attributes as MapGridGetMetatileBehaviorAt reads them (lua/lib/follow.lua): metatiles in the primary tileset,
    // struct Tileset's metatileAttributes offset, bytes per attribute, the behavior bits
    ['METATILES_PRIMARY', 512], ['TILESET_ATTRS', 0x10], ['METATILE_ATTR_BYTES', 2], ['METATILE_BEHAVIOR_MASK', 0xFF],
    // SaveBlock layout the client reads (pret include/global.h, the struct's own offset comments; lua/lib/save.lua, solo.lua):
    // flags, vars, money, the encryption key (SaveBlock2), game stats, the day care's two places, the bag's 5 pockets, the two Pokedex "seen" copies, and
    // the unused area our solo state and the randomizer's settings live in (SaveBlock1 unused_3598, 384 bytes)
    ['SB1_FLAGS', 0x1270], ['SB1_VARS', 0x139C], ['SB1_MONEY', 0x490], ['SB2_KEY', 0xAC], ['SB1_GAME_STATS', 0x159C], ['SB1_DAYCARE', 0x3030],
    ['SB1_BAG', 0x560], ['SB1_SEEN1', 0x988], ['SB1_SEEN2', 0x3B24], ['SB1_UNUSED', 0x3598], ['SB1_UNUSED_BYTES', 384],
    // the bench (harness/lib/game.mjs giveItem, story-case.mjs setDex): the bag's five pockets inside SB1_BAG (offset, slots of
    // 4 bytes: struct Bag's own layout, items, key items, balls, TMs and HMs, berries) and the Pokedex "owned" / "seen" arrays
    // inside SaveBlock2 (struct Pokedex at +0x18: owned at +0x10, seen at +0x44; the same struct in both games)
    ['BAG_ITEMS_AT', 0], ['BAG_ITEMS_N', 30], ['BAG_KEY_AT', 0x78], ['BAG_KEY_N', 30], ['BAG_BALLS_AT', 0xF0], ['BAG_BALLS_N', 16],
    ['BAG_TMS_AT', 0x130], ['BAG_TMS_N', 64], ['BAG_BERRIES_AT', 0x230], ['BAG_BERRIES_N', 46],
    ['SB2_DEX_OWNED', 0x28], ['SB2_DEX_SEEN', 0x5C],
    // the National Pokedex as EnableNationalPokedex writes it (lua/lib/gamerules.lua): flag, var, nationalMagic, the var's value
    ['NAT_FLAG', 'FLAG_SYS_NATIONAL_DEX'], ['NAT_VAR', 'VAR_NATIONAL_DEX'], ['NAT_MAGIC', 0xDA], ['NAT_VALUE', 0x302],
    // where nationalMagic sits in SaveBlock2 (pokedex at +0x18, struct Pokedex: order, mode, nationalMagic)
    ['SB2_DEX_MAGIC', 0x1A],
    // the route guide (lua/lib/guide.lua): the first hidden-item flag and the bg event kind of a hidden
    // item; Emerald keeps a hidden item's flag offset as a u16 at +10 (quantity 1), FireRed packs { u8 offset, quantity | underfoot << 7 }
    // there (HIDDEN_ITEM_PACKED 1). The area names: Emerald reads them from gRegionMapEntries (MAP_NAMES_N 0: no separate list)
    'FLAG_HIDDEN_ITEMS_START', 'BG_EVENT_HIDDEN_ITEM', ['HIDDEN_ITEM_PACKED', 0], ['MAP_NAMES_FIRST', 0], ['MAP_NAMES_N', 0],
    // the pixel OBS styles (lib/obs.lua): which trainer-card badge set the game uses (0 Hoenn, 1 Kanto) and the
    // trainers whose front pictures stand for the eight badges, in badge order (Stone ... Rain). FireRed and LeafGreen swap them.
    ['BADGE_SET', 0],
    ['GYM_LEADER_1', 'TRAINER_ROXANNE_1'], ['GYM_LEADER_2', 'TRAINER_BRAWLY_1'], ['GYM_LEADER_3', 'TRAINER_WATTSON_1'],
    ['GYM_LEADER_4', 'TRAINER_FLANNERY_1'], ['GYM_LEADER_5', 'TRAINER_NORMAN_1'], ['GYM_LEADER_6', 'TRAINER_WINONA_1'],
    ['GYM_LEADER_7', 'TRAINER_TATE_AND_LIZA_1'], ['GYM_LEADER_8', 'TRAINER_JUAN_1'],
  ],
  flags: flagPolicy, vars: varPolicy, pairs, cats,
  // tools/text-width.mjs: the field message box's text area (sStandardTextBox_WindowTemplates: 27 tiles), and the widths that
  // tell FONT_NORMAL's glyph-width table from the other fonts' among the tables the text code points to (space, A, a, '!').
  // `notYet`: keys this game does not print yet, with the phase that brings them (an empty list here).
  text: { boxPx: 216, font: { 0x00: 3, 0xbb: 6, 0xd5: 6, 0xab: 4 }, notYet: {} },
  // the one-time table's reading of the scripts (tools/gen-tables.mjs): follow `case` (a
  // `switch` is a goto per value) and write kind 0 for a per-player service whose only shared writes are flavour flags.
  // A game without this key keeps the older reading, so its committed data reproduces until it is regenerated with it on.
  story: { cases: true, services: true },
  // lua/data/intro.lua (lib/screen.lua): the screens before the game and Birch's speech, by pret name.
  //   stages: first match wins; 1 the copyright screen and the intro movie, 2 the title coming in, 3 the title waiting for
  //     A/START, 4 the main menu, 5 a new game's intro. `task`: that task runs; `data: [i, v]`: and its data[i] is v; `speech`:
  //     the speech's task runs; `after: 5`: only while the game was already at that stage (the naming screen names a caught
  //     Pokemon in the game too).
  //   nostart: the screens where a follow presses no START. menu: the main menu (input = its input task, data[0] the menu type
  //     and data[1] the cursor; pressed = the task its A goes to; auto = the menu can start a new game without being shown).
  //   speech: the speech's callback2 and its tasks' range (slot 0). press: speech steps that wait for A without a box (fade =
  //     only once no fade runs; state = an offset of gMain whose byte must be `value`; nob = B is taken off while it is synced;
  //     pages = a step that waits again for the next page). gender: ask = the question (told again after it), tell = the steps
  //     where the partner's choice is printed in place of the question, choose = the menu, menu = the steps of the menu,
  //     reshow = the step set after telling (the game shows the menu again). names: one entry per name the player confirms, in
  //     their order: yesno -> yes is its YES; text = the waiting page printed before the speech's next message while the partner
  //     has not confirmed that name (restart = that message may already be printing on the YES frame: printed again after ours).
  intro: {
    stages: [
      { stage: 1, cb2: ['CB2_InitCopyrightScreenAfterBootup', 'MainCB2_Intro'] },
      { stage: 2, cb2: ['MainCB2_EndIntro', 'CB2_InitTitleScreen'] },
      { stage: 3, cb2: ['MainCB2#1'], task: 'Task_TitleScreenPhase3' },
      { stage: 2, cb2: ['MainCB2#1'] },
      { stage: 4, cb2: ['CB2_GoToMainMenu', 'CB2_InitMainMenu'] },
      { stage: 5, cb2: ['CB2_MainMenu'], speech: true },
      { stage: 4, cb2: ['CB2_MainMenu'] },
      { stage: 5, cb2: ['CB2_LoadNamingScreen', 'CB2_NamingScreen', 'CB2_NewGameBirchSpeech_ReturnFromNamingScreen'], after: 5 },
    ],
    nostart: ['CB2_InitTitleScreen', 'MainCB2_EndIntro'],
    menu: { cb2: 'CB2_MainMenu', input: 'Task_HandleMainMenuInput', pressed: 'Task_HandleMainMenuAPressed' },
    speech: { cb2: 'CB2_MainMenu', first: 'Task_NewGameBirchSpeech_Init', last: 'Task_NewGameBirchSpeech_ReturnFromNamingScreenShowTextbox' },
    press: [{ task: 'Task_NewGameBirchSpeech_WaitPressBeforeNameChoice' }],
    gender: {
      ask: 'Task_NewGameBirchSpeech_BoyOrGirl', choose: 'Task_NewGameBirchSpeech_ChooseGender',
      tell: ['Task_NewGameBirchSpeech_WaitToShowGenderMenu', 'Task_NewGameBirchSpeech_ChooseGender'],
      menu: ['Task_NewGameBirchSpeech_ChooseGender', 'Task_NewGameBirchSpeech_SlideOutOldGenderSprite', 'Task_NewGameBirchSpeech_SlideInNewGenderSprite'],
      reshow: 'Task_NewGameBirchSpeech_WaitToShowGenderMenu',
    },
    names: [{ yesno: 'Task_NewGameBirchSpeech_ProcessNameYesNoMenu', yes: 'Task_NewGameBirchSpeech_SlidePlatformAway2', text: 'intro.wait_name' }],
  },
};
Object.defineProperty(config, 'oracle', { value: oracle });
export default config;
