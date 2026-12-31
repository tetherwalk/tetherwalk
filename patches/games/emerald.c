// SPDX-License-Identifier: GPL-3.0-or-later

/* Emerald family parts of patches/coop.c (BPEE, BPES): included by coop.c once per part, at the place each part takes in the
 * shared source order (COOP_PART_* in coop.c). The blocks are Emerald's code as it was before the split, unchanged, so the
 * BPEE and BPES stubs stay byte-identical (patches/build.sh --check). */
#if COOP_PART == COOP_PART_DEFS
/* The stub's hooks, in header order: the same order as STUB_HOOKS in lua/lib/mailbox.lua */
#define GAME_HOOKS(X) \
    X(vlink_main1) X(vlink_mp_id) X(pair_enemy_level) X(pair_trainer_battle) \
    X(pool_has_no_mons) X(pool_is_multi) \
    X(show_trainer_name) X(show_trainer_class) X(show_trainer_pic) X(show_trainer_text) \
    X(pool_cant_switch) X(pool_force_switch) X(pool_party_order) \
    X(lvl_getexp) X(lvl_learn) X(lvl_stop) X(lvl_box) X(turn_choose) \
    X(show_intro_text) X(pool_partner_pal) \
    X(pair_wild_battle) X(wild_gen_land) X(wild_gen_fish) X(wild_link_master) X(wild_intro) \
    X(wild_finish) X(wild_run) X(wild_run_check) X(wild_ball_use) X(wild_ball) \
    X(catch_dex) X(catch_dexinfo) X(catch_nick) X(catch_give) X(catch_count) \
    X(lvl_traded) X(ot_check) X(ball_emit) X(ball_anim) X(ball_anim_partner) X(ball_task) \
    X(link_send) X(link_recv) \
    X(gift_additem) X(gift_removeitem) X(gift_givemon) X(gift_giveegg) X(trade_talk) X(save_message) \
    X(ff_first) X(ff_next) X(hm_knows) X(hm_surf) X(evo_item) X(ai_setup) \
    X(pic_draw_opp) X(pic_draw_link) X(pre_init)
#define GAME_DUEL_TRANSITION    16 /* B_TRANSITION_CHAMPION, pret include/battle_transition.h */
#define GAME_DUEL_PREPARE()     ((void)0) /* nothing more: Emerald's battle takes link data from any link type */
#define GAME_CHOOSE_HALF_PREP() ((VarSetFn)ADDR_VarSet)(GAME_VAR_FRONTIER_FACILITY, GAME_FACILITY_MULTI_OR_EREADER)
#define GAME_REMAKE_WILD_MON(species, level) ((void (*)(u16, u8))ADDR_CreateWildMon)(species, level)
#define GAME_EVOLUTION_FIELD_CB ADDR_FieldCB_ReturnToFieldNoScriptCheckMusic
#define GAME_TRADE_BAG          ADDR_QuizLadyOpenBagMenu
/* Cmd_yesnoboxlearnmove's learnMoveState: the step that reads GetMoveSlotToReplace, and the one that goes on to
 * "stop learning...?" (pret src/battle_script_commands.c). FireRed numbers them one lower. */
#define GAME_LEARN_REPLACE_STATE 4
#define GAME_LEARN_STOP_STATE    5
#define GAME_PICK_IN_FIELD       0 /* Birch's bag is its own screen: starter_refuse runs outside the field */
/* The wild pair battle: the opponent battler that stands on enemy slot 3 (WILD_B), and what a capture leaves in
 * gBattlerPartyIndexes so the capture commands (attacker 0, its opponent 1) read slot 0. Emerald: battler 1 is slot 0. */
#define GAME_WILD_SLOT3_BATTLER  3
#define GAME_WILD_RIGHT_BATTLER  3 /* the opponent at B_POSITION_OPPONENT_RIGHT */
#define GAME_CATCH_INDEXES()     ((void)0)
#ifndef COOP_EXPANSION
#define GAME_SERVICES            1 /* the partner's Pokemon Center heal effect (svc_tick); expansion builds (and the this build/the closed build/the closed build hacks) keep their own engine, so they stay at 0 */
#endif
u8 pool_partner_pal(u8 slot);
void ai_setup(u8 moves);
void pic_draw_opp(void);
void pic_draw_link(void);
void pre_init(void);
static void start_wild_party(void);
#elif COOP_PART == COOP_PART_START
void pair_enemy_level(void)
{
    if (!MB8(MB_OFF_VL_ACTIVE))
        ((VoidFn)ADDR_TrySetLinkBattleTowerEnemyPartyLevel)();
}

#ifndef COOP_EXPANSION
/* Pool word in CB2_InitBattle: CB2_PreInitMultiBattle, the parade of both parties. A pair battle leaves it out when the
 * partner's game does too (PB_NOSHOW, from its "ps"; a partner that parades needs this game's block): only that screen reads
 * gMultiPartnerParty. Then, as FireRed: the link stays open and CB2_InitBattleInternal starts once the players are in. */
void pre_init(void)
{
    if (!PAIR_ON || !MB8(MB_OFF_PB_NOSHOW)) {
        ((VoidFn)ADDR_CB2_PreInitMultiBattle)();
        return;
    }
    ((VoidFn)ADDR_RunTasks)();
    ((VoidFn)ADDR_AnimateSprites)();
    ((VoidFn)ADDR_BuildOamBuffer)();
    if (*(volatile u8 *)ADDR_gReceivedRemoteLinkPlayers && ((U8Fn)ADDR_IsLinkTaskFinished)())
        ((SetCb2Fn)ADDR_SetMainCallback2)((VoidFn)ADDR_CB2_InitBattleInternal);
}
#endif

