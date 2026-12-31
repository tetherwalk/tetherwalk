# Tetherwalk: player's guide

Tetherwalk lets two people play the same Pokémon game together, each on their own device. You walk the same story side by side,
fight trainers as a pair and save together. The project is in alpha: things still change, and this guide describes the app as it is today.

It is the original story, played together. **Every rule and challenge is an option, and challenges start off:** you do not have to
play a Nuzlocke or a Soul Link, and you do not have to choose anything before you start.

Every setting is explained in [settings.md](settings.md).

## Contents

**Start here:** [What you need](#what-you-need) · [Install](#install) · [First start: add your game file](#first-start-add-your-game-file) · [Your first game alone](#your-first-game-alone) · [Your first game together](#your-first-game-together) · [Playing from two different homes](#playing-from-two-different-homes)

**Then:** [What you can choose](#what-you-can-choose) · [Games you can pick](#games-you-can-pick) · [Modified games](#modified-games) · [My games and save files](#my-games-and-save-files) · [Saving and keeping your saves](#saving-and-keeping-your-saves) · [While you play](#while-you-play) · [Two or three players on one PC](#two-or-three-players-on-one-pc) · [Play with your phone](#play-with-your-phone) · [Settings and profiles](#settings-and-profiles) · [Controls](#controls) · [Screen filters and borders](#screen-filters-and-borders) · [Updating](#updating) · [Streaming from a phone or tablet](#streaming-from-a-phone-or-tablet) · [A warning before you stream](#a-warning-before-you-stream) · [Streaming with OBS (PC)](#streaming-with-obs-pc) · [If something goes wrong](#if-something-goes-wrong) · [Frequently asked questions](#frequently-asked-questions)

## What you need

- **Two devices** with the app, to play together: Android phones or tablets (Android 10 or newer), Windows PCs or Linux PCs (64-bit), in any mix. Android and Windows are experimental. There is no macOS download; on a Mac the app can be [built from source](../CONTRIBUTING.md#run-the-portal) (experimental). Both need the same app version.
- **Your own copy of the game.** Tetherwalk contains no game and does not provide, host or point to ROMs. You must own a legal copy and
  dump it yourself from your cartridge. The app never changes your ROM file: it applies everything while the game runs.
- **The same game on both devices**, in the same language and version. FireRed does not play with LeafGreen, nor an English copy with a Spanish one.
- For Radical Red, also **its patch file**, which you get from Radical Red's own publisher.
- A few spare megabytes: Radical Red keeps a ready-made copy of about 32 MB on the device.
- **To be close to each other.** In the alpha the two devices play together over a local connection: the host phone's own hotspot or the same home Wi-Fi, with or without internet. Online rooms are being built and are hidden in the app until they are switched on.

## Install

Install the same build on both devices. Every file is on the *Releases* page of the Tetherwalk repository. Install only a file you downloaded from there.

- **Android** (10 or newer):
  1. On the device, open the newest entry on the *Releases* page.
  2. Under *Assets*, tap the file named `Tetherwalk-build<N>.apk`.
  3. Android asks you to allow installing from that source.
  4. The file does not come from the Play Store, so **Google Play Protect** may warn you: "App blocked to protect your device" or "Unrecognised app developer". That is expected for any app installed outside the store. If you choose to go on, tap **More details** (or **Details**) and then **Install anyway**. If there is no such button, open Play Protect in the Play Store app and check its scan settings.
- **Windows** (experimental):
  1. Download the zipped `Tetherwalk` folder.
  2. Unzip the whole folder anywhere and run `Tetherwalk.exe` inside it. Do not run it from inside the zip or move the `.exe` on its own: the program needs the files beside it.
  3. The program is not signed, so Windows SmartScreen may say "Windows protected your PC". Tap **More info**, then **Run anyway**.
  4. **Experimental** from 0.1.0-alpha.2 on: that package has only been started on Linux with Wine, not on a real Windows PC (0.1.0-alpha.1 was tried on one). If something fails, please [report it](#if-something-goes-wrong).
- **Linux:**
  1. Download `Tetherwalk-build<N>-linux.tar.gz`.
  2. Unpack it with `tar -xzf` and run `Tetherwalk/Tetherwalk.sh`. Keep the whole folder together.
  3. It needs a 64-bit desktop: glibc 2.31 or newer, X11 or Wayland, OpenGL 3.3 or Vulkan.
- **iPhone and iPad:** the app does not run on them. An iPhone can only be a controller, through its browser, for a game running on a PC (experimental; see [Play with your phone](#play-with-your-phone)).

> **Uninstalling the Android app deletes your saved games.** Before you uninstall, read [Saving and keeping your saves](#saving-and-keeping-your-saves).

Already have 0.1.0-alpha.1? See [Updating](#updating).

## First start: add your game file

1. Open the app. The first time, a setup assistant takes you through three steps: language and theme, your ROM, and your controls. You can skip it, and run it again from **Settings > General > Run setup again**.
2. Tap **Add a ROM...** and choose your game file. In the assistant, your first one moves on to the controls by itself. From 0.1.0-alpha.3 on the file can also be a `.zip` with the game inside, or a copy whose empty end was cut off: the app checks the game in it and never changes your file.
3. For Radical Red, add the original FireRed first. Then tap **Add a ROM hack patch...** and choose the patch file. If the patch does not fit, the base game is the wrong one (the app tells you what is missing). A Radical Red 4.1 file that is already patched is refused up to 0.1.0-alpha.2; from 0.1.0-alpha.3 on, **Add a ROM...** takes that file as it is, with no need for FireRed and the patch.

The app checks each file you add and tells you if it is not on [the list](#games-you-can-pick).

## Your first game alone

1. Tap **New game**.
2. Pick the game if asked.
3. Pick **Alone**, then tap **Create**.

The story is individual: nothing waits for a partner, so you can take your starter and go on at once. The first time with Radical Red, the app prepares the patched game and saves a copy; it takes a few seconds.

## Your first game together

Both devices need the same app version and the same game. No internet and no server are needed, but the devices must be close to each other.

**On the first device (the host):**

1. Tap **New game**, pick the game if asked, then **Together with a partner** (nothing is preselected).
2. The line "Rules: ..." with **Change** lets you adjust the rules first. You can leave them as they are.
3. Tap **Create**. A naming screen follows: check the **Game name**, type your **Partner's name** and tap **Start**. You can change both later. The game takes a free save file. If all six are full, the app asks which one to replace before it asks how you will play.
4. An Android host opens its own Wi-Fi hotspot (allow the permission if Android asks). A PC host opens no hotspot: it uses the network it is on, so the second device must be on it too. The screen shows a big QR code with the room code under it.

**On the second device:**

1. Tap **Join with a code**.
2. If the host made a hotspot, tap **Scan the QR** and scan the host's QR code. A typed code cannot find a hotspot.
3. On the same home Wi-Fi, you can type the code from the host's screen instead. Once the code is whole, the app looks for that game for a few seconds.
4. If Android asks about the Wi-Fi connection, accept it.
5. If you do not have the game, the app says which game and version it needs (and the original ROM, for Radical Red) and offers **Add it**. Once you add it, joining goes on by itself. The first time, you may then be asked to **Name your partner**: type a name and tap **Join**.
6. When you typed or scanned the code, you go into the game as soon as the host is in it. Otherwise tap **Join game**.

**Then,** the host taps **Start the game** when you are both ready. If the second device joins early, its screen waits until the host is in the game and says so. On the same Wi-Fi the host can also start first: the code stays in the menu, under **Room**. If the search fails or the wait gives up, tap **Try again** or **Look again**, as the screen offers. If the host is a **Windows PC** and nobody finds it, its firewall is the usual reason: search Windows for **Allow an app through Windows Firewall** and tick Tetherwalk under both **Private** and **Public**.

The joined game becomes a save file under the name the host gave it, with the host's rules. Your own settings stay as they are.

**Joining on the same home Wi-Fi.** The second device can find the host by itself once you type the code. It looks about once a second. This does not work on a guest network, or on a router that keeps devices apart ("client isolation"): then join the host's own hotspot by scanning its code. A phone may also drop the home Wi-Fi when it opens its hotspot; if the host is not found, join its hotspot too.

**Joining by hand.** Tap **Join with a code** and type the code on the host's screen. If that screen also shows a Wi-Fi name and password, the game is on the host's hotspot: connect to that Wi-Fi first, in the device's own Wi-Fi settings, then type the code. If you type an address, type it exactly as the host's screen shows it, port included: the app takes another port by itself if another program holds its usual one.

**The scanner.** The QR scanner (ZXing) is bundled in the app and runs entirely on the phone. It asks for the camera permission, needs no internet and no Google services, and sends nothing anywhere. If the camera is not available, join by hand.

**Next time,** tap **Continue** on the game's card. You keep the same roles: the device that created the game hosts it and shows "Waiting for <name>...", the other one searches. **Play again** on that partner's row in **Recent partners** does the same, and the searching side then goes straight into the room once the host's game is open (from the second release after 0.1.0-alpha.2). When it cannot, the screen says why (nobody there, another saved game, an older version) and keeps **Try again** and the code at hand.

- On the same home Wi-Fi the other device finds the game by itself (by its pair id, then by the last address, then by its room code).
- If the host shares its phone hotspot, the other device shows "Scan <name>'s code" with the scanner ready: one scan and you are in.
- If nothing is found within a short time, you get a clear message and **Try again**. **Back** or **Cancel** leaves at any moment.

## Playing from two different homes

From 0.1.0-alpha.2 on, two players far apart can play as a **Local game over a virtual network**. A virtual network is a program that makes two devices in different places behave as if they were on the same network. You choose the program. Tetherwalk does not include it and does not set it up; other people make it, with their own terms and prices.

This is experimental. We have tested the connection on Linux with Tailscale, WireGuard and Hamachi, and on one Android tablet with Tailscale. We have not tried it yet with a phone, on Windows or with the other programs below. If you try one of those, please tell us how it goes, also if it works.

**A VPN made to hide your address does not work for this.** The kind sold for private browsing connects each of you to a company's server, not to each other. You need a program that joins your two devices.

### Which program

| Program | Runs on | How two people join |
|---|---|---|
| [Tailscale](https://tailscale.com/download) | Android, Windows, Linux | Each player needs an account of their own, and the partner opens the link and accepts it. The host shares only the device that hosts: on Tailscale's website, open **Machines**, then the device's menu, **Share**, and send the link. The player who shared their device is always the one who hosts; to swap, the other shares theirs too. Or the host invites the partner to their network under **Users**, which lets the partner reach all of the host's devices there |
| [ZeroTier](https://www.zerotier.com/download/) | Android, Windows, Linux | The host creates a network on ZeroTier's website and sends its network ID. Both devices join that ID, and the host authorises them on the website |
| [Radmin VPN](https://www.radmin-vpn.com/) | Windows only | One creates a network with a name and a password in the program; the other presses **Join network** and types them |
| [Hamachi](https://vpn.net/) | Windows, Linux | One creates a network in the program; the other joins it with its ID and password |
| WireGuard | Android, Windows, Linux | You write the configuration of both devices yourselves; only if you already know it |

When we looked in December 2026, Tailscale, ZeroTier, Radmin VPN and Hamachi all had a free plan for personal use that is enough for two players; their own pages have the current terms.

The app names these programs when it finds one on. Any other works if it gives each device an IPv4 address the other can reach. Only let people you trust into your virtual network.

On a phone, pick a program with an app for your phone, such as Tailscale or ZeroTier. Radmin VPN is for Windows only, and Hamachi does not support Android 12 or later.

### How to connect

From 0.1.0-alpha.3 on, the app has these steps on a page of its own: **How to play from two homes**, on the Join a game card, on Join with a code and on the host screen.

**Once, before the first game** (both players):

1. Install the same program on both devices and join them as the table says.
2. Check that the program shows the other device as connected.
3. On a phone, turn off any other VPN: Android keeps only one on at a time.

**Every time:**

1. Turn the virtual network on, on both devices.
2. The host creates the game as usual, or taps **Continue** on one already started.
3. When the host's device sees a virtual network, the host screen offers **Same Wi-Fi** or **Virtual network (name)**. Pick the virtual one. The app remembers your choice. On Android no hotspot is opened while the virtual network is picked.
4. If Windows asks about the firewall on the host's PC, press **Allow access**.
5. The host taps **Copy address and code** and sends it to the partner in a message. On Android, **Share invite** (from 0.1.0-alpha.3 on) sends the same text straight to a chat app.
6. The partner copies it and taps **Join with a code**: the code and the address are already filled in (if not, paste it in the code field). Then **Join**. To type them instead, tap **Playing from another home?** and enter the address and the code. The code alone, without the address, may not find the game on a virtual network.

What the host sends is a link. Opened in a browser, it shows a page that says the same: copy it and paste it in **Join with a code**. It holds the host's address on the virtual network and the room code, so send it only to your partner.

To go on with a saved game, both tap **Continue**. If the host's address has changed since last time, the app says so and asks for the new one.

A short network cut mends itself: the game pauses until you are both back, and a window says the connection to your partner was lost, with **Keep trying** and **Quit to menu**. If either of you only quits to the menu, **Continue** on that game brings you back and the other plays on; a host whose app stayed open keeps the same room and code. If the host closes the app, the connection ends: the host opens it again and taps **Continue**, the other quits to the menu and taps **Continue**, and both go back to your last save together. Anything given after that save is undone in both games.

### If it does not connect

The app says what it found, with numbered steps for that case:

| The app says | What to do |
|---|---|
| **This device is not on the virtual network** | It is off, or it stopped: turn it on and try again |
| **No game is open there** | The device answers, but shows no game: the host opens the game again and leaves its screen on |
| **That device is not hosting this saved game** | The host taps **Continue** on the same saved game |
| **The code was not accepted** | Compare the code with the host's screen. After several wrong tries, wait a few minutes |
| **The other device has an older version** | Update the app on both devices. The newest version is at tetherwalk.com |
| **No answer from** the host's address | Check that the virtual network is on at the host's end and that no firewall blocks the game: it uses TCP port 7777 and UDP port 7778 on the host. If another program holds 7777, the app takes another port and shows it in the address |

Up to 0.1.0-alpha.2 the app says the same things in one sentence each, in slightly different words.

- **The other device answers a ping, or another game works, but Tetherwalk does not:** it is nearly always the host's firewall. Windows asks only once, and it often treats a virtual network as a *public* one. On the host, search Windows for **Allow an app through Windows Firewall**, find **Tetherwalk** and tick both **Private** and **Public**.
- **The game connects but voice chat does not:** the game goes on without it, and the Room page says so.

**What to expect.** A virtual network adds delay: usually a few tens of milliseconds between neighbouring countries and more across the world. Walking and exploring stay comfortable; battles and trades may show "Link standby..." a little longer. A connection that keeps dropping will interrupt the game, so prefer a stable Wi-Fi or cable over mobile data.

## What you can choose

With nothing changed you get the original story, together, with the few choices co-op needs. For example, pair battles give some extra
EXP so that you level like a solo player; you can change that.

- **Who plays:** two players together, or one alone in a game of their own. Three players is experimental.
- **Story:** advance it together (the default), or let each player follow their own.
- **Challenges** (all off at the start): Nuzlocke, Hardcore Nuzlocke, Soul Link, Monolocke, Randomlocke, lives, IronMON and more, as
  ready-made profiles or one rule at a time.
- **Difficulty:** the original to begin with; easier or harder trainers, up to Extreme, and an optional level cap.
- **Comforts** (all off at the start): running indoors, faster text, reusable TMs, Repel renewal, healing or the PC from anywhere.

**Experimental** features: the Android build, the Windows build (from 0.1.0-alpha.2 on), speed x2-x8, the randomizer, voice chat (PC only for now), playing with **three players**, using **a phone as a controller** (through its browser), the **one-window view**, achievements, game controllers, the OBS view for streamers and Extreme+. They may break or change, and not every one has been tried with real players. Game controllers were tried with one Bluetooth pad, and the OBS view with a real OBS on one Windows PC; nothing else of this list has been tried on real devices.

## Games you can pick

**Pokémon Emerald**, **Pokémon FireRed** and **Pokémon LeafGreen**, each in English, Spanish, French, German and Italian, plus the English
revision 1 of FireRed and LeafGreen (17 games). French, German and Italian are machine translated and carry a
"Machine translation" mark in the app. The app tells the game by its SHA-1. The last column is how well proven each one is:

| Game | Language | SHA-1 | Label |
|---|---|---|---|
| Emerald (USA, Europe) | English | `f3ae088181bf583e55daf962a92bb46f4f1d07b7` | Beta |
| Emerald (Spain) | Spanish | `fe1558a3dcb0360ab558969e09b690888b846dd9` | Experimental |
| Emerald (France) | French | `ca666651374d89ca439007bed54d839eb7bd14d0` | Experimental |
| Emerald (Germany) | German | `61c2eb2b380b1a75f0c94b767a2d4c26cd7ce4e3` | Experimental |
| Emerald (Italy) | Italian | `1692db322400c3141c5de2db38469913ceb1f4d4` | Experimental |
| FireRed (USA, Europe, rev 0) | English | `41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc` | Beta |
| FireRed (USA, Europe, rev 1) | English | `dd5945db9b930750cb39d00c84da8571feebf417` | Experimental |
| FireRed (Spain) | Spanish | `ab8f6bfe0ccdaf41188cd015c8c74c314d02296a` | Experimental |
| FireRed (France) | French | `fc663907256f06a3a09e2d6b967bc9af4919f111` | Experimental |
| FireRed (Germany) | German | `18a3758ceeef2c77b315144be2c3910d6f1f69fe` | Experimental |
| FireRed (Italy) | Italian | `66a9d415205321376b4318534c0dce5f69d28362` | Experimental |
| LeafGreen (USA, Europe, rev 0) | English | `574fa542ffebb14be69902d1d36f1ec0a4afd71e` | Beta |
| LeafGreen (USA, Europe, rev 1) | English | `7862c67bdecbe21d1d69ce082ce34327e1c6ed5e` | Experimental |
| LeafGreen (Spain) | Spanish | `f9ebee5d228cb695f18ef2ced41630a09fa9eb05` | Experimental |
| LeafGreen (France) | French | `4b5758c14d0a07b70ef3ef0bd7fa5e7ce6978672` | Experimental |
| LeafGreen (Germany) | German | `0802d1fb185ee3ed48d9a22afb25e66424076dac` | Experimental |
| LeafGreen (Italy) | Italian | `a1dfea1493d26d1f024be8ba1de3d193fcfc651e` | Experimental |

**What the labels mean.**

- **Beta:** it passes the automated test suite in co-op runs (story scripts, key battles, challenge rules). The runs jump from one key battle to the next up to the credits; they do not play the whole game. No person has finished a full co-op game on it yet, so expect rough edges.
- **Experimental:** it opens and plays, but it was tested less (a triage sweep only), or it is a feature barely tried with real players. A bug may block your progress, so please [report it](#if-something-goes-wrong).

Radical Red 4.1 is Beta too, with known gaps: Extreme+ is experimental on it, and arena battles were not tested.

Extreme+ is on every supported game, in every language, in pair battles only. The bike switch is on
Emerald only: FireRed and LeafGreen have one kind of bike.

**Radical Red 4.1** is a ROM hack of FireRed: the same trip through Kanto, much harder and with Pokémon from later generations. If you are new to these games, start with Emerald, FireRed or LeafGreen. You need an English FireRed (USA, Europe, revision 0) and the Radical Red 4.1 patch.
Radical Red is made by Soupercell and the Radical Red team. They are not affiliated with Tetherwalk; they only gave permission for Tetherwalk to support the hack. Tetherwalk does not include, host or link to Radical Red or its patch. It is English only. You patch it yourself: the app applies the patch you provide, and never changes your files.

Radical Red is supported for that exact version only. Other ROM hacks are not supported; for modified versions of the games above, see [Modified games](#modified-games). The app and the games are meant to work in every language except Japanese; Japanese ROMs are not supported.

**The app's language** is separate from the game's. The app speaks English, Spanish, French, German and Italian and, from 0.1.0-alpha.2 on, Russian, Brazilian Portuguese, Polish, Turkish and Indonesian, and from 0.1.0-alpha.6 on Korean. All but English and Spanish are machine translated: the app marks them, and **Settings > About** has a **Report a translation** button. The Spanish was reviewed by a person. Messages inside the game follow the language of your ROM: there is no official game in the five new languages, so with them the menus of the app are translated and the game stays in the language of your copy.

## Modified games

From 0.1.0-alpha.2 on. A modified version of one of the games above can be added and played. The app checks it when you add it: some can also be played together, the rest only alone. It may or may not work: nothing is promised.

- **Add it** with **Add a ROM...** (an already modified `.gba` file), or with **Add a ROM hack patch...** (an IPS, UPS or BPS patch for an original you have added). If the patch could be meant for more than one original, the app asks which one.
- Its row says what the check found. **Full co-op**: its menu has **Play together** and **Join with a code**, which work as for the other games. **Play alone**: the row says why in one sentence.
- **On trial** (from 0.1.0-alpha.3 on): a version that changes how the game works inside can be tried together. The app asks once, saying what may go wrong. When it starts, co-op looks for signs that the version uses what co-op uses; if it finds one, it says so in one sentence and stops, and you can play alone.
- **Both players need the same file.** A partner whose file differs is told so.
- The first time you play it together with a saved game, the app keeps a copy of that save first.
- Played alone, it is played as it is: the app adds nothing to the game, so there are no game settings, no challenges and no cheats. What belongs to the app stays: touch controls, controllers, the picture choices, the speed button, **Save a picture**.
- It has its own save, kept apart from every other game's. Adding the same file again changes nothing; a new version is a new entry, and the app offers to copy the save over.
- **More** on its row renames or deletes it. Deleting removes the app's copy and keeps the save.
- Any other cartridge is refused.

## My games and save files

The main screen opens on **My games**: one card per game you have started, across all your ROMs, the most recently played first. Each card shows the game's name, whether it is Alone or Together, and when you last played, with what that session gave (its length, new badges, new species caught).

- **Continue** goes straight back into the game.
- The **...** button on a card opens its menu: rename it, see or copy its rules, export or import its save, get a save back, start again with the same rules, delete the save file, or read its Diary.
- **Save files**, under the list, shows all the save files of the selected game.
- Names are filled in for you and you can change them (up to 24 characters, never empty). Older games show as "<game> · Save file N".
- With no games yet, the screen says so and points to two buttons: **New game** and **Join with a code**.

**Alone or together** is chosen when a game is created, and stays with that save file. There is no switch for it in the menu.

Each game has up to six save files on your device:

- **A game together** is the pair's game. It has its own settings and checkpoints.
- **A game alone** is for playing by yourself and trying things. It has its own game and settings, and nothing you do there changes the pair's game. Its story never waits for a partner. The first time, the app asks whether to **start from scratch** or **copy the pair's game**. Some pair-only settings (such as soul link) are locked in this kind of game.

Any save file can hold either kind. The first game of a ROM suggests together, the next ones alone. The list of save files shows the game's own play time, read from the saved game.

**Diary** keeps one entry each time you play a save file: the date, how long, alone or with whom, the new badges, how many species you caught for the first time, and the team. **Copy** puts it all on the clipboard as text. **Save as picture** draws the adventure as one card (totals, badges, team and dates) and saves it like the game's own picture: in your Pictures folder on a computer, in Downloads with the share sheet on a phone. The Diary is written when you leave the game, when a phone sends the app to the background, and every ten minutes while you play. It stays on your device beside the save, and holds the last 200 sessions. It goes with the save file when you copy, delete or get it back.

## Saving and keeping your saves

**To save,** use **START > SAVE** inside the game, as always (START is the Enter key on a PC keyboard). It saves into the save file you are playing.

**In a game for two there are two saves, one on each device.** Each of you has your own team, PC boxes, bag and money, as in the original game. What you share is the story: badges, events and key items move forward for both.

- **Saves**, in the Menu, lists the checkpoints and loads them. In a game for two, with both of you in the room, you can also save a checkpoint into any of its three places.
- **Save now** (in that page, only in a game you play alone) keeps a checkpoint you can load later. It is not the game's own save, and you must stand still.
- **Automatic saves for pairs:** after story moments, at story doors, every five minutes and whenever you save in the game. When you return to a room, the host loads the latest point both of you have.
- When your partner is saving you see "Your partner is saving." Do not switch off until both of you see "saved the game".
- **When you return to the room, pick the same option on the title screen:** both CONTINUE or both NEW GAME. If one picks NEW GAME and the other CONTINUE, you end up in different games; close the game and choose the same.
- **FireRed, LeafGreen and Radical Red without a saved game** (nobody used START > SAVE) start NEW GAME by themselves, with no menu. That does not start the pair over: when you return to the room, the latest point both of you have is loaded.

**Uninstalling the Android app deletes your saved games**, along with the checkpoints and the settings, because they live inside the app's own storage. Clearing the app's data in Android's settings does the same. Updating over the old app does not delete them. On Windows the saves stay in the app's data folder, not in the program folder: deleting the program folder alone does not remove them, but deleting that data folder does.

The first time you open the app, a short notice says that this is an alpha, that things can fail, that uninstalling erases your games and how to keep one outside the app. **Settings > About > Show the alpha notice** opens it again.

**To keep a game outside the app, export it.** Open the menu of the game's card (or of the save file, **⋯**) and tap **Export this save (.sav)**. It writes a file where you choose. On Android, a game's card says it by itself once two hours of play have no copy outside the app: tap **Keep a copy**. The file holds the saved game only, not the checkpoints or the rules. The app also keeps automatic copies of each game's last 5 saves, but they live on the device, so uninstalling the app or clearing its data erases them too.

**To move to another phone or PC, take every game at once.** In **Save files**, **Copy all my games to a file...** writes one file with every game on the device: saved games, save files with their rules and partner, checkpoints, achievements, your profile name and find words. It holds no ROM. Keep it to yourself: it holds your saved games. On the new device, add one of your games, open **Save files** and tap **Bring my games from a file...**. The app lists what comes in before it changes anything; what is already there is skipped, and a different game in the same place is never replaced. Add your other games (and modified files) afterwards: their saves are waiting. A pair keeps working; play a game for two on one device from then on. Over the internet or a virtual network, share a new invitation or code once if the host moved. Automatic copies and deleted games do not travel.

**To bring a single save back in** (your export, or a save from another emulator):

From another emulator, save from the game's own menu there first, then copy its `.sav` (or `.srm`) file, 128 KB. A save state cannot be brought. It must be from the same game: FireRed and LeafGreen count as one. If the file looks like it is from another game, the app asks before anything else.

1. Close the game and leave the room.
2. Tap **Import a save (.sav)...** on a free place in **Save files**, or in a save file's menu.
3. Choose the file. On a free place, say whether you play it together or alone.
4. If asked, confirm with **Import**. The game that was in that save file, with its checkpoints, is kept first: **Get a save back** returns it.

When you play with a partner, they import theirs too.

**Updates keep your games.** Every release on the Releases page, from 0.1.0-alpha.1 on, is signed with the same key, so Android installs a newer one over the older one and your games stay. Android refuses an update signed with another key: that happens with an app you built yourself or a test build from before the first release. In that case, export every game you care about, uninstall, install the release and import each one again.

**To start the pair's game from zero:** with no game or room open, open the menu of the save file you play together and tap **New game with the same rules**, **on both devices**. The save and its checkpoints are removed; the rules, the ROM and the other save files stay. **Delete save file**, in the same menu, frees the place instead. It is not the button that deletes a ROM. The app first keeps a copy of what it removes, so a wrong tap can be undone.

### Getting a save back

The app keeps its own safety copies:

1. Close the game and leave the room.
2. Open the save file's menu and tap **Get a save back**. After deleting a game by mistake, tap **Save files**: the button is on the free place itself.
3. Pick an entry by its date, newest first: **Deleted game** (comes back with its checkpoints, name and rules) or **Copy made when the game started** (the saved game only). Confirm with **Get it back**.

Nothing is lost by doing it: the game that was in that save file is kept as a copy first, and appears in the same list. If the copy cannot be written, the save file stays as it was and the app says so. A game deleted with an older version of the app did not keep its name and rules, so the app may ask whether you play it together or alone.

If a save file can no longer be read when you start it (the device turned off or ran out of space while saving), the app says so and offers its newest complete copy. **Use the copy** puts it back and starts the game; **Start anyway** leaves the file as it is. The damaged file is kept as a copy.

### The copies in the folder

That list is read from the folder `save_backups` in the app's data folder: on Windows `%APPDATA%\Godot\app_userdata\Tetherwalk`, on Linux `~/.local/share/godot/app_userdata/Tetherwalk`. On Android it is inside the app, so an uninstall erases it: export what you want to keep. Each saved game has a sub-folder named like its save file, with:

- `<time>-<n>.sav`: a copy made every time you start that game, when the save changed since the last copy. The newest 5 are kept.
- `deleted-<time>-<n>/`: a game removed with **Delete save file** or **New game with the same rules**, or replaced by **Get a save back** or **Import a save (.sav)...**: `game.sav`, its `checkpoints` folder and `slot.json` (the save file's name and rules). The newest 5 are kept.

To restore one by hand: close the app, copy the file you want over `saves/<same name>.sav` (the name of the sub-folder plus `.sav`), start the app. To undo an import, use **Get a save back**.

## While you play

- The game picture is the real game. A partner indicator shows where your partner is when they are off screen, and a menu button opens the app's **Menu**.
- **Leaving from the Menu.** **Quit to menu** asks first, unless you turned **Ask before leaving a game** off. Alone, what you have not saved in the game (START > SAVE) may be lost. After **Leave room**, or if the room cannot be entered, quit to the menu and tap **Continue** or join again.
- At story moments (a door or an event that starts a scene) the game asks you both to go together. Wait for your partner or tap **Go** on their invitation and walk over to them. **Later** means not yet: you can both keep exploring, and that part of the story waits until you go together. Whoever is waiting can hold B for a second to stop.
- **Quick signals** (on the Room page, once you turn them on in the settings) reach your partner only if they have turned them on too.
- **Watch your partner's battle:** stand next to them, press A and pick **Watch**. A small card shows both Pokémon in front, the battle's latest line and the result, while you go on playing; tap it for the full card. It closes by itself after the result, and your partner is not slowed down. If you would rather not be watched, turn off **Watchable battles** in the settings.
- **Trade and give:** stand next to your partner, press A and pick **Trade Pokémon**, **Give Pokémon** or **Give item**. No cable room is needed, and your partner has to say yes. A Pokémon that evolves by trading evolves. Items go one at a time. Key items and HMs cannot be given, nor can a Pokémon holding Mail or your last one able to battle; if your partner has no room, nothing moves. Both games are saved after a trade or a gift. The two of you always play the same game, so you cannot trade between FireRed and LeafGreen, or with a cartridge or another program. **Trades with the partner** in the settings can limit this or turn it off.
- **Continue my game:** with separate stories, talk to your partner and pick it to offer the story of your saved game. If they accept, they go on from there with their own team, boxes, money, Pokédex and trainer. They keep their bag too, except that story items change to match the story. Single battles you already did, such as a Snorlax, a Sudowoodo or an Electrode, do not come with it. It is for two players on the same version, both in a Pokémon Center, and not in Radical Red. If each story has scenes the other lacks, use **Reunite**.
- Trainer battles are double battles, one Pokémon each. "Link standby..." means the game is waiting for your partner; give it a few seconds.
- If a connection drops in a pair battle, the battle is cancelled for both players and nobody loses anything.
- If your partner leaves the app for a moment (to read a message, for example), the game tells you, and the partner line says "away" until they are back.
- A black screen or the word "waiting" usually means the other device is busy with its own part (for example, the two intros of Radical Red do not run at the same speed). Wait a few seconds.
- The **x1 / x2 / x3 / x4 / x8** button next to the touch keys makes the game run faster, one step per tap. x8 needs a fast device: one that cannot keep up goes back to x4 by itself. The battles you fight alone run at that speed too. It goes back to x1 in pair battles, in the bag and other full-screen menus of the field, in shared scenes, and when your partner waits for you. While two players can see each other, both run at the slower of their two speeds.
- **The tether.** Under **Settings > Rules > Common settings > Story and progress**, the **Tether** keeps the two players close: nobody can walk more than the number of tiles you pick (2 to 12) away from the other, but anyone can step back. Doors and map changes take the partner along. In a game for two, if you went through a door or stairs first and your partner is busy, hold B to go back. And if the tether stays stretched for a while, the Menu offers **Go to my partner**.
- **We are stuck** (from 0.1.0-alpha.3 on; **I am stuck** when you play alone). In the **Menu** during the game. The page says what the game is waiting for, when the app can tell, and lists things to try, the least costly first: answer an invitation or a request, stand together and try again, **Go to my partner**, look at **Story moments**, go back to your last joint save (both games go back; nothing loads until you choose **Load**), close the game and choose **Continue**. None of them is sure to work. **Tell us what happened** opens the problem report; nothing is sent by itself.
- **Route guide**, in the **Menu**, shows the map you are on: its items, wild Pokémon, shops and gifts. Everything stays hidden as "?" until you tap it, or press **Reveal all**.
- **Achievements**, in the **Menu**, lists what you have unlocked. It is experimental: it has not been checked over a long real game. You can turn it off under **Settings > My game**.
- **Playing the shared game without your partner.** Once your pair's game is past the starter and the first battle, **My games** on the guest's device offers **Play alone** for it, as the host can already do. The story of the pair waits.

### Voice chat (experimental, PC only for now)

In a game across two devices you can talk to each other: turn it on in **Settings**, under **Network**. While someone is talking, a small box over the game names them, and it says when your own microphone is being sent. The Room page of the Menu lists the other players as talking or silent. To hide the box, turn off **Show who is talking** next to the other voice settings.

## Two or three players on one PC

Playing with three players and the one-window view are **experimental**.

On a PC you can play together on one screen, with two game pads, or with one pad and the keyboard:

1. From the main screen, press **New game** and pick **Two players in one window**. If you already have a saved game together, it is in **Settings > Controls > Controller**, not during a game. The window splits in two halves, side by side or stacked (choose the **Layout**, or leave it on **Auto**). **F9** hides and shows the panel.
2. Each pad is given a half by itself. If they are the wrong way round, press **Assign controllers**, then press a button on each pad when the panel asks for that player.
3. Choose which half the **Keyboard** drives, and whether the **Sound** comes from one half or from **Both**.
4. Pick the game in the lobby if the app asks for it, then **Play together on this PC** starts a local game between the two halves, with nothing to scan or type. **Quit both** saves and closes them.
5. For a third player, press **Add a third player** before **Play together on this PC**: the room is made for the players already in. The button that closes them all is then **Quit all**.

Each half keeps its own settings and saves.

**Two separate windows** of the app on one PC share the pads this way: the first window listens to every pad. A second or third window listens to no pad until you open its **Settings > Controls > Controller** and tick one for it; a short notice on that window says so. A pad ticked in a later window stops playing in the first one.

**One view** is the other way to share the screen. Press F9 in the two-player window and choose **One view** next to **On screen** (the default stays **Split screen**).

- Player 1's game fills the window, and the other players appear in it as their characters, walking, running, riding and surfing as in their own game.
- A small window for a player opens only while that player needs their own screen (a menu, a sign or a conversation, another map, a battle of their own), and goes away when they are done. On a wide window it is a column at the side; on a small one it is a corner window over Player 1's picture.
- In a battle the window splits equally.
- With three players there are two small windows and, in a battle of two with a third waiting, a small tile along the bottom that shows the fight.
- A phone player's own screen is on the phone, so it never takes a window here.

For the screen-box **Tether shape**, see **Settings > Rules > Common settings > Story and progress**.

## Play with your phone

**Experimental.** Any phone with a browser can be a pad for Tetherwalk on a PC, and it shows the game too. There is nothing to install on the phone. The game itself runs on the PC: a phone, an iPhone included, is only the controller.

1. Put the PC and the phone on the **same home Wi-Fi** (not a guest network). The first time, the PC's firewall may ask to allow Tetherwalk: allow it on private networks.
2. On the PC open **Settings > Controls > Controller** and press **Add a phone player**. A QR code and a link appear.
3. On the phone, scan the QR with the camera, or type the link into the browser. Then tap **Tap to play** (the page follows the phone's language).
4. The QR closes by itself. Pick your place with the phone: the D-pad moves, **A** accepts, **B** goes back. The phone shows the game above the keys, or between them when you turn it sideways, and plays its sound; that player's sound leaves the PC's speakers.

**No camera, or the link does not open?** Open the address shown under the QR without the part after `#`, and type the 4-character **code** shown on the PC. After three wrong codes the PC makes a new one, and that phone has to wait a moment before its next code counts (longer each time); the page says how long.

**Playing alone first.** If Player 1 is in **Play alone** and a phone is added, the phone joins that game as the partner, and the game keeps being saved as a solo game. This is intended.

**Menu and panels.** Hold **Start** and **Select** for about a second to open the game's Menu: it shows on the phone and you steer it with the same keys. The **60** button on the picture switches to **30** pictures a second; use it on a weak Wi-Fi (the game does not slow down).

**Home Screen icon.** You can add the page to the Home Screen (iPhone: Share > Add to Home Screen; Android: Install). Open the link once and tap to play before you add it: the icon then reconnects by itself for about two hours, with no QR.

**iPhone limits.** On an iPhone this page is the whole thing: the app does not run there.

- Safari cannot make a browser tab fullscreen. The Home Screen icon opens without Safari's bars, so use it for that.
- The ring/silent switch can mute the sound. The page works around it on recent iOS; if you hear nothing, flip the switch to ring or turn the volume up and tap the screen once.

Android Chrome goes fullscreen on the first tap.

**If it disconnects.** A locked screen, flight mode or weak Wi-Fi only pauses that player: nothing stays pressed, and the page reconnects by itself when it is back (tap once if the sound does not return). If it does not, open the link again or use the code.

**Ending it.** **Disconnect phone** (**Settings > Controls > Controller**) drops the phone and makes a new link and code; the place stays open for another phone. **Remove phone player** ends that player's game and gives the window back. Only one phone can use a place at a time: a second phone is told that another one already plays there and what to do, and it joins by itself once the place is free.

Playing from another home through the link is not available yet.

## Settings and profiles

Open **Settings** from the main screen, or from the Menu while you play. It lists the basic options first: switch the level at the top to **Advanced** to see the rest, such as the **Tether**. These change the game:

- **Common settings:** the rules of the pair: how the story is shared, pair battles, wild Pokémon, experience, money, items, difficulty and, if you want them, challenges such as Nuzlocke (they start off). They do not mark your save.
- **My game:** what is yours only, in every save file you play: text speed, battle animations, skin tone, auto-run, game speed (fast-forward) and achievements. It needs no yes from your partner.
- **Convenience:** things such as infinite Repel, healing the party and opening the PC from anywhere. These appear as buttons in the app's Menu. They do not mark your save.
- **Cheats:** things that create resources from nothing. You must type "enable cheat mode" and accept a warning, and your save is **permanently marked**.

**Finding and comfort.** **Search settings** at the top of Settings finds an option by a word, also by everyday ones such as "faster" or "skip". **Settings > General** has **Theme**, **Contrast**, **UI size** and **Reduce motion**. **Settings > Picture and sound** has **Picture size**, **Picture edges**, **Keep the screen on while playing** and **Mute the game while this window is in the background**. **Vibrate on press** is under **Settings > Controls > Touch controls**.

The other parts (overlays, extras, touch controls, controller, picture and sound, partner, language) change how the app looks and behaves on your own device. They never reach your partner or the game.

The starting settings of a new game are chosen under **Settings > Rules** (with the level set to **Advanced**) or on the **New game** screen.

**Who decides:** the host's choice applies to the room. When a guest changes a shared rule, the host has to accept the request. Some options do not exist in some games; the app simply leaves them out.

**Profiles** are ready-made sets of rules, and using one is optional. Open **Settings > Rules > Common settings > Profiles**, pick one and tap **Apply profile...**; the app lists what will change and asks first. There are profiles for a relaxed game, a harder one, Soul Link and the best-known challenges (Nuzlocke, Hardcore Nuzlocke, Randomlocke, Monolocke, IronMON). The card shows "In effect: ..." and says "with changes" if you edit something by hand afterwards. Apply a profile **before** you start playing, or with your partner present: each rule that changes reaches them as a request they must accept.

**The randomizer.** The app's own randomizer is offered on Emerald, FireRed and LeafGreen, in every language the app supports, and on Radical Red (see below). It shuffles wild Pokémon, starters, trainers, abilities, types, moves, TMs, evolutions, base stats and ground items, and both players get the same result from the room's seed. Set it up in Settings, among the pair's rules, before the game has started: once the game has its first Pokémon, the options are locked and a change is refused with "The randomizer is fixed once the game has started". Pick a randomizer profile (for example Classic randomizer, Chaos or Randomlocke), or set the options by hand.

With the randomizer on, nothing guarantees that a species you can find learns every HM. If you get stuck there, turn on **HMs from the bag**, also in the middle of a game: with the badge, Cut, Rock Smash, Strength, Surf, Waterfall and Dive work with the HM in the bag.

**Radical Red has two randomizers, and only one acts at a time.** Unless you say otherwise it is the game's own, in its new-game menu: the host turns it on, and the guest joins the room **before** pressing NEW GAME and receives the host's randomizer. To use the app's instead, turn on **The mod's randomizer instead of the game's**, among the pair's rules, **before your first Pokémon**: the game's own is then switched off and the app's options take its place. The profiles made only of randomizer options (such as Randomlocke) show up in Settings once it is on; the **New game** screen does not list them. A game already started keeps the randomizer it began with, and a change is refused. On Radical Red the app's randomizer leaves out moves and TMs, gift and static Pokémon, in-game trades, shops, trainers' evolution and the chosen starters.

**The room code stays off the screen.** The status band at the top of the game (**Settings > On screen > Overlays**, **Status band during play**) shows only "Partner: connected". The room code appears there only if you turn on **Room code in the status band** (off by default, so a stream does not show it). The code is always on the Room page of the Menu, where you need it to pair. Notices never print it. An older setting that showed the code in the band is reset to off once.

Each player chooses the app's **Language** (automatic, or one of the list) and the **UI size** (Small, Normal, Large) for their own device. If a notice covers the invitation, set the Overlays size to Normal.

**Invitation links on a PC** (Windows and Linux; from 0.1.0-alpha.3 on). Turn on **Open invitation links with Tetherwalk** (**Settings > General**; off until you do) and a clicked `tetherwalk://` link opens the app with the room filled in; you still press **Join**. It applies to your user on that computer only, and turning it off removes what the app added, so turn it off before you delete the app.

## Controls

- **Touch:** the on-screen keys (D-pad or stick, A, B, L, R, Select, Start) appear over the game. In **Settings > Controls > Touch controls** you can change the style, size, opacity and position of each key (**Edit layout**). Double-tapping the game picture opens the app's Menu, and so do the small handle at the top and the Android back button. In the layout editor, drag a key to move it, and turn the phone to edit the other layout.
- **Controller:** Xbox, PlayStation and 8BitDo pads and most others work over USB or Bluetooth; connect it as you would for any other app. In **Settings > Controls > Controller** you can assign any button.
  - By default the buttons are placed like on a Game Boy Advance, the Nintendo way: the right-hand button is A and the bottom one is B, so Circle accepts and Cross goes back.
  - You can switch to the Sony and Xbox way (the labels printed on your pad), where Cross accepts and Circle goes back.
  - While a controller is in use the touch keys hide; touching the screen shows them again. Holding Select and Start together for about a second opens the Menu.
- **Keyboard (PC):** arrows move; X is A, Z is B, S is R, A is L, Enter is Start, Backspace is Select; Tab changes speed (you can change that key in **Settings > Controls > Controller**). Holding Space (or the right trigger of a controller) runs the game as fast as it can for as long as you hold it, without changing the speed you chose; both can be changed in the same place.
- **FireRed and LeafGreen open their own help screen with L or R**, the A and S keys of a keyboard. B (the Z key) closes it; the first time it greets you, and there you press A (the X key) before B. Co-op waits meanwhile, and your partner's game goes on. To stop it opening, choose **LR** or **L=A** under **BUTTON MODE** in the game's own OPTION menu.
- **Quick signals:** with them on and a partner connected, 1 sends "Come here" and 2 sends "Wait" straight from the game, without the Menu. Keys and controller buttons can be chosen in the same place; the controller has none to start with.
- **Every key and button:** **F1** on a PC, or **Settings > Controls > Controller > Keys and buttons list**, shows them all as you have them set now. A phone shows what applies to it.
- **Sound and window:** in **Settings > Picture and sound** each window picks its own sound output (for example one window on the TV and one on the headphones), can be muted and has its own volume; the Menu also has a **Mute this window** button (on a phone, **Mute the sound**: everything the app plays, voice chat included). Each window remembers its own choice. On a PC, **F11** switches full screen on and off (the **Full screen** setting remembers it), and the window opens where and as big as you left it.
- **Save a picture:** the Menu's **Save a picture** button (**F12** on a PC) keeps the game's picture as a PNG: in `Pictures/Tetherwalk` on a PC; on Android it lands in Downloads and the share sheet opens.
- **Save a clip:** the Menu's **Save a clip** button (**Shift+F12** on a PC) keeps the last 15 seconds of your own game as an animated GIF, **without sound**, in the same place as the pictures. The last seconds stay in memory only; nothing is written until you ask. **Settings > Picture and sound > Clips of the last moments, without sound** chooses Off, 15 or 30 seconds (a phone starts with Off, to save memory). Making the file takes a few seconds and you can keep playing.
- **Without a mouse:** the whole app works with only a keyboard (arrows or Tab to move, Enter to choose, Esc to go back) or only a controller (the D-pad or left stick to move, A to choose, B to go back). On a page with nothing left to select, up and down scroll the text. Closing a screen puts you back on the button that opened it.
- **Writing with a controller** (a name, a code, an address): select the field and press A, and the app's own keyboard opens. B closes it and **Done** (or Start) finishes. It writes Latin letters, digits and a few signs. B also closes the file window of the app. With a keyboard, Enter on a field starts writing and Tab leaves it.
- **Screen reader:** the app's buttons, options and pages say their names to the system's screen reader (TalkBack, NVDA, Orca). The game's own picture is not read. This has only been checked by automatic tests, not yet with a real reader.
- Lists and drop-downs move with your finger; they only choose something when you tap an option. Turn on automatic rotation on your phone: the app rearranges itself in portrait.

## Screen filters and borders

From 0.1.0-alpha.2 on. Both are off until you choose one, and both change only what **your** screen shows: the game, your save and your partner's screen stay as they are. Saved pictures and clips are not filtered and have no border.

- **A screen filter:** **Settings > Picture and sound > Screen filter.** Pick LCD grid, Scanlines, Softer pixels, GBA screen colors or Warmer light, and set how strong it is.
- **A border around the game:** on the same page, tap **Borders**, then **Add a border** and choose a picture (PNG, JPG or WebP) or a `.zip` with a full-screen RetroArch overlay. It is turned on at once. There you can also preview, rename, turn off or delete each one, and use one in a single game. A picture with a see-through window in the middle is lined up so that the window matches the game; one without it fills the screen behind the game. Buttons drawn inside an overlay do nothing.

The border never covers the game or the touch keys. It shows where there is free room around the picture: on a wide screen or a phone held sideways, not on a phone held upright. A border made for a television may not line up exactly: check it with **Preview**. Tetherwalk does not include any borders; use files you are allowed to use.

## Updating

Both devices must run the same build to play together. You can see the version under **Settings > About** and at the bottom of the main screen. If the app warns about different versions ("update both devices"), shared games stay off until the versions match.

**By hand:** download the new file from the *Releases* page and install it over the old one. On Android, installing a newer APK from that page over the old app normally keeps your data, but make a copy of your saves first. On Windows and Linux, unpack the new folder and run it from there: your games, saves and settings are kept outside that folder.

**From the app:** a build can check for updates by itself, but only if it was made with an update source. **Settings > About > Check for updates** tells you: if it says "Updates are not set up in this build", this one never asks anybody, and nothing updates on its own. Compare the newest build number on the *Releases* page with your version.

Where a source is set:

1. The app asks once each time it starts (0.1.0-alpha.1 does not: there, use the button), on the main screen and never during a game, and offers the update with **Update** and **Later**. On Android and Windows nothing is downloaded until you press **Update**. On Linux, from 0.1.0-alpha.3 on, the card has **Open the download page** instead, with the address written in it: the app downloads and installs nothing there, so unpack the new folder yourself. Earlier versions do not check on Linux: look at the *Releases* page.
2. While it downloads, the box shows how much has arrived, and **Cancel** stops it. A slow line is fine: the download only gives up after half a minute with nothing new.
3. The app checks the file, and you finish the install yourself. On Android the system installer asks you; the first time you may be sent to a page to allow Tetherwalk to install apps, after which you press **Update** again. On Windows you press **Restart now**.

These automatic steps have not been tried on a real phone or a real Windows PC yet.

**Updating from 0.1.0-alpha.1.** Saves, save files, their automatic copies, settings, controls and recent partners are kept. The first time you open the newer app, one card says what changed (never on a first install). Things to know about the older app:

- It never announces a new version by itself. Look on the Releases page, or tap **Settings > About > Check for updates**.
- Its update box shows the start of the release page as plain text, asterisks included. Press **Update** as usual.
- Its download gives up after two minutes in all. On a slow line, download the file from the Releases page and install it over the app.
- It does not open invitation links, and pasting one into its code box does not work. Update first, then tap the link again.
- **Update both devices.** A game between the old and the new app says your partner has another version, and trades, gifts and shared saves stay off.
- Going back to the old app keeps your saves and save files. It does not know "The whole party" for Experience and may replace it with its default, and it shows the system language if you picked one of the five new ones.

## Streaming from a phone or tablet

Before you go live, read [A warning before you stream](#a-warning-before-you-stream).

A phone has no OBS and no OBS page. Every streaming app on Android can share your screen, so Tetherwalk draws a **streamer panel** on its own screen: both teams (icons, levels, HP bars), badges, the fallen and, with the lives rule, the lives. Whatever you share carries it to your viewers, in any app, with no address to paste and nothing to install.

**Turn it on:** **Settings > Overlays**, at the end of the page, **Streamer panel**. It is off until you turn it on. There you choose:

- whose game it shows: both players, only yours, or only your partner's;
- the full layout (names, levels and HP bars) or the compact one (small icons and the counters);
- three optional texts: a **title** (for example Soul Link Nuzlocke), a **name** for the panel instead of "You", and a **call-to-action band** (for example Subscribe). They are plain text, up to 32 characters, and they are yours: type nothing and nothing is shown.

The panel never makes the game picture smaller and never moves your other boxes. Held upright, it sits between the picture and the touch keys; turned sideways, in a corner of the picture. If a game's Pokémon icons cannot be read, the panel draws empty squares where they go; levels, bars and counters still show. While a controller is in use the touch keys hide and the panel uses their room. Touching the screen brings the keys back.

**Go live.** Start the game, and start the live from your streaming app only once the game itself is on screen: the screens before it and the game's Menu show the room code. Or turn on **Hide codes on screen** first (below). Tetherwalk does not stream by itself: it only puts the panel on the screen you share. Which of these your account can use, and what it must have first (followers, age, region, a verified channel), is decided by each platform and changes often: **check in the app**. Tetherwalk names no number.

- **TikTok:** LIVE > Mobile Gaming, then pick Tetherwalk as the game or app to show. Whether Mobile Gaming is open to your account: check in the app.
- **YouTube:** in the YouTube app, start a live stream and choose **Screencast**. Whether your channel can stream from a phone: check in the app.
- **Twitch:** the Twitch app has its own mobile game broadcasting. Whether it is open to your account and your phone: check in the app.
- **PRISM Live Studio** and **Streamlabs:** both capture the phone's screen and send it to a platform (PRISM's screen mode, Streamlabs' screen capture). Which platforms and options your version offers: check in the app. Their web widgets cannot show Tetherwalk's OBS page, because the phone has none: use the panel.

**Share only Tetherwalk (Android 14 and newer).** When the capture asks what to share, choose to share **one app** and pick Tetherwalk. Then your notifications, other apps and the status bar stay off the stream. Not every phone or streaming app shows that choice, and the words differ: check in the app. If you can only share the whole screen, read the next point twice.

**Do Not Disturb.** If the whole screen is shared, anything that pops up (messages, calls, alarms) goes on air with it. Turn on Do Not Disturb before you go live, and keep the screen awake: a locked screen can stop the capture.

**Check it from the viewer's side once.** The platform draws its own comments and buttons over your picture, usually on the lower part and the right edge. Go live for a minute (or open a test live if the app has one) and look from a second device. If the panel is covered, switch to the compact layout, plug in a controller, or turn the phone sideways.

**Privacy.** This is about the panel only, not the rest of the screen you share. The panel uses the same filter as the OBS page: no room code, and no real names. It shows "You" and "Partner" unless you type a name for the panel. It is drawn on your own screen and leaves the phone only through the capture you start. It asks your partner for nothing beyond what the OBS page already asks.

**Hide codes on screen.** The app shows the room code, the join QR code, addresses and the Wi-Fi name and password before the game and in its Menu. Turn on **Hide codes on screen** (**Settings > General**, also in the **Streamer panel** section and on the **OBS view** page; off by default; from 0.1.0-alpha.3 on):

- They show as dots, with a plain box instead of each QR code. Fields where you type a code or an address show dots too.
- **Show** beside them uncovers them until you press **Hide** or leave the screen. The status band and the notices have no **Show**: there the room code stays dots.
- Copy buttons still copy the real value.
- It is this device's setting only, and it does not touch the game picture: whatever the game itself draws is still shared.

## A warning before you stream

Tetherwalk is a modified-game setup, and some platforms do not accept that. Nintendo's content guidelines for online video exclude content that
"involves illegally copied or modified game software" or that uses emulators. Because Tetherwalk runs a game inside an emulator and changes it
while it runs, a stream of it may be flagged, muted, demonetised or struck, and your channel is the one that takes it. The risk is yours, not the
project's, and nobody here can tell you how a given platform or rights holder will treat your stream. This is not legal advice; read the
current rules of the platform you use, and of the game's publisher, before you go live.

## Streaming with OBS (PC)

Before you go live, read [A warning before you stream](#a-warning-before-you-stream).

The PC app can show your game to a streaming program: **Settings > OBS view**. It is off until you turn it on. Shortest way: do step 1, pick your look, then let [Prepare OBS](#prepare-obs-sets-up-the-scene-for-you) build the scene. By hand:

1. Turn on **Serve the OBS view on this computer**. The page is served on this computer only (`127.0.0.1`), is read-only and sends nothing out.
2. Under **Addresses to paste into OBS**, press **Copy** next to a view (parties, Soul Link pairs, graveyard, progress, the whole scene, the route guide).
3. In OBS: **Sources > + > Browser**, paste the address, set the size, and leave "Shutdown source when not visible" off.

The OBS page never shows the room code, your name or your partner's name unless you turn them on in the **Privacy** part of the page.

**Your game capture is different:** it shows everything in the app window. Before the game, and in its Menu, that can be the room code, the QR code, your address and the Wi-Fi password. Put the capture on air only while the game itself is on screen (until then, show another OBS scene), or turn on **Hide codes on screen** (on the same page, under **Privacy**; see [above](#streaming-from-a-phone-or-tablet)).

Most choices on the page travel inside the address: after changing the look, a title or what is shown, press **Copy** again and paste the new address in OBS, or press **Prepare OBS** again. The **Privacy** switches apply at once. If another program uses the port, pick another one on the same page. The Android app has no OBS page: use the streamer panel.

### Placing your game capture in the whole scene

The whole scene (1920 x 1080) draws a frame labelled **Game**; your game capture goes exactly there.

1. Add the Browser source for the scene at **1920 x 1080**, scale 1, at position 0, 0 on a 1920 x 1080 canvas.
2. Put the game capture **under** it in the source list (with the default transparent background, the game shows through the frame).
3. Right-click the game capture > **Transform > Edit Transform...**, set the bounding box type to **Scale to inner bounds** (the picture keeps its 3:2 shape) and type these values:

| Scene | Position X, Y | Size (width x height) |
|---|---|---|
| Whole scene, 1920 x 1080 | 14, 84 | 1280 x 853 |
| The same with **Webcam on the left** | 626, 84 | 1280 x 853 |
| The same with **Two screens** (DS) | 14, 84 | 1024 x 768 |
| The same with **Two screens** and **Webcam on the left** | 882, 84 | 1024 x 768 |
| Vertical scene, 1080 x 1920 | 0, 0 | 1080 x 720 |

These are the frame's own pixels at scale 1 (the frame is 80 x 53.33 rem, 1 rem = 16 px, with a 0.9 rem margin and a 3.6 rem title row above it). If you change the page's **Scale**, every number scales with it. A GBA picture is 240 x 160, so 1280 x 853 is 5.33 times its size: right-click the game capture > **Scale Filtering > Point** to keep the pixels sharp.

**Capturing the game window.** If you capture the Tetherwalk window with **Window Capture**, open its properties and set **Capture Method** to **Windows 10 (1903 and up)**. With the default **Automatic**, the picture of the game window can come out garbled.

### Vertical scene (TikTok LIVE Studio and other vertical streams)

For a vertical stream (an OBS canvas of 1080 x 1920, or TikTok LIVE Studio through OBS), the OBS page has a second address under the whole scene: **Whole scene, vertical (1080 x 1920 ...)**.

1. In OBS set the canvas to 1080 x 1920 (**Settings > Video**).
2. **Sources > + > Browser**, paste the vertical address, set the size to **1080 x 1920**, and leave "Shutdown source when not visible" off.
3. Put your game capture over the framed area at the top (**1080 x 720**, position 0, 0: see the table above) and your webcam over the second frame, under it. Below come the lives, the fallen, both teams and your call to action.

It follows the same choices as the normal scene (style, colors, theme pack, skin, **Webcam on the left**, **Two screens**, your title, name and call to action). The normal scene stays as it was. To send a vertical OBS picture to TikTok, LIVE Studio can take OBS through the OBS Virtual Camera; whether your account can stream that way and how LIVE Studio asks for it: check in the app.

### Prepare OBS (sets up the scene for you)

The app can build the scene in OBS for you: **Settings > OBS view > Prepare OBS**. It needs OBS 28 or newer (OBS 27 and older do not have the WebSocket server this uses).

1. If you want a Pokélink theme, turn it on first and copy its address (see [Pokélink themes](#pokélink-themes-the-graphic-option)).
2. In OBS open **Tools > WebSocket Server Settings**, tick **Enable WebSocket server**, and note the **Server Port** (4455 by default). If you tick **Enable Authentication**, pick a password.
3. In the app, type the same port and, if you set one, the password. The password is kept only while the app is open and is never saved to disk: type it again next time.
4. Press **Find cameras** and pick your camera, or leave **No camera**. Pick where the camera goes (a corner of the game frame, or the side), the canvas (**Landscape** 1920 x 1080 or **Vertical** 1080 x 1920; set the same canvas in OBS under **Settings > Video**) and, if you use one, the address of a Pokélink theme.
5. Press **Prepare OBS**. Your viewers see what it captures (your whole app window and your camera): if the scene is already live, they are on air at once.
6. In OBS, click that scene in the **Scenes** list to show it, once the game itself is on screen.

The app makes a scene called **Tetherwalk** (**Tetherwalk vertical** for the vertical canvas) with, from bottom to top: a capture of the Tetherwalk window, your camera, the Tetherwalk overlay and, if you gave one, the theme. Each is placed and sized to fit the overlay's frames.

- Start the game before pressing the button so the app can find its window; if it cannot, the capture is still made and you pick the window in its properties.
- The button is safe to press again after you change a choice: it updates its own four sources (named `Tetherwalk game`, `Tetherwalk camera`, `Tetherwalk overlay`, `Tetherwalk theme`, or `Tetherwalk vertical ...`) and never makes a second copy.
- It does not touch any other source or scene of yours and never deletes anything: a camera or theme you no longer want is only switched off. If you moved or resized one of its sources, pressing the button puts it back.
- If a source of yours already has one of those names, the app stops and tells you instead of changing it.
- The page's **Size** option is not used (the scene is always built at scale 1). A canvas of the right shape but another size (1280 x 720) is scaled for you; any other shape is refused with both sizes.

### Showing a phone's game on a PC

If you play on a phone and stream from a PC (or your partner does), the PC needs the phone's picture as a source.

- **Mirror the screen into OBS.** A free program such as scrcpy shows the phone's screen in a window on the PC, by USB cable or over Wi-Fi; add that window to OBS with **Window Capture** and place it in the game zone of the vertical scene. Setting it up is scrcpy's own matter: follow its instructions.
- **Cast into TikTok LIVE Studio.** LIVE Studio can take your phone's screen as a source (a cast source), by cable or wirelessly. Whether it is open to your account and how it is set up: check in the app.

The phone's streamer panel is drawn into the mirrored picture, so it appears there too. If you also use the OBS page, it comes from the app on the PC, which already knows both teams; you do not need both.

### Skins

**Skin** (the first choice under **Look**) changes the whole look with one click: style, drawing, colors, theme pack and slot shape. The built-in skins are Default (the look as it always was), Retro, Studio, Casino, Neon and Paper. The options below the skin then refine it, and the address you copy carries only what differs from the skin.

**Make your own skin:**

1. Make a folder named after your skin inside the skins folder. The page prints the exact path under the skin choice (it is called `obs-skins` and sits in the app's data folder). The name uses lower-case letters, digits and dashes, 1 to 24 characters, for example `obs-skins/mine/`.
2. Put a file `skin.css` in it (up to 64 KB). It is added after the app's own style, and the page gets the class `skin-<name>` on its `body`, so you can restyle anything.
3. Optional: up to 16 PNG files (each up to 2 MB, names with letters, digits, dashes and underscores) that your CSS uses, for example `url(/skin/mine/frame.png)`.
4. Open the skin choice again and pick it from the list (**Your own skins**).

**Import a theme (no files to move by hand).** Under the skin choice, **Import a theme (.zip or .png)...** opens your system's file window: pick a `.zip` made of `skin.css` and PNG pictures, or a single `.png`. It becomes a skin of its own and is selected at once. **Import a theme folder...** does the same with a folder, and **Open the themes folder** opens the skins folder in your file manager.

- Everything is checked first, nothing is saved if anything is wrong, and the page says why.
- Only `skin.css` (up to 64 KB) and up to 16 PNG files (each up to 2 MB) are accepted, with the names described above, all at the top level of the zip or folder.
- Scripts, other file types, sub-folders and paths that try to leave the folder are refused.
- An import never replaces a skin you already have: a name that is taken becomes `name-2`, `name-3` and so on.
- After importing, copy the OBS address again: it now carries the skin.

**Put your own frame over the scene, without writing CSS.** Put a transparent PNG named `frame.png` in your skin's folder (or import a single `.png`: it becomes `frame.png`). The scene view draws it over everything, at the size of the scene.

- Normal scene: make it **1920 x 1080**. Leave the area of your game capture (and any data panel you want to see) transparent. The rectangles are in the table above: for example 14, 84, 1280 x 853 in the whole scene.
- Vertical scene: make a second picture named `frame-vertical.png`, **1080 x 1920**, with the game rectangle at 0, 0, 1080 x 720. Without that file the vertical scene shows no picture frame.
- **Your frame picture** (a choice under the skin) says how it is used: **On top of our frame** keeps Tetherwalk's own frame and panels and draws yours over them; **Instead of our frame** hides Tetherwalk's own frame borders and background, so only your picture and the data panels remain. The choice is carried in the address you copy.
- If the picture is missing or cannot be loaded, the scene stays as it is and the default frame stays.

Tetherwalk ships no Pokémon, Nintendo or Pokélink art, and nothing in a theme you import is checked for rights: you must have the right to use a theme or picture made by someone else. Only CSS and PNG are served. There is no script, no remote address and no other file type: a skin can change how the page looks, never what it does. The files stay on your computer, are served on `127.0.0.1` only and are never sent to your partner.

### Pokélink themes (the graphic option)

Tetherwalk's own OBS view stays simple on purpose. If you want richer art, use Pokélink's own themes: Tetherwalk feeds them. [Pokélink](https://pokelink.app) is a free fan-made streaming tool by the Pokélink team, with a library of browser-source themes (hosted at `assets.pokelink.xyz`). Tetherwalk can send your co-op game to those themes, so a theme can show **both** players' parties, badges and graveyard. No Pokélink program is needed. You do not need to copy a theme anywhere: add it to OBS as a separate Browser source on top of (or beside) the Tetherwalk scene.

The switch is in **Settings > OBS view**, under the Pokélink heading, and the alpha offers it. Checked in OBS 33: the basic card (`users=P1`) and the mass multiplayer theme both show the team.

1. Turn on the OBS view (above), then turn on **Let Pokélink themes read the OBS view**. It is off by default.
2. The page now shows three addresses, each with a **Copy** button: the *basic card* theme for you (`users=P1`), the same for your partner (`users=P2`), and the *mass multiplayer* theme, which shows both players in one source. They look like `https://assets.pokelink.xyz/v2/themes/basic-card/?server=127.0.0.1&port=38125&users=P1&useLocalSprites=true`.
3. In OBS add a Browser source for each address you want (two sources for the basic card, or one for the mass multiplayer theme) and keep "Shutdown source when not visible" off.
4. If you turned on **Show names for the players**, the addresses carry those names instead of P1 and P2: copy them again after changing a name.

The *basic card* shows one player's party with each Pokémon's picture, name, level, types and held item (add `&hp=true` to the address for the HP bar). The *mass multiplayer* theme shows, for each player, the party's icons, the badge count and the number of fallen. What a card leaves out (a status condition, for one) is the theme's choice. An egg shows as an egg, without saying what will hatch. On Radical Red, a Pokémon newer than Ruby and Sapphire shows the game's small icon on the basic card.

Types and natures are sent to the themes for FireRed, LeafGreen and Emerald; on a ROM hack a theme's type badges stay empty, because the hack's own type names are not read. Moves, stats and abilities are not sent. The page says how many themes are connected and, if a theme was refused, why (a newer Pokélink format, a page that is not allowed, too many sources). Only Pokélink's own site may connect. A theme saved as a file on your computer connects only if you also turn on **Also let a theme saved as a file on this device read the OBS view** (off by default). The server answers on `127.0.0.1` only and caps the sources at eight.

Pokélink (pokelink.app) is made by the Pokélink team. The themes, their art and the Pokélink name belong to Pokélink and their theme authors; Tetherwalk is not made by the Pokélink team and includes none of their code or art.

**Privacy:** a Pokélink theme is a page from Pokélink's own server; it loads its own scripts (fonts, analytics, error reporting). Tetherwalk sends it only what the OBS view shows, on your own computer, and never the room code. The address itself goes to Pokélink's server: with **Show names for the players** on, the names you typed are part of it, so use names you do not mind sharing. Lives and Soul Link pairs are not part of Pokélink themes: only the OBS view itself shows them.

## If something goes wrong

1. Write down what you were doing and roughly when.
2. If the app closed by itself, the main screen shows a notice with **See what happened**.
3. Always say the **version number** (**Settings > About**, or the bottom of the main screen).
4. **Report a bug** on the project's GitHub Issues page (Issues > New issue > Bug report): it asks for the steps, the device, the game and the version. **Do not attach a ROM, a patch or a save** to a public report.
5. Open **Settings > About > Public report**: it shows a text with the version, your settings and the last lines of the log, and **no saves, no ROM, no names and no addresses**. Read it, press **Copy the public report**, then **Open the bug form** and paste it there (the form opens in your browser; the app sends nothing itself). Write what happened in your own words too.
6. **An idea or a question?** Use GitHub Discussions.

**Windows: "This app cannot run the game".** The app opened, but the part that runs the game (a `.dll` file beside `Tetherwalk.exe`) did not load.

1. Close the app, unzip the whole download into a new folder and run `Tetherwalk.exe` there.
2. If it still happens, Windows may have taken or blocked the file: this version is not signed, and Smart App Control (Windows 11) cannot let one program through. **Protection history**, in Windows Security, shows what was taken away.
3. **Do not turn off any protection for this app.** Play on another PC, on Linux or on Android, and report it.

This version has no private report: nothing that holds your saves can be exported for a report, so GitHub Issues is the only route.

## Frequently asked questions

**The app says my file is not a supported ROM.** The app accepts the games on [the list](#games-you-can-pick), and Radical Red needs that exact base game (from 0.1.0-alpha.3 on, a Radical Red 4.1 file that is already patched is taken as it is). Any other cartridge is refused; the message lists what is accepted. From 0.1.0-alpha.2 on, a modified version of a supported game can be added as a [modified game](#modified-games). In 0.1.0-alpha.1 the file must be an unmodified original.

**Do both of us need the ROM?** Yes. Each device needs its own copy of the game (and the patch, for Radical Red). Nothing is sent between you except the co-op messages.

**Do we need internet?** Not side by side: the two devices talk to each other directly, over your home Wi-Fi or over the hotspot that a phone opens, and playing uses no mobile data. You need internet to download the app, and to play [from two homes](#playing-from-two-different-homes).

**Can we stop and go on another day?** Yes. Save, and close the game when you like. Next time, both open the app and tap **Continue** on the game's card. The device that created the game hosts it again and the other one looks for it. If you play on a phone's hotspot, scan its code again.

**One of us is further on. Can we still play together?** Yes. When you connect, the story goes on from whoever is further: the other gets the badges, events and key items they were missing. Teams and levels stay as they are, so whoever is behind may need to train a little. If one of you has not started yet, begin a new game together instead.

**Do we both get the gifts and the legendary Pokémon?** Yes. As you play together, the items on the ground, the gifts and the legendary Pokémon are there for each of you. The exception is a choice of one among several, like the first Pokémon: each of you takes a different one. The setting **Unique legendaries** can leave each legendary for only one of you.

**Can we battle each other?** Yes, once you are both Champion: meet in your home town and invite each other to the **Final Duel**. Until then you fight on the same side.

**My game says "Link standby..." or the screen is black.** Your partner is probably in a part of the game that you do not share (an intro, a menu or a save). Wait a few seconds. If it goes on, open the Menu and read **We are stuck** (from 0.1.0-alpha.3 on): it says what the game is waiting for. If you keep waiting for each other (0.1.0-alpha.1 could leave a pair like that in the truck, on stairs or at a story question), install the newest version on both devices, open **Saves** in the Menu and press **Load** on the newest autosave. Do not start a new game. When you play alone, the "Room" line of the Menu may say "waiting": ignore it.

**The game runs slowly, or my partner moves late.** If only your partner moves late, it is the connection between you: stay near the router and stop downloads and videos on that network, or let one phone make a hotspot for the other. From 0.1.0-alpha.2 on, the app says it too, "Slow connection", and the open Menu shows the delay. If your own game is slow, close the other apps and turn off the battery saver. When one of you speeds the game up, you both play at the slower speed while you can see each other, and in shared scenes and pair battles the game waits for both: that is not a fault.

**A Pokémon faints and the game asks for another (Radical Red).** The cursor starts on the fainted one. Press right and then A to pick the next (B goes back).

**A wild legendary "turned away" (Radical Red).** That is Radical Red's obedience rule, not a bug: use a lower-level Pokémon or earn more badges.

**A setting is missing.** Not every option exists in every game. Examples: double bikes, forgetting HM moves, reusable TMs, auto-run, the Safari Zone, trade evolutions, and parts of the app's randomizer on Radical Red (moves and TMs, for example). The app leaves out what a game cannot do.

**The pair's save is gone or wrong.** Do not play on: every start may replace the oldest copy. Each of you can go back to an earlier copy with [Get a save back](#getting-a-save-back); choose copies from the same day, so both stories match. If that does not solve it, open a report, without attaching the save.

**Why does the app ask me to accept requests?** A shared rule needs both players to agree. Accept the requests your partner's profile sends, or apply it before they join.

**Is this affiliated with Nintendo, The Pokémon Company or the hack teams?** No. See [DISCLAIMER.md](../DISCLAIMER.md). Tetherwalk is free and open source, and provides no game files.
