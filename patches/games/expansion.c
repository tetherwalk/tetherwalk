// SPDX-License-Identifier: GPL-3.0-or-later

#ifdef GAME_ENGINE_2021 /* this build (pret 2021 layout + battle_engine): patches/games/expansion21.c */
#include "expansion21.c"
#else
/* pokeemerald-expansion family parts of patches/coop.c (Emerald plus what the engine changed): included by coop.c once per part
 * (COOP_PART_* in coop.c), built with -DCOOP_EXPANSION when the folder's record in lua/data/roms.lua says engine = "expansion".
 * Every part that is Emerald's unchanged is patches/games/emerald.c itself (included at the end); this file holds only what the
 * expansion engine changed. Struct offsets and MON_DATA ids come from lua/data/<id>/game_syms.h. */
#if COOP_PART == COOP_PART_DEFS
#ifdef GAME_NO_SHARED_PARTY
#define HOOK_SP(X, fn)
#else
#define HOOK_SP(X, fn) X(fn)
#endif
#ifdef GAME_NO_WILD_PAIR
#define HOOK_WP(X, fn)
#else
#define HOOK_WP(X, fn) X(fn)
#endif
/* a build whose data locate BattleAI_SetupFlags takes the pair battle's own AI flags (expansion_ai.c), appended last */
#ifdef ADDR_BattleAI_SetupFlags
#define HOOK_AI(X, fn) X(fn)
#else
#define HOOK_AI(X, fn)
#endif
#define GAME_HOOKS(X) \
    X(vlink_main1) X(vlink_mp_id) X(pair_enemy_level) X(pair_trainer_battle) \
    HOOK_SP(X, pool_has_no_mons) HOOK_SP(X, pool_is_multi) \
    X(show_trainer_name) X(show_trainer_class) X(show_trainer_pic) X(show_trainer_text) \
    HOOK_SP(X, pool_cant_switch) HOOK_SP(X, pool_force_switch) HOOK_SP(X, pool_party_order) \
    HOOK_SP(X, lvl_getexp) HOOK_SP(X, lvl_learn) HOOK_SP(X, lvl_stop) HOOK_SP(X, lvl_box) \
    X(turn_choose) HOOK_SP(X, show_intro_text) X(pool_partner_pal) X(link_send) X(link_recv) \
    X(gift_additem) X(gift_removeitem) X(gift_givemon) X(gift_giveegg) X(trade_talk) X(save_message) X(hm_knows) X(hm_surf) \
    HOOK_WP(X, pair_wild_battle) HOOK_WP(X, wild_gen_land) HOOK_WP(X, wild_link_master) HOOK_WP(X, wild_intro) \
    HOOK_WP(X, wild_finish) HOOK_WP(X, wild_run) HOOK_WP(X, wild_run_check) HOOK_WP(X, wild_ball_use) HOOK_WP(X, wild_ball) \
    HOOK_WP(X, catch_dex) HOOK_WP(X, catch_dexinfo) HOOK_WP(X, catch_nick) HOOK_WP(X, catch_give) HOOK_WP(X, catch_count) \
    HOOK_WP(X, ot_check) HOOK_WP(X, ball_emit) HOOK_WP(X, ball_task) \
    HOOK_SP(X, lvl_traded) HOOK_SP(X, lvl_traded_mul) HOOK_SP(X, lvl_traded_msg) X(ff_first) X(ff_next) \
    HOOK_AI(X, ai_setup)
/* What coop.c leaves out on this engine, and why:
 *  GAME_NO_WILD_FISH     the second Pokemon of a fishing encounter: the rod, Feebas and the mass outbreaks keep the 1v1 battle
 *, and so do 1.9.2's own wild doubles (BattleSetup_StartDoubleWildBattle)
 *  GAME_NO_WILD_INTRO    Emerald's wild_intro: 1.9.2 draws no trainer on top of the right opponent in the wild multi
 *                        (BattleIntroDrawTrainersOrMonsSprites is gone; its intro tasks look at BATTLE_TYPE_TRAINER, which
 *                        wild_link_master removes). This file's wild_intro (WILD_PAIR) is another hook of the same name: the
 *                        fast intro's wait in the link battle
 *  GAME_BATTLER_ARGS     the controllers and the link buffers take the battler as an argument (no gActiveBattler) and the
 *                        battle buffers sit in gBattleResources: turn_choose and the link hooks are this file's (TURN, LINK);
 *                        so are the switch checks 1.9.2 reshaped (POOL, FORCE), the levelling prologues (LVL) and the intro
 *                        text (INTRO) */
/* The experience settings (half rule, percent, level cap, traded x1.5) ride on 1.9.2's ApplyExperienceMultipliers (this file's
 * EXP part): coop.c keeps Emerald's lvl_traded, which works the amount out at Cmd_getexp's IsTradedMon call, for the vanilla games */
#define GAME_EXP_MULTIPLIERS 1
void lvl_traded(volatile u32 *amount, u8 slot, u8 fainted);
u8 lvl_traded_mul(volatile u8 *mon);
u8 lvl_traded_msg(volatile u8 *mon);
#define GAME_NO_WILD_FISH    1
#define GAME_NO_WILD_INTRO   1
#define GAME_BATTLER_ARGS    1
/* givemon is `callnative ScrCmd_createmon` in 1.9.2 (15 arguments to ScriptGiveMonParameterized): gift_givemon is the entry
 * of ScrCmd_createmon (this file's TAIL part) */
#define GAME_GIVEMON_CMD     1
void gift_givemon(void *ctx);
/* friendly fire off: 1.9.2 picks a spread move's first target inside HandleAction_UseMove (an inlined loop) and the
 * next ones through GetNextTarget at Cmd_moveend; ff_first wraps the first, ff_next is GetNextTarget's IsBattlerAlive call (TAIL) */
#define GAME_FF_TARGETS      1
void ff_first(void);
u32 ff_next(u32 battler);
#ifdef ADDR_BattleAI_SetupFlags
void ai_setup(void);
#endif
#define GAME_DUEL_TRANSITION    16
#define GAME_DUEL_PREPARE()     ((void)0)
#define GAME_CHOOSE_HALF_PREP() ((VarSetFn)ADDR_VarSet)(GAME_VAR_FRONTIER_FACILITY, GAME_FACILITY_MULTI_OR_EREADER)
#define GAME_REMAKE_WILD_MON(species, level) ((void (*)(u16, u8))ADDR_CreateWildMon)(species, level)
#define GAME_EVOLUTION_FIELD_CB ADDR_FieldCB_ReturnToFieldNoScriptCheckMusic
#define GAME_TRADE_BAG          ADDR_QuizLadyOpenBagMenu
#define GAME_LEARN_REPLACE_STATE 4
#define GAME_LEARN_STOP_STATE    5
#define GAME_PICK_IN_FIELD       0
#define GAME_WILD_SLOT3_BATTLER  3
#define GAME_WILD_RIGHT_BATTLER  3
/* 1.9.2's capture commands read gEnemyParty[gBattlerPartyIndexes[GetCatchingBattler()]] (the left opponent while it stands):
 * after a capture both opponents point at slot 0, where wild_ball leaves the caught one */
#define GAME_CATCH_INDEXES() \
    (((volatile u16 *)ADDR_gBattlerPartyIndexes)[1] = ((volatile u16 *)ADDR_gBattlerPartyIndexes)[3] = 0)