/* Command CMD_PAIR_BATTLE (in the world). The same in both games except for the opposing party, which only the
 * master creates: the game sends it to the slave during the battle start. */
static void start_pair_battle(void)
{
    u16 a = *(volatile u16 *)(MB_ADDR + MB_OFF_PB_OPP_A);
    u16 b = *(volatile u16 *)(MB_ADDR + MB_OFF_PB_OPP_B);
    volatile u32 *flags = (volatile u32 *)ADDR_gBattleTypeFlags;
    u8 transition;
    u16 song;

    if (MB8(MB_OFF_PB_WILD)) {
        start_wild_party();
        return;
    }
    if (MB8(MB_OFF_PB_DUEL)) {
        start_duel();
        return;
    }
    *(volatile u16 *)ADDR_gTrainerBattleOpponent_A = a;
    *(volatile u16 *)ADDR_gTrainerBattleOpponent_B = b;
    *(volatile u16 *)(MB_ADDR + MB_OFF_PB_SHOW_A) = a;
    *(volatile u16 *)(MB_ADDR + MB_OFF_PB_SHOW_B) = MB8(MB_OFF_PB_LONE) ? a : b;
    reset_battle_state();
    /* First as a normal battle against two trainers: that way CreateNPCTrainerParty creates their
     * parties (3 and 3 at most) and the transition and music are trainer A's. */
    *flags = GAME_BT_TRAINER | GAME_BT_DOUBLE | (MB8(MB_OFF_PB_LONE) ? 0 : GAME_BT_TWO_OPPONENTS);
    if ((MB8(MB_OFF_VL_ID) & 1) == 0) {
        u8 n = ((CreatePartyFn)ADDR_CreateNPCTrainerParty)((void *)ADDR_gEnemyParty, a, 1);
        if (MB8(MB_OFF_PB_LONE) == 2)
            split_party(n); /* the rival and the small rival */
        else if (MB8(MB_OFF_PB_LONE))
            spread_lone_party(); /* without TWO_OPPONENTS the whole party is created (up to 6) */
        else
            ((CreatePartyFn)ADDR_CreateNPCTrainerParty)((void *)(ADDR_gEnemyParty + 3 * POKEMON_SIZE), b, 0);
    }
    transition = ((U8Fn)ADDR_GetTrainerBattleTransition)();
    song = ((U16Fn)ADDR_GetBattleBGM)();
    *(volatile u16 *)ADDR_gTrainerBattleOpponent_A = GAME_PAIR_ID;
    *(volatile u16 *)ADDR_gTrainerBattleOpponent_B = GAME_PAIR_ID + 1;
    *flags = GAME_BT_TRAINER | GAME_BT_DOUBLE | GAME_BT_LINK | GAME_BT_MULTI |
             GAME_BT_BATTLE_TOWER | GAME_BT_TOWER_LINK_MULTI;
    *(volatile u32 *)(ADDR_gMain + 8) = (u32)pair_end; /* gMain.savedCallback */
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((StartTaskFn)ADDR_CreateBattleStartTask)(transition, song);
}
#elif COOP_PART == COOP_PART_END
/* gMain.savedCallback of the pair battle. Whoever talked to the trainer ends as a trainer battle (sets
 * their defeated flags, continues their script or, if they lose, goes back to the Pokémon Center); the other, as a wild one (goes back to the
 * world or, if they lose, also to the Center). The opponent ids go back to pret's (in the battle they were 0 and 1). */
