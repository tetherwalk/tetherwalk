// SPDX-License-Identifier: GPL-3.0-or-later

/* ======================================================================================
 * Virtual cable and pair battle
 *
 * Included by coop.c after coop_field.h. Also holds the Final Duel, the common party of 6, the trio pool rule, the
 * baton-pass / roar / whirlwind handling and the party order on the battle's party screen.
 *
 * The game believes there is a 2-player cable. HandleLinkConnection calls vlink_main1 instead
 * of LinkMain1 (which reads the serial port): every frame the link command the game
 * prepared (gSendCmd) goes to the mailbox's outgoing queue and comes back as received from the player itself,
 * and the partner's next command (incoming queue, filled by Lua from the network) arrives as
 * received from them. Everything else (player exchange, blocks, closings) is the game's own code.
 * ====================================================================================== */

#define LINK_STAT_MASTER           0x20u
#define LINK_STAT_CONN_ESTABLISHED 0x40u
#define LINK_PLAYER_COUNT_SHIFT    2
#define RECV_ROWS                  5   /* gRecvCmds[MAX_RFU_PLAYERS][CMD_LENGTH] */
#define CMD_WORDS                  8
#define LINKCMD_INIT_BLOCK         0xBBBB /* pret include/link.h */
#ifdef GAME_MON_FLAT /* this build's flat 76-byte Pokemon (100 put trainer B's party past gEnemyParty's end) */
#define POKEMON_SIZE               GAME_POKEMON_SIZE
#else
#define POKEMON_SIZE               100 /* sizeof(struct Pokemon) */
#endif
#define REG_SIOCNT_ADDR            0x04000128u

typedef u32 (*LinkMain1Fn)(u8 *, u16 *, u16 *);
typedef u8 (*CreatePartyFn)(void *, u16, u8);
typedef u8 (*U8Fn)(void);
typedef u16 (*U16Fn)(void);
typedef void (*StartTaskFn)(u8, u16);
typedef void (*TaskFn)(u8);
typedef u8 (*CreateTaskFn)(TaskFn, u8);
typedef void (*FadeFn)(u8, u8);
typedef u8 (*VarSetFn)(u16, u16);

static void copy_cmd(volatile u16 *dst, const volatile u16 *src)
{
    u8 i;
    for (i = 0; i < CMD_WORDS; i++)
        dst[i] = src[i];
}

void pair_abort(void);
typedef void (*SetCb2Fn)(VoidFn);

#ifdef ADDR_LinkMain2
/* ---- a block goes whole ----
 * The engine moves one command of 14 bytes a frame, the pace of a real cable, after three empty frames: the exchange of both parties
 * and the Pokemon's data at the start took some 5 seconds of nothing else. Both ends of this cable are queues, so in a pair battle a
 * frame runs several of the engine's own steps (LinkMain2) while a block is on its way, ours or the partner's. Never for any other
 * command: the call for the players' data and the closing keep the engine's pace. The order of the commands does not change, so the
 * partner's game may be of a build that takes them one a frame.
 * CABLE_STEPS bounds the frame's extra work; CABLE_ROOM is what is always left free in the queue Lua empties once a frame. */
#define LINKCMD_CONT_BLOCK 0x8888
#define CABLE_STEPS        12
#define CABLE_ROOM         8
#define MAIN_HELD_KEYS     0x2C /* struct Main */

static u8 cable_more(u8 me)
{
    u32 cb = *(volatile u32 *)ADDR_gLinkCallback & ~1u;
    u8 tail = MB8(MB_OFF_VL_IN_TAIL);
    u16 cmd;

    if (!*(volatile u8 *)ADDR_sLinkOpen || !(*(volatile u32 *)ADDR_gLinkStatus & LINK_STAT_CONN_ESTABLISHED)
        || (u8)(MB8(MB_OFF_VL_OUT_HEAD) - MB8(MB_OFF_VL_OUT_TAIL)) > VL_RING - CABLE_ROOM)
        return 0;
    if (cb == (ADDR_LinkCB_BlockSendBegin & ~1u) || cb == (ADDR_LinkCB_BlockSend & ~1u))
        return !((volatile u8 *)ADDR_gBlockReceivedStatus)[me]; /* our last block is still to be picked up here */
    if (cb != 0 || tail == MB8(MB_OFF_VL_IN_HEAD))
        return 0;
    cmd = *(volatile u16 *)(MB_ADDR + MB_OFF_VL_IN + (tail & (VL_RING - 1)) * VL_CMD_BYTES);
    return cmd == LINKCMD_CONT_BLOCK
        || (cmd == LINKCMD_INIT_BLOCK && !((volatile u8 *)ADDR_gBlockReceivedStatus)[me ^ 1] && !link_ring_full());
}
#endif

