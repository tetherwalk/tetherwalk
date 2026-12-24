// SPDX-License-Identifier: GPL-3.0-or-later

/* ======================================================================================
 * Free-Ball capture and experience rules
 *
 * Included by coop.c after the pair wild battle fragment (coop_wild.h).
 *
 * The thrower chooses which of the two wild Pokémon a Ball is thrown at, the Ball is animated towards it, and the pair's
 * experience rules (Exp. Share, Lucky Egg, "half for each player", trainer boost) are applied on top of the game's own
 * experience calculation.
 * ====================================================================================== */

/* ---- Choosing which wild Pokémon the Ball is thrown at ("free" capture) ----
 * On returning from the bag with a Ball (CompleteWhenChoseItem) and both wild Pokémon standing, the player's controller moves to
 * ball_choose: the opponent blinks as when choosing a move's target (SpriteCB_ShowAsMoveTarget), the D-pad switches
 * opponent, A confirms it and B cancels it (the Ball goes back to the bag and another action is chosen, as on closing the bag).
 * The answer is the native one (CONTROLLER_ONERETURNVALUE with the Ball) with the opponent in byte 3, which the game does not use. */
#define CTRL_ONERETURNVALUE 35
#define BUFFER_B            1
#define TASK_SIZE           0x28 /* struct Task: data[0] +8 */
#define KEY_A               1
#define KEY_B               2
#define KEY_DPAD            0xF0
#define BALL_RIGHT_X        90   /* the player's right Pokémon in a double (sBattlerCoords) */
#define BALL_RIGHT_Y        88

#if !defined(GAME_NO_WILD_PAIR) && !defined(GAME_NO_WILD_BALL) /* wild 2v2, captures and the free Ball */
static void target_blink(u8 t, u32 cb)
{
    *(volatile u32 *)(ADDR_gSprites + ((volatile u8 *)ADDR_gBattlerSpriteIds)[t] * SPRITE_SIZE + 0x1C) = cb;
}

#ifndef GAME_BATTLER_ARGS
static void ball_answer(u16 item, u8 t)
{
    u8 d[4];

    d[0] = CTRL_ONERETURNVALUE;
    d[1] = item;
    d[2] = item >> 8;
    d[3] = t;
    ((void (*)(u8, u8 *, u16))ADDR_PrepareBufferDataTransfer)(BUFFER_B, d, 4);
    ((VoidFn)ADDR_PlayerBufferExecCompleted)();
}

/* Is this item a Ball? Radical Red has Balls past the first twelve ids: there its pocket says it (FireRed's POCKET_POKE_BALLS, 3) */
static u8 is_ball(u16 item)
{
#ifdef FR_RADICAL_RED
    return ((u8 (*)(u16))ADDR_GetPocketByItemId)(item) == 3;
#else
    return item >= GAME_ITEM_MASTER_BALL && item <= GAME_ITEM_PREMIER_BALL;
#endif
}

static void ball_choose(void)
{
    u16 item = *(volatile u16 *)ADDR_gSpecialVar_ItemId, keys;
    u8 t = MB8(MB_OFF_BALL_T);

    if (*(volatile u32 *)(ADDR_gMain + 4) != ADDR_BattleMainCB2 || (*(volatile u8 *)(ADDR_gPaletteFade + 7) & 0x80))
        return;
    if (t == 0) {
        /* the opposing party's HP: on the slave gBattleMons of the opponents is not filled in (the battle is run by the master) */
        if (!is_ball(item) || (MB8(MB_OFF_RULES) & RULE_ONE)
            || mon_hp(0) == 0 || mon_hp(3) == 0) {
            ((VoidFn)ADDR_CompleteWhenChoseItem)();
            return;
        }
        t = *(volatile u8 *)ADDR_gActiveBattler ^ 1;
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
            ball_answer(item, t);
        } else {
            ((u8 (*)(u16, u16))ADDR_AddBagItem)(item, 1);
            ball_answer(0, 0);
        }
    }
}

