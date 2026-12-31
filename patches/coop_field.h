// SPDX-License-Identifier: GPL-3.0-or-later

/* Field-side code of the stub: the one-time trainer/script blocking, the partner's ghost objects (movement, icons, doors),
 * the mailbox command dispatcher (run_command), the NPC replay and the per-frame entry point coop_cb1.
 * Included by coop.c after coop_types.h. */
static void note_blocked(u8 kind, u32 arg)
{
    MB32(MB_OFF_BLOCKED_COUNT) = MB32(MB_OFF_BLOCKED_COUNT) + 1;
    MB8(MB_OFF_BLOCKED_KIND) = kind;
    MB32(MB_OFF_BLOCKED_ARG) = arg;
}

/* Binary search in the table (sorted by address). */
static const struct OneTimeEntry *find_entry(u32 addr)
{
    const struct OneTimeEntry *t = (const struct OneTimeEntry *)MB32(MB_OFF_TABLE_ADDR);
    u32 lo = 0, hi = MB32(MB_OFF_TABLE_COUNT);

    if (t == NULL)
        return NULL;
    while (lo < hi) {
        u32 mid = (lo + hi) >> 1;
        if (t[mid].addr == addr)
            return &t[mid];
        if (t[mid].addr < addr)
            lo = mid + 1;
        else
            hi = mid;
    }
    return NULL;
}

static struct ObjectEvent *partner_obj(u8 id)
{
    struct ObjectEvent *o;

    if (id >= OBJECT_EVENTS_COUNT)
        return NULL;
    o = &OBJECT_EVENTS[id];
    if (!(o->flags0 & 1) || !IS_GHOST(o->localId))
        return NULL;
    return o;
}

#ifdef ADDR_FldEff_QuestionMarkIcon
/* the busy icon over a ghost (CMD_ARG 1 the question mark, 2 the exclamation mark of a battle). data[7] carries ICON_MARK so
 * Lua can tell the sprite is ours, data[0] the ghost's object id, data[1] the arg */
#define ICON_MARK 0x4B5A
#define ICON_BANG_FRAMES 40 /* how long a trainer's "!" stays */
static void icon_cb(u32 sp)
{
    volatile u8 *s = (volatile u8 *)sp; /* the game passes the Sprite pointer */
    struct ObjectEvent *o;
    u8 gs;

    if (*(volatile u16 *)(s + 0x30) == 3) {
        /* a trainer's "!" over any object of this map (CMD_ICON arg 3): it follows the object for ICON_BANG_FRAMES, then goes */
        u16 id = *(volatile u16 *)(s + 0x2E);
        u16 left = *(volatile u16 *)(s + 0x32);
        o = id < OBJECT_EVENTS_COUNT ? &OBJECT_EVENTS[id] : NULL;
        if (o && !(o->flags0 & 1))
            o = NULL;
        if (!left)
            o = NULL;
        *(volatile u16 *)(s + 0x32) = left - 1;
    } else {
        o = partner_obj(*(volatile u16 *)(s + 0x2E));
    }
    if (!o || (gs = o->spriteId) >= MAX_SPRITES) {
        ((void (*)(u32))ADDR_DestroySprite)((u32)s);
        return;
    }
    {
        volatile u8 *g = (volatile u8 *)(ADDR_gSprites + gs * SPRITE_SIZE);
        *(volatile s16 *)(s + 0x20) = *(volatile s16 *)(g + 0x20);
        *(volatile s16 *)(s + 0x24) = *(volatile s16 *)(g + 0x24);
        *(volatile s16 *)(s + 0x26) = *(volatile s16 *)(g + 0x26);
        *(volatile s16 *)(s + 0x22) = *(volatile s16 *)(g + 0x22) - 16;
    }
}
#endif

#if defined(ADDR_AddItemIconSprite)
#define GAME_ADD_ITEM_ICON ADDR_AddItemIconSprite
#elif defined(ADDR_AddItemIconObject)
#define GAME_ADD_ITEM_ICON ADDR_AddItemIconObject
#endif
#ifdef GAME_ADD_ITEM_ICON
/* the Final Duel's crown (CMD_CROWN): an item icon over an object. data[0] its slot, data[1] its local id, data[2], data[3] the
 * offset, data[7] CROWN_MARK; CROWN_TAG names its tiles and palette, freed with it (a map load frees both by itself). The icon
 * is only what the sprite is made from: lua/lib/crownart.lua writes our crown over its picture and colours */
