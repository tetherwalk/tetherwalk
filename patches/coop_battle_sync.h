// SPDX-License-Identifier: GPL-3.0-or-later

/* ======================================================================================
 * Battle synchronisation between the two games
 *
 * Included by coop.c after the pair battle fragment (coop_pair_battle.h).
 *
 * Levelling up and learning moves with both games in agreement, the "last Pokémon, by turns" rule, the reserve's control of
 * a beaten fighter's battler, which link commands the master waits on, and small cosmetic hooks around the battle.
 * ====================================================================================== */

/* gBattleScripting's three levelling states (this build's sit 6 and 5 bytes on: its game_syms.h) */
#ifndef GAME_BSCR_GETEXP_STATE
#define GAME_BSCR_GETEXP_STATE 0x1C
#endif
#ifndef GAME_BSCR_LVLBOX_STATE
#define GAME_BSCR_LVLBOX_STATE 0x1E
#endif
#ifndef GAME_BSCR_LEARN_STATE
#define GAME_BSCR_LEARN_STATE  0x1F
#endif
#define BSCR_GETEXP_STATE  (*(volatile u8 *)(ADDR_gBattleScripting + GAME_BSCR_GETEXP_STATE)) /* gBattleScripting.getexpState */
#ifndef GAME_GETEXP_CHOSEN_STATE /* the state getexp is in once it has chosen who receives the experience (CFRU's chooses in state 3, not 2) */
#define GAME_GETEXP_CHOSEN_STATE 3
#endif
#define BSCR_LVLBOX_STATE  (*(volatile u8 *)(ADDR_gBattleScripting + GAME_BSCR_LVLBOX_STATE)) /* .drawlvlupboxState */
#define BSCR_LEARN_STATE   (*(volatile u8 *)(ADDR_gBattleScripting + GAME_BSCR_LEARN_STATE)) /* .learnMoveState */
#define BSTRUCT8(off)      (*(volatile u8 *)(*(volatile u32 *)ADDR_gBattleStruct + (off)))
#ifdef GAME_BS_EXP_GETTER_MON
#define BS_EXP_MON         GAME_BS_EXP_GETTER_MON
#else
#define BS_EXP_MON         0x10 /* gBattleStruct->expGetterMonId */
#endif
#define BS_EXP_BATTLER     0x8F /* gBattleStruct->expGetterBattlerId */
#ifndef GAME_EXP_BATTLER_CLEAR /* the expansion's is a 2-bit field (its DEFS part) */
#define GAME_EXP_BATTLER_CLEAR() (BSTRUCT8(BS_EXP_BATTLER) = 0)
#endif
#ifndef GAME_BATTLE_RESULTS_TURNS
#define GAME_BATTLE_RESULTS_TURNS 0x13 /* gBattleResults.battleTurnCounter (the expansion's comes from game_syms.h) */
#endif
#define TURN_COUNTER       (*(volatile u8 *)(ADDR_gBattleResults + GAME_BATTLE_RESULTS_TURNS))
#define LM_WAIT            0x10
#ifdef GAME_MON_DATA_MOVE1
#define MON_DATA_MOVE1 GAME_MON_DATA_MOVE1
#else
#define MON_DATA_MOVE1     13   /* pret include/constants/pokemon.h */
#endif
#define MAX_MON_MOVES      4

static u8 is_master(void) { return PAIR_ON && (MB8(MB_OFF_VL_ID) & 1) == 0; }

#if !defined(GAME_NO_SHARED_PARTY) || !defined(GAME_NO_WILD_PAIR)
static u8 chooser(u8 att)
{
    return MB8(MB_OFF_C3_CUR) != 0 && MB8(MB_OFF_C3_TURN) == TURN_COUNTER ? MB8(MB_OFF_C3_CUR) - 1 : att >> 1;
}
#endif

#ifndef GAME_NO_SHARED_PARTY /* the shared party of 6 and what rides on it */
/* ---- levelling up and learning a move with both games in agreement ----
 * The master runs the battle: the experience is always applied by its controller of battler 0 to its copy of the party
 * (expGetterBattlerId = 0). That way the "grew to level N" text, the battle stats and the move that is learned
 * come from a single copy, the good one. If the Pokémon is the partner's (slots 3-5), the level box, the "delete a
 * move...?" with the screen to choose which to forget and the "stop learning...?" open in THEIR game: the master leaves
 * the request in the mailbox (LM_KIND), Lua sends it, the slave runs the script's native command there with its buttons (lm_run) and
 * the answer comes back to LM_ANS; the master applies it with the same native command (state 4 with sMoveSlotToReplace, or the jump
 * of "do not learn"). */