/* 1.9.2's DoStandardWildBattle takes isDouble */
#define GAME_STANDARD_WILD_BATTLE() ((void (*)(u32))ADDR_DoStandardWildBattle)(0)
/* GetMonData(MON_DATA_NICKNAME) writes 12 letters and EOS (POKEMON_NAME_LENGTH 12) */
#define GAME_NICK_BUFFER         16
/* 1.9.2's GetEvolutionTargetSpecies takes a fourth argument (the trade partner, read when not NULL) */
#define GAME_EVOLUTION_TARGET(mon) \
    ((u16 (*)(volatile void *, u8, u16, void *))ADDR_GetEvolutionTargetSpecies)(mon, 0 /* EVO_MODE_NORMAL */, 0, NULL)
/* pair_release's "releaseall; end" (vanilla points at EventScript_EndSmash, which this build does not keep apart) */
static const u8 release_script[2] = { 0x6B /* releaseall */, 0x02 /* end */ };
#define GAME_RELEASE_SCRIPT release_script
/* gBattleStruct->expGetterBattlerId is bits 3-4 of a byte in 1.9.2 (struct BattleStruct, game_syms.h): clears only them */
#define GAME_EXP_BATTLER_CLEAR() (BSTRUCT8(GAME_BS_EXP_BATTLER_BYTE) &= ~(3u << GAME_BS_EXP_BATTLER_SHIFT))
void turn_choose(u32 battler, u32 bufferId, u8 *data);
/* HasNoMonsToSwitch's 8 bytes save r8, sl and r9 in this order (Emerald's: sl, r9, r8) */
#define GAME_HAS_NO_MONS_HEAD "mov r5, r8\n\tmov r7, sl\n\tmov r6, r9\n\t"
u32 pool_cant_switch(u32 battler);
void show_intro_text(u16 id, u32 battler);
u8 pool_partner_pal(u8 slot);
void link_send(void);
void link_recv(u8 taskId);
static void start_wild_party(void);
void pair_wild_battle(u32 isDouble);
u8 wild_run_check(u32 battler);
u32 wild_ball_use(void);
void ball_emit(u32 battler, u32 bufferId, u8 caseId);

#elif COOP_PART == COOP_PART_SHOW
/* The three GetFrontier* functions start alike in this build: push; two pool loads (gSaveBlock2Ptr and the offset of
 * frontier.lvlMode); the pointer's load; and the byte's. The entry hook takes the first 8 bytes: each trampoline replays the
 * first five instructions with the pool words as constants and goes on at +10 through r2, which the next instruction
 * (movs r2, #3) overwrites. CopyFrontierTrainerText's 8 bytes have no pool load. */
