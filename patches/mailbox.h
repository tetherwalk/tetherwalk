// SPDX-License-Identifier: GPL-3.0-or-later

/* Mailbox Lua <-> Thumb code (free EWRAM). Lua reads and writes it between frames; the Thumb
 * code only runs inside a frame, so there are never simultaneous accesses.
 * The same positions are in lua/lib/mailbox.lua; lua/test/mailbox_test.lua checks that they match. */
#ifndef COOP_MAILBOX_H
#define COOP_MAILBOX_H

/* FireRed keeps its own free EWRAM block there (GAME_MAILBOX in lua/data/<id>/game_syms.h) */
#ifdef GAME_MAILBOX
#define MB_ADDR          GAME_MAILBOX
#else
#define MB_ADDR          0x0203CF80u
#endif
#define MB_MAGIC         0x504F4F43u /* "COOP" */

#define MB_OFF_MAGIC         0x00 /* u32  Lua writes it on installing */
#define MB_OFF_HEARTBEAT     0x04 /* u32  the code increments it every frame */
#define MB_OFF_SAVED_CB1     0x08 /* u32  original callback1 (with the Thumb bit) that it chains to */
#define MB_OFF_TABLE_ADDR    0x0C /* u32  ROM address of the one-time scripts table */
#define MB_OFF_TABLE_COUNT   0x10 /* u32  number of entries (8 bytes each) */
#define MB_OFF_GATE_CLOSED   0x14 /* u8   1 = the partner is not close: block one-time things */
#define MB_OFF_CMD           0x15 /* u8   pending command (0 = none); the code sets it to 0 */
#define MB_OFF_CMD_RESULT    0x16 /* u8   0 = ok, 1 = failure */
#define MB_OFF_CMD_ARG       0x17 /* u8   direction (face) or movement action (walk) */
#define MB_OFF_CMD_X         0x18 /* s16  coordinates with MAP_OFFSET */
#define MB_OFF_CMD_Y         0x1A /* s16 */
#define MB_OFF_CMD_GFX       0x1C /* u8   graphicsId (spawn) */
#define MB_OFF_CMD_OBJ       0x1D /* u8   object id (input and output of spawn) */
#define MB_OFF_CMD_ELEV      0x1E /* u8   elevation (spawn) */
#define MB_OFF_PICK_REFUSE   0x1F /* u8   Lua: A on the exclusive pick's YES: 0 goes through, 1 held, 2 refused (SE_FAILURE) */
#define MB_OFF_BLOCKED_COUNT 0x20 /* u32  times the gate blocked something */
#define MB_OFF_BLOCKED_KIND  0x24 /* u8   1 = trainer nearby, 2 = script cancelled, 4 = a story script stopped in lock-step (3 is no longer used) */
#define MB_OFF_STARTER_TAKEN 0x25 /* u8   Lua: a mask of the balls the others claimed or took (bit n = ball n, n = 0-2; 0 = none); A on one in the bag scene is refused */
#define MB_OFF_CMD_LID       0x26 /* u8   localId of the ghost a spawn makes (PARTNER_LOCAL_ID or GHOST2_LOCAL_ID; Lua resets it to the first on every spawn) */
#define MB_OFF_BLOCKED_ARG   0x28 /* u32  trainer flag or script address */
#define MB_OFF_CMD_DONE      0x2C /* u32  commands executed */
/* pair battle and virtual cable. From here to MB_SIZE
 * it is not cleared on reinstalling the patch (that happens after every battle), only on the first install. */
