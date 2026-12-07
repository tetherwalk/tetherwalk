// SPDX-License-Identifier: GPL-3.0-or-later

/* The damage oracle (client lua/lib/aiplus.lua).
 *
 * Included at the end of coop.c, and only where the ROM's game_syms.h carries GAME_ORACLE (tools/games/bpee.mjs oracle: vanilla
 * Emerald and FireRed rev 0). Every other stub is byte for byte what it was.
 *
 * It asks the game's own AI_CalcDmg + TypeCalc (the code Cmd_if_can_faint runs) for one attacker's four moves against up to four
 * targets, in the middle of a battle, with no visible effect: nothing in play calls it yet.
 *
 * How it runs: the battle's callback1 (BattleMainCB1, or vlink_main1 in a pair battle) is the only code of ours that runs every
 * frame in a battle, and the stub's header has no slot for a new entry. So the client makes a one-frame trampoline: it saves
 * gMain.callback1 in the request block and points gMain.callback1 at oracle_cb1 (patches/build.sh writes its address into
 * stub.lua as "oracle"). On the next frame oracle_cb1 puts the saved callback back, computes, marks the block done and calls the
 * saved callback, so the battle runs its frame as usual.
 *
 * The request block (GAME_ORACLE, 64 bytes at the top of the free EWRAM span, outside the mailbox; ORACLE_* below, mirrored in
 * lua/lib/aiplus.lua OFF). The client zeroes it again after reading a reply, so coop.ramcheck() still sees free EWRAM zero.
 *
 * Each cell is the AI's own setup: gDynamicBasePower 0, dynamicMoveType 0, dmgMultiplier 1, gCritMultiplier 1,
 * gCurrentMove = move; AI_CalcDmg(attacker, target); flags = TypeCalc(move, attacker, target). The damage is the top roll (the
 * real hit multiplies by 85..100 / 100 after this, as Cmd_if_can_faint does), saturated to 0xFFFF. A move with power < 2 (status
 * moves, the fixed or variable-damage ones, an empty slot) is not computed, as the AI skips it: damage 0, flags ORACLE_NO_CALC.
 * Every global those two functions write is saved before and put back after, so the battle cannot see the oracle ran.
 *
 * GAME_CFRU_DMG_CALC (Radical Red 4.1): CFRU's AI never calls FireRed's AI_CalcDmg
 * (0 callers), it calls its own estimator, which this variant calls natively instead: GAME_CFRU_DMG_CALC (attacker, target, move,
 * a zeroed 256-byte struct on the stack) -> damage, the type chart folded in (0 = no effect, as the AI reads it). The power test
 * reads CFRU's move table (GAME_CFRU_MOVES, same row layout). It leaves residue beyond the globals above (GAME_CFRU_ORACLE_SCRATCH
 * bytes 0-31 in the 0x02020010 area), so those are saved and put back too. The block layout, the timer and the reply are unchanged.
 */
#ifdef GAME_ORACLE

#define ORACLE_CB1    0x00 /* u32 client: the callback1 oracle_cb1 hands the frame back to */
#define ORACLE_STATE  0x04 /* u8 client: ORACLE_ASK; the stub: ORACLE_DONE */
#define ORACLE_ATT    0x05 /* u8 client: attacker battler (0-3) */
#define ORACLE_MASK   0x06 /* u8 client: targets, bit n = battler n */
#define ORACLE_TIMED  0x07 /* u8 the stub: 1 = TICKS was measured (timer 2 was free) */
#define ORACLE_TICKS  0x08 /* u16 the stub: timer 2 ticks of 64 cycles the cells took */
#define ORACLE_FLAGS  0x0C /* 16 x u8 the stub: TypeCalc's MOVE_RESULT_* flags of cell target * 4 + move slot */
#define ORACLE_DMG    0x1C /* 16 x u16 the stub: damage of the same cell */
#define ORACLE_BYTES  0x40

#define ORACLE_ASK     1
#define ORACLE_DONE    2
#define ORACLE_NO_CALC 0x80 /* flags of a cell not computed (MOVE_RESULT_FOE_HUNG_ON: TypeCalc never returns it) */

/* struct BattlePokemon's moves, struct BattleMove's stride (agbcc pads it to 12) and power, struct BattleScripting's
 * dmgMultiplier and struct BattleStruct's dynamicMoveType: the same in pokeemerald and pokefirered (read from the pret headers) */
#define OR_MON_MOVES   0x0C
#define OR_MOVE_BYTES  12
#define OR_MOVE_POWER  1
#define OR_DMG_MULT    0x0E
#define OR_DYN_TYPE    0x13

#define OR8(off)  (*(volatile u8 *)(GAME_ORACLE + (off)))
#define OR_REG_TM2CNT_L (*(volatile u16 *)0x04000108)
#define OR_REG_TM2CNT_H (*(volatile u16 *)0x0400010A)

#ifdef GAME_CFRU_DMG_CALC
#define OR_MOVES_TABLE GAME_CFRU_MOVES
#define OR_SCRATCH_WORDS 8 /* 32 bytes at GAME_CFRU_ORACLE_SCRATCH */
typedef u32 (*OracleCfruFn)(u32 att, u32 def, u32 move, void *data);
#else
#define OR_MOVES_TABLE ADDR_gBattleMoves
typedef void (*OracleCalcFn)(u8, u8);
typedef u8 (*OracleTypeFn)(u16, u8, u8);
#endif

