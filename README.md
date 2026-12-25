<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg">
  <img src="docs/assets/logo-light.svg" alt="Tetherwalk" width="200">
</picture>

# Tetherwalk

### Two players. Two games. One story, played together.

A free, open-source co-op mod for Game Boy Advance adventures, built on mGBA, an open-source Game Boy Advance core.

**It is the original story, played together. Every rule and challenge is an option, and challenges start off:** nobody has to play a Nuzlocke or a Soul Link.

[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue?style=flat-square)](LICENSE)
[![Status: alpha](https://img.shields.io/badge/status-alpha-orange?style=flat-square)](docs/stability.md)
[![CI](https://img.shields.io/github/actions/workflow/status/tetherwalk/tetherwalk/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/tetherwalk/tetherwalk/actions/workflows/ci.yml)
[![Built with Godot 4](https://img.shields.io/badge/built%20with-Godot%204-478cbf?style=flat-square&logo=godotengine&logoColor=white)](https://godotengine.org)

[**Website**](https://tetherwalk.com) · [**Download**](https://github.com/tetherwalk/tetherwalk/releases) · [**Quick start**](#quick-start) · [**Docs**](docs/README.md) · [**X**](https://x.com/tetherwalk) · [**Discussions**](https://github.com/tetherwalk/tetherwalk/discussions)

</div>

> [!IMPORTANT]
> **Tetherwalk is in alpha.** Every feature is labelled by how well it is proven, and nothing is labelled Stable yet. No person has
> finished a full co-op game with it. Online play is **not offered yet**: the two devices connect on your own network.

## What it is

- **Real co-op through the story.** Two players play the same adventure together, each on their own device and with their own game: neither of them watches the other play.
- **Faithful to the original games.** The aim is to stay as close as possible to what makes the games what they are. What would spoil that is put to the community.
- **Your own ROM, untouched.** You bring a ROM dumped from a cartridge you own. Nothing of the games is shipped, and the ROM file is never modified: the mod is applied in memory while the game runs.

## What you can choose

With nothing changed you get the original story, together. Co-op needs a few choices of its own (for example, pair battles give some extra EXP so that you level like a solo player), and you can change those too.

- **Who plays:** two players together, or one alone in a game of their own. Three players is experimental.
- **Story:** advance it together (the default), or let each player follow their own.
- **Challenges** (all off at the start): Nuzlocke, Hardcore Nuzlocke, Soul Link, Monolocke, Randomlocke, lives, IronMON and more, as ready-made profiles or one rule at a time.
- **Difficulty:** the original to begin with. Trainers can be made easier or harder, up to Extreme, and you can add a level cap.
- **Comforts** (all off at the start): running indoors, faster text, reusable TMs, Repel renewal, healing or the PC from anywhere and others.

Every option is described in [settings](docs/settings.md). Some do not exist in every game, and the app leaves those out.

## The portal

<p align="center">
  <img src="docs/assets/demo-pairing.gif" alt="Two devices pairing in the Tetherwalk portal" width="800">
</p>
<p align="center">
  <img src="docs/assets/demo-story.gif" alt="Continuing a shared game and waiting for the partner in the Tetherwalk portal" width="800">
</p>
<p align="center">
  <img src="docs/assets/demo-battle.gif" alt="Portal settings: partner indicator and overlays" width="800">
</p>

## Quick start

Each player needs a device and their own ROM of the game.

1. **Download** the app for your device from [Releases](https://github.com/tetherwalk/tetherwalk/releases): an Android app (Android 10 or newer), a Windows folder or a Linux archive. Both devices need the same version.
2. **Add your ROM.** Dump it yourself from a cartridge you own; the app checks it against the [supported games](#supported-games) when you pick it.
3. **Pair.** Put both devices on the same Wi-Fi, or on a phone's hotspot. One player starts a new game; the other joins with the QR or the code on that screen.
4. **Play.** The [player's guide](docs/guide.md) walks through the first game; every option is in [settings](docs/settings.md).

> [!NOTE]
> Uninstalling the Android app deletes your saves, and 0.1.0-alpha.1 cannot export them; from 0.1.0-alpha.2 on the app can. See the [release notes](RELEASE-alpha.md) and the [guide](docs/guide.md).

## What works with what

| You ask about | Today |
|---|---|
| Games | Emerald, FireRed, LeafGreen, and the ROM hack Radical Red 4.1 |
| Game languages | English (Beta); Spanish, French, German, Italian (Experimental). Radical Red: English only |
| Devices | Android 10 or newer, Windows, Linux, in any mix. Android and Windows are Experimental. iPhone and iPad only as a controller for a PC (experimental). No macOS download; it can be [built from source](CONTRIBUTING.md#run-the-portal) on a Mac (experimental) |
| Same Wi-Fi or a phone's hotspot | Works. This is the usual way |
| Virtual network (VPN) between two homes | From 0.1.0-alpha.2 on, set up by you: see [the guide](docs/guide.md#playing-from-two-different-homes). Experimental: connection tested on Linux with Tailscale, WireGuard and Hamachi, and on one Android tablet with Tailscale; not yet with a phone, on Windows or with other programs |
| Online rooms | Not offered yet |
| Modified versions of those games | From 0.1.0-alpha.2 on: play alone, or together when the app's check accepts it, with no promise that a given one works |
| Other ROM hacks, Japanese games | Not supported |

## Supported games

| Game | Language | Status |
|---|---|---|
| Emerald | English | **Beta** |
| FireRed (revision 0) | English | **Beta** |
| LeafGreen (revision 0) | English | **Beta** |
| Radical Red 4.1 (a ROM hack of FireRed that you patch yourself) | English | **Beta**, with known gaps |
| Emerald, FireRed and LeafGreen | Spanish, French, German, Italian | **Experimental** (French, German and Italian are machine translated) |
| FireRed and LeafGreen, revision 1 | English | **Experimental** |

**Beta** means the game passes all the automated tests and has no known softlock on the main story, but no person has played it start to finish yet.
**Experimental** means it works in the tests we have, which are partial, so a bug may block your progress; please report it.
The exact ROM dumps are in [`lua/data/roms.lua`](lua/data/roms.lua) and explained in the [architecture](docs/architecture.md#supported-rom-codes). More on the labels: [stability](docs/stability.md) and [testing](docs/testing.md).

## Features

| Feature | Status |
|---|---|
| Two players through one story, with optional challenge rules and profiles | Beta |
| Optional Soul Link and tether (leash); solo games and save slots | Beta |
| Three players | Experimental |
| Phone as a controller (from its browser) | Experimental |
| One-window view | Experimental |
| Achievements | Experimental |
| Game controllers | Experimental |
| OBS view and streamer panel | Experimental |
| Extreme+ difficulty | Experimental |
| Randomizer, voice chat (PC only for now), speed x2-x4 | Experimental |
| Android build | Experimental |
| Windows build, from 0.1.0-alpha.2 on | Experimental |
| Online rooms | Not offered yet |

The Windows package of that release has only been started on Linux with Wine, not on a real Windows PC; 0.1.0-alpha.1 was tried on one.
If something fails on yours, please [report it](https://github.com/tetherwalk/tetherwalk/issues).

## FAQ

<details>
<summary><strong>Is this legal? Do I need a ROM?</strong></summary>

Tetherwalk ships no ROM, no game patch and no save file. You bring a ROM you dumped yourself from a cartridge you own. The project does not condone piracy and does not help find ROMs. Radical Red is not included or linked either: you apply its patch to your own FireRed.
</details>

<details>
<summary><strong>Does it modify my ROM file?</strong></summary>

No. The file on disk is only read. The mod writes its code into the in-memory copy of the ROM that mGBA holds while the game runs, and refuses to install if the original bytes at any site do not match. See [how runtime patching works](docs/architecture.md#how-runtime-patching-works).
</details>

<details>
<summary><strong>Do we have to play a Nuzlocke or a Soul Link?</strong></summary>

No. They are options, and they start off. With nothing changed you play the original story, together. You can also turn on one rule without the rest.
</details>

<details>
<summary><strong>Can we play over the internet?</strong></summary>

Not yet. Today the two devices connect over a local network: a phone's own hotspot or the same Wi-Fi. From 0.1.0-alpha.2 on, two homes can also play over a virtual network (a program such as Tailscale that joins your two devices, not a VPN that hides your address) that you set up: [the guide](docs/guide.md#playing-from-two-different-homes) explains it. It is experimental. Online rooms are on the roadmap.
</details>

<details>
<summary><strong>What does it run on?</strong></summary>

[mGBA](https://mgba.io), built into the portal (MPL-2.0). Every third-party licence is listed in `portal/NOTICE.txt`.
</details>

<details>
<summary><strong>What do the app and the relay know about me?</strong></summary>

See [PRIVACY](PRIVACY.md).
</details>

<details>
<summary><strong>Was this made with AI?</strong></summary>

Yes, with assistance. See [My role](#my-role).
</details>

## Roadmap

- Online play, so two players do not need to share a network.
- Evidence for the Stable label: real pairs finishing games on real devices.
- Moving the Experimental features up as they are tried by people, not only by automated runs.
- More ROM hacks and more games, once the current ones are proven.

What is proven today, with figures: [testing](docs/testing.md). Why things are the way they are: [decisions](docs/design-principles.md). How it got here: the [changelog](CHANGELOG.md), the [development log](docs/devlog.md) and the [design decisions](docs/design-decisions/README.md).

## How it is built

Four languages cooperate: a Lua mod that runs inside mGBA, Thumb code written in C that the mod loads into the game, a Godot 4 app that embeds mGBA, and a Node room relay.
The diagram, the data flow of a session and the folder map are in [docs/architecture.md](docs/architecture.md). The network protocol is in [docs/protocol.md](docs/protocol.md).

## My role

Tetherwalk is designed and directed by its author: the product design, the co-op rules, the architecture and the test strategy.
The code is written with AI assistance ([Claude](https://claude.com/claude-code)) under the author's review, and every change has to pass the automated tests before it is merged.

## Contributing and community

- **Found a bug?** [Open an issue](https://github.com/tetherwalk/tetherwalk/issues/new/choose).
- **Idea, question or disagreement?** Use [Discussions](https://github.com/tetherwalk/tetherwalk/discussions).
- **Code?** Read [CONTRIBUTING](CONTRIBUTING.md).

## Credits

- [mGBA](https://mgba.io) by endrift and contributors, the emulator at the core of the portal.
- [Godot](https://godotengine.org), the engine of the app.
- [pret](https://github.com/pret) decompilations, used as a reference for addresses and structures; no code is copied.
- Radical Red is made by Soupercell and the Radical Red team. They are not affiliated with Tetherwalk; they only gave permission for Tetherwalk to support the hack. Tetherwalk does not include, host or link to Radical Red or its patch.

Third-party components and their licences: `portal/NOTICE.txt`.

## Licence

Copyright (C) 2026 Mackyw and the Tetherwalk contributors. Free software under the **GNU General Public License, version 3 or (at your option) any later version** (`GPL-3.0-or-later`): see [LICENSE](LICENSE).
Bundled third-party components (mGBA, Lua, libopus, Monocypher, godot-cpp, Godot, the ZXing 3.5.3 and zxing-android-embedded 4.3.0 QR reader bundled in the APK, two fonts) keep their own licences; the licence texts ship in the app's `licenses/` folder.

## Disclaimer

Tetherwalk is a fan project, not affiliated with or endorsed by Nintendo, Game Freak, Creatures or The Pokémon Company. Game names are used only to say what the mod works with. See [DISCLAIMER](DISCLAIMER.md).

Release notes and known bugs: [RELEASE-alpha.md](RELEASE-alpha.md).