#define MB_OFF_PB_OPP_A      0x30 /* u16  trainer A (pair_battle command) */
#define MB_OFF_PB_OPP_B      0x32 /* u16  trainer B */
#define MB_OFF_VL_ACTIVE     0x34 /* u8   1 = the virtual cable replaces the serial port */
#define MB_OFF_VL_ID         0x35 /* u8   player id on the link: 0 = master (host), 1 = slave */
#define MB_OFF_VL_OUT_HEAD   0x36 /* u8   advanced by the code when queueing an outgoing link command */
#define MB_OFF_VL_OUT_TAIL   0x37 /* u8   advanced by Lua when taking it out to send it */
#define MB_OFF_VL_IN_HEAD    0x38 /* u8   advanced by Lua when leaving a command from the partner */
#define MB_OFF_VL_IN_TAIL    0x39 /* u8   advanced by the code when handing it to the game */
#define MB_OFF_VL_OVERFLOW   0x3A /* u8   outgoing commands lost to a full queue (must be 0) */
#define MB_OFF_PB_PIC_B      0x3B /* u8   Lua: front picture of opponent 1 (0 = that of the trainer shown) */
#define MB_OFF_VL_SENT       0x3C /* u32  outgoing commands queued */
#define MB_OFF_VL_RECV       0x40 /* u32  partner commands handed to the game */
#define MB_OFF_PB_ENABLED    0x44 /* u8   Lua: there is a partner; a trainer battle waits for Lua to decide */
#define MB_OFF_PB_REQ        0x45 /* u8   the code: 1 = a script asked for a trainer battle (Lua sets it to 0) */
#define MB_OFF_PB_ROLE       0x46 /* u8   1 = this player talked to the trainer: at the end, trainer battle ending */
#define MB_OFF_PB_LONE       0x47 /* u8   1 = a single trainer: their party is split across both opponent slots
                                    *      (0,2,4 and 1,3,5); 2 = the rival and the small rival: split in order, the first half
                                    *      (rounded up) for opponent 0 */
/* */
#define MB_OFF_PB_ABORT      0x48 /* u8   Lua: 1 = cancel the battle in progress; the code: 2 = cancelled (back to the world) */
#define MB_OFF_PB_SHOW_A     0x4C /* u16  the code: trainer shown on screen as opponent 0 (name, class, picture) */
#define MB_OFF_PB_SHOW_B     0x4E /* u16  same for opponent 1 (the same as A if battling alone) */
#define MB_OFF_PB_TEXT_A     0x50 /* u32  Lua: defeat text of opponent 0 (ROM address; 0 = none) */
#define MB_OFF_PB_TEXT_B     0x54 /* u32  same for opponent 1 */
/* pair wild battles */
#define MB_OFF_PB_WILD       0x49 /* u8   Lua: 1 = the pair battle is wild (opponents in WILD_A/WILD_B) */
#define MB_OFF_WB_ENABLED    0x4A /* u8   Lua: the partner is nearby; a wild encounter waits for Lua to decide */
#define MB_OFF_WB_REQ        0x4B /* u8   the code: 1 = wild encounter pending, its two Pokémon in WILD_A/WILD_B (Lua sets it to 0) */
#define MB_OFF_WG_INFO       0x58 /* u32  the code: encounter table that generated the wild Pokémon in this frame (0 = none) */
#define MB_OFF_WG_KIND       0x5C /* u8   1 = grass, water or cave (TryGenerateWildMon); 2 = fishing (GenerateFishingWildMon) */
#define MB_OFF_WG_ARG        0x5D /* u8   area (WILD_AREA_*) or rod */
#define MB_OFF_PARTY_N_A     0x5E /* u8   Lua: Pokémon A has in their party outside the battle */
#define MB_OFF_PARTY_N_B     0x5F /* u8   same for B (right behind) */
#define MB_OFF_VL_OUT        0x60 /* VL_RING x 16 bytes: outgoing commands (8 u16 each) */
#define MB_OFF_VL_IN         0x260 /* VL_RING x 16 bytes: partner commands */
/* The code sets them to 0 on starting each pair battle (from LM_KIND to LM_SCRIPT). */
#define MB_OFF_LM_KIND       0x460
#define MB_OFF_LM_ANS        0x461 /* u8   answer (LM_NONE = not yet): forgotten move 0-3 or 4 = do not learn; stop
                                    *      learning 0 = yes, 1 = no; box 0 */
