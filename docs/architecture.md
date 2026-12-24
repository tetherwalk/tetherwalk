# Architecture

Tetherwalk lets two players (three as an experiment) play one Game Boy Advance story together, each on their own device. It is made of
four cooperating parts in four languages. This page shows how they fit, how a co-op session flows, where things live and how the mod
changes a game without touching the ROM file.

## Overview

```mermaid
flowchart LR
  subgraph deviceA["Device A (host)"]
    direction TB
    portalA["Godot 4 portal<br/>(portal/project, GDScript)"]
    subgraph coreA["MgbaCore GDExtension (portal/src, C++)"]
      mgbaA["mGBA 0.10.5 + Lua 5.4"]
      luaA["Lua mod<br/>(lua/coop_main.lua, lua/lib)"]
      stubA["Thumb patch<br/>(patches/, C)"]
      mgbaA --- luaA
      luaA <-->|"mailbox in EWRAM"| stubA
    end
    portalA --- coreA
    relayA["Local relay<br/>(portal/project/relay.gd)"]
    portalA --- relayA
  end
  subgraph deviceB["Device B (guest)"]
    direction TB
    portalB["Godot 4 portal"]
    coreB["MgbaCore + Lua mod + Thumb patch"]
    portalB --- coreB
  end
  nodeRelay["Node room relay<br/>(server/, online server)"]
  phone["Phone as a pad<br/>(browser page)"]
  obs["OBS view / streamer panel<br/>(browser source)"]

  coreA <-->|"JSON lines over TCP"| relayA
  coreB <-->|"JSON lines over TCP"| relayA
  coreB -.->|"same protocol"| nodeRelay
  phone -->|"WebSocket, private LAN"| portalA
  portalA -->|"HTTP feed on 127.0.0.1"| obs
```

| Part | Where | Language | Job |
|---|---|---|---|
| Lua mod | `lua/` | Lua 5.4 | Runs inside mGBA's scripting engine. Holds the co-op rules and the network client. Installs the patch, reads and writes game memory, and keeps the two games in step. |
| Thumb patch | `patches/` | C (ARM Thumb) | Small functions that run inside the game itself, once per frame, for what the Lua side cannot do in time: hold back one-time scenes while the partner is away, draw the partner, and so on. It talks to Lua through a mailbox in RAM. |
| Portal | `portal/` | GDScript, C++ | The Godot 4 app (Android, Windows and Linux). A GDExtension (`portal/src/mgba_core.cpp`) embeds mGBA with its Lua scripting; the app adds menus, pairing, saves, video, audio, voice chat, the phone pad server and the OBS feed. |
| Relay | `server/` and `portal/project/relay.gd` | Node.js, GDScript | Passes messages between the players of a room. It keeps no accounts; besides the open rooms it holds only short-lived per-address counters against abuse. |

The relay exists twice with one protocol ([protocol.md](protocol.md)). `server/server.mjs` is the standalone Node server. `relay.gd` is
a port of it that runs inside the portal, so the device that creates a Local game is its own relay and needs no Node. Both pass the
same tests (`server/*.test.mjs`).

## Data flow of a co-op session

```mermaid
sequenceDiagram
  participant A as Player A: portal and game
  participant R as Room relay
  participant B as Player B: portal and game

  A->>R: create a room
  R-->>A: room code (4 characters)
  B->>R: join with the code
  R-->>A: partner joined
  Note over A,B: each side loads its own ROM, installs the patch in memory and starts the Lua mod
  loop every frame
    A->>A: Lua reads the game state and the patch's mailbox
    A->>R: position, story flags, battle and item events
    R->>B: the same messages, unchanged
    B->>B: Lua applies them: draws the partner, sets flags, starts the same scene
  end
  Note over A,B: the same flow runs in the other direction at the same time
```

1. **Pairing.** The host's portal creates a room on a relay (its own, or the Node server) and shows a code and a QR. The guest joins with it. A room holds at most two players (three in a trio room). The room code is the only key.
2. **Install.** On each device the portal opens the ROM read-only in mGBA, starts the Lua mod, and the mod installs the patch into the emulator's in-memory copy of the ROM (see below).
3. **Frame loop.** Each frame the patch writes what it saw into the mailbox (for example a one-time scene that is about to start) and Lua reads it, together with the game's own memory, such as position, story flags and party. Lua sends the changes to the partner as one JSON object per line.
4. **Apply.** The partner's Lua applies the message to its own game: it shows the partner on the map, sets the matching story flags, starts the same scene or forwards a battle choice. Rules (challenge modes, leash, Soul Link and so on) are checked on this layer.
5. **Saves.** Each player keeps their own battery save. A shared checkpoint is kept so a pair can resume together.
6. **Side channels.** A phone's browser can act as a pad over a WebSocket on the private network. A read-only HTTP feed on `127.0.0.1` serves the OBS view. Voice chat is encoded with Opus and encrypted by the portal.

The wire format, framing, room rules and error codes are specified in [protocol.md](protocol.md). The local OBS feed is in [feed-api.md](feed-api.md).

## Folder map