static void ball_controllers(void)
{
    volatile u32 *funcs = (volatile u32 *)ADDR_gBattlerControllerFuncs;
    u8 b;

    if (!wild_on())
        return;
    for (b = 0; b < 4; b += 2)
        if (funcs[b] == ADDR_CompleteWhenChoseItem)
            funcs[b] = (u32)ball_choose;
}

/* ---- The Ball leaves the thrower and goes to the chosen opponent ----
 * The animation command (BtlController_EmitBallThrowAnim) goes to the battler in front of the target (wild_ball); the
 * master adds to it in bit 7 who threw it. That battler animates it in both games: with the player's controller
 * (PlayerHandleBallThrowAnim, with the real target instead of the fixed left opponent) and, if it is the partner's, with the
 * same (the native one does nothing). If B threw it, the Ball leaves its Pokémon (right) instead of the left. */
__attribute__((naked)) static void orig_ball_emit(u8 bufferId, u8 caseId)
{
    (void)bufferId; (void)caseId;
#ifdef GAME_ORIG_BALL_EMIT_HEAD /* another build's head (tools/games/<id>.mjs stubHeads) */
    asm volatile(GAME_ORIG_BALL_EMIT_HEAD ".ltorg" : : "i"((ADDR_BtlController_EmitBallThrowAnim + 8) | 1));
#else
    asm volatile("push {lr}\n\tadd r3, r1, #0\n\tlsl r0, r0, #24\n\tlsr r0, r0, #24\n\t"
                 "ldr r2, =%c0\n\tbx r2\n\t.ltorg" : : "i"((ADDR_BtlController_EmitBallThrowAnim + 8) | 1));
#endif
}

void ball_emit(u8 bufferId, u8 caseId)
{
    if (wild_on() && is_master() && MB8(MB_OFF_BALL_WHO))
        caseId |= 0x80;
    orig_ball_emit(bufferId, caseId);
}

/* The veneer of a 'bl' hook uses r3 (ldr r3; bx r3): the 4th argument (the animation) arrives overwritten. The only one that calls
 * is PlayerHandleBallThrowAnim, always with B_ANIM_BALL_THROW. */
#define B_ANIM_BALL_THROW 3

void ball_anim(u8 active, u8 atk, u8 def)
{
    volatile u8 *cs;

    if (wild_on()) {
#ifdef GAME_BALL_CASE_IN_BUFFER
        /* this build keeps ballThrowCaseId in 6 bits, so bit 7 is read from the command itself */
        cs = BATTLE_BUFFER_A(active) + 1;
#else
        /* gBattleSpritesDataPtr->animationData->ballThrowCaseId */
        cs = (volatile u8 *)(*(volatile u32 *)(*(volatile u32 *)ADDR_gBattleSpritesDataPtr + 8) + 8);
#endif
        MB8(MB_OFF_BALL_RIGHT) = *cs >> 7;
        *cs &= 0x7F;
        def = active ^ 1;
    }
    ((void (*)(u8, u8, u8, u8))ADDR_InitAndLaunchSpecialAnimation)(active, atk, def, B_ANIM_BALL_THROW);
}

/* End of the Ball on the partner's battler: like the player's CompleteOnSpecialAnimDone, but ending like the
 * partner's controller (LinkPartnerBufferExecCompleted). The player's would leave its controller on that battler. */
static void ball_partner_done(void)
{
    u8 a = *(volatile u8 *)ADDR_gActiveBattler;
    volatile u8 *hb = *(volatile u8 *volatile *)(*(volatile u32 *)ADDR_gBattleSpritesDataPtr + 4); /* healthBoxesData */

    if (!*(volatile u8 *)ADDR_gDoingBattleAnim || !(hb[a * 12] & 0x40)) /* specialAnimActive */
        ((VoidFn)ADDR_LinkPartnerBufferExecCompleted)();
}

void ball_anim_partner(void)
{
    if (!wild_on()) {
        ((VoidFn)ADDR_LinkPartnerBufferExecCompleted)();
        return;
    }
    ((VoidFn)ADDR_PlayerHandleBallThrowAnim)();
    ((volatile u32 *)ADDR_gBattlerControllerFuncs)[*(volatile u8 *)ADDR_gActiveBattler] = (u32)ball_partner_done;
}

