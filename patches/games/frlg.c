// SPDX-License-Identifier: GPL-3.0-or-later

/* FireRed/LeafGreen family parts of patches/coop.c (BPRE first; LeafGreen and rev 1 add only their generated data):
 * included by coop.c once per part (COOP_PART_* in coop.c), built with -DCOOP_FRLG. The pair battle is built as follows:
 *  - FireRed has no second opponent: the pair battle is the game's own link multi battle, with the two trainers as the two
 *    link opponents. Battler 3 is trainer A (enemy slots 0-2), battler 1 is trainer B (slots 3-5). The master runs both AIs
 *    (Opponent controllers), the slave shows them (LinkOpponent controllers).
 *  - four pool words are redirected for good (pass-through when the pair battle is off): CB2_PreInitMultiBattle -> pre_init,
 *    CB2_HandleStartMultiBattle -> start_multi, SetControllerToLinkOpponent -> ctrl_link_opp, CB2_InitEndLinkBattle -> end_link.
 * Every FireRed-only macro is FR_*: coop.c's own helpers (FLAGS, ENEMY_MON, is_master...) are defined after some parts. */
#if COOP_PART == COOP_PART_DEFS
/* The stub's hooks, in header order (patches/build.sh writes this list into lua/data/<id>/stub.lua) */
#define GAME_HOOKS(X) \
    X(vlink_main1) X(vlink_mp_id) X(pair_trainer_battle) \
    X(pool_has_no_mons) X(pool_is_multi) \
    X(pool_cant_switch) X(pool_force_switch) X(pool_party_order) \
    X(lvl_getexp) X(lvl_learn) X(lvl_stop) X(lvl_box) X(turn_choose) \
    X(show_intro_text) X(pool_partner_pal) \
    X(pair_wild_battle) X(wild_gen_land) X(wild_gen_fish) X(wild_intro) \
    X(wild_finish) X(end_link) X(wild_run) X(wild_run_check) X(wild_ball_use) X(wild_ball) \
    X(catch_dex) X(catch_dexinfo) X(catch_nick) X(catch_give) X(catch_count) \
    X(lvl_traded) X(ot_check) X(ball_emit) X(ball_anim) X(ball_anim_partner) X(ball_task) \
    X(link_send) X(link_recv) \
    X(gift_additem) X(gift_removeitem) X(gift_givemon) X(gift_giveegg) X(trade_talk) X(save_message) \
    X(ff_first) X(ff_next) X(hm_knows) X(hm_surf) FR_EVO_ITEM_HOOK(X) \
    X(pre_init) X(start_multi) X(intro_mons) X(ctrl_link_opp) X(opp_exec_completed) X(opp_intro_wait) \
    FR_PIC_HOOKS(X) X(ai_setup) X(ai_switch) X(opp_choose_mon) \
    X(tr_bag_pc) FR_CFRU_HOOKS(X)
/* trade items as stones (not a CFRU build: it keeps its own item effects and trade_evo is not offered there) */
#ifdef GAME_CFRU_EXP_MAX_BL
#define FR_EVO_ITEM_HOOK(X)
#else
#define FR_EVO_ITEM_HOOK(X) X(evo_item) X(evo_item_cb)
#endif
void end_link(void);
void intro_mons(void);
/* a build whose engine draws the trainers itself leaves the presentation hooks out (GAME_NO_TRAINER_PICS) */
#ifdef GAME_NO_TRAINER_PICS
#define FR_PIC_HOOKS(X)
#else
#define FR_PIC_HOOKS(X) X(pic_draw_opp) X(pic_slide_opp) X(pic_draw_link)
#endif
/* CFRU's party range loader (GAME_CFRU_PARTY_RANGE, Radical Red): a build whose config locates it widens the shared team */
#ifdef GAME_CFRU_PARTY_RANGE
#define FR_RANGE_HOOK(X) X(party_range)
#else
#define FR_RANGE_HOOK(X)
#endif
/* CFRU's command 0xB0, the hazard setter (GAME_CFRU_TRYSPIKES, Radical Red): a Toxic Debris freeze guard */
#if defined(GAME_CFRU_TRYSPIKES) && defined(GAME_CFRU_TRYSPIKES_R5) && defined(GAME_CFRU_TRYSPIKES_R3)
#define FR_SPIKES_HOOK(X) X(tryspikes_guard)
#else
#define FR_SPIKES_HOOK(X)
#endif
/* CFRU's check of a used Mega Evolution or Ultra Burst (GAME_CFRU_MEGA_USED, Radical Red): one per player in the pair battle */
#if defined(GAME_CFRU_MEGA_USED) && defined(GAME_CFRU_MEGA_USED_R6) && defined(GAME_CFRU_BT_PARTNER)
#define FR_MEGA_HOOK(X) X(mega_used)
#else
#define FR_MEGA_HOOK(X)
#endif
/* CFRU's own hooks (GAME_CFRU), after every vanilla one */
/* CFRU getexp's EXP update transfer (GAME_CFRU_EXP_XFER, Radical Red): a build whose config locates it sends it to battler 0 */
#ifdef GAME_CFRU_EXP_XFER
#define FR_EXP_XFER_HOOK(X) X(exp_xfer)
#else
#define FR_EXP_XFER_HOOK(X)
#endif
/* CFRU getexp's Exp. Share (GAME_CFRU_SHARE_FLAG and _MON, Radical Red): the share per player */
#if defined(GAME_CFRU_SHARE_FLAG) && defined(GAME_CFRU_SHARE_MON) && defined(GAME_RR_FLAG_EXP_SHARE)
#define FR_SHARE_HOOKS(X) X(share_flag) X(share_mon)
#else
#define FR_SHARE_HOOKS(X)
#endif
/* CFRU getexp's amount (GAME_CFRU_EXP_MAX_BL and _EXP_TRADED, Radical Red): the pair's EXP rules */
#if defined(GAME_CFRU_EXP_MAX_BL) && defined(GAME_CFRU_EXP_TRADED)
#define FR_EXPRULE_HOOKS(X) X(cfru_exp) X(cfru_traded)
#else
#define FR_EXPRULE_HOOKS(X)
#endif
/* CFRU's "items cannot be used" gate (GAME_CFRU_ITEMS_GATE_BL, Radical Red): the rule "items in wild battles only" */
#if defined(GAME_CFRU_ITEMS_GATE_BL) && defined(GAME_CFRU_ITEMS_GATE_FN)
#define FR_ITEMS_HOOKS(X) X(items_gate)
#else
#define FR_ITEMS_HOOKS(X)
#endif
/* CFRU's thunk in TrySwitchInPokemon's multi refusal (GAME_CFRU_ALLY_TAG_BL): its non-tag branch hangs the party screen */
#if defined(GAME_CFRU_ALLY_TAG_BL) && defined(GAME_CFRU_ALLY_NAME_BL)
#define FR_ALLY_HOOKS(X) X(ally_tag) X(ally_name)
u8 ally_tag(void);
const u8 *ally_name(void);
#else
#define FR_ALLY_HOOKS(X)
#endif
/* CFRU's faint handling asks its own "nobody left?" (GAME_CFRU_FAINT_NONE_BL), past pool_has_no_mons (Radical Red) */
#if defined(GAME_CFRU_FAINT_NONE_BL) && defined(GAME_CFRU_FAINT_AGAIN) && defined(GAME_CFRU_HIT_MARKER)
#define FR_FAINT_HOOK(X) X(faint_none)
u8 faint_none(u8 battler);
#else
#define FR_FAINT_HOOK(X)
#endif
/* CFRU's thunks on the way into a doubles fight (GAME_CFRU_INTRO_TAG_BL, _SENDOUT_TAG_BL): a wild pair is no tag battle to it */
#if defined(GAME_CFRU_INTRO_TAG_BL) && defined(GAME_CFRU_SENDOUT_TAG_BL)
#define FR_THROW_HOOKS(X) X(intro_tag) X(sendout_tag)
u8 intro_tag(void);
u8 sendout_tag(void);
#else
#define FR_THROW_HOOKS(X)
#endif
/* the slave draws CFRU's mid-battle trainer slide-in (GAME_CFRU_LINK_SLIDE) */
#ifdef GAME_CFRU_LINK_SLIDE
#define FR_LINK_SLIDE_HOOK(X) X(link_opp_slide)
#else
#define FR_LINK_SLIDE_HOOK(X)
#endif
/* BattleScriptPop replaced (Radical Red: ): an empty battle-script stack stays empty in the pair battle (bs_pop) */
#ifdef GAME_RR_CreateNPCTrainerParty
#define FR_POP_HOOK(X) X(bs_pop)
#else
#define FR_POP_HOOK(X)
#endif
#ifdef GAME_CFRU
#define FR_CFRU_HOOKS(X) X(link_opp_exec_completed) X(exp_getter_bank) X(lp_set_mon) FR_RANGE_HOOK(X) FR_SPIKES_HOOK(X) FR_EXP_XFER_HOOK(X) FR_SHARE_HOOKS(X) FR_EXPRULE_HOOKS(X) FR_ITEMS_HOOKS(X) FR_LINK_SLIDE_HOOK(X) FR_POP_HOOK(X) FR_ALLY_HOOKS(X) FR_THROW_HOOKS(X) FR_MEGA_HOOK(X) FR_FAINT_HOOK(X)
#else
#define FR_CFRU_HOOKS(X)
#endif
#define GAME_DUEL_TRANSITION    16 /* B_TRANSITION_*: 16 is a valid transition in FireRed too (the duel is ) */
/* FireRed's TryReceiveLinkBattleData drops every battle block unless gLinkPlayers[0].linkType is LINKTYPE_BATTLE; the players' blocks
 * carry gLinkType (the cable club sets it before connecting), so the duel sets it before opening the link */
#ifdef GAME_CFRU_DUEL /* Radical Red: CFRU demotes a double whose gEnemyParty is empty at battle start, before the link
 * trade fills it: the enemy party holds a copy of the player's own party until the trade overwrites it. Its master leaves the battle
 * without closing the link (lib/pair.lua end_duel sends the closing command for it): closed at the duel's end */
#define GAME_DUEL_PREPARE() do { u32 i_; *(volatile u16 *)ADDR_gLinkType = 0x2211; keep_first_sprite(); \
    for (i_ = 0; i_ < 6 * POKEMON_SIZE / 4; i_++) ((volatile u32 *)ADDR_gEnemyParty)[i_] = ((volatile u32 *)ADDR_gPlayerParty)[i_]; } while (0)
#define GAME_DUEL_FINISH() do { if (*(volatile u8 *)ADDR_gReceivedRemoteLinkPlayers) ((VoidFn)ADDR_CloseLink)(); } while (0)
#else
#define GAME_DUEL_PREPARE()     (*(volatile u16 *)ADDR_gLinkType = 0x2211)
#endif
#define GAME_CHOOSE_HALF_PREP() ((void)0) /* InitChooseMonsForBattle(CHOOSE_MONS_FOR_CABLE_CLUB_BATTLE) needs no var */
/* GenerateWildMon(species, level, slot): the slot only picks Unown's letter, so Unown is never re-rolled */
#define GAME_REMAKE_WILD_MON(species, level) \
    ((species) == GAME_SPECIES_UNOWN ? (void)0 : ((void (*)(u16, u8, u8))ADDR_CreateWildMon)(species, level, 0))
#define GAME_EVOLUTION_FIELD_CB ADDR_FieldCB_WarpExitFadeFromBlack
#define GAME_TRADE_BAG          ((u32)tr_bag_open) /* no Quiz Lady bag in FireRed: the Pokemon Storage PC's give bag */
#define GAME_LEARN_REPLACE_STATE 3
#define GAME_LEARN_STOP_STATE    4
#define GAME_PICK_IN_FIELD       1 /* Oak's balls are a field script's yes/no: starter_refuse runs in the field too */
#ifndef GAME_CFRU
#define GAME_SERVICES            1 /* the partner's Pokemon Center heal effect (svc_tick); the CFRU hacks keep their own, see tools/games/rr41.mjs */
#endif
/* The wild pair battle (design A): battler 3 stands on enemy slot 0 (WILD_A) and battler 1 on slot 3 (WILD_B). After a capture
 * battler 1 reads slot 0 too: the capture commands and texts (attacker 0, its opponent 1, B_OPPONENT_MON1_NAME) read the caught
 * one, which wild_ball leaves in slot 0 as on Emerald. */
#ifdef GAME_CFRU /* CFRU's battle numbers the wild pair as Emerald's: battler 1 on slot 0 and battler 3 on slot 3 (its capture command picks the right one) */
#define GAME_WILD_SLOT3_BATTLER  3
#define GAME_WILD_RIGHT_BATTLER  3
#define GAME_CATCH_INDEXES()     (((volatile u16 *)ADDR_gBattlerPartyIndexes)[1] = ((volatile u16 *)ADDR_gBattlerPartyIndexes)[3] = 0)
#else
#define GAME_WILD_SLOT3_BATTLER  1
#define GAME_WILD_RIGHT_BATTLER  1 /* the opponent at B_POSITION_OPPONENT_RIGHT (gBattlerPositions 0,3,2,1 on both machines) */
#ifdef GAME_CFRU_BALL_THROW /* Radical Red: see GAME_CATCH_IN_SLOT3 */
#define GAME_CATCH_INDEXES()     (((volatile u16 *)ADDR_gBattlerPartyIndexes)[1] = ((volatile u16 *)ADDR_gBattlerPartyIndexes)[3] = 0)
#else
#define GAME_CATCH_INDEXES()     (((volatile u16 *)ADDR_gBattlerPartyIndexes)[1] = 0)
#endif
#endif

#define FR_FLAGS    (*(volatile u32 *)ADDR_gBattleTypeFlags)
#define FR_OPP_A    (*(volatile u16 *)ADDR_gTrainerBattleOpponent_A)
#define FR_SHOW_A   (*(volatile u16 *)(MB_ADDR + MB_OFF_PB_SHOW_A)) /* trainer A: battler 3 */
#define FR_SHOW_B   (*(volatile u16 *)(MB_ADDR + MB_OFF_PB_SHOW_B)) /* trainer B: battler 1 */
/* The first enemy slot of the half of the opponent on battler b (1 or 3). FireRed's link multi gives battler 1 the slots 3-5 and
 * battler 3 the slots 0-2; CFRU sends out its first two the other way round, as Emerald does (measured on Radical Red) */
