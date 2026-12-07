// SPDX-License-Identifier: GPL-3.0-or-later

/* ======================================================================================
 * Deliveries and trades between the two players
 *
 * Included by coop.c after coop_ball_exp.h. First the item, gift and Pokémon deliveries that both players receive, then the
 * trade and gift UI runner.
 * ====================================================================================== */
#define MON_CANT_GIVE 2 /* pret include/constants/pokemon.h */

typedef u8 (*BagFn)(u16, u16);
typedef u8 (*GiveMonFn)(u16, u8, u16, u32, u32, u8);
typedef u8 (*GiveEggFn)(u16);
#ifdef ADDR_ScriptGiveCustomMon
typedef u8 (*GiveCustomFn)(u16, u8, u16, u8, u8, u8, u8 *, u8 *, u16 *, u8);
#endif

/* Notes in the GIFT ring what a script has just given or taken away. Full (Lua does not read it: no Lua patch or no partner),
 * nothing more is noted. */
static void gift_note(u8 kind, u16 id, u16 item, u8 n)
{
    u8 head = MB8(MB_OFF_GIFT_HEAD);
    volatile u8 *e;

    if ((u8)(head - MB8(MB_OFF_GIFT_TAIL)) >= GIFT_RING)
        return;
    e = (volatile u8 *)(MB_ADDR + MB_OFF_GIFT + (head % GIFT_RING) * GIFT_BYTES);
    *(volatile u16 *)e = id;
    *(volatile u16 *)(e + 2) = item;
    e[4] = kind;
    e[5] = n;
    e[6] = kind <= GIFT_REMOVE ? ((u8 (*)(u16))ADDR_GetPocketByItemId)(id) : 0;
    e[7] = 0;
    MB8(MB_OFF_GIFT_HEAD) = head + 1;
}

/* ---- Hooks: the call of ScrCmd_additem/removeitem/givemon/giveegg to the native function. The native one is called and, if it gave or
 * took something, it is noted. What is received from the partner (CMD_GIFT) calls the native one directly, without passing through here: so a
 * replicated delivery is never noted again (the "already replicated" mark). ---- */
u8 gift_additem(u16 item, u16 count)
{
    u8 ok = ((BagFn)ADDR_AddBagItem)(item, count);
    if (ok)
        gift_note(GIFT_ADD, item, 0, count);
    return ok;
}

u8 gift_removeitem(u16 item, u16 count)
{
    u8 ok = ((BagFn)ADDR_RemoveBagItem)(item, count);
    if (ok)
        gift_note(GIFT_REMOVE, item, 0, count);
    return ok;
}

#ifndef GAME_GIVEMON_CMD
/* ScriptGiveMon has 6 arguments; the last 3 are not used (pret) and the veneer overwrites r3: they are passed as 0. */
u8 gift_givemon(u16 species, u8 level, u16 item)
{
    u8 r = ((GiveMonFn)ADDR_ScriptGiveMon)(species, level, item, 0, 0, 0);
    if (r != MON_CANT_GIVE)
        gift_note(GIFT_MON, species, item, level);
    return r;
}
#endif

u8 gift_giveegg(u16 species)
{
    u8 r = ((GiveEggFn)ADDR_ScriptGiveEgg)(species);
    if (r != MON_CANT_GIVE)
        gift_note(GIFT_EGG, species, 0, 0);
    return r;
}

/* Command CMD_GIFT (in the world): what the partner received, in this game and with the native functions. The Pokémon is a new one
 * of this game (ScriptGiveMon/ScriptGiveEgg: its personality, its IVs, this player as original trainer, Pokédex). */
