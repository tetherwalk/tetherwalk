# Changelog

All notable changes to Tetherwalk are listed here, in the style of [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The first public repository is published as a single commit, so this file and the [development log](docs/devlog.md) tell the history that
commit does not carry. The reasoning behind the main technical choices is in [design decisions](docs/design-decisions/README.md).

## [0.1.0-alpha.3] - 2026-12-24

- On Linux, the app no longer closes by itself after a cut in the connection.
- On Linux, the receiver of some wireless keyboards no longer counts as a controller. It took player 1's place, and with two players in one
  window the second controller was left with nobody.
- Radical Red: a duel or a pair battle no longer leaves you a tile away from where you were.
- With the voice chat on, the app no longer freezes, now and then, when a player leaves or you close it.
- On Windows the app can play and save when its folder has an accent in its name, as with a user called José. Before, it said there was no room
  to save the game.
- Moving to another phone or PC: "Save files" can copy every game on the device into one file and bring them all back, with their save files, rules, partner and checkpoints.
- When together mode stops you because your partner is somewhere else, the notice says where they are, so you know where to go.
- **Open the bug form** opens it with the app's version, your system, the kind of PC, the game and its language already filled in, and the
  form asks whether you were playing from two homes.
- Help is one page with a topic for each thing that goes wrong, and it opens at the right one: from a file that is refused, and from the wait
  when the app does not find your friend's game.
- A load no longer throws away play you had not saved: the game as it was is kept in Saves, and "Save now" keeps its own entry.
- When a story moment asks the partner to join, a B pressed to run or to skip text no longer cancels it: hold B for about a second to stop
  waiting. A partner who walks into the same moment joins it, whichever tile they step on.
- Importing a save from another game (say FireRed into Emerald) now asks first, a file that may be damaged is said to be, and the confirmation shows what is in it.
- A page with the steps to play from two homes, for the player who creates the game and for the one who joins, opened from Local game and from
  the message of a join that failed.
- When joining fails, the app shows a title and numbered steps for that case. When one of the two has an older
  version, it also says where the newest one is.
- "Hide codes on screen" in Settings covers room codes, addresses and QRs, for players who stream; choosing one shows it.
- After an update the app says once what is new.
- While only one of the two has updated, the Saves screen lists the saves you share and says that they work again once both have updated. After
  opening the app again it could say that there were none.
- On Linux the app now says when there is a new version and links the download page; it downloads nothing there.
- A question with a long text can be read to its end with a controller or a keyboard.
- The settings search finds an option by an everyday word in any of the app's languages, also when its name uses another one, and looks in the
  descriptions when no name matches.
- A game or a patch can be added from a `.zip`, and a copy of a supported game whose empty end was cut off is accepted. When a file is refused,
  the app says what it is.
- A modified game that changes how the game works inside can be tried together, on trial. If it behaves differently from what co-op expects,
  co-op stops, you play on alone and nothing is written to your save. "Earlier saves" in its menu puts back the copies kept before playing
  together.
- FireRed, LeafGreen and Radical Red: the dojo's Pokémon and the Mt. Moon fossil can still be chosen by a player who joins after the other has
  chosen. Before, their choice was already closed and they got neither. A save where it was already closed stays closed.
- A Radical Red 4.1 file that is already patched is accepted as it is, with no need for the original game and the patch. It was refused before,
  with a wrong reason.
- On a Steam Deck and other small consoles, and on a television in Steam's Big Picture, the app starts with larger text.
- Battles together say what the other player is doing: choosing their next Pokémon after a faint, or running, which ends the battle for both. When
  both pick the same reserve, the one who has to choose again is told why.
- In a lift, the floor one player picks counts for both. The partner could come out on the floor they had left.
- The partner's follower no longer blocks the way after a story moment.
- In Together mode, the Picnickers of FireRed and LeafGreen, and the gym leaders, the League and the own bosses of Radical Red, wait for the
  partner like every other trainer. They could be fought alone.
- Prepare OBS says when the Pokélink theme address cannot be used, instead of leaving the theme out without a word.
- A question that opens during play ignores the keys for a moment, so a press meant for the game does not answer it.
- A join that cannot be made (the six save files are full, for example) says so, instead of blaming the server's address.
- Messages about something that failed use plain words, say what to do next and whether the saved game is safe.
- A "We are stuck" page in the game's Menu: what the game is waiting for, things to try in order, and the way to the problem report. Nothing is
  sent by itself.
- Help also says what to do when the game is slow or your partner moves late.
- Help says which key of your keyboard is START, next to how to save.
- The introduction and the guide say what each player keeps (team, PC boxes, bag, money and a save of their own) and what the two share.
- On a PC, a player who never finished the setup, like a friend who comes in by an invitation, is told the keys once, in the first game. On a phone the app says once how the menu opens.
- A search result in Settings opens its section when the section starts closed.
- The card of each game in the library tells when it was saved by the player's own clock, as every other list does.
- The microphone test in Settings stops when its page is left.
- A phone player who has not joined yet, or whose phone dropped out, can be shown the QR again or removed from player 1's page, with a controller
  too. Before, their place stayed taken.
- When a phone joins a game that is already open, its sound comes out of the phone only, not out of the computer as well.
- Playing on your own, "Join" is offered only while your partner's game is there, and a join with no answer leaves your game as it was.
- Three players: leaving in the middle of a battle no longer leaves "A battle is on" over the next game.
- Three players: in a new game's intro and in shared scenes, what one partner does is no longer taken for the other's: the character chosen,
  the wait for a name, the text speed and the invitations. When one leaves, what the other had agreed to stays. Quick signals and
  faint alerts name the right player, and so do the arrow and the request to load a save. The sound of somebody leaving plays also while
  the other one stays. When both partners ask you to accept a story scene at the same time, neither is left waiting.
- What you play before your partner arrives is kept too: if their arrival loads your last save together, the game you had is in the Saves list.
  That list now names a game kept while your partner was away for what it is.
- After a reset without saving, nothing of the game you lost follows you: no story request that answers by itself, and no change of map
  that pulls your partner along.
- Cheats work again after going back to a save from before they were turned on. The app showed them as on and they did nothing. The money cheat
  fills the wallet once per loaded game, and no longer at every change of a setting.
- Achievements of a challenge, such as Nuzlocke, can be earned: until now the game was never told which challenge you had picked.
- Emerald, FireRed and LeafGreen: a player who took the story from their partner never got the Pokémon that roams the region. Each player now
  has their own, also in a game already under way.
- Emerald, FireRed, LeafGreen and Radical Red: a Pokémon the story gives once, such as Eevee or Beldum, is each player's own. If one of you
  took it before the other joined, the other found it already gone.
- In Together mode, a player whose partner is elsewhere can walk into a Pokémon Center and up its stairs. Some of them held the player still.
- The Final Duel: whoever asks for it waits still until the answer. Talking to a trainer meanwhile stopped the duel from starting.
- Battles together also say which item the partner used, what they caught, and that your partner fights on when your own Pokémon are all down.
- Notices during play are read whole: a long one moves to the top and makes its text smaller, clear of the keys on a phone.
- Emerald: when you play alone, Custom difficulty now also reaches the second trainer of a battle against two trainers.
- A partner who resets or loads another save no longer leaves you waiting in a scene, at a door or in front of a text. A battle of theirs you
  were watching ends with it, and nothing of the game they left reaches yours later.
- The game's Menu says when nothing has been heard from the partner for 10 seconds.
- Local game: a host who leaves to the menu and comes back finds the same room, with the same code. It used to open a new one, and the partner
  stayed in the old one.
- Settings: after a reset, one key never does two things at once, and the reset of the overlays says everything it puts back.
- A battle together that your partner had already finished when they left counts for you too, with what you caught in it. It was cancelled for
  you only.
- Three players: when the connection drops during a battle, the partner whose Pokémon were lent keeps the experience those Pokémon gained in
  the meantime, gets back the items spent in a battle that was cancelled, and pays for a loss from the money they have then.
- Opening the game's own help with L or R, or saving, no longer brings up the "Co-op stopped responding" notice.
- Closing the game and opening it again at once no longer says that the room is full: it tries again by itself for some seconds until your place is free.
- After a long cut in the connection you are back with your partner within 20 seconds of the network's return. It could take up to a minute more.
- When your shared save and your partner's do not match, the notice says how to match them again: load one together from the Saves list.
- Continuing together right after a shared save no longer goes back to an older one when your partner's game gets in a moment before yours.
- What your partner did and never saved no longer enters your game when they leave, or start their game again, while you are at the title screen.
- While a Local game is offered or looked for, the screen stays on (up to 15 minutes), as "Keep the screen on while playing" says.
- When your partner's app is behind another one or its screen is off, the notice says the host's app is asleep, instead of only that the device did not answer.
- A typed code that finds no game says to ask your partner to open Tetherwalk, leave it on the screen and read you the code it shows now.
- After a typed code finds no game, the search goes on for up to 5 minutes while that notice is up, and you join by yourself when your partner's app is back on the screen.
- On a phone, the page of the game you host says to leave it on screen: with another app in front, your partner cannot find the game.
- Local game: the host can remove a guest from the game's menu. The guest leaves and the old code no longer lets them in; their saves stay on
  their device.
- Local game over a virtual network: on Android, "Share invite" on the host page sends the invitation through the phone's share sheet. The page
  also follows a virtual network that is turned on or off, and a whole invitation link can be pasted where the server goes.
- On Windows and Linux, a setting can make invitation links open Tetherwalk with the room already filled in; joining is still up to you. It is
  off until you turn it on.
- Radical Red: the Pokémon that follows your partner walks the way they walk, and is hidden when the game hides it.
- The balloon over your partner tells apart a battle, a talk, a shop or PC, a menu and a moment away. When you have pressed A at a shared text
  and they have not, after ten seconds they are the one told that you are waiting.
- While you wait at a door or stairs for your partner to follow, hold B to go back. Not at lifts, only with two players on the same version, and
  not in the Safari Zone.
- When each of you stops at a different story moment waiting for the other, you are told which one has to go where. Not in free mode.
- If Extreme+ stops working in a battle, both players are told once after it, and it does not cost you the Hard badge.
- A new room rule, "Hardest Pokémon to catch", raises the catch rate of rare Pokémon; common ones do not change and a ball can still fail. Off by
  default, and in Radical Red only with the mod's settings instead of the hack's.
- Emerald, FireRed and LeafGreen: a new randomizer option, "Trainers' Pokémon evolve", with their level or fully evolved from level 30, 40 or 50.
  Off by default.
- The random profiles, except IronMON, let HMs be used from the bag, so a team that cannot learn one does not leave you stuck. Random shops keep
  evolution stones on sale where they were sold.
- Locked achievements that count something show how far you are, such as 31 of 50.
- The controller can type: press A on a text field of a handheld or a TV with no system keyboard and one comes up on screen.
- Fast-forward goes up to x8. A device that cannot keep up goes back to x4 and says so.
- PC, two players in one window: both games are drawn at full size, the controller works the panel before playing, and a player with no
  controller is told to connect one.
- A trainer AI setting that another choice overrides says that it has no effect, and why.
- The route guide says that roaming Pokémon, swarms and secret fishing spots are not listed, and in Radical Red warns when the game's own
  randomizer is on, as the Pokémon may differ.
- The game's Menu shows the delay to your partner.
- In a Local game the screens say who has to choose Start the game, that the host can start before the partner joins, and that it is your partner
  who lost the connection. The story invitation asks you to walk over.
- Leaving on your own now asks first, and leaving or loading a shared save says what will be lost and how to come back.
- Prepare OBS warns that the game capture can show the room code, the QR code, your address and the Wi-Fi password, and the option to show the
  room code says that everyone watching can read it.
- On Android, the card of a game whose playing time is kept only inside the app says that uninstalling erases it, and has "Keep a copy".
- The settings file inside a problem report leaves out the words used to find the host.
- The co-op part of the game does less work on each frame.

### Fixed
- Three players: after loading a checkpoint from before a trade or a gift, turning a game off and on could repeat that trade in one game
  only, so a Pokémon was in two games or in none. All three now end with the same Pokémon each.
- Three players: whoever continues the saved game that the others left for a checkpoint is taken to that checkpoint too.
- Three players: whoever comes back from a cut while a checkpoint is being loaded is taken to it, and the other two are no longer sent
  back to their last save because of it.
- A Pokémon the game gives only once is offered to each player by what that player has received, so a connection lost during the gift
  leaves nobody without it.
- A Ninjask and the Shedinja that came from it are two Pokémon again for Permadeath, Soul Link, lives, "held items back" and trades. Before,
  if one fainted both counted as fallen, and one could be given the item of the other. With Soul Link both still answer to the area where
  their Nincada was caught.
- A Pokémon you got from your partner and then put away, at the day care or, in Radical Red, sent to the PC, is no longer given to you a second
  time when a save is loaded after a cut.
- The pause box no longer says you are not connected to your partner when they are connected but not yet in the game.
- Radical Red: with two wild Pokémon every Ball asks which one it is for, and on the first encounter of an area any Ball in the Balls pocket
  counts.
- Randomizer: an area with a single type keeps it when few species fit.
- The achievement for beating all eight Gym Leaders as a pair can be earned: a pair battle you win marks the leader in both saves.
- Names and battle lines are no longer cut inside an accented letter, and names keep their capitals.
- The "Next" line of the progress overlay is in the app's language and names the leader of the first badge you are missing in the game you are
  playing. It was in English and always named Hoenn's leaders.

### Website

- The website is also in French, German and Italian, seven languages in all.
- The help page has a section of steps for when something does not work, a search box and links to its parts at the top.
- The home page shows, under the downloads, what the version on offer brings.
- The website reads better on old and slow phones, with large text, in Windows high contrast and on paper.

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