#ifdef GAME_CFRU
#define FR_HALF(b)  ((b) == 3 ? 3 : 0)
#else
#define FR_HALF(b)  ((b) == 3 ? 0 : 3)
#endif
#define FR_ACTIVE   (*(volatile u8 *)ADDR_gActiveBattler)
#define FR_LP(i)    (ADDR_gLinkPlayers + (i) * 0x1C) /* struct LinkPlayer: name +8, gender +0x13, linkType +0x14, id +0x18 */
#define FR_MON_HP   86 /* struct Pokemon: hp */
/* The pair battle is running: the link multi battle with the cable on */
#define FR_PAIR_BATTLE (PAIR_ON && (FR_FLAGS & (GAME_BT_LINK | GAME_BT_MULTI)) == (GAME_BT_LINK | GAME_BT_MULTI))

typedef u8 (*FrCreatePartyFn)(void *, u16); /* CreateNPCTrainerParty(party, trainerNum): no firstTrainer flag in FireRed */
/* Radical Red: GAME_RR_CreateNPCTrainerParty is defined only by rr41's
 * game_syms.h, so every other build is the code it was. Radical Red's own builder takes (party, trainerId, firstTrainer, side):
 * FireRed's is edited inside and dead. With firstTrainer 1 on the opponent's side it zeroes the enemy party and writes from slot 0,
 * as FireRed's does, so build_enemy_party keeps its order. */
#ifdef GAME_RR_CreateNPCTrainerParty
#define FR_RADICAL_RED 1
#define FR_SIDE_OPPONENT 1
#define FR_CREATE_PARTY(id) \
    ((u8 (*)(void *, u16, u8, u8))GAME_RR_CreateNPCTrainerParty)((void *)ADDR_gEnemyParty, (id), 1, FR_SIDE_OPPONENT)
#else
#define FR_CREATE_PARTY(id) ((FrCreatePartyFn)ADDR_CreateNPCTrainerParty)((void *)ADDR_gEnemyParty, (id))
#endif

u8 pool_partner_pal(u8 slot, u8 anim);
void pre_init(void);
void start_multi(void);
void ctrl_link_opp(void);
void opp_exec_completed(void);
void opp_intro_wait(void);
void pic_draw_opp(void);
void pic_slide_opp(void);
void pic_draw_link(void);
#ifdef GAME_CFRU_AI_SETUP /* Radical Red: CFRU's own BattleAI_SetupAIData(u8 defaultScoreMoves) */
void ai_setup(u8 score);
#else
void ai_setup(void);
#endif
void ai_switch(void);
void opp_choose_mon(void);
#ifdef GAME_CFRU
void link_opp_exec_completed(void);
void exp_getter_bank(void);
void lp_set_mon(u8 mon);
#endif
#ifdef GAME_CFRU_LINK_SLIDE
void link_opp_slide(void);
#endif
#ifdef GAME_CFRU_PARTY_RANGE
void *party_range(u8 battler, u8 *first, u8 *last);
void tryspikes_guard(void);
#endif
#ifdef GAME_CFRU_MEGA_USED
u8 mega_used(u8 battler, u8 ultra);
#endif
#ifdef GAME_RR_CreateNPCTrainerParty
void bs_pop(void);
#endif
#if defined(GAME_CFRU_EXP_MAX_BL) && defined(GAME_CFRU_EXP_TRADED)
u32 cfru_exp(u32 one, u32 amount);
u32 items_gate(void);
u8 cfru_traded(volatile u8 *mon);
#endif
#ifdef GAME_CFRU_EXP_XFER
void exp_xfer(u8 buf, volatile u8 *data, u16 size);
#endif
#if defined(GAME_CFRU_SHARE_FLAG) && defined(GAME_CFRU_SHARE_MON) && defined(GAME_RR_FLAG_EXP_SHARE)
u8 share_flag(u16 id);
u32 share_mon(volatile void *mon, int req, u8 *buf);
#endif
/* CFRU's own capture commands (Radical Red): its command table points handleballthrow, trysetcaughtmondexflags and
 * givecaughtmon at its own functions, so the hooks sit there (rr41.mjs cfru.stub.retarget) and these replay their first 8 bytes.
 * Its success script is its own copy of BattleScript_SuccessBallThrow. */
#ifdef GAME_CFRU_BALL_THROW
#define GAME_ORIG_BALL() \
    asm volatile("push {r4, r5, r6, r7, lr}\n\tldr r3, =%c0\n\tldr r3, [r3]\n\tsub sp, #44\n\t" \
                 "ldr r2, =%c1\n\tbx r2\n\t.ltorg" \
                 : : "i"(ADDR_gBattleControllerExecFlags), "i"((GAME_CFRU_BALL_THROW + 8) | 1))
#define GAME_BALL_SUCCESS GAME_CFRU_BALL_SUCCESS
/* CFRU sets the wild pair's party indexes itself: battler 1 on slot 0 and battler 3 on slot 3, as Emerald (measured). The caught
 * one is the target's slot; after the capture both opponents read slot 0 (CFRU's commands read the target's, FireRed's nickname
 * command the attacker's opponent's). */
#define GAME_CATCH_IN_SLOT3() (((volatile u16 *)ADDR_gBattlerPartyIndexes)[*(volatile u8 *)ADDR_gBattlerTarget] == 3)
#endif
#ifdef GAME_CFRU_DEX_FLAGS
#define GAME_ORIG_CATCH_DEX() \
    asm volatile("push {r0, r1, r2, r4, r5, r6, r7, lr}\n\tldr r3, =%c0\n\tbl 1f\n\tldr r3, =%c1\n\t" \
                 "ldr r2, =%c2\n\tbx r2\n1:\tbx r3\n\t.ltorg" \
                 : : "i"(GAME_CFRU_CAUGHT_MON | 1), "i"(GAME_CFRU_DEX_FLAGS_R3), "i"((GAME_CFRU_DEX_FLAGS + 8) | 1))
#endif
static void tr_bag_open(void);
void tr_bag_pc(void);
static void start_wild_party(void);
#elif COOP_PART == COOP_PART_START
#ifdef GAME_CFRU
/* CFRU's portrait transition (the League's, the champion's) advances the portraits by adding 1 to data[0] of their sprites, and does
 * it to sprite 0 as well when there is no third portrait. In the field sprite 0 is usually the player's and data[0] is the object it
 * draws: the player then carried out the last step given to a townsperson and came back from the battle a tile away. Run after the
 * transition's own task and before the sprites, until the battle resets the tasks: the first sprite keeps its value. */
static void keep_first_sprite_task(u8 id)
{
    *(volatile u16 *)(ADDR_gSprites + 0x2E) = *(volatile u16 *)(ADDR_gTasks + id * 40 + 8);
}

static void keep_first_sprite(void)
{
    u8 id = ((CreateTaskFn)ADDR_CreateTask)(keep_first_sprite_task, 255);

    *(volatile u16 *)(ADDR_gTasks + id * 40 + 8) = *(volatile u16 *)(ADDR_gSprites + 0x2E);
}
#endif

/* Command CMD_PAIR_BATTLE (in the world): the link multi battle against trainers A and B. Transition and music are trainer A's,
 * worked out as a normal trainer battle first; the parties are created by the master in start_multi. */
static void start_pair_battle(void)
{
    u16 a = *(volatile u16 *)(MB_ADDR + MB_OFF_PB_OPP_A);
    u16 b = *(volatile u16 *)(MB_ADDR + MB_OFF_PB_OPP_B);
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
    /* Lua clears PB_OPP_B once the battle started: everything after this reads PB_SHOW_A/B */
    FR_OPP_A = a;
    FR_SHOW_A = a;
    FR_SHOW_B = MB8(MB_OFF_PB_LONE) ? a : b;
    reset_battle_state();
    FR_FLAGS = GAME_BT_TRAINER | GAME_BT_DOUBLE;
    transition = ((U8Fn)ADDR_GetTrainerBattleTransition)();
    song = ((U16Fn)ADDR_GetBattleBGM)();
    FR_FLAGS = GAME_BT_TRAINER | GAME_BT_DOUBLE | GAME_BT_LINK | GAME_BT_MULTI;
    *(volatile u32 *)(ADDR_gMain + 8) = (u32)pair_end; /* gMain.savedCallback */
    ((VoidFn)ADDR_LockPlayerFieldControls)();
#ifdef GAME_CFRU
    keep_first_sprite();
#endif
    ((StartTaskFn)ADDR_CreateBattleStartTask)(transition, song);
}
#elif COOP_PART == COOP_PART_END
/* gMain.savedCallback of the pair battle. Whoever talked to the trainer ends as a trainer battle (CB2_EndTrainerBattle sets A's
 * flag, continues the script or whites out); the other as a wild one. FireRed has no second opponent: B's flag is set here. */
void pair_end(void)
{
    u16 a = FR_SHOW_A, b = FR_SHOW_B;

    FR_OPP_A = a;
    if (MB8(MB_OFF_PB_ROLE) && *(volatile u8 *)ADDR_gBattleOutcome == GAME_B_OUTCOME_WON && b != a)
        ((FlagWriteFn)ADDR_FlagSet)(GAME_TRAINER_FLAGS_START + b);
    FR_FLAGS = 0;
    if (MB8(MB_OFF_PB_ROLE))
        ((VoidFn)ADDR_CB2_EndTrainerBattle)();
    else
        ((VoidFn)ADDR_CB2_EndWildBattle)();
}
#elif COOP_PART == COOP_PART_SHOW
/* Nothing: FireRed has no Battle Frontier accessors. The real trainers are shown through the link players (start_multi) and
 * the presentation hooks (pic_*, show_intro_text). */
#elif COOP_PART == COOP_PART_FORCE
#ifdef GAME_CFRU_FORCE /* CFRU's own (push {r4-r7, lr}; ldr r3, =gBattlescriptCurrInstr; sub sp, #36; str r3, [sp, #12]) */
__attribute__((naked)) static void orig_force_switch(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tldr r3, =%c0\n\tsub sp, #36\n\tstr r3, [sp, #12]\n\t"
                 "ldr r2, =%c1\n\tbx r2\n\t.ltorg"
                 : : "i"(ADDR_gBattlescriptCurrInstr), "i"((GAME_CFRU_FORCE + 8) | 1));
}
#else
__attribute__((naked)) static void orig_force_switch(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, r8\n\tpush {r7}\n\tldr r4, =%c0\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gBattleTypeFlags), "i"((ADDR_Cmd_forcerandomswitch + 8) | 1));
}
#endif
#elif COOP_PART == COOP_PART_INTRO
#define FR_CH_SPACE       0x00
#define FR_CH_SCROLL      0xFA /* "\l" */
#define FR_CH_PLACEHOLDER 0xFD
#define FR_CH_NEWLINE     0xFE
#define FR_TXT_TRAINER1_CLASS     0x1C /* pret include/battle_message.h (B_TXT_*) */
#define FR_TXT_TRAINER1_NAME      0x1D
#define FR_TXT_LINK_OPPONENT1_NAME 0x20
#define FR_TXT_LINK_OPPONENT2_NAME 0x21
#define FR_STRINGID_RETURNMON        2 /* pret include/constants/battle_string_ids.h */
#define FR_STRINGID_BATTLEEND        5
#define FR_STRINGID_TRAINER1USEDITEM 343

typedef u32 (*ExpandFn)(const u8 *, u8 *);

/* "{B_TRAINER1_CLASS} {B_TRAINER1_NAME}" of one trainer into dst; the length written, without the end */
static u32 expand_trainer(u8 *dst, u16 trainer)
{
    static const u8 tmpl[] = { FR_CH_PLACEHOLDER, FR_TXT_TRAINER1_CLASS, FR_CH_SPACE,
                               FR_CH_PLACEHOLDER, FR_TXT_TRAINER1_NAME, TEXT_EOS };
    u16 saved = FR_OPP_A;
    u32 n;

    FR_OPP_A = trainer;
    n = ((ExpandFn)ADDR_BattleStringExpandPlaceholders)(tmpl, dst) - 1;
    FR_OPP_A = saved;
    return n;
}

static void intro_classes(void)
{
    const u8 *s = (const u8 *)ADDR_sText_TwoLinkTrainersWantToBattle;
    u8 *dst = (u8 *)ADDR_gDisplayedStringBattle;
    volatile u8 ph[3]; /* volatile: an initialised local array would become a memcpy (no libc in the stub) */
    u32 n = 0;

    ph[0] = FR_CH_PLACEHOLDER;
    ph[2] = TEXT_EOS;

    for (; *s != TEXT_EOS; s++) {
        if (*s != FR_CH_PLACEHOLDER) {
            dst[n++] = *s == FR_CH_NEWLINE ? FR_CH_SCROLL : *s;
            continue;
        }
        s++;
        if (*s == FR_TXT_LINK_OPPONENT1_NAME) {
            n += expand_trainer(dst + n, FR_SHOW_A);
        } else if (*s == FR_TXT_LINK_OPPONENT2_NAME) {
            dst[n++] = FR_CH_NEWLINE;
            n += expand_trainer(dst + n, FR_SHOW_B);
        } else {
            ph[1] = *s;
            n += ((ExpandFn)ADDR_BattleStringExpandPlaceholders)((const u8 *)ph, dst + n) - 1;
        }
    }
    dst[n] = TEXT_EOS;
}

/* The lines take the opponents' names from their link players (2 and 3, set_virtual_player), which hold 7 letters, and a
 * trainer's name has up to 10. While a line is buffered each of the two link names is a mark and the player's number; each
 * mark in the line then becomes the trainer's name as the game itself prints it (the rival's: the one the player gave). */
#define FR_CH_NAME_MARK  0xF7 /* pret charmap: the dynamic placeholder, which no battle text holds */
#define FR_STRING_BYTES  300  /* pret: gDisplayedStringBattle */