#define CROWN_TAG  0x4B5B
#define CROWN_MARK 0x4B5C
static void crown_free(u32 sp)
{
    ((void (*)(u32))ADDR_DestroySprite)(sp);
    ((void (*)(u32))ADDR_FreeSpriteTilesByTag)(CROWN_TAG);
    ((void (*)(u32))ADDR_FreeSpritePaletteByTag)(CROWN_TAG);
}

static void crown_cb(u32 sp)
{
    volatile u16 *s = (volatile u16 *)sp; /* halfword indices: x 0x20, y 0x22, x2, y2; data[] from 0x2E */
    volatile u16 *g;
    struct ObjectEvent *o = &OBJECT_EVENTS[s[0x17]];

    if (!(o->flags0 & 1) || o->localId != s[0x18] || o->spriteId >= MAX_SPRITES) {
        crown_free(sp);
        return;
    }
    g = (volatile u16 *)(ADDR_gSprites + o->spriteId * SPRITE_SIZE);
    s[0x10] = g[0x10] + s[0x19];
    s[0x11] = g[0x11] + s[0x1A];
    s[0x12] = g[0x12];
    s[0x13] = g[0x13];
    s[2] = (s[2] & ~0x0C00) | (g[2] & 0x0C00); /* OAM priority: under the same layers as the character */
    /* flags: coordOffsetEnabled and invisible as the character's */
    ((volatile u8 *)sp)[0x3E] = (((volatile u8 *)sp)[0x3E] & ~6) | (((volatile u8 *)g)[0x3E] & 6);
    ((volatile u8 *)sp)[0x43] = ((volatile u8 *)g)[0x43] ? ((volatile u8 *)g)[0x43] - 1 : 0; /* in front of it */
}

static void crown_command(void)
{
    u32 sp;
    u8 i;

    if (!MB8(MB_OFF_CMD_ARG)) {
        crown_free(ADDR_gSprites + MB8(MB_OFF_CMD_OBJ) * SPRITE_SIZE);
        MB8(MB_OFF_CMD_RESULT) = 0;
        return;
    }
    if (MB8(MB_OFF_CMD_OBJ) >= OBJECT_EVENTS_COUNT || (*(volatile u8 *)(ADDR_gPaletteFade + 7) & 0x80))
        return;
    i = ((u8 (*)(u16, u16, u16))GAME_ADD_ITEM_ICON)(CROWN_TAG, CROWN_TAG, MB8(MB_OFF_CMD_GFX));
    if (i >= MAX_SPRITES)
        return;
    sp = ADDR_gSprites + i * SPRITE_SIZE;
    /* the icon got tiles and a palette, and one sprite palette is still free for the game: a crown never takes the last one */
    if (((u16 (*)(u16))ADDR_GetSpriteTileStartByTag)(CROWN_TAG) == 0xFFFF
            || ((u8 (*)(u16))ADDR_IndexOfSpritePaletteTag)(CROWN_TAG) == 0xFF
            || ((u8 (*)(u16))ADDR_IndexOfSpritePaletteTag)(0xFFFF) == 0xFF) {
        crown_free(sp);
        return;
    }
    *(volatile u32 *)(sp + 0x1C) = (u32)crown_cb | 1;
    *(volatile u16 *)(sp + 0x2E) = MB8(MB_OFF_CMD_OBJ);
    *(volatile u16 *)(sp + 0x30) = OBJECT_EVENTS[MB8(MB_OFF_CMD_OBJ)].localId;
    *(volatile u16 *)(sp + 0x32) = MB16(MB_OFF_CMD_X);
    *(volatile u16 *)(sp + 0x34) = MB16(MB_OFF_CMD_Y);
    *(volatile u16 *)(sp + 0x3C) = CROWN_MARK;
    crown_cb(sp);
    MB8(MB_OFF_CMD_OBJ) = i;
    MB8(MB_OFF_CMD_RESULT) = 0;
}
#endif

