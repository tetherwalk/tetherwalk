# Tetherwalk: player's guide

Tetherwalk lets two people play the same Pokémon game together, each on their own device. You walk the same story side by side,
fight trainers as a pair and share one saved game. The project is in alpha: things still change, and this guide describes the app as it is today.

It is the original story, played together. **Every rule and challenge is an option, and challenges start off:** you do not have to
play a Nuzlocke or a Soul Link, and you do not have to choose anything before you start.

Detail on every setting: [settings.md](settings.md).

## What you can choose

With nothing changed you get the original story, together, with the few choices co-op needs (for example, pair battles give some extra
EXP so that you level like a solo player; you can change that).

- **Who plays:** two players together, or one alone in a game of their own. Three players is experimental.
- **Story:** advance it together (the default), or let each player follow their own.
- **Challenges** (all off at the start): Nuzlocke, Hardcore Nuzlocke, Soul Link, Monolocke, Randomlocke, lives, IronMON and more, as
  ready-made profiles or one rule at a time.
- **Difficulty:** the original to begin with; easier or harder trainers, up to Extreme, and an optional level cap.
- **Comforts** (all off at the start): running indoors, faster text, reusable TMs, Repel renewal, healing or the PC from anywhere.

| You ask about | Today |
|---|---|
| Games | Emerald, FireRed, LeafGreen, and the ROM hack Radical Red 4.1 |
| Game languages | English is Beta; Spanish, French, German and Italian are Experimental; Radical Red is English only |
| Devices | Android 10 or newer, Windows, Linux, in any mix; Android and Windows are experimental; iPhone only as a controller for a PC (experimental) |
| macOS on Apple silicon | Experimental: [build from source](../CONTRIBUTING.md#macos-on-apple-silicon). No prebuilt Mac app. Tested only on M1. Multiplayer between devices is untested on Mac |
| Same Wi-Fi or a phone's hotspot | The usual way to play together on Android, Windows and Linux |
| Virtual network (VPN) between two homes | From the release after 0.1.0-alpha.1, set up by you (experimental, connection tested on Linux with Tailscale, WireGuard and Hamachi, and on one Android tablet with Tailscale; not yet with a phone, on Windows or with other programs): see [Playing from two different homes](#playing-from-two-different-homes) |
| Online rooms | Not offered yet |
| Modified versions of those games | From the release after 0.1.0-alpha.1: [play alone, or together when the app's check accepts it](#modified-games), with no promise that a given one works |
| Other ROM hacks together, Japanese games | Not supported |

## What you need

- **Two devices** with the app: Android phones or tablets, Windows PCs or Linux PCs (64-bit), with the same app version on both. The two devices play together over a local connection: on the host phone's own hotspot, or on the same home Wi-Fi (or with no internet at all). Two players in different homes can use a virtual network, which is experimental: see [Playing from two different homes](#playing-from-two-different-homes). Online games are being built and are hidden in the app until they are switched on. 
- **Your own copy of the game.** Tetherwalk contains no game and does not provide, host or point to ROMs. You must own a legal copy and
  dump it yourself from your cartridge. The app never changes your ROM file: it applies everything while the game runs.
- **The same game on both devices**, in the same language and version: FireRed does not play with LeafGreen, nor an English copy with a Spanish one.
- For a ROM hack, also **the hack's own patch file**, which you get from the hack's own publisher.
- A few spare megabytes: each hack keeps a ready-made copy of about 32 MB on the device.

### Games you can pick

The app checks the file you add and tells you if it is not on this list.

- **Pokémon Emerald**, **Pokémon FireRed** and **Pokémon LeafGreen**, each in English, Spanish, French, German and Italian, plus the English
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

**What the labels mean.** **Beta**: it passes the automated test suite (story scripts, key battles up to the credits, challenge rules) in co-op runs, but no person has finished a full co-op game on it yet, so expect rough edges. **Experimental**: it opens and plays, but it was tested less (a triage sweep only), or it is a feature barely tried with real players (see below); a bug may block your progress, so please report it (see "If something goes wrong"). Online play is **not offered yet**.

**English Emerald**, **English FireRed** and **English LeafGreen** (revision 0) and **Radical Red 4.1** are Beta; Radical Red has known gaps (Extreme+ is experimental on it, and arena battles were not tested). Revision 1 of FireRed and LeafGreen and every translated dump (Spanish, French, German and Italian, of every game) are Experimental. Every game is covered by automated co-op runs up to the credits; no person has finished a full co-op game yet.

Extreme+ is on every supported game, in every language, in pair battles only. The bike switch is on
Emerald only: FireRed and LeafGreen have one kind of bike.

- **Radical Red 4.1** (a ROM hack of FireRed). You need an English FireRed (USA, Europe, revision 0) and the Radical Red 4.1 patch.
  Radical Red is made by Soupercell and the Radical Red team. They are not affiliated with Tetherwalk; they only gave permission for Tetherwalk to support the hack. Tetherwalk does not include, host or link to Radical Red or its patch. **Beta, with known gaps.** You patch it yourself: the app applies the patch you provide, and never changes your files.

Each hack is supported for the exact version above only. Playing together with any other version or hack is not offered (see [Modified games](#modified-games)).
Other ROM hacks are not supported. The app and the games are meant to work in every language except Japanese; Japanese ROMs are not supported.
The app's own language is separate from the game's. The app speaks English, Spanish, French, German and Italian and, from the release after 0.1.0-alpha.1, Russian, Brazilian Portuguese, Polish, Turkish and Indonesian. All but English and Spanish are machine translated: the app marks them, and every screen has a "report a translation" link. The Spanish was reviewed by a person. Messages inside the game follow the language of your ROM: there is no official game in the five new languages, so with them the menus of the app are translated and the game stays in the language of your copy.
**Experimental**: the Android build, the Windows build (from the release after 0.1.0-alpha.1), speed x2-x4, the randomizer, voice chat (PC only for now), playing with **three players**, using **a phone as a controller** (through its browser), the **one-window view**, achievements, game controllers, the OBS view for streamers and Extreme+. They may break or change, and not every one has been tried with real players. Game controllers were tried with one Bluetooth pad, and the OBS view with a real OBS on one Windows PC; nothing else of this list has been tried on real devices.

## Install

- **Android:** open the newest entry on the *Releases* page of the Tetherwalk repository on the device and tap the file named
  `Tetherwalk-build<N>.apk` under *Assets*. Android will ask you to allow installing from that source. Install it on **both** devices.
  The app needs Android 10 or newer. Because the file does not come from the Play Store, **Google Play Protect** may show a warning such as
  "App blocked to protect your device" or "Unrecognised app developer": that is expected for any app installed outside the store. If you choose to go on,
  tap **More details** (or **Details**) and then **Install anyway**; if the screen offers no such button, open Play Protect in the Play Store app
  and check its scan settings. Install only a file you downloaded from this project's Releases page.
- **Windows** (experimental): download the zipped `Tetherwalk` folder from the same *Releases* page, unzip it anywhere and run `Tetherwalk.exe` inside. Keep the whole folder together: the program needs the files beside it. The program is not signed, so Windows SmartScreen may say "Windows protected your PC": tap **More info**, then **Run anyway**. Install the same build on both devices. **Experimental** from the release after 0.1.0-alpha.1: that package has only been started on Linux with Wine, not on a real Windows PC (0.1.0-alpha.1 was tried on one). If something fails, please [report it](#if-something-goes-wrong).
- **Linux:** download `Tetherwalk-build<N>-linux.tar.gz` from the same *Releases* page, unpack it with `tar -xzf` and run `Tetherwalk/Tetherwalk.sh`. Keep the whole folder together. It needs a 64-bit desktop (glibc 2.31 or newer, X11 or Wayland, OpenGL 3.3 or Vulkan). Install the same build on both devices.
- **iPhone and iPad:** the app does not run on them. An iPhone can only act as a controller through its browser (see "Play with your phone"), which is experimental, and it needs the game to run on a PC.

### Updating

A build can check for updates by itself, but only if it was made with an update source. **Settings > About > Check for updates** tells you: if it says "Updates are not set up in this build", this one never asks anybody, and nothing updates on its own. Then, to see if there is a newer build, open the *Releases* page of the Tetherwalk repository and compare its newest build number with the version under **Settings > About**. Where a source is set, the app asks once each time it starts (0.1.0-alpha.1 never announces a new version by itself: there, tap **Settings > About > Check for updates**), on the main screen and never during a game, and offers the update in a box with **Update** and **Later**. The app does this on Android and Windows only: on Linux it does not check, so look at the *Releases* page yourself. Nothing is downloaded until you press **Update**. While it downloads, the box shows how much has arrived, and **Cancel** stops it; a slow line is fine, the download only gives up after half a minute with nothing new. Then the app checks the file, and you finish the install yourself (on Android the system installer asks you, and the first time you may be sent to a page to allow Tetherwalk to install apps, after which you press **Update** again; on Windows you press **Restart now**). These automatic steps have not been tried on a real phone or a real Windows PC yet. To update by hand, download the new file and install it over the old one (on Android, installing a newer APK from the same Releases page over the old app normally keeps your data, but make a copy first; on Windows, unzip the new folder and run it). Both devices must run the same build to play together.

### Before you uninstall: your saves

**Uninstalling the Android app deletes your saved games**, along with the checkpoints and the settings, because they live inside the app's own storage. Clearing the app's data in Android's settings does the same. Updating over the old app does not delete them. On Windows the saves stay in the app's data folder, not in the program folder, so deleting the program folder alone does not remove them, but deleting that data folder does.

The first time you open the app it shows a short notice saying this is an alpha, that things can fail, that uninstalling erases your games and how to keep one outside the app. **Settings > About > Show the alpha notice** opens it again.

The app keeps automatic copies of each game's last 5 saves, but they live on the device, so uninstalling the app or clearing its data erases them too. To keep a game outside the app, export it: **Save files** on the game's card, the save file's menu (**⋯**), **Export this save (.sav)**. The file holds the saved game only, not the checkpoints or the rules.

**Updates keep your games.** Every release on the Releases page, from 0.1.0-alpha.1 on, is signed with the same key, so Android installs a newer one over the older one and your games stay. Android refuses an update signed with another key: that happens with an app you built yourself or a test build from before the first release. In that case export every game you care about with **Export this save (.sav)** (above), uninstall, install the release and bring each one back with **Import a save (.sav)...** (see **Getting a save back**).

If the app shows warnings about different versions ("update both devices"), shared games stay switched off until both devices run the same version.
You can see the version under **Settings > About** and at the bottom of the main screen.

## First start

1. Open the app. The first time, a setup assistant takes you through three steps: language and theme, your ROM, and your controls. You can skip it and run it again from **Settings > About > Run setup again**. The starting settings of a new game are chosen under **Settings > Rules** (with the level set to **Advanced**) or on the **New game** screen.
2. Tap **Add a ROM...** and choose your game file (in the assistant, your first one moves on to the controls by itself). If you want a hack, add the original game first.
3. For a hack, tap **Add a ROM hack patch...** and choose the patch file. If the patch does not fit, the base game is the wrong one (the app tells you what is missing).
4. Choose the game in the list and tap **New game**, then pick which of your games to play (the next sections explain the choice). The first time with a hack, the app prepares the patched game in memory and saves a copy; it takes a few seconds.

## One way to play: pick the game

The main screen opens on **My games**: one card per game you have started, across all your ROMs, the most recently played first. Each card shows the game's name, whether it is Alone or Together, and when you last played, with what that session gave (its length, new badges, new species caught). **Continue** goes straight back into it. The **...** menu offers Rename, Rules, Copy rules, New game with the same rules, Diary, and Delete. Names are filled in for you and you can change them (up to 32 characters, never empty); older games show as "<game> · Save file N". When you have no games yet, the screen says so and points to the two big buttons below the list: **New game** and **Join with a code**.

**Diary** keeps one entry per time you play that save file: the date, how long, alone or with whom, the new badges, how many species you caught for the first time, and the team. **Copy** puts it all on the clipboard as text. **Save as picture** draws the adventure as one card (totals, badges, team and dates) and saves it like the game's own picture: in your Pictures folder on a computer, in Downloads with the share sheet on a phone. It is written when you leave the game (and when a phone sends the app to the background), stays on your device beside the save, and holds the last 200 sessions. It goes with the save file when you copy, delete or get it back.

**Continuing a game together.** Pressing **Continue** on a Together card keeps the roles you had: the phone that created the game hosts it and shows "Waiting for <name>...", the other phone searches. On the same home Wi-Fi the guest finds the game by itself (by its pair id, then by the last address, then by its room code). If the host shares its phone hotspot, the guest sees "Scan <name>'s code" with the scanner ready: one scan and you are in. If nothing is found within a short time you get a clear message and **Try again**; **Back** or **Cancel** leaves at any moment. Alone cards just start.

**New game** opens the list of your games for the chosen ROM ("Which game?"), and the game you pick decides how you play:

- Pick a game made **Alone** and you play by yourself. The story is individual: nothing waits for a partner, so you can take your starter and go on at once.
- Pick a game made **Together** and you play with your partner; the next screen is the local pairing described below.

There is no solo/together switch in the menu. Together or alone is chosen when a game is created (**New game...** in the list) and stays with that game. Online games are not part of the alpha; to play from two homes, see [Playing from two different homes](#playing-from-two-different-homes).

## Playing together

The two devices need the same app version. Pick a game made **Together** in the list first.

### Playing together without internet (the usual way)

No internet and no server are needed. The two devices must be close to each other.

1. On one device tap **New game**, pick the game if asked, then **Together with a partner** (nothing is preselected). The line "Rules: ..." with **Change** lets you adjust the rules first. Tap **Create**. The first free save file is used and named for you; if all six are full, the app asks which one to replace.
2. The host screen opens its own Wi-Fi hotspot (allow the permission if Android asks) and shows a big QR code with the room code under it. **Alone** skips all this and starts the game.
3. On the other device tap **Join with a code**. The code field is at the top: on the same home Wi-Fi, type the code the host's screen shows; once it is whole, the phone looks for that game on the Wi-Fi for a few seconds. If the host made a hotspot, tap **Scan the QR** instead and scan its QR code (a typed code cannot find a hotspot). If Android asks about the Wi-Fi connection, accept it. If you do not have the game, the app says which game and version it needs (and the original ROM, for a ROM hack) and offers **Add it**; once added, the join goes on by itself. When you typed or scanned the code, you go into the game as soon as the host is in it; otherwise tap **Join game**. The joined game becomes a Together save file named "<game> with <host>" with the host's rules; your own settings stay as they are. Tap **Start the game** on the host when you are both ready.
4. If the second device joins early, its screen waits until the host is in the game. If it says "No game found", tap **Look again**.

**The scanner.** The QR scanner (ZXing) is bundled in the app and runs entirely on the phone: it asks for the camera permission, needs no internet and no Google services, and sends nothing anywhere. If the camera is not available, join by hand instead.

**Joining by hand.** Tap **Join with a code** and type the code the host's screen shows. If the host's screen also shows a Wi-Fi name and password, the game is on its hotspot: connect to that Wi-Fi first, in the device's own Wi-Fi settings, then type the code.

**Both devices on the same home Wi-Fi.** If both phones are already on the same home Wi-Fi, the joining device can find the host by itself: tap **Join with a code** and type the code. It looks for the host about once a second. This does not work on a guest network or on a router that keeps devices apart ("client isolation"): then join the host's own hotspot by scanning its code. A phone may also drop the home Wi-Fi when it opens its hotspot; if the host is not found, join its hotspot too. If another program holds the port the app usually uses, it takes another one by itself: when you type an address, type it exactly as the host's screen shows it, port included.

### Two players on one PC

(Playing with three players and the one-window view, both described here, are **experimental**.)

On a PC with two game pads you can play together on one screen. Open **Settings > Controls > Controller** and pick **Two players in one window**: the window splits in two halves, side by side or stacked (you choose the layout, or leave it on Auto). Press a button on each pad: the first pad takes the first half and the second pad the second. Choose whether the sound comes from both halves or from one, and which half the keyboard drives. **Play together on this PC** starts a local game between the two halves, with nothing to scan or type, and **Quit both** saves and closes them. Each half keeps its own settings and saves.

Two separate windows of the portal on one PC share the pads this way: the first window listens to every pad, as always. A second or third window listens to no pad until you open its **Settings > Controls > Controller** and tick one for it; a short notice on that window says so. A pad ticked in a later window stops playing in the first one.

**One view** is the other way to share the screen. Press F9 in the two-player window and choose **One view** next to **View** (the default stays **Split screen**). Player 1's game fills the window and the other players appear in it as their characters, walking, running, riding and surfing as they do in their own game. A small window for a player opens only while that player needs their own screen (a menu, a sign or a conversation, another map, a battle of their own) and goes away when they are done. On a wide window it is a column at the side; on a small one it is a corner window over Player 1's picture. In a battle the window splits equally. **Add a third player** in the same panel gives three players, two small windows and, in a battle of two with a third waiting, a small tile along the bottom that shows the fight. A phone player's own screen is on the phone, so it never takes a window here. For the screen-box **Tether shape** see Settings > Common settings > Story and progress.

Under **Settings > Common settings > Story and progress** the **Tether** keeps the two players close: nobody can walk more than the number of tiles you pick (2 to 12) away from the other, but anyone can step back. Doors and map changes take the partner along, and if the tether stays stretched for a while the Menu offers a **Go to my partner** button. It works the same on two devices.

### Playing from two different homes

From the release after 0.1.0-alpha.1, two players far apart can play as a **Local game over a virtual network**: a program that makes two devices in different places behave as if they were on the same network. You choose the program. Tetherwalk does not include it and does not set it up; other people make it, with their own terms and prices.

This is experimental. We have tested the connection on Linux with Tailscale, WireGuard and Hamachi, and on one Android tablet with Tailscale. We have not tried it yet with a phone, on Windows or with the other programs below. If you try one of those, please tell us how it goes, also if it works.

**A VPN made to hide your address does not work for this.** The kind sold for private browsing connects each of you to a company's server, not to each other. You need a program that joins your two devices.

Online rooms (playing without a virtual network) are not offered yet.

**Which program**

| Program | Runs on | How two people join |
|---|---|---|
| Tailscale | Android, Windows, Linux | The host shares only the device that hosts: on Tailscale's website, open **Machines**, then the device's menu, **Share**, and send the link. The player who shared their device is always the one who hosts; to swap, the other shares theirs too. Or the host invites the partner to their network under **Users**, which lets the partner reach all of the host's devices there |
| ZeroTier | Android, Windows, Linux | The host creates a network on ZeroTier's website and sends its network ID. Both devices join that ID, and the host authorises them on the website |
| Radmin VPN | Windows only | One creates a network with a name and a password in the program; the other presses **Join network** and types them |
| Hamachi | Windows, Linux | One creates a network in the program; the other joins it with its ID and password |
| WireGuard | Android, Windows, Linux | You write the configuration of both devices yourselves; only if you already know it |

The app names these programs when it finds one on, and any other works if it gives each device an IPv4 address the other can reach. Only let people you trust into your virtual network.

**Once, before the first game** (both players):

1. Install the same program on both devices and join them as the table says.
2. Check that the program shows the other device as connected.
3. On a phone, turn off any other VPN: Android keeps only one on at a time.

**Every time:**

1. Turn the virtual network on, on both devices.
2. The host creates the game as usual, or taps **Continue** on one already started. When the host's device sees a virtual network, the host screen offers **Same Wi-Fi** or **Virtual network (name)**: pick the virtual one. The app remembers your choice. On Android no hotspot is opened while the virtual network is picked.
3. If Windows asks about the firewall on the host's PC, press **Allow access**.
4. The host taps **Copy address and code** and sends it to the partner in a message.
5. The partner taps **Join with a code**, pastes it in the code field and taps **Join**. It fills in the address too. To type them instead, tap **Playing from another home?** and enter the address and the code. The code alone, without the address, may not find the game on a virtual network.

What the host sends is a link. Opened in a browser, it shows a page that says the same: copy it and paste it in **Join with a code**. It holds the host's address on the virtual network and the room code, so send it only to your partner.

To go on with a saved game, both tap **Continue**. If the host's address has changed since the last time, the app says so and asks for the new one.

**If it does not connect,** the app says what it found:

| The app says | What to do |
|---|---|
| Turn on the virtual network on this device | It is off, or it stopped: turn it on and try again |
| The device answers, but no game is open on it | The host opens the game again and leaves its screen on |
| The device answers, but not with this code | Compare the code with the host's screen. After several wrong tries, wait a few minutes |
| No answer | Check that the virtual network is on at the host's end and that no firewall blocks the game: it uses TCP port 7777 and UDP port 7778 on the host |

If the game connects but voice chat does not, the game goes on without it, and the Room page says so.

- **The other device answers a ping, or another game works, but Tetherwalk does not:** it is nearly always the host's firewall. Windows asks only once, and it often treats a virtual network as a *public* one. On the host, search Windows for **Allow an app through Windows Firewall**, find **Tetherwalk** and tick both **Private** and **Public**.
- **"Its Tetherwalk is an older version":** update the app on both devices. Both players need the same version.
- **Phones:** pick a program with an app for your phone, such as Tailscale or ZeroTier. Radmin VPN is for Windows only, and Hamachi does not support Android 12 or later.

**What to expect.** A virtual network adds delay: usually a few tens of milliseconds between neighbouring countries and more across the world. Walking and exploring stay comfortable; battles and trades may show "Link standby..." a little longer. A connection that keeps dropping will interrupt the game, so prefer a stable Wi-Fi or cable over mobile data.

### What you see in the game

- The game picture is the real game. A partner indicator shows where your partner is when they are off screen, and a menu button opens the **Menu** of the app.
- At story moments (a door or an event that starts a scene) the game asks you both to go together. Wait for your partner or tap **Go** on their invitation. **Later** means not yet: you can both keep exploring, and that part of the story waits until you go together. Whoever is waiting can hold B for a second to stop.
- Your partner is in a battle of their own? Stand next to them, press A and pick **Watch**: a small card shows both Pokémon in front, the battle's latest line and the result, while you go on playing; tap it for the full card. It closes by itself after the result, and your partner is not slowed down. If you would rather not be watched, turn off **Watchable battles** in the settings.
- Trainer battles are double battles, one Pokémon each. "Link standby..." means the game is waiting for your partner; give it a few seconds.
- If a connection drops in a pair battle, the battle is cancelled for both players and nobody loses anything.
- If your partner leaves the app for a moment (to read a message, for example), the game tells you, and the partner line says "away" until they are back.
- A black screen or the word "waiting" usually means the other device is busy with its own part (for example, the two intros of a ROM hack do not run at the same speed). Wait a few seconds.
- The **x1 / x2 / x3 / x4** button next to the touch keys makes the game run faster, one step per tap. It goes back to x1 in shared scenes and pair battles.

### Voice chat (experimental, PC only for now)

In a game across two devices you can talk to each other: turn it on in **Settings**, under **Network**. While someone is talking, a small box over the game names them, and it says when your own microphone is being sent. The room page of the menu lists the other players as talking or silent. To hide the box, turn off **Show who is talking** next to the other voice settings.

## Play with your phone

**Experimental.** Any phone with a browser can be a pad for Tetherwalk on a PC, and it shows the game too. There is nothing to install on the phone. The game itself runs on the PC: a phone, an iPhone included, is only the controller.

1. Put the PC and the phone on the **same home Wi-Fi** (not a guest network). The first time, the PC's firewall may ask to allow Tetherwalk: allow it on private networks.
2. On the PC open **Settings > Controls > Controller** and press **Add a phone player**. A QR code and a link appear.
3. On the phone, scan the QR with the camera, or type the link into the browser. Then tap **Tap to play** (the page follows the phone's language).
4. The QR closes by itself. Pick your slot with the phone: the D-pad moves, **A** accepts, **B** goes back. The phone shows the game above the keys, or between them when you turn it sideways, and plays its sound; that player's sound leaves the PC's speakers.

**No camera, or the link does not open?** Open the address shown under the QR without the part after `#`, and type the 4-character **code** shown on the PC. After three wrong codes the PC makes a new one, and that phone has to wait a moment before its next code counts (longer each time); the page says how long.

**Playing alone first.** If Player 1 is in **Play alone** and a phone is added, the phone joins that game as the partner, and the game keeps being saved as a solo game. This is intended.

**Menu and panels.** Hold **Start** and **Select** for about a second to open the game's Menu: it shows on the phone and you steer it with the same keys. The **60** button on the picture switches to **30** pictures a second; use it on a weak Wi-Fi (the game does not slow down).

**Home Screen icon.** Add the page to the Home Screen (iPhone: Share > Add to Home Screen; Android: Install). Open the link once and tap to play before you add it: the icon then reconnects by itself for about two hours, with no QR.

**iPhone limits.** On an iPhone this page is the whole thing: the app does not run there.
- Safari cannot make a browser tab fullscreen. The Home Screen icon opens without Safari's bars, so use it for that.
- The ring/silent switch can mute the sound. The page works around it on recent iOS; if you hear nothing, flip the switch to ring or turn the volume up and tap the screen once.
- Android Chrome goes fullscreen on the first tap.

**If it disconnects.** A locked screen, flight mode or weak Wi-Fi only pauses that player: nothing stays pressed, and the page reconnects by itself when it is back (tap once if the sound does not return). If it does not, open the link again or use the code.

**Ending it.** **Disconnect phone** (Settings > Controls > Controller) drops the phone and makes a new link and code; the seat stays open for another phone. **Remove phone player** ends that player's game and gives the window back. Only one phone can use a seat at a time: a second phone is told that another one already plays on that seat and what to do, and it joins by itself once the seat is free.

Playing from another home through the link is not available yet.

## Modified games

From the release after 0.1.0-alpha.1. A modified version of one of the games above can be added and played. The app checks it when you add it: some can also be played together, the rest only alone. It may or may not work: nothing is promised.

- **Add it** with **Add a ROM...** (an already modified `.gba` file), or with **Add a ROM hack patch...** (an IPS, UPS or BPS patch for an original you have added). If the patch could be meant for more than one original, the app asks which one.
- Its row says what the check found. **Full co-op**: its menu has **Play together** and **Join with a code**, which work as for the other games. **Play alone**: the row says why in one sentence.
- **Both players need the same file.** A partner whose file differs is told so.
- The first time you play it together with a saved game, the app keeps a copy of that save first.
- Played alone, it is played as it is: the app adds nothing to the game, so there are no game settings, no challenges and no cheats. What belongs to the app stays: touch controls, controllers, the picture choices, the speed button, **Save a picture**.
- It has its own save, kept apart from every other game's. Adding the same file again changes nothing; a new version is a new entry, and the app offers to copy the save over.
- **More** on its row renames or deletes it. Deleting removes the app's copy and keeps the save.
- Any other cartridge is refused.

## Saves

Every game has save slots on your device (up to six games per ROM). The slot you pick decides the mode.

- **A game together.** It is the pair's game: pick it to play with your partner. It has its own settings and checkpoints.
- **A game alone.** Pick it to play by yourself, to try things. It has its own game and settings, and nothing you do there changes the pair's game. Its story is individual: it never waits for a partner.
  The first time, the app asks whether to **start from scratch** or **copy the pair's game**. Some pair-only settings (such as soul link) are locked in this kind of game.

Any slot can hold either kind: when you start a new game you choose **Together with a partner** or **Alone** (the first game of a ROM suggests together, the next ones alone), and the kind stays for that game.

The list of save files shows, next to when each was last played, the game's own play time (read from the saved game).

How to save: inside the game, **START > SAVE**, as always. It saves into the slot of the game you are playing.

- **Save now** (only in a game you play alone) keeps a checkpoint you can load later. It is not the game's own save, and it needs you to stand still.
- **Automatic saves for pairs:** after story moments, at story doors, every five minutes and whenever you save in the game. When you return to a room, the host loads the latest point both of you have.
- When your partner is saving you see "Your partner is saving." Do not switch off until both of you see "saved the game".
- **When you return to the room, pick the same option on the title screen:** both CONTINUE or both NEW GAME. If one picks NEW GAME and the other CONTINUE, you end up in different games; close the game and choose the same.
- **FireRed, LeafGreen and Radical Red without a saved game** (nobody used START > SAVE) start NEW GAME by themselves, with no menu. That does not start the pair over: when you return to the room, the latest point both of you have is loaded.
- **Start the pair's game from zero:** with no game or room open, tap **Save files** on the game's card, open the menu (**⋯**) of the save file you play together and tap **New game with the same rules**, **on both devices**. The save and its checkpoints are removed; the rules, the ROM and the other save files stay. (**Delete save file**, in the same menu, frees the place instead.) The app first keeps a copy of what it removes (see **Getting a save back** below), so a wrong tap can be undone.
- **Delete save file** is not the red **Delete** button of the ROM.
- You can import an existing save: tap **Save files** on the game's card, then **Import a save (.sav)...**, on a free place or in a save file's menu (**⋯**). When you play with a partner, they import theirs too.

### Getting a save back

The app keeps its own safety copies, and you get one back from the app itself:

1. Close the game and leave the room, then tap **Save files** on the game's card.
2. Open the save file's menu (**⋯**) and tap **Get a save back**. On a free place that holds deleted games or copies, the button is on the place itself: this is where to look after deleting a game by mistake.
3. Pick an entry, newest first, by its date: **Deleted game** (comes back with its checkpoints, name and rules) or **Copy made when the game started** (the saved game only). Confirm with **Get it back**.

Nothing is lost by doing it: the game that was in that save file is kept as a copy first, and appears in the same list. If the copy cannot be written, the save file stays as it was and the app says so. A game deleted with an older version of the app did not keep its name and rules, so the app may ask whether you play it together or alone.

If a save file can no longer be read when you start it (the device turned off or ran out of space while saving), the app says so first and offers its newest complete copy: **Use the copy** puts it back and starts the game, **Start anyway** leaves the file as it is. The damaged file is kept as a copy.

**Export this save (.sav)**, in the same menu, writes a copy of the saved game to a file you choose. To bring that file back (or a save from another emulator):

1. Close the game and leave the room, tap **Save files** on the game's card, and tap **Import a save (.sav)...** on a free place or in a save file's menu (**⋯**).
2. Choose the file. On a free place, say whether you play it together or alone.
3. If asked, confirm with **Import**. The game that was in that save file, with its checkpoints, is kept first: **Get a save back** returns it.

#### The copies in the folder

The list above is read from the folder `save_backups` of the app's data folder (on Windows `%APPDATA%\Godot\app_userdata\Tetherwalk`, on Linux `~/.local/share/godot/app_userdata/Tetherwalk`; on Android it is inside the app, so an uninstall erases it: export what you want to keep). Each saved game has a sub-folder named like its save file, and in it:

- `<time>-<n>.sav`: a copy made every time you start that game, when the save changed since the last copy. The newest 5 are kept.
- `deleted-<time>-<n>/`: a game removed with **Delete save file** or **New game with the same rules**, or replaced by **Get a save back** or **Import a save (.sav)...**: `game.sav`, its `checkpoints` folder and `slot.json` (the save file's name and rules). The newest 5 are kept.

To restore one by hand: close the app, copy the file you want over `saves/<same name>.sav` (the name of the sub-folder plus `.sav`), start the app. To undo an import, use **Get a save back**.

## Settings and profiles

Open **Settings** from the main screen, or from the Menu while you play. The settings have these parts:

- **Common settings:** the rules of the pair: how the story is shared, pair battles, wild Pokémon, experience, money, items, difficulty and, if you want them, challenges such as Nuzlocke (they start off). They do not mark your save.
- **Convenience:** things such as infinite Repel, healing the party and opening the PC from anywhere. These appear as buttons in the app's Menu. They do not mark your save.
- **Cheats:** things that create resources from nothing. You must type "enable cheat mode" and accept a warning, and your save is **permanently marked**.
- **Overlays, Extras, Touch controls, Controller, Sound and window, Partner, Language:** how the app looks and behaves on your own device. They never reach your partner or the game.

**The room code stays off the screen.** The status band at the top of the game (Settings > Overlays, **The status band**) shows only "Partner: connected"; the room code appears there only if you turn on **The room code in the status band** (off by default, so a stream does not show it). The code is always on the in-game Menu's room page, where you need it to pair. Notices never print it. An older setting that showed the code in the band is reset to off once.

Who decides: the host's choice applies to the room. When a guest changes a shared rule, the host has to accept the request. Some options do not exist in some games;
the app simply leaves them out. Settings the game itself does not support are not an error.

**Profiles** are ready-made sets of rules, and using one is optional. Open **Settings > Common settings > Profiles**, pick one, and tap **Apply profile...**; the app lists what will change and asks first.
There are profiles for a relaxed game, a harder one, Soul Link and the best-known challenges (Nuzlocke, Hardcore Nuzlocke, Randomlocke, Monolocke, IronMON). The card shows "In effect: ..." and says "with changes" if you edit something by hand afterwards.
Apply a profile **before** you start playing or with your partner present: each rule that changes reaches them as a request they must accept.

**The randomizer.** The app's own randomizer is offered on the original games only (Emerald, FireRed and LeafGreen, in every language the app supports). It shuffles wild Pokémon, starters, trainers, abilities, types, moves, TMs, evolutions, base stats and ground items, and both players get the same result from the room's seed. You set it up in Settings, among the pair's rules, before the game has started: once the game has its first Pokémon the options are locked, and a change is refused with "The randomizer is fixed once the game has started". Pick a randomizer profile (for example Classic randomizer, Chaos or Randomlocke) before you start, or set the options by hand.

**Radical Red does not use the app's randomizer.** The app hides it there and does not offer the profiles made only of randomizer options (such as Randomlocke). Radical Red brings its own randomizer in the game's new-game menu. The host turns it on; the guest joins the room **before** pressing NEW GAME and receives the host's randomizer.

Each player chooses the app's **Language** (automatic, or one of the list) and the **UI size** (Small, Normal, Large) for their own device. If a notice covers the invitation, set the Overlays size to Normal.
Details of every option: [settings.md](settings.md).

## Screen filters and borders

From the release after 0.1.0-alpha.1. Both are off until you choose one, and both change only what **your** screen shows: the game, your save and your partner's screen stay as they are. Saved pictures and clips are not filtered and have no border.

- **A screen filter:** **Settings > Picture and sound > Screen filter.** Pick LCD grid, Scanlines, Softer pixels, GBA screen colors or Warmer light, and set how strong it is.
- **A border around the game:** on the same page, tap **Borders**, then **Add a border** and choose a picture (PNG, JPG or WebP) or a `.zip` with a full-screen RetroArch overlay. It is turned on at once. There you can also preview, rename, turn off or delete each one, and use one in a single game. A picture with a see-through window in the middle is lined up so that the window matches the game; one without it fills the screen behind the game. Buttons drawn inside an overlay do nothing.

The border never covers the game or the touch keys. It shows where there is free room around the picture: on a wide screen or a phone held sideways, not on a phone held upright. A border made for a television may not line up exactly: check it with **Preview**. Tetherwalk does not include any borders; use files you are allowed to use.

## Streaming from a phone or tablet

On a phone there is no OBS and no OBS page. What every streaming app on Android can do is share your screen, so Tetherwalk draws a **streamer panel** on its own screen: both teams (icons, levels, HP bars), badges, the fallen and, with the lives rule, the lives. Whatever you share carries it to your viewers, in any app, with no address to paste and nothing to install.

**Turn it on:** **Settings > Overlays**, at the end of the page, **Streamer panel**. It is off until you turn it on. There you choose whose game it shows (both players, only yours, only your partner's), the full layout (names, levels and HP bars) or the compact one (small icons and the counters), and three optional texts: a **title** (for example Soul Link Nuzlocke), a **name** for the panel instead of "You", and a **call-to-action band** (for example Subscribe). The texts are plain text, up to 32 characters, and they are yours: type nothing and nothing is shown.
The panel never makes the game picture smaller and never moves your other boxes. Held upright, it sits in the strip between the picture and the touch keys; turned sideways, it sits in a corner of the picture. If a game's Pokémon icons cannot be read, the panel draws empty squares where they go; levels, bars and counters still show.

**With a controller the lower half is free.** While a controller is in use the touch keys hide, and the panel uses the room they leave. Touching the screen brings the keys back, and the panel goes back to the strip above them.

**Go live.** Start the game, then start the live from the app you stream with. Tetherwalk does not stream by itself: it only puts the panel on the screen you share. Which of these your account can use, and what it must have first (followers, age, region, a verified channel), is decided by each platform and changes often: **check in the app**. Tetherwalk names no number.

- **TikTok:** LIVE > Mobile Gaming, then pick Tetherwalk as the game or app to show. Whether Mobile Gaming is open to your account: check in the app.
- **YouTube:** in the YouTube app, start a live stream and choose **Screencast** to stream your phone's screen. Whether your channel can stream from a phone: check in the app.
- **Twitch:** the Twitch app has its own mobile game broadcasting. Whether it is open to your account and your phone: check in the app.
- **PRISM Live Studio** and **Streamlabs:** both are apps that capture the phone's screen and send it to a platform (PRISM's screen mode, Streamlabs' screen capture). Which platforms and options your version offers: check in the app. Their web widgets cannot show Tetherwalk's OBS page, because the phone has none: use the panel.

**Share only Tetherwalk (Android 14 and newer).** When the capture asks what to share, choose to share **one app** and pick Tetherwalk. Then your notifications, other apps and the status bar stay off the stream. Not every phone or streaming app shows that choice, and the words differ: check in the app. If you can only share the whole screen, read the next point twice.

**Do Not Disturb.** If the whole screen is shared, anything that pops up (messages, calls, alarms) goes on air with it. Turn on Do Not Disturb before you go live, and keep the screen awake: a locked screen can stop the capture.

**Check it from the viewer's side once.** The platform draws its own comments and buttons over your picture, usually on the lower part and the right edge. Go live for a minute (or open a test live if the app has one) and look from a second device. If the panel is covered, switch to the compact layout, plug in a controller, or turn the phone sideways.

**Privacy.** The panel uses the same filter as the OBS page: no room code, and no real names. It shows "You" and "Partner" unless you type a name for the panel. It is drawn on your own screen and leaves the phone only through the capture you start. It asks your partner for nothing beyond what the OBS page already asks.

## A warning before you stream

Tetherwalk is a modified-game setup, and some platforms do not accept that. Nintendo's content guidelines for online video exclude content that
"involves illegally copied or modified game software" or that uses emulators. Because Tetherwalk runs a game inside an emulator and changes it
while it runs, a stream of it may be flagged, muted, demonetised or struck, and your channel is the one that takes it. The risk is yours, not the
project's, and nobody here can tell you how a given platform or rights holder will treat your stream. This is not legal advice; read the
current rules of the platform you use, and of the game's publisher, before you go live.

## Streaming with OBS (PC)

The PC portal can show your game to a streaming program: **Settings > OBS view**. It is off until you turn it on.

1. Turn on **Serve the OBS view on this computer**. The page is served on this computer only (`127.0.0.1`), is read-only and sends nothing out.
2. Under **Addresses to paste into OBS**, press **Copy** next to a view (parties, Soul Link pairs, graveyard, progress, the whole scene, the route guide).
3. In OBS: **Sources > + > Browser**, paste the address, set the size, and leave "Shutdown source when not visible" off.

The room code, your name and your partner's name are never shown unless you turn them on in the **Privacy** part of the page.
If another program uses the port, pick another one on the same page. The OBS page does not exist in the Android app: on a phone or tablet use the streamer panel (see above).

### Placing your game capture in the whole scene

The whole scene (1920 x 1080) draws a frame labelled **Game**; your game capture goes exactly there. Add the Browser source for the scene at **1920 x 1080**,
scale 1, at position 0, 0 on a 1920 x 1080 canvas, and put the game capture **under** it in the source list (with the default transparent background the game shows through the frame).
Then right-click the game capture > **Transform > Edit Transform...** and type these values, with the bounding box type **Scale to inner bounds** (the picture keeps its 3:2 shape):

| Scene | Position X, Y | Size (width x height) |
|---|---|---|
| Whole scene, 1920 x 1080 | 14, 84 | 1280 x 853 |
| The same with **Webcam on the left** | 626, 84 | 1280 x 853 |
| The same with **Two screens** (DS) | 14, 84 | 1024 x 768 |
| The same with **Two screens** and **Webcam on the left** | 882, 84 | 1024 x 768 |
| Vertical scene, 1080 x 1920 | 0, 0 | 1080 x 720 |

These are the frame's own pixels at scale 1 (the frame is 80 x 53.33 rem, 1 rem = 16 px, with a 0.9 rem margin and a 3.6 rem title row above it). If you change the page's **Scale**, every number scales with it.
A GBA picture is 240 x 160, so 1280 x 853 is 5.33 times its size: in OBS, right-click the game capture > **Scale Filtering > Point** to keep the pixels sharp.

**Capturing the game window.** If you capture the Tetherwalk window with **Window Capture** in OBS, open its properties and set **Capture Method** to **Windows 10 (1903 and up)**.
With the default **Automatic**, the picture of the game window can come out garbled.

### Vertical scene (TikTok LIVE Studio and other vertical streams)

If you stream vertically (an OBS canvas of 1080 x 1920, or TikTok LIVE Studio through OBS), the OBS page has a second address under the whole scene: **Whole scene, vertical (1080 x 1920 ...)**.

1. In OBS set the canvas to 1080 x 1920 (**Settings > Video**).
2. **Sources > + > Browser**, paste the vertical address, set the size to **1080 x 1920**, and leave "Shutdown source when not visible" off.
3. Put your game capture over the framed area at the top (**1080 x 720**, position 0, 0: see the table above) and your webcam over the second frame, under it. Below come the lives, the fallen, both teams and your call to action.

It follows the same choices as the normal scene (style, colors, theme pack, skin, **Webcam on the left**, **Two screens**, your title, name and call to action), so nothing else changes. The normal scene stays as it was.
To send a vertical OBS picture to TikTok, LIVE Studio can take OBS through the OBS Virtual Camera; whether your account can stream that way and how LIVE Studio asks for it: check in the app.

### Prepare OBS (sets up the scene for you)

Instead of adding the sources and typing the numbers yourself, the portal can build the scene in OBS: **Settings > OBS view > Prepare OBS**. It works with OBS 28 or newer (OBS 27 and older do not have the WebSocket server this uses).

1. In OBS open **Tools > WebSocket Server Settings**, tick **Enable WebSocket server**, and note the **Server Port** (4455 by default). If you tick **Enable Authentication**, pick a password.
2. In the portal, type the same port and, if you set one, the password. The password is kept only while the portal is open and is never saved to disk: type it again next time.
3. Press **Find cameras** and pick your camera, or leave **No camera**. Pick where the camera goes (a corner of the game frame, or the side), the canvas (**Landscape** 1920 x 1080 or **Vertical** 1080 x 1920; set the same canvas in OBS under **Settings > Video**), and, if you use one, the address of a Pokélink theme.
4. Press **Prepare OBS**. The portal makes a scene called **Tetherwalk** (**Tetherwalk vertical** for the vertical canvas) with, from bottom to top: a capture of the Tetherwalk window, your camera, the Tetherwalk overlay and, if you gave one, the theme. Each is placed and sized to fit the overlay's frames.

Start the game before pressing the button so the portal can find its window; if it cannot, the capture is still made and you pick the window in its properties.
The button is safe to press again after you change a choice: it updates its own four sources (named `Tetherwalk game`, `Tetherwalk camera`, `Tetherwalk overlay`, `Tetherwalk theme`, or `Tetherwalk vertical ...`) and never makes a second copy.
It does not touch any other source or scene of yours and never deletes anything: a camera or theme you no longer want is only switched off. If you moved or resized one of its sources, pressing the button puts it back.
If a source of yours already has one of those names, the portal stops and tells you instead of changing it. The page's **Size** option is not used (the scene is always built at scale 1). A canvas of the right shape but another size (1280 x 720) is scaled for you; any other shape is refused with both sizes.

### Showing a phone's game on a PC

If you play on a phone and stream from a PC (or your partner does), the PC needs the phone's picture as a source. Two routes:

- **Mirror the screen into OBS.** A free program such as scrcpy shows the phone's screen in a window on the PC, by USB cable or over Wi-Fi; add that window to OBS with **Window Capture** and place it in the game zone of the vertical scene. Setting it up is scrcpy's own matter: follow its instructions.
- **Cast into TikTok LIVE Studio.** LIVE Studio can take your phone's screen as a source (a cast source), by cable or wirelessly. Whether it is open to your account and how it is set up: check in the app.

The phone's streamer panel is drawn into the mirrored picture, so it appears there too. If you also use the OBS page, it comes from the portal on the PC, which already knows both teams; you do not need both. A phone itself has no OBS page.

### Skins

**Skin** (the first choice under **Look**) changes the whole look with one click: style, drawing, colors, theme pack and slot shape.
The built-in skins are Default (the look as it always was), Retro, Studio, Casino, Neon and Paper. The options below the skin then refine it,
and the address you copy carries only what differs from the skin.

**Make your own skin:**

1. Make a folder named after your skin inside the skins folder. The page prints the exact path under the skin choice (it is called `obs-skins` and sits in the portal's data folder).
   The name uses lower-case letters, digits and dashes, 1 to 24 characters, for example `obs-skins/mine/`.
2. Put a file `skin.css` in it (up to 64 KB). It is added after the portal's own style, and the page gets the class `skin-<name>` on its `body`, so you can restyle anything.
3. Optional: up to 16 PNG files (each up to 2 MB, names with letters, digits, dashes and underscores) that your CSS uses, for example `url(/skin/mine/frame.png)`.
4. Open the skin choice again and pick it from the list (**Your own skins**).

**Import a theme (no files to move by hand).** Under the skin choice, **Import a theme (.zip or .png)...** opens your system's file dialog: pick a `.zip` made of `skin.css` and PNG pictures,
or a single `.png`, and it becomes a skin of its own and is selected at once. **Import a theme folder...** does the same with a folder, and **Open the themes folder** opens the skins folder in your file manager.
Everything is checked first and nothing is saved if anything is wrong, and the page says why: only `skin.css` (up to 64 KB) and up to 16 PNG files (each up to 2 MB) are accepted, with the names described above, all at the top level of the zip or folder.
Scripts, other file types, sub-folders and paths that try to leave the folder are refused. An import never replaces a skin you already have: a name that is taken becomes `name-2`, `name-3` and so on.
After importing, copy the OBS address again: it now carries the skin.

**Put your own frame over the scene, without writing CSS.** Put a transparent PNG named `frame.png` in your skin's folder (or import a single `.png`: it becomes `frame.png`).
The scene view draws it over everything, at the size of the scene.

- Normal scene: make it **1920 x 1080**. Leave the area where your game capture goes (and any data panel you want to see) transparent. The Game frame's rectangles are in the table above: for example 14, 84, 1280 x 853 in the whole scene.
- Vertical scene: make a second picture named `frame-vertical.png`, **1080 x 1920**, with the game rectangle at 0, 0, 1080 x 720. Without that file the vertical scene shows no picture frame.
- **Your frame picture** (a choice under the skin) says how it is used: **On top of the default frame** keeps Tetherwalk's own frame and panels and draws yours over them;
  **Instead of the default frame** hides Tetherwalk's own frame borders and background, so only your picture and the data panels remain. The choice is carried in the address you copy.
- If the picture is missing or cannot be loaded, the scene stays as it is and the default frame stays.

Tetherwalk ships no Pokémon, Nintendo or Pokélink art, and nothing in a theme you import is checked for rights: a theme or picture made by someone else is yours to have the right to use.
If you want a Pokélink theme, you do not need to copy it anywhere: add it to OBS as a separate Browser source on top of (or beside) the Tetherwalk scene (see Pokélink themes below).

Only CSS and PNG are served. There is no script, no remote address and no other file type: a skin can change how the page looks, never what it does.
The files are yours: use only pictures you have the right to use. They stay on your computer, are served on `127.0.0.1` only and are never sent to your partner.

### Pokélink themes (the graphic option)

Tetherwalk's own OBS view stays simple on purpose. If you want richer art, use Pokélink's own themes: Tetherwalk feeds them.
[Pokélink](https://pokelink.app) is a free fan-made streaming tool by the Pokélink team, with a library of browser-source themes (hosted at `assets.pokelink.xyz`).
Tetherwalk can send your co-op game to those themes, so a theme can show **both** players' parties, badges and graveyard. No Pokélink program is needed.
The switch is in **Settings > OBS view**, under the Pokélink heading, and the alpha offers it. Checked in OBS 33: the basic card (`users=P1`) and the mass multiplayer theme both show the team.

1. Turn on the OBS view (above), then turn on **Let Pokélink themes read the OBS view**. It is off by default.
2. The page now shows three addresses, each with a **Copy** button: the *basic card* theme for you (`users=P1`), the same for your partner (`users=P2`), and the
   *mass multiplayer* theme, which shows both players in one source. They look like
   `https://assets.pokelink.xyz/v2/themes/basic-card/?server=127.0.0.1&port=38125&users=P1&useLocalSprites=true`.
3. In OBS add a Browser source for each address you want (two sources for the basic card, or one for the mass multiplayer theme) and keep "Shutdown source when not visible" off.
4. If you turned on **Show names for the players**, the addresses carry those names instead of P1 and P2: copy them again after changing a name.

Types and natures are sent to the themes for FireRed, LeafGreen and Emerald; on a ROM hack a theme's type badges stay empty, because the hack's own type names are not read. Moves, stats and abilities are not sent.
The page says how many themes are connected and, if a theme was refused, why (a newer Pokélink format, a page that is not allowed, too many sources).
Only Pokélink's own site may connect (a theme saved as a file on your computer connects only if you also turn on the OBS page's switch for a theme saved as a file, off by default); the server answers on `127.0.0.1` only and caps the sources at eight.

Pokélink (pokelink.app) is made by the Pokélink team. The themes, their art and the Pokélink name belong to Pokélink and their theme authors; Tetherwalk is not made by the
Pokélink team and includes none of their code or art.

**Privacy:** a Pokélink theme is a page from Pokélink's own server; it loads its own scripts (fonts, analytics, error reporting). Tetherwalk sends it only
what the OBS view shows, on your own computer, and never the room code. Lives and Soul Link pairs are not part of Pokélink themes: only the OBS view itself shows them.

## Controls

- **Touch:** the on-screen keys (D-pad or stick, A, B, L, R, Select, Start) appear over the game. In **Settings > Controls > Touch controls** you can change the style, size, opacity and position of each key (**Edit layout...**).
  Double-tapping the game picture opens the app's Menu, and so does the Android back button.
- **Controller:** Xbox, PlayStation and 8BitDo pads and most others work over USB or Bluetooth; connect it as you would for any other app. In **Settings > Controls > Controller** you can assign any button.
  By default the buttons are placed like on a Game Boy Advance (the right-hand button is A, the bottom one is B): the Nintendo way, where Circle accepts and Cross goes back. You can switch to the Sony and Xbox way (the labels printed on your pad), where Cross accepts and Circle goes back.
  While a controller is in use the touch keys hide; touching the screen shows them again. Holding Select and Start together for about a second opens the Menu.
- **Sound and window (PC and others):** in **Settings > Sound and window** each window picks its own sound output (for example one window on the TV and one on the headphones), can be muted and has its own volume; the Menu also has a **Mute this window** button. Each window remembers its own choice. On a PC, **F11** switches full screen on and off (the **Full screen** setting remembers it), and the window opens where and as big as you left it.
- **Save a picture:** the Menu's **Save a picture** button (**F12** on a PC) keeps the game's picture as a PNG: in `Pictures/Tetherwalk` on a PC; on Android it lands in Downloads and the share sheet opens.
- **Save a clip:** the Menu's **Save a clip** button (**Shift+F12** on a PC) keeps the last 15 seconds of your own game as an animated GIF, **without sound**, in the same place as the pictures. The last seconds stay in memory only; nothing is written until you ask. **Settings > Sound and window > Clips of the last moments, without sound** chooses Off, 15 or 30 seconds (a phone starts with Off, to save memory). Making the file takes a few seconds and you can keep playing.
- **Keyboard (PC):** arrows move; X is A, Z is B, S is R, A is L, Enter is Start, Backspace is Select; Tab changes speed (that key can be changed in Settings > Controls > Controller). Holding Space (or the right trigger of a controller) runs the game as fast as it can for as long as you hold it, without changing the speed you chose; both can be changed in the same place. With quick signals on and a partner connected, 1 sends "Come here" and 2 sends "Wait" straight from the game, without the Menu (keys and controller buttons can be chosen in the same place; the controller has none to start with).
- **Every key and button:** **F1** on a PC, or **Settings > Controls > Controller > Keys and buttons list**, shows them all as you have them set now. A phone shows what applies to it.
- **Without a mouse:** the whole portal works with only a keyboard (arrows or Tab to move, Enter to choose, Esc to go back) or only a controller (the D-pad or left stick to move, A to choose, B to go back). On a page with nothing left to select, up and down scroll the text. Closing a screen puts you back on the button that opened it.
- **Screen reader:** the portal's buttons, options and pages say their names to the system's screen reader (TalkBack, NVDA, Orca). The game's own picture is not read. This has only been checked by automatic tests, not yet with a real reader.
- Lists and drop-downs move with your finger; they only choose something when you tap an option. Turn on automatic rotation on your phone: the app rearranges itself in portrait.

## If something goes wrong

1. Write down what you were doing and roughly when.
2. If the app closed by itself, the main screen shows a notice with **See what happened**.
3. Always say the **version number** (Settings > About, or the bottom of the main screen).
4. **Report a bug** on the project's GitHub Issues page (Issues > New issue > Bug report): it asks for the steps, the device, the game and the version. **Do not attach a ROM, a patch or a save** to a public report. Open **Settings > About > Public report**: it shows a text with the version, your settings and the last lines of the log, and **no saves, no ROM, no names and no addresses**. Read it, press **Copy the public report**, then **Open the bug form** (it opens the GitHub bug form in your browser; the app sends nothing itself) and paste it there; write what happened in your own words too.
5. **An idea or a question?** Use GitHub Discussions.

The **public report** is a short text that carries the log and the version only, never a save or the game. This version has no private report: nothing that holds your saves can be exported, so GitHub Issues is the only route.

## Frequently asked questions

**The app says my file is not a supported ROM.** The file must be an unmodified original (or the exact base game for a hack). A different revision, a trimmed file or a game that is not on the list is refused. The message lists what is accepted.

**Where do I get the ROM or the patch?** Tetherwalk does not provide or point to ROMs. Dump your own cartridge. A hack's patch comes from that hack's own publisher.

**Do both of us need the ROM?** Yes. Each device needs its own copy of the game (and the patch, for a hack). Nothing is sent between you except the co-op messages.

**Does it have to be the same game?** Yes: the same game, in the same language and the same version of it. FireRed does not play with LeafGreen, and an English
Emerald does not play with a Spanish one. If the two differ, the app says so and you cannot play together. The devices can differ: a phone and a PC play fine.

**One of us is on a different app version.** Update both devices; shared games stay off until the versions match.

**My game says "Link standby..." or the screen is black.** Your partner is probably in a part of the game that you do not share (an intro, a menu or a save). Wait a few seconds. When you play alone, the "Room" line of the Menu may say "waiting": ignore it.

**A Pokémon faints and the game asks for another (Radical Red).** The cursor starts on the fainted one. Press right and then A to pick the next (B goes back).

**A wild legendary "turned away" (Radical Red).** That is Radical Red's obedience rule, not a bug: use a lower-level Pokémon or earn more badges.

**A setting is missing.** Not every option exists in every game. Examples: double bikes, forgetting HM moves, reusable TMs, auto-run, the Safari Zone, trade evolutions, and the app's own randomizer, which the alpha offers only on the original games (Radical Red has its own). The app leaves out what a game cannot do.

**The pair's save is gone or wrong.** Do not play on. Send a report; it can often be restored.

**Why does the app ask me to accept requests?** A shared rule needs both players to agree. Accept the requests your partner's profile sends, or apply it before they join.

**Is this affiliated with Nintendo, The Pokémon Company or the hack teams?** No. See [DISCLAIMER.md](../DISCLAIMER.md). Tetherwalk is free and open source, and provides no game files.