/* The two link names <-> `kept` (16 bytes): the marks go in, then the names come back */
static void swap_foe_names(volatile u8 *kept)
{
    u32 i;
    u8 t;

    for (i = 0; i < 16; i++) {
        volatile u8 *name = (volatile u8 *)(FR_LP(2 + i / 8) + 8 + i % 8);
        t = *name;
        *name = kept[i];
        kept[i] = t;
    }
}

static void write_foe_names(void)
{
    static const u8 tmpl[] = { FR_CH_PLACEHOLDER, FR_TXT_TRAINER1_NAME, TEXT_EOS };
    volatile u8 *s = (volatile u8 *)ADDR_gDisplayedStringBattle;
    u16 saved = FR_OPP_A;
    u8 name[32];
    u32 i, j, n, end = 0;

    while (s[end] != TEXT_EOS)
        end++;
    for (i = 0; i + 1 < end; i++) {
        if (s[i] != FR_CH_NAME_MARK || (u8)(s[i + 1] - 2) > 1)
            continue;
        FR_OPP_A = s[i + 1] == 2 ? FR_SHOW_B : FR_SHOW_A; /* player 2 is trainer B, 3 trainer A */
        n = ((ExpandFn)ADDR_BattleStringExpandPlaceholders)(tmpl, name) - 1;
        if (end + n - 2 >= FR_STRING_BYTES)
            break;
        if (n > 2) /* the rest of the line, its end included, moves to where the name will end */
            for (j = end + 1; j-- > i + 2;)
                s[j + n - 2] = s[j];
        else
            for (j = i + 2; j <= end; j++)
                s[j + n - 2] = s[j];
        for (j = 0; j < n; j++)
            s[i + j] = name[j];
        end += n - 2;
        i += n - 1;
    }
    FR_OPP_A = saved;
}

#ifdef FR_RADICAL_RED
/* CFRU prints its own lines ("X went back to TRAINER!" after U-turn, "TRAINER's Mega Ring") under one string id for hundreds of texts,
 * and the text travels in the command itself. Placeholder 0x39 is the trainer of gBattleScripting.battler, for which CFRU takes the
 * reader for the left player: gLinkPlayers[me] for the battler on the left, id ^ 2 on the right, id ^ 1 and id ^ 3 for the opponents.
 * So the master (id 0) crosses the two opponents and the slave (id 2) crosses the two players. */
#define RR_STRINGID_CUSTOM  0x184
#define RR_TXT_SCR_TRAINER  0x39
#define RR_CMD_SCR_BATTLER  11   /* in the PrintString command: gBattleScripting.battler */
#define RR_CMD_TEXT         0x46 /* the text, 150 letters at most */
#define RR_CMD_TEXT_BYTES   150

/* The battler whose trainer the line names; none (0xFF) for every other text of that id */
static u8 custom_line_battler(u16 id)
{
    volatile u8 *cmd = BATTLE_BUFFER_A(FR_ACTIVE), *t = cmd + RR_CMD_TEXT;
    u32 i;

    if (id == RR_STRINGID_CUSTOM && FR_PAIR_BATTLE)
        for (i = 0; i < RR_CMD_TEXT_BYTES && t[i] != TEXT_EOS; i++)
            if (t[i] == FR_CH_PLACEHOLDER && t[i + 1] == RR_TXT_SCR_TRAINER)
                return cmd[RR_CMD_SCR_BATTLER];
    return 0xFF;
}

static void swap_link_names(void)
{
    volatile u8 *a = (volatile u8 *)(FR_LP(0) + 8), *b = (volatile u8 *)(FR_LP(1) + 8);
    u32 i;
    u8 t;

    for (i = 0; i < 8; i++) {
        t = a[i];
        a[i] = b[i];
        b[i] = t;
    }
}
#endif

/* Hook of BufferStringBattle (same prologue as Emerald's, orig_buffer_string is shared):
 *  - "{B_PLAYER_NAME} used X" names the player of the battler (swap_player_name, as Emerald);
 *  - a lone trainer (PB_LONE) is introduced as a normal double battle against one trainer;
 *  - a lone trainer's end line is the link battle's one-opponent one ("Player defeated X!"), not "Player beat X and X!";
 *  - "TRAINER withdrew X!" and "TRAINER used Y!" are the single trainer's lines (gTrainerBattleOpponent_A's), printed for the
 *    battler that acts: the variable names that battler's trainer while they are buffered, as in ai_setup and draw_as_trainer;
 *  - Radical Red's "X went back to TRAINER!" names the battler's own trainer (custom_line_battler): the master reads the opponents as
 *    the slave does, and on the slave the two players' names change places while the line is buffered;
 *  - one intro order on both machines: the master reads the opponents as the slave does (trainer A first). The game takes
 *    "opponent 1" from gLinkPlayers[me].id ^ 1, so the master's id reads as the slave's (2) while the two texts are formatted.
 *    The end text ("Player beat A and B!") takes the same order. The wild pair battle has no trainers: its texts stay native. */
void show_intro_text(u16 id)
{
    u32 saved = FR_FLAGS;
    u8 b = FR_ACTIVE, who = (b >> 1) & 1;
    u8 swap = PAIR_ON && id == GAME_STRINGID_PLAYERUSEDITEM && who != (MB8(MB_OFF_VL_ID) & 1);
    u8 opp = FR_PAIR_BATTLE && !MB8(MB_OFF_PB_WILD)
             && (id == GAME_STRINGID_INTROMSG || (id == GAME_STRINGID_INTROSENDOUT && (b & 1)));
    volatile u16 *my_id = (volatile u16 *)(FR_LP(0) + 0x18);
    u16 saved_id = *my_id;
    volatile u16 *idx = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u8 empty = 0;
    u16 kept = 0;
    u8 end = FR_PAIR_BATTLE && id == FR_STRINGID_BATTLEEND;
    u8 whole = FR_PAIR_BATTLE && !MB8(MB_OFF_PB_WILD); /* the wild pair's link names are its Pokemon's */
    volatile u8 marks[16]; /* volatile: see intro_classes */
    u16 saved_opp = FR_OPP_A;
    u8 acts = whole && (b & 1) && (id == FR_STRINGID_RETURNMON || id == FR_STRINGID_TRAINER1USEDITEM);
    u32 k;
#ifdef FR_RADICAL_RED
    u8 slave = MB8(MB_OFF_VL_ID) & 1, of = custom_line_battler(id);
    u8 cross = of != 0xFF && slave && !(of & 1);

    if (of != 0xFF && !slave && (of & 1))
        *my_id = 2;
    if (cross)
        swap_link_names();
#endif

    for (k = 0; k < 16; k++)
        marks[k] = TEXT_EOS;
    marks[0] = marks[8] = FR_CH_NAME_MARK;
    marks[1] = 2;
    marks[9] = 3;

    if (opp && MB8(MB_OFF_PB_LONE)) {
        FR_FLAGS = saved & ~(GAME_BT_LINK | GAME_BT_MULTI);
        if (id == GAME_STRINGID_INTROSENDOUT && (empty = lone_empty_foe()) != 0) {
            FR_FLAGS &= ~GAME_BT_DOUBLE; /* "sent out X!", not "X and !" */
            kept = idx[empty];
            idx[empty] = idx[empty ^ 2];
        }
    } else if ((opp || end) && !(MB8(MB_OFF_VL_ID) & 1))
        *my_id = 2;
    if (end && MB8(MB_OFF_PB_LONE))
        FR_FLAGS = saved & ~GAME_BT_MULTI;
    if (swap)
        swap_player_name(who);
    if (whole)
        swap_foe_names(marks);
    if (acts)
        FR_OPP_A = b == 3 ? FR_SHOW_A : FR_SHOW_B;
    orig_buffer_string(id);
    FR_OPP_A = saved_opp;
    if (whole)
        swap_foe_names(marks);
    if (swap)
        swap_player_name(who);
#ifdef FR_RADICAL_RED
    if (cross)
        swap_link_names();
#endif
    if (empty)
        idx[empty] = kept;
    *my_id = saved_id;
    FR_FLAGS = saved;
    if (whole)
        write_foe_names();
    if (opp && !MB8(MB_OFF_PB_LONE) && id == GAME_STRINGID_INTROMSG)
        intro_classes();
}
#elif COOP_PART == COOP_PART_PAL
/* Entry hook of GetPartyBoxPaletteFlags: in a multi battle slots 1, 4 and 5 get the "partner" colour (PARTY_PAL_MULTI_ALT,
 * inline in FireRed). With the common party of 6 none is painted that way. */
#define FR_PARTY_PAL_MULTI_ALT 8 /* pret src/party_menu.c */