#define MB_OFF_LM_RUN        0x462 /* u8   slave: 1 = the native command is already being shown */
#define MB_OFF_LM_SEQ        0x463 /* u8   master: request number (Lua sends each one once) */
#define MB_OFF_C3_NEXT       0x464 /* u8   master: who chooses the next turn with the last Pokémon (0 = nobody yet, 1 = A, 2 = B) */
#define MB_OFF_C3_CUR        0x465 /* u8   master: who chooses this turn (same) */
#define MB_OFF_C3_TURN       0x466 /* u8   master: gBattleResults.battleTurnCounter of the C3_CUR turn */
#define MB_OFF_C3_SWAP       0x467 /* u8   bit 0/1: battler 0/2 is now handled by the other player */
#define MB_OFF_KO_A          0x468 /* u8   master: opponents fainted by A in this battle */
#define MB_OFF_KO_B          0x469 /* u8   same for B (right behind KO_A) */
#define MB_OFF_C3_TURNS      0x46A /* u8   master: turns that have been chosen in alternation */
#define MB_OFF_CATCH_WHO     0x46B /* u8   who threw the Ball that caught (1 = A, 2 = B; 0 = nobody). Master: the code; slave: Lua */
#define MB_OFF_CATCH_WAIT    0x46C /* u8   master: waiting for the thrower's answer (Pokédex, nickname) */
#define MB_OFF_END_SENT      0x46D /* u8   master: the wild battle's end was already sent to the controllers (EndLinkBattle) */
#define MB_OFF_CATCH_SWAP    0x46E /* u8   master: the caught one was opponent 3; its slots 0 and 3 were swapped (Lua repeats it on the slave) */
#define MB_OFF_RESERVE_FOR   0x46F /* u8   0 = nobody, or battler + 1 whose fighter is beaten; the reserve's Pokemon (slots 2 and 5) are its
                                    *      pool from now on. Master: the code claims it in HasNoMonsToSwitch; slave: Lua mirrors it ("rf") */
#define MB_OFF_LM_SCRIPT     0x470 /* 8 bytes: one-command script with which the slave runs the request */
#define MB_OFF_RC_RES        0x479 /* u8   the code: the item's result, 1 = applied, 2 = refused; Lua reads it, spends the item and clears it */
#define MB_OFF_GQ1           0x47A /* u8   the next movement action of the first ghost (0 = none). Lua writes it while the ghost still
                                         moves; the stub starts it the frame the current one ends (settle_partner) and clears it */
#define MB_OFF_GQ2           0x47B /* u8   the same for the trio's second ghost (GHOST2_LOCAL_ID) */
#define MB_OFF_WILD_A        0x480 /* struct Pokemon (100 bytes): the encounter's wild Pokémon (opponent 1) */
#define MB_OFF_WILD_B        0x4E4 /* struct Pokemon: the second, from the same table (opponent 3). After the battle, the caught one (CMD_GIVE_MON) goes in WILD_A */
/* . The code clears from BALL_T to MB_SIZE on starting each pair battle. */
#define MB_OFF_RULES         0x548 /* u8   Lua: battle rules (lua/lib/rules.lua): bit 0 capture "one", bit 1 experience "half", bit 2 cheat: running always works,
                                          bit 3 friendly fire off, bit 4 last Pokémon not in turns, bit 5 fleeing needs both, bit 6 items in wild battles only */