u32 vlink_main1(u8 *shouldAdvance, u16 *sendCmd, u16 *recvCmds)
{
    u8 me, i, head, tail;
    volatile u16 *in;
#ifdef ADDR_LinkMain2
    u8 steps = 1;
#endif
    u32 cb2 = *(volatile u32 *)(ADDR_gMain + 4);

    /* Lua cancels the battle (the partner left): as soon as the battle has really started (CB2_InitBattle has already
     * reserved its resources), out with the battle loop and back to the world on the next frame (pair_abort). */
    if (MB8(MB_OFF_PB_ABORT) == 1 && cb2 != ADDR_CB2_Overworld && cb2 != ADDR_CB2_InitBattle) {
        MB8(MB_OFF_PB_ABORT) = 2;
        *(volatile u32 *)ADDR_gMain = *(volatile u32 *)ADDR_gPreBattleCallback1; /* callback1: neither BattleMainCB1 nor link */
        ((SetCb2Fn)ADDR_SetMainCallback2)(pair_abort);
    }
    if (!MB8(MB_OFF_VL_ACTIVE))
        return ((LinkMain1Fn)ADDR_LinkMain1)(shouldAdvance, sendCmd, recvCmds);

    me = MB8(MB_OFF_VL_ID) & 1;
    *shouldAdvance = 0;
#ifdef ADDR_LinkMain2
step:
#endif
    for (i = 0; i < RECV_ROWS * CMD_WORDS; i++)
        recvCmds[i] = 0;
    /* With the link closed LinkMain2 does not run: gSendCmd keeps the last command and the
     * partner's wait in the queue until the game opens it again (OpenLink). */
    if (*(volatile u8 *)ADDR_sLinkOpen) {
        if (sendCmd[0] != 0) {
            head = MB8(MB_OFF_VL_OUT_HEAD);
            if ((u8)(head - MB8(MB_OFF_VL_OUT_TAIL)) < VL_RING) {
                copy_cmd((volatile u16 *)(MB_ADDR + MB_OFF_VL_OUT + (head & (VL_RING - 1)) * VL_CMD_BYTES), sendCmd);
                MB8(MB_OFF_VL_OUT_HEAD) = head + 1;
                MB32(MB_OFF_VL_SENT) = MB32(MB_OFF_VL_SENT) + 1;
            } else {
                MB8(MB_OFF_VL_OVERFLOW) = MB8(MB_OFF_VL_OVERFLOW) + 1;
            }
            copy_cmd(&recvCmds[me * CMD_WORDS], sendCmd);
        }
        /* The game keeps a single block per player (gBlockRecvBuffer): the start of the next one overwrites the previous. With a
         * real cable both games keep in step and that does not happen; over the network, after a stall everything arrives at once and the
         * first block of the battle could land while the partner was still closing CB2_HandleStartMultiBattle, with nobody to
         * pick it up: the next one overwrote it and the battle waited forever. The start of a block waits
         * in the queue until the game has picked up the previous one, and until the battle's block ring has
         * room: the slave can be several commands behind the master (link_ring_full). */
        tail = MB8(MB_OFF_VL_IN_TAIL);
        in = (volatile u16 *)(MB_ADDR + MB_OFF_VL_IN + (tail & (VL_RING - 1)) * VL_CMD_BYTES);
        if (tail != MB8(MB_OFF_VL_IN_HEAD)
            && !(in[0] == LINKCMD_INIT_BLOCK && (((volatile u8 *)ADDR_gBlockReceivedStatus)[me ^ 1] || link_ring_full()))) {
            copy_cmd(&recvCmds[(me ^ 1) * CMD_WORDS], in);
            MB8(MB_OFF_VL_IN_TAIL) = tail + 1;
            MB32(MB_OFF_VL_RECV) = MB32(MB_OFF_VL_RECV) + 1;
        }
    }
#ifdef ADDR_LinkMain2
    if (PAIR_ON && steps++ < CABLE_STEPS && cable_more(me)) {
        ((u16 (*)(u32))ADDR_LinkMain2)(ADDR_gMain + MAIN_HELD_KEYS); /* what HandleLinkConnection does after each call to this */
        goto step;
    }
#endif
    /* LinkCB_ReadyCloseLink only announces that it is closing when nothing is left to receive */
    *(volatile u8 *)ADDR_gLastRecvQueueCount = (u8)(MB8(MB_OFF_VL_IN_HEAD) - MB8(MB_OFF_VL_IN_TAIL));
    battle_frame(me);
    return LINK_STAT_CONN_ESTABLISHED | (2u << LINK_PLAYER_COUNT_SHIFT) | (me == 0 ? LINK_STAT_MASTER : 0) | me;
}

/* Replaces GetMultiplayerId entirely (the id comes from the SIOCNT register, which says nothing here). */
u8 vlink_mp_id(void)
{
    if (MB8(MB_OFF_VL_ACTIVE))
        return MB8(MB_OFF_VL_ID) & 1;
    if (*(volatile u8 *)ADDR_gWirelessCommType == 1)
        return ((U8Fn)ADDR_Rfu_GetMultiplayerId)();
    return (*(volatile u32 *)REG_SIOCNT_ADDR >> 4) & 3;
}

#define COOP_PART COOP_PART_START
#include COOP_GAME_FILE
#undef COOP_PART

/* ---- , step 2: pair trainer battles ---- */

/* Hook: BattleSetup_StartTrainerBattle calls here instead of DoTrainerBattle (transition and start). With a partner
 * in the room the battle does not start yet: the script is already waiting (ScriptContext_Stop, as always) and Lua decides
 * on the next frame whether it goes as a pair (CMD_CHOOSE_HALF and CMD_PAIR_BATTLE) or is the original (CMD_TRAINER_BATTLE). */
void pair_trainer_battle(void)
{
    if (MB8(MB_OFF_PB_ENABLED)) {
        MB8(MB_OFF_PB_REQ) = 1;
        return;
    }
    ((VoidFn)ADDR_DoTrainerBattle)();
}

#define COOP_PART COOP_PART_END
#include COOP_GAME_FILE
#undef COOP_PART

/* ---- the Final Duel ----
 * The game's own 2-player link battle, the one of the Cable Club: LINK | TRAINER (| DOUBLE). CB2_InitBattle opens the link and
 * waits for the link players (HandleLinkBattleSetup), CB2_HandleStartBattle trades the two parties (each one's gPlayerParty is
 * the other's gEnemyParty) and decides the master; names and pictures come from gLinkPlayers. No trainer is created: the link
 * skips CreateNPCTrainerParty. PB_DUEL: 1 single, 2 double. */