__attribute__((naked)) static u8 orig_partner_pal(u8 slot, u8 anim)
{
    (void)slot; (void)anim;
    asm volatile("push {r4, r5, lr}\n\tlsl r0, r0, #24\n\tlsr r5, r0, #24\n\tlsl r1, r1, #24\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_GetPartyBoxPaletteFlags + 8) | 1));
}

u8 pool_partner_pal(u8 slot, u8 anim)
{
    u8 f = orig_partner_pal(slot, anim);

    return PAIR_ON ? f & ~FR_PARTY_PAL_MULTI_ALT : f;
}
#elif COOP_PART == COOP_PART_WILD_GEN
#ifdef GAME_CFRU
/* CFRU's TryGenerateWildMon (GAME_CFRU_WILD_GEN: the callee of its StandardWildEncounter's land and water sites); its first 8 bytes
 * are push {r4, r5, r6, r7, lr}; movs r7, #15; movs r4, #0; sub sp, #36 (the hack tool checks them). Radical Red's build
 * of the same function holds the 15 in r6 (tools/games/rr41.mjs checks its bytes) */
#ifdef FR_RADICAL_RED
#define FR_WILD_GEN_HEAD "movs r6, #15"
#else
#define FR_WILD_GEN_HEAD "movs r7, #15"
#endif
__attribute__((naked)) static u8 orig_gen_land(u32 info, u8 area, u8 flags)
{
    (void)info; (void)area; (void)flags;
    asm volatile("push {r4, r5, r6, r7, lr}\n\t" FR_WILD_GEN_HEAD "\n\tmovs r4, #0\n\tsub sp, #36\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((GAME_CFRU_WILD_GEN + 8) | 1));
}
#else
__attribute__((naked)) static u8 orig_gen_land(u32 info, u8 area, u8 flags)
{
    (void)info; (void)area; (void)flags;
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, r8\n\tpush {r7}\n\tadd r7, r0, #0\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_TryGenerateWildMon + 8) | 1));
}
#endif
__attribute__((naked)) static u16 orig_gen_fish(u32 info, u8 rod)
{
    (void)info; (void)rod;
    asm volatile("push {r4, r5, r6, lr}\n\tadd r6, r0, #0\n\tlsl r0, r1, #24\n\tlsr r0, r0, #24\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_GenerateFishingWildMon + 8) | 1));
}
#elif COOP_PART == COOP_PART_WILD_PAIR
#define FR_WG_LAND 1 /* wild_gen_land / wild_gen_fish note the method in WG_KIND */

void pair_wild_battle(void)
{
    u32 info = MB32(MB_OFF_WG_INFO);

    MB32(MB_OFF_WG_INFO) = 0;
    if (!MB8(MB_OFF_WB_ENABLED) || info == 0) {
        ((VoidFn)ADDR_DoStandardWildBattle)();
        return;
    }
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((VoidFn)ADDR_FreezeObjectEvents)();
    ((VoidFn)ADDR_StopPlayerAvatar)();
    move_mon(MB_MON(MB_OFF_WILD_A), ENEMY_MON(0));
    if (MB8(MB_OFF_WG_KIND) == FR_WG_LAND)
        orig_gen_land(info, MB8(MB_OFF_WG_ARG), 0); /* without Repel: it always comes out */
    else
        orig_gen_fish(info, MB8(MB_OFF_WG_ARG));
    shiny_rolls();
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

/* start_pair_battle with PB_WILD: the same parties as Emerald's (slot 0 = WILD_A, slot 3 = WILD_B; the master gives each the
 * item it holds), as a link multi battle without TRAINER. start_multi names the two link opponents after the wild Pokemon and
 * sends the master's party to the slave. */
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
    FR_OPP_A = 0;
    FR_SHOW_A = 0;
    FR_SHOW_B = 0;
    FLAGS = GAME_BT_DOUBLE | GAME_BT_LINK | GAME_BT_MULTI;
    *(volatile u32 *)(ADDR_gMain + 8) = (u32)pair_end;
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((VoidFn)ADDR_FreezeObjectEvents)();
    ((VoidFn)ADDR_StopPlayerAvatar)();
    ((StartTaskFn)ADDR_CreateBattleStartTask)(transition, song);
}
#elif COOP_PART == COOP_PART_FINISH
/* push {r4-r7,lr}; ldr r0,=gCurrentActionFuncId; ldrb r0,[r0]; sub r0,#11 (the next instruction sets the flags again) */
__attribute__((naked)) static void orig_finish(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tldr r0, =%c0\n\tldrb r0, [r0]\n\tsub r0, #11\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gCurrentActionFuncId), "i"((ADDR_HandleEndTurn_FinishBattle + 8) | 1));
}

void wild_finish(void)
{
    u8 act = *(volatile u8 *)ADDR_gCurrentActionFuncId;

    if (PAIR_ON)
        *(volatile u8 *)ADDR_gLeveledUpInBattle = 0;
    if (wild_on() && is_master()) {
        if ((u32)SCRIPT_IP == ADDR_BattleScript_LinkBattleWonOrLost)
            SCRIPT_IP = (const u8 *)(*(volatile u8 *)ADDR_gBattleOutcome == GAME_B_OUTCOME_WON
                                         ? ADDR_BattleScript_PayDayMoneyAndPickUpItems + 2 /* end2 */
                                         : ADDR_BattleScript_LocalBattleLostPrintWhiteOut);
        if (act == B_ACTION_TRY_FINISH || act == B_ACTION_FINISHED) {
            if (EXEC_FLAGS)
                return;
            if (!MB8(MB_OFF_END_SENT)) {
                FR_ACTIVE = 0;
                ((void (*)(u8, u8))ADDR_BtlController_EmitEndLinkBattle)(0, *(volatile u8 *)ADDR_gBattleOutcome);
                ((void (*)(u8))ADDR_MarkBattlerForControllerExec)(0);
                MB8(MB_OFF_END_SENT) = 1;
                return;
            }
        }
    }
#ifdef FR_RADICAL_RED
    /* trap C: Radical Red's EndOfBattleThings ends with "gBattleTypeFlags = 0" unless bit 0x400 is set. It runs inside this
     * function after a win, and inside Radical Red's HandleEndTurn_BattleLost (before this one) after a loss. The player
     * controller's end of a link battle still needs LINK, or one game closes the link and the other waits: in a pair battle the
     * flags it started with are put back (start_pair / start_multi set them, the link layer adds IS_MASTER on the master) */
    /* The Final Duel lost by the master: HandleEndTurn_BattleLost has already zeroed the flags, so endlinkbattle
     * reached only the master's own controller and the slave waited in the battle. The duel's flags (start_duel) go back before the
     * link end script runs; a win still has them here and is left as it was */
    if (MB8(MB_OFF_VL_ACTIVE) && MB8(MB_OFF_PB_DUEL) && !FR_FLAGS && *(volatile u8 *)ADDR_gBattleOutcome == 2 /* B_OUTCOME_LOST */)
        FR_FLAGS = GAME_BT_LINK | GAME_BT_TRAINER | GAME_BT_LINK_IN_BATTLE | (is_master() ? GAME_BT_IS_MASTER : 0)
                   | (MB8(MB_OFF_PB_DUEL) == 2 ? GAME_BT_DOUBLE : 0);
    if (PAIR_ON) {
        u32 flags = GAME_BT_DOUBLE | GAME_BT_LINK | GAME_BT_MULTI | GAME_BT_LINK_IN_BATTLE;

        if (is_master())
            flags |= GAME_BT_IS_MASTER;
        if (!MB8(MB_OFF_PB_WILD))
            flags |= GAME_BT_TRAINER;
        if (!FR_FLAGS)
            FR_FLAGS = flags;
        orig_finish();
        if (!FR_FLAGS)
            FR_FLAGS = flags;
        return;
    }
#endif
    orig_finish();
}
/* The two pool words of SetLinkBattleEndCallbacks that hold CB2_InitEndLinkBattle. A link battle ends on the VS screen again, with
 * the outcome word and both teams' balls: five seconds a battle alone does not have (Emerald leaves them out by itself). The pair
 * battle goes straight to that screen's last step, the engine's own: back to gMain.savedCallback, the quest log's event, the frees.
 * The screen is black and the cable closed here, so each game does it on its own. The battle's sprites and tasks go first, as in
 * CB2_InitEndLinkBattle: that last step still animates one frame after the frees. That screen's start also turned off the HBlank
 * interrupt and cleared the scanline effect: on the way to the map (or the whiteout) the game does both by itself, as after a battle
 * alone (FieldClearVBlankHBlankCallbacks, ResumeMap). The Final Duel keeps the screen. */
void end_link(void)
{
    if (!PAIR_ON) {
        ((VoidFn)ADDR_CB2_InitEndLinkBattle)();
        return;
    }
    ((VoidFn)ADDR_ResetSpriteData)();
    ((VoidFn)ADDR_ResetTasks)();
    *(volatile u8 *)ADDR_gBattleCommunication = 2;
    ((SetCb2Fn)ADDR_SetMainCallback2)((VoidFn)ADDR_CB2_EndLinkBattle);
}
#elif COOP_PART == COOP_PART_BALL_USE
/* BattleUseFunc_PokeBallEtc, rewritten whole (its first 8 bytes split a BL): "not the time" when a rule refuses the throw,
 * "box full" when there is no room, otherwise the Ball is spent and the bag closes into the throw. In the wild pair battle the
 * room is the thrower's own (their party outside the battle and this game's PC), as in Emerald. */
#define FR_FONT_NORMAL 2

void wild_ball_use(u8 taskId)
{
    u8 full;

    if ((MB8(MB_OFF_XFLAGS) & XF_NO_CATCH)
        || (wild_on() && (MB8(MB_OFF_RULES) & RULE_ONE) && mon_hp(0) != 0 && mon_hp(3) != 0)) {
        ((void (*)(u8, u8))ADDR_PrintNotTheTimeToUseThat)(taskId, 0);
        return;
    }
    if (wild_on())
        full = MB8(MB_OFF_PARTY_N_A + (MB8(MB_OFF_VL_ID) & 1)) >= PARTY_SIZE && ((U8Fn)ADDR_IsPokemonStorageFull)();
    else
        full = ((U8Fn)ADDR_IsPlayerPartyAndPokemonStorageFull)();
    if (full) {
        ((void (*)(u8, u8, const u8 *, TaskFn))ADDR_DisplayItemMessageInBag)(taskId, FR_FONT_NORMAL,
            (const u8 *)ADDR_gText_BoxFull, (TaskFn)ADDR_Task_ReturnToBagFromContextMenu);
        return;
    }
    ((u8 (*)(u16, u16))ADDR_RemoveBagItem)(*(volatile u16 *)ADDR_gSpecialVar_ItemId, 1);
    ((VoidFn)ADDR_Bag_BeginCloseWin0Animation)();
    ((TaskFn)ADDR_ItemMenu_StartFadeToExitCallback)(taskId);
}
#elif COOP_PART == COOP_PART_CATCH
__attribute__((naked)) static void orig_catch_dexinfo(void)
{
#ifdef GAME_CFRU_Cmd_displaydexinfo /* CFRU hooked the entry (game_syms.h): its replacement, with its own veneer register */
    asm volatile(GAME_CFRU_Cmd_displaydexinfo);
#else
    asm volatile("push {r4, r5, lr}\n\tsub sp, #24\n\tldr r0, =%c0\n\tmov r1, #11\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gEnemyParty), "i"((ADDR_Cmd_displaydexinfo + 8) | 1));
#endif
}
__attribute__((naked)) static void orig_catch_nick(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, sl\n\tmov r6, r9\n\tmov r5, r8\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_trygivecaughtmonnick + 8) | 1));
}
__attribute__((naked)) static void orig_catch_give(void)
{
#ifdef GAME_CFRU_GIVE_CAUGHT /* CFRU's own command (Radical Red): see GAME_ORIG_BALL */
    asm volatile("push {r3, r4, r5, r6, r7, lr}\n\tldr r3, =%c0\n\tbl 1f\n\tmovs r4, r0\n\t"
                 "ldr r3, =%c1\n\tbx r3\n1:\tbx r3\n\t.ltorg"
                 : : "i"(GAME_CFRU_CAUGHT_MON | 1), "i"((GAME_CFRU_GIVE_CAUGHT + 8) | 1));
    return;
#endif
#ifdef GAME_CFRU_GIVE /* CFRU's own command (push {r4-r7, lr}; sub sp, #20; bl <side helper>), the call replayed through a register */
    asm volatile("push {r4, r5, r6, r7, lr}\n\tsub sp, #20\n\tldr r3, =%c0\n\tbl 1f\n\tb 2f\n1:\tbx r3\n2:\tldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(GAME_CFRU_CATCH_SIDE | 1), "i"((GAME_CFRU_GIVE + 8) | 1));
#else
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, r9\n\tmov r6, r8\n\tpush {r6, r7}\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_givecaughtmon + 8) | 1));
#endif
}
#elif COOP_PART == COOP_PART_TR_MENU
#define FR_MENU_FONT 2 /* FONT_NORMAL (pokefirered include/text.h) */

/* Our menu, as FireRed's DrawVerticalMultichoiceMenu draws a script multichoice (pokefirered src/script_menu.c): the labels Lua
 * wrote in TR_TEXT, one after another, and the native input task (tMultichoiceId 0xFF: no help text) */
static void tr_menu(u8 count)
{
    struct MenuAction actions[MENU_MAX];
    const u8 *p = (const u8 *)TEXT_PTR;
    int width = 0, w;
    u8 i, win, task;

    if (count > MENU_MAX)
        count = MENU_MAX;
    for (i = 0; i < count; i++) {
        actions[i].text = p;
        actions[i].fn = 0;
        w = ((int (*)(u8, const u8 *, s16))ADDR_GetStringWidth)(FR_MENU_FONT, p, 0);
        if (w > width)
            width = w;
        while (*p != TEXT_EOS)
            p++;
        p++;
    }
    /* GetMCWindowHeight: 2 rows per item up to 3, then one less */
    win = ((u8 (*)(u8, u8, u8, u8))ADDR_CreateWindowFromRect)(MENU_LEFT, MENU_TOP, (width + 9) / 8 + 1,
                                                             count <= 3 ? count * 2 : count * 2 - 1);
    ((void (*)(u8, u8))ADDR_SetStandardWindowBorderStyle)(win, 0);
    ((void (*)(u8, u8, u8, u8, u8, u8, const struct MenuAction *, u8, u8))ADDR_MultichoiceList_PrintItems)(
        win, FR_MENU_FONT, 8, 2, 14, count, actions, 0, 2);
    ((u8 (*)(u8, u8, u8, u8, u8, u8, u8))ADDR_Menu_InitCursor)(win, FR_MENU_FONT, 0, 2, 14, count, 0);
    ((void (*)(u8))ADDR_ScheduleBgCopyTilemapToVram)(0);
    *(volatile u8 *)ADDR_sProcessInputDelay = 0;
    SPECIAL(ADDR_gSpecialVar_Result) = 0xFF;
    task = ((CreateTaskFn)ADDR_CreateTask)((TaskFn)ADDR_Task_HandleMultichoiceInput, 80);
    TASK_DATA(task, 4) = 0;           /* B cancels (answer 127) */
    TASK_DATA(task, 5) = count > 3;   /* wraps around */
    TASK_DATA(task, 6) = win;
    TASK_DATA(task, 7) = 0xFF;        /* no multichoice id: MultiChoicePrintHelpDescription prints nothing */
}

/* The trade bag. FireRed has no Quiz Lady bag; the nearest native one is the bag the Pokemon Storage PC opens to give
 * an item to a boxed Pokemon (pokefirered src/item_menu.c, ITEMMENULOCATION_PCBOX): A on an item closes the bag with
 * gSpecialVar_ItemId set, B closes it with ITEM_NONE, and the bag itself refuses key items, HMs and Mail ("can't be held").
 * It returns through gBagMenuState.bagCallback: here the field and our script (FieldCB_ContinueScript fades in and enables it). */
#define FR_BAG_PCBOX 4 /* ITEMMENULOCATION_PCBOX */
#define FR_BAG_LAST  3 /* OPEN_BAG_LAST: the pocket the bag showed last */

static void tr_bag_open(void)
{
    SPECIAL(ADDR_gSpecialVar_ItemId) = 0;
    SPECIAL(ADDR_gSpecialVar_Result) = 1; /* the answer is gSpecialVar_ItemId (tr_finish) */
    ((void (*)(u8, u8, u32))ADDR_GoToBagMenu)(FR_BAG_PCBOX, FR_BAG_LAST, ADDR_CB2_ReturnToFieldContinueScript);
}