void pair_end(void)
{
    if (MB8(MB_OFF_PB_ROLE)) {
        *(volatile u16 *)ADDR_gTrainerBattleOpponent_A = *(volatile u16 *)(MB_ADDR + MB_OFF_PB_OPP_A);
        *(volatile u16 *)ADDR_gTrainerBattleOpponent_B =
            MB8(MB_OFF_PB_LONE) ? 0 : *(volatile u16 *)(MB_ADDR + MB_OFF_PB_OPP_B);
        ((VoidFn)ADDR_CB2_EndTrainerBattle)();
    } else {
        ((VoidFn)ADDR_CB2_EndWildBattle)();
    }
}
#elif COOP_PART == COOP_PART_SHOW
/* The 8 bytes each entry hook replaces and the jump to the rest of the function (r3 carries no argument). */
__attribute__((naked)) static void orig_trainer_name(u8 *dst, u16 id)
{
    (void)dst; (void)id;
    asm volatile("push {r4, r5, r6, lr}\n\tadd r6, r0, #0\n\tlsl r1, r1, #16\n\tlsr r5, r1, #16\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_GetFrontierTrainerName + 8) | 1));
}
__attribute__((naked)) static u8 orig_trainer_class(u16 id)
{
    (void)id;
    asm volatile("push {r4, r5, lr}\n\tlsl r0, r0, #16\n\tlsr r4, r0, #16\n\tadd r5, r4, #0\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_GetFrontierOpponentClass + 8) | 1));
}
__attribute__((naked)) static u8 orig_trainer_pic(u16 id)
{
    (void)id;
    asm volatile("push {r4, r5, lr}\n\tlsl r0, r0, #16\n\tlsr r4, r0, #16\n\tadd r5, r4, #0\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_GetFrontierTrainerFrontSpriteId + 8) | 1));
}
__attribute__((naked)) static void orig_trainer_text(u8 which, u16 id)
{
    (void)which; (void)id;
    asm volatile("push {lr}\n\tlsl r0, r0, #24\n\tlsr r0, r0, #24\n\tadd r2, r0, #0\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_CopyFrontierTrainerText + 8) | 1));
}

/* The trainer shown as opponent `id` (0 or 1), or NULL outside the pair battle. */
static volatile u8 *shown_trainer(u16 id)
{
    if (!PAIR_ON || id > 1)
        return NULL;
    return (volatile u8 *)(ADDR_gTrainers + *(volatile u16 *)(MB_ADDR + MB_OFF_PB_SHOW_A + 2 * id) * TRAINER_SIZE);
}

void show_trainer_name(u8 *dst, u16 id)
{
    volatile u8 *t = shown_trainer(id);
    u32 max = TRAINER_NAME_MAX, i;

    u8 nick[12];

    if (t == NULL) {
        orig_trainer_name(dst, id);
        return;
    }
    /* in a wild battle there is no trainer: on the matchup screen, the name of each wild Pokémon */
    if (MB8(MB_OFF_PB_WILD)) {
        ((u32 (*)(volatile void *, int, u8 *))ADDR_GetMonData3)((volatile void *)(MB_ADDR + (id ? MB_OFF_WILD_B : MB_OFF_WILD_A)),
                                                               2 /* MON_DATA_NICKNAME */, nick);
        t = nick - 4;
    }
    /* gLinkPlayers[].name has room for PLAYER_NAME_LENGTH + 1 */
    if ((u32)dst >= ADDR_gLinkPlayers && (u32)dst < ADDR_gLinkPlayers + 0x100)
        max = GAME_PLAYER_NAME_LENGTH;
    for (i = 0; i < max && t[4 + i] != TEXT_EOS; i++)
        dst[i] = t[4 + i];
    dst[i] = TEXT_EOS;
}

u8 show_trainer_class(u16 id)
{
    volatile u8 *t = shown_trainer(id);
    return t ? t[1] : orig_trainer_class(id);
}

u8 show_trainer_pic(u16 id)
{
    volatile u8 *t = shown_trainer(id);

    if (t == NULL)
        return orig_trainer_pic(id);
    return id == 1 && MB8(MB_OFF_PB_PIC_B) ? MB8(MB_OFF_PB_PIC_B) : t[3]; /* the small rival's own picture */
}

/* On winning, the trainer's defeat text (the one from their script, in gStringVar4 like the original). On losing, nothing: in the
 * original a normal trainer says nothing when the player loses. */
void show_trainer_text(u8 which, u16 id)
{
    u32 text;

    if (shown_trainer(id) == NULL) {
        orig_trainer_text(which, id);
        return;
    }
    text = MB32(MB_OFF_PB_TEXT_A + 4 * id);
    if (which == GAME_FRONTIER_PLAYER_WON_TEXT && text != 0)
        ((void (*)(u8 *, const u8 *))ADDR_StringExpandPlaceholders)((u8 *)ADDR_gStringVar4, (const u8 *)text);
    else
        *(volatile u8 *)ADDR_gStringVar4 = TEXT_EOS;
}
#elif COOP_PART == COOP_PART_FORCE
__attribute__((naked)) static void orig_force_switch(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, sl\n\tmov r6, r9\n\tmov r5, r8\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_forcerandomswitch + 8) | 1));
}
#elif COOP_PART == COOP_PART_INTRO
#define EM_STRINGID_RETURNMON               2 /* pret include/constants/battle_string_ids.h */
#define EM_STRINGID_BATTLEEND               5
#define EM_STRINGID_PLAYERDEFEATEDTRAINER1  321
#define EM_STRINGID_TRAINER1USEDITEM        343

void show_intro_text(u16 id)
{
    volatile u32 *flags = (volatile u32 *)ADDR_gBattleTypeFlags;
    u32 saved = *flags;
    u8 who = (*(volatile u8 *)ADDR_gActiveBattler >> 1) & 1;
    u8 swap = PAIR_ON && id == GAME_STRINGID_PLAYERUSEDITEM && who != (MB8(MB_OFF_VL_ID) & 1);

    volatile u16 *idx = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u8 empty = 0;
    u16 kept = 0;
    volatile u16 *opp_a = (volatile u16 *)ADDR_gTrainerBattleOpponent_A;
    u16 saved_opp = *opp_a;

    if (PAIR_ON && MB8(MB_OFF_PB_LONE) && id == EM_STRINGID_BATTLEEND)
        id = EM_STRINGID_PLAYERDEFEATEDTRAINER1;
    if (PAIR_ON && MB8(MB_OFF_PB_LONE)
        && (id == GAME_STRINGID_INTROMSG || (id == GAME_STRINGID_INTROSENDOUT && (*(volatile u8 *)ADDR_gActiveBattler & 1)))) {
        *flags = saved & ~(GAME_BT_LINK | GAME_BT_MULTI | GAME_BT_TOWER_LINK_MULTI);
        if (id == GAME_STRINGID_INTROSENDOUT && (empty = lone_empty_foe()) != 0) {
            *flags &= ~GAME_BT_DOUBLE; /* "sent out X!", not "X and !" */
            kept = idx[empty];
            idx[empty] = idx[empty ^ 2];
        }
    }
    if (swap)
        swap_player_name(who);
    /* "TRAINER withdrew X!" and "TRAINER used Y!" are the single trainer's lines (gTrainerBattleOpponent_A's), printed for the
     * battler that acts: for opponent 1 (battler 3) the variable holds its own id while they are buffered */
    if (PAIR_ON && *(volatile u8 *)ADDR_gActiveBattler == 3
        && (id == EM_STRINGID_RETURNMON || id == EM_STRINGID_TRAINER1USEDITEM))
        *opp_a = *(volatile u16 *)ADDR_gTrainerBattleOpponent_B;
    orig_buffer_string(id);
    *opp_a = saved_opp;
    if (swap)
        swap_player_name(who);
    if (empty)
        idx[empty] = kept;
    *flags = saved;
}
#elif COOP_PART == COOP_PART_PAL
/* On the multi's party screen slots 1, 4 and 5 are painted with the "partner's" colour. With the common party of 6
 * all belong to both: none is painted that way. */
u8 pool_partner_pal(u8 slot)
{
    if (PAIR_ON)
        return 0;
    return ((u8 (*)(u8))ADDR_PartyBoxPal_ParnterOrDisqualifiedInArena)(slot);
}
#elif COOP_PART == COOP_PART_WILD_GEN
__attribute__((naked)) static u8 orig_gen_land(u32 info, u8 area, u8 flags)
{
    (void)info; (void)area; (void)flags;
    asm volatile("push {r4, r5, r6, lr}\n\tsub sp, #4\n\tadd r5, r0, #0\n\tlsl r1, r1, #24\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_TryGenerateWildMon + 8) | 1));
}
__attribute__((naked)) static u16 orig_gen_fish(u32 info, u8 rod)
{
    (void)info; (void)rod;
    asm volatile("push {r4, r5, lr}\n\tadd r5, r0, #0\n\tlsl r0, r1, #24\n\tlsr r0, r0, #24\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_GenerateFishingWildMon + 8) | 1));
}
#elif COOP_PART == COOP_PART_WILD_PAIR
/* Feebas (FishingWildEncounter, CheckFeebas) and the outbreaks (SetUpMassOutbreakEncounter) create the wild Pokémon without a table
 * (CreateWildMon): they are recognised by the species that comes out, in its place. */
#define WG_LAND               1
#define WG_FISH               2
#define WG_FEEBAS             3
#define WG_OUTBREAK           4
#define SB1_LOCATION          4      /* gSaveBlock1Ptr->location: mapGroup +4, mapNum +5 */
#define SB1_OUTBREAK_SPECIES  0x2B90 /* outbreakPokemonSpecies; outbreakLocationMapNum +0x2B92, MapGroup +0x2B93 */

static u8 wild_kind(void)
{
    volatile u8 *sb1 = *(volatile u8 *volatile *)ADDR_gSaveBlock1Ptr;
    u16 sp;

    if (MB32(MB_OFF_WG_INFO))
        return MB8(MB_OFF_WG_KIND);
    sp = (u16)((GetMonFn)ADDR_GetMonData3)(ENEMY_MON(0), MON_DATA_SPECIES, NULL);
    if (sp == GAME_SPECIES_FEEBAS)
        return WG_FEEBAS;
    if (sp != 0 && sp == *(volatile u16 *)(sb1 + SB1_OUTBREAK_SPECIES) && sb1[SB1_LOCATION] == sb1[SB1_OUTBREAK_SPECIES + 3]
        && sb1[SB1_LOCATION + 1] == sb1[SB1_OUTBREAK_SPECIES + 2])
        return WG_OUTBREAK;
    return 0;
}

/* Hook: BattleSetup_StartWildBattle calls here instead of DoStandardWildBattle. Grass, water, cave, Rock Smash, fishing,
 * Feebas and outbreaks: the second Pokémon comes from the same table and with the same method (Feebas: another Feebas; outbreak: another
 * of the outbreak). Roamers, Safari, Pyramid and Pike do not pass through here or have no table: they stay the original. */
void pair_wild_battle(void)
{
    u32 info = MB32(MB_OFF_WG_INFO);
    u8 kind = wild_kind();

    MB32(MB_OFF_WG_INFO) = 0;
    if (!MB8(MB_OFF_WB_ENABLED) || kind == 0 || ((U8Fn)ADDR_CurrentBattlePyramidLocation)() != 0) {
        ((VoidFn)ADDR_DoStandardWildBattle)();
        return;
    }
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((VoidFn)ADDR_FreezeObjectEvents)();
    ((VoidFn)ADDR_StopPlayerAvatar)();
    move_mon(MB_MON(MB_OFF_WILD_A), ENEMY_MON(0));
    if (kind == WG_LAND)
        orig_gen_land(info, MB8(MB_OFF_WG_ARG), 0); /* without Repel or Keen Eye: it always comes out */
    else if (kind == WG_FISH)
        orig_gen_fish(info, MB8(MB_OFF_WG_ARG));
    else if (kind == WG_FEEBAS)
        ((void (*)(u16, u8))ADDR_CreateWildMon)(GAME_SPECIES_FEEBAS,
                                                 ((u8 (*)(u32))ADDR_ChooseWildMonLevel)(ADDR_sWildFeebas));
    else
        ((u8 (*)(u8))ADDR_SetUpMassOutbreakEncounter)(0);
    if (kind != WG_OUTBREAK) /* an outbreak's moves are its own */
        shiny_rolls();
    MB8(MB_OFF_WG_KIND) = kind;
    move_mon(MB_MON(MB_OFF_WILD_B), ENEMY_MON(0));
    move_mon(ENEMY_MON(0), MB_MON(MB_OFF_WILD_A));
    MB8(MB_OFF_WB_REQ) = 1;
}

static void seen(volatile void *mon)
{
    GetMonFn get = (GetMonFn)ADDR_GetMonData3;
    u16 nat = ((u16 (*)(u16))ADDR_SpeciesToNationalPokedexNum)((u16)get(mon, MON_DATA_SPECIES, NULL));

    ((void (*)(u16, u8, u32))ADDR_HandleSetPokedexFlag)(nat, FLAG_SET_SEEN, get(mon, MON_DATA_PERSONALITY, NULL));
}

/* start_pair_battle with PB_WILD: opponent 1 = WILD_A (slot 0), opponent 3 = WILD_B (slot 3). The master gives it the item it
 * holds (SetWildMonHeldItem, which the link skips) and sends the party to the slave at the start. */
static void start_wild_party(void)
{
    u8 transition;
    u16 song;

    reset_battle_state();
    FLAGS = 0;
    ((VoidFn)ADDR_ZeroEnemyPartyMons)();
    move_mon(ENEMY_MON(0), MB_MON(MB_OFF_WILD_B));
    if (is_master())
        ((VoidFn)ADDR_SetWildMonHeldItem)(); /* only looks at slot 0 */
    move_mon(ENEMY_MON(3), ENEMY_MON(0));
    move_mon(ENEMY_MON(0), MB_MON(MB_OFF_WILD_A));
    if (is_master())
        ((VoidFn)ADDR_SetWildMonHeldItem)();
    seen(ENEMY_MON(0));
    seen(ENEMY_MON(3));
    FLAGS = GAME_BT_DOUBLE;
    transition = ((U8Fn)ADDR_GetWildBattleTransition)();
    song = ((U16Fn)ADDR_GetBattleBGM)();
    *(volatile u16 *)ADDR_gTrainerBattleOpponent_A = GAME_PAIR_ID;
    *(volatile u16 *)ADDR_gTrainerBattleOpponent_B = GAME_PAIR_ID + 1;
    *(volatile u16 *)(MB_ADDR + MB_OFF_PB_SHOW_A) = 0;
    *(volatile u16 *)(MB_ADDR + MB_OFF_PB_SHOW_B) = 0;
    FLAGS = GAME_BT_DOUBLE | GAME_BT_LINK | GAME_BT_MULTI | GAME_BT_BATTLE_TOWER | GAME_BT_TOWER_LINK_MULTI;
    *(volatile u32 *)(ADDR_gMain + 8) = (u32)pair_end;
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((VoidFn)ADDR_FreezeObjectEvents)();
    ((VoidFn)ADDR_StopPlayerAvatar)();
    ((StartTaskFn)ADDR_CreateBattleStartTask)(transition, song);
}

/* FindLinkBattleMaster sets TRAINER (every link battle is against trainers): in the wild one it is removed. */
void wild_link_master(u8 n, u8 id)
{
    ((void (*)(u8, u8))ADDR_FindLinkBattleMaster)(n, id);
    if (wild_on())
        FLAGS &= ~GAME_BT_TRAINER;
}
#elif COOP_PART == COOP_PART_FINISH
__attribute__((naked)) static void orig_finish(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, r8\n\tpush {r7}\n\tldr r0, =%c0\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gCurrentActionFuncId), "i"((ADDR_HandleEndTurn_FinishBattle + 8) | 1));
}

void wild_finish(void)
{
    u8 act = *(volatile u8 *)ADDR_gCurrentActionFuncId;
    u32 ip = (u32)SCRIPT_IP;

    if (PAIR_ON)
        *(volatile u8 *)ADDR_gLeveledUpInBattle = 0;
    if (PAIR_ON && MB8(MB_OFF_PB_LONE) == 1 && ip == ADDR_BattleScript_LinkBattleWonOrLost + 54 /* trainerslideout */
        && !*(volatile u8 *)(ADDR_gTrainers + *(volatile u16 *)(MB_ADDR + MB_OFF_PB_SHOW_A) * TRAINER_SIZE + 0x18 /* doubleBattle */))
        SCRIPT_IP = (const u8 *)(ip + 9); /* jumpifbattletype RECORDED, endlinkbattle */
    if (wild_on() && is_master()) {
        if (ip == ADDR_BattleScript_LinkBattleWonOrLost)
            SCRIPT_IP = (const u8 *)(ADDR_BattleScript_PayDayMoneyAndPickUpItems + 2); /* without givepaydaymoney or pickup: Lua */
        else if (ip == ADDR_BattleScript_FrontierLinkBattleLost)
            SCRIPT_IP = (const u8 *)ADDR_BattleScript_LocalBattleLostPrintWhiteOut;
        if (act == B_ACTION_TRY_FINISH || act == B_ACTION_FINISHED) {
            if (EXEC_FLAGS)
                return;
            if (!MB8(MB_OFF_END_SENT)) {
                *(volatile u8 *)ADDR_gActiveBattler = 0;
                ((void (*)(u8, u8))ADDR_BtlController_EmitEndLinkBattle)(0, *(volatile u8 *)ADDR_gBattleOutcome);
                ((void (*)(u8))ADDR_MarkBattlerForControllerExec)(0);
                MB8(MB_OFF_END_SENT) = 1;
                return;
            }
        }
    }
    orig_finish();
}
#elif COOP_PART == COOP_PART_BALL_USE
__attribute__((naked)) static void orig_ball_use(u8 taskId)
{
    (void)taskId;
    asm volatile("push {r4, r5, lr}\n\tlsl r0, r0, #24\n\tlsr r4, r0, #24\n\tadd r5, r4, #0\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_ItemUseInBattle_PokeBall + 8) | 1));
}

/* Using a Ball in the pair wild battle. With the "one" rule, while both wild Pokémon are standing it is not thrown (the native
 * "not now" message, gText_DadsAdvice; the Ball is not spent). With no room for the caught one, the native "box full" with its
 * condition, but about the thrower: their party outside the battle (in the battle it is 6) and their PC (this game's). */
void wild_ball_use(u8 taskId)
{
    if (MB8(MB_OFF_XFLAGS) & XF_NO_CATCH) { /* a challenge rule refuses this wild Pokemon (Lua) */
        ((void (*)(u8, u8))ADDR_DisplayDadsAdviceCannotUseItemMessage)(taskId, 0);
        return;
    }
    if (!wild_on()) {
        orig_ball_use(taskId);
        return;
    }
    if ((MB8(MB_OFF_RULES) & RULE_ONE) && mon_hp(0) != 0 && mon_hp(3) != 0) {
        ((void (*)(u8, u8))ADDR_DisplayDadsAdviceCannotUseItemMessage)(taskId, 0);
        return;
    }
    if (MB8(MB_OFF_PARTY_N_A + (MB8(MB_OFF_VL_ID) & 1)) >= PARTY_SIZE && ((U8Fn)ADDR_IsPokemonStorageFull)()) {
        ((void (*)(u8, u8, const u8 *, TaskFn))ADDR_DisplayItemMessage)(taskId, 1 /* FONT_NORMAL */, (const u8 *)ADDR_gText_BoxFull,
                                                                         (TaskFn)ADDR_CloseItemMessage);
        return;
    }
    ((u8 (*)(u16, u16))ADDR_RemoveBagItem)(*(volatile u16 *)ADDR_gSpecialVar_ItemId, 1);
    ((TaskFn)ADDR_Task_FadeAndCloseBagMenu)(taskId);
}
#elif COOP_PART == COOP_PART_CATCH
__attribute__((naked)) static void orig_catch_dexinfo(void)
{
    asm volatile("push {r4, lr}\n\tsub sp, #4\n\tldr r0, =%c0\n\tmov r1, #11\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gEnemyParty), "i"((ADDR_Cmd_displaydexinfo + 8) | 1));
}
__attribute__((naked)) static void orig_catch_nick(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, sl\n\tmov r6, r9\n\tmov r5, r8\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_trygivecaughtmonnick + 8) | 1));
}
__attribute__((naked)) static void orig_catch_give(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, sl\n\tmov r6, r9\n\tmov r5, r8\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_givecaughtmon + 8) | 1));
}
#elif COOP_PART == COOP_PART_TR_MENU
/* Our menu: the native multichoice (DrawMultichoiceMenu) with the labels Lua wrote in TR_TEXT, one after another */
static void tr_menu(u8 count)
{
    struct MenuAction actions[MENU_MAX];
    const u8 *p = (const u8 *)TEXT_PTR;
    int width = 0;
    u8 i, w, win, task;

    if (count > MENU_MAX)
        count = MENU_MAX;
    for (i = 0; i < count; i++) {
        actions[i].text = p;
        actions[i].fn = 0;
        width = ((int (*)(const u8 *, int))ADDR_DisplayTextAndGetWidth)(p, width);
        while (*p != TEXT_EOS)
            p++;
        p++;
    }
    w = ((int (*)(int))ADDR_ConvertPixelWidthToTileWidth)(width);
    win = ((u8 (*)(u8, u8, u8, u8))ADDR_CreateWindowFromRect)(
        ((int (*)(int, int))ADDR_ScriptMenu_AdjustLeftCoordFromWidth)(MENU_LEFT, w), MENU_TOP, w, count * 2);
    ((void (*)(u8, u8))ADDR_SetStandardWindowBorderStyle)(win, 0);
    ((void (*)(u8, u8, const struct MenuAction *))ADDR_PrintMenuTable)(win, count, actions);
    ((void (*)(u8, u8, u8))ADDR_InitMenuInUpperLeftCornerNormal)(win, count, 0);
    ((void (*)(u8))ADDR_ScheduleBgCopyTilemapToVram)(0);
    *(volatile u8 *)ADDR_sProcessInputDelay = 2;
    SPECIAL(ADDR_gSpecialVar_Result) = 0xFF;
    task = ((CreateTaskFn)ADDR_CreateTask)((TaskFn)ADDR_Task_HandleMultichoiceInput, 80);
    TASK_DATA(task, 4) = 0;           /* B cancels (answer 127) */
    TASK_DATA(task, 5) = count > 3;   /* wraps around */
    TASK_DATA(task, 6) = win;
    TASK_DATA(task, 7) = 0xFF;        /* no native list: DrawLinkServicesMultichoiceMenu does nothing */
}
#elif COOP_PART == COOP_PART_SAVE
static u8 save_wait(void)
{
    u8 st = MB8(MB_OFF_SV_STATE);

    if (st == SV_GO) { /* the save runs inside the call; IDLE afterwards tells Lua that gSaveAttemptStatus is final */
        st = ((U8Fn)ADDR_SaveDoSaveCallback)();
        MB8(MB_OFF_SV_STATE) = SV_IDLE;
        return st;
    }
    if (st != SV_ASK || (*(volatile u16 *)(ADDR_gMain + 0x2E) & KEY_B)) { /* cancelled (Lua, or B while waiting) */
        MB8(MB_OFF_SV_STATE) = SV_IDLE;
        ((VoidFn)ADDR_HideSaveInfoWindow)();
        ((VoidFn)ADDR_HideSaveMessageWindow)();
        return SAVE_CANCELED;
    }
    return SAVE_IN_PROGRESS;
}