static void gift_receive(void)
{
    u8 kind = MB8(MB_OFF_CMD_ARG), n = MB8(MB_OFF_CMD_OBJ);
    u16 id = (u16)MB16(MB_OFF_CMD_X), other = (u16)MB16(MB_OFF_CMD_Y);

#ifdef ADDR_ScriptGiveCustomMon
    if (kind == GIFT_MON && MB8(MB_OFF_CMD_GFX) == 2) {
        /* a hack's own give command (gfx 2): Lua put its chosen fields in the STR1.. bytes: ball, nature, ability, shiny, six EVs,
         * six IVs (the moves, four u16, from byte 16 on, aligned) */
        volatile u8 *c = (volatile u8 *)(MB_ADDR + MB_OFF_STR1);
        MB8(MB_OFF_CMD_RESULT) = ((GiveCustomFn)ADDR_ScriptGiveCustomMon)(id, n, other, c[0], c[1], c[2], (u8 *)(c + 4), (u8 *)(c + 10),
                                                                          (u16 *)(c + 16), c[3]);
    } else
#endif
    if (kind == GIFT_MON) {
        MB8(MB_OFF_CMD_RESULT) = ((GiveMonFn)ADDR_ScriptGiveMon)(id, n, other, 0, 0, 0);
    } else if (kind == GIFT_EGG) {
        MB8(MB_OFF_CMD_RESULT) = ((GiveEggFn)ADDR_ScriptGiveEgg)(id);
    } else if (kind == GIFT_ADD && MB8(MB_OFF_CMD_GFX) &&
               (((BagFn)ADDR_CheckBagHasItem)(id, 1) || (other && ((BagFn)ADDR_CheckBagHasItem)(other, 1)))) {
        MB8(MB_OFF_CMD_RESULT) = 2;
    } else if (kind == GIFT_ADD || kind == GIFT_REMOVE) {
        MB8(MB_OFF_CMD_RESULT) = ((BagFn)(kind == GIFT_ADD ? ADDR_AddBagItem : ADDR_RemoveBagItem))(id, n) ? 0 : 1;
    }
}

/* ======================================================================================
 * Trades and gifts between the two players
 *
 * A dumb UI runner driven by Lua. Talking to the partner's avatar (trade_talk) or CMD_TRADE_OPEN starts our script, which
 * loops on tr_step: Lua writes one step at a time into TR_UI (a message, yes/no, our menu, the native party, bag and in-game
 * trade screens, or a synchronous party/PC/bag operation); when the step is done its answer goes to TR_ANS and TR_SEQ
 * advances. While there is no step the script waits (waitstate) and a task polls TR_UI. TR_END releases everyone.
 * ====================================================================================== */
#define SC_END          0x02
#define SC_GOTO         0x05
#define SC_CALLNATIVE   0x23
#define SC_WAITSTATE    0x27
#define SC_WAITMESSAGE  0x66
#define SC_MESSAGE      0x67
#define SC_LOCKALL      0x69
#define SC_RELEASEALL   0x6B
#define SC_WAITBUTTON   0x6D
#define SC_YESNOBOX     0x6E
#define SC_FADESCREEN   0x97
#ifdef GAME_MON_DATA_FRIENDSHIP
#define MON_DATA_FRIENDSHIP GAME_MON_DATA_FRIENDSHIP
#else
#define MON_DATA_FRIENDSHIP 32 /* pret include/pokemon.h (enum) */
#endif
#ifdef GAME_MON_DATA_IS_EGG
#define MON_DATA_IS_EGG GAME_MON_DATA_IS_EGG
#else
#define MON_DATA_IS_EGG     45
#endif
#define FLAG_SET_CAUGHT     3
#define TRADE_FRIENDSHIP    70 /* what a traded Pokémon gets (TradeMons) */
#define MENU_MAX            6
#define MENU_TOP            0
#define MENU_LEFT           0
#define TEXT_PTR            (MB_ADDR + MB_OFF_TR_TEXT)
#define SPECIAL(a)          (*(volatile u16 *)(a))
#define TASK_DATA(t, i)     (*(volatile s16 *)(ADDR_gTasks + (t) * TASK_SIZE + 8 + (i) * 2))

void tr_step(void);

struct __attribute__((packed)) TrScripts {
    u8 start, start_go; u32 start_to;                                     /* lockall; goto loop */
    u8 loop; u32 loop_fn; u8 wait, wait_go; u32 wait_to;                  /* callnative tr_step; waitstate; goto loop */
    u8 say; u32 say_txt; u8 say_wm, say_wb, say_go; u32 say_to;           /* message; waitmessage; waitbuttonpress; goto loop */
    u8 show; u32 show_txt; u8 show_wm, show_go; u32 show_to;              /* message; waitmessage; goto loop */
    u8 ask; u32 ask_txt; u8 ask_wm, ask_yn, ask_x, ask_y, ask_go; u32 ask_to; /* message; waitmessage; yesnobox; goto loop */
    u8 party; u32 party_fn; u8 party_ws, party_go; u32 party_to;          /* callnative ChoosePartyMon; waitstate; goto loop */
    u8 bag_fade, bag_black, bag; u32 bag_fn; u8 bag_ws, bag_go; u32 bag_to; /* fadescreen; callnative bag; waitstate; goto */
    u8 scene; u32 scene_fn; u8 scene_ws, scene_go; u32 scene_to;          /* callnative DoInGameTradeScene; waitstate; goto */
    u8 end_release, end;                                                   /* releaseall; end */
};

