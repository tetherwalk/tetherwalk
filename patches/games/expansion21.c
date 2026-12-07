// SPDX-License-Identifier: GPL-3.0-or-later

/* The 2021-layout family parts of patches/coop.c: included by patches/games/expansion.c when the ROM's game_syms.h sets
 * GAME_ENGINE_2021 (the hack tool stubGuards). This build is pret's 2021 layout plus RHH's battle_engine, so the
 * controllers and link buffers keep gActiveBattler and the buffers keep their Emerald places: every part except the DEFS, SHOW,
 * POOL, FORCE, LVL, WILD_GEN, WILD_PAIR, FINISH and WILD_RUN ones is Emerald's own (patches/games/emerald.c); SHOW is the expansion's
 * (patches/games/expansion.c). This file holds the DEFS part (the hooks the stub installs on this game, in header order), the shared
 * party's own parts, whose trampolines replay this build's entries, and the wild pair's (Emerald's bodies behind this build's
 * entries), the throw's and the catch's (Emerald's bodies, this build's heads from game_syms.h). */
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
#ifdef GAME_NO_LINK_BATTLE
#define HOOK_LB(X, fn)
#else
#define HOOK_LB(X, fn) X(fn)
#endif
#define HOOK_TS(X, fn) X(fn)
/* the shared party's parts are this file's (this build's entries are compiled otherwise than Emerald's). the pair
 * battle's AI per opponent is Emerald's ai_setup (this build keeps Emerald's AI struct offsets and gTrainers' aiFlags at +28; the word holds
 * this build's own flag meanings, given as the trainer has them; its entry head is GAME_ORIG_AI_SETUP in game_syms.h). this build works its EXP out inline in Cmd_getexp (no IsTradedMon or
 * ApplyExperienceMultipliers call to hook), so the EXP settings ride on the one MonGainEVs call both its give paths reach (er_exp,
 * the EXP part below; coop.c includes it where GAME_EXP_MULTIPLIERS) */
#define GAME_POOL_PARTS          1
#define GAME_EXP_MULTIPLIERS     1
/* HasNoMonsToSwitch's 8 bytes: push {r4-r7, lr}; mov r6, r8; mov r7, r9; mov lr, sl */
#define GAME_HAS_NO_MONS_HEAD    "mov r6, r8\n\tmov r7, r9\n\tmov lr, sl\n\t"
/* this build's party Pokemon is the flat 76-byte struct: species u16 at +16, isEgg byte 21 bit 7, hp u16 at +62 */
#define GAME_MON_LIVE(m) \
    (*(volatile u16 *)((m) + 16) != 0 && !((m)[21] & 0x80) && *(volatile u16 *)((m) + 62) != 0)
/* gBattleStruct->expGetterBattlerId is a plain byte here */
#define GAME_EXP_BATTLER_CLEAR() (BSTRUCT8(GAME_BS_EXP_BATTLER_BYTE) = 0)
/* the two DrawTrainerPic entries: push {r4-r7, lr}; mov lr, r9; mov r7, r8; ldr r4, =gBattleTypeFlags (r3 is written before any read) */
#define GAME_ORIG_PIC_DRAW "push {r4, r5, r6, r7, lr}\n\tmov lr, r9\n\tmov r7, r8\n\tldr r4, =%c1\n\tldr r3, =%c0\n\tbx r3\n\t"
/* The pair battle's opponent ids (A and A + 1; the SHOW part maps them back to 0 and 1): this build's trainer slides (ShouldDoTrainerSlide)
 * know one trainer, its test entry with id 0, so with Emerald's 0 the master printed STRINGID_TRAINERSLIDE when the first opponent
 * fainted and the slave, which never ran the check, expanded its stale gBattleStruct->trainerSlideMsg: a pointer into the BIOS
 * with no EOS, whose copy ran over EWRAM's battle state and restarted the game */
