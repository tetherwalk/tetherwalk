// SPDX-License-Identifier: GPL-3.0-or-later

/* ======================================================================================
 * Starters, rival and the second player's character
 *
 * Included last by coop.c, followed by the family's TAIL part and the optional damage oracle.
 * ====================================================================================== */
#define NUM_TASKS        16
#define SB2_GENDER       8 /* gSaveBlock2Ptr->playerGender */
#define AVATAR_OBJ       5 /* gPlayerAvatar.objectEventId */
#define AVATAR_GENDER    7 /* gPlayerAvatar.gender */
#define AVATAR_ON_FOOT   1 /* gPlayerAvatar.flags: PLAYER_AVATAR_FLAG_ON_FOOT */

#define COOP_PART COOP_PART_STARTER
#include COOP_GAME_FILE
#undef COOP_PART
#if GAME_SERVICES
#define COOP_PART COOP_PART_SERVICES
#include COOP_GAME_FILE
#undef COOP_PART
#endif

/* Player 2 becomes Player 1's character: the save's gender (trainer card, battle, map scripts) and, on foot, the avatar now
 * (PlayerAvatarTransition_Normal takes the graphics of the new gender). On a bike or surfing it changes on the next map load. */
static void set_gender(u8 g)
{
    volatile u8 *sb2 = *(volatile u8 *volatile *)ADDR_gSaveBlock2Ptr;
    volatile u8 *av = (volatile u8 *)ADDR_gPlayerAvatar;

    sb2[SB2_GENDER] = g;
    av[AVATAR_GENDER] = g;
    if (av[0] & AVATAR_ON_FOOT)
        ((RemoveFn)ADDR_PlayerAvatarTransition_Normal)(&OBJECT_EVENTS[av[AVATAR_OBJ]]);
}

/* PB_LONE 2: the rival's party in its order, the first half (rounded up) for the rival (opponent 0, slots 0-2) and the rest for
 * the small rival (opponent 1, slots 3-5). Moved from the end so no slot is overwritten before it is copied. */
static void split_party(u8 n)
{
    volatile u32 *p = (volatile u32 *)ADDR_gEnemyParty;
    const u8 w = POKEMON_SIZE / 4, h = (n + 1) / 2;
    u8 i;

    for (i = n; i-- > h;)
        move_mon(p + (3 + i - h) * w, p + i * w);
    for (i = h; i < 3; i++)
        ((void (*)(volatile u32 *))ADDR_ZeroMonData)(p + i * w);
}

/* Settings , the MonKnowsMove of the field checks (ScrCmd_checkpartymove: Cut,
 * Strength, Rock Smash, Waterfall, Dive, the Surf script; PartyHasMonWithSurf) also says yes when the move's HM is in the bag.
 * The badge checks are the scripts' own. Off, it is MonKnowsMove. */
static const u16 hm_moves[8] = { 15, 19, 57, 70, 148, 249, 127, 291 }; /* the moves of ITEM_HM01..HM08 */
u8 hm_knows(void *mon, u16 move)
{
    u8 i;

    if (((u8 (*)(void *, u16))ADDR_MonKnowsMove)(mon, move))
        return 1;
    if (MB8(MB_OFF_XFLAGS) & XF_HM_BAG)
        for (i = 0; i < 8; i++)
            if (hm_moves[i] == move)
                return ((BagFn)ADDR_CheckBagHasItem)(GAME_ITEM_HM01 + i, 1);
    return 0;
}
u8 hm_surf(void *mon, u16 move) __attribute__((alias("hm_knows"))); /* PartyHasMonWithSurf's call: the same function */

/* trade items as stones (trade_evo "also"). The rule gives each trade item the Fire Stone's fieldUseFunc (lua/lib/tweaks.lua),
   but the engine's item effect table ends at item 175, so their effect is nothing. ExecuteTableBasedItemEffect_ is hooked:
   three arguments, so the veneer's register (r3) carries none of them. */
#if !defined(COOP_EXPANSION) && !defined(GAME_CFRU_EXP_MAX_BL)
#define EVO_ITEM_SIZE      44  /* struct Item */
#define EVO_ITEM_USE_FUNC  28  /* its fieldUseFunc */
#define EVO_LAST_EFFECT    175 /* the last item gItemEffectTable covers */
#define EVO_FIRE_STONE     95
#define UNUSED_ARG __attribute__((unused)) /* a naked copy leaves its arguments in their registers */
#define EVO_USE_FUNC(item) (*(volatile u32 *)(ADDR_gItems + (item) * EVO_ITEM_SIZE + EVO_ITEM_USE_FUNC))
/* the species a trade item turns this party slot into, 0 = none (or not one of the rule's items). 2 = the evolution mode of
   a used item: an Everstone refuses it, as with a stone */
static u16 evo_target(u8 slot, u16 item)
{
    if (item <= EVO_LAST_EFFECT || EVO_USE_FUNC(item) != EVO_USE_FUNC(EVO_FIRE_STONE))
        return 0;
    return ((u16 (*)(void *, u8, u16))ADDR_GetEvolutionTargetSpecies)((void *)(ADDR_gPlayerParty + slot * POKEMON_SIZE), 2, item);
}
/* the first four instructions of ExecuteTableBasedItemEffect_ (they set r3, so the jump goes through r4, pushed and unset) */
__attribute__((naked)) static u8 orig_evo_item(UNUSED_ARG u8 slot, UNUSED_ARG u16 item, UNUSED_ARG u8 move)
{
    asm volatile("push {r4, r5, r6, lr}\n\tlsl r0, r0, #24\n\tlsr r3, r0, #24\n\tlsl r1, r1, #16\n\t"
                 "ldr r4, =%c0\n\tbx r4\n\t.ltorg" : : "i"((ADDR_ExecuteTableBasedItemEffect_ + 8) | 1));
}
u8 evo_item(u8 slot, u16 item, u8 move)
{
    u16 to = evo_target(slot, item);

    if (!to)
        return orig_evo_item(slot, item, move);
    ((void (*)(void *, u16, u8, u8))ADDR_BeginEvolutionScene)((void *)(ADDR_gPlayerParty + slot * POKEMON_SIZE), to, 0, slot);
    return 0;
}
#ifdef ADDR_Task_DoUseItemAnim
/* FireRed asks the item effect table first (PokemonItemUseNoEffect) and only then plays the stone's animation, which ends
   in the function above: for a trade item with a target, go to the animation at once */
__attribute__((naked)) static void orig_evo_item_cb(UNUSED_ARG u8 task, UNUSED_ARG void *func)
{
    asm volatile("push {r4, r5, lr}\n\tadd r5, r1, #0\n\tlsl r0, r0, #24\n\tlsr r4, r0, #24\n\t"
                 "ldr r3, =%c0\n\tbx r3\n\t.ltorg" : : "i"((ADDR_ItemUseCB_EvolutionStone + 8) | 1));
}
void evo_item_cb(u8 task, void *func)
{
    if (!evo_target(*(volatile u8 *)(ADDR_gPartyMenu + 9), *(volatile u16 *)ADDR_gSpecialVar_ItemId)) {
        orig_evo_item_cb(task, func);
        return;
    }
    ((void (*)(u16))ADDR_PlaySE)(5); /* SE_SELECT, as the engine's */
    ((void (*)(u8))ADDR_Task_DoUseItemAnim)(task);
}
#endif
#endif

#define COOP_PART COOP_PART_TAIL
#include COOP_GAME_FILE
#undef COOP_PART

/* The damage oracle, only where game_syms.h gives its request block (patches/oracle.c guards itself) */
#include "oracle.c"
