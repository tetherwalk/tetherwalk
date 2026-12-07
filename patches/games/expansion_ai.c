// SPDX-License-Identifier: GPL-3.0-or-later

/* Each opponent of a trainer pair battle
 * runs its own trainer's AI flags. Included by patches/games/expansion.c in its TAIL part when the build's game_syms.h locates
 * BattleAI_SetupFlags (the hack tool; the struct offsets below are the
 * same in 1.9.2 and 1.9.4).
 *
 * The expansion sets every battler's flags once per battle in BattleAI_SetupFlags (pokeemerald-expansion src/battle_ai_main.c,
 * reference only; called by SetUpBattleVarsAndBirchZigzagoon), into AI_THINKING_STRUCT->aiFlags[position]. The pair battle carries
 * BATTLE_TYPE_BATTLE_TOWER, so its GetAiFlags takes the Frontier branch and gives both opponents CHECK_BAD_MOVE, CHECK_VIABILITY
 * and TRY_TO_FAINT (0x07) plus AI_FLAG_DOUBLE_BATTLE, whatever the trainers' table says. After it runs, the opponent on the left
 * (position 1) gets the flags of the trainer shown in its place (MB_OFF_PB_SHOW_A) and the one on the right (position 3) those of
 * MB_OFF_PB_SHOW_B (a lone trainer is both), each with what GetAiFlags adds for any trainer in a double battle: the doubles flag,
 * and smart mon choices when the trainer switches smartly. The trainers' table is read through shown_trainer (gTrainers of this
 * build, GAME_TRAINER_AI_FLAGS its aiFlags offset), so lua/lib/tweaks.lua's trainer_ai setting reaches the pair battle too. Wild
 * pair battles, the duel and every other battle keep the game's choice.
 *
 * The entry's 8 bytes are push {r4-r6, lr}; bl IsAiVsAiBattle; ldr r4, =gBattleResources: the trampoline makes the call itself
 * (the stub is too far from it for a bl) and goes on at +8 with the answer in r0 (tools/check-prologues.mjs reads ldr r3, =callee;
 * bl helper as the ROM's bl). */
#define AI_RES_THINKING          0x14       /* struct BattleResources: ai */
#define AI_THINKING_FLAGS        0x18       /* struct AI_ThinkingStruct (1.9.4): aiFlags[MAX_BATTLERS_COUNT] */
#define AI_FLAG_DOUBLE_BATTLE    (1u << 7)
#define AI_FLAG_SMART_SWITCHING  (1u << 14)
#define AI_FLAG_SMART_MON_CHOICES (1u << 17)
#ifndef GAME_TRAINER_AI_FLAGS
#define GAME_TRAINER_AI_FLAGS    0          /* struct Trainer (1.9.4): aiFlags, its first word */
#endif
__attribute__((naked)) static void orig_ai_flags(void)
{
    asm volatile("push {r4, r5, r6, lr}\n\tldr r3, =%c0\n\tbl 1f\n\tldr r4, =%c1\n\t"
                 "ldr r3, =%c2\n\tbx r3\n1:\n\tbx r3\n\t.ltorg"
                 : : "i"(ADDR_IsAiVsAiBattle), "i"(ADDR_gBattleResources), "i"((ADDR_BattleAI_SetupFlags + 8) | 1));
}

/* What GetAiFlags gives a trainer of the table in a double battle */
static u32 ai_trainer_flags(u16 which)
{
    u32 f = *(volatile u32 *)(shown_trainer(which) + GAME_TRAINER_AI_FLAGS) | AI_FLAG_DOUBLE_BATTLE;

    return (f & AI_FLAG_SMART_SWITCHING) ? f | AI_FLAG_SMART_MON_CHOICES : f;
}

/* Hook: the entry of BattleAI_SetupFlags */
void ai_setup(void)
{
    volatile u32 *flags;

    orig_ai_flags();
    if (!PAIR_ON || MB8(MB_OFF_PB_WILD) || MB8(MB_OFF_PB_DUEL))
        return;
    flags = (volatile u32 *)(*(volatile u32 *)(*(volatile u32 *)ADDR_gBattleResources + AI_RES_THINKING) + AI_THINKING_FLAGS);
    flags[1] = ai_trainer_flags(0);
    flags[3] = ai_trainer_flags(1);
}