void duel_end(void);

static void start_duel(void)
{
    reset_battle_state();
    *(volatile u16 *)ADDR_gTrainerBattleOpponent_A = 0;
    *(volatile u32 *)ADDR_gBattleTypeFlags = GAME_BT_LINK | GAME_BT_TRAINER | (MB8(MB_OFF_PB_DUEL) == 2 ? GAME_BT_DOUBLE : 0);
    *(volatile u32 *)(ADDR_gMain + 8) = (u32)duel_end; /* gMain.savedCallback */
    GAME_DUEL_PREPARE();
    ((VoidFn)ADDR_LockPlayerFieldControls)();
  #ifdef GAME_MUS_VS_CHAMPION
  u16 song = GAME_MUS_VS_CHAMPION;
#else
  u16 song = ((U16Fn)ADDR_GetBattleBGM)();
#endif
  ((StartTaskFn)ADDR_CreateBattleStartTask)(GAME_DUEL_TRANSITION, song);
}

/* gMain.savedCallback of the duel (the link is already closed). The result as each game saw it (the slave's is the master's
 * flipped, natively) goes to PB_DUEL_OUT; the ending is the wild one with "ran", so losing never sends anyone to the Center.
 * Lua puts the party back as it was. */
void duel_end(void)
{
    MB8(MB_OFF_PB_DUEL_OUT) = *(volatile u8 *)ADDR_gBattleOutcome;
    *(volatile u8 *)ADDR_gBattleOutcome = GAME_B_OUTCOME_RAN;
#ifdef GAME_DUEL_FINISH /* Radical Red: a game whose battle may end without closing the link */
    GAME_DUEL_FINISH();
#endif
    ((VoidFn)ADDR_CB2_EndWildBattle)();
}

/* gMain.callback2 of a cancelled battle (once only): closes the link, frees what the battle reserved, as at the end
 * of a battle, and goes back to the world as after running from a wild one (CB2_EndWildBattle: no defeat, with the map's music and
 * control handed back). Lua then leaves the party, bag and money as they were before the battle. */
#define GMAIN_IN_BATTLE 0x439 /* gMain.inBattle: bit 1 of this byte */

/* The game's heap (malloc.c, the same in every Gen 3 game): each block starts with a 16-byte header (flag u16, magic u16,
 * size, prev, next) and the headers form a ring. A block is live when following its next pointers comes back to it. */
#define HEAP_HDR 16
#define HEAP_MAGIC 0xA3A3
#define HEAP_MAX_BLOCKS 1024
#define EWRAM_START 0x02000000u /* GBA memory map, not a game address */
#define EWRAM_END 0x02040000u

static int heap_block_live(u32 data)
{
    u32 b = data - HEAP_HDR, p = b;
    int n;

    for (n = 0; n < HEAP_MAX_BLOCKS; n++) {
        if (p < EWRAM_START || p >= EWRAM_END || (p & 3) || *(volatile u16 *)(p + 2) != HEAP_MAGIC)
            return 0;
        p = *(volatile u32 *)(p + 12);
        if (p == b)
            return *(volatile u16 *)b != 0;
    }
    return 0;
}

/* The game's link error screen (CB2_LinkError, e.g. when the battle start waited too long for the partner's link players)
 * resets the heap with InitHeap and leaves the battle's pointers set: their blocks are no longer in the ring, and freeing
 * them corrupts the new heap (Free never returns, and the battle locks). */
static int battle_heap_reset(void)
{
    u32 res = *(volatile u32 *)ADDR_gBattleResources, spr = *(volatile u32 *)ADDR_gBattleSpritesDataPtr;

    return (res && !heap_block_live(res)) || (spr && !heap_block_live(spr));
}

void pair_abort(void)
{
    MB8(MB_OFF_VL_ACTIVE) = 0;
    ((VoidFn)ADDR_CloseLink)();
    ((VoidFn)ADDR_ResetPaletteFade)();
    ((VoidFn)ADDR_ResetTasks)();
    ((VoidFn)ADDR_ResetSpriteData)();
    ((VoidFn)ADDR_FreeAllWindowBuffers)();
    if (battle_heap_reset()) {
        /* forgotten, not freed; the next battle allocates its own (AllocateMonSpritesGfx sets its pointer unconditionally) */
        *(volatile u32 *)ADDR_gBattleResources = 0;
        *(volatile u32 *)ADDR_gBattleSpritesDataPtr = 0;
    } else {
        ((VoidFn)ADDR_FreeMonSpritesGfx)();
    }
    ((VoidFn)ADDR_FreeBattleSpritesData)();
    ((VoidFn)ADDR_FreeBattleResources)();
    ((void (*)(u16))ADDR_m4aSongNumStop)(GAME_SE_LOW_HEALTH);
    *(volatile u8 *)(ADDR_gMain + GMAIN_IN_BATTLE) &= ~2;
    *(volatile u8 *)ADDR_gBattleOutcome = GAME_B_OUTCOME_RAN;
    ((VoidFn)ADDR_CB2_EndWildBattle)();
}

/* Command CMD_PAIR_RELEASE (in the world): the battle was cancelled before it started. The script of the waiting trainer (or the
 * choice lock) ends with "releaseall; end", which releases everyone and hands control back; the map's music returns. */
#ifndef GAME_RELEASE_SCRIPT
#define GAME_RELEASE_SCRIPT ((const u8 *)ADDR_EventScript_EndSmash) /* releaseall; end */
#endif