#define GAME_PAIR_ID             2
/* what GetMonData(MON_DATA_NICKNAME) writes: this build's 12 letters and EOS (the SHOW part's wild names) */
#define GAME_NICK_BUFFER         16
#define GAME_HOOKS(X) \
    X(vlink_main1) X(vlink_mp_id) X(pair_enemy_level) X(pair_trainer_battle) \
    HOOK_SP(X, pool_has_no_mons) HOOK_SP(X, pool_is_multi) \
    HOOK_TS(X, show_trainer_name) HOOK_TS(X, show_trainer_class) HOOK_TS(X, show_trainer_pic) HOOK_TS(X, show_trainer_text) \
    HOOK_SP(X, pool_cant_switch) HOOK_SP(X, pool_force_switch) HOOK_SP(X, pool_party_order) \
    HOOK_SP(X, lvl_getexp) HOOK_SP(X, lvl_learn) HOOK_SP(X, lvl_stop) HOOK_SP(X, lvl_box) HOOK_LB(X, turn_choose) \
    HOOK_SP(X, show_intro_text) HOOK_SP(X, pool_partner_pal) \
    HOOK_WP(X, pair_wild_battle) HOOK_WP(X, wild_gen_land) HOOK_WP(X, wild_link_master) HOOK_WP(X, wild_finish) \
    HOOK_WP(X, wild_run) HOOK_WP(X, ot_check) HOOK_WP(X, wild_intro) \
    HOOK_WP(X, wild_ball_use) HOOK_WP(X, wild_ball) \
    HOOK_WP(X, catch_dex) HOOK_WP(X, catch_dexinfo) HOOK_WP(X, catch_nick) HOOK_WP(X, catch_give) HOOK_WP(X, catch_count) \
    HOOK_WP(X, ball_emit) HOOK_WP(X, ball_anim) HOOK_WP(X, ball_anim_partner) HOOK_WP(X, ball_task) \
    HOOK_WP(X, ball_take) HOOK_WP(X, ball_back) \
    HOOK_LB(X, link_send) HOOK_LB(X, link_recv) \
    X(gift_additem) X(gift_removeitem) X(gift_givemon) X(gift_giveegg) X(trade_talk) X(save_message) \
    X(ff_first) X(ff_next) X(hm_knows) X(hm_surf) \
    HOOK_SP(X, pic_draw_opp) HOOK_SP(X, pic_draw_link) HOOK_SP(X, er_exp) HOOK_SP(X, ai_setup) X(ff_targets) X(gift_custom)
#define GAME_DUEL_TRANSITION    16
/* The duel's opponent id is the one this build's Cable Club sets before CB2_InitBattle (TRAINER_LINK_OPPONENT, this build src/cable_club.c), not
 * the 0 start_duel writes: with 0 the same test entry of this build's trainer slides matched (see GAME_PAIR_ID), the master printed
 * STRINGID_TRAINERSLIDE when B's first mon fainted, and the slave, which never ran ShouldDoTrainerSlide, expanded its NULL
 * gBattleStruct->trainerSlideMsg: the copy ran from the BIOS over gBattleScripting, the next text printer got font 152 and B's game
 * jumped to 0 */
#define GAME_TRAINER_LINK_OPPONENT 2048
#define GAME_DUEL_PREPARE()     (*(volatile u16 *)ADDR_gTrainerBattleOpponent_A = GAME_TRAINER_LINK_OPPONENT)
#define GAME_CHOOSE_HALF_PREP() ((VarSetFn)ADDR_VarSet)(GAME_VAR_FRONTIER_FACILITY, GAME_FACILITY_MULTI_OR_EREADER)
/* this build's CreateWildMon takes a third argument; 0 keeps the species and level it is given */
#define GAME_REMAKE_WILD_MON(species, level) ((void (*)(u16, u8, u8))ADDR_CreateWildMon)(species, level, 0)
#define GAME_EVOLUTION_FIELD_CB ADDR_FieldCB_ReturnToFieldNoScriptCheckMusic
#define GAME_TRADE_BAG          ADDR_QuizLadyOpenBagMenu
#define GAME_LEARN_REPLACE_STATE 4
#define GAME_LEARN_STOP_STATE    5
#define GAME_PICK_IN_FIELD       0
#define GAME_WILD_SLOT3_BATTLER  3
#define GAME_WILD_RIGHT_BATTLER  3
/* this build's catch commands read gEnemyParty[gBattlerPartyIndexes[GetCatchingBattler()]]: wild_ball moved the caught one to slot 0 */
#define GAME_CATCH_INDEXES() \
    (((volatile u16 *)ADDR_gBattlerPartyIndexes)[1] = ((volatile u16 *)ADDR_gBattlerPartyIndexes)[3] = 0)
/* this build's GetEvolutionTargetSpecies takes a fourth halfword like 1.9.2's (the 2021 build has three): pass 0 */
#define GAME_EVOLUTION_TARGET(mon) \
    ((u16 (*)(volatile void *, u8, u16, u16))ADDR_GetEvolutionTargetSpecies)(mon, 0 /* EVO_MODE_NORMAL */, 0, 0)