/* push {r4,lr}; bl ResetTasks; ldr r4,=gStorage: the copy makes the call itself and goes on after the 8 bytes */
__attribute__((naked)) static void orig_tr_bag_pc(void)
{
    asm volatile("push {r4, lr}\n\tldr r3, =%c0\n\tbl 1f\n\tldr r4, =%c1\n\t"
                 "ldr r3, =%c2\n\tbx r3\n1:\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_ResetTasks), "i"(ADDR_gStorage), "i"((ADDR_CB2_ReturnToPokeStorage + 8) | 1));
}

/* CB2_ReturnToPokeStorage. The give bag's TM Case and Berry Pouch go back to the PC whatever the player does there: a TM or a
 * berry chosen (Task_SelectedTMHM_GivePC, Task_ContextMenu_FromPokemonPC), or the bag reopened on B
 * (ReturnToBagMenuFromSubmenu_PCBox, whose bag then also closes into the PC). During the trade bag they go to the script. */
void tr_bag_pc(void)
{
    if (MB8(MB_OFF_TR_WAIT) == TR_BAG && tr_running())
        ((VoidFn)ADDR_CB2_ReturnToFieldContinueScript)();
    else
        orig_tr_bag_pc();
}
#elif COOP_PART == COOP_PART_SAVE
static u8 save_wait(void)
{
    u8 st = MB8(MB_OFF_SV_STATE);

    if (st == SV_GO) { /* the save runs inside the call; IDLE afterwards tells Lua that gSaveAttemptStatus is final */
        st = ((U8Fn)ADDR_SaveDialogCB_DoSave)();
        MB8(MB_OFF_SV_STATE) = SV_IDLE;
        return st;
    }
    if (st != SV_ASK || (*(volatile u16 *)(ADDR_gMain + 0x2E) & KEY_B)) { /* cancelled (Lua, or B while waiting) */
        MB8(MB_OFF_SV_STATE) = SV_IDLE;
        ((VoidFn)ADDR_CloseSaveStatsWindow_)();
        ((VoidFn)ADDR_CloseSaveMessageWindow)();
        return SAVE_CANCELED; /* SAVECB_RETURN_CANCEL */
    }
    return SAVE_IN_PROGRESS; /* SAVECB_RETURN_CONTINUE */
}

/* hook (entry SaveDialogCB_PrintSavingDontTurnOffPower, rewritten whole: its first 8 bytes hold a BL): the same quest-log save
 * and message; with a partner, the save waits behind it */
u8 save_message(void)
{
    u8 paired = MB32(MB_OFF_MAGIC) == MB_MAGIC && MB8(MB_OFF_SV_PAIRED);

    MB8(MB_OFF_SV_STATE) = paired ? SV_ASK : SV_IDLE;
    ((VoidFn)ADDR_SaveQuestLogData)();
    ((void (*)(const u8 *, u8 (*)(void)))ADDR_PrintSaveTextWithFollowupFunc)((const u8 *)ADDR_gText_SavingDontTurnOff,
        paired ? save_wait : (u8 (*)(void))ADDR_SaveDialogCB_DoSave);
    return SAVE_IN_PROGRESS;
}
#elif COOP_PART == COOP_PART_STARTER
/* Oak's lab: each ball is a field script that asks "So, you want the <starter>?" with the script yes/no
 * (Task_YesNoMenu_HandleInput, a task of callback2; callback1 runs first). Lua sets PICK_REFUSE while this player's cursor is
 * on YES: 1 = the claim on that ball is not granted yet (A waits), 2 = the partner has that ball (A refused with the native
 * "no" sound). The balls themselves stay; STARTER_TAKEN is not read here (the confirm is the only way to take one). */
static void starter_refuse(void)
{
    volatile u16 *keys = (volatile u16 *)(ADDR_gMain + 0x2E); /* gMain.newKeys */
    u8 refuse = MB8(MB_OFF_PICK_REFUSE);

    if (!refuse || !(*keys & KEY_A))
        return;
    *keys &= ~KEY_A;
    if (refuse == 2)
        ((void (*)(u16))ADDR_PlaySE)(GAME_SE_FAILURE);
}
#elif COOP_PART == COOP_PART_SERVICES
/* the partner's game plays this game's service animation. Lua (lib/npcs.lua) writes SVC_REQ when the other player's nurse
 * heal runs and holds the controls with SVC_HOLD (a frame countdown) while the effect lasts. The effect is the field effect
 * FLDEFF_POKECENTER_HEAL: its task puts the balls and the monitor at fixed screen spots (data 2..5), so a partner who stands
 * elsewhere gets them moved by the tiles between the two players. Cosmetic: no party, money, flag or script is touched (the
 * game's own heal is in the script, which this game does not run). Its jingle is kept: PlayFanfare stops the music and a task
 * lets it go on, and SVC_ABORT (the map changed first, which kills that task) lets it go on here too (m4aMPlayContinue is a
 * no-op on a track that is playing). */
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
            u32 lent = SVC_PAL_SLOT(SVC_PAL_GENERAL) == 0xFF;

            ((u32 (*)(u8))ADDR_FieldEffectStart)(SVC_FLDEFF_HEAL);
            if (lent) /* FireRed's effect sprites use the balls' palette only: what the script lent is not left loaded */
                ((void (*)(u16))ADDR_FreeSpritePaletteByTag)(SVC_PAL_GENERAL);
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
/* ---- design A: the start ---- */
#define FR_BS_MULTIPLAYER_ID 0xB5  /* gBattleStruct->multiplayerId */
#define FR_BS_LINK_HEADER    0x184 /* gBattleStruct->multiBuffer.linkBattlerHeader (31 bytes) */
#define FR_BLOCK_STRIDE      0x100 /* gBlockRecvBuffer[i] */
#define FR_LINKTYPE_BATTLE   0x2211
#define FR_VERSION_FIRE_RED  4
#define FR_LANGUAGE          2     /* LANGUAGE_ENGLISH */

/* Pool word in CB2_InitBattle: CB2_PreInitMultiBattle. For the pair battle no showcase and no link close: on to
 * CB2_InitBattleInternal once the link players are in. */
void pre_init(void)
{
    if (!PAIR_ON) {
        ((VoidFn)ADDR_CB2_PreInitMultiBattle)();
        return;
    }
    ((VoidFn)ADDR_RunTasks)();
    ((VoidFn)ADDR_AnimateSprites)();
    ((VoidFn)ADDR_BuildOamBuffer)();
    if (*(volatile u8 *)ADDR_gReceivedRemoteLinkPlayers && ((U8Fn)ADDR_IsLinkTaskFinished)())
        ((SetCb2Fn)ADDR_SetMainCallback2)((VoidFn)ADDR_CB2_InitBattleInternal);
}

static void copy_bytes(volatile u8 *d, const volatile u8 *s, u32 n)
{
    while (n--)
        *d++ = *s++;
}

/* gLinkPlayers[i] becomes a trainer: its name, battler id and a FireRed version (no Ruby/Sapphire special case) */
static void set_virtual_player(u8 i, u8 id, u16 trainer)
{
    u32 lp = FR_LP(i);

    copy_bytes((volatile u8 *)(lp + 8), (const volatile u8 *)(ADDR_gTrainers + trainer * TRAINER_SIZE + 4), 8);
    *(volatile u8 *)(lp + 8 + 7) = TEXT_EOS;
    *(volatile u16 *)(lp + 0x18) = id;
    *(volatile u8 *)(lp + 0x13) = 0;
    *(volatile u16 *)(lp + 0x1A) = FR_LANGUAGE;
    *(volatile u16 *)lp = FR_VERSION_FIRE_RED;
}

/* In the wild pair battle a link player's name is its wild Pokemon's (as Emerald's matchup screen), cut to the 7 it holds */
static void wild_player_name(u8 i, volatile u32 *mon)
{
    u8 nick[12];

    ((GetMonFn)ADDR_GetMonData3)(mon, MON_DATA_NICKNAME, nick);
    nick[7] = TEXT_EOS;
    copy_bytes((volatile u8 *)(FR_LP(i) + 8), nick, 8);
}

/* The master creates both parties, each into the half of the battler its trainer stands on (FR_HALF). A lone trainer's whole party is
 * split across both halves (PB_LONE 1, Emerald's spread) or in its order (PB_LONE 2, the rival). */
static void build_enemy_party(void)
{
    u32 tmp[3 * POKEMON_SIZE / 4];
    u8 i, n;

    if (MB8(MB_OFF_PB_LONE)) {
        n = FR_CREATE_PARTY(FR_SHOW_A);
        if (MB8(MB_OFF_PB_LONE) == 2)
            split_party(n);
        else
            spread_lone_party();
        return;
    }
    FR_CREATE_PARTY(FR_HALF(3) ? FR_SHOW_A : FR_SHOW_B); /* the party of slots 3-5 */
    for (i = 0; i < 3; i++)
        move_mon(tmp + i * (POKEMON_SIZE / 4), ENEMY_MON(i));
    FR_CREATE_PARTY(FR_HALF(3) ? FR_SHOW_B : FR_SHOW_A);
    for (i = 0; i < 3; i++)
        move_mon(ENEMY_MON(3 + i), tmp + i * (POKEMON_SIZE / 4));
}

static u8 all_blocks(void) { return (((U8Fn)ADDR_GetBlockReceivedStatus)() & 3) == 3; }

static void send_block(u32 src, u16 size)
{
    ((u8 (*)(u8, u32, u16))ADDR_SendBlock)(((U8Fn)ADDR_BitmaskAllOtherLinkPlayers)(), src, size);
}

/* The VS screen's balls (InitLinkBattleVsScreen data[3] and data[4]: 6 bits per link id, 2 per Pokemon, 01 healthy, 11 fainted,
 * 00 none). The players' own come from BufferPartyVsScreenHealth_AtStart (bits 0-5 of the header's flags); the foes' count is
 * not known to the slave yet, so the master puts it in the free bits 6-9 of its own flags, which travel with the header. */
static u8 foe_count(u8 first)
{
    GetMonFn get = (GetMonFn)ADDR_GetMonData3;
    u8 i, n = 0;

    for (i = first; i < first + 3; i++)
        if (get(ENEMY_MON(i), MON_DATA_SPECIES, NULL))
            n++;
    return n;
}

static void vs_foe_counts(volatile u8 *bs)
{
    volatile u8 *h = bs + FR_BS_LINK_HEADER + 2;
    u16 flags = (u16)(h[0] | h[1] << 8);

    flags = (flags & 0x3F) | (u16)(foe_count(FR_HALF(3)) << 6) | (u16)(foe_count(FR_HALF(1)) << 8);
    h[0] = (u8)flags;
    h[1] = (u8)(flags >> 8);
}

static u16 vs_foe_balls(u8 n)
{
    return 0x15 >> (6 - 2 * n); /* 01 per Pokemon: 0, 1, 5, 0x15 */
}

static void vs_balls(u8 task, u32 recv0, u32 recv1)
{
    u16 f0 = *(volatile u16 *)(recv0 + 2), f1 = *(volatile u16 *)(recv1 + 2);
    u8 cntA = (f0 >> 6) & 3, cntB = (f0 >> 8) & 3; /* the master's: ids 3 and 1 */

    TASK_DATA(task, 3) = (f0 & 0x3F) | (f1 & 0x3F) << 6;
    TASK_DATA(task, 4) = vs_foe_balls(cntB) | vs_foe_balls(cntA) << 6;
}

/* Pool word in CB2_InitBattleInternal: CB2_HandleStartMultiBattle. For the pair battle, Emerald's
 * CB2_HandleStartMultiPartnerBattle shape with FireRed's functions: the two trainers become link players 2 and 3, the players'
 * parties are swapped in halves, the master's enemy party goes to the slave. */
void start_multi(void)
{
    u8 me, partner, task;
    u32 party = ADDR_gPlayerParty, enemy = ADDR_gEnemyParty, recv_me, recv_partner;
    volatile u8 *bs;

    if (!PAIR_ON) {
        ((VoidFn)ADDR_CB2_HandleStartMultiBattle)();
        return;
    }
    me = ((U8Fn)ADDR_GetMultiplayerId)();
    partner = me ^ 1;
    recv_me = ADDR_gBlockRecvBuffer + me * FR_BLOCK_STRIDE;
    recv_partner = ADDR_gBlockRecvBuffer + partner * FR_BLOCK_STRIDE;
    bs = *(volatile u8 *volatile *)ADDR_gBattleStruct;
    bs[FR_BS_MULTIPLAYER_ID] = me;
    ((VoidFn)ADDR_RunTasks)();
    ((VoidFn)ADDR_AnimateSprites)();
    ((VoidFn)ADDR_BuildOamBuffer)();
    switch (BCOMM(0)) {
    case 0:
        if (!((U8Fn)ADDR_IsDma3ManagerBusyWithBgCopy)()) {
            ((TaskFn)ADDR_ShowBg)(0);
            ((TaskFn)ADDR_ShowBg)(1);
            ((TaskFn)ADDR_ShowBg)(2);
            ((TaskFn)ADDR_ShowBg)(3);
            ((VoidFn)ADDR_BattleInterfaceSetWindowPals)();
            BCOMM(0) = 1;
        }
        break;
    case 1:
        if (*(volatile u8 *)ADDR_gReceivedRemoteLinkPlayers && ((U8Fn)ADDR_IsLinkTaskFinished)()) {
            *(volatile u16 *)(FR_LP(0) + 0x18) = 0;
            *(volatile u16 *)(FR_LP(1) + 0x18) = 2;
            /* TryReceiveLinkBattleData drops every battle block unless gLinkPlayers[0].linkType is LINKTYPE_BATTLE (the cable
             * club writes it the same way) */
            *(volatile u16 *)(FR_LP(0) + 0x14) = FR_LINKTYPE_BATTLE;
            set_virtual_player(2, 1, FR_SHOW_B);
            set_virtual_player(3, 3, FR_SHOW_A);
#ifdef FR_RADICAL_RED
            /* trap A: Radical Red's BuildTrainerPartySetup clears DOUBLE when the enemy party it sees has fewer than two viable
             * Pokemon, and in a pair battle the party is built here, after it, on both games */
            FR_FLAGS |= GAME_BT_DOUBLE;
#endif
            if (MB8(MB_OFF_PB_WILD)) { /* start_wild_party made both parties; the VS screen names the wild Pokemon */
                wild_player_name(2, ENEMY_MON(3));
                wild_player_name(3, ENEMY_MON(0));
            } else if (me == 0) {
                build_enemy_party();
            }
            bs[FR_BS_LINK_HEADER] = 0; /* version signature 0x300, as Emerald's partner start */
            bs[FR_BS_LINK_HEADER + 1] = 3;
            ((VoidFn)ADDR_BufferPartyVsScreenHealth_AtStart)();
            if (me == 0)
                vs_foe_counts(bs);
            ((VoidFn)ADDR_SetPlayerBerryDataInBattleStruct)();
            send_block((u32)bs + FR_BS_LINK_HEADER, 31);
            BCOMM(0) = 2;
        }
        break;
    case 2:
        if (all_blocks()) {
            ((VoidFn)ADDR_ResetBlockReceivedFlags)();
            if (me == 0)
                FR_FLAGS |= GAME_BT_IS_MASTER; /* instead of LinkBattleComputeBattleTypeFlags */
            ((VoidFn)ADDR_SetAllPlayersBerryData)();
            task = ((CreateTaskFn)ADDR_CreateTask)((TaskFn)ADDR_InitLinkBattleVsScreen, 0);
            TASK_DATA(task, 1) = 0x10E;
            TASK_DATA(task, 2) = 0x5A;
            TASK_DATA(task, 5) = 0;
            vs_balls(task, ADDR_gBlockRecvBuffer, ADDR_gBlockRecvBuffer + FR_BLOCK_STRIDE);
            BCOMM(0) = 3;
        }
        break;
    case 3:
        if (((U8Fn)ADDR_IsLinkTaskFinished)()) {
            send_block(party, 2 * POKEMON_SIZE);
            BCOMM(0) = 4;
        }
        break;
    case 4:
        if (all_blocks()) {
            ((VoidFn)ADDR_ResetBlockReceivedFlags)();
            copy_bytes((volatile u8 *)party, (const volatile u8 *)(me ? recv_partner : recv_me), 2 * POKEMON_SIZE);
            copy_bytes((volatile u8 *)(party + 3 * POKEMON_SIZE), (const volatile u8 *)(me ? recv_me : recv_partner),
                       2 * POKEMON_SIZE);
            BCOMM(0) = 5;
        }
        break;
    case 5:
        if (((U8Fn)ADDR_IsLinkTaskFinished)()) {
            /* the slave's own third Pokemon is still at slot 2: case 4 wrote slots 0-1 and 3-4 only */
            send_block(party + 2 * POKEMON_SIZE, POKEMON_SIZE);
            BCOMM(0) = 6;
        }
        break;
    case 6:
        if (all_blocks()) {
            ((VoidFn)ADDR_ResetBlockReceivedFlags)();
            copy_bytes((volatile u8 *)(party + 2 * POKEMON_SIZE), (const volatile u8 *)(me ? recv_partner : recv_me), POKEMON_SIZE);
            copy_bytes((volatile u8 *)(party + 5 * POKEMON_SIZE), (const volatile u8 *)(me ? recv_me : recv_partner), POKEMON_SIZE);
            BCOMM(0) = 7;
        }
        break;
    case 7: case 9: case 11:
        if (((U8Fn)ADDR_IsLinkTaskFinished)()) {
            send_block(enemy + (BCOMM(0) - 7) * POKEMON_SIZE, 2 * POKEMON_SIZE);
            BCOMM(0)++;
        }
        break;
    case 8: case 10: case 12:
        if (all_blocks()) {
            ((VoidFn)ADDR_ResetBlockReceivedFlags)();
            if (me != 0)
                copy_bytes((volatile u8 *)(enemy + (BCOMM(0) - 8) * POKEMON_SIZE), (const volatile u8 *)ADDR_gBlockRecvBuffer,
                           2 * POKEMON_SIZE);
            BCOMM(0)++;
        }
        break;
    case 13:
        ((VoidFn)ADDR_CalculatePlayerPartyCount)();
        ((VoidFn)ADDR_CalculateEnemyPartyCount)();
        ((VoidFn)ADDR_InitBattleControllers)();
        BCOMM(1) = 0;
        BCOMM(2) = 0;
        BCOMM(0) = 14;
        break;
    case 14:
        if (((u8 (*)(volatile u8 *, volatile u8 *))ADDR_BattleInitAllSprites)(&BCOMM(1), &BCOMM(2)))
            BCOMM(0) = 15;
        break;
    case 15: /* the VS screen's own slide (some 47 frames) moves the backgrounds and the letters the battle's intro takes over */
        if (!((u8 (*)(u32))ADDR_FuncIsActiveTask)(ADDR_InitLinkBattleVsScreen)) {
            *(volatile u32 *)ADDR_gPreBattleCallback1 = *(volatile u32 *)ADDR_gMain;
            *(volatile u32 *)ADDR_gMain = ADDR_BattleMainCB1;
            ((SetCb2Fn)ADDR_SetMainCallback2)((VoidFn)ADDR_BattleMainCB2);
            FR_FLAGS |= GAME_BT_LINK_IN_BATTLE;
        }
        break;
    }
}

/* Pool word in BeginBattleIntro: BattleIntroGetMonsData (only the master's battle script runs it). It asks each battler's controller for
 * its Pokemon and waits for both games' answer, battler by battler: over two seconds with the cable. start_multi has just left the same
 * two parties in both games, so the master asks its own four controllers, without the cable (the LINK flag is what sends a command
 * through it) and all in one frame. The slave takes no part: it only ever answered this command. */
void intro_mons(void)
{
    u32 flags = FR_FLAGS;
    u8 b;

    if (!PAIR_ON) {
        ((VoidFn)ADDR_BattleIntroGetMonsData)();
        return;
    }
    FR_FLAGS = flags & ~GAME_BT_LINK;
    for (b = 0; b < 4; b++) {
        FR_ACTIVE = b;
        ((void (*)(u8, u8, u8))ADDR_BtlController_EmitGetMonData)(0, 0, 0); /* buffer A, REQUEST_ALL_BATTLE */
        EXEC_FLAGS |= 1u << b;
        ((VoidFn)((volatile u32 *)ADDR_gBattlerControllerFuncs)[b])();
    }
    FR_FLAGS = flags;
    *(volatile u32 *)ADDR_gBattleMainFunc = ADDR_BattleIntroPrepareBackgroundSlide;
}

/* Pool word in InitLinkBtlControllers: SetControllerToLinkOpponent. In the pair battle the master's opponents are the AI */
void ctrl_link_opp(void)
{
    if (PAIR_ON && is_master())
        ((VoidFn)ADDR_SetControllerToOpponent)();
    else
        ((VoidFn)ADDR_SetControllerToLinkOpponent)();
}

/* ---- design A: the ack (3.4) ----
 * Replaces OpponentBufferExecCompleted (entry hook): in a link battle the AI's "finished" goes over the cable as every other
 * controller's does (Emerald's version of the function); otherwise the original. */
void opp_exec_completed(void)
{
    u8 b = FR_ACTIVE, player;

    ((volatile u32 *)ADDR_gBattlerControllerFuncs)[b] =
        (FR_FLAGS & (GAME_BT_LINK | GAME_BT_IS_MASTER)) == GAME_BT_LINK ? ADDR_LinkOpponentBufferRunCommand
                                                                         : ADDR_OpponentBufferRunCommand;
    if (FR_FLAGS & GAME_BT_LINK) {
        player = ((U8Fn)ADDR_GetMultiplayerId)();
        ((void (*)(u8, u16, u8 *))ADDR_PrepareBufferDataTransferLink)(2, 4, &player);
        *(volatile u8 *)(ADDR_gBattleBufferA + b * CTRL_BUFFER_SIZE) = CTRL_NOP;
    } else {
        EXEC_FLAGS &= ~(1u << b);
    }
}

#ifdef GAME_CFRU
/* ---- CFRU ----
 * Replaces LinkOpponentBufferExecCompleted (entry hook). CFRU's HandleDataTransfer, hooked into the Opponent's and the
 * LinkOpponent's data-transfer handlers, completes every opponent-side battler of a link battle through this function. On the
 * master the pair battle's opponents are Opponent controllers (the AI, ctrl_link_opp's own rule): the original would turn them
 * into LinkOpponents waiting for a master that is themselves, so they complete as an Opponent. Elsewhere: the original, written
 * out (opp_exec_completed's with the LinkOpponent's run command). */
void link_opp_exec_completed(void)
{
    u8 b = FR_ACTIVE, player;

    if (PAIR_ON && is_master()) {
        opp_exec_completed();
        return;
    }
    ((volatile u32 *)ADDR_gBattlerControllerFuncs)[b] = ADDR_LinkOpponentBufferRunCommand;
    if (FR_FLAGS & GAME_BT_LINK) {
        player = ((U8Fn)ADDR_GetMultiplayerId)();
        ((void (*)(u8, u16, u8 *))ADDR_PrepareBufferDataTransferLink)(2, 4, &player);
        *(volatile u8 *)(ADDR_gBattleBufferA + b * CTRL_BUFFER_SIZE) = CTRL_NOP;
    } else {
        EXEC_FLAGS &= ~(1u << b);
    }
}

/* Replaces SetLinkPartnerMonData (entry hook). CFRU's in-battle form changes (Mega Evolution) reach the controllers as
 * SetMonData REQUEST_FORM_CHANGE_BATTLE (FireRed's REQUEST_TOUGH_RIBBON_BATTLE id, 59), and CFRU hooks that case in the Player's,
 * Opponent's and LinkOpponent's SetMonData, not in the LinkPartner's: in a pair battle the partner's battler is a LinkPartner on
 * each game, so the partner's game kept the base species in its party and drew it. That case runs CFRU's HandleFormChange here, as
 * CFRU's own hooks do (it reads gActiveBattler and its buffer); every other request is the original. */
#define FR_REQUEST_FORM_CHANGE 59
/* push {r4-r7,lr}; mov r7,r10; mov r6,r9; mov r5,r8 */
__attribute__((naked)) static void orig_lp_set_mon(__attribute__((unused)) u8 mon)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, r10\n\tmov r6, r9\n\tmov r5, r8\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg"
                 : : "i"((GAME_CFRU_LP_SET_MON + 8) | 1));
}