/* hook (entry SaveSavingMessageCallback): the same message; with a partner, the save waits behind it */
u8 save_message(void)
{
    u8 paired = MB32(MB_OFF_MAGIC) == MB_MAGIC && MB8(MB_OFF_SV_PAIRED);

    MB8(MB_OFF_SV_STATE) = paired ? SV_ASK : SV_IDLE;
    ((void (*)(const u8 *, u8 (*)(void)))ADDR_ShowSaveMessage)((const u8 *)ADDR_gText_SavingDontTurnOff,
        paired ? save_wait : (u8 (*)(void))ADDR_SaveDoSaveCallback);
    return SAVE_IN_PROGRESS;
}
#elif COOP_PART == COOP_PART_STARTER
/* Birch's bag scene, both players at once (callback1 runs before the scene's tasks): A on the ball the partner claimed or took
 * is refused with the native "no" sound and the cursor stays; the other two are chosen as always. Lua also sets PICK_REFUSE
 * while this player's confirm is on YES: 1 = the claim is not granted yet (A waits), 2 = the partner has that ball (refused). */
static void starter_refuse(void)
{
    volatile u16 *keys = (volatile u16 *)(ADDR_gMain + 0x2E); /* gMain.newKeys */
    u8 taken = MB8(MB_OFF_STARTER_TAKEN), refuse = MB8(MB_OFF_PICK_REFUSE), i;

    if (!(*keys & KEY_A))
        return;
    if (refuse) {
        *keys &= ~KEY_A;
        if (refuse == 2)
            ((void (*)(u16))ADDR_PlaySE)(GAME_SE_FAILURE);
        return;
    }
    if (!taken)
        return;
    for (i = 0; i < NUM_TASKS; i++) {
        u32 t = ADDR_gTasks + i * TASK_SIZE;
        if (*(volatile u32 *)t == ADDR_Task_HandleStarterChooseInput && *(volatile u8 *)(t + 4)
            && ((taken >> *(volatile s16 *)(t + 8)) & 1)) { /* func, isActive, data[0] = the selection; taken is a mask of balls */
            *keys &= ~KEY_A;
            ((void (*)(u16))ADDR_PlaySE)(GAME_SE_FAILURE);
            return;
        }
    }
}
#elif COOP_PART == COOP_PART_SERVICES
/* on Emerald (patches/games/frlg.c has the same block and the design). The effect is FLDEFF_POKECENTER_HEAL (pret
 * src/field_effect.c, FldEff_PokecenterHeal): no argument, it makes Task_PokecenterHeal (priority 0xFF) with data[1] = the party
 * size and data[2..5] = the first ball's and the monitor's screen spots, exactly the slots FireRed's uses, and the task ends
 * itself (FieldEffectActiveListRemove + DestroyTask), so no script has to re-enable anything. Cosmetic: no party, money, flag or
 * script is touched. The heal jingle belongs to the script (playfanfare), which this game does not run; SVC_ABORT only lets the music
 * go on (m4aMPlayContinue is a no-op on a track that is playing). */
