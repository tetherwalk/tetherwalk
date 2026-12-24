# Test coverage

This page lists what is tested automatically and what has not been tried. Where there is no figure, it says "not measured".

## In short

- **No two people have played a full game from start to credits yet.** Every "it works" on this page comes from automated tests unless it
  says otherwise.
- **What the automated tests cover:** the co-op rules and messages, the relay, the app's logic and screens without a window, and two
  emulated games driven by a bot through story scripts, key battles, disconnects, forced closes and random button presses.
- **What they do not cover:** a person playing from the start to the credits, how it feels to play, hours of play in a row, most wild
  battles and dialogue, and most real devices and networks.

## Suites

| Suite | Covers | Run | Needs a ROM |
|---|---|---|---|
| Lua mod | Mod logic: sync, battles, rules, protocol messages | `lua lua/test/run.lua` | No |
| Relay server | Room relay, pairing, reconnection, limits | `node --test server/*.test.mjs` | No |
| Portal tests | The app's pages, settings, saves, phone pad, voice and OBS view; some need Godot, a few a ROM | `node --test portal/*.test.mjs` | Partly |
| Tool tests | Data-generation tools and code guards | `node --test tools/*.test.mjs` | No (a few checks use a ROM when `COOP_ROM` is set) |
| Godot checks | Portal app logic and UI, headless | the headless Godot checks listed in `check.sh` | Partly |
| Emulator test suite | Co-op play of the real games through the relay | `harness/` scripts | Yes |

`./check.sh` runs what needs no ROM, and skips with a warning the blocks whose tool is not installed.

## Emulator test suite

It runs the real emulator without a window: two game instances play together through the same relay a real pair would use, driven by a bot, optionally with added network delay (for example 80 ms with 30 ms of jitter). It contains story scripts played in co-op, a chain of 15 key battles from the first gym to the Hall of Fame, save-integrity tests that kill the process at random moments, and random-input tests.

The figures below come from earlier bench runs. They are not measured again for every release.

### Credits chain (15 key battles, played in co-op)

| Game | Result | Time |
|---|---|---|
| Emerald | 15/15 | 4.4 min |
| FireRed | 15/15 | 5.4 min |
| LeafGreen | 15/15 | 5.1 min |
| Radical Red 4.1 | 15/15 | 30.4 min |

The chain teleports to each boss trigger; it is not a continuous walk from the start to the credits. A walked run that only presses buttons (`harness/walkthrough.mjs`) is new: it
is written for the opening of FireRed and has not completed that stretch yet. It also passes with Nuzlocke and randomizer rules on Emerald and Radical Red 4.1.

### Story coverage

| | Emerald | FireRed | LeafGreen | Radical Red 4.1 |
|---|---|---|---|---|
| Story scripts played in co-op | 74-90 % (360 of 400-488) | 83-91 % (271 of 297-327) | about the same as FireRed | about 84 % of the scripts swept (388 of 460) |
| Optional content not covered (minimum) | about 11 % | about 10 % | about 10 % | about 16 % |

Ranges appear where the total number of scripts is only estimated. Wild battles, ground items and most non-player dialogue have no coverage figure. Long story runs: FireRed and LeafGreen 1,426 cases each, Radical Red 4.1 3,512 cases. They found failures, in the mod and in the bench itself; those were fixed and the failed cases run again.

### Feature coverage

Of 31 features: at least one automated test, 100 %; a strong test on all four games, about 45 %; tried on a real device, about 16 %; tried by independent people, 0 %.

- Reconnecting after a cut: 31 disconnect checks, also with 300/100 ms delay.
- Soul Link and Nuzlocke rules, and rule profiles: all scenarios pass.
- Three players: scenarios pass on all four games; never tried with three real devices.
- Randomizer: 40/40 scenarios, also at 80/30 ms delay.
- Extreme+: 22/22 on Emerald and on Radical Red 4.1.
- Speed x2-x4: about 837 frames per second on Emerald and 588-636 on Radical Red 4.1 in the emulator (x4 needs 240); phones not measured.
- Voice without a real microphone: 5-7 % packet loss and 107-134 ms in simulation.
- Streaming view and phone as controller: simulated browser only.

### Save integrity

The process is killed at random moments, including during a save write, and then resumed.

| Game | Forced closes | Result |
|---|---|---|
| Emerald | 4 x 89 | 89/89 twice; with cuts up to 400 frames, 85/89 twice before a fix |
| FireRed | 45 and 89 | 43/45 before a fix; 89/89 after |
| Radical Red 4.1 | 45 | 45/45 |

In every run no file was unreadable, a half-written save fell back to the previous one, and both players returned to the same point. The app also copies a save before loading it and keeps the last 5 copies per game.

### Random input

Both players press random buttons for 90,000 frames in a town, the menu, grass and a battle. Emerald and Radical Red 4.1 pass at 0 ms and at 80/30 ms delay with the seeds tried. A freeze after a pair battle found at 80/30 ms was fixed, with a test that triggers it on purpose.

## Tried on real devices

Little: two Android phones, a Windows PC (OBS view, one Bluetooth pad) and a Linux desktop. See the
[release notes](../RELEASE-alpha.md).

## What has not been tried

- A full game by two people, on any devices. Three real devices together. Long play on real phones over Wi-Fi or a hotspot, including a phone in the background or with the app closed by the system.
- Continuous play from the start without teleporting, hours of play in a row, unusual inputs by a person.
- Real Windows for the whole app (the OBS view was tried on one Windows PC), a real iPhone, most Bluetooth pads, real microphones, the automatic updater's real installer.
- Online play over the real internet.
- Independent testers.