__attribute__((naked)) static void orig_ball_task(u8 taskId)
{
    (void)taskId;
#ifdef GAME_CFRU_AnimTask_ThrowBall /* CFRU hooked the entry (game_syms.h): its replacement, with its own veneer register */
    asm volatile(GAME_CFRU_AnimTask_ThrowBall);
#else
#ifdef GAME_ORIG_BALL_TASK_HEAD /* another build's head (tools/games/<id>.mjs stubHeads) */
    asm volatile(GAME_ORIG_BALL_TASK_HEAD ".ltorg" : : "i"((ADDR_AnimTask_ThrowBall + 8) | 1), "i"(ADDR_gLastUsedItem));
#else
    asm volatile("push {r4, r5, r6, lr}\n\tmov r6, sl\n\tmov r5, r9\n\tmov r4, r8\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_AnimTask_ThrowBall + 8) | 1));
#endif
#endif
}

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
#else
#define COOP_PART COOP_PART_BALL_ANIM
#include COOP_GAME_FILE
#undef COOP_PART
#endif

#endif /* GAME_NO_WILD_PAIR, GAME_NO_WILD_BALL */

/* the experience settings (on the expansion: GAME_EXP_MULTIPLIERS; this build's getexp works its amount out inline, so its
 * part hooks the MonGainEVs call both its give paths reach, patches/games/expansion21.c er_exp) */
#if !defined(GAME_NO_SHARED_PARTY) && !defined(GAME_NO_EXP_SETTINGS)
static u8 participants(u8 owner, u8 sent)
{
    u8 i, n = 0;

    for (i = owner * 3; i < owner * 3 + 3; i++)
        if (((sent >> i) & 1) && pool_alive(i))
            n++;
    return n;
}

__attribute__((unused)) static u8 owner_traded(volatile u8 *mon, u8 owner)
{
    volatile u8 *lp = (volatile u8 *)(ADDR_gLinkPlayers + owner * LINK_PLAYER_SIZE);
    u8 i;

    if (*(volatile u16 *)(mon + 4) != *(volatile u16 *)(lp + 4))
        return 1;
    for (i = 0; i < GAME_PLAYER_NAME_LENGTH && mon[20 + i] != TEXT_EOS; i++)
        if (mon[20 + i] != lp[8 + i])
            return 1;
    return 0;
}

#ifndef GAME_EXP_MULTIPLIERS
#define BM_LEVEL            0x2A
#define SPECIES_INFO_SIZE   0x1C /* gSpeciesInfo: expYield +9 */
#ifdef GAME_MON_DATA_HELD_ITEM
#define MON_DATA_HELD_ITEM GAME_MON_DATA_HELD_ITEM
#else
#define MON_DATA_HELD_ITEM  12
#endif

typedef u32 (*DivFn)(u32, u32);
#define UDIV(a, b) (((DivFn)ADDR___udivsi3)((a), (b)))

/* The hold effect of the Pokemon at `mon` */
static u8 exp_hold(volatile u8 *mon)
{
    return ((u8 (*)(u16))ADDR_GetItemHoldEffect)((u16)((GetMonFn)ADDR_GetMonData3)(mon, MON_DATA_HELD_ITEM, NULL));
}

/* What one Pokemon of the pair gets for the fainted opponent (state 2 of Cmd_getexp, rewritten in gBattleMoveDamage).
 * A player's pool is what that player's participants would get with no Exp. Share: rule "original" calc / viaSentIn each,
 * rule "half" half of calc when both players sent Pokemon in, then split among that player's own.: a player whose standing Pokemon hold an Exp. Share splits only that pool, as the game splits when alone (half
 * to the participants, half to the holders); the other player's pool stays whole. gExpShareExp is 0 when the game counted no
 * holder (none in the party, or exp_share "none"), so no holder counts here either. Then the Lucky Egg and the trainer x1.5. */
static void exp_split(volatile u8 *mon, u8 slot, u8 owner)
{
    u8 f = *(volatile u8 *)ADDR_gBattlerFainted, sent, n0, n1, n, h = 0, i, hold = exp_hold(mon);
    volatile u8 *bm = (volatile u8 *)(ADDR_gBattleMons + f * BATTLE_MON_SIZE);
    u32 calc, pool, e, s = 0, d;

    sent = ((volatile u8 *)ADDR_gSentPokesToOpponent)[(f & 2) >> 1];
    n0 = participants(0, sent);
    n1 = participants(1, sent);
    n = owner ? n1 : n0;
    calc = UDIV(((volatile u8 *)ADDR_gSpeciesInfo)[*(volatile u16 *)bm * SPECIES_INFO_SIZE + 9] * bm[BM_LEVEL], 7) & 0xFFFF;
    if (*(volatile u16 *)ADDR_gExpShareExp)
        for (i = owner * 3; i < owner * 3 + 3; i++)
#ifdef COOP_EXP_PARTY
            if (exp_party_on() ? (MB8(MB_CODE_EXP_SET) >> i) & 1 :
#else
            if (
#endif
                pool_alive(i) && exp_hold((volatile u8 *)(ADDR_gPlayerParty + i * POKEMON_SIZE)) == GAME_HOLD_EFFECT_EXP_SHARE)
                h++;
    if (MB8(MB_OFF_RULES) & RULE_HALF) {
        pool = n ? (n0 && n1 ? calc >> 1 : calc) : 0;
        e = n ? UDIV(pool, n) : 0;
    } else {
        pool = n ? UDIV(calc * n, n0 + n1) : 0;
        e = n ? UDIV(calc, n0 + n1) : 0;
    }
    if (h) {
        pool >>= 1;
        e = n ? UDIV(pool, n) : 0;
        s = UDIV(pool, h);
        if (s == 0)
            s = 1;
    }
    if (e == 0)
        e = 1;
    d = ((sent >> slot) & 1) ? e : 0;
#ifdef COOP_EXP_PARTY
    if (exp_party_on() ? (MB8(MB_CODE_EXP_SET) >> slot) & 1 : hold == GAME_HOLD_EFFECT_EXP_SHARE)
#else
    if (hold == GAME_HOLD_EFFECT_EXP_SHARE)
#endif
        d += s;
    if (hold == GAME_HOLD_EFFECT_LUCKY_EGG)
        d += d >> 1;
    if (FLAGS & GAME_BT_TRAINER)
        d += d >> 1;
    *(volatile u32 *)ADDR_gBattleMoveDamage = d;
}

/* The EXP settings, on the amount the game has just worked out (Exp. Share, Lucky Egg, trainer
 * x1.5 in): the percent of the Pokemon's side, then the level cap. Returns whether the traded x1.5 still applies. */
#ifdef GAME_MON_DATA_EXP
#define MON_DATA_EXP GAME_MON_DATA_EXP
#else
#define MON_DATA_EXP           25
#endif
static u8 exp_tune(volatile u8 *mon, u8 owner, u8 traded)
{
    GetMonFn get = (GetMonFn)ADDR_GetMonData3;
    volatile u32 *dmg = (volatile u32 *)ADDR_gBattleMoveDamage;
    u16 pct = (u16)MB16(owner ? MB_OFF_XP_B : MB_OFF_XP_A);
    u8 cap = MB8(MB_OFF_CAP), fx = MB8(MB_OFF_CAP_FX);
    u32 d = *dmg, have, top;

    if (MB8(MB_OFF_XFLAGS) & XF_NO_TRADED)
        traded = 0;
    if (pct)
        d = UDIV(d * pct, 100);
    if (cap && fx == CAP_FX_HARD) {
        have = get(mon, MON_DATA_EXP, NULL);
        top = ((volatile u32 *)ADDR_gExperienceTables)[((volatile u8 *)ADDR_gSpeciesInfo)
            [(u16)get(mon, MON_DATA_SPECIES, NULL) * SPECIES_INFO_SIZE + 19] * 101 + cap];
        if (have + d + (traded ? d >> 1 : 0) > top) {
            d = top > have ? top - have : 0;
            traded = 0;
        }
    } else if (cap && get(mon, MON_DATA_LEVEL, NULL) >= cap)
        d >>= fx + 1;
    *dmg = d;
    return traded;
}

u8 lvl_traded(volatile u8 *mon)
{
    u8 slot = BSTRUCT8(BS_EXP_MON), owner = slot >= 3;

    if (!PAIR_ON)
        return exp_tune(mon, 0, ((u8 (*)(volatile u8 *))ADDR_IsTradedMon)(mon));
    if ((MB8(MB_OFF_RULES) & RULE_HALF) || *(volatile u16 *)ADDR_gExpShareExp)
        exp_split(mon, slot, owner);
    return exp_tune(mon, owner, owner_traded(mon, owner));
}

#ifdef GAME_CFRU_EXP_MAX_BL
/* ---- The pair's EXP rules on CFRU's own getexp (Radical Red) ----
 * CFRU's Cmd_getexp (the stub's lvl_getexp keeps counting the KOs and choosing the receiver) works the amount out with the Gen 5 level scaling,
 * the Lucky Egg, the trainer and "traded" multipliers and gives every participant the whole amount (no division by the sent-in count).
 *   cfru_traded  getexp's pool word of IsTradedMon: "traded" relative to the mon's own player, none with XF_NO_TRADED
 *   cfru_exp     the call of max(1, amount) that ends the amount (so the experience update, the text and gBattleMoveDamage all carry
 *                the result): the "half" rule (half for each player when both sent Pokemon in, then split among that player's own
 *                participants; a mon the Exp. Share gives to is left whole), then the percent and the cap of exp_tune. "original" is
 *                CFRU's own: every participant the same */
u8 cfru_traded(volatile u8 *mon)
{
    if (MB8(MB_OFF_XFLAGS) & XF_NO_TRADED)
        return 0;
    if (!PAIR_ON)
        return ((u8 (*)(volatile u8 *))ADDR_IsTradedMon)(mon);
    return owner_traded(mon, mon >= (volatile u8 *)(ADDR_gPlayerParty + 3 * POKEMON_SIZE));
}

u32 cfru_exp(u32 one, u32 amount)
{
    u8 slot = BSTRUCT8(BS_EXP_MON), owner = slot >= 3, sent, n0, n1, n;
    volatile u32 *dmg = (volatile u32 *)ADDR_gBattleMoveDamage;
    u32 d = amount > one ? amount : one;

    if (PAIR_ON && (MB8(MB_OFF_RULES) & RULE_HALF)) {
        sent = ((volatile u8 *)ADDR_gSentPokesToOpponent)[(*(volatile u8 *)ADDR_gBattlerFainted & 2) >> 1];
        n0 = participants(0, sent);
        n1 = participants(1, sent);
        n = owner ? n1 : n0;
        if (((sent >> slot) & 1) && n) {
            if (n0 && n1)
                d >>= 1;
            d = UDIV(d, n);
            if (d == 0)
                d = 1;
        }
    }
    *dmg = d;
    exp_tune((volatile u8 *)(ADDR_gPlayerParty + slot * POKEMON_SIZE), owner, 0);
    return *dmg;
}
#endif /* GAME_CFRU_EXP_MAX_BL */
#else
#define COOP_PART COOP_PART_EXP
#include COOP_GAME_FILE
#undef COOP_PART
#endif /* GAME_EXP_MULTIPLIERS */

#endif /* GAME_NO_SHARED_PARTY, GAME_NO_EXP_SETTINGS */

#ifndef GAME_NO_WILD_PAIR /* wild 2v2, captures and the free Ball */
/* ---- Is another trainer's (the whole of IsOtherTrainer: obedience, traded x1.5) ----
 * The original compares the 32-bit id and the name. The one caught by the partner may carry the secret id (high 16 bits)
 * changed so as not to change its shininess: the public id (low 16 bits) and the name count. */
u8 ot_check(u32 otId, const u8 *name)
{
    volatile u8 *sb2 = *(volatile u8 *volatile *)ADDR_gSaveBlock2Ptr;
    u8 i;

    if ((u16)otId != *(volatile u16 *)(sb2 + 0x0A)) /* playerTrainerId */
        return 1;
    for (i = 0; i < SB2_NAME_LEN && name[i] != TEXT_EOS; i++)
        if (name[i] != sb2[i])
            return 1;
    return 0;
}
#endif /* GAME_NO_WILD_PAIR */