__attribute__((naked)) static void orig_trainer_name(u8 *dst, u16 id)
{
    (void)dst; (void)id;
    asm volatile("push {r4, r5, r6, lr}\n\tldr r6, =%c0\n\tldr r3, =%c1\n\tldr r2, [r6]\n\tldrb r3, [r2, r3]\n\t"
                 "ldr r2, =%c2\n\tbx r2\n\t.ltorg"
                 : : "i"(ADDR_gSaveBlock2Ptr), "i"(GAME_SB2_FRONTIER_LVL_MODE), "i"((ADDR_GetFrontierTrainerName + 10) | 1));
}
__attribute__((naked)) static u8 orig_trainer_class(u16 id)
{
    (void)id;
    asm volatile("push {r4, r5, lr}\n\tldr r5, =%c0\n\tldr r3, =%c1\n\tldr r2, [r5]\n\tldrb r3, [r2, r3]\n\t"
                 "ldr r2, =%c2\n\tbx r2\n\t.ltorg"
                 : : "i"(ADDR_gSaveBlock2Ptr), "i"(GAME_SB2_FRONTIER_LVL_MODE), "i"((ADDR_GetFrontierOpponentClass + 10) | 1));
}
__attribute__((naked)) static u8 orig_trainer_pic(u16 id)
{
    (void)id;
    asm volatile("push {r4, r5, lr}\n\tldr r5, =%c0\n\tldr r3, =%c1\n\tldr r2, [r5]\n\tldrb r3, [r2, r3]\n\t"
                 "ldr r2, =%c2\n\tbx r2\n\t.ltorg"
                 : : "i"(ADDR_gSaveBlock2Ptr), "i"(GAME_SB2_FRONTIER_LVL_MODE),
                     "i"((ADDR_GetFrontierTrainerFrontSpriteId + 10) | 1));
}
__attribute__((naked)) static void orig_trainer_text(u8 which, u16 id)
{
    (void)which; (void)id;
    asm volatile("lsl r0, r0, #24\n\tlsl r1, r1, #16\n\tpush {lr}\n\tlsr r0, r0, #24\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_CopyFrontierTrainerText + 8) | 1));
}

/* The trainer shown as opponent `id` (0 or 1: the hooks pass PAIR_SLOT of the game's id), or NULL outside the pair battle:
 * gTrainers of this build (struct Trainer of GAME_TRAINER_SIZE bytes; the class, picture and name offsets are game_syms.h's) */
static volatile u8 *shown_trainer(u16 id)
{
    if (!PAIR_ON || id > 1)
        return NULL;
    return (volatile u8 *)(ADDR_gTrainers + *(volatile u16 *)(MB_ADDR + MB_OFF_PB_SHOW_A + 2 * id) * GAME_TRAINER_SIZE);
}

/* As Emerald's: in the wild pair battle the matchup screen names each wild Pokemon */
void show_trainer_name(u8 *dst, u16 id)
{
    volatile u8 *t = shown_trainer(PAIR_SLOT(id));
    u32 max = TRAINER_NAME_MAX, i;
    u8 nick[GAME_NICK_BUFFER];

    if (t == NULL) {
        orig_trainer_name(dst, id);
        return;
    }
    if (MB8(MB_OFF_PB_WILD)) {
        ((u32 (*)(volatile void *, int, u8 *))ADDR_GetMonData3)((volatile void *)(MB_ADDR + (PAIR_SLOT(id) ? MB_OFF_WILD_B : MB_OFF_WILD_A)),
                                                               GAME_MON_DATA_NICKNAME, nick);
        t = nick - GAME_TRAINER_NAME;
    }
    if ((u32)dst >= ADDR_gLinkPlayers && (u32)dst < ADDR_gLinkPlayers + 0x100)
        max = GAME_PLAYER_NAME_LENGTH;
    for (i = 0; i < max && t[GAME_TRAINER_NAME + i] != TEXT_EOS; i++)
        dst[i] = t[GAME_TRAINER_NAME + i];
    dst[i] = TEXT_EOS;
}

u8 show_trainer_class(u16 id)
{
    volatile u8 *t = shown_trainer(PAIR_SLOT(id));
    return t ? t[GAME_TRAINER_CLASS] : orig_trainer_class(id);
}

u8 show_trainer_pic(u16 id)
{
    volatile u8 *t = shown_trainer(PAIR_SLOT(id));

    if (t == NULL)
        return orig_trainer_pic(id);
    return PAIR_SLOT(id) == 1 && MB8(MB_OFF_PB_PIC_B) ? MB8(MB_OFF_PB_PIC_B) : t[GAME_TRAINER_PIC];
}

void show_trainer_text(u8 which, u16 id)
{
    u32 text;

    if (shown_trainer(PAIR_SLOT(id)) == NULL) {
        orig_trainer_text(which, id);
        return;
    }
    text = MB32(MB_OFF_PB_TEXT_A + 4 * PAIR_SLOT(id));
    if (which == GAME_FRONTIER_PLAYER_WON_TEXT && text != 0)
        ((void (*)(u8 *, const u8 *))ADDR_StringExpandPlaceholders)((u8 *)ADDR_gStringVar4, (const u8 *)text);
    else
        *(volatile u8 *)ADDR_gStringVar4 = TEXT_EOS;
}

#ifdef GAME_NO_WILD_PAIR
/* CMD_PAIR_BATTLE with PB_WILD where the wild pair is not ported yet (a build that has not ported it): the original
 * 1 against 1 with the first wild Pokemon (what CMD_WILD_BATTLE does) */
static void start_wild_party(void)
{
    move_mon((volatile u32 *)ADDR_gEnemyParty, (volatile u32 *)(MB_ADDR + MB_OFF_WILD_A));
    GAME_STANDARD_WILD_BATTLE();
}
#endif

#elif COOP_PART == COOP_PART_WILD_GEN
/* TryGenerateWildMon's 8 bytes (push; lsls r2, r2, #24; sub sp, #8; movs r3, #0): r3 must stay 0 (stored at +16), so the
 * trampoline goes on through r5, which the instruction at +8 writes */
__attribute__((naked)) static u8 orig_gen_land(u32 info, u8 area, u8 flags)
{
    (void)info; (void)area; (void)flags;
    asm volatile("push {r4, r5, r6, r7, lr}\n\tlsl r2, r2, #24\n\tsub sp, #8\n\tmov r3, #0\n\t"
                 "ldr r5, =%c0\n\tbx r5\n\t.ltorg" : : "i"((ADDR_TryGenerateWildMon + 8) | 1));
}

#elif COOP_PART == COOP_PART_WILD_PAIR
#define WG_LAND 1

/* Only the table rolls of TryGenerateWildMon pair (grass, water, cave, Rock Smash, Sweet Scent): fishing, Feebas and the
 * outbreaks create the wild Pokemon another way and keep the 1v1 battle on this engine (GAME_NO_WILD_FISH) */
static u8 wild_kind(void)
{
    return MB32(MB_OFF_WG_INFO) ? MB8(MB_OFF_WG_KIND) : 0;
}

/* Hook: BattleSetup_StartWildBattle's call of DoStandardWildBattle(FALSE). Emerald's pair_wild_battle with the land roll
 * only; the Battle Pyramid (InBattlePyramid: its encounters roll TryGenerateWildMon too) keeps the original. */
void pair_wild_battle(u32 isDouble)
{
    u32 info = MB32(MB_OFF_WG_INFO);
    u8 kind = wild_kind();

    MB32(MB_OFF_WG_INFO) = 0;
    if (!MB8(MB_OFF_WB_ENABLED) || kind != WG_LAND || ((U8Fn)ADDR_InBattlePyramid)()) {
        ((void (*)(u32))ADDR_DoStandardWildBattle)(isDouble);
        return;
    }
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((VoidFn)ADDR_FreezeObjectEvents)();
    ((VoidFn)ADDR_StopPlayerAvatar)();
    move_mon(MB_MON(MB_OFF_WILD_A), ENEMY_MON(0));
    orig_gen_land(info, MB8(MB_OFF_WG_ARG), 0); /* without Repel or Keen Eye: it always comes out */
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

/* Emerald's start_wild_party. 1.9.2's SetWildMonHeldItem gives an item to slot 0 only outside a wild double (FLAGS is 0
 * then) and skips a Pokemon that already holds one; the music is chosen before the link flags are set (as on Emerald). */
static void start_wild_party(void)
{
    u8 transition;
    u16 song;

    reset_battle_state();
    FLAGS = 0;
    ((VoidFn)ADDR_ZeroEnemyPartyMons)();
    move_mon(ENEMY_MON(0), MB_MON(MB_OFF_WILD_B));
    if (is_master())
        ((VoidFn)ADDR_SetWildMonHeldItem)();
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

/* FindLinkBattleMaster sets TRAINER (every link battle is against trainers): in the wild one it is removed */
void wild_link_master(u8 n, u8 id)
{
    ((void (*)(u8, u8))ADDR_FindLinkBattleMaster)(n, id);
    if (wild_on())
        FLAGS &= ~GAME_BT_TRAINER;
}

/* DoBattleIntro's 8 bytes save r8, fp and sl; the instruction after them saves r9 (r5 <- r8 comes ninth in the reference
 * build). Both moves are replayed: the one the original runs again at +8 copies the same register into the same one. r3 is
 * loaded from the pool before it is read, so the trampoline goes on through it. Another build's head: GAME_ORIG_INTRO in its
 * game_syms.h (tools/games/<id>.mjs stubHeads) */
#ifndef GAME_ORIG_INTRO
#define GAME_ORIG_INTRO "push {r4, r5, r6, r7, lr}\n\tmov r5, r8\n\tmov r6, r9\n\tmov lr, fp\n\tmov r7, sl\n\tldr r3, =%c0\n\tbx r3\n\t"
#endif
__attribute__((naked)) static void orig_intro(void)
{
    asm volatile(GAME_ORIG_INTRO ".ltorg" : : "i"((ADDR_DoBattleIntro + 8) | 1));
}

#define INTRO_PRINT_WILD   7  /* print the intro message: B_FAST_INTRO comes here from state 4 without waiting (7 in 1.9.2 and 1.10.0) */
/* print "Go! ..." after the state that waits for the player's left battler only: 16 in 1.9.2; a build whose DoBattleIntro has
 * other states gives its own (GAME_INTRO_PRINT_SEND, tools/games/<id>.mjs extraConsts: 15 in 1.10.0) */
#ifndef GAME_INTRO_PRINT_SEND
#define GAME_INTRO_PRINT_SEND 16
#endif
#define INTRO_PRINT_SEND  GAME_INTRO_PRINT_SEND

/* Hook: the entry of DoBattleIntro. With B_FAST_INTRO a wild battle goes from the sprites (state 4) to the intro message (7)
 * without waiting for the controllers: in a link battle the message for battler 0 then reaches the partner's receive queue
 * before the master's "done" for the sprite it drew, and the queue, which keeps the order, holds a message for a battler
 * still running (Task_HandleCopyReceivedLinkBuffersData) behind which the "done" never comes: both games wait for ever.
 * Every real link battle of 1.9.2 is a trainer one (state 5 waits), so the wild pair's two printing states wait here until
 * no controller runs, as state 6 does without the fast intro. */
void wild_intro(void)
{
    u8 state = *(volatile u8 *)(*(volatile u32 *)ADDR_gBattleStruct + GAME_BS_INTRO_STATE);

    if (wild_on() && EXEC_FLAGS && (state == INTRO_PRINT_WILD || state == INTRO_PRINT_SEND))
        return;
    orig_intro();
}

#elif COOP_PART == COOP_PART_FINISH
/* HandleEndTurn_FinishBattle's 8 bytes (push {r4-r7,lr}; mov lr, fp; mov r7, sl; mov r6, r9); r3 is written at +12 */
__attribute__((naked)) static void orig_finish(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, fp\n\tmov r7, sl\n\tmov r6, r9\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_HandleEndTurn_FinishBattle + 8) | 1));
}

/* Emerald's wild_finish with 1.9.2's BtlController_EmitEndLinkBattle(battler, bufferId, outcome). Every battle's end also
 * forgets the last table roll: one that started a 1.9.2 wild double (not hooked) would otherwise pair a later rod or outbreak. */
void wild_finish(void)
{
    u8 act = *(volatile u8 *)ADDR_gCurrentActionFuncId;
    u32 ip = (u32)SCRIPT_IP;

    MB32(MB_OFF_WG_INFO) = 0;
    if (PAIR_ON)
        *(volatile u8 *)ADDR_gLeveledUpInBattle = 0;
    if (wild_on() && is_master()) {
        if (ip == ADDR_BattleScript_LinkBattleWonOrLost)
            SCRIPT_IP = (const u8 *)(ADDR_BattleScript_PayDayMoneyAndPickUpItems + 2); /* without givepaydaymoney or pickup: Lua */
        else if (ip == ADDR_BattleScript_FrontierLinkBattleLost)
            SCRIPT_IP = (const u8 *)ADDR_BattleScript_LocalBattleLostPrintWhiteOut;
        if (act == B_ACTION_TRY_FINISH || act == B_ACTION_FINISHED) {
            if (EXEC_FLAGS)
                return;
            if (!MB8(MB_OFF_END_SENT)) {
                ((void (*)(u32, u32, u8))ADDR_BtlController_EmitEndLinkBattle)(0, 0, *(volatile u8 *)ADDR_gBattleOutcome);
                ((void (*)(u32))ADDR_MarkBattlerForControllerExec)(0);
                MB8(MB_OFF_END_SENT) = 1;
                return;
            }
        }
    }
    orig_finish();
}