/* pair_release's "releaseall; end" (vanilla points at EventScript_EndSmash, which this build does not keep apart) */
static const u8 release_script[2] = { 0x6B /* releaseall */, 0x02 /* end */ };
#define GAME_RELEASE_SCRIPT release_script
u8 pool_partner_pal(u8 slot);
void er_exp(volatile u8 *mon, u16 species);
u32 ff_targets(u32 move, u32 battler);
u8 gift_custom(u16 species, u8 level, u16 item, u32 r3_lost, u8 nature, u8 ability, u8 *evs, u8 *ivs, u16 *moves, u8 shiny, u32 ball);
void ai_setup(u8 moves);
void pic_draw_opp(void);
void pic_draw_link(void);
static void start_wild_party(void);
#define GAME_STANDARD_WILD_BATTLE() ((void (*)(u32))ADDR_DoStandardWildBattle)(0)
/* , the wild pair. Only TryGenerateWildMon's table roll pairs: fishing, Feebas and the
 * mass outbreaks keep the game's 1v1 battle, as on the expansion. this build's intro draws in DoBattleIntro's states and looks at
 * BATTLE_TYPE_TRAINER (which wild_link_master removes), so Emerald's wild_intro (on BattleIntroDrawTrainersOrMonsSprites) has
 * nothing to hide; this file's wild_intro is the expansion's, on DoBattleIntro (WILD_PAIR part). */
#define GAME_NO_WILD_FISH        1
#define GAME_NO_WILD_INTRO       1
/* , the throw and the catch. this build's battle action menu has no BAG: its only throw is the
 * R shortcut (a Poke Ball, B_ACTION_THROW_BALL: HandleAction_ThrowBall spends gLastThrownBall), asked through CanThrowBall, which
 * wild_ball_use answers (BALL_USE part). In the wild this build's Cmd_handleballthrow always catches and gives the Ball back (AddBagItem
 * after the catch), so in the pair no throw changes a bag: ball_take skips the shortcut's spending and ball_back the give-back.
 * Emerald's wild_ball, catch and animation bodies run behind this build's heads (game_syms.h). */
#define GAME_BALL_USE_STATE      1
#define GAME_CATCH_ABSENT_LEFT   1
#define GAME_CATCH_RUN_INDEXES   1
#define GAME_BALL_CASE_IN_BUFFER 1
#define GAME_ORIG_BALL() \
    asm volatile(GAME_ORIG_BALL_HEAD ".ltorg" : : "i"((ADDR_Cmd_handleballthrow + 8) | 1))
#define GAME_ORIG_CATCH_DEX() \
    asm volatile(GAME_ORIG_CATCH_DEX_HEAD ".ltorg" : : "i"((ADDR_Cmd_trysetcaughtmondexflags + 8) | 1), "i"(ADDR_GetBattlerAtPosition))
u8 wild_ball_use(void);
u8 ball_take(u16 item, u16 count);
u8 ball_back(u16 item, u16 count);
#define GAME_WILD_RUN_PART       1
#define GAME_MON_HP_AT           62
/* the shiny state is a stored field (isShiny, 2 bits at bits 26-27 of the word at +20: lua/lib/mon.lua), not personality ^ otId */
#define GAME_MON_IS_SHINY(m)     ((((volatile u32 *)(m))[5] >> 26) & 3)
#elif COOP_PART == COOP_PART_SHOW
#undef GAME_ENGINE_2021
#include "expansion.c"
#define GAME_ENGINE_2021 1
#elif COOP_PART == COOP_PART_POOL
/* this build's TrySwitchInPokemon (the party screen's "send out" check) inlines IsMultiBattle, so the hook is its entry and the call runs
 * with BATTLE_TYPE_MULTI masked in the pair battle, as on the expansion: any of the 6 may come in. Its 8 bytes: push {r4-r7, lr};
 * mov lr, fp; mov r7, sl; mov r6, r9 (r3 is written before any read). */