#define MB_OFF_BALL_T        0x549 /* u8   the code: opponent the Ball points at while choosing (1 or 3; 0 = not choosing) */
#define MB_OFF_BALL_WHO      0x54A /* u8   master: who throws the Ball in progress (0 = A, 1 = B); goes in bit 7 of the animation command */
#define MB_OFF_BALL_RIGHT    0x54B /* u8   each game: the Ball in progress leaves the right-hand Pokémon (B threw it) */
#define MB_OFF_CATCH_READY   0x54C /* u8   thrower: 1 = box texts ready in STR1..3 and STR_C (Lua sends them, "ct"); Lua: 2 = sent */
#define MB_OFF_CATCH_STR_IN  0x54D /* u8   Lua: 1 = the box texts are in STR1..3 (the partner's or, on the master, already sent) */
#define MB_OFF_CATCH_STR_C   0x54E /* u8   multistring chooser of the "sent to the PC" message (0-3) */
#define MB_OFF_RC_B          0x54F /* u8   battler + 1 whose controller the reserve drives from this game (reserve_ctrl); 0 = none.
                                    *      Lua parks and unparks it (the beaten fighter's game); the master's code also sets it at the claim */
#define MB_OFF_STR1          0x550 /* 10 bytes: box it goes to (gStringVar1) */
#define MB_OFF_STR2          0x55A /* 11 bytes: the caught Pokémon's nickname (gStringVar2) */
#define MB_OFF_STR3          0x566 /* 10 bytes: the box that was full before (gStringVar3) */
#define MB_OFF_BATTLE_END    0x570 /* end of what is cleared on starting a pair battle (not a field) */
/* the Final Duel. Lua sets PB_DUEL before every CMD_PAIR_BATTLE (0 for a pair battle). */
#define MB_OFF_PB_DUEL       0x571 /* u8   Lua: 0 = pair battle; 1 = the duel, single; 2 = the duel, double */
#define MB_OFF_PB_DUEL_OUT   0x572 /* u8   the code: the duel's gBattleOutcome as this game saw it (1 won, 2 lost, 3 drew) */
/* deliveries for both. The gift_* hooks note what a script gave or took away; Lua reads it
 * and decides what is also given to the partner. It survives battles and map changes (only cleared on the first install). */
#define MB_OFF_RC_KIND       0x573 /* u8   Lua: the controller command (CTRL_CHOOSE*) RC_V answers; the code sets 0 once it replied */
#define MB_OFF_GIFT_HEAD     0x574 /* u8   the code: deliveries noted */
#define MB_OFF_GIFT_TAIL     0x575 /* u8   Lua: deliveries read */
#define MB_OFF_RC_V          0x576 /* u16  the reserve's answer: action (B_ACTION_*), move slot | target << 8, or party slot */
#define MB_OFF_GIFT          0x578 /* GIFT_RING x 8 bytes: { u16 item or species, u16 held item, u8 GIFT_*, u8 count or
                                      level, u8 item pocket, u8 0 } */
/* trades and gifts between the players. Our script (talking to the partner or
 * CMD_TRADE_OPEN) runs the steps Lua writes in TR_UI, one at a time. Never cleared on reinstall: it survives the party, bag
 * and trade screens. */
#define MB_OFF_TR_ACTIVE     0x5B8 /* u8   the code: our script is running */
#define MB_OFF_TR_TALK       0x5B9 /* u8   the code: the player talked to the partner (Lua clears it once read) */
#define MB_OFF_TR_UI         0x5BA /* u8   Lua: next step (TR_*); the code sets it to 0 when it takes it */
#define MB_OFF_TR_WAIT       0x5BB /* u8   the code: the step in progress whose answer is pending */
#define MB_OFF_TR_SEQ        0x5BC /* u8   the code: steps finished (+1 each) */
#define MB_OFF_TR_CANCEL     0x5BD /* u8   the code: B pressed while waiting with TR_CAN_B (Lua clears it) */
#define MB_OFF_TR_CAN_B      0x5BE /* u8   Lua: B cancels the wait */
#define MB_OFF_TR_ARG        0x5BF /* u8   menu: options; scene: party slot; take/store: box (TR_IN_PARTY = party) */
#define MB_OFF_TR_ANS        0x5C0 /* u16  the code: answer of the last finished step */
#define MB_OFF_TR_ITEM       0x5C2 /* u16  Lua: item of check/add/remove */
#define MB_OFF_TR_POS        0x5C4 /* u8   take/store: party slot or box position */
/* joint save. Never cleared on reinstall. */
#define MB_OFF_SV_PAIRED     0x5C5 /* u8   Lua: 1 = paired: the start menu's save waits for the partner's game (save_message) */
#define MB_OFF_SV_STATE      0x5C6 /* u8   SV_*: the code asks (1); Lua answers go (2) or cancel (3); the code sets 0 when done */
/* MB_CODE_*: a byte only the code uses. Lua never reads it, so it is not a field of the layout (MB_OFF_*, lib/mailbox.lua) */
#define MB_CODE_EXP_SET      0x5C7 /* u8   party slots (bits) that share the fainted opponent's EXP (exp_share "party") */
#define MB_OFF_TR_TEXT       0x5C8 /* TR_TEXT_BYTES: message, or the menu labels one after another (game charset, EOS) */
/* Shared one-time scenes ("Shared scenes start in both games"). Never cleared on reinstall. */
#define MB_OFF_SCENE_PTR     0x648 /* u32  the code: start address of the last one-time story script that started here */
#define MB_OFF_SCENE_SEQ     0x64C /* u32  the code: +1 each time one starts (Lua compares it with the last value it saw) */
#define MB_OFF_SCENE_GO      0x650 /* u32  Lua: the script CMD_SCENE starts (the partner's scene) */
/* Story lock-step: while together with a connected partner no story script starts in one game
 * alone. The code cancels a story start that is not its own CMD_SCENE (BLOCKED_KIND 4) and Lua agrees a joint start. */