/* Runs the pending mailbox command (one per frame). */
static void run_command(void)
{
    u8 cmd = MB8(MB_OFF_CMD);
    struct ObjectEvent *o;
    u8 id;

    if (cmd == CMD_NONE)
        return;
    MB8(MB_OFF_CMD_RESULT) = 1;
    if (cmd == CMD_SPAWN) {
        id = ((SpawnFn)ADDR_SpawnSpecialObjectEventParameterized)(
            MB8(MB_OFF_CMD_GFX), 0 /* MOVEMENT_TYPE_NONE */, MB8(MB_OFF_CMD_LID),
            MB16(MB_OFF_CMD_X), MB16(MB_OFF_CMD_Y), MB8(MB_OFF_CMD_ELEV));
        o = partner_obj(id);
        if (o != NULL) {
            ((TurnFn)ADDR_ObjectEventTurn)(o, MB8(MB_OFF_CMD_ARG));
            MB8(MB_OFF_CMD_OBJ) = id;
            MB8(MB_OFF_CMD_RESULT) = 0;
        }
    } else if (cmd == CMD_PAIR_BATTLE) {
        start_pair_battle();
        MB8(MB_OFF_CMD_RESULT) = 0;
    } else if (cmd == CMD_TRAINER_BATTLE) {
        ((VoidFn)ADDR_DoTrainerBattle)();
        MB8(MB_OFF_CMD_RESULT) = 0;
    } else if (cmd == CMD_CHOOSE_HALF) {
        start_choose_half();
        MB8(MB_OFF_CMD_RESULT) = 0;
    } else if (cmd == CMD_HEAL_PARTY) {
        ((VoidFn)ADDR_HealPlayerParty)();
        if (MB8(MB_OFF_CMD_ARG))
            ((void (*)(u16))ADDR_PlaySE)(GAME_SE_USE_ITEM); /* convenience heal: the native item sound */
        MB8(MB_OFF_CMD_RESULT) = 0;
    } else if (cmd == CMD_PAIR_RELEASE) {
        pair_release();
        MB8(MB_OFF_CMD_RESULT) = 0;
    } else if (cmd == CMD_WILD_BATTLE) {
        move_mon((volatile u32 *)ADDR_gEnemyParty, (volatile u32 *)(MB_ADDR + MB_OFF_WILD_A));
        GAME_STANDARD_WILD_BATTLE();
        MB8(MB_OFF_CMD_RESULT) = 0;
    } else if (cmd == CMD_GIVE_MON) {
        MB8(MB_OFF_CMD_RESULT) = give_mon();
    } else if (cmd == CMD_TRADE_OPEN) {
        MB8(MB_OFF_CMD_RESULT) = trade_open();
    } else if (cmd == CMD_SCENE) {
        /* the partner's one-time scene, started the way the field starts a script (DoCB1_Overworld) */
        if (!*(volatile u8 *)ADDR_sLockFieldControls && *(volatile u8 *)ADDR_sGlobalScriptContextStatus != CONTEXT_RUNNING) {
            ((VoidFn)ADDR_LockPlayerFieldControls)();
            ((void (*)(const u8 *))ADDR_ScriptContext_SetupScript)((const u8 *)MB32(MB_OFF_SCENE_GO));
            MB8(MB_OFF_CMD_RESULT) = 0;
        }
    } else if (cmd == CMD_PC) {
        MB8(MB_OFF_CMD_RESULT) = pc_open(MB8(MB_OFF_CMD_ARG));
    } else if (cmd == CMD_SET_GENDER) {
        set_gender(MB8(MB_OFF_CMD_ARG));
        MB8(MB_OFF_CMD_RESULT) = 0;
    } else if (cmd == CMD_EVOLVE) {
        start_evolution(MB8(MB_OFF_CMD_ARG));
    } else if (cmd == CMD_PICKUP) {
        pickup();
    } else if (cmd == CMD_GIFT) {
        gift_receive();
#ifdef ADDR_FldEff_SurfBlob
    } else if (cmd == CMD_BLOB) {
        /* the game's own blob (FldEff_SurfBlob reads its tile and object from gFieldEffectArguments), bobbing with the ghost as the
         * player's does with the player (bob state BOB_PLAYER_AND_MON in data[0]'s low nibble) */
        if (MB8(MB_OFF_CMD_ARG)) {
            volatile int *a = (volatile int *)ADDR_gFieldEffectArguments;
            u32 sp;
            a[0] = MB16(MB_OFF_CMD_X);
            a[1] = MB16(MB_OFF_CMD_Y);
            a[2] = MB8(MB_OFF_CMD_OBJ);
            sp = ((u32 (*)(void))ADDR_FldEff_SurfBlob)();
            if (sp < MAX_SPRITES) {
                *(volatile u16 *)(ADDR_gSprites + sp * SPRITE_SIZE + 0x2E) |= 1;
                MB8(MB_OFF_CMD_OBJ) = sp;
                MB8(MB_OFF_CMD_RESULT) = 0;
            }
        } else {
            ((void (*)(u32))ADDR_DestroySprite)(ADDR_gSprites + MB8(MB_OFF_CMD_OBJ) * SPRITE_SIZE);
            MB8(MB_OFF_CMD_RESULT) = 0;
        }
#endif
#ifdef GAME_ADD_ITEM_ICON
    } else if (cmd == CMD_CROWN) {
        crown_command();
#endif
#ifdef ADDR_FldEff_QuestionMarkIcon
    } else if (cmd == CMD_ICON) {
        if (MB8(MB_OFF_CMD_ARG)) {
            volatile int *a = (volatile int *)ADDR_gFieldEffectArguments;
            int i;
            for (i = MAX_SPRITES - 1; i > 0; i--)
                if (!(*(volatile u8 *)(ADDR_gSprites + i * SPRITE_SIZE + 0x3E) & 1))
                    break;
            a[0] = a[1] = a[2] = 0;
            ((void (*)(void))ADDR_FldEff_QuestionMarkIcon)();
            if (i > 0 && (*(volatile u8 *)(ADDR_gSprites + i * SPRITE_SIZE + 0x3E) & 1)) {
                volatile u8 *s = (volatile u8 *)(ADDR_gSprites + i * SPRITE_SIZE);
                *(volatile u32 *)(s + 0x1C) = (u32)icon_cb | 1;
                *(volatile u16 *)(s + 0x2E) = MB8(MB_OFF_CMD_OBJ);
                *(volatile u16 *)(s + 0x3C) = ICON_MARK;
                *(volatile u16 *)(s + 0x30) = MB8(MB_OFF_CMD_ARG); /* data[1]: which icon, for Lua's liveness check */
                *(volatile u16 *)(s + 0x32) = ICON_BANG_FRAMES; /* data[2]: frames left (arg 3 only) */
                if (MB8(MB_OFF_CMD_ARG) >= 2) {
                    /* the exclamation mark: the question mark's sheet holds both as animations 0 and 1 (field_effect_helpers.c
                     * SetIconSpriteData); restart the sprite's animation on the first one, as StartSpriteAnim does */
                    *(volatile u8 *)(s + 0x2A) = 0; /* animNum */
                    *(volatile u8 *)(s + 0x2B) = 0; /* animCmdIndex */
                    *(volatile u8 *)(s + 0x2C) = 0; /* animDelayCounter */
                    *(volatile u8 *)(s + 0x3F) = (*(volatile u8 *)(s + 0x3F) | 1) & ~4; /* animBeginning, not animEnded */
                }
                MB8(MB_OFF_CMD_OBJ) = i;
                MB8(MB_OFF_CMD_RESULT) = 0;
            }
        } else {
            ((void (*)(u32))ADDR_DestroySprite)(ADDR_gSprites + MB8(MB_OFF_CMD_OBJ) * SPRITE_SIZE);
            MB8(MB_OFF_CMD_RESULT) = 0;
        }
#endif
#ifdef ADDR_FldEff_Dust
    } else if (cmd == CMD_DUST) {
        /* the game's own boulder dust: FldEff_Dust takes a map tile (with the map offset 7), the sprite's depth and its
         * priority from gFieldEffectArguments and makes a short-lived sprite that frees itself */
        volatile int *a = (volatile int *)ADDR_gFieldEffectArguments;
        a[0] = MB16(MB_OFF_CMD_X) + 7;
        a[1] = MB16(MB_OFF_CMD_Y) + 7;
        a[2] = 0;
        a[3] = 2;
        ((u32 (*)(void))ADDR_FldEff_Dust)();
        MB8(MB_OFF_CMD_RESULT) = 0;
#endif
#if defined(ADDR_FieldAnimateDoorOpen) && defined(ADDR_FieldAnimateDoorClose)
    } else if (cmd == CMD_DOOR) {
        /* the door a ghost walked into: the game's own door animation (field_door.c) on the map tile x, y (plus the map
         * offset 7). arg low nibble 1 = open, 2 = close; high nibble = the ghost's facing (1 down, 2 up, 3 left, 4 right): an
         * open that finds no door on the tile tries the one ahead. CMD_RESULT 0 = animated on x, y; 2 = animated on the tile
         * ahead; 1 = no door there (the functions return -1 and start nothing) */
        u32 x = MB16(MB_OFF_CMD_X) + 7, y = MB16(MB_OFF_CMD_Y) + 7;
        u32 fn = (MB8(MB_OFF_CMD_ARG) & 15) == 2 ? ADDR_FieldAnimateDoorClose : ADDR_FieldAnimateDoorOpen;
        u32 dir = MB8(MB_OFF_CMD_ARG) >> 4;
        if (((signed char (*)(u32, u32))fn)(x, y) >= 0) {
            MB8(MB_OFF_CMD_RESULT) = 0;
        } else {
            MB8(MB_OFF_CMD_RESULT) = 1;
            if (dir >= 1 && dir <= 4) {
                if (dir == 1) y++; else if (dir == 2) y--; else if (dir == 3) x--; else x++;
                if (((signed char (*)(u32, u32))fn)(x, y) >= 0)
                    MB8(MB_OFF_CMD_RESULT) = 2;
            }
        }
#endif
    } else if (cmd == CMD_REMOVE_OBJ) {
        ((void (*)(u8, u8, u8))ADDR_RemoveObjectEventByLocalIdAndMap)(MB8(MB_OFF_CMD_OBJ), MB16(MB_OFF_CMD_X), MB16(MB_OFF_CMD_Y));
        MB8(MB_OFF_CMD_RESULT) = 0;
    } else {
        o = partner_obj(MB8(MB_OFF_CMD_OBJ));
        if (o != NULL) {
            if (cmd == CMD_WALK) {
                ((HeldFn)ADDR_ObjectEventSetHeldMovement)(o, MB8(MB_OFF_CMD_ARG));
            } else if (cmd == CMD_WARP) {
                ((MoveFn)ADDR_MoveObjectEventToMapCoords)(o, MB16(MB_OFF_CMD_X), MB16(MB_OFF_CMD_Y));
            } else if (cmd == CMD_FACE) {
                ((TurnFn)ADDR_ObjectEventTurn)(o, MB8(MB_OFF_CMD_ARG));
            } else if (cmd == CMD_REMOVE) {
                /* RemoveObjectEvent, not RemoveObjectEventByLocalIdAndMap: the latter sets the
                 * flag of the object's template and the partner has no template. */
                ((RemoveFn)ADDR_RemoveObjectEvent)(o);
            }
            MB8(MB_OFF_CMD_RESULT) = 0;
        }
    }
    MB32(MB_OFF_CMD_DONE) = MB32(MB_OFF_CMD_DONE) + 1;
    MB8(MB_OFF_CMD) = CMD_NONE;
}