#define SVC_TASK_FUNC  (ADDR_Task_PokecenterHeal) /* the thumb address, bit 0 set: what struct Task.func holds */
#define SVC_DATA(t, i) (*(volatile s16 *)((t) + 8 + (i) * 2))
#define SVC_FLDEFF_HEAL 25     /* FLDEFF_POKECENTER_HEAL */
#define SVC_PAL_BALLS   0x1007 /* the two palettes its field effect script loads: the balls' glow ... */
#define SVC_PAL_GENERAL 0x1004 /* ... and the general field effect one */
#define SVC_PAL_SLOT(tag) ((u32)((u8 (*)(u16))ADDR_IndexOfSpritePaletteTag)(tag))

static u32 svc_task(void)
{
    u8 i;

    for (i = 0; i < NUM_TASKS; i++) {
        u32 t = ADDR_gTasks + i * TASK_SIZE;

        if (*(volatile u8 *)(t + 4) && *(volatile u32 *)t == SVC_TASK_FUNC)
            return t;
    }
    return 0;
}

/* The effect starts through its field effect script (FieldEffectStart), as the nurse's does: the script loads the sprite palettes,
 * weathered as the map is, and only then calls FldEff_PokecenterHeal (called directly, the sprites have no palette of their own
 * and draw black). The script does not check for room: with too few free slots its loads write outside the palette buffers, so the
 * replay is skipped then. */