#define MB_OFF_LOCKSTEP      0x654 /* u8   Lua: 1 = lock-step on (together, partner connected) */
#define MB_OFF_STORY_N       0x655 /* u8   Lua: entries in STORY_LIST */
/* Pair battle entry. Lua sets it before every CMD_PAIR_BATTLE: 1 = the partner's game leaves the parade of both parties
 * out too (its "ps" says np). Emerald only: FireRed never parades. */
#define MB_OFF_PB_NOSHOW     0x656 /* u8 */
#define MB_OFF_STORY_LIST    0x658 /* STORY_MAX x u32: Lua: the current map's story scripts (start addresses) */
#define STORY_MAX            32
#define MB_OFF_UI_SCRIPT     0x6D8 /* 8 bytes: Lua: the per-player step's stand-in (waitstate; goto) */
#define MB_OFF_FOLLOW        0x6E0 /* FOLLOW_BYTES: Lua: the follower's walk to the partner's warp and the warp itself */
#define FOLLOW_BYTES         0x40
/* of the settings: Lua writes them every frame from the rules in force; 0 = the
 * original game. Never cleared on reinstall. */
#define MB_OFF_XP_A          0x720 /* u16  Lua: EXP percent of slots 0-2 (this game alone: all of them); 0 = 100 */
#define MB_OFF_XP_B          0x722 /* u16  Lua: EXP percent of slots 3-5 */
#define MB_OFF_CAP           0x724 /* u8   Lua: level cap (0 = none) */
#define MB_OFF_CAP_FX        0x725 /* u8   Lua: CAP_FX_*: what reaching it does */
#define MB_OFF_SHINY         0x726 /* u8   Lua: extra shiny rolls of a wild Pokemon (0 = 1/8192) */
#define MB_OFF_XFLAGS        0x727 /* u8   Lua: XF_* */
#define CAP_FX_HALF          0     /* EXP x0.5 at or over the cap */
#define CAP_FX_QUARTER       1     /* x0.25 */
#define CAP_FX_HARD          2     /* no EXP past the cap's level */
#define XF_NO_TRADED         1     /* no x1.5 for a traded Pokemon */
#define XF_HM_BAG            2     /* an HM in the bag counts as known in the field */
#define XF_NO_CATCH          4     /* Poke Balls refused in this wild battle */
#define XF_TRIO              16    /* a trio pick battle with a reserve */
#define XF_RC                32    /* the reserve is there and answers for a beaten fighter (reserve_ctrl); off = the fighter commands */
#define XF_SHARE_B           8     /* Radical Red: the pair battle partner's Exp. Share is on (patches/games/frlg.c share_flag, share_mon) */
#define XF_LENT              64    /* the pair battle partner's build knows pool_mine's lent rule (patches/coop_pair_battle.h) */
/* NPC sync. Inert until Lua writes a ring entry or a busy entry. */
#define MB_OFF_NPC_HEAD      0x728 /* u8   Lua: next free ring slot (index modulo NPC_RING) */
#define MB_OFF_NPC_TAIL      0x729 /* u8   stub: oldest entry not yet applied */
#define MB_OFF_NPC_REFUSED   0x72A /* u8   stub: local id of the last busy NPC a talk was refused on; Lua clears it */
#define MB_OFF_NPC_REFUSED_N 0x72B /* u8   stub: counts refusals (a repeated one on the same NPC still shows) */
#define MB_OFF_NPC_MAP       0x72C /* u8   Lua: mapNum the ring and the busy list refer to */
#define MB_OFF_NPC_GROUP     0x72D /* u8   Lua: mapGroup of the same */
#define MB_OFF_NPC_FLUSH     0x72E /* u8   Lua: 1 = drop every pending ring entry; the stub clears it */
#define MB_OFF_NPC_APPLIED   0x730 /* u16  stub: entries applied */
#define MB_OFF_NPC_DROPPED   0x732 /* u16  stub: entries dropped (no such object, unknown kind) */
#define MB_OFF_NPC_HELD      0x734 /* u16  stub: times a step was held back for the player's tile */
#define MB_OFF_NPC_RING      0x738 /* NPC_RING x NPC_BYTES: kind, local id, arg, flags, s16 x, s16 y */
#define MB_OFF_NPC_BUSY      0x778 /* NPC_BUSY_MAX x NPC_BUSY_BYTES: local id (0 = free), facing 1-4, 2 spare */
/* Service replay: the partner uses the nurse, and this game plays the same heal effect and holds the player meanwhile. Inert
 * (all zero) until Lua writes SVC_REQ. patches/games/frlg.c svc_tick; the Pokemon Center heal only (GAME_SERVICES). The fields sit in
 * bytes the layout left free (MB_SIZE does not grow: the closed build's IWRAM home was only watched for 0x788 bytes). */