#ifndef GAME_POOL_PARTS /* the expansion's prologues are in its LVL part */
#ifdef GAME_CFRU_GETEXP /* CFRU's own Cmd_getexp (movs r1, #100; push {r4-r7, lr}; ldr r4, =var; ldr r3, [r4]) */
__attribute__((naked)) static void orig_getexp(void)
{
    asm volatile("movs r1, #100\n\tpush {r4, r5, r6, r7, lr}\n\tldr r4, =%c0\n\tldr r3, [r4]\n\t"
                 "ldr r2, =%c1\n\tbx r2\n\t.ltorg"
                 : : "i"(GAME_CFRU_GETEXP_VAR), "i"((GAME_CFRU_GETEXP + 8) | 1));
}
#else
__attribute__((naked)) static void orig_getexp(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, r9\n\tmov r6, r8\n\tpush {r6, r7}\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_getexp + 8) | 1));
}
#endif
__attribute__((naked)) static void orig_learn(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, r8\n\tpush {r7}\n\tsub sp, #4\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_Cmd_yesnoboxlearnmove + 8) | 1));
}
/* The third of the 8 bytes is "ldr r5, [pc]" with gBattleScripting. */
__attribute__((naked)) static void orig_stop(void)
{
    asm volatile("push {r4, r5, lr}\n\tsub sp, #4\n\tldr r5, =%c0\n\tldrb r4, [r5, #31]\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gBattleScripting), "i"((ADDR_Cmd_yesnoboxstoplearningmove + 8) | 1));
}
/* The third is "ldr r0, [pc]" with gBattleScripting. */
__attribute__((naked)) static void orig_box(void)
{
    asm volatile("push {r4, lr}\n\tsub sp, #4\n\tldr r0, =%c0\n\tldrb r1, [r0, #30]\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg" : : "i"(ADDR_gBattleScripting), "i"((ADDR_Cmd_drawlvlupbox + 8) | 1));
}
#else
#define COOP_PART COOP_PART_LVL
#include COOP_GAME_FILE
#undef COOP_PART
#endif

#if !defined(COOP_EXPANSION) && !defined(GAME_CFRU_EXP_MAX_BL) && !defined(GAME_NO_EXP_SETTINGS)
/* ---- exp_share "party" (vanilla Emerald, FireRed, LeafGreen) ----
 * Lua turns Cmd_getexp's three "holds an Exp. Share" compares into cmp r4, r4 (lib/tweaks.lua), so the engine treats every
 * Pokemon as a holder. It would count and pay Eggs, and count level 100 Pokemon that gain nothing: state 2 corrects both. */
#define COOP_EXP_PARTY     1
#define EXP_PARTY_SITE     0x154  /* the first compare, the same offset on every revision and language */
#define EXP_PARTY_CMP      0x42A4 /* cmp r4, r4 */
#define EXP_MON_FLAGS      19     /* struct BoxPokemon: isBadEgg, hasSpecies, isEgg */
#define EXP_MON_LEVEL      84     /* struct Pokemon: level, then HP at +2 */
#define EXP_MON_HP         86

static u8 exp_party_on(void)
{
    return *(volatile u16 *)((ADDR_Cmd_getexp & ~1u) + EXP_PARTY_SITE) == EXP_PARTY_CMP;
}

/* Whether party member i is paid as a holder: living, not an Egg, below level 100 */
static u8 exp_party_gets(u8 i)
{
    return pool_alive(i) && ((volatile u8 *)(ADDR_gPlayerParty + i * POKEMON_SIZE))[EXP_MON_LEVEL] < 100;
}

/* The holders' half of the fainted opponent, split among those who can gain (state 1 counted Eggs and level 100 too). Only for
 * the first receiver of the faint: the set is noted then (MB_CODE_EXP_SET), since one of them may reach level 100 before the
 * ones after it are paid */
static void exp_party_share(void)
{
    volatile u8 *bm = (volatile u8 *)(ADDR_gBattleMons + *(volatile u8 *)ADDR_gBattlerFainted * BATTLE_MON_SIZE);
    u32 calc, s, h = 0;
    u8 i, set = 0;

    for (i = 0; i < PARTY_SIZE; i++)
        if (exp_party_gets(i)) {
            set |= (u8)(1 << i);
            h++;
        }
    MB8(MB_CODE_EXP_SET) = set;
    if (!h || !*(volatile u16 *)ADDR_gExpShareExp)
        return;
    calc = ((volatile u8 *)ADDR_gSpeciesInfo)[*(volatile u16 *)bm * 0x1C + 9] * bm[0x2A]; /* expYield * level */
    calc = (((u32 (*)(u32, u32))ADDR___udivsi3)(calc, 7) & 0xFFFF) >> 1;
    s = ((u32 (*)(u32, u32))ADDR___udivsi3)(calc, h);
    *(volatile u16 *)ADDR_gExpShareExp = s ? s : 1;
}
#endif

/* Hook of Cmd_getexp. It also counts which player faints each opponent: the one in the attacker's slot (0 = A, 2 = B) or,
 * in a turn of the alternating ones, the one who chose. With end-of-turn damage it counts the last one who attacked. */
void lvl_getexp(void)
{
    u8 st = BSCR_GETEXP_STATE, att = *(volatile u8 *)ADDR_gBattlerAttacker, who;

#if !defined(COOP_EXPANSION) && !defined(GAME_BS_EXP_GETTER_MON) /* vanilla FireRed/LeafGreen and Emerald: same BattleStruct head */
    /* The wild victory music starts on the first faint (wildVictorySong is 0). In the pair battle it must wait for the last foe: while
     * the other foe stands, mark it as already played (non-zero); on the last one it is 0 again and the music starts. */
    if (st == 0) {
        u8 f = *(volatile u8 *)ADDR_gBattlerFainted;
        if (f & 1)
            BSTRUCT8(0x12) = !battler_hp_zero(f ^ 2); /* gBattleStruct->wildVictorySong */
    }
#endif
#ifdef COOP_EXP_PARTY
    volatile u16 *egg = 0;
    u16 egg_hp = 0;
    volatile u32 *exec = (volatile u32 *)ADDR_gBattleControllerExecFlags;
    u32 exec_was = *exec;
    u8 held = st == 1 && exp_party_on();

    /* state 1 counts the holders and falls through into state 2, which pays the first member with the engine's own count:
     * a busy flag for this one call stops it there, so the first one too is paid by the state 2 below */
    if (held)
        *exec = exec_was | 0x80000000u;

    /* state 2 (the next receiver). An Egg is sent down the engine's own fainted path: HP 0 for this one call */
    if (st == 2 && exp_party_on()) {
        u8 i = BSTRUCT8(BS_EXP_MON);
        volatile u8 *mon = (volatile u8 *)(ADDR_gPlayerParty + i * POKEMON_SIZE);

        if (i == 0)
            exp_party_share();
        if (i < PARTY_SIZE && (mon[EXP_MON_FLAGS] & 4)) {
            egg = (volatile u16 *)(mon + EXP_MON_HP);
            egg_hp = *egg;
            *egg = 0;
        }
    }
#endif
    orig_getexp();
#ifdef COOP_EXP_PARTY
    if (egg)
        *egg = egg_hp;
    if (held)
        *exec = exec_was;
#endif
    if (!is_master())
        return;
    if (st == 0 && BSCR_GETEXP_STATE != 0 && (*(volatile u8 *)ADDR_gBattlerFainted & 1) && !(att & 1)) {
        who = chooser(att);
        MB8(MB_OFF_KO_A + who) = MB8(MB_OFF_KO_A + who) + 1;
    }
    if (BSCR_GETEXP_STATE == GAME_GETEXP_CHOSEN_STATE) /* just chosen who receives it: the experience, on the master's copy */
        GAME_EXP_BATTLER_CLEAR();
}

/* Does the request go to the partner? On the master, if the Pokémon that levels up is in slots 3-5. */
static u8 lm_remote(void) { return is_master() && BSTRUCT8(BS_EXP_MON) >= 3; }

static void lm_post(u8 kind)
{
    MB8(MB_OFF_LM_ANS) = LM_NONE;
    MB8(MB_OFF_LM_KIND) = kind;
    MB8(MB_OFF_LM_SEQ) = MB8(MB_OFF_LM_SEQ) + 1;
}

static u8 lm_answer(void)
{
    u8 a = MB8(MB_OFF_LM_ANS);
    if (a != LM_NONE)
        MB8(MB_OFF_LM_KIND) = 0;
    return a;
}

void lvl_learn(void)
{
    u8 a;

    if (!lm_remote() || (BSCR_LEARN_STATE != 0 && BSCR_LEARN_STATE != LM_WAIT)) {
        orig_learn();
        return;
    }
    if (BSCR_LEARN_STATE == 0) {
        lm_post(LM_LEARN);
        BSCR_LEARN_STATE = LM_WAIT;
        return;
    }
    a = lm_answer();
    if (a == LM_NONE)
        return;
    if (a >= MAX_MON_MOVES) {
        BSCR_LEARN_STATE = GAME_LEARN_STOP_STATE; /* does not learn it: continues with "stop learning...?" */
    } else {
        *(volatile u8 *)ADDR_sMoveSlotToReplace = a; /* what the choose-a-move screen would have left */
        BSCR_LEARN_STATE = GAME_LEARN_REPLACE_STATE;
    }
    orig_learn();
}

void lvl_stop(void)
{
    u8 a;

    if (!lm_remote()) {
        orig_stop();
        return;
    }
    if (BSCR_LEARN_STATE == 0) {
        lm_post(LM_STOP);
        BSCR_LEARN_STATE = LM_WAIT;
        return;
    }
    a = lm_answer();
    if (a == LM_NONE)
        return;
    if (a == 0)
        SCRIPT_IP = SCRIPT_IP + 5; /* yes, stops learning it */
    else
        SCRIPT_IP = script_ptr_at(SCRIPT_IP + 1); /* no: asks again */
}

void lvl_box(void)
{
    if (!lm_remote()) {
        orig_box();
        return;
    }
    if (BSCR_LVLBOX_STATE == 0) {
        lm_post(LM_BOX);
        BSCR_LVLBOX_STATE = LM_WAIT;
        return;
    }
    if (lm_answer() != LM_NONE)
        SCRIPT_IP = SCRIPT_IP + 1;
}

/* On the slave, every battle frame: the request Lua left (LM_KIND with LM_ANS = LM_NONE) is run with the native command
 * on a 5-byte script in the mailbox (LM_SCRIPT: the command and a pointer to LM_SCRIPT + 6). The answer comes from where the
 * command leaves the script pointer: +5 (does not learn / yes, stops learning it), the jump, +6 (no, asks again) or +1
 * (box closed). State 4 (which move is forgotten) is not run here: the master applies it. An HM move cannot
 * be forgotten: it goes back to the choose screen. ponytail: without the original's "cannot be forgotten" text; add it if
 * it confuses. */
#endif /* GAME_NO_SHARED_PARTY */

typedef u32 (*GetMonDataFn)(volatile void *, int, u8 *);
#define PARTY_MON(i) ((volatile void *)(ADDR_gPlayerParty + (i) * POKEMON_SIZE))

#ifndef GAME_NO_SHARED_PARTY /* the shared party of 6 and what rides on it */
static void lm_refresh_healthboxes(u8 mon)
{
    volatile u16 *on_field = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u8 b;

    for (b = 0; b < 4; b += 2)
        if (on_field[b] == mon)
            ((void (*)(u8, volatile void *, u8))ADDR_UpdateHealthboxAttribute)(
                ((volatile u8 *)ADDR_gHealthboxSpriteIds)[b], PARTY_MON(mon), 0 /* HEALTHBOX_ALL */);
}

#if !defined(GAME_NO_WILD_PAIR) && !defined(GAME_NO_WILD_BALL)
static void catch_run(volatile u8 *fake, u8 kind);
#endif

static void lm_run(void)
{
    volatile u8 *fake = (volatile u8 *)(MB_ADDR + MB_OFF_LM_SCRIPT);
#ifndef GAME_BATTLER_ARGS
    u8 kind = MB8(MB_OFF_LM_KIND), ans = LM_NONE, mon, active, slot;
#else
    u8 kind = MB8(MB_OFF_LM_KIND), ans = LM_NONE, mon, slot; /* no gActiveBattler to keep: the commands take no battler */
#endif
    const volatile u8 *saved, *ip;
    u32 target = (u32)(fake + 6);

    if (kind == 0 || MB8(MB_OFF_LM_ANS) != LM_NONE)
        return;
    if (!MB8(MB_OFF_LM_RUN) && !link_idle()) /* the slave is behind; first, everything the master showed */
        return;
    if (kind >= LM_DEX) {
#if !defined(GAME_NO_WILD_PAIR) && !defined(GAME_NO_WILD_BALL)
        catch_run(fake, kind);
#endif
        return;
    }
    mon = BSTRUCT8(BS_EXP_MON);
    if (!MB8(MB_OFF_LM_RUN)) {
        fake[0] = 0;
        fake[1] = target;
        fake[2] = target >> 8;
        fake[3] = target >> 16;
        fake[4] = target >> 24;
        BSCR_LEARN_STATE = 0;
        BSCR_LVLBOX_STATE = 0;
        MB8(MB_OFF_LM_RUN) = 1;
        if (kind == LM_BOX)
            lm_refresh_healthboxes(mon);
    }
    saved = SCRIPT_IP;
#ifndef GAME_BATTLER_ARGS
    active = *(volatile u8 *)ADDR_gActiveBattler;
#endif
    SCRIPT_IP = fake;
    if (kind == LM_LEARN && BSCR_LEARN_STATE == GAME_LEARN_REPLACE_STATE) {
        if (!(*(volatile u8 *)(ADDR_gPaletteFade + 7) & 0x80) && *(volatile u32 *)(ADDR_gMain + 4) == ADDR_BattleMainCB2) {
            slot = ((U8Fn)ADDR_GetMoveSlotToReplace)();
            if (slot >= MAX_MON_MOVES)
                ans = MAX_MON_MOVES;
            else if (((u8 (*)(u16))ADDR_IsHMMove2)(
                         (u16)((GetMonDataFn)ADDR_GetMonData3)(PARTY_MON(mon), MON_DATA_MOVE1 + slot, NULL)))
                BSCR_LEARN_STATE = 2;
            else
                ans = slot;
        }
    } else {
        ((VoidFn)(kind == LM_LEARN ? ADDR_Cmd_yesnoboxlearnmove
                  : kind == LM_STOP ? ADDR_Cmd_yesnoboxstoplearningmove : ADDR_Cmd_drawlvlupbox))();
        ip = SCRIPT_IP;
        if (kind == LM_LEARN && ip == fake + 5)
            ans = MAX_MON_MOVES;
        else if (kind == LM_STOP && (ip == fake + 5 || ip == fake + 6))
            ans = ip == fake + 5 ? 0 : 1;
        else if (kind == LM_BOX && ip == fake + 1)
            ans = 0;
    }
    SCRIPT_IP = saved;
#ifndef GAME_BATTLER_ARGS
    *(volatile u8 *)ADDR_gActiveBattler = active;
#endif
    if (ans != LM_NONE) {
        MB8(MB_OFF_LM_RUN) = 0;
        MB8(MB_OFF_LM_ANS) = ans;
    }
}

#endif /* GAME_NO_SHARED_PARTY */

#define CTRL_GETMONDATA     0
#define CTRL_CHOOSEACTION   18 /* pret include/constants/battle_controllers.h (CONTROLLER_*), the same in FRLG and Emerald */
#define CTRL_CHOOSEMOVE     20
#define CTRL_OPENBAG        21
#define CTRL_CHOOSEPOKEMON  22
#define CTRL_ENDBOUNCE      50
#define CTRL_LINKSTANDBYMSG 53
#ifdef GAME_CTRL_NOP /* the expansion numbers CONTROLLER_DEBUGMENU before it */
#define CTRL_NOP            GAME_CTRL_NOP
#else
#define CTRL_NOP            56
#endif
#define CTRL_BUFFER_SIZE    0x200 /* gBattleBufferA[MAX_BATTLERS_COUNT][0x200] */
#ifdef GAME_BRES_BUFFER_A /* the expansion: gBattleResources->bufferA[battler], behind a pointer */
#define BATTLE_BUFFER_A(b)  ((volatile u8 *)(*(volatile u32 *)ADDR_gBattleResources + GAME_BRES_BUFFER_A + (b) * CTRL_BUFFER_SIZE))
#else
#define BATTLE_BUFFER_A(b)  ((volatile u8 *)(ADDR_gBattleBufferA + (b) * CTRL_BUFFER_SIZE))
#endif
#if defined(GAME_BRES_BUFFER_B) && !defined(GAME_BATTLER_ARGS) /* this build: Emerald's wild_ball reads gBattleResources->bufferB */
#define BATTLE_BUFFER_B(b)  ((volatile u8 *)(*(volatile u32 *)ADDR_gBattleResources + GAME_BRES_BUFFER_B + (b) * CTRL_BUFFER_SIZE))
#elif !defined(GAME_BATTLER_ARGS)
#define BATTLE_BUFFER_B(b)  ((volatile u8 *)(ADDR_gBattleBufferB + (b) * CTRL_BUFFER_SIZE))
#endif
#define C3_OTHER            0xC3 /* no action has this value (0-12 or 0xFF, B_ACTION_*) */

#ifndef GAME_BATTLER_ARGS
#ifndef GAME_NO_LINK_BATTLE /* the entry heads of the link functions differ on this build */
/* Another build's head: GAME_ORIG_CHOOSE_ACTION in its game_syms.h (tools/games/<id>.mjs stubHeads) */
#ifndef GAME_ORIG_CHOOSE_ACTION
#define GAME_ORIG_CHOOSE_ACTION "push {r4, lr}\n\tadd r4, r1, #0\n\tlsl r0, r0, #24\n\tlsr r0, r0, #24\n\tldr r3, =%c0\n\tbx r3\n\t"
#endif
__attribute__((naked)) static void orig_choose_action(u8 bufferId, u8 action, u16 itemId)
{
    (void)bufferId; (void)action; (void)itemId;
    asm volatile(GAME_ORIG_CHOOSE_ACTION ".ltorg" : : "i"((ADDR_BtlController_EmitChooseAction + 8) | 1));
}
#endif /* GAME_NO_LINK_BATTLE */

#endif

/* The only Pokémon standing of the 6, or PARTY_SIZE if there is more than one (or none) */
static u8 last_mon(void)
{
    u8 i, n = 0, last = PARTY_SIZE;

    for (i = 0; i < PARTY_SIZE; i++)
        if (pool_alive(i)) {
            n++;
            last = i;
        }
    return n == 1 ? last : PARTY_SIZE;
}

#ifdef GAME_NO_LINK_BATTLE /* only turn_choose calls it */
__attribute__((unused))
#endif
static u8 c3_action(u8 b, u8 action)
{
    u8 mon, who;

    if (!(MB8(MB_OFF_RULES) & RULE_NO_C3) && is_master() && !(b & 1)
        && (mon = last_mon()) == ((volatile u16 *)ADDR_gBattlerPartyIndexes)[b]) {
        if (MB8(MB_OFF_C3_CUR) == 0 || MB8(MB_OFF_C3_TURN) != TURN_COUNTER) {
            who = MB8(MB_OFF_C3_NEXT);
            if (who == 0) /* first turn like this */
                who = MB8(MB_OFF_KO_A) < MB8(MB_OFF_KO_B) ? 1 : MB8(MB_OFF_KO_B) < MB8(MB_OFF_KO_A) ? 2 : (mon >= 3) + 1;
            MB8(MB_OFF_C3_CUR) = who; /* 1 = A, 2 = B */
            MB8(MB_OFF_C3_NEXT) = 3 - who;
            MB8(MB_OFF_C3_TURN) = TURN_COUNTER;
            MB8(MB_OFF_C3_TURNS) = MB8(MB_OFF_C3_TURNS) + 1;
        }
        if (MB8(MB_OFF_C3_CUR) - 1 != (b >> 1))
            action = C3_OTHER;
    }
    return action;
}

#ifndef GAME_BATTLER_ARGS
#ifndef GAME_NO_LINK_BATTLE
void turn_choose(u8 bufferId, u8 action, u16 itemId)
{
    orig_choose_action(bufferId, c3_action(*(volatile u8 *)ADDR_gActiveBattler, action), itemId);
}
#endif /* GAME_NO_LINK_BATTLE */
#else
#define COOP_PART COOP_PART_TURN
#include COOP_GAME_FILE
#undef COOP_PART
#endif

/* ---- the reserve commands a beaten fighter's battler ----
 * In the beaten fighter's game Lua parks that battler (RC_B; the master's code parks its own at the claim): turn_controllers puts
 * reserve_ctrl in place of the player's controller whenever that one is idle. The three choices (action, move with its target,
 * Pokemon) are answered with the reserve's choice as the native handlers answer them (BtlController_EmitTwoReturnValues and
 * EmitChosenMonReturnValue: the same bytes through PrepareBufferDataTransfer, then PlayerBufferExecCompleted); Lua writes it in
 * RC_V and then names the command in RC_KIND. Until then the battle waits, with no time limit. Every other command goes to the
 * player's own controller, and so does everything once Lua unparks it (the reserve quit: the fighter commands again). The
 * expansion builds (1.9.2's controllers take the battler, this build's pool parts) have no reserve_ctrl: there the beaten
 * fighter commands the reserve's Pokemon. */
#if !defined(GAME_BATTLER_ARGS) && !defined(GAME_POOL_PARTS) && !defined(GAME_NO_SHARED_PARTY) && !defined(GAME_NO_LINK_BATTLE)
#define COOP_RESERVE_CTRL 1
#define CTRL_TWORETURNVALUES      33
#define CTRL_CHOSENMONRETURNVALUE 34
#define CTRL_MOVE_CHOSEN          10 /* the first byte of a chosen move's answer (HandleInputChooseMove) */
#define CTRL_RC_ONERETURNVALUE    35 /* the bag's answer: item id (u16), party slot */
#ifdef ADDR_PokemonUseItemEffects
#define RC_ITEMS 1 /* the reserve may use a bag item (OPENBAG answered here; vanilla and CFRU builds that resolve the item effect) */
#endif

static void reserve_ctrl(void)
{
    u8 b = *(volatile u8 *)ADDR_gActiveBattler, cmd = BATTLE_BUFFER_A(b)[0], ids[PARTY_SIZE], i, *d;
    u32 v = (u16)MB16(MB_OFF_RC_V), w[2];

    /* unparked (it stays in place until the battle ends: it then is the player's controller), or a command the player's handles */
    if (MB8(MB_OFF_RC_B) != b + 1
#ifdef RC_ITEMS
        || (cmd != CTRL_CHOOSEACTION && cmd != CTRL_CHOOSEMOVE && cmd != CTRL_CHOOSEPOKEMON && cmd != CTRL_OPENBAG)) {
#else
        || (cmd != CTRL_CHOOSEACTION && cmd != CTRL_CHOOSEMOVE && cmd != CTRL_CHOOSEPOKEMON)) {
#endif
        ((VoidFn)ADDR_PlayerBufferRunCommand)();
        return;
    }
    /* No exec-flag check here: on the slave, the master's own "finished" for battler 2 (its LinkPartner controller) clears bit 2
     * before the reserve answers, and the native handlers latch into an input function where this one waits in place. A command
     * already answered is gone from buffer A (PlayerBufferExecCompleted writes CONTROLLER_TERMINATOR_NOP in a link battle). */
    if (MB8(MB_OFF_RC_KIND) != cmd)
        return; /* the reserve has not answered yet */
    MB8(MB_OFF_RC_KIND) = 0;
    d = (u8 *)w;
    /* an action (B_ACTION_*), the move's slot and its target, or the bag's answer */
#ifdef RC_ITEMS
    if (cmd == CTRL_OPENBAG) {
        /* the reserve's item (RC_V low 12 bits) on one of its two lent Pokemon (RC_V high nibble: the slot): the native effect, run here on this game's party, as the
         * party screen's callback runs it (0 = it applied). The answer names the item, or 0 (the bag's cancel) when it did not: the
         * master asks the action again. Lua reads RC_RES and spends the item. Lua has gMain.inBattle off for this call (coop_reserve.lua):
         * in battle the effect also sends GETMONDATA over the cable, which lands behind this answer and stalls the exec flags. */
        u8 slot = v >> 12, ok;

        v &= 0xFFF;
        *(volatile u8 *)ADDR_gBattlerInMenuId = b;
        ok = ((u8 (*)(u32, u16, u8, u8, u8))ADDR_PokemonUseItemEffects)(ADDR_gPlayerParty + slot * POKEMON_SIZE, v, slot, 0, 0);
        MB8(MB_OFF_RC_RES) = 1 + ok; /* bool8: 0 applied, 1 refused */
        w[0] = CTRL_RC_ONERETURNVALUE | (ok ? 0 : v) << 8 | slot << 24;
    } else
#endif
    w[0] = cmd == CTRL_CHOOSEMOVE ? CTRL_TWORETURNVALUES | CTRL_MOVE_CHOSEN << 8 | v << 16 : CTRL_TWORETURNVALUES | v << 8;
    if (cmd == CTRL_CHOOSEPOKEMON) {
        /* the party order the native screen returns: the trio's, with the chosen one swapped into display 0 (TrySwitchInPokemon) */
        d[0] = CTRL_CHOSENMONRETURNVALUE;
        own_order(b, ids);
        for (i = 1; i < PARTY_SIZE; i++)
            if (ids[i] == d[1]) {
                ids[i] = ids[0];
                ids[0] = d[1];
            }
        for (i = 0; i < PARTY_SIZE / 2; i++)
            d[2 + i] = (ids[i * 2] << 4) | ids[i * 2 + 1];
    }
    ((void (*)(u8, u8 *, u16))ADDR_PrepareBufferDataTransfer)(1, d, 4 + (cmd == CTRL_CHOOSEPOKEMON)); /* BUFFER_B */
    ((VoidFn)ADDR_PlayerBufferExecCompleted)();
}
#endif

/* Every battle frame in both games, before the controllers run (BattleMainCB1). */
static void turn_controllers(u8 me)
{
    volatile u32 *funcs = (volatile u32 *)ADDR_gBattlerControllerFuncs;
    volatile u8 *buf;
    u32 native, other;
    u8 b, bit, cmd;

    for (b = 0; b < 4; b += 2) {
        if (funcs[b] != ADDR_PlayerBufferRunCommand && funcs[b] != ADDR_LinkPartnerBufferRunCommand)
            continue; /* attending to a command: not touched */
        buf = BATTLE_BUFFER_A(b);
        cmd = buf[0];
        bit = 1 << (b >> 1);
        if (cmd == CTRL_CHOOSEACTION && (*(volatile u32 *)ADDR_gBattleControllerExecFlags & (1u << b))) {
            if (buf[1] == C3_OTHER)
                MB8(MB_OFF_C3_SWAP) |= bit;
            else
                MB8(MB_OFF_C3_SWAP) &= ~bit;
        } else if (cmd != CTRL_CHOOSEACTION && cmd != CTRL_CHOOSEMOVE && cmd != CTRL_OPENBAG && cmd != CTRL_CHOOSEPOKEMON
                   && cmd != CTRL_LINKSTANDBYMSG && cmd != CTRL_ENDBOUNCE && cmd != CTRL_NOP) {
            MB8(MB_OFF_C3_SWAP) &= ~bit;
        }
        native = (b >> 1) == me ? ADDR_PlayerBufferRunCommand : ADDR_LinkPartnerBufferRunCommand;
        other = native == ADDR_PlayerBufferRunCommand ? ADDR_LinkPartnerBufferRunCommand : ADDR_PlayerBufferRunCommand;
        funcs[b] = (MB8(MB_OFF_C3_SWAP) & bit) ? other : native;
#ifdef COOP_RESERVE_CTRL
        if (MB8(MB_OFF_RC_B) == b + 1 && funcs[b] == ADDR_PlayerBufferRunCommand)
            funcs[b] = (u32)reserve_ctrl; /* parked for the reserve */
#endif
    }
}

#if !defined(GAME_NO_WILD_PAIR) && !defined(GAME_NO_WILD_BALL) /* the free Ball and the catch (GAME_NO_WILD_BALL: not on every build) */
static void ball_controllers(void);
static void apply_strings(void);
#endif

#ifndef GAME_NO_SHARED_PARTY
#define ACTION_SWITCH       2
#define TURN_CASE_CHOSEN    (GAME_STATE_WAIT_ACTION_CONFIRMED_STANDBY - 1) /* STATE_WAIT_ACTION_CASE_CHOSEN: the party screen's answer */
#define TURN_STATE(b)       (((volatile u8 *)ADDR_gBattleCommunication)[b])
#define TURN_ACTION(b)      (((volatile u8 *)ADDR_gChosenActionByBattler)[b])
#define TURN_MON_TO(b)      (((volatile u8 *)(*(volatile u32 *)ADDR_gBattleStruct + BS_MON_TO_SWITCH_INTO))[b])
/* Battler b's party screen has answered and the turn selection reads it in this frame */
static u8 switch_answered(u8 b)
{
    return TURN_ACTION(b) == ACTION_SWITCH && TURN_STATE(b) == TURN_CASE_CHOSEN
        && !(*(volatile u32 *)ADDR_gBattleControllerExecFlags & (0xF0000000u | (0x1111u << b)));
}

/* Master, before the turn selection runs: the six are shared, so the two players could switch to the same Pokémon in one turn
 * (it came out twice). The game only refuses it to battler 2, and only if battler 0 had already chosen. Here the second answer
 * is read as a cancelled party screen (PARTY_SIZE: that player chooses again), and battler 0's screen gets the partner's choice
 * too ("already selected"). */
static void same_switch(void)
{
    volatile u8 *ask = BATTLE_BUFFER_A(0);
    u8 b, o, id;

    if (!PAIR_ON || *(volatile u32 *)ADDR_gBattleMainFunc != ADDR_HandleTurnActionSelectionState)
        return;
    if (ask[0] == CTRL_CHOOSEPOKEMON && ask[2] == PARTY_SIZE && TURN_STATE(0) == TURN_CASE_CHOSEN
        && TURN_ACTION(2) == ACTION_SWITCH && TURN_STATE(2) > TURN_CASE_CHOSEN)
        ask[2] = TURN_MON_TO(2);
    for (b = 0; b < 4; b += 2) {
        o = b ^ 2;
        id = BATTLE_BUFFER_B(b)[1];
        if (id >= PARTY_SIZE || !switch_answered(b) || TURN_ACTION(o) != ACTION_SWITCH)
            continue;
        if (TURN_STATE(o) > TURN_CASE_CHOSEN ? TURN_MON_TO(o) == id : b == 2 && switch_answered(0) && BATTLE_BUFFER_B(0)[1] == id)
            BATTLE_BUFFER_B(b)[1] = PARTY_SIZE;
    }
}
#endif

#ifdef ADDR_SetLinkBattleEndCallbacks
/* The end of a link battle asks once for the cable to be closed (SetCloseLinkCallback) and then only waits. A block still queued
 * for the partner replaces the request before it goes out (the task that sends them does not look at gLinkCallback), which a slave
 * that runs behind meets, and both games wait forever: ask again once the cable is idle. Only with BattleMainCB2 running, where
 * the controllers are this battle's. */
static void close_again(void)
{
    u8 b;

    if (*(volatile u32 *)(ADDR_gMain + 4) != ADDR_BattleMainCB2
        || !*(volatile u8 *)ADDR_gReceivedRemoteLinkPlayers || !((U8Fn)ADDR_IsLinkTaskFinished)())
        return;
    for (b = 0; b < 4; b++)
        if (((volatile u32 *)ADDR_gBattlerControllerFuncs)[b] == ADDR_SetLinkBattleEndCallbacks) {
            ((VoidFn)ADDR_SetCloseLinkCallback)();
            return;
        }
}
#endif

/* From vlink_main1 with the cable active */
static void battle_frame(u8 me)
{
    if (!(*(volatile u8 *)(ADDR_gMain + GMAIN_IN_BATTLE) & 2) || MB8(MB_OFF_PB_DUEL))
        return;
    /* The name screen (the nickname of a caught Pokémon) deletes all tasks (ResetTasks), including those that pass the link
     * blocks to the battle: on returning to the battle they are created again, before anyone sends or reads anything. */
    if (*(volatile u32 *)(ADDR_gMain + 4) == ADDR_BattleMainCB2
        && !((u8 (*)(u32))ADDR_FuncIsActiveTask)(ADDR_Task_HandleCopyReceivedLinkBuffersData))
        ((VoidFn)ADDR_CreateTasksForSendRecvLinkBuffers)();
#ifdef ADDR_SetLinkBattleEndCallbacks
    close_again();
#endif
    turn_controllers(me);
#if !defined(GAME_NO_WILD_PAIR) && !defined(GAME_NO_WILD_BALL)
    ball_controllers();
#endif
#ifndef GAME_NO_SHARED_PARTY
    if (me == 0)
        same_switch();
#endif
    if (me == 1) {
#if !defined(GAME_NO_WILD_PAIR) && !defined(GAME_NO_WILD_BALL)
        /* the box texts the thrower (A) sent have arrived: those of the "sent to the PC" message */
        if (MB8(MB_OFF_CATCH_STR_IN) == 1) {
            apply_strings();
            MB8(MB_OFF_CATCH_STR_IN) = 2;
        }
#endif
#ifndef GAME_NO_SHARED_PARTY
        lm_run();
#endif
    }
}

/* ---- the master does not wait for the slave on commands that are only displayed ----
 * With the cable the engine only follows the script when the controllers of BOTH games have finished the current command
 * (gBattleControllerExecFlags: bits 0-3 the master's, 4-7 the slave's): every command cost a round trip over the network. It is only
 * necessary to wait for the slave when its game answers something (a menu, its Pokémon's data, levelling up); the rest
 * (animations, texts, bars) it shows at its own pace. So, per command (the one in the battler's gBattleBufferA):
 *  - master: on receiving the command (link_recv) marks the slave only if it is one that answers (link_sync);
 *  - slave: for the others it sends neither the answer nor the "finished" (link_send): it clears its own bit itself;
 *  - the master marks in the block type (bit 7) the first command of each script step (with nothing in progress); the slave
 *    does not start it until its controllers have finished the previous step, nor a command to a battler that still
 *    runs the previous one (link_recv). That way the slave runs behind, but in the same order and without overwriting anything;
 *  - the cable does not hand it a new block while its ring of received blocks (0x1000 bytes, with no overflow
 *    control) has more than half unread (link_ring_full, in vlink_main1). */
#define LINK_RING_SIZE      0x1000 /* gLinkBattleRecvBuffer (pret BATTLE_BUFFER_LINK_SIZE) */
#define LINK_TASK_SIZE      0x28   /* struct Task: func +0, isActive +4, data[] +8 */
#define LINK_GROUP          0x80   /* in the block type: first command of a script step */
#define CTRL_EXPUPDATE      25
#define CTRL_ENDLINKBATTLE  55
#define LINK_EXEC           (*(volatile u32 *)ADDR_gBattleControllerExecFlags)
/* CONTROLLER_* that the player's controller answers: GETMONDATA, GETRAWMONDATA, CHOOSEACTION, YESNOBOX,
 * CHOOSEMOVE, OPENBAG, CHOOSEPOKEMON, EXPUPDATE (levelled up) and the *RETURNVALUE* (33-36); and CTRL_NOP, never sent (buffer A
 * holds it once a controller has finished in a link battle): link_recv never holds a "finished" for a finished controller */
#define SYNC_LO             0x027C0003u
#define SYNC_HI             (0x0000001Eu | 1u << (CTRL_NOP - 32))

/* Does the master wait for the slave on this command? Those the player answers (battlers 0 and 2) and the end of the battle. */
#ifndef GAME_NO_LINK_BATTLE
static u8 link_sync(u8 b)
{
    u8 c = BATTLE_BUFFER_A(b)[0];

    if (c == CTRL_ENDLINKBATTLE)
        return 1;
    if (b & 1)
        return 0;
    return c < 32 ? (SYNC_LO >> c) & 1 : c < 64 ? (SYNC_HI >> (c - 32)) & 1 : 0;
}
#endif /* GAME_NO_LINK_BATTLE */

/* Data of the task that passes the received blocks to the battle (Start = data[15], End = data[14], WrapFrom = data[12]),
 * or NULL if it is not running */
static volatile s16 *link_recv_task(void)
{
    u32 t = ADDR_gTasks + *(volatile u8 *)ADDR_sLinkReceiveTaskId * LINK_TASK_SIZE;

    if (*(volatile u32 *)t != ADDR_Task_HandleCopyReceivedLinkBuffersData || !*(volatile u8 *)(t + 4))
        return NULL;
    return (volatile s16 *)(t + 8);
}

static u8 link_ring_full(void)
{
    volatile s16 *d = link_recv_task();
    u16 s, e;

    if (d == NULL)
        return 0;
    s = d[15];
    e = d[14];
    return (e >= s ? e - s : (u16)d[12] - s + e) > LINK_RING_SIZE / 2;
}

#if !defined(GAME_NO_SHARED_PARTY) || !defined(GAME_NO_WILD_PAIR) /* its callers: lm_run, catch_run */
/* Slave: has shown everything the master sent (nothing in its controllers, in the ring or in the cable queue) */
static u8 link_idle(void)
{
    volatile s16 *d = link_recv_task();

    return (LINK_EXEC & 0xFF) == 0 && MB8(MB_OFF_VL_IN_HEAD) == MB8(MB_OFF_VL_IN_TAIL) && (d == NULL || d[15] == d[14]);
}
#endif

#ifndef GAME_BATTLER_ARGS
#ifndef GAME_NO_LINK_BATTLE /* the entry heads of the link functions differ on this build */
/* Another build's heads: GAME_ORIG_LINK_SEND and GAME_ORIG_LINK_RECV in its game_syms.h (tools/games/<id>.mjs stubHeads) */
#ifndef GAME_ORIG_LINK_SEND
#define GAME_ORIG_LINK_SEND "push {r4, r5, r6, r7, lr}\n\tmov r7, sl\n\tmov r6, r9\n\tmov r5, r8\n\tldr r3, =%c0\n\tbx r3\n\t"
#endif
#ifndef GAME_ORIG_LINK_RECV
#define GAME_ORIG_LINK_RECV "push {r4, r5, r6, r7, lr}\n\tmov r7, r9\n\tmov r6, r8\n\tpush {r6, r7}\n\tldr r3, =%c0\n\tbx r3\n\t"
#endif
__attribute__((naked)) static void orig_link_send(u8 bufferId, u16 size, u8 *data)
{
    (void)bufferId; (void)size; (void)data;
    asm volatile(GAME_ORIG_LINK_SEND ".ltorg" : : "i"((ADDR_PrepareBufferDataTransferLink + 8) | 1));
}

/* An item that heals a Pokemon on the field asks that battler for its data from the party screen (PokemonUseItemEffects: GETMONDATA, then
 * MarkBattlerForControllerExec), and nobody reads the answer. Over the cable it lands in the ring ahead of the bag's own answer and
 * "finished", and waits there for that "finished": when the player whose game runs the battle healed, both games waited for ever. It
 * is not sent; and as the item code reads gActiveBattler again to mark it and then puts its own value back, battler 4 marks
 * nothing (gBitTable[4] << 28 is 0). The engine's own GETMONDATA are all sent with BattleMainCB2 running. */
static u8 item_ask(u8 bufferId, const u8 *data)
{
    if (bufferId != 0 || data[0] != CTRL_GETMONDATA || *(volatile u32 *)(ADDR_gMain + 4) == ADDR_BattleMainCB2)
        return 0;
    *(volatile u8 *)ADDR_gActiveBattler = 4;
    return 1;
}

/* Hook of PrepareBufferDataTransferLink: everything a controller or the engine sends over the cable in the battle
 * (bufferId 0 = command, 1 = answer, 2 = finished). */
void link_send(u8 bufferId, u16 size, u8 *data)
{
    u8 b = *(volatile u8 *)ADDR_gActiveBattler;

    if (PAIR_ON) {
        if (item_ask(bufferId, data))
            return;
        if (MB8(MB_OFF_VL_ID) & 1) {
            if (bufferId != 0 && !link_sync(b)) {
                if (bufferId == 2)
                    LINK_EXEC &= ~(16u << b);
                return;
            }
        } else if (bufferId == 0 && LINK_EXEC == 0) {
            bufferId |= LINK_GROUP;
        }
#ifdef GAME_CFRU
        /* CFRU's MultiBattleAddSecondOpponent (its hook in BattleIntroDrawTrainersOrMonsSprites) draws the right opponent's
         * picture again after FireRed's own multi block did: alone that only marks the battler twice, but over the cable the
         * second block waits in the ring for the battler to finish the first, whose "finished" is behind it. A
         * command to a battler whose previous one is still on its way can only deadlock: it is not sent. */
        else if (bufferId == 0 && (LINK_EXEC & (1u << (b + 28))))
            return;
#endif
    }
    orig_link_send(bufferId, size, data);
}

__attribute__((naked)) static void orig_link_recv(u8 taskId)
{
    (void)taskId;
    asm volatile(GAME_ORIG_LINK_RECV ".ltorg" : : "i"((ADDR_Task_HandleCopyReceivedLinkBuffersData + 8) | 1));
}

#endif /* GAME_NO_LINK_BATTLE */
#else
#define COOP_PART COOP_PART_LINK
#include COOP_GAME_FILE
#undef COOP_PART
#endif

#ifndef GAME_NO_LINK_BATTLE
/* Hook of Task_HandleCopyReceivedLinkBuffersData (one received block per frame, in order) */
void link_recv(u8 taskId)
{
    volatile s16 *d = (volatile s16 *)(ADDR_gTasks + taskId * LINK_TASK_SIZE + 8);
    volatile u8 *blk;
    u8 kind, b;

    if (!PAIR_ON || d[15] == d[14]) {
        orig_link_recv(taskId);
        return;
    }
    if (d[15] > d[14] && d[15] == d[12]) { /* like the original: the next block is at the start of the ring */
        d[12] = 0;
        d[15] = 0;
    }
    blk = *(volatile u8 *volatile *)ADDR_gLinkBattleRecvBuffer + (u16)d[15];
    kind = blk[0];
    b = blk[1] & 3;
    blk[0] = kind & ~LINK_GROUP;
    if (kind & ~LINK_GROUP) { /* answer or finished: the original */
        /* Slave: the master's "finished" for a battler whose display-only command this game is still running would clear bit b,
         * the one that battler's RunCommand dispatches on. A handler that stays in RunCommand for two calls
         * (LinkPartnerHandleFaintAnimation: animationState 0 -> 1, then the slide) would never get its second call, bit b + 4
         * would never clear and every later block for b would wait behind it. It happens when the slave runs far enough behind
         * that the command and its "finished" sit next to each other in the ring (one block per frame). So it waits until this
         * game's controller has finished (link_send clears bit b + 4 for a command that does not sync). Once it has, buffer A
         * holds CTRL_NOP, which link_sync counts as syncing: this game's own "finished" of a synced command, which clears bit b + 4
         * itself, always goes through. */
        if (kind == 2 && (MB8(MB_OFF_VL_ID) & 1) && (LINK_EXEC & (16u << b)) && !link_sync(b))
            return;
        orig_link_recv(taskId);
        return;
    }
    if (MB8(MB_OFF_VL_ID) & 1) {
        /* never our own (bit 28 + b: this game sent it, e.g. the GETMONDATA of a Potion used from the bag,
         * pokemon.c): its controller is still in OPENBAG and the "finished" that switches it off comes behind in the ring */
        if (!(LINK_EXEC & (1u << (b + 28)))
            && (((kind & LINK_GROUP) && (LINK_EXEC & 0xF0)) || (LINK_EXEC & (16u << b)))) {
            blk[0] = kind; /* waits; the step bit stays for next time */
            return;
        }
        orig_link_recv(taskId);
    } else if (!(LINK_EXEC & (1u << b))) { /* the original copies it now and marks both players */
        orig_link_recv(taskId);
        if (!link_sync(b))
            LINK_EXEC &= ~(16u << b);
    } else {
        orig_link_recv(taskId);
    }
}
#endif /* GAME_NO_LINK_BATTLE */

/* On starting a pair battle */
static void reset_battle_state(void)
{
    u32 i;
    for (i = MB_OFF_LM_KIND; i < MB_OFF_LM_SCRIPT; i++)
        MB8(i) = 0;
    for (i = MB_OFF_BALL_T; i < MB_OFF_BATTLE_END; i++)
        MB8(i) = 0;
}

#ifndef GAME_NO_SHARED_PARTY /* the shared party of 6 and what rides on it */
#ifndef GAME_BATTLER_ARGS
__attribute__((naked)) static void orig_buffer_string(u16 id)
{
    (void)id;
#else
/* 1.9.2's BufferStringBattle(u16 stringID, u32 battler): the same 8 bytes; the battler passes through in r1 */
__attribute__((naked)) static void orig_buffer_string(u16 id, u32 battler)
{
    (void)id; (void)battler;
#endif
#ifdef GAME_CFRU_BufferStringBattle /* CFRU hooked the entry (game_syms.h): its replacement, with its own veneer register */
    asm volatile(GAME_CFRU_BufferStringBattle);
#else
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, sl\n\tmov r6, r9\n\tmov r5, r8\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_BufferStringBattle + 8) | 1));
#endif
}

