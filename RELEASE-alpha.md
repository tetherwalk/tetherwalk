# Tetherwalk alpha release

Tetherwalk is an unofficial co-op mod for Game Boy Advance Pokémon games: two players, two games, one story. This is an **alpha** release:
it is playable and under active development, and it has the known issues listed below.

This release is version `v0.1.0-alpha.6`, which is also its tag on GitHub, where alpha versions are marked as pre-releases. Inside the app,
**Settings > About** shows the build number, the one in the download file names. That number, not the tag, tells which of two builds is newer: it only grows.

## What is new since 0.1.0-alpha.5

New options and many corrections. Among them:

- Each player keeps the boy or girl they chose in the intro, in every game. For Player 2 to take Player 1's gender as before, set
  "Player 2's gender" to "Same".
- **Continue my game**, new in the menu you get by talking to your partner: offer the story of your saved game, and they go on from there with
  their own team. Separate stories only, and you must both be in a Pokémon Center. Not in Radical Red.
- Many places where the story could stop when players were apart or the line dropped are corrected (the League, story doors, boats, Mossdeep
  Gym), and so are gifts or prizes that reached only one of the two.
- Radical Red: a rare freeze, battles that were skipped for one player, and prizes and TMs that reached only one are corrected. The app's
  randomizer can be used there (off by default, experimental).
- Off until you turn them on: your partner's screen live (two players only), faster shared scenes, each player in their own language
  (FireRed and LeafGreen, experimental), Cage match, No held items, Second catch, Leader TMs reach both, hair and clothes colors, and two
  screen filters.