__attribute__((naked)) static u8 orig_try_switch_in(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, fp\n\tmov r7, sl\n\tmov r6, r9\n\t"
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

/* this build's Cmd_jumpifcantswitch checks CanBattlerEscape and then calls CanBattlerSwitch(battler), whose plain branch (BATTLE_TYPE_MULTI
 * masked) counts all 6 except the two on the field: the command runs with the flag masked for a player-side battler. Its 8 bytes:
 * movs r0, #127; push {r4, r5, lr}; ldr r4, =gBattlescriptCurrInstr; ldr r3, [r4] (r2 is written before any read). */
__attribute__((naked)) static void orig_cant_switch(void)
{
    asm volatile("mov r0, #127\n\tpush {r4, r5, lr}\n\tldr r4, =%c0\n\tldr r3, [r4]\n\t"
                 "ldr r2, =%c1\n\tbx r2\n\t.ltorg" : : "i"(ADDR_gBattlescriptCurrInstr), "i"((ADDR_Cmd_jumpifcantswitch + 8) | 1));
}

void pool_cant_switch(void)
{
    volatile u32 *flags = (volatile u32 *)ADDR_gBattleTypeFlags;
    u32 saved = *flags;
    u8 b = PAIR_ON ? ((u8 (*)(u8))ADDR_GetBattlerForBattleScript)(SCRIPT_IP[1] & ~GAME_SWITCH_IGNORE_ESCAPE_PREVENTION) : 1;

    if (b & 1) {
        orig_cant_switch();
        return;
    }
    if (TRIO_ON && !pool_has_bench(b)) { /* the trio's pool; with one there, the native checks on all 6 say the same */
        SCRIPT_IP = script_ptr_at(SCRIPT_IP + 2);
        return;
    }
    *flags = saved & ~GAME_BT_MULTI;
    orig_cant_switch();
    *flags = saved;
}

/* UpdatePartyToBattleOrder's 8 bytes: push {r4-r7, lr}; movs r0, #228; mov lr, r9; mov r7, r8 (r3 is written before any read) */
__attribute__((naked)) static void orig_party_order(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r0, #228\n\tmov lr, r9\n\tmov r7, r8\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_UpdatePartyToBattleOrder + 8) | 1));
}

#elif COOP_PART == COOP_PART_FORCE
/* Cmd_forcerandomswitch's 8 bytes: push {r4-r7, lr}; mov lr, fp; mov r7, sl; mov r6, r9 (r3 is written before any read) */
__attribute__((naked)) static void orig_force_switch(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, fp\n\tmov r7, sl\n\tmov r6, r9\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_forcerandomswitch + 8) | 1));
}

void pool_force_switch(void)
{
    const volatile u8 *ip = SCRIPT_IP;
    volatile u8 *att = (volatile u8 *)ADDR_gBattlerAttacker, *tgt = (volatile u8 *)ADDR_gBattlerTarget;
    u8 t = ip[5] == 1 ? *att : *tgt, i;
    volatile u16 *on_field = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u32 bs = *(volatile u32 *)ADDR_gBattleStruct;

    if (!PAIR_ON || (t & 1) || !(*(volatile u32 *)ADDR_gBattleTypeFlags & GAME_BT_TRAINER)) {
        orig_force_switch();
        return;
    }
    if (ip[5] == 1) {
        *att = *tgt;
        *tgt = t;
    }
    if (!pool_has_bench(t)) {
        SCRIPT_IP = script_ptr_at(ip + 1);
        return;
    }
    *(volatile u8 *)(bs + GAME_BS_BATTLER_PARTY_INDEXES + t) = (u8)on_field[t];
    SCRIPT_IP = (const u8 *)ADDR_BattleScript_RoarSuccessSwitch;
    do
        i = (u8)((((U16Fn)ADDR_Random)() * PARTY_SIZE) >> 16); /* 0..5 without division (Random gives 16 bits) */
    while (i == on_field[t] || i == on_field[t ^ 2] || !pool_alive(i) || !trio_pool(t, i)); /* the trio's pool */
    *(volatile u8 *)(bs + BS_MON_TO_SWITCH_INTO + t) = i;
    ((void (*)(u8, u8, u8))ADDR_SwitchPartyOrderLinkMulti)(t, i, 0);
    ((void (*)(u8, u8, u8))ADDR_SwitchPartyOrderLinkMulti)(t ^ 2, i, 1);
}

#elif COOP_PART == COOP_PART_LVL
/* The 8 bytes of each levelling command's entry as this build compiles them. Each trampoline goes on through a register the command writes
 * before reading it: r3, or r2 for drawlvlupbox, whose 8 bytes load r3 themselves. */
__attribute__((naked)) static void orig_getexp(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r6, r9\n\tmov lr, fp\n\tmov r7, sl\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_getexp + 8) | 1));
}
__attribute__((naked)) static void orig_learn(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, r9\n\tmov r7, r8\n\tmov r2, #0\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_yesnoboxlearnmove + 8) | 1));
}
__attribute__((naked)) static void orig_stop(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, r8\n\tmov r5, #36\n\tpush {lr}\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_yesnoboxstoplearningmove + 8) | 1));
}
/* movs r3, #35 (drawlvlupboxState); push {r4, lr}; ldr r4, =gBattleScripting; ldrb r3, [r4, r3] */
__attribute__((naked)) static void orig_box(void)
{
    asm volatile("mov r3, #35\n\tpush {r4, lr}\n\tldr r4, =%c0\n\tldrb r3, [r4, r3]\n\t"
                 "ldr r2, =%c1\n\tbx r2\n\t.ltorg" : : "i"(ADDR_gBattleScripting), "i"((ADDR_Cmd_drawlvlupbox + 8) | 1));
}