/* Releases a ghost's held movement once it has finished (otherwise it does not accept another), then starts the next one Lua
 * queued for it (MB_OFF_GQ1/GQ2: the partner's own step, replayed). Runs before run_command, so a replayed walk starts
 * the frame the last one ends, as the player's own next step does: no idle frame between tiles. A refused start stays queued. */
static void settle_partner(void)
{
    u8 i;

    for (i = 0; i < OBJECT_EVENTS_COUNT; i++) {
        struct ObjectEvent *o = partner_obj(i);
        volatile u8 *next;
        if (o == NULL)
            continue;
        if (o->flags0 & 0x80)
            ((ClearFn)ADDR_ObjectEventClearHeldMovementIfFinished)(o);
        if (IS_FOLLOWER(o->localId))
            continue; /* a partner's follower walks by the plan only: it has no replay queue (0xF0 would read GQ1) */
        next = &MB8(MB_OFF_GQ1 + ((o->localId >> 1) & 1)); /* 0xF1 -> GQ1, 0xF2 -> GQ2 */
        if (*next && !((HeldTryFn)ADDR_ObjectEventSetHeldMovement)(o, *next))
            *next = 0;
    }
}

static int abs16(int v) { return v < 0 ? -v : v; }

/* Before the original callback: marks one-time trainers as "defeated" so that
 * CheckTrainer does not trigger them. They are unmarked on return, in the same frame, before
 * anything can be saved. Returns how many flags were set (noted in masked). */
