# Changelog

All notable changes to Tetherwalk are listed here, in the style of [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The first public repository is published as a single commit, so this file and the [development log](docs/devlog.md) tell the history that
commit does not carry. The reasoning behind the main technical choices is in [design decisions](docs/design-decisions/README.md).

## [0.1.0-alpha.1] - Unreleased

The first public alpha. Every feature carries a stability label (Beta, Experimental or Not offered); nothing is labelled Stable yet.
See [stability](docs/stability.md) and the [release notes](RELEASE-alpha.md).

### Co-op core
- Two players play one Game Boy Advance story together, each on their own device, with the games kept in step by a Lua mod running inside mGBA.
- Story lock-step: scenes, doors, cutscenes and the intro play in both games at once; a player who arrives early waits for the partner.
- Pair battles: trainer battles are fought by both players against the opposing side, built on the game's own link multi battle through a virtual cable.
- Wild encounters, shared starters, trades and gifts between the two players, and NPC position and talk sync.
- Challenge rules (Soul Link, leash), difficulty levels including the experimental Extreme+, a randomizer, solo games and save slots.
- Joint checkpoints and automatic save backups, so a disconnect or a crash does not leave one player ahead of the other.
- Watching the partner's battle in a read-only panel, and three-player rooms (experimental).

### Games
- Pokémon Emerald, FireRed and LeafGreen in English, Spanish, French, German and Italian, plus FireRed and LeafGreen revision 1 in English, and Radical Red 4.1 (a ROM hack of FireRed that the player patches). The exact labels are in the [README](README.md#supported-games).
- One mod for every ROM: addresses, tables and the patch come from generated per-ROM data, and an unknown or altered ROM is refused.
- The ROM file on disk is never modified; every change is applied in memory while the game runs.

### Portal app
- A Godot 4 app for Android, Windows and Linux that embeds mGBA, with pairing by room code or QR, saves, video, audio and settings.
- Local game: the device that creates the room is its own relay, so no server is needed.
- Phone as a controller from its browser, game controllers, a one-window view, achievements and a partner indicator (all experimental).

### Networking
- A line-based JSON protocol over TCP with versioned rooms, reliable deliveries and reconnection, documented in [protocol](docs/protocol.md).
- Two relay implementations that follow one protocol and pass one test suite: a standalone Node server and the in-app relay.
- Relay hardening for a public server: limits per address, rate limits, bounded queues and idle-room cleanup. Online play itself is not offered yet.

### Streaming and voice
- An OBS view and streamer panel fed by a local HTTP feed (see [feed-api](docs/feed-api.md)).
- Voice chat between the two players, local network only (experimental).

### Tooling and tests
- Generators that derive per-ROM symbol, flag and NPC tables, and a check that the shared code holds no literal ROM address.
- Lua, Node, Godot and emulator test suites, including full co-op story runs played through the relay (see [testing](docs/testing.md)).
- A reproducible export that cuts the public tree from an allow-list and scans it before every release.

## Before the public repository

### October 2026
- First prototype of the Emerald pair mode: a Lua mod, a Thumb patch and a memory mailbox between them.
- Wild encounters, shared starters, the rival and the final duel in co-op.
- Pair battles over a virtual cable; joint checkpoints; the intro and NPCs in lock-step.
- First Godot portal and Android build; the Node relay.
- Port to FireRed and LeafGreen, and the per-ROM data pipeline that made one mod serve every ROM.

### November 2026
- Difficulty levels, achievements, a randomizer and the OBS view.
- Radical Red support; Spanish, French, German and Italian games.
- Three-player rooms, the phone controller and the one-window view.
- A story-sweep test bench that plays whole games in co-op, and test hardening against flaky runs.
- Honest stability labels and a public documentation set.

### December 2026
- Watching the partner's battle, save-loss notices and automatic save backups.
- Relay limits and memory bounds, chaos tests, and fixes for pair-battle locks.
- The export pipeline and the first public alpha candidate.
