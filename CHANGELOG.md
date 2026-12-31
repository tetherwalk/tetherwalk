# Changelog

All notable changes to Tetherwalk are listed here, in the style of [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The first public repository is published as a single commit, so this file and the [development log](docs/devlog.md) tell the history that
commit does not carry. The reasoning behind the main technical choices is in [design decisions](docs/design-decisions/README.md).

## [Unreleased]

## [0.1.0-alpha.6] - 2026-12-31

New options and many corrections. Update both apps: several corrections need it on both sides, and trades and gifts between alpha 5 and
alpha 6 are refused until then. What is experimental or marked "off by default" changes nothing until you turn it on.

- **Everyone keeps their own character**: each player is now the boy or girl they chose in the intro, in every game. If you want Player 2 to
  take Player 1's gender as before, set "Player 2's gender" to "Same".
- **Continue my game**, new in the menu you get by talking to your partner: offer the story of your saved game. If they accept, they go on
  from there with their own team, boxes, money and Pokédex; their story items change to match, and single battles you already won (like a
  Snorlax on the road) do not come with it. A copy of their game is kept first. Separate stories only; you must both be in a Pokémon Center.
  Not in Radical Red.
- **The randomizer turns the National Pokédex on by itself** in Emerald, FireRed and LeafGreen, so Pokémon from other regions show in it from
  the start. The "Wider world" achievement now waits for the Hall of Fame.
- **FireRed and LeafGreen with the National Pokédex from the start**: the guard at Indigo Plateau no longer shuts the Elite Four's door before
  your first League, and Celio no longer opens his Ruby quest in the middle of Bill's trip. A game already stuck there is put right.
- **The app's randomizer in Radical Red**: you can use it instead of the game's own. It is off by default and Experimental; choose it before
  your first Pokémon. Moves, TMs, gifts, trades and shops are not shuffled there.
- **Mossdeep Gym and the Trick House's turning floor** (Emerald): the people and statues your switches turn stay where you turned them. With your
  partner in the same room they went back to your partner's arrangement and could shut the way you had opened.
- **Trainers with long names** are named in full in every message of a pair battle (FireRed, LeafGreen and Radical Red cut them after 7
  letters).
- **Pair battles**: when the second trainer switches a Pokémon out or uses an item, the message now names that trainer.
- **Radical Red, a rare freeze**: in long games the picture and the music could stop for good, with or without a partner beside you. The mod
  now catches it before it happens.
- **Radical Red, special battles**: after one fought together (Miltank's inverse battle, the Audino training), the rule of that battle could
  stay on for the player who joined, in their next battle. It now ends with the battle.
- **A pair battle won just as the line drops**: if the partner's connection fell in the moment between the end of the battle and the map, the
  trainer stayed beaten but gave nothing; a Gym Leader treated that way never gave the badge. The win now stands.
- **A Pokémon given after a battle**: when both players talked to the giver at the same time and each won their own battle (the Day Care
  breeder on Route 5 in Radical Red), each could get two. Now each gets one.
- **What a trainer gives after a battle won together**: it reached only the player who had talked to them, and the trainer was gone for the
  other (about thirty people in Radical Red; in FireRed, the Rocket who hands over the stolen TM in Cerulean City). Now both get it.
- **Radical Red**: the TMs of Lt. Surge, Koga, Sabrina and Clair now reach both players too, not only whoever talks to them.
- **Radical Red, pair battles**: when a Pokémon leaves with U-turn or Volt Switch, and when one Mega Evolves, the message names its own trainer
  on both screens.
- **Radical Red, pair battles**: each player can use their own Mega Evolution, even if the other used theirs on an earlier turn. The host needs
  this version.
- **Radical Red, battles that were skipped**: a battle the game offers again, or that comes after another in the same scene, is fought by both
  players: Lance in the second League, the rematch at the Copycat's house, Ketchup's next battle, each battle paid to the Coach, Oak's two and
  others. The bikers of Three Island are four battles, one after the other. Meeting an ordinary trainer no longer pulls a boss into the battle.
- **Radical Red, Clair** is the eighth gym leader for the mod too: the leader count, the trainer card, the next goal and the level cap. Lance counts
  as Elite Four. A randomized run already begun with themed leaders changes the teams of several characters.
- **Mauville's gym in Emerald**: the floor switches no longer wait for your partner in Together mode. Each player moves their own barriers,
  and going to your partner there gives you theirs, also when each plays their own story. With the barriers moved and your partner far away,
  the gym's door no longer keeps you inside.
- **Together mode, scenes that start by themselves**: in Rusturf Tunnel, smashing the last rock with your partner far away left both of you unable
  to walk or open the menu. Now you both keep moving, and the scene starts once you are together. The same goes for the other scenes of this
  kind in Emerald, FireRed, LeafGreen and Radical Red, also after answering "Later".
- **Together mode, the S.S. Anne**: if one of you lost a battle aboard and woke up in Vermilion City, neither could get back to the other. The
  one aboard can now walk out, and the ship leaves for both. The same goes for other story doors with your partner one map further on.
- **Two players on one tile with a single way out can both leave it**: in Mossdeep Gym, after Tate and Liza, each could be held there by the
  other's character.
- **Pokémon League, Together mode**: if one player's whole team fainted and the other won the battle, neither of you could go on. Now the one
  inside is brought back to the other and you start the League again together, with your teams, money and items as they were. If it happens
  against the Champion, the win counts for both. Both players need this version.
- **Pokémon League lost with the connection down**: if one player's whole team fainted while the line was down, the reconnection gave them back
  the partner's progress in the League and its first room shut on them for good. Now both of you start the League again, as when the line
  is up, and a player already shut in there is taken to the partner. A League you already won stays won.
- **Pokémon League won by one of you**: if you win the last battle while your partner's team has fallen, the ending now saves both games
  together, so your partner keeps the title and is not taken back inside the League. In Emerald they also get the scenes that follow it.
  A League already won opens again from its first room, also for two who had never saved together.
- **Pokémon League won while your partner was busy elsewhere**: if they were in a battle or a menu when your ending was saved, their game
  went back to the last save made together when you returned, and they lost what they had played since. Now they stay where they are, and both
  games are saved together as soon as both can. Both players need this version.
- **A story gift that did not fit in your bag** is no longer lost when your partner gets theirs: make room and ask again, or it arrives by
  itself. Next to an older version, the player with the older one still loses it.
- **A Pokémon you can buy again and again**, such as a Game Corner prize, now goes only to the player who pays for it. Gifts, and what can be
  bought once, still reach both. The buyer needs this version.
- **A boulder your partner pushes while you are in a battle or a conversation** now ends up in the right place once you are done, and a tree
  they cut or a rock they smash meanwhile goes away for you too, even if they have already left the area.
- **A Ball, Poké Doll or Fluffy Tail you chose but never got to use** in a wild battle fought together, because your partner caught the
  Pokémon or ended the battle first, now goes back to your bag.
- **The ferry from Vermilion City** (FireRed, LeafGreen, Radical Red) takes each player on their own once the S.S. Anne has left: nobody waits
  for a partner who is already on an island, and each picks where to go.
- **Radical Red: the gift after Lostelle's rescue and the one after the ghost of Pokémon Tower** also reach the player who lost that battle.
- **Going back to Together after playing apart**: the app now says how: talk to your partner in the game, pick Reunite, then choose Together.
- **An empty-looking TM pocket is put right**: if yours looked empty after using a field move next to your partner, your TMs show again when
  you load the game.
- **Radical Red, Together mode**: a player far from the partner is no longer pushed back from a spot whose scene is already over, such as the
  entrance of Celadon City's Game Corner after the fourth badge.
- **Pair battles, medicine on your partner's Pokémon**: a Potion, a Revive or an Ether used on one of them was spent but only worked on your own
  screen, and a Revive could stop the battle for ever. It now works in both games. Both players need this version.
- **Pair battles, when your partner is using your last Pokémon**: if yours on the field fainted, you were asked for nothing and could only watch
  until they took it back. You now send out one of theirs in the meantime. Everybody still goes home with their own. Both players need this
  version; next to an older one it stays as it was.
- **Emerald, the cable car**: with one player below in Route 112 and the other already up in Lavaridge or on Mt. Chimney, neither could get to the
  other: the cable car waited for both and so did Jagged Pass. Now the attendant takes whoever asks, and Jagged Pass only waits for your partner
  when you carry the Magma Emblem. Side by side, each player asks for their own ride. Both players need this version.
- **Emerald, the boats**: with one player in Dewford Town and the other back on the mainland, Mr. Briney refused both and nobody could get to
  the other; the first crossing of the S.S. Tidal had the same trap if one of you woke up ashore. Now the boat takes whoever asks when the sea is
  between you. The first sailing, which is part of the story, still waits for both. Both players need this version.
- **Emerald, Norman would not battle**: if you and your partner beat the same Gym Leader each on your own at about the same time, that badge
  counted twice and Norman only talked, with no fifth badge and no way on. Now each badge counts once. A game that already has the fault is
  put right a few seconds after you load it, even if your partner has an older version.
- **FireRed, LeafGreen and Radical Red, the credits after the League**: if only one of you beat the Champion, the winner stood outside
  with no credits until the other came back, and then both saw them. Now whoever wins sees their own credits at once, and nobody else's.
- **Emerald, the Champion's room**: if you beat Wallace together while one of you was still in the room before, that player walked in to a
  shut door with no way out. Now the scene goes on for them too and the door to the Hall of Fame opens.
- **The Hall of Fame**: a player already standing in it is no longer called out to fight your partner's Champion. In FireRed, LeafGreen and
  Radical Red, when two players with different starters beat the Champion together, the win now counts for both.
- **A game that froze for good near somebody who walks in circles**: coming back from a battle while your partner stayed on the map could leave
  one of those people off their path, and your game stopped answering. Seen on Radical Red's Route 21; it could happen in every game.
- **Radical Red, pair battles, two Pokémon that faint at once**: when an opponent's last Pokémon and one of yours fainted in the same turn, the
  one you chose next could fail to come out, your team was shown with repeated Pokémon and the battle never went on. Now it comes out as it
  should. The host needs this version.
- **Radical Red, pair battles with an empty side**: if a trainer had already run out of Pokémon and two more fainted in the same turn, the menu to
  send out the next one could refuse every choice for ever, or a player lost their place in the battle. The next Pokémon now comes out as in the
  other games, also against two wild Pokémon when your partner has just revived one of yours. The host needs this version.
- **Together mode, guards and ticket counters**: the ticket check at the S.S. Anne's pier, Cycling Road's gates and the counters of the
  museums in Pewter City and Slateport could hold a player whose partner stood on the other side, or take away a ticket already paid. Each
  player now shows their own ticket, gets on and off their own bicycle and pays their own way in.
- **Mt. Moon, the fossils**: with one of you waiting after taking a fossil, the other could be left unable to get past the trainer in front of
  them, and neither could go on. That scene is now played alone and both of you carry on. And a wild battle that starts while you step
  onto the tile of a story scene no longer lets you walk past it. Both players need this version. On an older one, restart one of the two
  games: both go back to the last save.
- **Three players at the fossils**: the two who had already chosen stood on the only tiles from which the third could take one, and nobody
  could go on. You now walk through a partner who is waiting for your choice.
- **Pair battles, X items**: used by the player who joined on a Pokémon of the other player, they were spent and did nothing. They now work.
- **Radical Red, Cerulean Cave**: after Viridian Gym's last scene, taking a step while the screen faded could start another scene just as the
  cave loaded, and leave both of you unable to move. You now stay still until you arrive. In every game, a shared scene asked for on a map
  you have already left is dropped instead of holding a player, also with a partner on an older version.
- **Radical Red, a switch that stayed on for your partner**: the game keeps 28 switches of its own for a single battle (no experience, an
  inverse battle, a level limit and so on). One player's could reach the other, whose next battle was then played under it. Each game now
  keeps its own.
- **Radical Red, the trade at Route 11's gatehouse**: when one of you traded there, the other could no longer do it. It is now done by both, like
  the game's other trades. The same goes for a few other people who give something once after a choice.
- **Trainers who walk about**: one who spotted the guest could stop halfway, and the guest could not move (seen on Route 103). He now comes all
  the way. The guest needs this version.
- **The guard at the stairs of Mossdeep's Space Center** steps aside for good, also when both of you talk to him at once.
- **Trees and rocks**: if your partner cut a tree or smashed a rock while you were on another map, you now find it gone when you arrive too. In
  Separate stories, a rock of the story that your partner smashed no longer vanishes from your game.
- **Text size "Extra large"** on large, high-resolution PC screens.
- **The website** is now also in Polish, Turkish and Indonesian.
- **The app in Korean**, the interface only: the texts were written and read twice by AI and wait for a native reader.
- **French proofread** by [klopez-dev](https://github.com/klopez-dev): some 500 texts of the app and the game read better.
- **Your partner's screen, live**: watch it while they battle on their own, if they turned sharing on. The two of you only, with a sign on
  the screen of whoever shares and a Stop button. Off unless they choose it.
- **Three players**: the picture of your battle is only sent while somebody is watching it.
- **Speed up shared scenes**: while every player fast-forwards and has it on, a story scene plays faster. Nothing is skipped. Off unless you
  choose it.
- **New challenge rules**, off by default: **Cage match** (after each gym badge you two fight, one Pokémon each at level 50; the loser's is
  gone for good) and **No held items**. There is a **Cagelocke** preset too.
- **Second catch**, off by default: when one player catches a wild Pokémon and the other one still stands, the other player meets it alone
  right after.
- **Leader TMs reach both**, off by default: a Gym Leader's TM also goes to a friend who was somewhere else or joined later. TMs missed
  before you turn it on are not given back.
- **Hair color** for May and Leaf, and orange, pink and teal in **Clothes color**. Your partner sees them too, if they have this version. Off
  unless you choose them.
- Two new screen filters redraw the game's pixels at your screen's resolution: **Smooth outlines** and **Smooth curves**. Off unless you
  choose them.
- **Each player in their own language** (experimental, off by default, in Settings > My game): two or three players of the same game,
  FireRed or LeafGreen, can play together with copies in different languages. Each game shows its own texts, each player turns their own
  pages and the game waits at the end of a message. Turn it on on every device; everyone needs this version. So far it has only run in
  automated tests, which play stretches of the story in every pair of the five languages. Not in it: Emerald, Radical Red, modified
  copies, and the battle text while you watch your partner.
- **Soul Link after a reset to the joint save**: a Pokémon that fell in your partner's game after the save, a game they are sent back
  from, no longer buries your linked Pokémon. Likewise a species they saw there no longer stays seen in your Pokédex with the shared
  "seen" rule.
- **Shared Pokédex "seen" after a reset**: when your game loads an older save, your partner's seen species are sent again, instead of
  only once they see a new one.
- **Two players changing the same thing in the story at the same moment** end with the same story; before, each game could keep the other's
  value until the next time somebody joined. Every player needs this version.
- **Three players, separate stories**: somebody who comes back in another player's place is asked before their story is merged, as in their
  own place.
- **Partner HP and progress on the portal**: they no longer stay frozen when the partner's connection drops and comes back within a
  moment (for example Wi-Fi to mobile data).
- **A story scene cut half way** (the line drops, or your partner leaves, in the middle of it or of its battle) can be played again by
  walking on. Before, it was skipped or left half done, sometimes with somebody standing in the way.

## [0.1.0-alpha.5] - 2026-12-28

Corrections to alpha 4, with no new feature. Update both apps. **On Android, download this version from tetherwalk.com and install it over
the one you have**: earlier versions cannot install an update from inside the app. Your games, saves and settings stay.

### Updating and sharing on Android
- "Update" inside the app installs the new version. Up to alpha 4 it downloaded it and then said it could not be installed, on every phone
  and tablet. If your device refuses an install for another reason, the message now offers the download page.
- The bar that shows the download's progress can be seen on the light theme.
- Sharing an invitation or a picture of the game opens Android's own share screen, the buttons that open Android's settings are there, and
  the phone's own Wi-Fi closes when you end a Local game hosted on it.

### Story, scenes and reconnections
- What you do in the story just as your friend reconnects is no longer undone, with two or three players.
- After a reconnection, two or three players have the same story, also when one played alone for a while, closed and opened the app, went
  back to a save or had a slow connection.
- Talking to a story character across a map border starts the scene for both, instead of "can't go on".
- A scene no longer waits for ever when two players took different ways through a menu.
- Starters, fossils and the Dojo's Pokémon asked for by a player who left the game are no longer blocked.
- A trainer you beat together is beaten for both: they no longer ask your partner for the same battle again.
- A Gym Leader battle cut right at its end no longer risks leaving the Leader beaten and nobody with the badge.
- Game speed: after a shared scene, the speed you chose comes back at once, not half a minute later (every player on this version).

### Reuniting and separate stories
- Each their own story: when one player leaves the room and comes back, the stories are no longer merged just because "Story" says
  "together". If they differ, the game asks you to meet first (every player on this version).
- A reunion brings you what the other story was already given, and keeps for you a gift still waiting. Each player keeps their own house in
  Littleroot. It is offered once you have a Pokémon and the Pokédex. In Radical Red this covers only some of the gifts, not the gift
  Pokémon, and has not been tried in a real game.
- A reunion no longer closes a Gym whose badge was never given (both players on this version).
- Playing "together" again after time apart no longer marks as received a gift you never got, nor offers again one you have.

### Saves
- Using Surf, Cut or another field move while your partner walks nearby no longer makes the TM pocket look empty. If yours already looks that
  way, the TMs are still in your save; this version does not tidy a pocket that was already touched.
- A save in a slot counts when it is newer than the last automatic one: joining again, or losing a battle with "retry" on, takes both games
  back to it.
- The newest save is found even if the device's clock was changed.
- HMs and key items your friend gets are no longer lost when you save and close right after joining, or with a menu open.
- The Saves screen says why a checkpoint cannot be saved while your partner is in the game.

### Battles
- Pair battles start sooner in FireRed, LeafGreen and Radical Red: 5 to 7 seconds less to the first menu. With a partner on an older version
  they start as before.
- Healing: the player who hosts can use a Potion, or any item that restores HP, on their own Pokémon in a pair battle. Before, both games
  stopped there, in every supported game.
- The end of a pair battle on a slow connection: the fix of alpha 4 now also covers FireRed and LeafGreen in French, German, Italian and
  Spanish.
- A level gained in the first battle of a scene no longer leaves a player standing still when the scene goes on to another battle, as with
  Team Aqua in Slateport's museum. The scene goes on, and the evolution plays when it ends.
- A trainer who fights the two of you alone is named once in the line that ends the battle, and in Emerald says their defeat words once.
- Three players: the picture of the battle shows again on a server that asks each player for their own key.

### Trades, items and other fixes in the game
- Trades and gifts between two versions of the app are refused with a message, so nothing can be lost or doubled.
- The nurse's machine: when your partner heals at a Pokémon Center, the balls and the screen on the wall show their colors, not black
  (Emerald, FireRed and LeafGreen).
- Randomizer: a random Pokémon of a trainer with fixed moves (gym leaders and the rival among them) knows its own moves for its level, not
  those of the Pokémon it replaced. A game already started gets this too.
- Item names in translated games no longer lose letters ("Poción" in Spanish, "Attaque +" in French), and the encounter guide gives the
  Pokéblock Case its whole name in the five languages.
- The saves list shows the "Ó" of a name instead of leaving it out.
- Trees and rocks: a tree cut or a rock smashed by your partner while you were far away on the same map is gone for you too when you get
  there.
- FireRed, LeafGreen and Radical Red, Pokémon Mansion: playing together, the statues' switch could not be pressed with your partner on another
  map, and only once with them beside you, so the Secret Key was out of reach. Now either of you presses it as often as needed, and the
  walls move for both. They never close on a player who would be shut in.
- FireRed, LeafGreen and Radical Red: some trainers open the way after their own battle. A battle against two trainers beat them along with
  the other one, and the way stayed shut: the last door before Blaine in the Cinnabar Gym and the Rockets in the Five Island warehouse. They
  battle by themselves now. A game that was already stuck there is put right: talk to that trainer again.
- Story scenes that go on at a second talk: playing together, the second talk was refused with "can't go on right now". In Emerald this
  stopped Steven at the Mossdeep Space Center, and Mr. Briney's crossing to Dewford and Steven on Route 120 after a first "No". They go on
  now, and so do several optional ones in Emerald, FireRed, LeafGreen and Radical Red. Both players need this version.
- Doors: a door your partner opens while you are on the same floor (Silph Co., the Abandoned Ship) opens on your screen too.
- Rock Smash: after a wild battle that came out of a rock, "Save now" and the saves you make together no longer say you are busy.
- FireRed and LeafGreen: your partner no longer shows up inside the "Previously on your quest" recap.
- Moving from a room of three to a room of two while your game is loading no longer stops the mod with an error.

### Radical Red
- SAVE no longer goes missing from the START menu when you start a game together. A game that lost it gets it back once you are out of the
  bedroom.
- An item from your partner, the story or cheat mode no longer overwrites another one when its pocket is full. You are told it does not fit.
- The route guide lists the wild Pokémon of the game's time of day. On 83 maps it showed Pokémon that never appear.

### Game files, joining and Linux
- A long link pasted into "Join with a code" is no longer cut short. A link the app cannot open says why, and one that picked up extra text
  ("?...") in another app still works.
- A refused file says why: a cut or damaged game file is told apart from a file that is not a game, and a refused patch no longer asks for a
  game you already added.
- A changed copy of a game with rewritten texts (a translation made inside the file) is no longer refused: it can be tried in co-op, and the
  app says it is on trial.
- Changing only the pictures or sounds of your game no longer leaves you without pair play. A game that hooks its own code into the main
  functions is marked as on trial instead of complete.
- Local game on a slow connection: joining and Continue wait for an answer that takes a few seconds.
- Two players in one window: you can play again after leaving. When both have quit to the menu, "Play together on this PC" is back, and the
  screen that waits for a code (after "Continue" or "New game") offers "Two players in one window". Before, only joining with a code was left.
- When the device has no room to save, "Try again" starts the game you had picked, not the one you played last.
- Linux: the app no longer closes in silence when a system library is missing; it says which one and how to install it.

### Building from source
- **The portal can be built from source on a Mac**, experimental and with no download: by [emzinnia](https://github.com/emzinnia) and
  [HarrysCTB](https://github.com/HarrysCTB). Nobody here has a Mac, so it is kept with the community's help.

## [0.1.0-alpha.4] - 2026-12-27

- **Pair battles are much quicker**: a page of text stays under a second in every game (FireRed, LeafGreen and Radical Red kept it for two),
  and A or B passes it at once on your own screen. FireRed, LeafGreen and Radical Red also lose 15 to 40 seconds of the link cable's pauses
  per battle, and Emerald goes from the grass to the first menu about 7 seconds sooner. With a partner on alpha 3 both still see Emerald's
  parade of parties.
- **Fast-forward also speeds up battles**: the ones you fight alone, and pair battles when both players fast-forward (all three, with three
  players). With only one doing it, a pair battle keeps its normal speed, and so do menus and shared scenes.
- **A partner is recognised**: the first time you play with a saved partner after updating, the app asks whether it is them. After that it
  knows them by itself, and another device using the same name cannot open or replace the saves you share.
  If you answer No by mistake nothing is lost: **Saves > Older saves** takes you both back when you both say yes.
- **Final Duel**: it opens with your partner's portrait and the Champion's battle music (Radical Red keeps its own portrait). Both players
  see the score before it starts; after the first one you can ask for it wherever you are together, and after the League a hint in the home
  town says someone is waiting. The winner wears a small crown with a ruby and sapphires in Emerald, FireRed and LeafGreen (on by default).
- **Skin tone** and **clothes color** (red, blue, green, yellow or purple) for your character, seen by your partner too. Emerald, FireRed
  and LeafGreen.
- **Choose the three starters** (advanced, off by default): pick the Pokémon in each ball by name, for Emerald, FireRed and LeafGreen. The
  rival takes one of the three, as in the original game. The game's own texts name them on the English Emerald, FireRed 1.0 and
  LeafGreen 1.0; other copies keep the original names in those texts.
- New profile **Soul Link, random encounters**.
- **Game language**: with the same original game added in two languages, go on with your saved game in the other one. Tested between
  English and Spanish in Emerald and FireRed; other pairs say they are untested.
- **Play again** goes straight into your partner's room in a Local game or over a virtual network, with one row per partner.
- **Join with a code** fills in the code or invitation you copied, in Local games too.
- **Two players in one window** on a PC: **New game** offers it directly, a thin line separates the two pictures, and "Open another window"
  uses your other monitor if you have one.
- Settings are easier to find your way in: your own options (game speed, text speed, skin tone, auto-run) are together on "My game", the
  randomizer has a section of its own, and the search answers to everyday words, in every language of the app.
- The battle you watch says whose it is.
- A problem report can carry a picture of the game and what the app last said. You see it before saving it, and the app sends nothing by
  itself. The notice for a lost connection offers the report too.
- When a Local game cannot be found or joined, the steps include the Windows firewall and say more about why.
- Radical Red: an already patched file that was trimmed or had its header changed is restored and recognised, and a file that is not the
  official 4.1 says so and what to add instead. A changed copy of 4.1 can now be tried in co-op, as changed copies of the original games
  already can; the app says it is on trial.
- When a join needs Radical Red and you do not have it, the app says that an already patched file is enough, and "Add it" takes that file, the
  patch or a zip. The list of supported games names Radical Red.
- Experimental: the OBS scene can take a Pokélink theme for your team and another for your partner's.
- Experimental, off by default: "Play over the internet" (Settings > Network) brings back rooms with a code, where the host can remove a
  player and Play again goes back in. It needs a game server, and none is included: write your own server's address, and take the server
  and every app from the same version.

### Fixed
- A shared scene that takes a different path in each game (a full bag, an older app) now continues for every player, with two or three
  players. In Lt. Surge's gym (FireRed and LeafGreen) the two switches in the trash cans now match in both games. Update both games.
- Radical Red: picking starters from two different regions no longer locks the game. The region list waits for both players and asks
  again until the picks match. Both players need this version.
- Radical Red: in a wild battle fought together the second player's trainer leaves the screen and their Pokémon comes out as it should.
- Radical Red: in pair battles each opponent's Pokémon now stands beside its own trainer, also when one is switched or replaced.
- Radical Red: each player now has their own copy of the Pokémon that roams the region, a player who takes the story from their partner
  included, also in a game already under way.
- Pair battles now end correctly over a slow connection.
- When both players meet a wild Pokémon at almost the same moment, one game could still, rarely, end on the game's "Communication
  error" screen. It no longer does. Both players need this version.
- A Gym Leader's TM reaches your friend even if they walk away or lose the connection while the Leader is still talking.
- "Reusable TMs" now applies in FireRed and LeafGreen when a TM is taught from the Bag.
- Nuzlocke and Soul Link: a catch in a wild pair battle now leaves the other player's first encounter of the area available. If that
  player then fails theirs, the linked Pokémon is lost too. With one player on alpha 3, the new rule covers only the one who has this
  version.
- Soul Link: a failed first encounter on the starter's route no longer counts both starters as fallen. A save that lost them gets them
  back once, when both players connect (not in Radical Red). A starter already moved to a box has to be taken out from the PC.
- Story progress made just before or during a reconnection now ends up the same in both games. Update both games: a game left on alpha 3
  does not have this correction.
- Loading a save or going back now clears the story data of the partner's previous game.
- The introduction now takes only your own character choice, not your partner's.
- Professor Birch's place in Emerald is each player's own, so three players no longer get a "the games differ" notice for it. When each
  plays their own story, going back to playing it together needs this version in both games.
- A partner's game can only start scenes of the map you are on.
- A pick or a request survives reopening the app or losing the connection: a fossil or a Fighting Dojo prize stays with the player who
  chose it, and cannot be taken twice after the host leaves and comes back.
- What a player had picked is free again when they quit, and the room's rules stay on when the host's connection drops.
- Three players: picking fossils, a Dojo Pokémon or a starter now completes, and the notice names who holds the choice.
- Three players: all three enter the Hall of Fame together, or none, with one joint save.
- Three players: fixes to invitations, shared questions and lent Pokémon when somebody is away or comes back.
- Three players: when both guests answered a locked rule at the same time, one no and one yes, the save of the one who said yes could be
  marked as modified although nothing had changed.
- Three players: when two go through different doors at the same moment, the third one goes with the player who leads.
- The notice about a character your partner is talking to says who is talking and that you can talk when they finish; with three players,
  it and "already took it" name the right player.
- A dropped connection now says that this device lost it (in a Local game, that your partner's device cannot be reached) and that the app
  tries again by itself. A first join that has not got in yet says "Connecting..." instead.
- A trade cut off right before saving is now saved on both sides.
- My games names your partner before the first joint save.
- Two players in one window: each half now fills its side of the screen, and player 2's game opens in front of the welcome pages.
- The app now stays open when a second player's game starts while a question about a partner is on screen.
- With a keyboard, pressing L or R over and over with no A (as when the A key is taken for the A button) now shows the game's keys once more.
- The settings search scrolls to the result it opens, and from the lobby finds the rules of a game.
- Pokélink themes: Pokémon of Ruby and Sapphire's region (Hoenn) now show the right picture, Shedinja and Ninjask included, and an egg
  shows "Egg" and an egg picture, keeping what will hatch from it hidden.
- The mod asks less of the device during a pair battle.

## [0.1.0-alpha.3] - 2026-12-24

- On Linux, the app no longer closes by itself after a cut in the connection.
- On Linux, the receiver of some wireless keyboards no longer counts as a controller. It took player 1's place, and with two players in one
  window the second controller was left with nobody.
- Radical Red: a duel or a pair battle no longer leaves you a tile away from where you were.
- With the voice chat on, the app no longer freezes, now and then, when a player leaves or you close it.
- On Windows the app can play and save when its folder has an accent in its name, for example in the user's name. Before, it said
  there was no room to save the game.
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
- Three players: in a new game's intro and in shared scenes, what one partner does is no longer taken for the other's: the
  character chosen, the wait for a name, the text speed and the invitations. When one leaves, what the other had agreed to stays.
  Quick signals and faint alerts name the right player, and so do the arrow and the request to load a save. The sound of somebody
  leaving plays also while the other one stays. When both partners ask you to accept a story scene at the same time, both requests
  are settled.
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
- In Together mode, a player whose partner is elsewhere can walk into a Pokémon Center and up its stairs. Before, some of them did
  not allow it.
- The Final Duel: whoever asks for it waits still until the answer. Talking to a trainer meanwhile stopped the duel from starting.
- Battles together also say which item the partner used, what they caught, and that your partner fights on when your own Pokémon are all down.
- Notices during play are read whole: a long one moves to the top and makes its text smaller, clear of the keys on a phone.
- Emerald: when you play alone, Custom difficulty now also reaches the second trainer of a battle against two trainers.
- When a partner resets or loads another save, your scene, door or text now goes on. A battle of theirs you were watching ends
  with it, and nothing of the game they left reaches yours later.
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
- When each of you is at a different story moment that needs the other, you are told which one has to go where. Not in free mode.
- If Extreme+ stops working in a battle, both players are told once after it, and it does not cost you the Hard badge.
- A new room rule, "Hardest Pokémon to catch", raises the catch rate of rare Pokémon; common ones do not change and a ball can still fail. Off by
  default, and in Radical Red only with the mod's settings instead of the hack's.
- Emerald, FireRed and LeafGreen: a new randomizer option, "Trainers' Pokémon evolve", with their level or fully evolved from level 30, 40 or 50.
  Off by default.
- The random profiles, except IronMON, let HMs be used from the bag, so they also work with a team that cannot learn one. Random
  shops keep evolution stones on sale where they were sold.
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
- Coming back after a drop during which your partner had reset their game now continues correctly into the next scene you share.
- With three players, a connection lost during the save that follows a trade, and then a reset or the app closed, no longer leaves one Pokémon in
  both games and the other in none: each game remembers its trades, and the one that lost it makes it again.
- With three players, a connection lost at the exact moment of a shared save, followed by a reset, no longer sends the games back to the last
  save again and again.
- With three players, a player who drops at the end of a lost battle no longer takes control away from the one who had lent
  Pokémon.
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
- When the other game stopped answering just as a battle together began, the game showed its own "Communication error" and that
  player lost control. The battle is now cancelled and both players continue.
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
- Emerald: when the host lost to the rival on Route 103 and was sent home alone, the door kept the host inside while the story
  kept the partner outside. The door now opens. In 0.1.0-alpha.1, the host can switch on Individual mode to get out. With three
  players, the same now happens when only one of them was sent home.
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
- FireRed and LeafGreen: in the laboratory, a player who heads for the door while the partner waits for their choice of starter is
  told so at once and goes back one step, free to choose. Before, the choice could remain open on both sides.
- FireRed, LeafGreen and Radical Red: if a partner restarted their game while you waited for them to choose a starter, a fossil or
  the dojo's prize, the story could not continue. You are now taken back to your last save together, and both choose again.
- A starter or fossil that cannot be picked now says why, and a partner drawn aside no longer blocks the way.
- Three players: a settings request is answered to the player who asked, and a battle of two no longer ends because of the third one.
- "Ask first": two or three players who pressed into the same door at once are now let through.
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
- After a trainer battle in which a Pokémon gained a level, the talk that follows now completes for both players.
- FireRed and LeafGreen: a trainer you had beaten could be waiting to fight again after Continue.
- A text or question that only one of you had just seen now continues correctly when you then reach it together.
- A warp or a short lost connection in the middle of a scene you watch together no longer leaves the two games at different
  questions.
- A long lost connection in the middle of a scene you watch together no longer leaves the two games at different points of the story.
- An automatic save is no longer kept while something your partner sent you is still on its way.
- Three players: a lost connection while a save is loading, or while choosing who fights, now far less often leaves a player in
  another save or without control (one case is under Known limits), and an item used while the third player was away is spent
  once.
- A shared scene or question now goes on when a partner resets the game.
- In a scene you watch together, one lost message no longer delays your partner.
- If your partner left while you were in a menu or a battle, their request to watch a scene could hold you up later.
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
- A 0.1.0-alpha.1 game that does not advance in the truck, on the stairs or while each side expects the other: update both
  devices, open Saves and press Load on the newest autosave. Do not start a new game.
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
- FireRed, LeafGreen and Radical Red with three players (experimental): at a choice between two things, such as the Mt. Moon
  fossils or the Fighting Dojo's prize, the third player gets neither and the game stops for all three. Before anyone chooses, the
  host opens Settings and sets Story to Individual: then all three get theirs. Once it has stopped, that setting does not help:
  close the game without saving and go back to your last save. With two players it does not happen.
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