#elif COOP_PART == COOP_PART_WILD_GEN
/* TryGenerateWildMon's 8 bytes: push {r4-r7, lr}; mov lr, r9; mov r7, r8; push {r7, lr} (r3 is written at +12 before any read) */
__attribute__((naked)) static u8 orig_gen_land(u32 info, u8 area, u8 flags)
{
    (void)info; (void)area; (void)flags;
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, r9\n\tmov r7, r8\n\tpush {r7, lr}\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_TryGenerateWildMon + 8) | 1));
}

#elif COOP_PART == COOP_PART_WILD_PAIR
#define WG_LAND 1

static u8 wild_kind(void)
{
    return MB32(MB_OFF_WG_INFO) ? MB8(MB_OFF_WG_KIND) : 0;
}

/* Hook: BattleSetup_StartWildBattle's call of DoStandardWildBattle(FALSE). Emerald's pair_wild_battle with the land roll only (the
 * expansion's); the Battle Pyramid (InBattlePyramid: its encounters roll TryGenerateWildMon too) keeps the original. */
void pair_wild_battle(void)
{
    u32 info = MB32(MB_OFF_WG_INFO);
    u8 kind = wild_kind();

    MB32(MB_OFF_WG_INFO) = 0;
    if (!MB8(MB_OFF_WB_ENABLED) || kind != WG_LAND || ((U8Fn)ADDR_InBattlePyramid)()) {
        GAME_STANDARD_WILD_BATTLE();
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

/* Emerald's start_wild_party: opponent 1 = WILD_A (slot 0), opponent 3 = WILD_B (slot 3); the master gives each the item it holds
 * (SetWildMonHeldItem looks at slot 0 only, and the link skips it) */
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

/* DoBattleIntro's 8 bytes (GAME_ORIG_INTRO, the hack tool stubHeads: push {r4-r7, lr}; mov lr, fp; mov r7, sl;
 * mov r6, r9); r3 is written at +12 before any read */
__attribute__((naked)) static void orig_intro(void)
{
    asm volatile(GAME_ORIG_INTRO ".ltorg" : : "i"((ADDR_DoBattleIntro + 8) | 1));
}

/* The expansion's wild_intro (patches/games/expansion.c), on this build's DoBattleIntro: this build's fast intro goes from the sprites (state 4)
 * to the intro message (7) without waiting for the controllers, so in the link battle the message for battler 0 reaches the
 * partner's receive queue before the master's "done" for the sprite it drew, and both games wait for ever (the master
 * stood in state 8 with all four exec bits set and every controller idle). The two printing states wait until no controller runs. */
void wild_intro(void)
{
    u8 state = *(volatile u8 *)(*(volatile u32 *)ADDR_gBattleStruct + GAME_BS_INTRO_STATE);

    if (wild_on() && EXEC_FLAGS && (state == 7 /* print the intro message */ || state == GAME_INTRO_PRINT_SEND))
        return;
    orig_intro();
}

#elif COOP_PART == COOP_PART_FINISH
/* HandleEndTurn_FinishBattle's 8 bytes (the expansion's: push {r4-r7, lr}; mov lr, fp; mov r7, sl; mov r6, r9); r3 is written at +12 */
__attribute__((naked)) static void orig_finish(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, fp\n\tmov r7, sl\n\tmov r6, r9\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_HandleEndTurn_FinishBattle + 8) | 1));
}

/* Emerald's wild_finish (this build keeps gActiveBattler and the two-argument BtlController_EmitEndLinkBattle). Every battle's end also forgets
 * the last table roll, as on the expansion: one whose battle did not pair (Repel let it through to a 1v1) would pair a later one. */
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

#elif COOP_PART == COOP_PART_WILD_RUN
/* HandleAction_Run's 8 bytes: push {r4-r7, lr}; mov lr, r9; mov r7, r8; push {r7, lr} (r3 is written at +10 before any read) */
__attribute__((naked)) static void orig_run(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov lr, r9\n\tmov r7, r8\n\tpush {r7, lr}\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_HandleAction_Run + 8) | 1));
}
/* what HandleAction_Run's failed branch clears before "Can't escape!" (this build inlines ClearFuryCutterDestinyBondGrudge): the fury cutter
 * counter, Destiny Bond and Grudge, read from that branch by the hack tool (gDisableStructs, DISABLE_*, RUN_STATUS*_KEEP) */