static void pair_release(void)
{
    ((void (*)(const u8 *))ADDR_ScriptContext_SetupScript)(GAME_RELEASE_SCRIPT);
    ((VoidFn)ADDR_Overworld_PlaySpecialMapMusic)();
}

/* gFieldCallback on returning from choosing the 3: the world appears with control locked until the battle */
static void pair_field_cb(void)
{
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((VoidFn)ADDR_FadeInFromBlack)();
}

/* Waits for the fade to black and opens the native "choose 3" screen (the one for the battle next to Steven). When it closes the game
 * leaves the choice in gSelectedOrderFromParty (slots 1-6, 0 = none) and returns to the world. */
static void choose_half_task(u8 taskId)
{
    if (*(volatile u8 *)(ADDR_gPaletteFade + 7) & 0x80) /* gPaletteFade.active */
        return;
    ((TaskFn)ADDR_DestroyTask)(taskId);
    GAME_CHOOSE_HALF_PREP();
    *(volatile u32 *)(ADDR_gMain + 8) = ADDR_CB2_ReturnToField;
    *(volatile u32 *)ADDR_gFieldCallback = (u32)pair_field_cb;
    ((TaskFn)ADDR_InitChooseHalfPartyForBattle)(0);
}

static void start_choose_half(void)
{
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((FadeFn)ADDR_FadeScreen)(GAME_FADE_TO_BLACK, 0);
    ((CreateTaskFn)ADDR_CreateTask)(choose_half_task, 10);
}

/* A single trainer "sends out two at once": their party (up to 6) is split 0,2,4 -> opponent 1 and 1,3,5 -> opponent 2. */
static void move_mon(volatile u32 *dst, volatile u32 *src)
{
    u8 i;
    for (i = 0; i < POKEMON_SIZE / 4; i++)
        dst[i] = src[i];
}

static void spread_lone_party(void)
{
    u32 tmp[POKEMON_SIZE / 4];
    volatile u32 *p = (volatile u32 *)ADDR_gEnemyParty;
    const u8 w = POKEMON_SIZE / 4;

    /* slot i -> (i % 2) * 3 + i / 2: the cycle 1 -> 3 -> 4 -> 2 -> 1 */
    move_mon(tmp, p + 2 * w);
    move_mon(p + 2 * w, p + 4 * w);
    move_mon(p + 4 * w, p + 3 * w);
    move_mon(p + 3 * w, p + 1 * w);
    move_mon(p + 1 * w, tmp);
}

/* ---- , step 2: common party of 6 ----
 * In the game's multi battle each player can only send out their own 3 (HasNoMonsToSwitch looks at their half of the party and the
 * party screen rejects the partner's). In the pair battle a voluntary switch may bring in any of the 6 (Baton Pass, Roar and the
 * switch command too), and the battle is lost only when all 6 fall (Cmd_checkteamslost already adds 6).
 * a player whose Pokemon on the field fainted and who has none of their own left
 * (battler 0: slots 0-2, battler 2: 3-5) gets no replacement: the slot stays empty, they watch and the partner fights on alone.
 * Without this rule they would send out and commanded one of the partner's. One of their own left: the party screen opens as before.
 * Their last one left is on the partner's battler: the party screen opens with the partner's reserves (pool_mine). */
#ifdef GAME_BM_BYTES /* the expansion's struct BattlePokemon and struct BattleStruct come from its game_syms.h */
#define BATTLE_MON_SIZE        GAME_BM_BYTES
#define BATTLE_MON_HP          GAME_BM_HP
#else
#define BATTLE_MON_SIZE        0x58
#define BATTLE_MON_HP          0x28
#endif
#ifdef GAME_BS_MON_TO_SWITCH_INTO
#define BS_MON_TO_SWITCH_INTO  GAME_BS_MON_TO_SWITCH_INTO
#else
#define BS_MON_TO_SWITCH_INTO  0x5C /* gBattleStruct->monToSwitchIntoId[4] */
#endif
#define PARTY_SIZE             6

typedef u8 (*HasNoMonsFn)(u8, u8, u8);
#ifndef GAME_MON_LIVE /* a party Pokemon that has a species, is no egg and stands (this build's flat one: its DEFS part) */
/* byte 19: bit 1 hasSpecies, bit 2 isEgg; HP at +86 */
#define GAME_MON_LIVE(m) (((m)[19] & 6) == 2 && *(volatile u16 *)((m) + 86) != 0)
#endif

static u8 pool_alive(u8 i)
{
    volatile u8 *m = (volatile u8 *)(ADDR_gPlayerParty + i * POKEMON_SIZE);
    return GAME_MON_LIVE(m);
}

#ifndef GAME_NO_SHARED_PARTY /* the shared party of 6 and what rides on it */
/* The 8 bytes that the entry hook replaces (push {r4-r7,lr}; mov r7,sl; mov r6,r9; mov r5,r8) and the rest of the
 * original function. r3 carries no argument. */
#ifndef GAME_HAS_NO_MONS_HEAD /* the expansion's three moves come in another order (its DEFS part) */
#define GAME_HAS_NO_MONS_HEAD "mov r7, sl\n\tmov r6, r9\n\tmov r5, r8\n\t"
#endif
__attribute__((naked)) static u8 orig_has_no_mons(u8 battler, u8 id1, u8 id2)
{
    (void)battler; (void)id1; (void)id2;
#ifdef GAME_CFRU_HasNoMonsToSwitch /* CFRU hooked the entry (game_syms.h): its replacement, with its own veneer register */
    asm volatile(GAME_CFRU_HasNoMonsToSwitch);
#else
    asm volatile("push {r4, r5, r6, r7, lr}\n\t" GAME_HAS_NO_MONS_HEAD
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_HasNoMonsToSwitch + 8) | 1));
#endif
}