#define MB_OFF_SVC_REQ       0x72F /* u8   Lua: SVC_KIND | n << 2 (n = balls to show, 0 = this game's own); the stub clears it when it starts */
#define MB_OFF_SVC_HOLD      0x736 /* u8   Lua: frames the controls stay held; the stub zeroes the keys and counts it down (never stuck) */
#define MB_OFF_SVC_STATE     0x737 /* u8   stub: 1 while the replayed effect's task exists */
#define MB_OFF_SVC_DX        0x786 /* s8   Lua: tiles the effect moves right of where the talker sees it (their column - this player's); spare byte of busy entry 3 */
#define MB_OFF_SVC_DY        0x787 /* s8   Lua: the same, down */
#define SVC_HEAL             1     /* FldEff_PokecenterHeal, shifted by SVC_DX/DY tiles */
#define SVC_ABORT            2     /* the replay was cut short (map change, disconnect): the BGM goes on if a fanfare stopped it */
#define MB_SIZE              0x788
#define NPC_RING             8     /* power of 2; the indices are u8 and used modulo NPC_RING */
#define NPC_BYTES            8
#define NPC_BUSY_MAX         4
#define NPC_BUSY_BYTES       4
#define NPC_STEP             1     /* arg = movement action (walk or run); flags = facing 1-4 of the step */
#define NPC_PLACE            2     /* x, y; arg = facing 1-4 afterwards (0 = keep) */
#define NPC_FACE             3     /* arg = facing 1-4 */
#define NPC_TYPE             4     /* arg = movement type (SetTrainerMovementType) */
#define NPC_DONE             0x80  /* flags bit: applied, waiting only for the entries before it */
#define TR_TEXT_BYTES        0x80
#define TR_SAY          1  /* message + A */
#define TR_SHOW         2  /* message, no wait (it stays while the next step waits) */
#define TR_ASK          3  /* message + yes/no: 1 yes, 0 no, 127 B */
#define TR_MENU         4  /* our menu with TR_ARG labels: index, 127 B */
#define TR_PARTY_MENU   5  /* native choose-a-Pokemon screen: slot, 0xFF none */
#define TR_BAG          6  /* native bag (Quiz Lady mode): item, 0 none */
#define TR_SCENE        7  /* native in-game trade: party slot TR_ARG for WILD_A, with trade evolution */
#define TR_CHECK        8  /* room: TR_ROOM_* bits for the item TR_ITEM (0 = no item) */
#define TR_STORE        9  /* WILD_A as received (friendship 70, Pokedex) to the party or the PC: 0 party, 1 PC, 2 no room;
                              where it went in TR_ARG/TR_POS */
