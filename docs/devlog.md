# Development log

How Tetherwalk got to its first public alpha, by milestone. The public repository starts as one commit, so this page stands in for the
history. For the list of what exists see the [changelog](../CHANGELOG.md); for why the main choices were made see [design decisions](design-decisions/README.md).

## October 2026

### 1. A prototype of Emerald pair mode
The first goal was the smallest thing that proves two games can share one story. A Lua script inside mGBA reads and writes game memory, and
a few Thumb functions run inside the game once per frame for what Lua cannot do in time. The two sides talk through a mailbox in free RAM.
The hard part was keeping the layout of that mailbox identical on both sides: it is defined once in a C header and mirrored in Lua, with a unit
test that fails when they differ. The ROM file is never written; everything is applied to the in-memory copy ([decision](design-decisions/001-runtime-patch-and-mailbox.md)).

### 2. Wild encounters, starters and the rival
Wild battles, the choice of starters and the rival fights were made co-op by reusing the engine's own functions instead of inventing mechanics.
The guiding rule was that a co-op adaptation must not feel like pressure on the player, so anything that changes a mechanic is a setting with the vanilla behaviour as default.

### 3. Pair battles over a virtual cable
The game already has a battle of two humans against two trainers: the link multi battle of the game's battle facility. It handles slot splitting, controllers and
turn selection; it lacks a cable and a way to start from a trainer on the map. The mod replaces the serial link with a queue in the mailbox that Lua fills
from the network, and adds what that mode does not do: opponents, prize money, defeated flags and the script that runs afterwards ([decision](design-decisions/004-virtual-cable-pair-battles.md)).

### 4. Checkpoints, the intro and NPCs in lock-step
Device tests showed that a disconnect before the first in-game save left one player ahead and the other at New Game. The answer is a joint checkpoint: both games take
an emulator save state at the same moment under the same id, and a rejoin loads the newest one both have. The same round put every screen before the game (copyright, title,
menu, the truck) in lock-step, so the first A press reaches both games. NPC positions and conversations followed, with movement types classified so that only the ones that can be synced are.

### 5. The portal and the first relay
A Godot 4 app embedding mGBA through a native extension replaced running the emulator by hand and added pairing, saves, video and audio on Android and desktop. A small Node relay
passed messages between the two players of a room. Later the relay was ported into the app itself so a Local game needs no server ([decision](design-decisions/003-two-relays-one-test-suite.md)).

### 6. FireRed and LeafGreen
Supporting a second game family was the test of the architecture. Emerald addresses had to leave the shared code: a generator derives symbols, flags and tables per ROM,
a patch is built for each, and the loader checks the original bytes at every site before writing. After this a new ROM is mostly data ([decision](design-decisions/002-one-mod-generated-rom-data.md)).

## November 2026

### 7. Difficulty, achievements, randomizer, streaming
The product grew its optional layer: difficulty levels, achievements, a randomizer, speed settings and an OBS view fed by a local HTTP feed. Each stays behind a setting.

### 8. More games and languages
Radical Red 4.1 joined as a ROM hack the player patches themselves; the few bytes in it that crash the game are repaired in memory, and only over the expected original bytes.
Spanish, French, German and Italian games were added by generating their data rather than writing new code, with machine-translated texts marked as such in the app.

### 9. Three players and the phone controller
Three-player rooms, a phone used as a controller through its browser and a one-window view were built as experiments. The relay contract gained a version for trio rooms,
and the protocol stayed compatible through an explicit version field.

### 10. Playing whole games as a test
The most valuable test turned out to be an emulator bench that plays story scripts in co-op through the relay and chains the key battles up to the credits (not every story interaction, and not as a continuous walk).
It found real bugs. A local-network join failed on home routers because the app pre-filled the router's address as the host; that is right only on a phone's own hotspot,
so the host now shows its own address for the guest to use. Flaky runs were treated as defects with a root cause, not retried until green.

## December 2026

### 11. Relay hardening and chaos tests
Before any public server, the Node relay gained limits per address, a message rate limit, caps on every queue it holds for a peer that may never read, and idle-room cleanup. Chaos
tests inject disconnects and random input. One lock came from a partner leaving a pair battle: its heartbeat lost its session id, our side was still waiting for cable commands,
and the old stuck check never fired because the partner was still connected. Counting session-less heartbeats while in battle now ends it after the same ten seconds.

### 12. Save safety and a clean exit
Automatic save backups and loss notices were added so that a failed join or a crash does not silently cost progress. A shutdown crash with a phone attached was traced to the app
unloading the emulator core while its tick still ran and handed a null image to the screen and the phone stream; the tick now stops with the core.

### 13. One commit, honest labels
The public repository is cut from an allow-list by a reproducible export that scans for private paths, secrets and internal wording ([decision](design-decisions/005-one-commit-public-history.md)).
Every feature carries a Beta or Experimental label that states the evidence, and nothing is called Stable until real pairs finish a game on real devices.