void lp_set_mon(u8 mon)
{
    if (*(volatile u8 *)(ADDR_gBattleBufferA + FR_ACTIVE * CTRL_BUFFER_SIZE + 1) == FR_REQUEST_FORM_CHANGE) {
        ((VoidFn)GAME_CFRU_FORM_CHANGE)();
        return;
    }
    orig_lp_set_mon(mon);
}

#ifdef GAME_CFRU_EXP_XFER
/* Word hook on CFRU getexp's one PrepareBufferDataTransfer call (tools/games/rr41.mjs CFRU_EXP_XFER), the 6-byte
 * CONTROLLER_EXPUPDATE transfer to the battler getexp chose (expGetterBank, gBattleStruct + 0x8F, already in gActiveBattler; the
 * MarkBattlerForControllerExec after it reads gActiveBattler back). CFRU chooses battler 2 for the slave's mon on the field: in the
 * pair battle only the slave's copy then gained the EXP, and the level-up's battle data from the master wrote the old values back. As the reference's Cmd_getexp hook does (patches/coop.c lvl_getexp), the master sends every EXP update to its battler 0,
 * which applies it to the master's copy; the slave's level box and move prompts still open in the slave's game (lvl_box, lvl_learn,
 * lvl_stop on FireRed's commands, which CFRU's table keeps). */
#define FR_CONTROLLER_EXPUPDATE 25
#define FR_BS_EXP_BANK          0x8F
void exp_xfer(u8 buf, volatile u8 *data, u16 size)
{
    if (FR_PAIR_BATTLE && !(MB8(MB_OFF_VL_ID) & 1) && data[0] == FR_CONTROLLER_EXPUPDATE) {
        FR_ACTIVE = 0;
        *(volatile u8 *)(*(volatile u32 *)ADDR_gBattleStruct + FR_BS_EXP_BANK) = 0;
    }
    ((void (*)(u8, volatile u8 *, u16))ADDR_PrepareBufferDataTransfer)(buf, data, size);
}
#endif

#if defined(GAME_CFRU_SHARE_FLAG) && defined(GAME_CFRU_SHARE_MON) && defined(GAME_RR_FLAG_EXP_SHARE)
/* The Exp. Share per player (the orchestrator's decision): Radical Red's share is a key item that toggles flag 0x906, and
 * CFRU's getexp gives the share's EXP to every Pokémon of the party range (party_range widens it to the six in the pair battle) when
 * the master's flag is on. In the pair battle the master's slots 0-2 are its own player's and 3-5 the partner's; the partner's flag
 * comes in the "ps" message (lib/pair.lua) and lib/coop.lua writes it as XFLAGS bit XF_SHARE_B. share_flag (word hook on the pass's
 * FlagGet) runs the pass when either player's share is on. The pass only switches the share on: it stops at the first non-participant
 * it would share with, or at the first empty slot, so with fewer than three Pokémon in the master's half it never reaches the
 * partner's (a hook that made the master's Pokémon read as eggs left "B's share only" with no share at all; measured). getexp's
 * per-Pokémon step then gives the share's EXP to every non-participant that is not an egg, through GetMonData in r6: share_mon (word
 * hook on that word) answers "egg" for a non-participant (gBattleStruct + 0x53 bit 0 clear, the bit the step tests next) of the
 * player whose share is off; a participant gets its EXP as always. Each row is that one pool word (a private generator): getexp keeps
 * GetMonData in r6 from that word only for this step. Alone, or in the slave's game, both forward. */
#define FR_MON_DATA_IS_EGG 45
#define FR_SHARE_MASTER    (FR_PAIR_BATTLE && !(MB8(MB_OFF_VL_ID) & 1))
#define FR_SHARE_MINE()    (((u8 (*)(u16))ADDR_FlagGet)(GAME_RR_FLAG_EXP_SHARE))
u8 share_flag(u16 id)
{
    u8 on = ((u8 (*)(u16))ADDR_FlagGet)(id);
    if (id == GAME_RR_FLAG_EXP_SHARE && FR_SHARE_MASTER && (MB8(MB_OFF_XFLAGS) & XF_SHARE_B))
        on = 1;
    return on;
}

#define FR_BS_SENT_IN      0x53 /* CFRU getexp's participant bits in gBattleStruct, bit 0 the step's Pokémon (rr41.mjs cfruShareMon) */
static u32 share_off(volatile void *mon)
{
    u32 slot = ((u32)mon - ADDR_gPlayerParty) / POKEMON_SIZE;
    return slot < 6 && !(slot < 3 ? FR_SHARE_MINE() : (MB8(MB_OFF_XFLAGS) & XF_SHARE_B));
}

u32 share_mon(volatile void *mon, int req, u8 *buf)
{
    u32 v = ((u32 (*)(volatile void *, int, u8 *))ADDR_GetMonData3)(mon, req, buf);
    if (req == FR_MON_DATA_IS_EGG && !v && FR_SHARE_MASTER
        && !(*(volatile u8 *)(*(volatile u32 *)ADDR_gBattleStruct + FR_BS_SENT_IN) & 1) && share_off(mon))
        v = 1;
    return v;
}
#endif

#if defined(GAME_CFRU_SHARE_PASS_RET) && defined(GAME_CFRU_SHARE_FLAG) && defined(GAME_CFRU_PAYDAY_NEWBS)
/* Is there a Pokémon in slots lo..lo+2 that the Exp. Share pass would stop at (and the master's own player's share is on, for lo = 0)?
 * The pass's own test, in order: stop at an empty slot; skip fainted, eggs, level 100 and participants (CFRU's unencrypted struct:
 * species +32, level +84, HP +86). */
static u32 share_half_ready(u32 lo)
{
    volatile u8 *sent = (volatile u8 *)(*(volatile u32 *)GAME_CFRU_PAYDAY_NEWBS) + GAME_CFRU_SENT_IN_OFF;
    u32 i;

    if (lo == 0 && !FR_SHARE_MINE())
        return 0;
    for (i = lo; i < lo + 3; i++) {
        volatile u8 *mon = (volatile u8 *)ADDR_gPlayerParty + i * POKEMON_SIZE;

        if (!*(volatile u16 *)(mon + 32))
            return 0;
        if (*(volatile u16 *)(mon + 86) && *(volatile u8 *)(mon + 84) < 100 && !((*sent >> i) & 1)
            && !((u32 (*)(volatile void *, int, u8 *))ADDR_GetMonData3)(mon, FR_MON_DATA_IS_EGG, 0))
            return 1;
    }
    return 0;
}
#endif

#if defined(GAME_CFRU_ITEMS_GATE_BL) && defined(GAME_CFRU_ITEMS_GATE_FN)
/* CFRU's "items cannot be used" test of the action selection (a bl hook, the return is nonzero for "cannot"). Radical Red's
 * gate has no link mask to clear (notes), so items work in the pair battle; the rule "items in wild battles only"
 * (RULE_WILD_ITEMS, lib/rules.lua) refuses them against trainers with the game's own "Items can't be used now". */
u32 items_gate(void)
{
    if (FR_PAIR_BATTLE && !MB8(MB_OFF_PB_WILD) && (MB8(MB_OFF_RULES) & RULE_WILD_ITEMS))
        return 1;
    return ((u32 (*)(void))(GAME_CFRU_ITEMS_GATE_FN | 1))();
}
#endif