static void run_failed_clear(u8 b)
{
    *(volatile u8 *)(ADDR_gDisableStructs + b * GAME_DISABLE_BYTES + GAME_DISABLE_FURY_CUTTER) = 0;
    *(volatile u32 *)(ADDR_gBattleMons + b * GAME_BM_BYTES + GAME_BM_STATUS2) &= GAME_RUN_STATUS2_KEEP;
    ((volatile u32 *)ADDR_gStatuses3)[b] &= GAME_RUN_STATUS3_KEEP;
}
#define GAME_RUN_FAILED_CLEAR(b) run_failed_clear(b)

#elif COOP_PART == COOP_PART_BALL_USE
/* CanThrowBall's 8 bytes: push {lr}; movs r0, #1; bl GetBattlerAtPosition (the trampoline makes the call itself) */
__attribute__((naked)) static u8 orig_ball_state(void)
{
    asm volatile(GAME_ORIG_BALL_STATE ".ltorg" : : "i"((ADDR_CanThrowBall + 8) | 1), "i"(ADDR_GetBattlerAtPosition));
}

/* CanThrowBall's answers: 0 throws, 1 is "There are two Pokemon out there!", 2 "box full" */
#define BALL_STATE_ABLE     0
#define BALL_STATE_TWO_MONS 1
#define BALL_STATE_NO_ROOM  2

/* Emerald's wild_ball_use as CanThrowBall's answer, asked by the R shortcut (and by the action prompt, which shows the shortcut
 * when it would throw): the challenge rule's and the "one" rule's refusals and the thrower's "box full" (their party outside the
 * battle, their own PC) leave the R press without effect, as the native refusals do. The native checks read gBattleMons, which
 * the slave's opponents do not fill in. */
u8 wild_ball_use(void)
{
    if (MB8(MB_OFF_XFLAGS) & XF_NO_CATCH) /* a challenge rule refuses this wild Pokemon (Lua) */
        return BALL_STATE_TWO_MONS;
    if (!wild_on())
        return orig_ball_state();
    if ((MB8(MB_OFF_RULES) & RULE_ONE) && mon_hp(0) != 0 && mon_hp(3) != 0)
        return BALL_STATE_TWO_MONS;
    if (MB8(MB_OFF_PARTY_N_A + (MB8(MB_OFF_VL_ID) & 1)) >= PARTY_SIZE && ((U8Fn)ADDR_IsPokemonStorageFull)())
        return BALL_STATE_NO_ROOM;
    return BALL_STATE_ABLE;
}

/* HandleAction_ThrowBall's RemoveBagItem (the R shortcut): on the master in the pair the Ball is not spent, and it is always a
 * Poke Ball, the shortcut's own (the slave's shortcut set its own gLastThrownBall, which the master does not see) */
u8 ball_take(u16 item, u16 count)
{
    if (wild_on() && is_master()) {
        *(volatile u16 *)ADDR_gLastUsedItem = GAME_ITEM_POKE_BALL;
        *(volatile u16 *)ADDR_gLastThrownBall = GAME_ITEM_POKE_BALL;
        return 1;
    }
    return ((u8 (*)(u16, u16))ADDR_RemoveBagItem)(item, count);
}

/* Cmd_handleballthrow's AddBagItem after the catch (this build gives the Ball back): nothing was spent in the pair */
u8 ball_back(u16 item, u16 count)
{
    if (wild_on() && is_master())
        return 1;
    return ((u8 (*)(u16, u16))ADDR_AddBagItem)(item, count);
}

#elif COOP_PART == COOP_PART_CATCH
/* this build's catch commands' 8 bytes (game_syms.h): displaydexinfo's and trygivecaughtmonnick's go on through r3, givecaughtmon's
 * makes GetBattlerAtPosition's call itself */
__attribute__((naked)) static void orig_catch_dexinfo(void)
{
    asm volatile(GAME_ORIG_CATCH_DEXINFO_HEAD ".ltorg" : : "i"((ADDR_Cmd_displaydexinfo + 8) | 1));
}
__attribute__((naked)) static void orig_catch_nick(void)
{
    asm volatile(GAME_ORIG_CATCH_NICK_HEAD ".ltorg" : : "i"((ADDR_Cmd_trygivecaughtmonnick + 8) | 1));
}
__attribute__((naked)) static void orig_catch_give(void)
{
    asm volatile(GAME_ORIG_CATCH_GIVE_HEAD ".ltorg" : : "i"((ADDR_Cmd_givecaughtmon + 8) | 1), "i"(ADDR_GetBattlerAtPosition));
}

