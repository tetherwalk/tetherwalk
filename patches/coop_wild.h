// SPDX-License-Identifier: GPL-3.0-or-later

#ifdef GAME_MON_DATA_PERSONALITY
#define MON_DATA_PERSONALITY GAME_MON_DATA_PERSONALITY
#else
#define MON_DATA_PERSONALITY   0
#endif
#ifdef GAME_MON_DATA_NICKNAME
#define MON_DATA_NICKNAME GAME_MON_DATA_NICKNAME
#else
#define MON_DATA_NICKNAME      2
#endif
#ifdef GAME_MON_DATA_SPECIES
#define MON_DATA_SPECIES GAME_MON_DATA_SPECIES
#else
#define MON_DATA_SPECIES       11
#endif
#ifdef GAME_MON_DATA_LEVEL
#define MON_DATA_LEVEL GAME_MON_DATA_LEVEL
#else
#define MON_DATA_LEVEL         56
#endif
#define FLAG_SET_SEEN          2
#ifndef GAME_NICK_BUFFER /* what GetMonData(MON_DATA_NICKNAME) writes: 10 letters and EOS (the expansion: 12 and EOS) */
#define GAME_NICK_BUFFER       12
#endif
#define B_ACTION_TRY_FINISH    11
#define B_ACTION_FINISHED      12
#define POS_NONE               5  /* no battle position (0-3) */
#define BOX_NAME_MAX           9
#define ENEMY_MON(i)           ((volatile u32 *)(ADDR_gEnemyParty + (i) * POKEMON_SIZE))
#define MB_MON(off)            ((volatile u32 *)(MB_ADDR + (off)))
#define BCOMM(i)               (*(volatile u8 *)(ADDR_gBattleCommunication + (i)))
#define FLAGS                  (*(volatile u32 *)ADDR_gBattleTypeFlags)
#define EXEC_FLAGS             (*(volatile u32 *)ADDR_gBattleControllerExecFlags)

typedef u32 (*GetMonFn)(volatile void *, int, volatile u8 *);

#ifndef GAME_NO_WILD_PAIR /* wild 2v2, captures and the free Ball */
static u8 wild_on(void) { return PAIR_ON && MB8(MB_OFF_PB_WILD); }

#ifndef GAME_NO_WILD_BALL /* only the Ball and the catch read it */
#ifndef GAME_MON_HP_AT /* where the party Pokemon keeps its hp (this build's flat struct: 62) */
#define GAME_MON_HP_AT 86
#endif
static u16 mon_hp(u8 i) { return *(volatile u16 *)(ADDR_gEnemyParty + i * POKEMON_SIZE + GAME_MON_HP_AT); }
#endif

#define COOP_PART COOP_PART_WILD_GEN
#include COOP_GAME_FILE
#undef COOP_PART

/* Shiny odds: the wild Pokemon just made is made again (CreateWildMon: same species and level, a new
 * personality and IVs) up to MB_OFF_SHINY more times until one is shiny. */
static void shiny_rolls(void)
{
    GetMonFn get = (GetMonFn)ADDR_GetMonData3;
    volatile u32 *m = ENEMY_MON(0);
    u8 n = MB8(MB_OFF_SHINY);
    u32 x;

    while (n--) {
        x = m[0] ^ m[1]; /* personality ^ OT id */
#ifdef GAME_MON_IS_SHINY /* this build: a stored field */
        (void)x;
        if (GAME_MON_IS_SHINY(m))
            return;
#elif !defined(GAME_MON_SHINY_BIT)
        if ((u16)(x ^ (x >> 16)) < 8)
            return;
#else /* the expansion: the box's shinyModifier bit (the u16 at +0x1E) flips the test (1.9.2 GetBoxMonData, MON_DATA_IS_SHINY) */
        if (((u16)(x ^ (x >> 16)) < 8) != ((((volatile u16 *)m)[15] >> GAME_MON_SHINY_BIT) & 1))
            return;
#endif
        GAME_REMAKE_WILD_MON((u16)get(m, MON_DATA_SPECIES, NULL), (u8)get(m, MON_DATA_LEVEL, NULL));
    }
}