#elif COOP_PART == COOP_PART_WILD_RUN
/* HandleAction_Run's 8 bytes (push {r4-r7,lr}; mov lr, r8; push {lr}; ldr r5, =gCurrentTurnActionNumber); r3 is written at +8.
 * Another build's head: GAME_ORIG_RUN in its game_syms.h (tools/games/<id>.mjs stubHeads) */
#ifndef GAME_ORIG_RUN /* %c0 gCurrentTurnActionNumber, %c1 the way on, %c2 gBattlerByTurnOrder */
#define GAME_ORIG_RUN "push {r4, r5, r6, r7, lr}\n\tmov lr, r8\n\tpush {lr}\n\tldr r5, =%c0\n\tldr r3, =%c1\n\tbx r3\n\t"
#endif
__attribute__((naked)) static void orig_run(void)
{
    asm volatile(GAME_ORIG_RUN ".ltorg"
                 : : "i"(ADDR_gCurrentTurnActionNumber), "i"((ADDR_HandleAction_Run + 8) | 1), "i"(ADDR_gBattlerByTurnOrder));
}
/* what HandleAction_Run does on a failed run before "Can't escape!" */
#define GAME_RUN_FAILED_CLEAR(b) ((void (*)(u32))ADDR_ClearVariousBattlerFlags)(b)

/* Emerald's wild_run_check with 1.9.2's IsRunningFromBattleImpossible(battler). Without the link, 1.9.2 forbids the right
 * battler of a wild double to run while the left one stands (CanBattlerEscape, "Can't escape!"): in the pair battle the right
 * battler is the partner's own Pokemon, so the double is removed too, as wild_run does. */
u8 wild_run_check(u32 battler)
{
    u32 saved = FLAGS;
    u8 r;

    if ((MB8(MB_OFF_RULES) & RULE_FLEE) && !(saved & GAME_BT_TRAINER))
        return 0;
    if (wild_on())
        FLAGS = saved & ~(GAME_BT_LINK | GAME_BT_DOUBLE);
    r = ((u8 (*)(u32))ADDR_IsRunningFromBattleImpossible)(battler);
    FLAGS = saved;
    return r;
}

#elif COOP_PART == COOP_PART_BALL_USE
/* 1.9.2's battle bag never calls ItemUseInBattle_PokeBall (a Ball is ITEM_USE_BAG_MENU: ItemUseInBattle_BagMenu asks
 * CannotUseItemsInBattle, which asks GetBallThrowableState, then spends the Ball itself), so wild_ball_use is the entry of
 * GetBallThrowableState and answers with its states. Its 8 bytes are push {lr}; movs r0, #1; bl GetBattlerAtPosition: the
 * trampoline makes the call itself and goes on after it, at +8, with the battler in r0. */
#define BALL_THROW_UNABLE_TWO_MONS      0
#define BALL_THROW_UNABLE_NO_ROOM       1
#define BALL_THROW_ABLE                 3
#define BALL_THROW_UNABLE_DISABLED_FLAG 4
__attribute__((naked)) static u32 orig_ball_state(void)
{
    asm volatile("push {lr}\n\tmov r0, #1\n\tldr r3, =%c0\n\tbl 1f\n\t"
                 "ldr r3, =%c1\n\tbx r3\n"
                 "1:\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_GetBattlerAtPosition), "i"((ADDR_GetBallThrowableState + 8) | 1));
}

/* Emerald's wild_ball_use with the game's own refusals: a challenge rule's "POKé BALLS cannot be used right now!", the "one"
 * rule's "There are two Pokémon out there!" and the thrower's "box full". In the pair wild battle it does its own checks instead
 * of the native ones, whose "two Pokemon" refusal is what the free Ball lifts and which read gBattleMons (the slave's opponents
 * are not filled in). CanThrowBall (the last-used Ball's shortcut) asks the same, so it agrees with the bag. */
u32 wild_ball_use(void)
{
    if (MB8(MB_OFF_XFLAGS) & XF_NO_CATCH) /* a challenge rule refuses this wild Pokemon (Lua) */
        return BALL_THROW_UNABLE_DISABLED_FLAG;
    if (!wild_on())
        return orig_ball_state();
    if ((MB8(MB_OFF_RULES) & RULE_ONE) && mon_hp(0) != 0 && mon_hp(3) != 0)
        return BALL_THROW_UNABLE_TWO_MONS;
    if (MB8(MB_OFF_PARTY_N_A + (MB8(MB_OFF_VL_ID) & 1)) >= PARTY_SIZE && ((U8Fn)ADDR_IsPokemonStorageFull)())
        return BALL_THROW_UNABLE_NO_ROOM;
    return BALL_THROW_ABLE;
}

#elif COOP_PART == COOP_PART_WILD_BALL
/* Cmd_handleballthrow's 8 bytes (push {r4-r7,lr}; mov lr, fp; mov r7, sl; mov r6, r9); r3 is written at +12 */
__attribute__((naked)) static void orig_ball(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, fp\n\tmov r7, sl\n\tmov r6, r9\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_handleballthrow + 8) | 1));
}

#define BATTLE_BUFFER_B(b) ((volatile u8 *)(*(volatile u32 *)ADDR_gBattleResources + GAME_BRES_BUFFER_B + (b) * CTRL_BUFFER_SIZE))

/* Emerald's wild_ball. 1.9.2's command throws at GetCatchingBattler() (the left opponent while it stands, else the right):
 * the right one chosen while the left stands is reached by marking the left absent for the command only. */
void wild_ball(void)
{
    volatile u8 *att = (volatile u8 *)ADDR_gBattlerAttacker, *absent = (volatile u8 *)ADDR_gAbsentBattlerFlags;
    u8 a = *att, who, t, saved;

    if (!wild_on() || !is_master() || EXEC_FLAGS) {
        orig_ball();
        return;
    }
    who = chooser(a);
    t = BATTLE_BUFFER_B(a)[3];
    if (t != 1 && t != 3)
        t = a ^ 1;
    if (battler_hp_zero(t))
        t ^= 2;
    MB8(MB_OFF_BALL_WHO) = who;
    *att = t ^ 1;
    saved = *absent;
    if (t == GAME_WILD_SLOT3_BATTLER)
        *absent = saved | 2; /* battler 1 */
    orig_ball();
    *absent = saved;
    if ((u32)SCRIPT_IP == ADDR_BattleScript_SuccessBallThrow) {
        if (*(volatile u8 *)ADDR_gBattlerTarget == GAME_WILD_SLOT3_BATTLER) {
            u32 tmp[POKEMON_SIZE / 4];
            move_mon(tmp, ENEMY_MON(0));
            move_mon(ENEMY_MON(0), ENEMY_MON(3));
            move_mon(ENEMY_MON(3), tmp);
            MB8(MB_OFF_CATCH_SWAP) = 1;
        }
        MB8(MB_OFF_CATCH_WHO) = who + 1;
        *att = 0;
        GAME_CATCH_INDEXES();
    } else {
        *att = a;
    }
}