__attribute__((section(".oracle"))) void oracle_cb1(void)
{
    VoidFn next = *(volatile VoidFn *)(GAME_ORACLE + ORACLE_CB1);
    volatile u8 *dmg_mult = (volatile u8 *)(ADDR_gBattleScripting + OR_DMG_MULT);
    volatile u8 *dyn_type = (volatile u8 *)(*(volatile u32 *)ADDR_gBattleStruct + OR_DYN_TYPE);
    u32 s_damage = *(volatile u32 *)ADDR_gBattleMoveDamage;
    u16 s_move = *(volatile u16 *)ADDR_gCurrentMove, s_dyn_power = *(volatile u16 *)ADDR_gDynamicBasePower;
    u16 s_power = *(volatile u16 *)ADDR_gBattleMovePower;
    u8 s_ability = *(volatile u8 *)ADDR_gLastUsedAbility, s_crit = *(volatile u8 *)ADDR_gCritMultiplier;
    u8 s_mult = *dmg_mult, s_type = *dyn_type;
    u8 s_attacker = *(volatile u8 *)ADDR_gBattlerAttacker, s_target = *(volatile u8 *)ADDR_gBattlerTarget;
#ifdef GAME_CFRU_DMG_CALC
    u32 s_scratch[OR_SCRATCH_WORDS], i;
    u32 cfru_data[0x40]; /* struct DamageCalc, zeroed per call */
#endif
    u8 att = OR8(ORACLE_ATT), mask = OR8(ORACLE_MASK), timed = !(OR_REG_TM2CNT_H & 0x80), cell;

#ifdef GAME_CFRU_DMG_CALC
    for (i = 0; i < OR_SCRATCH_WORDS; i++) s_scratch[i] = ((volatile u32 *)GAME_CFRU_ORACLE_SCRATCH)[i];
#endif
    *(volatile VoidFn *)ADDR_gMain = next; /* gMain.callback1: back before anything else, whatever happens below */
    if (timed) { OR_REG_TM2CNT_L = 0; OR_REG_TM2CNT_H = 0x81; } /* timer 2 on at F/64, only if nothing else runs it */
    for (cell = 0; cell < 16; cell++) {
        u8 t = cell >> 2, fl = ORACLE_NO_CALC;
        u16 move = *(volatile u16 *)(ADDR_gBattleMons + att * BATTLE_MON_SIZE + OR_MON_MOVES + (cell & 3) * 2);
        u32 d = 0;
        if (((mask >> t) & 1) && *(volatile u8 *)(OR_MOVES_TABLE + move * OR_MOVE_BYTES + OR_MOVE_POWER) >= 2) {
            *(volatile u16 *)ADDR_gDynamicBasePower = 0;
            *dyn_type = 0;
            *dmg_mult = 1;
            *(volatile u8 *)ADDR_gCritMultiplier = 1;
            *(volatile u16 *)ADDR_gCurrentMove = move;
            /* CountAliveMonsInBattle(BATTLE_ALIVE_DEF_SIDE) reads gBattlerTarget (the doubles spread halving, Reflect's 2/3) */
            *(volatile u8 *)ADDR_gBattlerAttacker = att;
            *(volatile u8 *)ADDR_gBattlerTarget = t;
#ifdef GAME_CFRU_DMG_CALC
            for (i = 0; i < 0x40; i++) cfru_data[i] = 0;
            d = ((OracleCfruFn)GAME_CFRU_DMG_CALC)(att, t, move, cfru_data);
            fl = d == 0 ? 8 /* MOVE_RESULT_DOESNT_AFFECT_FOE */ : 0;
#else
            ((OracleCalcFn)ADDR_AI_CalcDmg)(att, t);
            fl = ((OracleTypeFn)ADDR_TypeCalc)(move, att, t);
            d = *(volatile u32 *)ADDR_gBattleMoveDamage;
#endif
            if (d > 0xFFFF) d = 0xFFFF;
        }
        OR8(ORACLE_FLAGS + cell) = fl;
        *(volatile u16 *)(GAME_ORACLE + ORACLE_DMG + cell * 2) = d;
    }
    if (timed) { *(volatile u16 *)(GAME_ORACLE + ORACLE_TICKS) = OR_REG_TM2CNT_L; OR_REG_TM2CNT_H = 0; }
    OR8(ORACLE_TIMED) = timed;
    *(volatile u32 *)ADDR_gBattleMoveDamage = s_damage;
    *(volatile u16 *)ADDR_gCurrentMove = s_move;
    *(volatile u16 *)ADDR_gDynamicBasePower = s_dyn_power;
    *(volatile u16 *)ADDR_gBattleMovePower = s_power;
    *(volatile u8 *)ADDR_gLastUsedAbility = s_ability;
    *(volatile u8 *)ADDR_gCritMultiplier = s_crit;
    *dmg_mult = s_mult;
    *dyn_type = s_type;
    *(volatile u8 *)ADDR_gBattlerAttacker = s_attacker;
    *(volatile u8 *)ADDR_gBattlerTarget = s_target;
#ifdef GAME_CFRU_DMG_CALC
    for (i = 0; i < OR_SCRATCH_WORDS; i++) ((volatile u32 *)GAME_CFRU_ORACLE_SCRATCH)[i] = s_scratch[i];
#endif
    OR8(ORACLE_STATE) = ORACLE_DONE;
    next();
}

#endif