static u8 battler_hp_zero(u8 b)
{
    return *(volatile u16 *)(ADDR_gBattleMons + b * BATTLE_MON_SIZE + BATTLE_MON_HP) == 0;
}

#ifdef GAME_CFRU_SWITCH_QUEUE
/* Radical Red: CFRU queues each fainted battler's end-of-turn switch-in (GAME_CFRU_SWITCH_QUEUE in its battle struct, a bit
 * per battler) and drops one with no replacement only in its BattleScript_FaintedMonEnd, which the link multi's script never reaches:
 * a pair battler with nobody left would come back in as an empty Pokemon. */
static u8 pool_none(u8 battler)
{
    *(volatile u8 *)(*(volatile u32 *)GAME_CFRU_NEW_BS + GAME_CFRU_SWITCH_QUEUE) &= ~(1 << battler);
    return 1;
}
#else
#define pool_none(battler) 1
#endif

#ifdef GAME_CFRU_HIT_MARKER
/* The fainted-spectator case on CFRU. CFRU runs its fainted-mon script once per fainted battler
 * (a pass; gBattlerFainted is the pass's battler), and with two fainted player battlers of a link multi it takes FireRed's link path:
 * openpartyscreen BS_FAINTED_LINK_MULTIPLE_1 opens a screen for every fainted battler, then LINK_MULTIPLE_2 fetches the lowest one
 * still marked HITMARKER_FAINTED and the pass ends without the switch-in effects that would clear it. When the pass's own battler had
 * nothing left (made absent just before, in the same command), the fetched one is its partner, whose own pass then re-reads its
 * pick from a buffer the data answer overwrote (CONTROLLER_DATATRANSFER, slot 29). So in that pass the partner's screen opens as
 * usual but its HITMARKER_FAINTED is cleared: LINK_MULTIPLE_2 finds nobody and ends the pass, and the partner's own pass takes the
 * pick it holds, as when the pass's battler was already absent.
 * The same goes for the opponents, on either side of it: an opponent's pass with nothing left fetched battler 2 (its last Pokemon
 * never came out and, with slot 29 on the field, pool_party_order left the party screen's native order, which repeats Pokemon),
 * and battler 0's or an opponent's fetched the other opponent that fell with it (its side stayed empty until a later faint). So it clears every battler asked after the pass's own. */
#define BS_OPENPARTYSCREEN         0x50
#define BS_FAINTED_LINK_MULTIPLE_1 5
#define HITMARKER_FAINTED(b)       (0x10000000u << (b))
static void pool_defer(u8 battler)
{
    volatile u8 *ip = *(volatile u8 *volatile *)ADDR_gBattlescriptCurrInstr;
    u8 pass = *(volatile u8 *)ADDR_gBattlerFainted;

    if (ip[0] == BS_OPENPARTYSCREEN && ip[1] == BS_FAINTED_LINK_MULTIPLE_1 && pass != battler
        && (*(volatile u8 *)ADDR_gAbsentBattlerFlags & (1 << pass)))
        *(volatile u32 *)GAME_CFRU_HIT_MARKER &= ~HITMARKER_FAINTED(battler);
}

/* An opponent that fainted: CFRU's own answer. In its own LINK_MULTIPLE_1 pass with nothing left it also leaves the switch-in queue
 * (pool_none): that script never reaches the callasm that drops it, and it came back in as an empty Pokemon. */
static u8 pool_foe(u8 battler, u8 none)
{
    volatile u8 *ip = *(volatile u8 *volatile *)ADDR_gBattlescriptCurrInstr;

    if (!none)
        pool_defer(battler);
    else if (ip[0] == BS_OPENPARTYSCREEN && ip[1] == BS_FAINTED_LINK_MULTIPLE_1 && *(volatile u8 *)ADDR_gBattlerFainted == battler)
        pool_none(battler);
    return none;
}
#else
#define pool_defer(battler)
#define pool_foe(battler, none) (none)
#endif

/* ---- the trio pool rule ----
 * In a trio pick battle (XF_TRIO: Lua sets it with a reserve's Pokemon lent, never in a wild battle) the reserve's two sit in
 * slots 2 and 5 and belong to nobody while both fighters stand: battler 0 sends out 0-1, battler 2 3-4. The first fighter whose
 * two are down claims them (RESERVE_FOR, here in HasNoMonsToSwitch on the master; Lua mirrors it to the slave): from then on
 * that battler's pool is 2 and 5 and the other fighter keeps its own. A double KO goes to battler 0, which the engine asks first. */
#define TRIO_ON (MB8(MB_OFF_XFLAGS) & XF_TRIO)
static u8 trio_pool(u8 b, u8 i)
{
    if (!TRIO_ON)
        return 1;
    return ((MB8(MB_OFF_RESERVE_FOR) == b + 1 ? 0x24 : b ? 0x18 : 0x03) >> i) & 1; /* slots 2 and 5; 3-4; 0-1 */
}

/* the slots whose Pokemon battler b (0 or 2) may send out after a faint: its own half, or the trio's pool. A voluntary switch, Baton
 * Pass or Roar may have put one of b's on the partner's battler: with nothing else of b's own standing, b's player still has a
 * Pokemon in the fight and must not be left watching, so b gets the partner's half instead. The two never choose the same one: the
 * partner's battler stands, so it is not being asked. Derived from the field alone, so the slave's party screen (own_order)
 * reaches the same answer as the master's count. A partner on an older build lists only its own half there: asked, it could
 * choose nobody and the battle would wait for ever, so the master asks battler 2 by this rule only with XF_LENT (pool_count). */