#define TR_TAKE         10 /* removes the Pokemon at TR_ARG/TR_POS (party: compacted) */
#define TR_ADD_ITEM     11 /* one TR_ITEM to the bag: 1 ok, 0 no room */
#define TR_REMOVE_ITEM  12 /* one TR_ITEM from the bag: 1 ok, 0 none */
#define TR_END          13 /* releaseall; end */
#define TR_SAVE         14 /* the native save (SAVE_NORMAL, or the overwrite of a different file) with its sound: 1 ok */
#define TR_RESET        15 /* the native soft reset (DoSoftReset): back to the title screen, the save loads with CONTINUE */
#define TR_IN_PARTY     0xFF
#define TR_ROOM_PARTY   1
#define TR_ROOM_PC      2
#define TR_ROOM_BAG     4
#define TR_IMPORTANT    8
#define SV_IDLE         0
#define SV_ASK          1
#define SV_GO           2
#define SV_CANCEL       3
#define GIFT_RING            8    /* power of 2; the indices are u8 and used modulo GIFT_RING */
#define GIFT_BYTES           8
#define GIFT_ADD             1    /* additem */
#define GIFT_REMOVE          2    /* removeitem */
#define GIFT_MON             3    /* givemon */
#define GIFT_EGG             4    /* giveegg */
#define GIFT_CUSTOM          5    /* a hack's own give command with every field chosen (this build givecustommon): GIFT_CUSTOM_SLOTS consecutive
                                   * ring entries; the first holds { u16 species, u16 held item, GIFT_CUSTOM, level, ball, nature }, the other
                                   * three 22 payload bytes: ability, shiny, six EVs, six IVs, four moves (u16 each) */
#define GIFT_CUSTOM_SLOTS    4
#define MB_CLEAR_ON_REINSTALL 0x30
#define VL_RING              32   /* power of 2; the indices are u8 and used modulo VL_RING */
#define VL_CMD_BYTES         16

#define CMD_NONE   0
#define CMD_SPAWN  1 /* gfx, x, y, arg=direction, elev  -> cmd_obj */
#define CMD_WALK   2 /* obj, arg=movement action */
#define CMD_WARP   3 /* obj, x, y */
#define CMD_FACE   4 /* obj, arg=direction */
#define CMD_REMOVE 5 /* obj */
#define CMD_PAIR_BATTLE 6 /* pb_opp_a, pb_opp_b, vl_id: starts the pair battle in this game */
#define CMD_TRAINER_BATTLE 7 /* the original trainer battle that was requested (PB_REQ) */
#define CMD_CHOOSE_HALF 8 /* native choose-3 screen (gSelectedOrderFromParty) and back to the world with control locked */
#define CMD_HEAL_PARTY  9 /* HealPlayerParty (after losing a pair battle); arg = 1: also the item sound (convenience heal) */
#define CMD_PAIR_RELEASE 10 /* battle cancelled before starting: ends the waiting script and hands control back */
#define CMD_WILD_BATTLE 11 /* the original wild battle of the pending encounter (WB_REQ), 1 against 1 */
#define CMD_GIVE_MON    12 /* WILD_A as is (CopyMon, without touching the original trainer): to the party or, if full, to the box (CopyMonToPC).
                         * CMD_RESULT = MON_GIVEN_TO_* */
#define CMD_EVOLVE      13 /* arg = slot: native evolution scene if it is due (can be cancelled with B); CMD_RESULT 1 = does not evolve */
#define CMD_PICKUP      14 /* Pickup (Cmd_pickup) on this game's party, after winning a pair battle */
#define CMD_GIFT        15 /* arg = GIFT_*, x = item or species, y = held item (Pokémon) or another that also counts as "already
                              has it" (bikes; 0 = none), obj = count or level, gfx = 1: the item only if they lack it.
                              CMD_RESULT: items 0 given, 1 does not fit or they lacked it, 2 already had it; Pokémon MON_GIVEN_TO_PARTY/PC,
                              MON_CANT_GIVE */
#define CMD_REMOVE_OBJ  16 /* obj = localId, x = mapNum, y = mapGroup: RemoveObjectEventByLocalIdAndMap (the ground object the
                              partner already picked up) */
#define CMD_TRADE_OPEN  17 /* starts our trade script in this game (the partner's request) */
/* 18 was CMD_STARTER (Birch's bag for Player 2 after Player 1): the bag is a shared scene now, the number stays free */
#define CMD_BLOB        18 /* the surf blob under a ghost (the game's FldEff_SurfBlob): arg 1 = make one for object obj on its tile x, y
                              (CMD_OBJ out = the sprite id); arg 0 = destroy sprite obj. Only where the ROM's data name the effect */