static u8 mask_trainers(u16 *masked)
{
    struct ObjectEvent *player = &OBJECT_EVENTS[*(volatile u8 *)(ADDR_gPlayerAvatar + 5)];
    u8 n = 0, i;

    for (i = 0; i < OBJECT_EVENTS_COUNT; i++) {
        struct ObjectEvent *o = &OBJECT_EVENTS[i];
        const struct OneTimeEntry *e;
        const u8 *script;
        int dx, dy, range;

        /* The partner has no template: GetObjectEventScriptPointerByObjectEventId would
         * dereference it. Objects with trainerType != 0 always come from a template. */
        if (!(o->flags0 & 1) || o->trainerType == 0 || o->localId == PARTNER_LOCAL_ID)
            continue;
        script = ((ScriptPtrFn)ADDR_GetObjectEventScriptPointerByObjectEventId)(i);
        e = find_entry((u32)script);
        if (e == NULL || e->kind != 1 || ((FlagGetFn)ADDR_FlagGet)(e->flag))
            continue;
        ((FlagWriteFn)ADDR_FlagSet)(e->flag);
        masked[n++] = e->flag;
        /* Approximate warning: the player is in its row or column and within its range. */
        dx = player->curX - o->curX;
        dy = player->curY - o->curY;
        range = o->trainerRange;
        if ((dx == 0 && abs16(dy) <= range) || (dy == 0 && abs16(dx) <= range))
            note_blocked(1, e->flag);
    }
    return n;
}