#elif COOP_PART == COOP_PART_CATCH
/* The 8 bytes of each capture command's entry (the closed build's code). Cmd_trysetcaughtmondexflags loads gBattlescriptCurrInstr into
 * r6 among them and Cmd_givecaughtmon gBattleStruct into r3, which the trampoline replays: givecaughtmon goes on through r7
 * (written at +8), the others through r3. */
__attribute__((naked)) static void orig_catch_dex(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, r8\n\tldr r6, =%c0\n\tpush {lr}\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gBattlescriptCurrInstr), "i"((ADDR_Cmd_trysetcaughtmondexflags + 8) | 1));
}
__attribute__((naked)) static void orig_catch_dexinfo(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, r9\n\tmov r7, r8\n\tpush {r7, lr}\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_displaydexinfo + 8) | 1));
}
__attribute__((naked)) static void orig_catch_nick(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r6, r9\n\tmov r5, r8\n\tmov lr, fp\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_trygivecaughtmonnick + 8) | 1));
}
__attribute__((naked)) static void orig_catch_give(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, r8\n\tpush {lr}\n\tldr r3, =%c0\n\t"
                 "ldr r7, =%c1\n\tbx r7\n\t.ltorg"
                 : : "i"(ADDR_gBattleStruct), "i"((ADDR_Cmd_givecaughtmon + 8) | 1));
}
/* CalculatePlayerPartyCount's loop branches back to +6, inside the 8 bytes the hook overwrites: no trampoline can go on into
 * it, so the original is this C copy of 1.9.2's (the party walked until the first empty species) */
static u8 orig_catch_count(void)
{
    u8 n = 0;

    while (n < PARTY_SIZE && ((GetMonFn)ADDR_GetMonData3)(PARTY_MON(n), MON_DATA_SPECIES, NULL) != 0)
        n++;
    *(volatile u8 *)ADDR_gPlayerPartyCount = n;
    return n;
}

#elif COOP_PART == COOP_PART_CATCH_RUN
/* Emerald's catch_run without gActiveBattler. 1.9.2's commands read the caught one through GetCatchingBattler, whose party
 * index both opponents point at slot 0 for (the slave's gBattleMons of the opponents are not filled in: it may say either). */
static void catch_run(volatile u8 *fake, u8 kind)
{
    volatile u8 *att = (volatile u8 *)ADDR_gBattlerAttacker, *tgt = (volatile u8 *)ADDR_gBattlerTarget;
    volatile u16 *idx = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u8 sa = *att, st = *tgt, ans = LM_NONE;
    u16 i1 = idx[1], i3 = idx[3];
    const volatile u8 *saved = SCRIPT_IP, *ip;
    u32 target = (u32)(fake + 6);

    if (!MB8(MB_OFF_LM_RUN)) {
        fake[0] = 0;
        fake[1] = target;
        fake[2] = target >> 8;
        fake[3] = target >> 16;
        fake[4] = target >> 24;
        BCOMM(0) = 0;
        MB8(MB_OFF_LM_RUN) = 1;
    }
    *att = 0;
    *tgt = 1;
    idx[1] = idx[3] = 0;
    SCRIPT_IP = fake;
    ((VoidFn)(kind == LM_DEX ? ADDR_Cmd_trysetcaughtmondexflags
              : kind == LM_DEXINFO ? ADDR_Cmd_displaydexinfo : ADDR_Cmd_trygivecaughtmonnick))();
    ip = SCRIPT_IP;
    if (kind == LM_DEXINFO ? ip == fake + 1 : ip == fake + 5)
        ans = 0;
    else if (kind != LM_DEXINFO && ip == fake + 6)
        ans = 1;
    SCRIPT_IP = saved;
    *att = sa;
    *tgt = st;
    idx[1] = i1;
    idx[3] = i3;
    if (ans != LM_NONE) {
        if (kind == LM_NICK && thrower_full()) {
            ans = 0; /* the "sent to the PC" message, from the battle (catch_nick) */
            catch_box_strings();
        }
        MB8(MB_OFF_LM_RUN) = 0;
        MB8(MB_OFF_LM_ANS) = ans;
    }
}

#elif COOP_PART == COOP_PART_BALL_ANIM
/* Emerald's ball_answer and ball_choose with the battler as an argument (1.9.2's controllers take it) */
static void ball_answer(u32 battler, u16 item, u8 t)
{
    u8 d[4];

    d[0] = CTRL_ONERETURNVALUE;
    d[1] = item;
    d[2] = item >> 8;
    d[3] = t;
    ((void (*)(u32, u32, u8 *, u16))ADDR_PrepareBufferDataTransfer)(battler, BUFFER_B, d, 4);
    ((void (*)(u32))ADDR_PlayerBufferExecCompleted)(battler);
}

/* 1.9.2's Balls run from the Poke Ball (1) to the Cherish Ball (27); the Master Ball is 4 */
static void ball_choose(u32 battler)
{
    u16 item = *(volatile u16 *)ADDR_gSpecialVar_ItemId, keys;
    u8 t = MB8(MB_OFF_BALL_T);

    if (*(volatile u32 *)(ADDR_gMain + 4) != ADDR_BattleMainCB2 || (*(volatile u8 *)(ADDR_gPaletteFade + 7) & 0x80))
        return;
    if (t == 0) {
        /* the opposing party's HP: on the slave gBattleMons of the opponents is not filled in (the battle is run by the master) */
        if (item < GAME_ITEM_POKE_BALL || item > GAME_ITEM_CHERISH_BALL || (MB8(MB_OFF_RULES) & RULE_ONE)
            || mon_hp(0) == 0 || mon_hp(3) == 0) {
            ((void (*)(u32))ADDR_CompleteWhenChoseItem)(battler);
            return;
        }
        t = battler ^ 1;
        MB8(MB_OFF_BALL_T) = t;
        target_blink(t, ADDR_SpriteCB_ShowAsMoveTarget);
        return;
    }
    keys = *(volatile u16 *)(ADDR_gMain + 0x2E); /* gMain.newKeys */
    if (keys & KEY_DPAD) {
        target_blink(t, ADDR_SpriteCB_HideAsMoveTarget);
        t ^= 2;
        MB8(MB_OFF_BALL_T) = t;
        target_blink(t, ADDR_SpriteCB_ShowAsMoveTarget);
        ((void (*)(u16))ADDR_PlaySE)(GAME_SE_SELECT);
    } else if (keys & (KEY_A | KEY_B)) {
        target_blink(t, ADDR_SpriteCB_HideAsMoveTarget);
        MB8(MB_OFF_BALL_T) = 0;
        ((void (*)(u16))ADDR_PlaySE)(GAME_SE_SELECT);
        if (keys & KEY_A) {
            ball_answer(battler, item, t);
        } else {
            ((u8 (*)(u16, u16))ADDR_AddBagItem)(item, 1);
            ball_answer(battler, 0, 0);
        }
    }
}

#define CTRL_BALLTHROWANIM 13
#define B_ANIM_BALL_THROW  3

/* Each frame before the controllers run (vlink_main1). The choice: as on Emerald. The throw: Emerald hooks the player's
 * handler (ball_anim) and gives the partner's battler one (ball_anim_partner); here the command is taken from both
 * controllers before they read it and animated with 1.9.2's own handler, at the chosen opponent (the one in front of the
 * battler wild_ball sent it to), without the critical capture. Its end (Controller_WaitForBallThrow, BattleControllerComplete)
 * is each battler's own controller's. */