#define CMD_ICON        22 /* the busy icon over a ghost (the game's question-mark effect, kept by the stub): arg 1 = make a question mark, arg 2 = an exclamation mark (a battle), for ghost object obj;
                              arg 3 = an exclamation mark over ANY object slot obj, gone after 40 frames (a trainer that spotted the partner)
                              (CMD_OBJ out = the sprite id); arg 0 = destroy sprite obj. Only where the ROM's data name the effect */
#define CMD_DUST        23 /* the dust of a pushed boulder in the partner's game (the game's FldEff_Dust): x, y = the boulder's map tile
                              (without the map offset). Needs no object and starts no script. Only where the ROM's data name the effect */
#define CMD_DOOR        24 /* the door a ghost walked into (the game's FieldAnimateDoorOpen / FieldAnimateDoorClose): x, y = the map tile (without
                              the map offset); arg low nibble 1 = open, 2 = close, high nibble = the ghost's facing (an open that finds no door
                              there tries the tile ahead). CMD_RESULT 0 = animated on x, y, 2 = on the tile ahead, 1 = no door. Needs no object
                              and starts no script. Only where the ROM's data name both functions */
#define CMD_CROWN       25 /* the Final Duel's crown over an object (made from the game's icon of item gfx (Lua draws our crown on it), followed by the stub): arg 1 = make it
                              over object slot obj, moved x, y pixels from the object's sprite (CMD_OBJ out = the sprite id); refused
                              (CMD_RESULT 1) during a fade, or when it would take the last free sprite palette; arg 0 = destroy sprite
                              obj and free its tiles and palette. Only where the ROM's data name the item icon function */
#define CMD_SET_GENDER  19 /* arg = gender: Player 2 becomes Player 1's character (the avatar changes if on foot) */
#define CMD_PC          20 /* arg = 0 Pokémon storage, 1 item storage: the native PC screens from anywhere; CMD_RESULT 1 = busy */
#define CMD_SCENE       21 /* the partner's one-time scene (SCENE_GO) in this game, as the field starts one: controls locked and
                              ScriptContext_SetupScript. CMD_RESULT 1 = busy (controls locked or a script running) */

#define LM_LEARN   1 /* yesnoboxlearnmove: delete a move? and which */
#define LM_STOP    2 /* yesnoboxstoplearningmove: stop learning it? */
#define LM_BOX     3 /* drawlvlupbox: box with the new stats */
#define LM_DEX     4 /* trysetcaughtmondexflags: "caught" in the thrower's Pokédex (0 = new, 1 = already there) */
#define LM_DEXINFO 5 /* displaydexinfo: the Pokédex page */
#define LM_NICK    6 /* trygivecaughtmonnick: nickname? (0 = continues with the box message, 1 = skips) */
#define LM_NONE    0xFF

#define PARTNER_LOCAL_ID 0xF1u /* localId of the partner's object (no NPC uses it) */
#define GHOST2_LOCAL_ID  0xF2u /* localId of the second ghost, in a room for three; no NPC uses it either */
#define FOLLOWER_LOCAL_ID 0xF3u
#define FOLLOWER2_LOCAL_ID 0xF0u /* RR-trio: a trio's second ghost's following Pokemon (no replay queue, no talk either) */
#define IS_GHOST(lid)    (((lid) & 0xFCu) == 0xF0u) /* 0xF0, 0xF1, 0xF2 or 0xF3: one mask and compare */
/* A ghost id (IS_GHOST already true) that is a follower: 0xF0 or 0xF3, the low two bits equal (0xF1 and 0xF2 have them unequal).
 * One add and test, so the stub stays the size it was with the single 0xF3 compare (LeafGreen English's stub is near its room). */
#define IS_FOLLOWER(lid) (((((lid) + 1u) & 2u)) == 0u)

/* Binary header, at its first position (read by the Lua loader). After the 4 fixed fields come
 * the hook entries in this order (STUB_HOOKS in lua/lib/mailbox.lua). */
#define STUB_MAGIC   0x54535043u /* "CPST" */
#define STUB_VERSION 30u
#define STUB_HOOK_COUNT 58u

#endif