/* Entry hooks of TryGenerateWildMon and GenerateFishingWildMon: they note which table and method generated the wild Pokémon. */
u8 wild_gen_land(u32 info, u8 area, u8 flags)
{
    u8 r;

    MB32(MB_OFF_WG_INFO) = info;
    MB8(MB_OFF_WG_KIND) = 1;
    MB8(MB_OFF_WG_ARG) = area;
    r = orig_gen_land(info, area, flags);
    if (r)
        shiny_rolls();
#ifdef GAME_NO_WILD_FISH /* nothing notes the fishing table here: a refused roll (Repel) leaves no table behind for the rod */
    else
        MB32(MB_OFF_WG_INFO) = 0;
#endif
    return r;
}

#ifndef GAME_NO_WILD_FISH
u16 wild_gen_fish(u32 info, u8 rod)
{
    u16 r;

    MB32(MB_OFF_WG_INFO) = info;
    MB8(MB_OFF_WG_KIND) = 2;
    MB8(MB_OFF_WG_ARG) = rod;
    r = orig_gen_fish(info, rod);
    shiny_rolls();
    return r;
}
#endif

#define COOP_PART COOP_PART_WILD_PAIR
#include COOP_GAME_FILE
#undef COOP_PART

#ifndef GAME_NO_WILD_INTRO
__attribute__((naked)) static void orig_intro(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, sl\n\tmov r6, r9\n\tmov r5, r8\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_BattleIntroDrawTrainersOrMonsSprites + 8) | 1));
}

/* In the multi the right opponent (3 on Emerald, 1 on FireRed) draws a trainer on top of its Pokémon: while the opening
 * pictures are prepared it is not in that position (GetBattlerSide still says opponent). */
void wild_intro(void)
{
    volatile u8 *pos = (volatile u8 *)ADDR_gBattlerPositions;
    u8 saved = pos[GAME_WILD_RIGHT_BATTLER];

    if (wild_on())
        pos[GAME_WILD_RIGHT_BATTLER] = POS_NONE;
    orig_intro();
    pos[GAME_WILD_RIGHT_BATTLER] = saved;
}
#endif

#define COOP_PART COOP_PART_FINISH
#include COOP_GAME_FILE
#undef COOP_PART

#if !defined(GAME_BATTLER_ARGS) && !defined(GAME_WILD_RUN_PART) /* GAME_WILD_RUN_PART: the game file's own (this build) */
__attribute__((naked)) static void orig_run(void)
{
    asm volatile("push {r4, r5, r6, lr}\n\tldr r4, =%c0\n\tldr r1, =%c1\n\tldr r5, =%c2\n\t"
                 "ldr r3, =%c3\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gBattlerAttacker), "i"(ADDR_gBattlerByTurnOrder), "i"(ADDR_gCurrentTurnActionNumber),
                     "i"((ADDR_HandleAction_Run + 8) | 1));
}
#define GAME_RUN_FAILED_CLEAR(b) ((void (*)(u8))ADDR_ClearFuryCutterDestinyBondGrudge)(b)
#else
#define COOP_PART COOP_PART_WILD_RUN
#include COOP_GAME_FILE
#undef COOP_PART
#endif

/* Running: the native wild formula (TryRunFromBattle, speeds and attempts). With the link the game would count the battle as
 * abandoned and with the double one cannot run: both are removed while it is decided. If it goes well, it ends for both. */
void wild_run(void)
{
    u32 saved = FLAGS;
    u8 att = ((volatile u8 *)ADDR_gBattlerByTurnOrder)[*(volatile u8 *)ADDR_gCurrentTurnActionNumber];

    /* cheat: the player's side always gets away (the native outcome, as TryRunFromBattle sets it) */
    if ((MB8(MB_OFF_RULES) & RULE_FLEE) && !(saved & GAME_BT_TRAINER) && !(att & 1)) {
        *(volatile u8 *)ADDR_gCurrentTurnActionNumber = *(volatile u8 *)ADDR_gBattlersCount;
        *(volatile u8 *)ADDR_gBattleOutcome = 4; /* B_OUTCOME_RAN */
        return;
    }
    /* "both" (lua/lib/rules.lua pair_flee): while the partner's battler stands and did not choose Run too, the run fails the
     * native way (as TryRunFromBattle failing: "Can't escape!") */
    if (wild_on() && (MB8(MB_OFF_RULES) & RULE_BOTH) && !(att & 1)
        && !(*(volatile u8 *)ADDR_gAbsentBattlerFlags & (1 << (att ^ 2)))
        && ((volatile u8 *)ADDR_gChosenActionByBattler)[att ^ 2] != 3 /* B_ACTION_RUN */) {
        *(volatile u8 *)ADDR_gBattlerAttacker = att;
        GAME_RUN_FAILED_CLEAR(att);
        BCOMM(5) = 3; /* MULTISTRING_CHOOSER = B_MSG_CANT_ESCAPE_2 */
        *(volatile u32 *)ADDR_gBattlescriptCurrInstr = ADDR_BattleScript_PrintFailedToRunString;
        *(volatile u8 *)ADDR_gCurrentActionFuncId = 10; /* B_ACTION_EXEC_SCRIPT */
        return;
    }
    if (wild_on())
        FLAGS = saved & ~(GAME_BT_LINK | GAME_BT_DOUBLE);
    orig_run();
    FLAGS = saved;
}