static void ball_controllers(void)
{
    volatile u32 *funcs = (volatile u32 *)ADDR_gBattlerControllerFuncs;
    volatile u8 *buf;
    u8 b;

    if (!wild_on())
        return;
    for (b = 0; b < 4; b += 2) {
        if (funcs[b] == ADDR_CompleteWhenChoseItem) {
            funcs[b] = (u32)ball_choose;
            continue;
        }
        buf = BATTLE_BUFFER_A(b);
        if ((funcs[b] == ADDR_PlayerBufferRunCommand || funcs[b] == ADDR_LinkPartnerBufferRunCommand) && (EXEC_FLAGS & (1u << b))
            && buf[0] == CTRL_BALLTHROWANIM) {
            MB8(MB_OFF_BALL_RIGHT) = buf[1] >> 7;
            buf[1] &= 0x7F;
            ((void (*)(u32, u32, u32, u32))ADDR_BtlController_HandleBallThrowAnim)(b, b ^ 1, B_ANIM_BALL_THROW, 0);
        }
    }
}

/* BtlController_EmitBallThrowAnim's 8 bytes (push {r4, r5, lr}; movs r5, #13; ldr r3, =gBattleResources; ldr r4, =0x1024):
 * every low register is in use at +8, so the trampoline goes on through ip */
__attribute__((naked)) static void orig_ball_emit(u32 battler, u32 bufferId, u8 caseId)
{
    (void)battler; (void)bufferId; (void)caseId;
    asm volatile("push {r4, r5, lr}\n\tmov r5, #13\n\tldr r3, =%c0\n\tldr r4, =%c1\n\tmov ip, r4\n\t"
                 "ldr r4, =%c2\n\tbx ip\n\t.ltorg"
                 : : "i"(ADDR_gBattleResources), "i"((ADDR_BtlController_EmitBallThrowAnim + 8) | 1),
                     "i"(GAME_BRES_BUFFER_B + 4 * CTRL_BUFFER_SIZE));
}

/* Emerald's ball_emit: the master adds in bit 7 who threw the Ball */
void ball_emit(u32 battler, u32 bufferId, u8 caseId)
{
    if (wild_on() && is_master() && MB8(MB_OFF_BALL_WHO))
        caseId |= 0x80;
    orig_ball_emit(battler, bufferId, caseId);
}

/* AnimTask_ThrowBall's 8 bytes (push {r4-r7,lr}; mov lr, r8; ldr r3, =gLastUsedItem; ldrh r3, [r3]); r2 is written at +8 */
__attribute__((naked)) static void orig_ball_task(u8 taskId)
{
    (void)taskId;
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, r8\n\tldr r3, =%c0\n\tldrh r3, [r3]\n\t"
                 "ldr r2, =%c1\n\tbx r2\n\t.ltorg"
                 : : "i"(ADDR_gLastUsedItem), "i"((ADDR_AnimTask_ThrowBall + 8) | 1));
}

/* Emerald's ball_task: if B threw it, the Ball leaves its Pokemon (right) */
void ball_task(u8 taskId)
{
    u8 sp;

    orig_ball_task(taskId);
    if (wild_on() && MB8(MB_OFF_BALL_RIGHT)) {
        sp = *(volatile u8 *)(ADDR_gTasks + taskId * TASK_SIZE + 8);
        *(volatile s16 *)(ADDR_gSprites + sp * SPRITE_SIZE + 0x20) = BALL_RIGHT_X;
        *(volatile s16 *)(ADDR_gSprites + sp * SPRITE_SIZE + 0x22) = BALL_RIGHT_Y;
    }
}

#elif COOP_PART == COOP_PART_POOL
/* 1.9.2 inlines IsMultiBattle into TrySwitchInPokemon (the party screen's "send out" check, which rejects the partner's
 * slots 1, 4 and 5 in a multi) and folds jumpifcantswitch's party walk into CanBattlerSwitch(battler), which U-turn, Emergency
 * Exit, Eject Button and the AI call too. Both run here with BATTLE_TYPE_MULTI masked in the pair battle: TrySwitchInPokemon
 * then lets any of the 6 out, and CanBattlerSwitch takes its plain double branch, which counts all 6 except the two on the
 * field (the shared party of 6). The flags are back before either returns. */
__attribute__((naked)) static u8 orig_try_switch_in(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r6, r9\n\tmov r5, r8\n\tmov lr, fp\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_TrySwitchInPokemon + 8) | 1));
}

u8 pool_is_multi(void)
{
    volatile u32 *flags = (volatile u32 *)ADDR_gBattleTypeFlags;
    u32 saved = *flags;
    u8 r;

    if (!PAIR_ON || TRIO_ON) /* the trio keeps the multi's refusal of displays 1, 4 and 5 (pool_party_order) */
        return orig_try_switch_in();
    *flags = saved & ~GAME_BT_MULTI;
    r = orig_try_switch_in();
    *flags = saved;
    return r;
}

/* CanBattlerSwitch's 8 bytes: the fourth is "movs r6, #1" between the two pushes; r3 is written at +10 before any read */
__attribute__((naked)) static u32 orig_can_switch(u32 battler)
{
    (void)battler;
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, r8\n\tmov r6, #1\n\tpush {lr}\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_CanBattlerSwitch + 8) | 1));
}

u32 pool_cant_switch(u32 battler)
{
    volatile u32 *flags = (volatile u32 *)ADDR_gBattleTypeFlags;
    u32 saved = *flags, r;

    if (!PAIR_ON || (battler & 1))
        return orig_can_switch(battler);
    if (TRIO_ON) /* the trio's pool (CanBattlerSwitch only counts the party) */
        return pool_has_bench(battler);
    *flags = saved & ~GAME_BT_MULTI;
    r = orig_can_switch(battler);
    *flags = saved;
    return r;
}

/* UpdatePartyToBattleOrder's 8 bytes (push {r4-r7,lr}; movs r0, #150; mov lr, r9; mov r7, r8); r3 is not read before the
 * AllocZeroed call at +14 */
__attribute__((naked)) static void orig_party_order(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r0, #150\n\tmov lr, r9\n\tmov r7, r8\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_UpdatePartyToBattleOrder + 8) | 1));
}

#elif COOP_PART == COOP_PART_FORCE
/* Cmd_forcerandomswitch's 8 bytes (push {r4-r7,lr}; mov lr, fp; mov r7, sl; mov r5, r8); r3 is written at +14. A build that
 * compiles them otherwise gives its own in game_syms.h (tools/games/<id>.mjs stubHeads), as the next three. */
#ifndef GAME_ORIG_FORCE_SWITCH
#define GAME_ORIG_FORCE_SWITCH "push {r4, r5, r6, r7, lr}\n\tmov lr, fp\n\tmov r7, sl\n\tmov r5, r8\n\tldr r3, =%c0\n\tbx r3\n\t"
#endif
__attribute__((naked)) static void orig_force_switch(void)
{
    asm volatile(GAME_ORIG_FORCE_SWITCH ".ltorg" : : "i"((ADDR_Cmd_forcerandomswitch + 8) | 1));
}

/* Entry hook of Cmd_forcerandomswitch (Roar, Whirlwind, Dragon Tail, Red Card): in a trainer battle 1.9.2 takes the target's
 * replacement from its own half of the party in the multi; in the pair battle a player-side target takes it from all 6
 * except the two on the field. The rest is the command's own success path (pokeemerald-expansion 1.9.2,
 * battle_script_commands.c): the replaced one's index, BattleScript_RoarSuccessSwitch, the forced-switch bit, the chosen
 * one and the multi's party order. 1.9.2's script has checked "jumpifroarfails" (the level rule, Suction Cups, Ingrain)
 * before the command, so there is no TryDoForceSwitchOut here. */