static u8 pool_mine(u8 b, u8 i)
{
    volatile u16 *on_field = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u8 lent = on_field[b ^ 2], first = b == 0 ? 0 : PARTY_SIZE / 2, j;

    if (TRIO_ON)
        return trio_pool(b, i);
    if ((u8)(lent - first) < PARTY_SIZE / 2 && pool_alive(lent)) {
        for (j = first; j < first + PARTY_SIZE / 2; j++)
            if (j != lent && j != on_field[b] && pool_alive(j))
                break;
        if (j == first + PARTY_SIZE / 2)
            first ^= PARTY_SIZE / 2;
    }
    return (u8)(i - first) < PARTY_SIZE / 2;
}

/* Battler b's standing Pokemon that could come in: not on the field, not already chosen to, not those the caller passes */
static u8 pool_count(u8 battler, u8 id1, u8 id2)
{
    volatile u8 *mon_to = (volatile u8 *)(*(volatile u32 *)ADDR_gBattleStruct + BS_MON_TO_SWITCH_INTO);
    volatile u16 *on_field = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u8 i, n = 0;
    /* a fainted battler's replacement counts only its own half (pool_mine); a switch of a standing one (Baton Pass, Roar) the pool of 6 */
    u8 fainted = on_field[battler] < PARTY_SIZE && !pool_alive(on_field[battler]);

    /* the slave's older build: slot 3, the first of its half, tells whether pool_mine turned to the master's */
    if (fainted && battler == 2 && !TRIO_ON && !(MB8(MB_OFF_XFLAGS) & XF_LENT) && !pool_mine(2, PARTY_SIZE / 2))
        return 0;
    for (i = 0; i < PARTY_SIZE; i++)
        n += pool_alive(i) && (fainted ? pool_mine(battler, i) : trio_pool(battler, i)) && i != on_field[0] && i != on_field[2] && i != id1 && i != id2
             && i != mon_to[0] && i != mon_to[2];
    return n;
}

/* Entry hook of HasNoMonsToSwitch. */
u8 pool_has_no_mons(u8 battler, u8 id1, u8 id2)
{
    u8 n;

    if (!PAIR_ON)
        return orig_has_no_mons(battler, id1, id2);
    if (battler & 1)
        return pool_foe(battler, orig_has_no_mons(battler, id1, id2));
    n = pool_count(battler, id1, id2);
    if (n == 0 && TRIO_ON && !MB8(MB_OFF_RESERVE_FOR) && battler_hp_zero(battler)) {
        MB8(MB_OFF_RESERVE_FOR) = battler + 1; /* the claim (Lua sets XF_TRIO only with a reserve's Pokemon lent) */
        if (battler == 0 && (MB8(MB_OFF_XFLAGS) & XF_RC))
            MB8(MB_OFF_RC_B) = 1; /* the master's own battler: the reserve answers for it (reserve_ctrl) */
        n = pool_count(battler, id1, id2);
    }
    if (n == 0)
        return pool_none(battler); /* nothing of its own left: the slot stays empty and its player watches */
    pool_defer(battler);
    return 0;
}

#ifndef GAME_POOL_PARTS /* the expansion's is in its POOL part (1.9.2 inlines IsMultiBattle there) */
/* Hook of the IsMultiBattle call in TrySwitchInPokemon: the party screen lets the partner's Pokémon be sent out in a voluntary
 * switch, never in place of a fainted one: both players choose that replacement at once and could send out the same Pokémon. */
u8 pool_is_multi(void)
{
    /* the trio and a fainted Pokémon's replacement (the party is in battle order: slot 0 is the chooser's on the field) keep the
     * multi's refusal of displays 1, 4 and 5 (own_order puts the pool in 2-3), so it answers "multi" itself: Radical Red's IsMultiBattle (CFRU's, hooked over the reference's) says no in the link multi, and its party
     * screen let a fighter send the reserve's Pokemon out before the claim. On CFRU the refusal runs through CFRU's thunk, whose
     * link-multi branch hangs the screen: that answer needs the ally_tag and ally_name hooks (frlg.c), which only Radical
     * Red has room for; the closed build keeps its own answer */
#if !defined(GAME_CFRU) || defined(GAME_CFRU_ALLY_TAG_BL)
    if (PAIR_ON)
        return TRIO_ON || !pool_alive(0);
#else
    if (PAIR_ON)
        return 0;
#endif
    return ((U8Fn)ADDR_IsMultiBattle)();
}
#endif

#endif /* GAME_NO_SHARED_PARTY */

#define TRAINER_SIZE   0x28 /* struct Trainer: trainerClass +1, trainerPic +3, trainerName +4 (TRAINER_NAME_LENGTH + 1) */
#define TRAINER_NAME_MAX 10
#define TEXT_EOS       0xFF

#define COOP_PART COOP_PART_SHOW
#include COOP_GAME_FILE
#undef COOP_PART

/* ---- Baton Pass, Roar and Whirlwind with the common party of 6 ----
 * jumpifcantswitch (Baton Pass, and the "cannot flee/switch" of scripts) and forcerandomswitch (Roar, Whirlwind) look in the
 * multi battle only at half of the battler's player's party. With the cable active and a battler on the players' side
 * all 6 count, except the two on the field. Everything else as the original (pret, battle_script_commands.c). */