| Folder | What is in it |
|---|---|
| `lua/` | The mod. `coop_main.lua` is the entry point mGBA loads; `lib/` holds the modules (co-op client, mailbox, loader, rules, saves, trading, achievements and so on); `data/` holds per-ROM data; `test/` holds the Lua unit tests, which run without a ROM. |
| `portal/` | The Godot 4 app. `project/` is the GDScript project; `src/` is the C++ GDExtension that embeds mGBA; `android/` is the hotspot plugin; `build.sh` and `export.sh` build it; `licenses/` and `NOTICE.txt` carry third-party licences. |
| `patches/` | The C code compiled to Thumb. `coop.c` is the common code, `games/` holds one file per game family, `mailbox.h` defines the RAM mailbox layout, `coop.ld` the link layout, `build.sh` builds and writes each ROM's `stub.lua`. |
| `server/` | The Node room relay (`server.mjs`, `index.mjs`), its Dockerfile and its protocol, contract and hardening tests. |
| `harness/` | The automated bench: a small C host that embeds mGBA without a window (`host/coophost.c`), a Node driver, scenarios and probes that play whole co-op sessions headlessly. |
| `tools/` | Build-time generators (symbol tables, story data, per-ROM tables), and guards that check the code against rules. |
| `docs/` | The documentation: summary, player's guide, settings, testing, stability, decisions, protocol and this page. |

Tests run at three levels: Lua unit tests (`lua/test/`), Node tests for the relay and the tools (`node --test`), and the headless bench
that plays co-op sessions through a real emulator. The bench and the Godot checks need ROMs you provide yourself. See [testing.md](testing.md).

## Supported ROM codes

Each supported dump has a record in `lua/data/roms.lua`, identified by the game code in the ROM header, its revision, its CRC32 and its
SHA-1. The record's `id` is the lower-case game code, with a revision digit when revision 1 exists, and it names the data folder
under `lua/data/` that holds that ROM's own symbols, tables and patch. Emerald (English) keeps its data directly in `lua/data/`.

| Id | Game code | Rev | Game | Language |
|---|---|---|---|---|
| `bpee` | BPEE | 0 | Emerald | English |
| `bpes` | BPES | 0 | Emerald | Spanish |
| `bpef` | BPEF | 0 | Emerald | French |
| `bped` | BPED | 0 | Emerald | German |
| `bpei` | BPEI | 0 | Emerald | Italian |
| `bpre` | BPRE | 0 | FireRed | English |
| `bpre1` | BPRE | 1 | FireRed | English |
| `bprs` | BPRS | 0 | FireRed | Spanish |
| `bprf` | BPRF | 0 | FireRed | French |
| `bprd` | BPRD | 0 | FireRed | German |
| `bpri` | BPRI | 0 | FireRed | Italian |
| `bpge` | BPGE | 0 | LeafGreen | English |
| `bpge1` | BPGE | 1 | LeafGreen | English |
| `bpgs` | BPGS | 0 | LeafGreen | Spanish |
| `bpgf` | BPGF | 0 | LeafGreen | French |
| `bpgd` | BPGD | 0 | LeafGreen | German |
| `bpgi` | BPGI | 0 | LeafGreen | Italian |
| `rr41` | BPRE | 0 | Radical Red 4.1 (ROM hack of FireRed) | English |

The last letter of the code is the language: E English, S Spanish, F French, D German, I Italian. Radical Red keeps FireRed's header
code, so the record is told apart by its CRC32 and SHA-1. The messages the mod prints come from `lua/data/text/<lang>.lua`; a language
without a file falls back to English. Which games carry which label is in [stability.md](stability.md).

## How runtime patching works

The `.gba` file on disk is never written. The mod works on the emulator's in-memory copy of the ROM:

1. **Select.** `lib/romselect.lua` matches the loaded ROM against `lua/data/roms.lua` (CRC32, game code and revision byte) and routes every `require("data.X")` to that ROM's own folder. An unknown ROM is refused.
2. **Build the patch ahead of time.** `patches/build.sh` compiles the C code to Thumb once per ROM against that ROM's symbol addresses, and writes the result into `lua/data/<id>/stub.lua` as a hexadecimal string. The stub header carries the ROM's game code, and the loader refuses a stub built for another ROM.
3. **Check the original bytes.** `lib/loader.lua` reads every site it is about to change and compares it with the bytes in `lua/data/<id>/expected.lua`. If any site does not match, nothing is written.
4. **Write into memory.** Through mGBA's memory bus the loader writes the stub into an unused area of the ROM image at a fixed address, the few hook instructions that call it, and a pointer in the game's main callback (`gMain.callback1`) so the stub runs every frame.
5. **Talk through a mailbox.** Lua and the stub exchange commands and events through a block of free RAM whose layout is defined once in `patches/mailbox.h` and mirrored in `lib/mailbox.lua`; a unit test checks that the two agree.
6. **Leave the file alone.** The portal opens the ROM read-only; only the battery save goes to a path the app gives. A checkpoint load rewrites the in-memory part again. Nothing the mod does reaches the original file.

Where a ROM hack ships bytes that crash the game, a per-ROM `romfix.lua` repairs them the same way: in memory, over the expected original bytes only.

Every ROM address comes from the per-ROM data in `lua/data/<id>/`, generated by `tools/port-syms.mjs`, never from a literal in the shared code.
This is what lets one mod serve many ROMs: supporting another dump is mostly generating its tables and building its stub.