void pool_force_switch(void)
{
    u8 t = *(volatile u8 *)ADDR_gBattlerTarget, i;
    volatile u16 *on_field = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u32 bs = *(volatile u32 *)ADDR_gBattleStruct;

    if (!PAIR_ON || (t & 1) || !(*(volatile u32 *)ADDR_gBattleTypeFlags & GAME_BT_TRAINER)) {
        orig_force_switch();
        return;
    }
    if (!pool_has_bench(t)) {
        SCRIPT_IP = script_ptr_at(SCRIPT_IP + 1);
        return;
    }
    do
        i = (u8)(((((u32 (*)(void))ADDR_Random32)() >> 16) * PARTY_SIZE) >> 16); /* 0..5 without division (Random's 16 bits) */
    while (i == on_field[t] || i == on_field[t ^ 2] || !pool_alive(i) || !trio_pool(t, i)); /* the trio's pool */
    *(volatile u8 *)(bs + GAME_BS_BATTLER_PARTY_INDEXES + t) = (u8)on_field[t];
    SCRIPT_IP = (const u8 *)ADDR_BattleScript_RoarSuccessSwitch;
    *(volatile u8 *)(bs + GAME_BS_FORCED_SWITCH) |= 1u << t;
    *(volatile u8 *)(bs + BS_MON_TO_SWITCH_INTO + t) = i;
    ((void (*)(u32, u32, u32))ADDR_SwitchPartyOrderLinkMulti)(t, i, 0);
    ((void (*)(u32, u32, u32))ADDR_SwitchPartyOrderLinkMulti)(t ^ 2, i, 1);
}

#elif COOP_PART == COOP_PART_INTRO
#ifndef GAME_NO_SHARED_PARTY /* the intro text is the expansion's own (coop.c's orig_buffer_string and swap_player_name) */
/* Emerald's show_intro_text with 1.9.2's BufferStringBattle(stringID, battler): the battler is the argument */
void show_intro_text(u16 id, u32 battler)
{
    volatile u32 *flags = (volatile u32 *)ADDR_gBattleTypeFlags;
    u32 saved = *flags;
    u8 who = (battler >> 1) & 1;
    u8 swap = PAIR_ON && id == GAME_STRINGID_PLAYERUSEDITEM && who != (MB8(MB_OFF_VL_ID) & 1);

    if (PAIR_ON && MB8(MB_OFF_PB_LONE)
        && (id == GAME_STRINGID_INTROMSG || (id == GAME_STRINGID_INTROSENDOUT && (battler & 1))))
        *flags = saved & ~(GAME_BT_LINK | GAME_BT_MULTI | GAME_BT_TOWER_LINK_MULTI);
    if (swap)
        swap_player_name(who);
    orig_buffer_string(id, battler);
    if (swap)
        swap_player_name(who);
    *flags = saved;
}
#endif /* GAME_NO_SHARED_PARTY */

#elif COOP_PART == COOP_PART_LVL
/* The 8 bytes of each levelling command's entry (the closed build's code, the closed build' own for the last two, * GAME_ORIG_STOP and GAME_ORIG_BOX in its game_syms.h). Each trampoline goes on
 * through a register the command writes before reading it: r3 for the first two, r5 (written at +10) for
 * yesnoboxstoplearningmove, r6 for drawlvlupbox, whose 8 bytes load r4, r5 and r3 themselves. */
__attribute__((naked)) static void orig_getexp(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, fp\n\tmov r5, r8\n\tmov r7, sl\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_getexp + 8) | 1));
}
__attribute__((naked)) static void orig_learn(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, sl\n\tmov r5, r8\n\tmov lr, fp\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_yesnoboxlearnmove + 8) | 1));
}
#ifndef GAME_ORIG_STOP
#define GAME_ORIG_STOP "push {r4, r5, r6, r7, lr}\n\tmov r7, r9\n\tmov r6, r8\n\tmov lr, sl\n\tldr r5, =%c0\n\tbx r5\n\t"
#endif
__attribute__((naked)) static void orig_stop(void)
{
    asm volatile(GAME_ORIG_STOP ".ltorg" : : "i"((ADDR_Cmd_yesnoboxstoplearningmove + 8) | 1));
}
#ifndef GAME_ORIG_BOX /* %c0 gBattleScripting, %c1 gBattlescriptCurrInstr, %c2 the way on */
#define GAME_ORIG_BOX "push {r4, r5, r6, lr}\n\tldr r4, =%c0\n\tldr r5, =%c1\n\tldrb r3, [r4, #30]\n\tldr r6, =%c2\n\tbx r6\n\t"
#endif
__attribute__((naked)) static void orig_box(void)
{
    asm volatile(GAME_ORIG_BOX ".ltorg"
                 : : "i"(ADDR_gBattleScripting), "i"(ADDR_gBattlescriptCurrInstr), "i"((ADDR_Cmd_drawlvlupbox + 8) | 1));
}

#elif COOP_PART == COOP_PART_TURN
/* Hook: the one call of BtlController_EmitChooseAction(battler, action, itemId) to PrepareBufferDataTransfer(battler,
 * bufferId, data, size). data is gBattleResources->transferBuffer: the command in byte 0, the action in byte 1 (C3_OTHER as
 * on Emerald). The bl veneer spends r3, the size: this call's is always 4. */
void turn_choose(u32 battler, u32 bufferId, u8 *data)
{
    data[1] = c3_action(battler, data[1]);
    ((void (*)(u32, u32, u8 *, u32))ADDR_PrepareBufferDataTransfer)(battler, bufferId, data, 4);
}

#elif COOP_PART == COOP_PART_LINK
/* PrepareBufferDataTransferLink(battler, bufferId, size, data) takes four arguments: its entry hook is "entry3" (12 bytes,
 * push {r3} first; lua/lib/loader.lua). The 12 bytes it replaces save r4-r11 and lr; r4 is not read before +16, so the
 * trampoline goes on through r4. */
__attribute__((naked)) static void orig_link_send(u32 battler, u32 bufferId, u16 size, u8 *data)
{
    (void)battler; (void)bufferId; (void)size; (void)data;
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r5, r8\n\tmov r6, r9\n\tmov lr, fp\n\tmov r7, sl\n\tlsl r2, r2, #16\n\t"
                 "ldr r4, =%c0\n\tbx r4\n\t.ltorg" : : "i"((ADDR_PrepareBufferDataTransferLink + 12) | 1));
}

/* Everything a controller or the engine sends over the cable in the battle (bufferId 0 = command, 1 = answer, 2 = finished):
 * Emerald's link_send with the battler as an argument */
__attribute__((used)) static void link_send_body(u32 b, u32 bufferId, u16 size, u8 *data)
{
    if (PAIR_ON) {
        if (MB8(MB_OFF_VL_ID) & 1) {
            if (bufferId != 0 && !link_sync(b)) {
                if (bufferId == 2)
                    LINK_EXEC &= ~(1u << (b + 4));
                return;
            }
        } else if (bufferId == 0 && LINK_EXEC == 0) {
            bufferId |= LINK_GROUP;
        }
    }
    orig_link_send(b, bufferId, size, data);
}

/* The hook's entry: r3 (data) back from the stack, then the body with the caller's four arguments */
__attribute__((naked)) void link_send(void)
{
    asm volatile("pop {r3}\n\tpush {r4, lr}\n\tbl link_send_body\n\tpop {r4}\n\tpop {r1}\n\tbx r1");
}

/* The 8 bytes of Task_HandleCopyReceivedLinkBuffersData's entry; r3 is written at +12 before any read */
__attribute__((naked)) static void orig_link_recv(u8 taskId)
{
    (void)taskId;
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r6, r8\n\tmov r7, r9\n\tmov lr, sl\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Task_HandleCopyReceivedLinkBuffersData + 8) | 1));
}

#elif COOP_PART == COOP_PART_EXP
typedef void (*ExpMulFn)(volatile u32 *, u8, u8);

