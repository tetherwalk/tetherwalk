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

#define COOP_PART COOP_PART_TAIL
#include COOP_GAME_FILE
#undef COOP_PART

/* The damage oracle, only where game_syms.h gives its request block (patches/oracle.c guards itself) */
#include "oracle.c"