#define FOE_LEVEL(slot) (((volatile u8 *)(ADDR_gEnemyParty + (slot) * POKEMON_SIZE))[84]) /* struct Pokemon.level, unencrypted */
/* A lone trainer with one Pokemon against the pair: one of the two opponent places (battlers 1 and 3) has none; which one
 * depends on the game's party layout. Returns it and, so that a text naming the other place names the living one too, points
 * its party index there (the caller restores it). 0: both places have a Pokemon. Read from the enemy party, which both games
 * hold by the intro. */
__attribute__((unused)) static u8 lone_empty_foe(void)
{
    volatile u16 *idx = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u8 b;

    for (b = 1; b <= 3; b += 2)
        if (!FOE_LEVEL(idx[b]) && FOE_LEVEL(idx[b ^ 2]))
            return b;
    return 0;
}
#undef FOE_LEVEL

#endif /* GAME_NO_SHARED_PARTY */

#define SB2_NAME_LEN    8    /* playerName[PLAYER_NAME_LENGTH + 1], at +0 */
#define LINK_PLAYER_SIZE 0x1C /* struct LinkPlayer: trainerId +4, name +8 */

#ifndef GAME_NO_SHARED_PARTY /* the shared party of 6 and what rides on it */
static void swap_player_name(u8 player)
{
    volatile u8 *a = *(volatile u8 *volatile *)ADDR_gSaveBlock2Ptr;
    volatile u8 *b = (volatile u8 *)(ADDR_gLinkPlayers + player * LINK_PLAYER_SIZE + 8);
    u8 i, t;

    for (i = 0; i < SB2_NAME_LEN; i++) {
        t = a[i];
        a[i] = b[i];
        b[i] = t;
    }
}
#endif /* GAME_NO_SHARED_PARTY */

#define COOP_PART COOP_PART_INTRO
#include COOP_GAME_FILE
#undef COOP_PART

#define COOP_PART COOP_PART_PAL
#include COOP_GAME_FILE
#undef COOP_PART