static int svc_palettes_fit(void)
{
    const volatile u16 *tags = (const volatile u16 *)ADDR_sSpritePaletteTags;
    u32 i, need = (SVC_PAL_SLOT(SVC_PAL_BALLS) == 0xFF) + (SVC_PAL_SLOT(SVC_PAL_GENERAL) == 0xFF), room = 0;

    for (i = SVC_PAL_SLOT(0xFFFF); i < 16; i++) /* from the first free slot past the reserved ones; none: 0xFF */
        room += tags[i] == 0xFFFF;
    return room >= need;
}

static void svc_tick(void)
{
    u8 req = MB8(MB_OFF_SVC_REQ), hold = MB8(MB_OFF_SVC_HOLD);
    u32 t;

    if (req) {
        MB8(MB_OFF_SVC_REQ) = 0;
        if ((req & 3) == SVC_HEAL && !svc_task() && svc_palettes_fit()) {
            ((u32 (*)(u8))ADDR_FieldEffectStart)(SVC_FLDEFF_HEAL);
            t = svc_task();
            if (t) {
                if ((req >> 2) != 0)
                    SVC_DATA(t, 1) = req >> 2; /* the talker's party, not this one's */
                SVC_DATA(t, 2) = SVC_DATA(t, 2) + (s16)(signed char)MB8(MB_OFF_SVC_DX) * 16;
                SVC_DATA(t, 3) = SVC_DATA(t, 3) + (s16)(signed char)MB8(MB_OFF_SVC_DY) * 16;
                SVC_DATA(t, 4) = SVC_DATA(t, 4) + (s16)(signed char)MB8(MB_OFF_SVC_DX) * 16;
                SVC_DATA(t, 5) = SVC_DATA(t, 5) + (s16)(signed char)MB8(MB_OFF_SVC_DY) * 16;
            }
        } else if ((req & 3) == SVC_ABORT) {
            ((void (*)(u32))ADDR_m4aMPlayContinue)(ADDR_gMPlayInfo_BGM);
        }
    }
    MB8(MB_OFF_SVC_STATE) = svc_task() != 0;
    if (hold) {
        *(volatile u16 *)(ADDR_gMain + 0x2C) = 0; /* gMain.heldKeys */
        *(volatile u16 *)(ADDR_gMain + 0x2E) = 0; /* gMain.newKeys */
        MB8(MB_OFF_SVC_HOLD) = hold - 1;
    }
}
#elif COOP_PART == COOP_PART_TAIL
/* ----: each opponent of a trainer pair battle runs its own trainer's AI ----
 * The pair battle carries BATTLE_TYPE_BATTLE_TOWER, so BattleAI_SetupAIData (pret battle_ai_script_commands.c, reference only)
 * takes the Frontier branch and gives every opponent bad-move, viability and faint checks (0x07) plus the doubles script (0x80),
 * whatever gTrainers says. After it runs, the battler that chooses (gActiveBattler: 1 is opponent 0, 3 is opponent 1) gets the
 * aiFlags of the trainer shown in its place (MB_OFF_PB_SHOW_A/B; a lone trainer is both) plus the doubles script, as that
 * trainer would play a double battle alone. lua/lib/tweaks.lua's trainer_ai writes those aiFlags, so the setting reaches the pair
 * battle too. Wild pair battles keep the game's choice. The 8 bytes of the entry: push {r4-r7, lr}; lsl r0, #24; lsr r2, r0, #24;
 * ldr r0, [pc] (gBattleResources); r3 is written at +16 before any read. */