#endif /* GAME_NO_WILD_PAIR: friendly fire is a pair-battle rule, not a wild one */

#ifndef GAME_FF_TARGETS
/* Friendly fire off (RULE_NO_FF): the two commands that walk a spread move's targets (Earthquake, Magnitude, Explosion,
 * Self-Destruct, Teeter Dance: MOVE_TARGET_FOES_AND_ALLY) rewritten as in the ROM, plus one skip: in a pair battle, a battler of
 * the pair's side never targets its partner (attacker ^ 2). The opponents' spread moves keep hitting their own ally. */
static u8 ff_skip(u8 t)
{
    u8 att = *(volatile u8 *)ADDR_gBattlerAttacker;

    if (t == att || (*(volatile u8 *)ADDR_gAbsentBattlerFlags & (1 << t)))
        return 1;
    return (MB8(MB_OFF_RULES) & RULE_NO_FF) && PAIR_ON && !(att & 1) && t == (att ^ 2);
}

/* Cmd_selectfirstvalidtarget */
void ff_first(void)
{
    u8 t, n = *(volatile u8 *)ADDR_gBattlersCount;

    for (t = 0; t < n && ff_skip(t); t++)
        ;
    *(volatile u8 *)ADDR_gBattlerTarget = t;
    *(volatile u32 *)ADDR_gBattlescriptCurrInstr += 1;
}

/* Cmd_jumpifnexttargetvalid: the jump pointer is unaligned in the script */
void ff_next(void)
{
    const u8 *p = *(const u8 *volatile *)ADDR_gBattlescriptCurrInstr;
    u8 t, n = *(volatile u8 *)ADDR_gBattlersCount;

    if (FLAGS & GAME_BT_DOUBLE) {
        t = *(volatile u8 *)ADDR_gBattlerTarget;
        do
            t++;
        while (t < n && ff_skip(t));
        *(volatile u8 *)ADDR_gBattlerTarget = t;
        if (t < n) {
            *(volatile u32 *)ADDR_gBattlescriptCurrInstr = p[1] | p[2] << 8 | p[3] << 16 | (u32)p[4] << 24;
            return;
        }
    }
    *(volatile u32 *)ADDR_gBattlescriptCurrInstr = (u32)p + 5;
}
#endif /* GAME_FF_TARGETS */

#if !defined(GAME_NO_WILD_PAIR) && !defined(GAME_NO_WILD_BALL) /* the run check, the Ball and the catch */

#ifndef GAME_BATTLER_ARGS
/* On choosing Run: with the link it is always "possible"; without it, it looks at Shadow Tag, Arena Trap, Mean Look... */
u8 wild_run_check(void)
{
    u32 saved = FLAGS;
    u8 r;

    if ((MB8(MB_OFF_RULES) & RULE_FLEE) && !(saved & GAME_BT_TRAINER))
        return 0;
    if (wild_on())
        FLAGS = saved & ~GAME_BT_LINK;
    r = ((U8Fn)ADDR_IsRunningFromBattleImpossible)();
    FLAGS = saved;
    return r;
}
#endif

#define COOP_PART COOP_PART_BALL_USE
#include COOP_GAME_FILE
#undef COOP_PART