- The app in Korean (written by AI, waiting for a native reader), and French proofread by [klopez-dev](https://github.com/klopez-dev), a
  contributor.

The [changelog](CHANGELOG.md) has the full list.

**Both players should update before going on.** Your saves stay, and the new version installs over the one you have: on Android, install it
over the old one; on Windows and Linux, unpack the new one and open it.

**On Android, "Update" inside the app installs this version if you have 0.1.0-alpha.5.** With 0.1.0-alpha.4 or earlier, download it once from
tetherwalk.com and install it over the one you have.

**Trades and gifts between 0.1.0-alpha.5 and 0.1.0-alpha.6 are refused with a message until both players update.**

Coming from 0.1.0-alpha.3 or earlier, the app also asks "Is this <name>?" once for each partner you already have saves with. Answer yes if it
is them. A "No" by mistake loses nothing: **Saves > Older saves** takes you both back when you both say yes.

## What this alpha contains

- The co-op mod (Lua, running inside mGBA, an open-source Game Boy Advance core) and the Tetherwalk app that hosts it, for Android, Windows and Linux.
- Local play between two devices on the same network. Online play is not offered yet.
- Support for the games below, each with a stability label.

Stability labels: **Beta** means the game got the most testing in automated co-op runs (stretches of the story, a curated test set and
checks near the end of the game), but no person has finished a full co-op game on it yet, so rough edges remain. **Experimental** means it
opens and plays but was tested less (a short sweep only), or it is a feature
not yet tried with real players; a bug may block progress, so please report it.

## Supported games

| Game | Language | Notes |
|---|---|---|
| Pokémon Emerald (USA, Europe) | English | Beta |
| Pokémon Emerald (Spain) | Spanish | Experimental; no Extreme+ |
| Pokémon Emerald (France) | French | Experimental; machine translated, no Extreme+ |
| Pokémon Emerald (Germany) | German | Experimental; machine translated, no Extreme+ |
| Pokémon Emerald (Italy) | Italian | Experimental; machine translated, no Extreme+ |
| Pokémon FireRed (USA, Europe, rev 0) | English | Beta |
| Pokémon FireRed (USA, Europe, rev 1) | English | Experimental; no Extreme+, no bike switch |
| Pokémon FireRed (Spain) | Spanish | Experimental; no Extreme+, no bike switch |
| Pokémon FireRed (France) | French | Experimental; machine translated, no Extreme+, no bike switch |
| Pokémon FireRed (Germany) | German | Experimental; machine translated, no Extreme+, no bike switch |
| Pokémon FireRed (Italy) | Italian | Experimental; machine translated, no Extreme+, no bike switch |
| Pokémon LeafGreen (USA, Europe, rev 0) | English | Beta; no Extreme+, no bike switch |
| Pokémon LeafGreen (USA, Europe, rev 1) | English | Experimental; no Extreme+, no bike switch |
| Pokémon LeafGreen (Spain) | Spanish | Experimental; no Extreme+, no bike switch |
| Pokémon LeafGreen (France) | French | Experimental; machine translated, no Extreme+, no bike switch |
| Pokémon LeafGreen (Germany) | German | Experimental; machine translated, no Extreme+, no bike switch |
| Pokémon LeafGreen (Italy) | Italian | Experimental; machine translated, no Extreme+, no bike switch |
| Radical Red 4.1 (a ROM hack of FireRed that you patch yourself) | English | Beta; known gaps: Extreme+ is experimental, and arena battles were not tested |

The 17 games are Emerald, FireRed and LeafGreen in English, Spanish, French, German and Italian, plus FireRed rev 1 and LeafGreen rev 1 in English. In the French, German and Italian games the app shows a **"Machine translation"** mark (see Languages below).

**Experimental features** (marked with a label inside the app): speed x2 to x8, the randomizer, voice chat (PC only for now), playing with three players, each player in their own language, a phone used as a controller (through its browser), the one-window view, achievements, game controllers, the OBS view (PC only), the streamer panel (phone and
tablet), the Extreme+ difficulty and the Android build. Extreme+ is available on English Emerald, English FireRed rev 0 and Radical Red 4.1 only, and plays only in pair battles, where the two opposing trainers plan their moves together. Single battles on Extreme
play Extreme. The bike switch is available in Emerald and English FireRed rev 0 only.

Radical Red is made by Soupercell and the Radical Red team. They are not affiliated with Tetherwalk; they only gave permission for Tetherwalk to support the hack. Tetherwalk does not include, host or link to Radical Red or its patch.

Not included: any other ROM hack, and online games (they are hidden in the app until they are switched on). Two devices play together over a local connection: one device hosts, on its own hotspot or on the home Wi-Fi both devices share, and the
other joins with **Join with a code**, by QR code or by typing the host's code or address (see [the guide](docs/guide.md)). Two players in different homes can do the same over a virtual network they set up themselves; this is
experimental (see [Playing from two different homes](docs/guide.md#playing-from-two-different-homes)).

## Requirements

- Two devices: Android phone or tablet (arm64, Android 10 or newer), Windows PC, or Linux PC (x86_64, glibc 2.31 or newer, X11 or Wayland, OpenGL 3.3 or Vulkan). Both devices run the same build.
- Your own ROM dump of a supported game (see "Bring your own ROM").
- Both devices on the same Wi-Fi, one on the other's hotspot, or both on the same virtual network (experimental).

This version, 0.1.0-alpha.6, was tested on Linux desktops. On Android it was started in an emulator, both new and over 0.1.0-alpha.5. It has
not been tried on a real phone, a real Windows PC, or between two homes with different internet connections. 0.1.0-alpha.1 was tried on two
Android phones and a Windows PC. See the known issues for what is not covered.

## Install

| Platform | How |
|---|---|
| Android | Download `Tetherwalk-build<N>.apk` from this repository's Releases page, open it on the device and allow your browser to install apps. |
| Windows | Download `Tetherwalk-build<N>-windows.zip` from the Releases page, unzip it anywhere and run `Tetherwalk\Tetherwalk.exe`. Keep the folder together. |
| Linux | Download `Tetherwalk-build<N>-linux.tar.gz`, unpack it with `tar -xzf` and run `Tetherwalk/Tetherwalk.sh`. Keep the folder together. |
| iPhone, iPad, macOS | The app does not run on them. An iPhone can be a controller through its browser (experimental), with the game running on a PC. |

1. Install the same build on both devices.
2. Open the app, choose your ROM file; the app checks its SHA-1 and refuses any other file.
3. One device hosts; the other joins with **Join with a code**.

The app is not signed with a store certificate. On Android, **Google Play Protect** may warn about it ("App blocked to protect your device" or
"Unrecognised app developer"); choose **More details**, then **Install anyway**. On Windows, SmartScreen may say "Windows protected your PC"; choose
**More info**, then **Run anyway**. Install only files from this project's Releases page.

## Updating

If **Settings > About > Check for updates** says "Updates are not set up in this build", the build never checks by itself: compare the newest build number on the
Releases page with the one under **Settings > About**, and install a newer one over the old one (Windows and Linux: unpack the new folder or archive). Where an update source is set, the app asks once per launch from the main screen, never during a game, downloads
only after you press **Update**, verifies the file and leaves the final install step to you. Both devices must run the same build to play together. Read the next section first.

## Before you uninstall: your saves

**Uninstalling the Android app deletes your saved games**, their checkpoints and your settings, because they live in the app's own storage
(clearing the app's data does the same). The app keeps automatic copies of each game's last 5 saves, but they live on the device and go with the app.
To keep a game, copy it out first: open the menu of its card and tap **Export this save (.sav)** (see [the guide](docs/guide.md)). On Windows the saves live in the app's data folder, not in the program folder.

Android refuses to update an app across different signing keys. If a later build is signed with a different key than the one installed, you have to uninstall first, which erases your games and the app's automatic copies with them. Export every game you want to keep before you do it, and import it in the new one.

Saves and game slots of earlier alpha builds are read by newer builds. If a build ever has to break that, its release notes say so at the top, with how to keep your game.

## Languages

The games work in English, Spanish, French, German and Italian; Japanese is not supported. The app also speaks Russian, Brazilian
Portuguese, Polish, Turkish, Indonesian and, new in this version, Korean. **Every language other than English and Spanish is machine
translated**: the app carries a mark saying so, and a "report a translation" link opens the issue form of this repository.
[klopez-dev](https://github.com/klopez-dev), a contributor, has proofread French. No native speaker has reviewed the others yet, so expect
awkward or wrong wording. Korean covers the app's texts only: they were written and read twice by AI and wait for a native reader.

## Bring your own ROM

Tetherwalk contains **no game, no patch of a game and no save**. You dump the game from a cartridge you own and give Tetherwalk the
file. It never modifies your file: the mod's code is applied in memory while the game runs.

The app recognises a dump by its SHA-1 checksum and refuses any other file before anything runs:

| What you give it | SHA-1 |
|---|---|
| Pokémon Emerald (USA, Europe), English | `f3ae088181bf583e55daf962a92bb46f4f1d07b7` |
| Pokémon Emerald (Spain), Spanish | `fe1558a3dcb0360ab558969e09b690888b846dd9` |
| Pokémon Emerald (France), French | `ca666651374d89ca439007bed54d839eb7bd14d0` |
| Pokémon Emerald (Germany), German | `61c2eb2b380b1a75f0c94b767a2d4c26cd7ce4e3` |
| Pokémon Emerald (Italy), Italian | `1692db322400c3141c5de2db38469913ceb1f4d4` |
| Pokémon FireRed (USA, Europe, rev 0), English | `41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc` |
| Pokémon FireRed (USA, Europe, rev 1), English | `dd5945db9b930750cb39d00c84da8571feebf417` |
| Pokémon FireRed (Spain), Spanish | `ab8f6bfe0ccdaf41188cd015c8c74c314d02296a` |
| Pokémon FireRed (France), French | `fc663907256f06a3a09e2d6b967bc9af4919f111` |
| Pokémon FireRed (Germany), German | `18a3758ceeef2c77b315144be2c3910d6f1f69fe` |
| Pokémon FireRed (Italy), Italian | `66a9d415205321376b4318534c0dce5f69d28362` |
| Pokémon LeafGreen (USA, Europe, rev 0), English | `574fa542ffebb14be69902d1d36f1ec0a4afd71e` |
| Pokémon LeafGreen (USA, Europe, rev 1), English | `7862c67bdecbe21d1d69ce082ce34327e1c6ed5e` |
| Pokémon LeafGreen (Spain), Spanish | `f9ebee5d228cb695f18ef2ced41630a09fa9eb05` |
| Pokémon LeafGreen (France), French | `4b5758c14d0a07b70ef3ef0bd7fa5e7ce6978672` |
| Pokémon LeafGreen (Germany), German | `0802d1fb185ee3ed48d9a22afb25e66424076dac` |
| Pokémon LeafGreen (Italy), Italian | `a1dfea1493d26d1f024be8ba1de3d193fcfc651e` |
| Radical Red 4.1: the original FireRed rev 0 above (English), plus the hack's own UPS patch (SHA-1 of the patch file `58c3b534d0dd8ad664315b8edfa42f0ee9bca7ab`) | patched game `964f951a0fdaf209e4ea1344883ef0d557bb3a80` |

For Radical Red you get the patch from its developers' own release and let Tetherwalk apply it; Tetherwalk does not host or link to it.

## Legal notice

- Tetherwalk is a fan project. It is **not affiliated with, sponsored or endorsed by Nintendo, Game Freak, Creatures or The Pokémon
  Company**. Radical Red is made by Soupercell and the Radical Red team. They are not affiliated with Tetherwalk; they only gave permission for Tetherwalk to support the hack. Tetherwalk does not include, host or link to Radical Red or its patch. Game and hack names are used only to say which
  games it works with.
- Pokémon and the names of its games and characters are trademarks of their owners.
- The project contains **no Pokémon or Nintendo art, logo, sprite, sound, music or story text**. It shows the names of moves and items as plain labels, and a few short functional lines of the games' own wording (for example the save notice).
- You must own a legal copy of each game you play. See [DISCLAIMER](DISCLAIMER.md) and [PRIVACY](PRIVACY.md).
- Free software under GPL-3.0-or-later ([LICENSE](LICENSE)). The complete source code of this build is in this repository at the tag of this release (the "Source code" archives on the release page hold it too). No payment, donation or advertising.

Made with the help of AI. Every version is tested before it goes out.

## Known issues

- **No full human playthrough yet.** Automated co-op runs check stretches of the story and key battles, not a whole game. No person has
  finished a full co-op game, and no pair has played on two real devices over a long session.
- **Extreme+ is experimental.** It plays in pair battles only. On Radical Red 4.1 its automated checks passed twice after one defect was fixed (see [testing](docs/testing.md)), but it is the least-tried path, so a battle may still feel off.
- **Radical Red:** arena battles were not fully tested; treat long arena fights as untried. Some options do not apply to it and are greyed with a reason. How the story follows a partner on it is not
  measured yet.
- **Translations and revision 1** (Spanish, French, German, Italian; FireRed and LeafGreen rev 1) got a short sweep only, and can have bugs that block progress.
- **Fast-forward (x2 to x8)** has not been measured on a phone: battery and heat are unknown. A device that cannot keep up with x8 goes back to x4.
- **Online rooms, and voice chat through them, are not offered yet.** Play is local, on the same Wi-Fi or a phone's hotspot, or over a virtual network between two homes (experimental); voice chat works there as an Experimental feature, PC only for now, off until you turn it on.
- **Joining depends on your network.** A router that keeps devices apart (a guest network, client isolation) stops a join over the home Wi-Fi; join the host phone's own hotspot instead.
- **"Delete game" is per device.** It removes the game from your device only. Your partner keeps theirs and is told, once, at the title
  screen, to pick CONTINUE or NEW GAME together.
- **Achievements, controllers, OBS.** Achievements have not been used in a real game; game controllers were tried with one Bluetooth pad and several windows; the OBS view was tried with OBS on one Windows PC and does not draw achievements; it is PC only. The phone streamer panel
  has not been tried with a streaming app. Streaming a modified game may
  break a platform's rules, and Nintendo's guidelines exclude content that "involves illegally copied or modified game software": the risk is the
  streamer's, and this is not legal advice. See [the guide](docs/guide.md).

## How to report a bug or share an idea

Open an issue on this repository's GitHub Issues page (Issues > New issue > Bug report); the form asks for:

1. the **steps** that lead to the problem, in order, and what you expected to happen instead;
2. the **device** (phone or computer, and its system) and whether you play alone or with a partner;
3. the **game** (and its language), its label (Beta or Experimental) and the **version number** (Settings > About, or the bottom of the main screen).

Ideas and questions go to GitHub Discussions on the same repository.

For the technical details use **Settings > About > Public report**: a text with the version, your settings and the log, and no saves, no ROM, no names
and no addresses. Press **Copy the public report**, read it, press **Open the bug form** and paste it there, and write the points above in your own words too.
The app sends nothing itself: everything goes to GitHub Issues. Never attach a ROM, a patch or a save file to an issue.