static int tr_running(void);

/* Is p one of the current map's story scripts Lua listed (STORY_LIST)? */
static u8 listed(u32 p)
{
    u8 i, n = MB8(MB_OFF_STORY_N);

    for (i = 0; i < n && i < STORY_MAX; i++)
        if (MB32(MB_OFF_STORY_LIST + i * 4) == p)
            return 1;
    return 0;
}

/* ---- NPC sync. Inert while the ring and the busy list stay empty. ---- */
typedef void (*SetTypeFn)(struct ObjectEvent *, u8);

/* The active object of this local id on the map the ring refers to (never the partner's ghost); NULL if none. */
static struct ObjectEvent *npc_find(u8 lid, u8 *idx)
{
    u8 i;

    for (i = 0; i < OBJECT_EVENTS_COUNT; i++) {
        struct ObjectEvent *o = &OBJECT_EVENTS[i];
        if ((o->flags0 & 1) && o->localId == lid && lid != PARTNER_LOCAL_ID &&
            o->mapNum == MB8(MB_OFF_NPC_MAP) && o->mapGroup == MB8(MB_OFF_NPC_GROUP)) {
            *idx = i;
            return o;
        }
    }
    return NULL;
}

/* The movement type that holds a talked NPC still, facing dir (1 down, 2 up, 3 left, 4 right) */
static u8 npc_face_type(u8 dir)
{
    return dir == 2 ? GAME_MT_FACE_UP : dir == 3 ? GAME_MT_FACE_LEFT : dir == 4 ? GAME_MT_FACE_RIGHT : GAME_MT_FACE_DOWN;
}

/* Is the busy entry for this object? (a local id on the ring's map) */
static const volatile u8 *npc_busy_entry(struct ObjectEvent *o)
{
    u8 i;

    if (o->mapNum != MB8(MB_OFF_NPC_MAP) || o->mapGroup != MB8(MB_OFF_NPC_GROUP))
        return NULL;
    for (i = 0; i < NPC_BUSY_MAX; i++)
        if (MB8(MB_OFF_NPC_BUSY + i * NPC_BUSY_BYTES) == o->localId)
            return &MB8(MB_OFF_NPC_BUSY + i * NPC_BUSY_BYTES);
    return NULL;
}

/* Movement types 0x1D-0x34 (MOVEMENT_TYPE_WALK_SEQUENCE_*, the same numbers in every game) walk a route of four legs from the home
 * tile; ObjectEvent.directionSequenceIndex says which leg. The engine never checks it: a walker put on another tile with an old leg
 * runs past the fourth one, takes its next direction from outside the route and the game hangs. From any tile inside its range the
 * first leg always leads home, so the route starts again there; outside the range no leg does, so the tile becomes its home until
 * the object is built again. */
#define ROUTE_FIRST 0x1D
#define ROUTE_TYPES 24
static void npc_route_restart(struct ObjectEvent *o)
{
    s16 dx = o->curX - o->initX, dy = o->curY - o->initY;
    u8 rx = o->range & 0xF, ry = o->range >> 4;

    if ((u8)(o->movementType - ROUTE_FIRST) >= ROUTE_TYPES)
        return;
    o->directionSequenceIndex = 0;
    if (rx && (dx > rx || dx < -rx))
        o->initX = o->curX;
    if (ry && (dy > ry || dy < -ry))
        o->initY = o->curY;
}

/* Re-asserts the hold of every busy NPC each frame: a release/releaseall in this game would otherwise unfreeze it, and its
 * own movement type would walk it away. SetTrainerMovementType also resets the sprite state, so it is done once per change. */
static void npc_hold(void)
{
    u8 i;

    for (i = 0; i < NPC_BUSY_MAX; i++) {
        u8 lid = MB8(MB_OFF_NPC_BUSY + i * NPC_BUSY_BYTES), dir = MB8(MB_OFF_NPC_BUSY + i * NPC_BUSY_BYTES + 1), idx;
        struct ObjectEvent *o;
        u8 mt;

        if (lid == 0 || (o = npc_find(lid, &idx)) == NULL)
            continue;
        mt = npc_face_type(dir);
        if (o->movementType != mt)
            ((SetTypeFn)ADDR_SetTrainerMovementType)(o, mt);
        if (o->flags0 & 0x80) /* a copy that replayed a step keeps heldMovementFinished until its next step: clear it, as the STEP path does */
            ((ClearFn)ADDR_ObjectEventClearHeldMovementIfFinished)(o);
        if ((o->dirs & 0xF) != dir && !(o->flags0 & 0xC2)) /* facing: not while a step is running */
            ((TurnFn)ADDR_ObjectEventTurn)(o, dir);
    }
}