#ifndef GAME_BATTLER_ARGS
#ifdef GAME_CFRU_BALL /* CFRU's own Cmd_handleballthrow (its 8 first bytes: push {r4-r7, lr}; ldr r3, =gBattleControllerExecFlags; ldr r4, [r3]; sub sp, #28) */
__attribute__((naked)) static void orig_ball(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tldr r3, =%c0\n\tldr r4, [r3]\n\tsub sp, #28\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gBattleControllerExecFlags), "i"((GAME_CFRU_BALL + 8) | 1));
}
#define BALL_SUCCESS_SCRIPT GAME_CFRU_BALL_SUCCESS
#else
#ifdef GAME_CFRU_BALL_SUCCESS
#define BALL_SUCCESS_SCRIPT GAME_CFRU_BALL_SUCCESS
#else
#define BALL_SUCCESS_SCRIPT ADDR_BattleScript_SuccessBallThrow
#endif
__attribute__((naked)) static void orig_ball(void)
{
#ifdef GAME_ORIG_BALL /* the engine's own command (CFRU's) */
    GAME_ORIG_BALL();
#else
    asm volatile("push {r4, r5, r6, lr}\n\tmov r4, #0\n\tldr r0, =%c0\n\tldr r0, [r0]\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gBattleControllerExecFlags), "i"((ADDR_Cmd_handleballthrow + 8) | 1));
#endif
}
#ifndef GAME_CATCH_IN_SLOT3 /* the caught one stands on enemy slot 3 */
#define GAME_CATCH_IN_SLOT3() (*(volatile u8 *)ADDR_gBattlerTarget == GAME_WILD_SLOT3_BATTLER)
#endif
#endif

/* Throwing the Ball (master). The opponent is the one the thrower chose (ball_choose: byte 3 of their answer in gBattleBufferB) or,
 * with no choice, the one in front; if that one has already fallen, the other. The game throws at the attacker's opponent in front: while
 * the command runs, the attacker is the one in front of the target (the animation goes to that battler; ball_* take it from the thrower).
 * If it captures, the caught one goes to slot 0 (the texts, the Pokédex and the nickname read from there), who threw it is noted and the
 * attacker becomes 0 (the nickname and the delivery look at the attacker's opponent in front). */
void wild_ball(void)
{
    volatile u8 *att = (volatile u8 *)ADDR_gBattlerAttacker;
    u8 a = *att, who, t;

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
#ifdef GAME_CFRU_BALL_THROW
    /* CFRU's command aims by itself (Radical Red): at the battler on B_POSITION_OPPONENT_RIGHT while its party Pokémon has
     * HP, else at the one on the left. That party HP (the copy CFRU reads; the battle copy, which the odds use, is untouched) reads 0
     * during the call for a throw at the left one, and at least 1 for a throw at the right one. */
    {
        u8 right = ((volatile u8 *)ADDR_gBattlerPositions)[3] == 3 ? 3 : 1; /* B_POSITION_OPPONENT_RIGHT */
        volatile u16 *hp = (volatile u16 *)(ADDR_gEnemyParty
            + ((volatile u16 *)ADDR_gBattlerPartyIndexes)[right] * POKEMON_SIZE + 86);
        u16 keep = *hp;
        *hp = t == right ? (keep ? keep : 1) : 0;
        orig_ball();
        *hp = keep;
    }
#elif defined(GAME_CFRU_BALL)
    /* CFRU picks its own target (the right opponent unless that one's party Pokémon has no HP, via its GetBankPartyData: the u16 at
     * +0x56): to throw at the left one it sees the right one as fallen for the length of the command */
    {
        volatile u16 *hp = 0;
        u16 saved = 0;

        if (t == 1 && !battler_hp_zero(3)) {
            hp = (volatile u16 *)((u32)ENEMY_MON(((volatile u16 *)ADDR_gBattlerPartyIndexes)[3]) + 0x56);
            saved = *hp;
            *hp = 0;
        }
        orig_ball();
        if (hp)
            *hp = saved;
    }
#elif defined(GAME_CATCH_ABSENT_LEFT)
    /* this build's command throws at GetCatchingBattler() (the left opponent while it stands, else the right), as 1.9.2's: the right
     * one chosen while the left stands is reached by marking the left absent for the command only */
    {
        volatile u8 *absent = (volatile u8 *)ADDR_gAbsentBattlerFlags;
        u8 keep = *absent;

        if (t == GAME_WILD_SLOT3_BATTLER)
            *absent = keep | 2; /* battler 1 */
        orig_ball();
        *absent = keep;
    }
#else
    orig_ball();
#endif
    if ((u32)SCRIPT_IP == BALL_SUCCESS_SCRIPT
#ifdef GAME_BALL_SUCCESS_NO_NICK /* this build's second success script: no nickname question */
        || (u32)SCRIPT_IP == GAME_BALL_SUCCESS_NO_NICK
#endif
        ) {
#ifdef GAME_CFRU_BALL /* CFRU's command leaves gBattlerTarget on its own pick: the swap follows the target this function chose */
        if (t == GAME_WILD_SLOT3_BATTLER) {
#else
        if (GAME_CATCH_IN_SLOT3()) {
#endif
            u32 tmp[POKEMON_SIZE / 4];
            move_mon(tmp, ENEMY_MON(0));
            move_mon(ENEMY_MON(0), ENEMY_MON(3));
            move_mon(ENEMY_MON(3), tmp);
#ifdef GAME_CFRU_BALL /* the Ball CFRU wrote (struct Pokemon +0x2A, in the clear) went to the other one: the caught one carries it */
            ((volatile u8 *)ENEMY_MON(0))[0x2A] = ((volatile u8 *)ENEMY_MON(3))[0x2A];
#endif
            MB8(MB_OFF_CATCH_SWAP) = 1;
        }
        MB8(MB_OFF_CATCH_WHO) = who + 1;
        *att = 0;
        GAME_CATCH_INDEXES();
    } else {
        *att = a;
    }
}
#else
#define COOP_PART COOP_PART_WILD_BALL
#include COOP_GAME_FILE
#undef COOP_PART
#endif

/* ---- The capture in the thrower's game ----
 * If B threw, the Pokédex ("caught"), its page and the nickname are done in B's game with the native command (lm_run, as on
 * levelling up) and the master waits for the answer. If A threw, everything is the original on the master. The caught one enters no
 * party during the battle: at the end, Lua gives it to the thrower (CMD_GIVE_MON: party or, if full, box). */
static u8 catch_far(void) { return is_master() && MB8(MB_OFF_CATCH_WHO) == 2; }

/* Asks the thrower for the command; returns their answer or LM_NONE while waiting */
static u8 catch_wait(u8 kind)
{
    u8 a;

    if (!MB8(MB_OFF_CATCH_WAIT)) {
        lm_post(kind);
        MB8(MB_OFF_CATCH_WAIT) = 1;
        return LM_NONE;
    }
    a = lm_answer();
    if (a != LM_NONE)
        MB8(MB_OFF_CATCH_WAIT) = 0;
    return a;
}

/* 0 = continues (ip + 5), 1 = jumps */
static void catch_jump(u8 a)
{
    SCRIPT_IP = a == 0 ? SCRIPT_IP + 5 : script_ptr_at(SCRIPT_IP + 1);
}

#ifndef GAME_BATTLER_ARGS /* the expansion's is in its CATCH part */
#ifdef GAME_CFRU_DEX /* CFRU's own command (push {r0-r2, r4-r7, lr}; bl <side helper>; ldr r3, =<its EWRAM variable>), replayed through a register */
__attribute__((naked)) static void orig_catch_dex(void)
{
    asm volatile("push {r0, r1, r2, r4, r5, r6, r7, lr}\n\tldr r3, =%c0\n\tbl 1f\n\tb 2f\n1:\tbx r3\n2:\tldr r3, =%c1\n\t"
                 "ldr r2, =%c2\n\tbx r2\n\t.ltorg"
                 : : "i"(GAME_CFRU_CATCH_SIDE | 1), "i"(GAME_CFRU_DEX_PTR), "i"((GAME_CFRU_DEX + 8) | 1));
}
#define CATCH_DEX_NATIVE GAME_CFRU_DEX
#else
#define CATCH_DEX_NATIVE ADDR_Cmd_trysetcaughtmondexflags
__attribute__((naked)) static void orig_catch_dex(void)
{
#ifdef GAME_ORIG_CATCH_DEX /* the engine's own command (CFRU's) */
    GAME_ORIG_CATCH_DEX();
#else
    asm volatile("push {r4, r5, lr}\n\tldr r4, =%c0\n\tadd r0, r4, #0\n\tmov r1, #11\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gEnemyParty), "i"((ADDR_Cmd_trysetcaughtmondexflags + 8) | 1));
#endif
}
#endif
#endif
#define COOP_PART COOP_PART_CATCH
#include COOP_GAME_FILE
#undef COOP_PART
#ifndef GAME_BATTLER_ARGS /* the expansion's is in its CATCH part */
__attribute__((naked)) static u8 orig_catch_count(void)
{
#ifdef GAME_ORIG_CATCH_COUNT_HEAD /* another build's head (tools/games/<id>.mjs stubHeads) */
    asm volatile(GAME_ORIG_CATCH_COUNT_HEAD ".ltorg"
                 : : "i"((ADDR_CalculatePlayerPartyCount + 8) | 1), "i"(ADDR_gPlayerPartyCount));
#else
    asm volatile("push {r4, lr}\n\tldr r0, =%c0\n\tmov r1, #0\n\tstrb r1, [r0]\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_gPlayerPartyCount), "i"((ADDR_CalculatePlayerPartyCount + 8) | 1));
#endif
}
#endif

void catch_dex(void)
{
    u8 a;

    if (!catch_far()) {
        orig_catch_dex();
        return;
    }
    if ((a = catch_wait(LM_DEX)) != LM_NONE)
        catch_jump(a);
}

void catch_dexinfo(void)
{
    if (!catch_far()) {
        orig_catch_dexinfo();
        return;
    }
    if (catch_wait(LM_DEXINFO) != LM_NONE)
        SCRIPT_IP = SCRIPT_IP + 1;
}

/* With the thrower's party full, the "sent to the PC" message always comes from the battle (printfromtable, in both games),
 * also after nicknaming: the name screen does not show it (catch_count) and the nickname does not skip the message. */
static u8 thrower_full(void)
{
    u8 who = MB8(MB_OFF_CATCH_WHO);
    return who != 0 && MB8(MB_OFF_PARTY_N_A + who - 1) >= PARTY_SIZE;
}

void catch_nick(void)
{
    const volatile u8 *ip = SCRIPT_IP;
    u8 a;

    if (!catch_far()) {
        orig_catch_nick();
        if (wild_on() && is_master() && thrower_full() && (u32)SCRIPT_IP == (u32)script_ptr_at(ip + 1))
            SCRIPT_IP = ip + 5;
        return;
    }
    if ((a = catch_wait(LM_NICK)) != LM_NONE)
        catch_jump(a);
}

/* ---- "X was sent to PC box Y" in both games ----
 * The texts are the thrower's (their PC, their nickname) and are computed once in their game when the nickname is final, with the
 * same as givecaughtmon (IsDestinationBoxFull leaves the box and the flag as CopyMonToPC does when giving the caught one afterwards):
 * gStringVar1 = box it goes to, gStringVar2 = nickname, gStringVar3 = the one that was full; the chooser 0 or 2 (+1 with Lanette's PC).
 * Lua sends them to the other game ("ct"). The master does not print the message until they are in both (CATCH_STR_IN). */
static void copy_str(volatile u8 *dst, const volatile u8 *src, u8 size)
{
    u8 i;

    for (i = 0; i + 1 < size && src[i] != TEXT_EOS; i++)
        dst[i] = src[i];
    dst[i] = TEXT_EOS;
}

static void apply_strings(void)
{
    copy_str((volatile u8 *)ADDR_gStringVar1, (volatile u8 *)(MB_ADDR + MB_OFF_STR1), BOX_NAME_MAX + 1);
    copy_str((volatile u8 *)ADDR_gStringVar2, (volatile u8 *)(MB_ADDR + MB_OFF_STR2), 11);
    copy_str((volatile u8 *)ADDR_gStringVar3, (volatile u8 *)(MB_ADDR + MB_OFF_STR3), BOX_NAME_MAX + 1);
}

static void catch_box_strings(void)
{
    typedef const u8 *(*BoxNameFn)(u8);
    u8 c = ((U8Fn)ADDR_IsDestinationBoxFull)() ? 2 : 0, nick[GAME_NICK_BUFFER];

    if (((FlagGetFn)ADDR_FlagGet)(GAME_FLAG_SYS_PC_LANETTE))
        c++;
    copy_str((volatile u8 *)(MB_ADDR + MB_OFF_STR1),
             ((BoxNameFn)ADDR_GetBoxNamePtr)((u8)((u16 (*)(u16))ADDR_VarGet)(GAME_VAR_PC_BOX_TO_SEND_MON)), BOX_NAME_MAX + 1);
    ((GetMonFn)ADDR_GetMonData3)(ENEMY_MON(0), MON_DATA_NICKNAME, nick);
    copy_str((volatile u8 *)(MB_ADDR + MB_OFF_STR2), nick, 11);
    copy_str((volatile u8 *)(MB_ADDR + MB_OFF_STR3), ((BoxNameFn)ADDR_GetBoxNamePtr)(((U8Fn)ADDR_GetPCBoxToSendMon)()),
             BOX_NAME_MAX + 1);
    MB8(MB_OFF_CATCH_STR_C) = c;
    apply_strings();
    MB8(MB_OFF_CATCH_READY) = 1;
}

/* In the pair wild battle givecaughtmon gives nothing (Lua does it at the end): with the thrower's party full, it waits until
 * the box texts are in both games and leaves the message's chooser. */
void catch_give(void)
{
    if (!wild_on() || !is_master()) {
        orig_catch_give();
        return;
    }
    if (thrower_full()) {
        if (MB8(MB_OFF_CATCH_WHO) == 1 && !MB8(MB_OFF_CATCH_READY))
            catch_box_strings();
        if (!MB8(MB_OFF_CATCH_STR_IN))
            return;
        apply_strings();
        BCOMM(GAME_MULTISTRING_CHOOSER) = MB8(MB_OFF_CATCH_STR_C);
    }
    SCRIPT_IP = SCRIPT_IP + 1;
}

/* After a capture, "how many are in the party?" is the thrower's party outside the battle (in the battle it is 6), in the
 * game that runs the command (the thrower's). On the name screen, 0: its "sent to the PC" message is given by the battle in
 * both games (catch_nick). It does not touch gPlayerPartyCount. */
u8 catch_count(void)
{
    if (PAIR_ON && MB8(MB_OFF_CATCH_WHO))
        return *(volatile u32 *)(ADDR_gMain + 4) == ADDR_BattleMainCB2 ? MB8(MB_OFF_PARTY_N_A + (MB8(MB_OFF_VL_ID) & 1)) : 0;
    return orig_catch_count();
}

#ifndef GAME_BATTLER_ARGS
/* On the slave (B threw): the native capture command over a one-command script (see lm_run). The caught one is in
 * slot 0 (Lua wrote it); attacker 0 and target 1 are what those commands expect. */
static void catch_run(volatile u8 *fake, u8 kind)
{
    volatile u8 *att = (volatile u8 *)ADDR_gBattlerAttacker, *tgt = (volatile u8 *)ADDR_gBattlerTarget;
    u8 sa = *att, st = *tgt, active = *(volatile u8 *)ADDR_gActiveBattler, ans = LM_NONE;
    const volatile u8 *saved = SCRIPT_IP, *ip;
    u32 target = (u32)(fake + 6);
#ifdef GAME_CATCH_RUN_INDEXES
    /* this build's commands read the caught one through GetCatchingBattler's party index, as 1.9.2's: both opponents point at slot 0
     * while they run */
    volatile u16 *idx = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u16 i1 = idx[1], i3 = idx[3];

    idx[1] = idx[3] = 0;
#endif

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
    SCRIPT_IP = fake;
#ifdef GAME_CFRU_DEX_FLAGS
    /* CFRU's dex command (Radical Red) reads the target's Pokémon through gBattlerPartyIndexes: slot 0 while it runs */
    {
        volatile u16 *idx = (volatile u16 *)ADDR_gBattlerPartyIndexes;
        u16 keep = idx[1];
        idx[1] = 0;
        ((VoidFn)(kind == LM_DEX ? GAME_CFRU_DEX_FLAGS | 1
                  : kind == LM_DEXINFO ? ADDR_Cmd_displaydexinfo : ADDR_Cmd_trygivecaughtmonnick))();
        idx[1] = keep;
    }
#else
#ifdef GAME_CFRU_DEX /* experiment: CFRU's native Pokédex command is 's (its flags are CFRU's own): this one only advances */
    if (kind == LM_DEX)
        SCRIPT_IP = fake + 5;
    else
#endif
    ((VoidFn)(kind == LM_DEX ? CATCH_DEX_NATIVE
              : kind == LM_DEXINFO ? ADDR_Cmd_displaydexinfo : ADDR_Cmd_trygivecaughtmonnick))();
#endif
    ip = SCRIPT_IP;
    if (kind == LM_DEXINFO ? ip == fake + 1 : ip == fake + 5)
        ans = 0;
    else if (kind != LM_DEXINFO && ip == fake + 6)
        ans = 1;
    SCRIPT_IP = saved;
    *att = sa;
    *tgt = st;
    *(volatile u8 *)ADDR_gActiveBattler = active;
#ifdef GAME_CATCH_RUN_INDEXES
    idx[1] = i1;
    idx[3] = i3;
#endif
    if (ans != LM_NONE) {
        if (kind == LM_NICK && thrower_full()) {
            ans = 0; /* the "sent to the PC" message, from the battle (catch_nick) */
            catch_box_strings();
        }
        MB8(MB_OFF_LM_RUN) = 0;
        MB8(MB_OFF_LM_ANS) = ans;
    }
}
#else
#define COOP_PART COOP_PART_CATCH_RUN
#include COOP_GAME_FILE
#undef COOP_PART
#endif

#endif /* GAME_NO_WILD_PAIR, GAME_NO_WILD_BALL */

/* ---- Evolution after a pair battle (command CMD_EVOLVE, in the world) ----
 * The native scene (can be cancelled with B) on slot `slot` of this game's party, if it is due to evolve; on
 * finishing it returns to the world as after a battle. CMD_RESULT 1 = does not evolve. */
#ifndef GAME_EVOLUTION_TARGET /* EVO_MODE_NORMAL, no item */
#define GAME_EVOLUTION_TARGET(mon) ((u16 (*)(volatile void *, u8, u16))ADDR_GetEvolutionTargetSpecies)(mon, 0, 0)
#endif

static void start_evolution(u8 slot)
{
    u16 species;

    if (slot >= PARTY_SIZE)
        return;
    species = GAME_EVOLUTION_TARGET(PARTY_MON(slot));
    if (species == 0)
        return;
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((VoidFn)ADDR_FreezeObjectEvents)();
    ((VoidFn)ADDR_StopPlayerAvatar)();
    *(volatile u32 *)ADDR_gCB2_AfterEvolution = ADDR_CB2_ReturnToField;
    *(volatile u32 *)ADDR_gFieldCallback = GAME_EVOLUTION_FIELD_CB;
    ((void (*)(volatile void *, u16, u8, u8))ADDR_BeginEvolutionScene)(PARTY_MON(slot), species, 1, slot);
    MB8(MB_OFF_CMD_RESULT) = 0;
}

/* Command CMD_GIVE_MON (in the world): the caught one as is (Lua has already given it the thrower's original trainer without changing
 * its shininess). The same as GiveMonToPlayer without touching the trainer: to the first free
 * slot of the party or, if full, to the PC (CopyMonToPC, the box that applies). CMD_RESULT = MON_GIVEN_TO_PARTY/PC, CANT_GIVE. */
static u8 give_mon(void)
{
    volatile void *src = (volatile void *)(MB_ADDR + MB_OFF_WILD_A);
    u8 i;

    for (i = 0; i < PARTY_SIZE; i++) {
        if (((GetMonFn)ADDR_GetMonData3)(PARTY_MON(i), MON_DATA_SPECIES, NULL) == 0) {
            ((void (*)(volatile void *, volatile void *, u32))ADDR_CopyMon)(PARTY_MON(i), src, POKEMON_SIZE);
            *(volatile u8 *)ADDR_gPlayerPartyCount = i + 1;
            return 0;
        }
    }
    return ((u8 (*)(volatile void *))ADDR_CopyMonToPC)(src);
}

/* Command CMD_PICKUP (in the world): native Pickup (Cmd_pickup) on this game's party. The command advances the battle's script
 * pointer: it is left as it was. */
static void pickup(void)
{
    const volatile u8 *saved = SCRIPT_IP;

    ((VoidFn)ADDR_Cmd_pickup)();
    SCRIPT_IP = saved;
    MB8(MB_OFF_CMD_RESULT) = 0;
}