#elif COOP_PART == COOP_PART_EXP
/* ---- The EXP settings on this build's own Cmd_getexp ----
 * this build's state 2 works the amount out inline into gBattleMoveDamage: every participant gets the whole calc (no split by the sent-in
 * count), every other standing Pokemon a quarter (its Exp. Share, always on), then the Lucky Egg, the Training Band and the Gen 7
 * level scaling (+1); a Pokemon at or over this build's own level cap gets 1. Both paths then call MonGainEVs(mon, fainted species) at the
 * one bl er_exp hooks, before state 3 gives gBattleMoveDamage. er_exp applies, as the expansion's lvl_traded does: the "half" rule
 * (half for each player when both sent Pokemon in, then split among that player's own participants; a Pokemon the Exp. Share
 * feeds is left whole), the percent of the Pokemon's side, and the pair's level cap (a hard cap stops at the cap level's first
 * point: gBaseStats[species].growthRate). this build's own cap's 1 (and a scaled 0's +1) is left alone. this build gives no "traded" boost (its
 * IsTradedMon branch is commented out), so XF_NO_TRADED has nothing to turn off. Then the EVs, as the game gives them. */
#define ER_MON_EXP(m)     (((volatile u32 *)(m))[2] >> 11) /* experience: 21 bits of the word at +8 (lua/lib/mon.lua flat) */
#define ER_MON_SPECIES(m) (*(volatile u16 *)((m) + 16))
#define ER_MON_LEVEL(m)   ((m)[60])

/* The stub links no libgcc: a shift-subtract division for the few amounts below */
static u32 er_div(u32 a, u32 b)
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

void er_exp(volatile u8 *mon, u16 species)
{
    volatile u32 *dmg = (volatile u32 *)ADDR_gBattleMoveDamage;
    u8 slot = BSTRUCT8(BS_EXP_MON), owner = PAIR_ON && slot >= 3, sent, n0, n1, n, cap = MB8(MB_OFF_CAP), fx = MB8(MB_OFF_CAP_FX);
    u16 pct = (u16)MB16(owner ? MB_OFF_XP_B : MB_OFF_XP_A);
    u32 d = *dmg, have, top;

    if (d > 1) {
        if (PAIR_ON && (MB8(MB_OFF_RULES) & RULE_HALF)) {
            sent = ((volatile u8 *)ADDR_gSentPokesToOpponent)[(*(volatile u8 *)ADDR_gBattlerFainted & 2) >> 1];
            n0 = participants(0, sent);
            n1 = participants(1, sent);
            n = owner ? n1 : n0;
            if (((sent >> slot) & 1) && n) {
                if (n0 && n1)
                    d >>= 1;
                d = er_div(d, n);
                if (d == 0)
                    d = 1;
            }
        }
        if (pct)
            d = er_div(d * pct, 100);
        if (cap && fx == CAP_FX_HARD) {
            have = ER_MON_EXP(mon);
            top = ((volatile u32 *)ADDR_gExperienceTables)[((volatile u8 *)ADDR_gBaseStats)
                [ER_MON_SPECIES(mon) * GAME_INFO_ROW + GAME_INFO_GROWTH] * 101 + cap];
            if (have + d > top)
                d = top > have ? top - have : 0;
        } else if (cap && ER_MON_LEVEL(mon) >= cap)
            d >>= fx + 1;
        *dmg = d;
    }
    ((void (*)(volatile u8 *, u16))ADDR_MonGainEVs)(mon, species);
}

#elif COOP_PART == COOP_PART_INTRO || COOP_PART == COOP_PART_TAIL
#if COOP_PART == COOP_PART_TAIL
/* , friendly fire off (RULE_NO_FF). this build's spread moves never reach Emerald's ff_first/ff_next: HandleAction_UseMove picks
 * the first target and Cmd_moveend's MOVEEND_NEXT_TARGET the next one from GetBattlerBattleMoveTargetFlags(move, battler), this build's
 * own target function (the move's target widened by abilities and terrains). For a pair battler in a pair battle a "foes and ally"
 * answer becomes "both foes": the walk then stops at the two opponents, the damage spread and the move menu see two targets, and
 * the partner is never hit. The opponents' spread moves keep hitting their own ally. GetBattlerBattleMoveTargetFlags's 8 bytes:
 * push {r4-r7, lr}; lsls r1, r1, #24; mov lr, r8; lsrs r6, r1, #24 (r3 is written at +10 before any read) */