#if defined(GAME_CFRU_ALLY_TAG_BL) && defined(GAME_CFRU_ALLY_NAME_BL)
/* TrySwitchInPokemon refuses the multi partner's slots (the trio's pool_is_multi says "multi": the slots a fighter may not send out)
 * through CFRU's thunk, whose non-tag branch falls into unrelated code (tools/games/rr41.mjs cfruAllyThunk). In the pair battle both
 * bl hooks take its tag branch, with FireRed's own partner name; elsewhere they call CFRU's functions. */
u8 ally_tag(void)
{
    return FR_PAIR_BATTLE ? 1 : ((u8 (*)(void))(GAME_CFRU_ALLY_TAG_FN | 1))();
}

const u8 *ally_name(void)
{
    return ((const u8 *(*)(void))(FR_PAIR_BATTLE ? GAME_CFRU_ALLY_PARTNER_NAME : GAME_CFRU_ALLY_NAME_FN | 1))();
}
#endif

#if defined(GAME_CFRU_FAINT_NONE_BL) && defined(GAME_CFRU_FAINT_AGAIN) && defined(GAME_CFRU_HIT_MARKER)
/* A faint is handled in two steps. First every absent battler with a Pokemon left gets its place back: FireRed asks HasNoMonsToSwitch's
 * entry, where pool_has_no_mons answers, but CFRU calls its own function, which counts the shared six (party_range).
 * Then the fainted-mon script runs once per battler at 0 HP: FireRed's skips the absent ones, CFRU's goes on with those it noted when they fell (GAME_CFRU_FAINT_AGAIN), so a side with nobody left got a pass of its own at
 * every later faint. With two more faints in that turn the pass took the link path, fetched the partner's pick (pool_defer) and sent
 * out an empty Pokemon. This bl hook gives the first step the pair's rule and takes a battler with nobody left out of that note: no pass,
 * as in FireRed. One that does get its place back (a Revive gave it somebody) is marked as fainted now: the link path asks
 * only the marked ones for a replacement (a wild pair's link path too). CFRU's call sets the battler alone.
 * The note stays when the battler's whole side is down. A Pokemon felled as it comes in (spikes, Stealth Rock) skips the fainted-mon
 * script: CFRU marks it absent and starts the faint handling again, where the note alone gives it that script, whose first
 * command (checkteamslost) is the only one that ends the battle. Without it the battle went on with nobody on that side. */
static u8 side_stands(u8 battler)
{
    volatile u8 *m = (volatile u8 *)(battler & 1 ? ADDR_gEnemyParty : ADDR_gPlayerParty);
    u8 i;

    for (i = 0; i < PARTY_SIZE; i++, m += POKEMON_SIZE)
        if (GAME_MON_LIVE(m))
            return 1;
    return 0;
}

u8 faint_none(u8 battler)
{
    if (!PAIR_ON)
        return orig_has_no_mons(battler, PARTY_SIZE, PARTY_SIZE);
    if (pool_has_no_mons(battler, PARTY_SIZE, PARTY_SIZE)) {
        if (side_stands(battler))
            *(volatile u8 *)(*(volatile u32 *)GAME_CFRU_NEW_BS + GAME_CFRU_FAINT_AGAIN) &= ~(1 << battler);
        return 1;
    }
    if (battler_hp_zero(battler))
        *(volatile u32 *)GAME_CFRU_HIT_MARKER |= HITMARKER_FAINTED(battler);
    return 0;
}
#endif

#if defined(GAME_CFRU_INTRO_TAG_BL) && defined(GAME_CFRU_SENDOUT_TAG_BL)
/* FireRed asks "multi?" before the second player throws and before a ball sends a Pokemon out; CFRU asks "tag battle?" instead, and
 * a wild pair has no trainer (tools/games/rr41.mjs cfruTagThunk). Both bl hooks answer yes in the pair battle. */
u8 intro_tag(void)
{
    return FR_PAIR_BATTLE ? 1 : ((u8 (*)(void))(GAME_CFRU_TAG_FN | 1))();
}

u8 sendout_tag(void)
{
    return intro_tag();
}
#endif

#ifdef GAME_CFRU_PARTY_RANGE
/* Replaces CFRU's party range loader (entry hook, tools/games/rr41.mjs CFRU_PARTY_RANGE): (battler, *first, *last) -> the
 * battler's party, the slots first..last-1 every CFRU count of "who can come in" walks (its HasNoMonsToSwitch, its jumpifcantswitch's
 * and forcerandomswitch's checks; the battlers on the field are left out by the callers). In a link multi a player's battler gets its
 * own half only, so Baton Pass failed and Roar pulled in nobody with the partner's Pokémon still standing. In the pair battle a player's
 * battler (0 or 2) gets the shared team of six, as the stub's pool hooks give it on the vanilla engines; an opponent gets the half
 * of the trainer it stands for (FR_HALF).
 * The trio keeps the six here: getexp's Exp. Share walks this range for every holder, and who may come in is decided by the
 * stub's own hooks first (pool_has_no_mons, the party screen's pool_party_order and pool_is_multi, pool_force_switch; the closed build's
 * pool_cant_switch). A range cannot hold the claimer's pool anyway: slots 2 and 5 are not contiguous. */