/* Would a step of o in direction dir enter the tile the local player stands on or is leaving? */
static int npc_hits_player(struct ObjectEvent *o, u8 dir)
{
    struct ObjectEvent *p = &OBJECT_EVENTS[*(volatile u8 *)(ADDR_gPlayerAvatar + 5)];
    s16 x = o->curX + (dir == 4) - (dir == 3), y = o->curY + (dir == 1) - (dir == 2);

    return (x == p->curX && y == p->curY) || (x == p->prevX && y == p->prevY);
}

/* Applies the NPC ring (Lua writes it, the stub reads it) next to settle_partner. An entry waits, in order per object, while a script
 * runs in this game, while the object's own movement is busy or while a step would enter the player's tile. */
static void npc_apply(void)
{
    u8 head = MB8(MB_OFF_NPC_HEAD), tail = MB8(MB_OFF_NPC_TAIL), blocked_lo = 0, blocked_hi = 0, n, i;

    npc_hold();
    if (MB8(MB_OFF_NPC_FLUSH)) {
        MB8(MB_OFF_NPC_TAIL) = head;
        MB8(MB_OFF_NPC_FLUSH) = 0;
        return;
    }
    if (head == tail || *(volatile u8 *)ADDR_sGlobalScriptContextStatus == CONTEXT_RUNNING)
        return;
    n = (u8)(head - tail);
    if (n > NPC_RING) { /* a corrupt index: start over */
        MB8(MB_OFF_NPC_TAIL) = head;
        return;
    }
    for (i = 0; i < n; i++) {
        volatile u8 *e = &MB8(MB_OFF_NPC_RING + ((u8)(tail + i) & (NPC_RING - 1)) * NPC_BYTES);
        u8 kind = e[0], flags = e[3], dir = flags & 7, idx;
        struct ObjectEvent *o;

        if (flags & NPC_DONE)
            continue;
        o = npc_find(e[1], &idx);
        if (o == NULL || kind < NPC_STEP || kind > NPC_TYPE) {
            MB16(MB_OFF_NPC_DROPPED) = MB16(MB_OFF_NPC_DROPPED) + 1;
            e[3] = flags | NPC_DONE;
            continue;
        }
        if ((idx < 8 ? blocked_lo >> idx : blocked_hi >> (idx - 8)) & 1)
            continue; /* an earlier entry for this object waits: keep the order */
        if (kind == NPC_STEP) {
            if (o->flags0 & 0x80)
                ((ClearFn)ADDR_ObjectEventClearHeldMovementIfFinished)(o);
            if ((o->flags0 & 0x42) || npc_busy_entry(o) != NULL) { /* its own movement runs (single 0x02, held 0x40), or it is talked to */
                if (idx < 8) blocked_lo |= 1 << idx; else blocked_hi |= 1 << (idx - 8);
                continue;
            }
            if (dir && npc_hits_player(o, dir)) {
                MB16(MB_OFF_NPC_HELD) = MB16(MB_OFF_NPC_HELD) + 1;
                if (idx < 8) blocked_lo |= 1 << idx; else blocked_hi |= 1 << (idx - 8);
                continue;
            }
            ((HeldFn)ADDR_ObjectEventSetHeldMovement)(o, e[2]);
        } else if (kind == NPC_PLACE) {
            ((MoveFn)ADDR_MoveObjectEventToMapCoords)(o, *(volatile s16 *)(e + 4), *(volatile s16 *)(e + 6));
            if (e[2])
                ((TurnFn)ADDR_ObjectEventTurn)(o, e[2]);
        } else if (kind == NPC_FACE) {
            ((TurnFn)ADDR_ObjectEventTurn)(o, e[2]);
        } else {
            ((SetTypeFn)ADDR_SetTrainerMovementType)(o, e[2]);
        }
        npc_route_restart(o);
        MB16(MB_OFF_NPC_APPLIED) = MB16(MB_OFF_NPC_APPLIED) + 1;
        e[3] = flags | NPC_DONE;
    }
    while (MB8(MB_OFF_NPC_TAIL) != head && (MB8(MB_OFF_NPC_RING + (MB8(MB_OFF_NPC_TAIL) & (NPC_RING - 1)) * NPC_BYTES + 3) & NPC_DONE))
        MB8(MB_OFF_NPC_TAIL) = (u8)(MB8(MB_OFF_NPC_TAIL) + 1);
}