static const struct TrScripts tr_scripts;
#define TR_LOOP ((u32)&tr_scripts.loop)
/* The bag (GAME_TRADE_BAG; Emerald: the Quiz Lady's, QuizLadyOpenBagMenu): Confirm/Cancel, and only Cancel for important items (key items, HMs). */
static const struct TrScripts tr_scripts = {
    SC_LOCKALL, SC_GOTO, TR_LOOP,
    SC_CALLNATIVE, (u32)tr_step, SC_WAITSTATE, SC_GOTO, TR_LOOP,
    SC_MESSAGE, TEXT_PTR, SC_WAITMESSAGE, SC_WAITBUTTON, SC_GOTO, TR_LOOP,
    SC_MESSAGE, TEXT_PTR, SC_WAITMESSAGE, SC_GOTO, TR_LOOP,
    SC_MESSAGE, TEXT_PTR, SC_WAITMESSAGE, SC_YESNOBOX, 20, 8, SC_GOTO, TR_LOOP,
    SC_CALLNATIVE, ADDR_ChoosePartyMon, SC_WAITSTATE, SC_GOTO, TR_LOOP,
    SC_FADESCREEN, GAME_FADE_TO_BLACK, SC_CALLNATIVE, GAME_TRADE_BAG, SC_WAITSTATE, SC_GOTO, TR_LOOP,
    SC_CALLNATIVE, ADDR_DoInGameTradeScene, SC_WAITSTATE, SC_GOTO, TR_LOOP,
    SC_RELEASEALL, SC_END,
};

struct MenuAction { const u8 *text; u32 fn; };

/* Our script is the one running (TR_ACTIVE alone can outlive it: a reset, another script) */
static int tr_running(void)
{
    return MB8(MB_OFF_TR_ACTIVE) && *(volatile u8 *)ADDR_sGlobalScriptContextStatus != 2 /* CONTEXT_SHUTDOWN */ &&
        ((struct ScriptContext *)ADDR_sGlobalScriptContext)->scriptPtr - (u32)&tr_scripts < sizeof(tr_scripts);
}

static void tr_jump(const void *p) { ((struct ScriptContext *)ADDR_sGlobalScriptContext)->scriptPtr = (u32)p; }

static void tr_reset(void)
{
    MB8(MB_OFF_TR_ACTIVE) = 1;
    MB8(MB_OFF_TR_UI) = 0;
    MB8(MB_OFF_TR_WAIT) = 0;
    MB8(MB_OFF_TR_CANCEL) = 0;
    MB8(MB_OFF_TR_CAN_B) = 0;
}

/* GetInteractedObjectEventScript asks for the script of the object the player talks to: the partner has no template */
const u8 *trade_talk(u8 id)
{
    if (id < OBJECT_EVENTS_COUNT && IS_GHOST(OBJECT_EVENTS[id].localId)) {
        if (IS_FOLLOWER(OBJECT_EVENTS[id].localId))
            return NULL; /* a partner's follower is scenery: no script, no trade (RR-trio) */
        tr_reset();
        MB8(MB_OFF_TR_TALK) = OBJECT_EVENTS[id].localId & 3; /* which ghost: 0xF1 -> 1, 0xF2 -> 2: Lua maps it to a seat */
        return &tr_scripts.start;
    }
    /* An NPC the partner is talking to (NPC busy list): no script, so the talk does not start; Lua shows the notice */
    if (id < OBJECT_EVENTS_COUNT && (OBJECT_EVENTS[id].flags0 & 1) && npc_busy_entry(&OBJECT_EVENTS[id]) != NULL) {
        MB8(MB_OFF_NPC_REFUSED) = OBJECT_EVENTS[id].localId;
        MB8(MB_OFF_NPC_REFUSED_N) = MB8(MB_OFF_NPC_REFUSED_N) + 1;
        return NULL;
    }
    return ((ScriptPtrFn)ADDR_GetObjectEventScriptPointerByObjectEventId)(id);
}

