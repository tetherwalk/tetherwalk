// SPDX-License-Identifier: GPL-3.0-or-later

/* ======================================================================================
 * Joint save
 *
 * Included by coop.c after coop_items_trade.h.
 *
 * Both games save at the same moment with the native save. In the game whose player chose SAVE in the start menu, the native
 * "SAVING... DON'T TURN OFF THE POWER." stays up (save_wait) until Lua has the partner's game frozen in our script; then
 * Lua says go and the native save runs, while the partner's script saves with TR_SAVE (save_now).
 * ====================================================================================== */
#define SAVE_IN_PROGRESS   0 /* pret src/start_menu.c (enum) */
#define SAVE_CANCELED      2
#define SAVE_NORMAL        0 /* pret include/save.h (enum) */
#define SAVE_OVERWRITE_DIFFERENT_FILE 4
#define SAVE_STATUS_OK     1

#define COOP_PART COOP_PART_SAVE
#include COOP_GAME_FILE
#undef COOP_PART

/* TR_SAVE: what the native save from the start menu does (SaveGame, SaveDoSaveCallback), from our script */
static u16 save_now(void)
{
    volatile u8 *other = (volatile u8 *)ADDR_gDifferentSaveFile;
    u8 r;

    ((VoidFn)ADDR_SaveMapView)();
    ((void (*)(u8))ADDR_IncrementGameStat)(GAME_GAME_STAT_SAVED_GAME);
    r = ((u8 (*)(u8))ADDR_TrySavingData)(*other ? SAVE_OVERWRITE_DIFFERENT_FILE : SAVE_NORMAL);
    *other = 0;
    if (r == SAVE_STATUS_OK)
        ((void (*)(u16))ADDR_PlaySE)(GAME_SE_SAVE);
    return r;
}

#ifdef GAME_BAG_PTR
/* CFRU's CheckBagHasSpace answers true on a full pocket (its free-slot helper returns -1 and the caller compares the 16-bit part with it,
 * , measured on Radical Red's and the closed build's images): the pocket's own slots are read here (gBagPockets rows of a pointer and
 * a u16 capacity). A stack of the same item counts as room: a full stack is refused later by TR_ADD_ITEM, which the trade handles. */
static u8 bag_has_room(u16 item)
{
    u8 pocket = ((u8 (*)(u16))ADDR_GetPocketByItemId)(item);
    volatile u32 *row = (volatile u32 *)(GAME_BAG_PTR + 8 * (pocket - 1));
    volatile u16 *slot = (volatile u16 *)row[0];
    u16 i, cap = *(volatile u16 *)(row + 1);

    if (!pocket)
        return 0;
    for (i = 0; i < cap; i++)
        if (slot[2 * i] == 0 || slot[2 * i] == item)
            return 1;
    return 0;
}
#define BAG_ROOM(item) bag_has_room(item)
#else
#define BAG_ROOM(item) ((BagFn)ADDR_CheckBagHasSpace)(item, 1)
#endif

/* The synchronous steps: the answer at once */
static u16 tr_op(u8 ui)
{
    u16 item = MB16(MB_OFF_TR_ITEM), r = 0;
    u8 box = MB8(MB_OFF_TR_ARG), pos = MB8(MB_OFF_TR_POS);

    if (ui == TR_CHECK) {
        if (party_count() < PARTY_SIZE)
            r |= TR_ROOM_PARTY;
        if (!((U8Fn)ADDR_IsPokemonStorageFull)())
            r |= TR_ROOM_PC;
        if (item && BAG_ROOM(item))
            r |= TR_ROOM_BAG;
        if (item && ((u8 (*)(u16))ADDR_GetItemImportance)(item))
            r |= TR_IMPORTANT;
    } else if (ui == TR_STORE) {
        r = tr_store();
    } else if (ui == TR_TAKE) {
        if (box == TR_IN_PARTY) {
            ((void (*)(volatile void *))ADDR_ZeroMonData)(PARTY_MON(pos));
            ((U16Fn)ADDR_CompactPartySlots)();
            party_count();
        } else {
            ((void (*)(u8, u8))ADDR_ZeroBoxMonAt)(box, pos);
        }
    } else if (ui == TR_ADD_ITEM || ui == TR_REMOVE_ITEM) {
        r = ((BagFn)(ui == TR_ADD_ITEM ? ADDR_AddBagItem : ADDR_RemoveBagItem))(item, 1);
    } else if (ui == TR_SAVE) {
        r = save_now();
    } else if (ui == TR_RESET) {
        ((VoidFn)ADDR_DoSoftReset)();
    }
    return r;
}