#ifndef GAME_NO_AI_SETUP /* a build whose AI setup is another program leaves it out */
#define TRAINER_AI_FLAGS        28   /* struct Trainer: aiFlags */
#define BATTLE_RES_AI           0x14 /* struct BattleResources: ai */
#define AI_THINKING_FLAGS       0x0C /* struct AI_ThinkingStruct: aiFlags */
#define AI_SCRIPT_DOUBLE_BATTLE 0x80
__attribute__((naked)) static void orig_ai_setup(u8 moves)
{
    (void)moves;
#ifdef GAME_ORIG_AI_SETUP /* another build's head (tools/games/<id>.mjs stubHeads: this build) */
    asm volatile(GAME_ORIG_AI_SETUP ".ltorg" : : "i"((ADDR_BattleAI_SetupAIData + 8) | 1), "i"(ADDR_gBattleResources));
#else
    asm volatile("push {r4, r5, r6, r7, lr}\n\tlsl r0, r0, #24\n\tlsr r2, r0, #24\n\tldr r0, =%c0\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg" : : "i"(ADDR_gBattleResources), "i"((ADDR_BattleAI_SetupAIData + 8) | 1));
#endif
}

void ai_setup(u8 moves)
{
    u8 b = *(volatile u8 *)ADDR_gActiveBattler;
    volatile u8 *ai;

    orig_ai_setup(moves);
    if (!PAIR_ON || MB8(MB_OFF_PB_WILD) || !(b & 1))
        return;
    ai = *(volatile u8 *volatile *)(*(volatile u32 *)ADDR_gBattleResources + BATTLE_RES_AI);
    *(volatile u32 *)(ai + AI_THINKING_FLAGS) = *(volatile u32 *)(shown_trainer((b >> 1) & 1) + TRAINER_AI_FLAGS) | AI_SCRIPT_DOUBLE_BATTLE;
}
#endif /* GAME_NO_AI_SETUP */

