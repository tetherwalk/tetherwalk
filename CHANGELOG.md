# Changelog

All notable changes to Tetherwalk are listed here, in the style of [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The first public repository is published as a single commit, so this file and the [development log](docs/devlog.md) tell the history that
commit does not carry. The reasoning behind the main technical choices is in [design decisions](docs/design-decisions/README.md).

## [0.1.0-alpha.2] - 2026-12-24

Changes since the first alpha. Both players must update before they play together.

### Added
- `server/load.mjs` measures how many rooms one relay carries on your computer: the delay between two players, and the relay's CPU and memory.
- Relay tests that send damaged messages while a healthy pair keeps playing.
- The app is also in Russian, Portuguese, Polish, Turkish and Indonesian: ten languages in all. Texts inside the game stay in the ROM's language.
- Playing from two homes over a virtual network that the players set up (experimental): the host's screen offers it beside the Wi-Fi, one
  button copies the address and the code together, and when it does not connect the app says what it found.
- That copied invitation is a link, and the app opens it on its join page. While you host or play, it asks you to leave the game first.
- Windows is labelled Experimental from this version on: its package has only been started on Linux with Wine, not on a real Windows PC.
  0.1.0-alpha.1 was tried on one Windows PC. If something fails on yours, please report it.
- Settings: each network field says what it is for, and the app's version has its own line.
- A modified version of a supported game can be added, as a file or as a patch. The app checks it: some can be played together, the rest
  only alone, and its row says which and why. None is promised to work.
- The quick signals "Come here" and "Wait" can be sent with a key or a controller button, without opening the Menu.

### Changed
- An address that already holds its 5 rooms can open a new one when one of them has been empty for 10 minutes with no delivery waiting: the
  room empty the longest makes way.
- The Node relay counts an IPv6 address by its /64 in the per-address limits.
- The first setup has three steps instead of four, and its main button leads the way from the first opening.
- With no games yet, the first screen offers New game and Join with a code first. "Save slots" is now "Save files".
- Settings on a phone: nothing that only a PC has, pages that scroll whole, and more room for each option.
- New game on a phone lying down: the code and Start the game stand beside the QR, with no scrolling.
- Local game opens with one short sentence; the other cases (a hotspot, another home) unfold when they are needed.
- Deleting a save file says what is lost, and every place words it the same way.
- Watching the partner's battle: a small card shows it while your own game goes on; tap it for the whole card.
- After the host starts the game, the partner's app shows it sooner.

### Fixed
- A lost connection to the server or to the host's Wi-Fi no longer says that your progress is saved: what you have not saved in the game may be lost.
- Changing the order of your party in the first seconds after a battle together no longer loses a Pokémon: the experience your partner's
  game sends goes to the Pokémon that fought, wherever you moved it, with the item it holds. Its evolution also waits for it, not for its place.
- A connection lost for a moment while a trade was being saved no longer leaves the same Pokémon in both games and the other in none: once
  you are together again, both games save again by themselves.
- Closing the app while a trade was being saved no longer leaves the Pokémon in both games when your partner still has the last text of the
  trade on screen: both games go back to the save from before it as soon as that text is closed.
- Emerald, FireRed and LeafGreen: saving together no longer says that co-op stopped responding.
- Resetting with a question open that both players answer no longer leaves the title screen without its A button.
- After a trade that was cut and put right, a second interruption in the next save no longer leaves one Pokémon in both games.
- A pair battle that your partner had already finished when their connection was lost now ends by itself for you too, and you keep what
  you gained in it, a caught Pokémon included.
- A wild Pokémon you had just caught in a battle together is no longer lost when the connection drops before the battle ends: it stays yours.
- Coming back after a drop during which your partner had reset their game no longer leaves you stuck at the next scene you share.
- With three players, a connection lost during the save that follows a trade, and then a reset or the app closed, no longer leaves one Pokémon in
  both games and the other in none: each game remembers its trades, and the one that lost it makes it again.
- With three players, a connection lost at the exact moment of a shared save, followed by a reset, no longer sends the games back to the last
  save again and again.
- With three players, a player who drops at the end of a lost battle no longer leaves the one who had lent Pokémon unable to move.
- With three players, what a lent Pokémon gained while its player was cut off is kept, and the items spent in a cancelled battle come back.
- The story of a game that was reset or left no longer enters the save loaded next.
- With three players, a reset after another player had finished the battle no longer leaves the "who fights" card open.
- A connection lost at the exact moment of a shared save, or of loading a save together, no longer leaves the two games at different points.
- Coming back after a cut trade: saving or trading again right away, before both games had loaded their common save, no longer leaves one
  Pokémon in both games and loses the other; a load your partner could not answer is asked again instead of being given up.
- Loading a save now also undoes the Nuzlocke and Soul Link deaths and failed areas that came after it, in both games.
- Nuzlocke: a last Pokémon that faints from poison stays dead; catching lessons, the ghost and Teachy TV no longer use up an area.
- Soul Link: a catch in a pair battle no longer fails the area, and a shiny second wild Pokémon can still be caught.
- Friendly duels kill nobody, your partner's fainted Pokémon cost you no lives, and a fallen Pokémon with no HP no longer blocks the whiteout.
- Resetting during a battle no longer keeps the title screen from offering your partner's room.
- An older save picked before entering, played on and closed without saving in the game: Continue goes on from it, not from the later game you had left.
- No automatic save is taken any more of two games at different points, while one of the two is still at the title screen.
- Two players in one window: the window could give up its hold on player 1's saves, so a second window opened by mistake could write the
  same ones. With three windows already open, the button now says so and keeps your screen.
- Join with a code: when a device that had been found stopped answering, "The other device did not answer" opened again and again and could not
  be closed. It is said once.
- Voice chat: one lost answer from the server switched the voice off at once as blocked. It asks again and waits for the reply.
- In FireRed, LeafGreen and Radical Red, a pair who had never saved with START > SAVE began again from NEW GAME when both had closed the app.
  Coming back to the room now loads the latest point both of them have. The host needs this version.
- A battle together that started while one of the two was in a Pokémon Center stopped in both games with "Communication error". It now starts.
- When the other game stopped answering just as a battle together began, the game showed its own "Communication error" and then left that player unable to move. The battle is now cancelled and both can go on.
- When both players' Pokémon fainted in the same turn, each could choose the other's reserve, and the same Pokémon could come out twice. Each
  player now sends their own. In Radical Red's wild battles the second player can reach their reserves again.
- 0.1.0-alpha.1 never announces a new version by itself (only Settings > About > Check for updates does). From this version on the app tells
  you when it starts, on Android and Windows.
- Android: the first update asks you to allow installs and then to press Update again, but there was no such button. It is there now, and the
  update is not downloaded a second time.
- Android: the back button of a player who is hosting asks before leaving.
- A player whose connection died without closing (a phone that goes from Wi-Fi to mobile data) gets their seat back after 4 seconds of
  silence, when the join names that seat.
- The relays can give a player who closed the app their own seat back (`was` in the [protocol](docs/protocol.md)); the app does not send it yet.
- The relay inside the app no longer waits on a player who stops reading, which could freeze the host: past 4 MB waiting, that connection is closed.
- Wrong room codes sent by viewers count towards the limit on guesses, as the ones sent by players already did, with a made-up seat secret too.
- A modified game played alone: its menu and its Menu button stand inside the window, not half outside its corner.
- Light theme: the texts over the background picture could not be read.
- Long titles, times and save rows no longer run off a narrow phone, in any of the ten languages.
- The "Same Wi-Fi" and "Virtual network" buttons fit an upright phone, and the version in Settings, About is shown whole.
- Setup: "Skip setup" keeps to one line where there is room.
- A question that appears while you play is no longer answered by a button press meant for the game.
- Two players in one window: a controller that is plugged in again goes back to its own player, and a touch key is not left held when the app
  goes to the background.
- When the device cannot save a change to a modified game or to the library, the app says so and undoes it.
- A loaded game keeps its own money, healing and deliveries. With Permadeath and every box full, a fallen Pokémon stays marked until there is room.
- FireRed and LeafGreen: while the recap of the last adventure is on screen, nothing of the other game is written over your own.
- A map's own arrival scene no longer waits for your partner (Professor Birch starts on arrival at Route 101).
- Emerald: when the host lost to the rival on Route 103 and was sent home alone, both players were shut in: the door kept the host inside and
  the story kept the partner outside. The door now opens. In 0.1.0-alpha.1, the host can switch on Individual mode to get out.
  With three players, the same now happens when only one of them was sent home.
- Difficulty in a battle together against two trainers: with Extreme the battle stopped in its first turn and was cancelled in the end. In
  FireRed, LeafGreen and Radical Red the chosen difficulty did not reach these battles, and one opponent could send in the other's Pokémon.
- FireRed and LeafGreen: the difficulty made for these games was never loaded in the app. It is now, and it also changes the battles you fight
  alone at any level but Original.
- After loading an older save and playing on without saving in the game, closing the app and pressing Continue went back to the later game you
  had left. It now goes on from the one you loaded.
- What you both saved in the game while only one of you had updated the app, or just before a crash, was not loaded by Continue, which went
  back to the last automatic save. Continue now keeps the newer save when both games hold it.
- On the first route of the story, the first player to arrive now waits there for the partner, and the scene starts for both when the partner
  comes. Before, both had to walk in at almost the same moment.
- FireRed and LeafGreen: in the laboratory, a player who heads for the door while the partner waits for their choice of starter is told so at once
  and goes back one step, free to choose. Before, both could stay waiting.
- FireRed, LeafGreen and Radical Red: if a partner restarted their game while you waited for them to choose a starter, a fossil or the dojo's
  prize, neither of you could go on. You are now taken back to your last save together, and both choose again.
- A starter or fossil that cannot be picked now says why, and a partner drawn aside no longer blocks the way.
- Three players: a settings request is answered to the player who asked, and a battle of two no longer ends because of the third one.
- "Ask first": two or three players who pressed into the same door at once no longer stay waiting for each other.
- With Permadeath, Soul Link or lives, a Ninjask and the Shedinja that came from it count as one Pokémon: with both in the same party, if one
  faints, both count as fallen. Seen in a test on Emerald, not yet in a real battle; Radical Red uses the same code and has not been tried.
- Radical Red with Permadeath, Soul Link or lives: a fallen Pokémon could be copied over others in the PC. It now stays in the party at 0 HP.
- A report leaves out a save that cannot be read, instead of packing it empty and writing that over your own when restored.
- A file the app refuses is explained in the app's language.
- Both games of a pair read the same dialogue mode when the host never changed a setting.
- The Spanish, French, German and Italian app name the save menu as those games write it.
- Voice chat with push to talk: leaving a room with Talk left on, or letting go of the V key over another window, kept the microphone open, also in
  the next room. Now it always starts silent. Locking or putting away the phone with Talk on closes it too.
- A player who talked to the trainer just as their partner asked them into that battle was left out of it, and the other game stopped with
  "Communication error". Whoever is asked now waits still until the battle starts.
- The text cursor no longer hides the first letter of an empty field.
- The pair's first trade, before any joint save: a restart during the trade scene left one Pokémon in both games and lost the other. Both
  games now save before that trade is final.
- Changing map or starting a battle could, now and then, end a pair battle that began right after in the game's link error screen, or make a
  story step vanish from both games.
- With permadeath or lives, losing a pair battle could bring the last Pokémon that fainted back alive and spend no life.
- Continuing together right after a shared save no longer goes back to an older one when your partner's game gets in a moment before yours, and a
  game left on purpose for an older save does not come back after a save that failed.
- After a trainer battle in which a Pokémon gained a level, the talk that follows no longer leaves one player waiting for the other to finish it.
- FireRed and LeafGreen: a trainer you had beaten could be waiting to fight again after Continue.
- A text or question that only one of you had just seen no longer leaves both games waiting for ever when you then reach it together.
- A warp or a short lost connection in the middle of a scene you watch together no longer leaves both games waiting at different questions.
- A long lost connection in the middle of a scene you watch together no longer leaves the two games at different points of the story.
- An automatic save is no longer kept while something your partner sent you is still on its way.
- Three players: a lost connection while a save is loading, or while choosing who fights, leaves a player in another save or unable to move far
  less often (one case is under Known limits), and an item used while the third player was away is spent once.
- A partner who resets the game is no longer waited for in a shared scene or question.
- In a scene you watch together, one lost message no longer keeps your partner waiting.
- If your partner left while you were in a menu or a battle, their request to watch a scene could leave you standing and waiting later.
- A damaged list of gifts waiting to be delivered is read from its spare copy, and you are told when a gift is lost.
- A host whose only network is a virtual network now sees the address to give the other player.
- Playing over a virtual network: the join messages say that codes change, when another VPN may be in the way and that both must be in the same network; a pasted message with the link, or the text of the join QR, fills the code and the address.
- Windows: when a part of the app does not load, the message says that Windows or an antivirus may have blocked it, instead of asking to install again.

### Known limits
- Both players have to update.
- 0.1.0-alpha.1 does not announce this version by itself: use Settings > About > Check for updates, or the website.
- Windows is experimental: its package has only been started on Linux with Wine, not on a real Windows PC.
- Android has been tested in an emulator and in a real game on one tablet, joined to a Linux computer; no phone has been tried yet.
- Voice chat works between two computers only and is experimental: it has not been checked in a long real game.
- Updating with a package signed with the final release key has not been tried.
- Virtual networks: the connection was tested between two Linux computers with Tailscale and Hamachi, and with WireGuard on one computer with
  two separate networks. An Android tablet has also played with a Linux computer over Tailscale. Windows, phones and other programs have not
  been tried.
- Radmin VPN has not been tried, and neither have two homes with different internet connections.
- A pair stuck in the truck, on the stairs or waiting for each other with 0.1.0-alpha.1: update both devices, open Saves and press Load on the
  newest autosave. Do not start a new game.
- While only one of you has updated, Saves can say there are no copies yet. They are still on the device and show once both have updated.
- If your partner's app closes and you keep playing, save from the game's own menu before they come back: joining again loads the newest save
  you both have.
- If the connection drops during the save that follows a trade, playing on together can take you both back to before that trade: make the
  trade again.
- If the connection drops or a game closes during a trade or the save after it, check both parties before you go on. In a simulated test with
  two failures in a row, one trade between two players ended with a Pokémon duplicated and another lost. We have not seen it in a real game.
- One-time gift Pokémon, such as Beldum, Castform or the Lavaridge egg: take them only while you are both connected. If one of you takes it
  while the other is away, or the connection drops as you receive it, the other player can be left without it. If it happens, open Saves
  together and load a save from before the gift, not the newest one. We plan to fix this in a later version.
- With three players, if the connection drops while a save is being loaded, one of you can stay in the game from before the load: press Load
  again.
- With three players (experimental), a Pokémon can end up in two games: you trade, load together a save from before that trade, and then one
  of you resets and presses Continue. Until it is fixed, do not load a save from before a trade with three.
- FireRed, LeafGreen and Radical Red with three players (experimental): at a choice between two things, such as the Mt. Moon fossils or the
  Fighting Dojo's prize, the third player gets neither and the game stops for all three. Before anyone chooses, the host opens Settings and
  sets Story to Individual: then all three get theirs. Once stopped, that does not free you: close the game without saving and go back to
  your last save. With two players it does not happen.
- With three players, a cut right as a shared scene starts can leave someone without that scene's money or common items. Key items and HMs
  always arrive.
- Radical Red with Permadeath, Soul Link or lives: a fallen Pokémon stays in the party at 0 HP.
- Radical Red takes longer to save, so saving together can still say that co-op stopped responding. The save goes on and finishes: wait for it.
- Settings page 10 needs scrolling in some languages on a 2560x1440 screen at 144 dpi.
- No game has been played to the end by two people yet.

## [0.1.0-alpha.1] - 2026-12-07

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