/* Command CMD_TRADE_OPEN (in the world): our script in this game, for the partner's request. 1 = the player is busy (a script
 * or something else holds the controls since Lua checked). */
static u8 trade_open(void)
{
    if (*(volatile u8 *)ADDR_sLockFieldControls || *(volatile u8 *)ADDR_sGlobalScriptContextStatus == CONTEXT_RUNNING)
        return 1;
    tr_reset();
    MB8(MB_OFF_TR_TALK) = 0;
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((void (*)(const u8 *))ADDR_ScriptContext_SetupScript)(&tr_scripts.start);
    return 0;
}

/* CMD_PC (convenience "PC from anywhere"): the native storage screens through two tiny scripts, without the metatile effect the
 * world PC plays. Both menus hand the controls back by themselves (ScriptContext_Enable) when the player leaves. */
struct __attribute__((packed)) PcScripts {
    u8 lock1, call1; u32 fn1; u8 wait1, rel1, end1; /* lockall; callnative ShowPokemonStorageSystemPC; waitstate; releaseall; end */
    u8 lock2, call2; u32 fn2; u8 wait2, rel2, end2; /* the same with PlayerPC (item storage) */
};
static const struct PcScripts pc_scripts = {
    SC_LOCKALL, SC_CALLNATIVE, ADDR_ShowPokemonStorageSystemPC, SC_WAITSTATE, SC_RELEASEALL, SC_END,
    SC_LOCKALL, SC_CALLNATIVE, ADDR_PlayerPC, SC_WAITSTATE, SC_RELEASEALL, SC_END,
};

/* 1 = busy (a script or something else holds the controls since Lua checked) */
static u8 pc_open(u8 items)
{
    if (*(volatile u8 *)ADDR_sLockFieldControls || *(volatile u8 *)ADDR_sGlobalScriptContextStatus == CONTEXT_RUNNING)
        return 1;
    ((VoidFn)ADDR_LockPlayerFieldControls)();
    ((void (*)(const u8 *))ADDR_ScriptContext_SetupScript)(items ? &pc_scripts.lock2 : &pc_scripts.lock1);
    return 0;
}

static void tr_poll(u8 taskId)
{
    if (MB8(MB_OFF_TR_CAN_B) && (*(volatile u16 *)(ADDR_gMain + 0x2E) & KEY_B))
        MB8(MB_OFF_TR_CANCEL) = 1;
    if (MB8(MB_OFF_TR_UI)) {
        ((TaskFn)ADDR_DestroyTask)(taskId);
        ((VoidFn)ADDR_ScriptContext_Enable)();
    }
}

#define COOP_PART COOP_PART_TR_MENU
#include COOP_GAME_FILE
#undef COOP_PART

static u8 party_count(void) { return ((U8Fn)ADDR_CalculatePlayerPartyCount)(); }

/* The partner's Pokémon (WILD_A) as received in a trade (friendship, Pokédex), then to the party or the PC (give_mon) */
static u16 tr_store(void)
{
    volatile void *src = (volatile void *)(MB_ADDR + MB_OFF_WILD_A);
    GetMonFn get = (GetMonFn)ADDR_GetMonData3;
    u8 v = TRADE_FRIENDSHIP, r;

    if (!get(src, MON_DATA_IS_EGG, NULL)) {
        u16 nat = ((u16 (*)(u16))ADDR_SpeciesToNationalPokedexNum)((u16)get(src, MON_DATA_SPECIES, NULL));
        u32 pid = get(src, MON_DATA_PERSONALITY, NULL);
        ((void (*)(volatile void *, int, const void *))ADDR_SetMonData)(src, MON_DATA_FRIENDSHIP, &v);
        ((void (*)(u16, u8, u32))ADDR_HandleSetPokedexFlag)(nat, FLAG_SET_SEEN, pid);
        ((void (*)(u16, u8, u32))ADDR_HandleSetPokedexFlag)(nat, FLAG_SET_CAUGHT, pid);
    }
    r = give_mon();
    if (r == 0) {
        MB8(MB_OFF_TR_ARG) = TR_IN_PARTY;
        MB8(MB_OFF_TR_POS) = party_count() - 1;
    } else {
        MB8(MB_OFF_TR_ARG) = SPECIAL(ADDR_gSpecialVar_MonBoxId);
        MB8(MB_OFF_TR_POS) = SPECIAL(ADDR_gSpecialVar_MonBoxPos);
    }
    return r;
}