#ifndef GAME_NO_SHARED_PARTY /* the shared party of 6 and what rides on it */
/* Is there in the common party one standing that is not on the field, for battler b (0 or 2)? In a trio, only its pool. */
static u8 pool_has_bench(u8 b)
{
    volatile u16 *on_field = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u8 i;

    for (i = 0; i < PARTY_SIZE; i++)
        if (i != on_field[b] && i != on_field[b ^ 2] && pool_alive(i) && trio_pool(b, i))
            return 1;
    return 0;
}

#endif /* GAME_NO_SHARED_PARTY */

#if !defined(GAME_NO_SHARED_PARTY) || !defined(GAME_NO_WILD_PAIR)
static const u8 *script_ptr_at(const volatile u8 *p)
{
    return (const u8 *)(p[0] | (p[1] << 8) | (p[2] << 16) | ((u32)p[3] << 24));
}

#endif

#define SCRIPT_IP (*(volatile const u8 *volatile *)ADDR_gBattlescriptCurrInstr)

#ifndef GAME_NO_SHARED_PARTY /* the shared party of 6 and what rides on it */
#ifndef GAME_POOL_PARTS
/* The 8 displaced bytes of Cmd_jumpifcantswitch: the fourth is "ldr r4, [pc]" with gBattlescriptCurrInstr. */
#ifdef GAME_CFRU_CANT /* CFRU's own (push {r4-r6, lr}; ldr r4, =gBattlescriptCurrInstr; ldr r3, [r4]; ldrb r0, [r3, #1]) */
__attribute__((naked)) static void orig_cant_switch(void)
{
    asm volatile("push {r4, r5, r6, lr}\n\tldr r4, =%c0\n\tldr r3, [r4]\n\tldrb r0, [r3, #1]\n\t"
                 "ldr r2, =%c1\n\tbx r2\n\t.ltorg" : : "i"(ADDR_gBattlescriptCurrInstr), "i"((GAME_CFRU_CANT + 8) | 1));
}
#else
__attribute__((naked)) static void orig_cant_switch(void)
{
    asm volatile("push {r4, r5, r6, r7, lr}\n\tmov r7, r8\n\tpush {r7}\n\tldr r4, =%c0\n\t"
                 "ldr r3, =%c1\n\tbx r3\n\t.ltorg" : : "i"(ADDR_gBattlescriptCurrInstr), "i"((ADDR_Cmd_jumpifcantswitch + 8) | 1));
}
#endif

void pool_cant_switch(void)
{
    const volatile u8 *ip = SCRIPT_IP;
    u8 b;

    if (!PAIR_ON) {
        orig_cant_switch();
        return;
    }
    b = ((u8 (*)(u8))ADDR_GetBattlerForBattleScript)(ip[1] & ~GAME_SWITCH_IGNORE_ESCAPE_PREVENTION);
    if (b & 1) {
        orig_cant_switch();
        return;
    }
    *(volatile u8 *)ADDR_gActiveBattler = b;
    if ((!(ip[1] & GAME_SWITCH_IGNORE_ESCAPE_PREVENTION)
         && ((*(volatile u32 *)(ADDR_gBattleMons + b * BATTLE_MON_SIZE + 0x50) & (GAME_STATUS2_WRAPPED | GAME_STATUS2_ESCAPE_PREVENTION))
             || (((volatile u32 *)ADDR_gStatuses3)[b] & GAME_STATUS3_ROOTED)))
        || !pool_has_bench(b))
        SCRIPT_IP = script_ptr_at(ip + 2);
    else
        SCRIPT_IP = ip + 6;
}
#else
#define COOP_PART COOP_PART_POOL
#include COOP_GAME_FILE
#undef COOP_PART
#endif

#define COOP_PART COOP_PART_FORCE
#include COOP_GAME_FILE
#undef COOP_PART

#ifdef GAME_CFRU_GETBANK /* Radical Red: the image's GetBattlerForBattleScript is at another address than the reference's */
#define FORCE_BANK(b) (((u8 (*)(u8))(GAME_CFRU_GETBANK | 1))(b))
#else
#define FORCE_BANK(b) (((u8 (*)(u8))ADDR_GetBattlerForBattleScript)(b))
#endif
#ifndef GAME_POOL_PARTS /* the expansion's is in its FORCE part (1.9.2's forcerandomswitch has no TryDoForceSwitchOut) */
void pool_force_switch(void)
{
#ifdef GAME_CFRU_FORCE /* CFRU's command names its battler in a script byte and keeps the pointer two bytes later */
    const volatile u8 *ip = SCRIPT_IP;
    u8 t = PAIR_ON ? FORCE_BANK(ip[1]) : 0, i;
#define FORCE_JUMP (script_ptr_at(ip + 3))
#define FORCE_TRY ((U8Fn)(GAME_CFRU_TRYFORCE | 1))
#else
    u8 t = *(volatile u8 *)ADDR_gBattlerTarget, i;
#define FORCE_JUMP (script_ptr_at(SCRIPT_IP + 1))
#define FORCE_TRY ((U8Fn)ADDR_TryDoForceSwitchOut)
#endif
    volatile u16 *on_field = (volatile u16 *)ADDR_gBattlerPartyIndexes;

    if (!PAIR_ON || (t & 1)) {
        orig_force_switch();
        return;
    }
    if (!pool_has_bench(t)) {
        SCRIPT_IP = FORCE_JUMP;
        return;
    }
    if (!FORCE_TRY())
        return;
    do
        i = (u8)((((U16Fn)ADDR_Random)() * PARTY_SIZE) >> 16); /* 0..5 without division (Random gives 16 bits) */
    while (i == on_field[t] || i == on_field[t ^ 2] || !pool_alive(i) || !trio_pool(t, i));
    *(volatile u8 *)(*(volatile u32 *)ADDR_gBattleStruct + BS_MON_TO_SWITCH_INTO + t) = i;
    ((void (*)(u8, u8, u8))ADDR_SwitchPartyOrderLinkMulti)(t, i, 0);
    ((void (*)(u8, u8, u8))ADDR_SwitchPartyOrderLinkMulti)(t ^ 2, i, 1);
}
#endif