/* The stub links no libgcc: a shift-subtract division for the few amounts below */
static u32 exp_div(u32 a, u32 b)
{
    u32 q = 0, r = 0;
    int i;

    for (i = 31; i >= 0; i--) {
        r = (r << 1) | ((a >> i) & 1);
        if (r >= b) {
            r -= b;
            q |= 1u << i;
        }
    }
    return q;
}

static u8 exp_owner(volatile u8 *mon)
{
    return PAIR_ON && mon >= (volatile u8 *)(ADDR_gPlayerParty + 3 * GAME_POKEMON_SIZE);
}

u8 lvl_traded_mul(volatile u8 *mon)
{
    if (MB8(MB_OFF_XFLAGS) & XF_NO_TRADED)
        return 0;
    if (!PAIR_ON)
        return ((u8 (*)(volatile u8 *))ADDR_IsTradedMon)(mon);
    return owner_traded(mon, exp_owner(mon));
}

u8 lvl_traded_msg(volatile u8 *mon)
{
    return lvl_traded_mul(mon);
}

void lvl_traded(volatile u32 *amount, u8 slot, u8 fainted)
{
    GetMonFn get = (GetMonFn)ADDR_GetMonData3;
    volatile u8 *mon = (volatile u8 *)(ADDR_gPlayerParty + slot * GAME_POKEMON_SIZE);
    u8 owner = exp_owner(mon), sent, n0, n1, n, cap = MB8(MB_OFF_CAP), fx = MB8(MB_OFF_CAP_FX);
    u16 pct = (u16)MB16(owner ? MB_OFF_XP_B : MB_OFF_XP_A);
    u32 d, have, top;

    if (PAIR_ON && (MB8(MB_OFF_RULES) & RULE_HALF)) {
        sent = ((volatile u8 *)ADDR_gSentPokesToOpponent)[(fainted & 2) >> 1];
        n0 = participants(0, sent);
        n1 = participants(1, sent);
        n = owner ? n1 : n0;
        if (((sent >> slot) & 1) && n) {
            d = *amount;
            if (n0 && n1)
                d >>= 1;
            d = exp_div(d, n);
            *amount = d ? d : 1;
        }
    }
    ((ExpMulFn)ADDR_ApplyExperienceMultipliers)(amount, slot, fainted);
    d = *amount;
    if (pct)
        d = exp_div(d * pct, 100);
    if (cap && fx == CAP_FX_HARD) {
        have = get(mon, GAME_MON_DATA_EXP, NULL);
        top = ((volatile u32 *)ADDR_gExperienceTables)[((volatile u8 *)ADDR_gSpeciesInfo)
            [(u16)get(mon, MON_DATA_SPECIES, NULL) * GAME_INFO_ROW + GAME_INFO_GROWTH] * 101 + cap];
        if (have + d > top)
            d = top > have ? top - have : 0;
    } else if (cap && get(mon, MON_DATA_LEVEL, NULL) >= cap)
        d >>= fx + 1;
    *amount = d;
}

#elif COOP_PART == COOP_PART_TAIL
/* givemon's callnative (1.9.2's ScrCmd_createmon: side, slot, species and level, a flags word, then one halfword per flag set,
 * the held item first). Its 8 bytes are push {r4-r7, lr}; mov lr, fp; mov r5, r8; mov r7, sl; r3 is written at +10 before any
 * read. The arguments are read before the call (it moves the script pointer, ctx + 8); a Pokemon given to the player (side 0)
 * is noted as Emerald's ScriptGiveMon call is (gSpecialVar_Result: MON_GIVEN_TO_PARTY, MON_GIVEN_TO_PC or MON_CANT_GIVE). */
__attribute__((naked)) static void orig_createmon(void *ctx)
{
    (void)ctx;
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, fp\n\tmov r5, r8\n\tmov r7, sl\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_ScrCmd_createmon + 8) | 1));
}

void gift_givemon(void *ctx)
{
    const u8 *p = *(const u8 *volatile *)((u8 *)ctx + 8);
    u16 (*var_get)(u16) = (u16 (*)(u16))ADDR_VarGet;
    u8 side = p[0];
    u16 species = var_get(p[2] | p[3] << 8);
    u8 level = (u8)var_get(p[4] | p[5] << 8);
    u16 item = (p[6] & 1) ? var_get(p[10] | p[11] << 8) : 0;

    orig_createmon(ctx);
    if (side == 0 && *(volatile u16 *)ADDR_gSpecialVar_Result != MON_CANT_GIVE)
        gift_note(GIFT_MON, species, item, level);
}

/* Friendly fire off (RULE_NO_FF), as Emerald's ff_first and ff_next: in a pair battle a battler of the pair's side never targets
 * its partner with a move that hits the foes and the ally (Earthquake, Surf, Explosion: MOVE_TARGET_FOES_AND_ALLY); the
 * opponents' spread moves keep hitting their own ally. */
#define FF_FOES_AND_ALLY 0x20 /* MOVE_TARGET_FOES_AND_ALLY */
static u8 ff_partner(u32 t)
{
    u8 att = *(volatile u8 *)ADDR_gBattlerAttacker;

    return (MB8(MB_OFF_RULES) & RULE_NO_FF) && PAIR_ON && !(att & 1) && t == (att ^ 2u);
}

/* HandleAction_UseMove's 8 bytes (push {r4-r7, lr}; mov r7, sl; mov r6, r9; mov r5, r8); r3 is written at +10 before any read
 * (another build's head: GAME_ORIG_USE_MOVE in its game_syms.h, tools/games/<id>.mjs stubHeads) */
#ifndef GAME_ORIG_USE_MOVE
#define GAME_ORIG_USE_MOVE "push {r4, r5, r6, r7, lr}\n\tmov r7, sl\n\tmov r6, r9\n\tmov r5, r8\n\tldr r3, =%c0\n\tbx r3\n\t"
#endif
__attribute__((naked)) static void orig_use_move(void)
{
    asm volatile(GAME_ORIG_USE_MOVE ".ltorg" : : "i"((ADDR_HandleAction_UseMove + 8) | 1));
}

/* Hook: the entry of HandleAction_UseMove. Its loop for a spread move takes the first living battler other than the attacker,
 * which for the pair's right battler (2) is its partner (0): the target becomes the first living opponent instead, as
 * Emerald's selectfirstvalidtarget with the skip does. With no living opponent the game's choice stands. */
void ff_first(void)
{
    u8 att, i, n = *(volatile u8 *)ADDR_gBattlersCount;
    u32 (*alive)(u32) = (u32 (*)(u32))ADDR_IsBattlerAlive;

    orig_use_move();
    att = *(volatile u8 *)ADDR_gBattlerAttacker;
    if (!(FLAGS & GAME_BT_DOUBLE) || !ff_partner(*(volatile u8 *)ADDR_gBattlerTarget)
        || ((u32 (*)(u32, u32))ADDR_GetBattlerMoveTargetType)(att, *(volatile u16 *)ADDR_gCurrentMove) != FF_FOES_AND_ALLY)
        return;
    for (i = 0; i < n; i++)
        if (i != att && !ff_partner(i) && alive(i)) {
            *(volatile u8 *)ADDR_gBattlerTarget = i;
            return;
        }
}

/* Hook: GetNextTarget's IsBattlerAlive call (Cmd_moveend's next target of a spread move): the partner counts as not there */
u32 ff_next(u32 battler)
{
    return ff_partner(battler) ? 0 : ((u32 (*)(u32))ADDR_IsBattlerAlive)(battler);
}

#ifdef ADDR_BattleAI_SetupFlags
#include "expansion_ai.c"
#endif

#else
#include "emerald.c"
#endif
#endif /* GAME_ENGINE_2021 */