__attribute__((naked)) static u32 orig_target_flags(__attribute__((unused)) u32 move, __attribute__((unused)) u32 battler)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tlsl r1, r1, #24\n\tmov lr, r8\n\tlsr r6, r1, #24\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_GetBattlerBattleMoveTargetFlags + 8) | 1));
}
#define ER_TARGET_BOTH          0x08 /* MOVE_TARGET_BOTH */
#define ER_TARGET_FOES_AND_ALLY 0x20 /* MOVE_TARGET_FOES_AND_ALLY */
u32 ff_targets(u32 move, u32 battler)
{
    u32 t = orig_target_flags(move, battler);

    if (t == ER_TARGET_FOES_AND_ALLY && (FLAGS & GAME_BT_DOUBLE) && (MB8(MB_OFF_RULES) & RULE_NO_FF) && PAIR_ON && !(battler & 1))
        return ER_TARGET_BOTH;
    return t;
}

/* , this build's gift Pokemon: its gym leaders and story NPCs give them with this build's own script command 0xE7, givecustommon
 * (ScrCmd_givecustommon: species, level, held item, Ball, nature, ability, EVs, IVs, moves, shiny; this build source src/scrcmd.c),
 * whose one call of ScriptGiveCustomMon this hook replaces. the whole gift is noted (GIFT_CUSTOM: GIFT_CUSTOM_SLOTS ring
 * entries), so the partner's game gives the same species at the same level with the same held item, Ball, nature, ability, EVs, IVs,
 * moves and shininess through its own ScriptGiveCustomMon (gift_receive), a new Pokemon of their own game (personality, trainer).
 * A random nature (25 or 0xFF) is drawn here, with one Random call as ScriptGiveCustomMon makes, so both games get the one drawn; a random ability
 * (0xFF or one the species lacks) is still drawn by each game. With the ring too full the gift is noted as givemon's.
 * The Ball: the veneer of a 'bl' hook overwrites r3, the Ball's register, so it arrives in r3_lost as garbage (the hook passed that
 * on: every gift came with the default Ball). The handler keeps the Ball in its frame, the slot after the ten arguments' stack words
 * (a private generator checks it on the image), which is the eleventh parameter here */
u8 gift_custom(u16 species, u8 level, u16 item, u32 r3_lost, u8 nature, u8 ability, u8 *evs, u8 *ivs, u16 *moves, u8 shiny, u32 ball)
{
    u8 pay[GIFT_CUSTOM_SLOTS * GIFT_BYTES - GIFT_BYTES], head, i, r;
    volatile u8 *e;

    (void)r3_lost;
    if (nature == 25 /* NUM_NATURES */ || nature == 0xFF)
        nature = (u8)((((U16Fn)ADDR_Random)() * 25) >> 16); /* 0..24 without division (Random gives 16 bits) */
    pay[0] = ability;
    pay[1] = shiny;
    for (i = 0; i < 6; i++) {
        pay[2 + i] = evs[i];
        pay[8 + i] = ivs[i];
    }
    for (i = 0; i < 4; i++) {
        pay[14 + i * 2] = (u8)moves[i];
        pay[15 + i * 2] = (u8)(moves[i] >> 8);
    }
    for (i = 22; i < sizeof pay; i++)
        pay[i] = 0;
    r = ((u8 (*)(u16, u8, u16, u8, u8, u8, u8 *, u8 *, u16 *, u8))ADDR_ScriptGiveCustomMon)(species, level, item, (u8)ball, nature,
                                                                                              ability, evs, ivs, moves, shiny);
    if (r == MON_CANT_GIVE)
        return r;
    head = MB8(MB_OFF_GIFT_HEAD);
    if ((u8)(head - MB8(MB_OFF_GIFT_TAIL)) > GIFT_RING - GIFT_CUSTOM_SLOTS) {
        gift_note(GIFT_MON, species, item, level);
        return r;
    }
    for (i = 0; i < sizeof pay; i++)
        *(volatile u8 *)(MB_ADDR + MB_OFF_GIFT + ((u8)(head + 1 + i / GIFT_BYTES) % GIFT_RING) * GIFT_BYTES + i % GIFT_BYTES) = pay[i];
    e = (volatile u8 *)(MB_ADDR + MB_OFF_GIFT + (head % GIFT_RING) * GIFT_BYTES);
    *(volatile u16 *)e = species;
    *(volatile u16 *)(e + 2) = item;
    e[4] = GIFT_CUSTOM;
    e[5] = level;
    e[6] = (u8)ball;
    e[7] = nature;
    MB8(MB_OFF_GIFT_HEAD) = head + GIFT_CUSTOM_SLOTS;
    return r;
}
#endif
#ifndef GAME_NO_SHARED_PARTY /* the intro text rides on coop.c's orig_buffer_string and swap_player_name, the tail's AI and portraits on the pair: the switch drops them */
#include "emerald.c"
#endif
#else
#include "emerald.c"
#endif