/* push {r0-r2, r4-r7, lr}; ldr r6, [pc, #172] (the word CFRU_PARTY_RANGE_R6); movs r5, r0; movs r4, r1 */
__attribute__((naked)) static void *orig_party_range(u8 battler, u8 *first, u8 *last)
{
    (void)battler; (void)first; (void)last;
    asm volatile("push {r0, r1, r2, r4, r5, r6, r7, lr}\n\tldr r6, =%c0\n\tmovs r5, r0\n\tmovs r4, r1\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(GAME_CFRU_PARTY_RANGE_R6), "i"((GAME_CFRU_PARTY_RANGE + 8) | 1));
}

void *party_range(u8 battler, u8 *first, u8 *last)
{
    void *ra = __builtin_return_address(0);
    (void)ra; /* used only by the Exp. Share pass test below (rr41); the closed build has no Exp. Share hooks */
    void *party = orig_party_range(battler, first, last);

    if (FR_PAIR_BATTLE && !(battler & 1)) {
        *first = 0;
        *last = PARTY_SIZE;
#if defined(GAME_CFRU_SHARE_PASS_RET) && defined(GAME_CFRU_SHARE_FLAG) && defined(GAME_CFRU_PAYDAY_NEWBS)
        /* The Exp. Share pass (getexp) stops its scan at the first empty slot, so a master's half with nothing to share with
         * before one hides the partner's reserve: start at the partner's half then (share_mon decides who is paid). */
        if ((u32)ra == GAME_CFRU_SHARE_PASS_RET && FR_SHARE_MASTER && !share_half_ready(0))
            *first = 3;
#endif
    } else if (FR_PAIR_BATTLE) {
        *first = FR_HALF(battler); /* CFRU's own range here is FireRed's link multi one: the other trainer's */
        *last = (u8)(*first + 3);
    }
    return party;
}
#endif

#if defined(GAME_CFRU_TRYSPIKES) && defined(GAME_CFRU_TRYSPIKES_R5) && defined(GAME_CFRU_TRYSPIKES_R3)
/* Wraps CFRU's command 0xB0, trysetspikes (entry hook, tools/games/rr41.mjs CFRU_TRYSPIKES). Its Toxic Debris branch reads
 * the toxic spikes of the side opposite the attacker's (the holder's own) and at 2 layers executes `pop {pc}` without moving
 * gBattlescriptCurrInstr or taking its fail pointer, so B_ACTION_EXEC_SCRIPT runs it again every frame and the battle never ends (any
 * battle type). When the command returns with the pointer where it was, the guard takes the command's fail pointer (the 4 bytes after
 * the opcode), as the hazard setter does when the hazard cannot be laid. Every other return is left as it is. */
/* push {r3-r7, lr}; ldr r5, [pc, #588] (CFRU_TRYSPIKES_R5); ldr r3, [pc, #588] (CFRU_TRYSPIKES_R3); ldrb r0, [r5] */
__attribute__((naked)) static void orig_tryspikes(void)
{
    asm volatile("push {r3, r4, r5, r6, r7, lr}\n\tldr r5, =%c0\n\tldr r3, =%c1\n\tldrb r0, [r5]\n\t"
                 "ldr r1, =%c2\n\tbx r1\n\t.ltorg"
                 : : "i"(GAME_CFRU_TRYSPIKES_R5), "i"(GAME_CFRU_TRYSPIKES_R3), "i"((GAME_CFRU_TRYSPIKES + 8) | 1));
}

void tryspikes_guard(void)
{
    volatile u32 *pc = (volatile u32 *)ADDR_gBattlescriptCurrInstr;
    const volatile u8 *at = (const volatile u8 *)*pc;

    orig_tryspikes();
    if ((const volatile u8 *)*pc == at && at[0] == 0xB0)
        *pc = at[1] | (at[2] << 8) | (at[3] << 16) | ((u32)at[4] << 24);
}
#endif

#if defined(GAME_CFRU_MEGA_USED) && defined(GAME_CFRU_MEGA_USED_R6) && defined(GAME_CFRU_BT_PARTNER)
/* Wraps CFRU's "has this side used its Mega Evolution / Ultra Burst" (entry hook, tools/games/rr41.mjs CFRU_MEGA_USED), which the move
 * request asks before it offers either. With one trainer on the side, a mark of either battler closes both; in CFRU's own battle
 * beside a partner each battler answers for its own. It knows that battle by its flag only, though the code that performs the Mega
 * Evolution leaves the partner's mark alone in a link multi battle too: once one player had used theirs, the other was never offered
 * it. The pair battle asks it as the partner battle. */
/* push {r3-r7, lr}; ldr r6, [pc, #136] (CFRU_MEGA_USED_R6); movs r5, r0; movs r4, r1. r3 is free: the function saves it and loads it */
__attribute__((naked)) static u32 orig_mega_used(__attribute__((unused)) u32 battler, __attribute__((unused)) u32 ultra)
{
    asm volatile("push {r3, r4, r5, r6, r7, lr}\n\tldr r6, =%c0\n\tmovs r5, r0\n\tmovs r4, r1\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(GAME_CFRU_MEGA_USED_R6), "i"((GAME_CFRU_MEGA_USED + 8) | 1));
}

u8 mega_used(u8 battler, u8 ultra)
{
    u32 flags = FR_FLAGS;
    u8 used;

    if (FR_PAIR_BATTLE)
        FR_FLAGS = flags | GAME_CFRU_BT_PARTNER;
    used = (u8)orig_mega_used(battler, ultra);
    FR_FLAGS = flags;
    return used;
}
#endif

#ifdef FR_RADICAL_RED
/* Replaces BattleScriptPop (entry hook). A script that BattleScriptExecute starts (it pushes no cursor) and that ends on
 * end3 pops an empty stack: the size wraps to 255 and the next push and return go through ptr[255], past the stack. Radical Red runs
 * one at the start of the turn an opponent Mega Evolves; in the pair battle that slot was written over before the return, which then
 * jumped to 6 and the battle hung (the optional bosses). In the pair battle an empty stack stays empty; every other
 * battle is the original, the wrap included. struct BattleScriptsStack: ptr[8], size at +0x20, behind gBattleResources +8. */
#define FR_BS_STACK_SIZE 0x20
void bs_pop(void)
{
    volatile u8 *stack = *(volatile u8 **)(*(volatile u32 *)ADDR_gBattleResources + 8);

    if (FR_PAIR_BATTLE && stack[FR_BS_STACK_SIZE] == 0)
        return;
    stack[FR_BS_STACK_SIZE]--;
    *(volatile u32 *)ADDR_gBattlescriptCurrInstr = ((volatile u32 *)stack)[stack[FR_BS_STACK_SIZE]];
}
#endif

/* CFRU's atk23_getexp picks the battler that applies a mon's EXP (expGetterBank): for a mon not on the field (Exp. Share) the
 * left player battler, the master's, so the slave's benched mons gain EXP on the master's copy only. The loader puts
 * "bl <veneer>; b +4" over its else branch (lib/cfru.lua, lua/data/<dir>/cfru.lua exp_bank) and the veneer jumps here.
 * In: r0 gAbsentBattlerFlags, r1 &expGetterBank, r2 expGetterMonId. Out: r3 the battler; r1 and r2 kept, r0 is dead at the return
 * site. A link multi battle: slots 0-2 are the master's (battler 0), 3-5 the slave's (battler 2); otherwise CFRU's own rule:
 * battler 2 if the left one is absent, else 0. */
__attribute__((naked)) void exp_getter_bank(void)
{
    asm volatile("push {r1, r2, lr}\n\tldr r3, =%c0\n\tldr r3, [r3]\n\tmovs r1, #%c1\n\tand r3, r1\n\tcmp r3, r1\n\tbne 1f\n\t"
                 "movs r3, #0\n\tcmp r2, #3\n\tblo 2f\n\tmovs r3, #2\n\tb 2f\n"
                 "1:\n\tmovs r3, #1\n\tand r3, r0\n\tbeq 2f\n\tmovs r3, #2\n"
                 "2:\n\tpop {r1, r2}\n\tpop {r0}\n\tbx r0\n\t.ltorg"
                 : : "i"(ADDR_gBattleTypeFlags), "i"(GAME_BT_LINK | GAME_BT_MULTI));
}
#endif

/* Replaces the Opponent's Intro_WaitForShinyAnimAndHealthbox (entry hook). FireRed's waits for BOTH flanks' shiny flag and
 * clears both, even in a multi battle: with two AI battlers (1 and 3) the first to finish clears the other's flag and the other
 * waits forever. The LinkOpponent's version (multi-aware) lets only OPPONENT_LEFT check and clear both: this is that rule, ending
 * in the Opponent's Intro_DelayAndEnd. */
#define FR_SPRITE_CALLBACK  0x1C   /* struct Sprite.callback */
#define FR_HB_INFO_SIZE     12     /* struct BattleHealthboxInfo: 12 in the ROM (agbcc pads the bitfield struct) */
#define FR_HB_TRIED_FLAG    0x80   /* byte 0: triedShinyMonAnim */
#define FR_HB_FINISHED_FLAG 0x01   /* byte 1: finishedShinyMonAnim */
#define FR_HB_INTRO_DELAY   9      /* introEndDelay */
#define FR_ANIM_TAG_GOLD_STARS 10233
#define FR_POS_OPPONENT_LEFT 1

static u32 healthbox_cb(u8 b)
{
    return *(volatile u32 *)(ADDR_gSprites + ((volatile u8 *)ADDR_gHealthboxSpriteIds)[b] * SPRITE_SIZE + FR_SPRITE_CALLBACK);
}

#ifdef GAME_CFRU_Intro_WaitForShinyAnimAndHealthbox
/* Radical Red hooked this function at the entry: its own code takes CFRU's path
 * only for some battle types and runs FireRed's body otherwise. Every battle that is not a link battle goes to it unchanged. */
__attribute__((naked)) static void orig_opp_intro_wait(void)
{
    asm volatile(GAME_CFRU_Intro_WaitForShinyAnimAndHealthbox);
}
#endif

void opp_intro_wait(void)
{
    u8 b = FR_ACTIVE;
#ifdef GAME_CFRU_Intro_WaitForShinyAnimAndHealthbox
    if (!(FR_FLAGS & GAME_BT_LINK)) {
        orig_opp_intro_wait();
        return;
    }
#endif
    u8 multi = (FR_FLAGS & GAME_BT_MULTI) != 0;
    volatile u8 *hb = *(volatile u8 **)(*(volatile u32 *)ADDR_gBattleSpritesDataPtr + 4);
    volatile u8 *mine = hb + b * FR_HB_INFO_SIZE, *other = hb + (b ^ 2) * FR_HB_INFO_SIZE;
    u8 done;

    if (!(FR_FLAGS & GAME_BT_DOUBLE) || multi)
        done = (healthbox_cb(b) | 1) == ADDR_SpriteCallbackDummy;
    else
        done = (healthbox_cb(b) | 1) == ADDR_SpriteCallbackDummy && healthbox_cb(b ^ 2) == healthbox_cb(b);
    if (((U8Fn)ADDR_IsCryPlayingOrClearCrySongs)())
        done = 0;
    if (!done)
        return;
    if (!multi || ((volatile u8 *)ADDR_gBattlerPositions)[b] == FR_POS_OPPONENT_LEFT) {
        if (!(mine[1] & FR_HB_FINISHED_FLAG) || !(other[1] & FR_HB_FINISHED_FLAG))
            return;
        mine[0] &= ~FR_HB_TRIED_FLAG;
        mine[1] &= ~FR_HB_FINISHED_FLAG;
        other[0] &= ~FR_HB_TRIED_FLAG;
        other[1] &= ~FR_HB_FINISHED_FLAG;
        ((void (*)(u16))ADDR_FreeSpriteTilesByTag)(FR_ANIM_TAG_GOLD_STARS);
        ((void (*)(u16))ADDR_FreeSpritePaletteByTag)(FR_ANIM_TAG_GOLD_STARS);
    }
    if (multi) {
        if (((volatile u8 *)ADDR_gBattlerPositions)[b] == FR_POS_OPPONENT_LEFT)
            ((void (*)(u32))ADDR_m4aMPlayContinue)(ADDR_gMPlayInfo_BGM);
    } else {
        ((void (*)(u32, u16, u16))ADDR_m4aMPlayVolumeControl)(ADDR_gMPlayInfo_BGM, 0xFFFF, 256);
    }
    mine[FR_HB_INTRO_DELAY] = 3;
    ((volatile u32 *)ADDR_gBattlerControllerFuncs)[b] = ADDR_OppIntro_DelayAndEnd;
}

/* ---- design A: presentation (3.5) ---- */
__attribute__((naked)) static void orig_opp_draw(void)
{
#ifdef GAME_CFRU_OpponentHandleDrawTrainerPic /* CFRU replaced the handler at its entry: its own, with its veneer register */
    asm volatile(GAME_CFRU_OpponentHandleDrawTrainerPic);
#else
    asm volatile("push {r4, r5, r6, lr}\n\tmov r6, r9\n\tmov r5, r8\n\tpush {r5, r6}\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_OpponentHandleDrawTrainerPic + 8) | 1));
#endif
}
__attribute__((naked)) static void orig_opp_slide(void)
{
#ifdef GAME_CFRU_OpponentHandleTrainerSlide
    asm volatile(GAME_CFRU_OpponentHandleTrainerSlide);
#else
    asm volatile("push {r4, r5, r6, lr}\n\tmov r6, r9\n\tmov r5, r8\n\tpush {r5, r6}\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_OpponentHandleTrainerSlide + 8) | 1));
#endif
}
__attribute__((naked)) static void orig_link_draw(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, r9\n\tmov r6, r8\n\tpush {r6, r7}\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_LinkOpponentHandleDrawTrainerPic + 8) | 1));
}

#define FR_SPRITE_X 0x20
#define FR_SPRITE_FLAGS 0x3E   /* struct Sprite: inUse bit 0, coordOffsetEnabled bit 1, invisible bit 2 */
#define FR_SPRITE_INVISIBLE 4

/* The Opponent's own drawing with gTrainerBattleOpponent_A set to this battler's trainer; x as the link multi places two */
static void draw_as_trainer(VoidFn orig, u8 fix_x)
{
    u8 b = FR_ACTIVE;
    u16 saved = FR_OPP_A;
    u8 flank = ((volatile u8 *)ADDR_gBattlerPositions)[b] & 2;
    volatile u8 *sp;
#ifdef GAME_CFRU_OPP_B
    /* CFRU's handlers read the right opponent's trainer from its gTrainerBattleOpponent_B: both name this battler's */
    u16 saved_b = *(volatile u16 *)GAME_CFRU_OPP_B;

    *(volatile u16 *)GAME_CFRU_OPP_B = b == 3 ? FR_SHOW_A : FR_SHOW_B;
#endif
    FR_OPP_A = b == 3 ? FR_SHOW_A : FR_SHOW_B;
    orig();
    FR_OPP_A = saved;
#ifdef GAME_CFRU_OPP_B
    *(volatile u16 *)GAME_CFRU_OPP_B = saved_b;
#endif
    if (!fix_x)
        return;
    sp = (volatile u8 *)(ADDR_gSprites + ((volatile u8 *)ADDR_gBattlerSpriteIds)[b] * SPRITE_SIZE);
    *(volatile s16 *)(sp + FR_SPRITE_X) = flank ? 152 : 200;
    /* a trainer who battles the pair alone: one picture at x 176, as in a double battle against one
     * trainer; the right flank's is invisible and still slides out and throws its ball */
    if (MB8(MB_OFF_PB_LONE) && !MB8(MB_OFF_PB_WILD)) {
        if (flank)
            *(volatile u16 *)(sp + FR_SPRITE_FLAGS) |= FR_SPRITE_INVISIBLE;
        else
            *(volatile s16 *)(sp + FR_SPRITE_X) = 176;
    }
}

void pic_draw_opp(void)
{
    if (FR_PAIR_BATTLE)
        draw_as_trainer(orig_opp_draw, 1);
    else
        orig_opp_draw();
}

void pic_slide_opp(void)
{
    if (FR_PAIR_BATTLE)
        draw_as_trainer(orig_opp_slide, 0);
    else
        orig_opp_slide();
}

/* Slave: the LinkOpponent draws the trainer the master's AI plays, then completes as a LinkOpponent */
void pic_draw_link(void)
{
    if (!FR_PAIR_BATTLE) {
        orig_link_draw();
        return;
    }
    draw_as_trainer(orig_opp_draw, 1);
    ((volatile u32 *)ADDR_gBattlerControllerFuncs)[FR_ACTIVE] = ADDR_LinkOpp_CompleteOnBattlerSpriteCallbackDummy;
}

#ifdef GAME_CFRU_LINK_SLIDE
/* Replaces LinkOpponentHandleTrainerSlide (entry hook, the hack tool cfru.stub.extra). CFRU slides a trainer in
 * during the battle (its lines before a leader's last Pokémon) through the Opponent's TrainerSlide, which it replaced; FireRed's
 * LinkOpponent handler only completes. In the pair battle the slave then ran the TRAINERSLIDEBACK that follows on the battler's sprite id,
 * still the fainted Pokémon's, waited forever for a slide that never ran, and the master hung at its next command. The
 * slave draws the slide-in as the master does: CFRU's handler with this battler's trainer, whose completion is opp_exec_completed's link
 * branch. Elsewhere: the original (it completes at once). */
void link_opp_slide(void)
{
    if (FR_PAIR_BATTLE)
        draw_as_trainer(orig_opp_slide, 0);
    else
        link_opp_exec_completed();
}
#endif

/* ---- each trainer's own AI and half ---- */
#ifdef GAME_CFRU_AI_SETUP
/* Radical Red: CFRU replaced every caller of FireRed's BattleAI_SetupAIData with its own function (tools/games/rr41.mjs
 * cfruAiSetup), whose first 8 bytes are push {r0-r2,r4-r7,lr}; ldr r6,=gBattleResources; ldr r3,[r6]; ldr r3,[r3,#20]. The argument
 * stays in r0; r2 is free (the next instruction overwrites it) */
__attribute__((naked)) static void orig_ai_setup(u8 score)
{
    (void)score;
#ifdef GAME_CFRU_AI_SETUP_R5 /* the closed build: its build loads gBattleResources into r5 */
    asm volatile("push {r0, r1, r2, r4, r5, r6, r7, lr}\n\tldr r5, =%c0\n\tldr r3, [r5]\n\tldr r3, [r3, #20]\n\t"
#else
    asm volatile("push {r0, r1, r2, r4, r5, r6, r7, lr}\n\tldr r6, =%c0\n\tldr r3, [r6]\n\tldr r3, [r3, #20]\n\t"
#endif
                 "ldr r2, =%c1\n\tbx r2\n\t.ltorg"
                 : : "i"(ADDR_gBattleResources), "i"((GAME_CFRU_AI_SETUP + 8) | 1));
}
#else
/* push {r4-r7,lr}; ldr r0,=gBattleResources; ldr r0,[r0]; ldr r1,[r0,#20] */
__attribute__((naked)) static void orig_ai_setup(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tldr r0, =%c0\n\tldr r0, [r0]\n\tldr r1, [r0, #20]\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gBattleResources), "i"((ADDR_BattleAI_SetupAIData + 8) | 1));
}
#endif
/* push {r4-r6,lr}; ldr r5,=gBattleTypeFlags; ldr r0,[r5]; mov r1,#8 */
__attribute__((naked)) static void orig_ai_switch(void)
{
#ifdef GAME_CFRU_AI_TrySwitchOrUseItem /* CFRU hooked the entry (game_syms.h): its replacement, with its own veneer register */
    asm volatile(GAME_CFRU_AI_TrySwitchOrUseItem);
#else
    asm volatile("push {r4, r5, r6, lr}\n\tldr r5, =%c0\n\tldr r0, [r5]\n\tmov r1, #8\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gBattleTypeFlags), "i"((ADDR_AI_TrySwitchOrUseItem + 8) | 1));
#endif
}
/* push {r4-r6,lr}; ldr r6,=gActiveBattler; ldrb r0,[r6]; bl GetBattlerPosition: the hook's 8 bytes end inside the BL, so the
 * copy makes the call itself and goes on after it (+10) */
__attribute__((naked)) static void orig_opp_choose_mon(void)
{
#ifdef GAME_CFRU_OpponentHandleChoosePokemon /* CFRU hooked the entry (game_syms.h): its replacement, with its own veneer register */
    asm volatile(GAME_CFRU_OpponentHandleChoosePokemon);
#else
    asm volatile("push {r4, r5, r6, lr}\n\tldr r6, =%c0\n\tldrb r0, [r6]\n\tldr r3, =%c1\n\tbl 1f\n\t"
                 "ldr r3, =%c2\n\tbx r3\n1:\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gActiveBattler), "i"(ADDR_GetBattlerPosition), "i"((ADDR_OpponentHandleChoosePokemon + 10) | 1));
#endif
}

/* BattleAI_SetupAIData reads the AI flags of gTrainerBattleOpponent_A: each battler's own trainer while it runs (CFRU's GetAIFlags too:
 * a pair battle is no TWO_OPPONENTS battle, so it reads trainer A's row alone) */
#ifdef GAME_CFRU_AI_SETUP
void ai_setup(u8 score)
#else
void ai_setup(void)
#endif
{
    u16 saved = FR_OPP_A;

    if (FR_PAIR_BATTLE)
        FR_OPP_A = FR_ACTIVE == 3 ? FR_SHOW_A : FR_SHOW_B;
#ifdef GAME_CFRU_AI_SETUP
    orig_ai_setup(score);
#else
    orig_ai_setup();
#endif
    FR_OPP_A = saved;
}

/* Each opponent switches only within its own half (FR_HALF): the other half reads as fainted (HP 0) while the original decides,
 * then gets its HP back. CFRU needs it too: its choice of a replacement can leave the range party_range gives it. */
static void own_half_only(VoidFn orig)
{
#ifdef GAME_CFRU
    volatile u16 *hp = (volatile u16 *)(ADDR_gEnemyParty + (FR_ACTIVE == 3 ? 0 : 3) * POKEMON_SIZE + FR_MON_HP);
#else
    volatile u16 *hp = (volatile u16 *)(ADDR_gEnemyParty + (FR_ACTIVE == 3 ? 3 : 0) * POKEMON_SIZE + FR_MON_HP);
#endif
    u16 saved[3];
    u8 i;

    if (!FR_PAIR_BATTLE) {
        orig();
        return;
    }
    for (i = 0; i < 3; i++) {
        saved[i] = hp[i * POKEMON_SIZE / 2];
        hp[i * POKEMON_SIZE / 2] = 0;
    }
    orig();
    for (i = 0; i < 3; i++)
        hp[i * POKEMON_SIZE / 2] = saved[i];
}

void ai_switch(void) { own_half_only(orig_ai_switch); }
void opp_choose_mon(void) { own_half_only(orig_opp_choose_mon); }
#endif