/* The step that just finished: its answer */
static void tr_finish(u8 k)
{
    u16 ans = 0;

    if (k == TR_PARTY_MENU)
        ans = SPECIAL(ADDR_gSpecialVar_0x8004);
    else if (k == TR_BAG)
        ans = SPECIAL(ADDR_gSpecialVar_Result) ? SPECIAL(ADDR_gSpecialVar_ItemId) : 0;
    else if (k == TR_ASK || k == TR_MENU)
        ans = SPECIAL(ADDR_gSpecialVar_Result);
    MB16(MB_OFF_TR_ANS) = ans;
    MB8(MB_OFF_TR_SEQ) = MB8(MB_OFF_TR_SEQ) + 1;
}

void tr_step(void)
{
    u8 ui;

    if (MB8(MB_OFF_TR_WAIT)) {
        tr_finish(MB8(MB_OFF_TR_WAIT));
        MB8(MB_OFF_TR_WAIT) = 0;
    }
    ui = MB8(MB_OFF_TR_UI);
    MB8(MB_OFF_TR_UI) = 0;
    if ((ui >= TR_CHECK && ui <= TR_REMOVE_ITEM) || ui == TR_SAVE || ui == TR_RESET) {
        MB16(MB_OFF_TR_ANS) = tr_op(ui);
        MB8(MB_OFF_TR_SEQ) = MB8(MB_OFF_TR_SEQ) + 1;
        ui = 0;
    }
    if (ui == 0) { /* nothing to do: wait (waitstate follows) until Lua writes the next step */
        ((CreateTaskFn)ADDR_CreateTask)(tr_poll, 80);
        return;
    }
    MB8(MB_OFF_TR_WAIT) = ui;
    if (ui == TR_SAY) {
        tr_jump(&tr_scripts.say);
    } else if (ui == TR_SHOW) {
        tr_jump(&tr_scripts.show);
    } else if (ui == TR_ASK) {
        tr_jump(&tr_scripts.ask);
    } else if (ui == TR_MENU) {
        tr_menu(MB8(MB_OFF_TR_ARG));
        tr_jump(&tr_scripts.wait);
    } else if (ui == TR_PARTY_MENU) {
        ((VoidFn)ADDR_HideFieldMessageBox)();
        tr_jump(&tr_scripts.party);
    } else if (ui == TR_BAG) {
        ((VoidFn)ADDR_HideFieldMessageBox)();
        tr_jump(&tr_scripts.bag);
    } else if (ui == TR_SCENE) {
        /* the native in-game trade: this game's slot TR_ARG for the partner's Pokémon (WILD_A, as gEnemyParty[0]). TradeMons
         * swaps them (friendship, Pokédex) and GetEvolutionTargetSpecies(EVO_MODE_TRADE) evolves it with the scene. */
        ((VoidFn)ADDR_HideFieldMessageBox)();
        move_mon(ENEMY_MON(0), MB_MON(MB_OFF_WILD_A));
        SPECIAL(ADDR_gSpecialVar_0x8004) = 0;
        SPECIAL(ADDR_gSpecialVar_0x8005) = MB8(MB_OFF_TR_ARG);
        tr_jump(&tr_scripts.scene);
    } else { /* TR_END and anything unknown */
        MB8(MB_OFF_TR_WAIT) = 0;
        MB8(MB_OFF_TR_ACTIVE) = 0;
        MB8(MB_OFF_TR_TALK) = 0;
        MB8(MB_OFF_TR_CAN_B) = 0;
        tr_jump(&tr_scripts.end_release);
    }
}