/* ---- the party order on the battle's party screen ----
 * The multi keeps per battler an order of the 6 (gBattleStruct->battlerPartyOrders, 6 nibbles) with each
 * player's half in fixed positions (own in 0, 2, 3; partner's in 1, 4, 5) and, after each switch, merges the order returned by
 * the screen into the partner's byte by byte (Cmd_switchhandleorder, HandleTurnActionSelectionState). If one sends out a
 * partner's Pokémon, that order repeats a slot and loses another, and on closing the screen (UpdatePartyToFieldOrder) the party ends up
 * with one Pokémon duplicated and another erased. With the cable active, right before reordering the party for the
 * screen (UpdatePartyToBattleOrder, in both games), the order is rebuilt like the normal double (BufferBattlePartyOrder):
 * the choosing battler's, the other on the field and the rest in their order. That way it is always a permutation of the 6. */
#ifndef GAME_POOL_PARTS /* the expansion's is in its POOL part */
__attribute__((naked)) static void orig_party_order(void)
{
    asm volatile("push {r4, r5, r6, lr}\n\tmov r4, #150\n\tlsl r4, r4, #2\n\tadd r0, r4, #0\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_UpdatePartyToBattleOrder + 8) | 1));
}
#endif

#define SLOT_EMPTY(n) (*(volatile u16 *)(ADDR_gPlayerParty + (n) * POKEMON_SIZE + 32) == 0)
#ifdef GAME_CFRU
#define SWITCH_EMPTY_LAST(n) SLOT_EMPTY(n)
#else
#define SWITCH_EMPTY_LAST(n) 0 /* the other games' cursor skips the empty slots wherever they are */
#endif

/* the order for battler b when it may not bring all six: the trio's, and a fainted Pokémon's replacement. The multi's screen
 * refuses displays 1, 4 and 5 (the partner's) and anyone fainted or on the field: b's standing pool (pool_mine) goes in 2-3, then
 * those refused anyway (the partner's on the field, the fainted), then the rest, so nobody outside the pool can be sent out.
 * Empty slots go after everybody: one in display 1 made the game count a party of one, and the slave's screen never closed.
 * ids[0] is b's own on the field, as the native order has it. */
static void own_order(u8 b, u8 *ids)
{
    volatile u16 *on_field = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    u8 r, i, k = 0, rank;

    ids[0] = on_field[b];
    for (r = 0; r < 4; r++)
        for (i = 0; i < PARTY_SIZE; i++) {
            if (i == ids[0])
                continue;
            rank = SLOT_EMPTY(i) ? 3 : i == on_field[b ^ 2] || !pool_alive(i) ? 1 : pool_mine(b, i) ? 0 : 2;
            if (rank == r) {
                ids[k < 2 ? k + 2 : k == 2 ? 1 : k + 1] = i; /* displays 2, 3, 1, 4, 5 */
                k++;
            }
        }
    if (SLOT_EMPTY(ids[1])) { /* three Pokémon in all (the partner has one): the hole goes to display 3 */
        i = ids[1];
        ids[1] = ids[3];
        ids[3] = i;
    }
}

void pool_party_order(void)
{
    volatile u16 *on_field = (volatile u16 *)ADDR_gBattlerPartyIndexes;
    volatile u8 *order = (volatile u8 *)ADDR_gBattlePartyCurrentOrder;
    u8 b = *(volatile u8 *)ADDR_gBattlerInMenuId, ids[PARTY_SIZE], i, r, j = 2;

    if (PAIR_ON && !(b & 1) && on_field[b] < PARTY_SIZE && on_field[b ^ 2] < PARTY_SIZE
        && on_field[b] != on_field[b ^ 2]) {
        ids[0] = on_field[b];
        ids[1] = on_field[b ^ 2];
        if (TRIO_ON || !pool_alive(ids[0]))
            own_order(b, ids);
        else
            /* CFRU's screen shows gPlayerPartyCount slots, and in a wild battle (its double layout) the cursor walks exactly those:
             * the empty slots of the two halves go last, or the hole hides the Pokémon after it (the slave's own reserve) */
            for (r = 0; r < 2; r++)
                for (i = 0; i < PARTY_SIZE; i++)
                    if (i != ids[0] && i != ids[1] && SWITCH_EMPTY_LAST(i) == r)
                        ids[j++] = i;
        for (i = 0; i < PARTY_SIZE / 2; i++)
            order[i] = (ids[i * 2] << 4) | ids[i * 2 + 1];
#ifdef GAME_CFRU
        /* CFRU's party screen walks gPlayerPartyCount slots (FireRed's counts the six): the count is the chosen Pokémon of both
         * players, which the order above lines up first */
        for (i = 0, j = 0; i < PARTY_SIZE; i++)
            if (!SLOT_EMPTY(i))
                j++;
        *(volatile u8 *)ADDR_gPlayerPartyCount = j;
#endif
    }
    orig_party_order();
}

#endif /* GAME_NO_SHARED_PARTY */