void coop_cb1(void)
{
    u16 masked[OBJECT_EVENTS_COUNT];
    u8 nmasked = 0, i;
    u8 status_before = *(volatile u8 *)ADDR_sGlobalScriptContextStatus;
    VoidFn orig = (VoidFn)MB32(MB_OFF_SAVED_CB1);
    int overworld = *(volatile u32 *)(ADDR_gMain + 4) == ADDR_CB2_Overworld;
    int gate = overworld && MB8(MB_OFF_GATE_CLOSED);
    u8 ours = MB8(MB_OFF_CMD) == CMD_SCENE; /* a start in this frame is our CMD_SCENE (it locks the controls first) */

    MB32(MB_OFF_HEARTBEAT) = MB32(MB_OFF_HEARTBEAT) + 1;
    MB32(MB_OFF_WG_INFO) = 0; /* whatever an encounter generates in this frame (wild_gen_*) */
    if (overworld) {
        settle_partner();
        run_command();
#if GAME_PICK_IN_FIELD
        starter_refuse();
#endif
        npc_apply();
#if GAME_SERVICES
        svc_tick();
#endif
    } else {
        starter_refuse();
    }
    /* while our script runs, the controls stay locked. A task of the return to the world (after a cancelled pair
     * battle) can unlock them under it, and a trainer who sees the player would then replace our script with theirs. */
    if (overworld && tr_running())
        *(volatile u8 *)ADDR_sLockFieldControls = 1;
    /* A CMD_SCENE that Lua wrote after run_command in this frame (a lag frame: Lua runs at VBlank, mid-callback), or one this
     * frame refused: Lua already let the controls go for it, so the field reads no keys this frame (no step slips in before
     * the scene locks them). */
    if (overworld && (MB8(MB_OFF_CMD) == CMD_SCENE || (ours && MB8(MB_OFF_CMD_RESULT) != 0))) {
        *(volatile u16 *)(ADDR_gMain + 0x2C) = 0; /* gMain.heldKeys */
        *(volatile u16 *)(ADDR_gMain + 0x2E) = 0; /* gMain.newKeys */
    }
    if (gate)
        nmasked = mask_trainers(masked);
#ifdef ADDR_gQuestLogState
    i = *(volatile u8 *)ADDR_gQuestLogState;
#endif
    if (orig != NULL)
        orig();
#ifdef ADDR_gQuestLogState
    /* The Quest Log recap ended inside orig (2 playback, 3 its last scene): it has loaded the real save over the marks, and the
     * flags are now the player's own. A trainer beaten after the recorded scene would lose its flag here. */
    if (i == 2 && *(volatile u8 *)ADDR_gQuestLogState == 3)
        nmasked = 0;
#endif
    for (i = 0; i < nmasked; i++)
        ((FlagWriteFn)ADDR_FlagClear)(masked[i]);

    if (overworld && status_before != CONTEXT_RUNNING &&
        *(volatile u8 *)ADDR_sGlobalScriptContextStatus == CONTEXT_RUNNING) {
        struct ScriptContext *ctx = (struct ScriptContext *)ADDR_sGlobalScriptContext;
        /* The script has just been set up and CB2 has not run any instruction yet:
         * scriptPtr is its start address. */
        int code = ctx->mode == SCRIPT_MODE_BYTECODE;
        const struct OneTimeEntry *e = code ? find_entry(ctx->scriptPtr) : NULL;
        u8 kind = 0, story;

        if (e != NULL && e->flag != 0 && ((FlagGetFn)ADDR_FlagGet)(e->flag))
            e = NULL; /* already done: not one-time any more */
        story = code && ((e != NULL && e->kind == 2) || listed(ctx->scriptPtr));
        if (gate && (e != NULL || story))
            kind = 2;
        else if (story && !ours && MB8(MB_OFF_LOCKSTEP))
            kind = 4; /* lock-step: Lua starts it in both games at once */
        if (kind) {
            note_blocked(kind, ctx->scriptPtr);
            ctx->mode = 0;       /* SCRIPT_MODE_STOPPED */
            ctx->scriptPtr = 0;
            *(volatile u8 *)ADDR_sGlobalScriptContextStatus = 2; /* CONTEXT_SHUTDOWN */
            ((VoidFn)ADDR_UnlockPlayerFieldControls)();
        } else if (e != NULL && e->kind == 2) {
            /* a one-time story scene starts here: Lua starts it in the partner's game too (shared scenes) */
            MB32(MB_OFF_SCENE_PTR) = ctx->scriptPtr;
            MB32(MB_OFF_SCENE_SEQ) = MB32(MB_OFF_SCENE_SEQ) + 1;
        }
    }
}