#define LONE_SPRITE_SIZE   0x44 /* struct Sprite: x +0x20, flags +0x3E (invisible bit 2) */
#define LONE_SPRITE_X      0x20
#define LONE_SPRITE_FLAGS  0x3E
#define LONE_INVISIBLE     4
#define LONE_CENTER_X      176
#ifndef GAME_ORIG_PIC_DRAW /* %c0 the way on, %c1 gBattleTypeFlags (this build's entries load it in their 8 bytes: its DEFS part) */
#define GAME_ORIG_PIC_DRAW "push {r4, r5, r6, r7, lr}\n\tmov r7, r9\n\tmov r6, r8\n\tpush {r6, r7}\n\tldr r3, =%c0\n\tbx r3\n\t"
#endif
__attribute__((naked)) static void orig_pic_draw_opp(void)
{
    asm volatile(GAME_ORIG_PIC_DRAW ".ltorg" : : "i"((ADDR_OpponentHandleDrawTrainerPic + 8) | 1), "i"(ADDR_gBattleTypeFlags));
}
__attribute__((naked)) static void orig_pic_draw_link(void)
{
    asm volatile(GAME_ORIG_PIC_DRAW ".ltorg" : : "i"((ADDR_LinkOpponentHandleDrawTrainerPic + 8) | 1), "i"(ADDR_gBattleTypeFlags));
}

static void lone_pic(VoidFn orig)
{
    u8 b = *(volatile u8 *)ADDR_gActiveBattler;
    volatile u8 *sp;

    orig();
    if (!PAIR_ON || MB8(MB_OFF_PB_WILD) || !MB8(MB_OFF_PB_LONE) || !(b & 1))
        return;
    sp = (volatile u8 *)(ADDR_gSprites + ((volatile u8 *)ADDR_gBattlerSpriteIds)[b] * LONE_SPRITE_SIZE);
    if (((volatile u8 *)ADDR_gBattlerPositions)[b] & 2)
        *(volatile u16 *)(sp + LONE_SPRITE_FLAGS) |= LONE_INVISIBLE;
    else
        *(volatile s16 *)(sp + LONE_SPRITE_X) = LONE_CENTER_X;
}

void pic_draw_opp(void) { lone_pic(orig_pic_draw_opp); }
void pic_draw_link(void) { lone_pic(orig_pic_draw_link); }
#endif
