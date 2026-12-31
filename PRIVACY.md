# Privacy

Tetherwalk has no account, no analytics, no advertising and no telemetry. By itself the app makes one kind of request over the internet: it
asks whether there is a newer build, and only if the build has an update source (see "Updates" below). The app also has buttons that open
another site or app when you press them: the bug form and the translation report on GitHub, and, when voice chat is not running in a game
between two devices, "Talk on Discord / WhatsApp" (see "Buttons that open something else"). A bug report is never sent by the
app: you read the text, copy it and post it yourself. The game's own traffic (the relay, voice, the OBS view) stays on your own network or
your own computer; on Android, the QR scanner is bundled in the app and runs on the phone. This page describes the software in this
repository, and whoever runs a relay is responsible for the machine it runs on. The project's website, if you use it, has its own legal
page and privacy text.

## What two devices tell each other on your network

A host announces itself on the local network so a partner can find it, and shows a join QR code on its screen (`docs/protocol.md`). Between
them they carry the game's name and identity, the game's pair id, the room code, the host's address and the host's name. The name is the one
you set in the app's configuration; without one it is the **device's model name**, or "Player 1". The joining device sends its own name to the
host the same way. In the Wi-Fi and hotspot forms the QR code also holds the **Wi-Fi network's name and password**, so treat that screen as
you would the password itself. Nothing of this goes to the internet.

## What the relay sees

- **The room code** you create or join.
- **Your IP address**, as any server sees the address of a connection. The relay does not write it to its log. It does keep it in memory to
  limit abuse: how many connections an address has, the address that created each room (for as long as the room exists) and the count of
  wrong room codes from an address (up to 24 hours after a block).
- **The game messages** that pass through it, one line of JSON each (`docs/protocol.md`): positions, battle choices, story progress, items,
  your in-game player name and team data (species, nickname, level, HP, and the whole Pokémon in a trade). Your ROM file and your save file
  are not sent.
- **The picture of your game.** The relay passes it on in two cases. It is **not end-to-end encrypted**: whoever runs the relay could see
  it. The relay writes none of it down.
  - **With two players, only if you share your screen** ("Let my partner see my screen", off until you switch it on). While you battle alone
    and your partner watches, the pictures go through the relay to them, and only to the partner you switched it on for. Your partner can
    take a screenshot. The relay holds a picture only until it has been sent (a few of them for a connection that reads slowly) and drops
    what it still holds when you stop sharing or leave.
  - **With three players there is no setting.** While you are in a battle and somebody watches it, your app sends the picture of your game to
    the relay, so that the third player can watch the battle they take part in. When nobody watches it sends none, unless the relay is older
    than this rule: then it sends it during the whole battle. The relay gives it to whoever asks with a player's secret of that room. A relay that
    does not require that secret (`VIEW_KEY`, in the server's README; the container image requires it) also gives it to anybody who has the
    room code, without taking a seat in the room and without the players being told. The relay built into the app, for a game on your own
    network, gives it without the secret only to the host's device and to the devices that joined with the room's secret. A viewer that reads
    slowly makes the relay keep no more than the newest picture besides what is on its way.

## What the relay keeps

- **In memory**, per room: the room code (and a second code after a player was removed), which seats are taken, when it was last active, the
  numbers of the last joint save and of the deliveries already received, a secret per seat (and one for each of the last few who came back into it with the code alone), a hash of the key two partners share to find each
  other again, and the deliveries the partner has not confirmed yet. In a Local game the relay is part of the host's app: it also keeps the
  name the joining device sent (see above), and the host's app notes it with that save file. The Node relay reads no name. A room is deleted
  when the last player leaves on purpose or 24 hours after everyone has dropped. After 2 hours with players connected but no game message
  and no voice heard by another player, the Node relay disconnects them, and those 24 hours begin. A restart of the relay forgets the rooms, unless the next point applies.
- **On disk, nothing by default.** There is no database. A Node relay whose operator sets `STATE_FILE` writes its open rooms (codes, seat
  secrets, key hashes, save numbers and undelivered messages, which can hold a whole Pokémon; no addresses) to that file while it runs and
  when it stops, so they survive a restart. Each write replaces the one before, so a deleted room leaves the file with the next write. The
  file stays on the server, and so does any copy the operator makes of it.
- **A log.** The Node relay logs events without room codes ("a room was created", "closed", "expired") and, once a minute, counts of rooms,
  connections and errors. It holds no name, game data or address. The separate relay script that runs under Godot adds the room code to
  those lines.

The host the relay runs on (a VPS, a router, a container platform) may keep its own connection logs; check with whoever runs it.
In **Local game** mode the relay runs on one of the two devices, on your own network, and the game's traffic between the two devices
never leaves that network. What can reach the internet from a build is not part of that traffic, and is described next.

## Buttons that open something else

Nothing happens until you press one, and what follows is handled by that site or app.

- **Open the bug form** and the translation report open this repository's issue forms on GitHub in your browser. The translation link
  carries the app's language and the name of the screen. The bug form link carries, where the app knows them, the app's version, your
  system and its version, the kind of PC, the game picked and the game's language, so the form opens with them filled in.
- **Talk on WhatsApp** opens a `wa.me` link holding a short message with your room code; you choose who receives it.
- **Talk on Discord** copies that message to your clipboard and opens Discord.

## Updates

The app can look for a newer build and offer it. It does this only if the build was made with an update source (or you set one in the
portal's configuration); with none, it asks nobody, and Settings, About says "Updates are not set up in this build". With a source set,
the app asks that source once per launch, from the main screen and never during a game, which version is newest; for a public source
the source (for example GitHub) sees your IP address as any server does. The app sends no account, no device identifier and no game
data in that request. Nothing is downloaded until you press **Update**; the file's checksum is verified before it is used, and the
final install step is yours (Android's installer asks you; on Windows you choose "Restart now").

## The QR scanner (Android)

"Scan to join" uses a QR scanner bundled in the app (ZXing, Apache-2.0). It runs entirely on your phone: it asks for the camera permission,
reads the code on the device and sends no image or data anywhere; Tetherwalk receives only the text of the code. The app contains no
Google Play services and no Google component, and nothing is downloaded for scanning.

## Android permissions

The Android app declares these permissions, and uses them only for the Local game, for updates and for vibration: network access; the network
and Wi-Fi state (to read the state of the connection); the permissions to change the Wi-Fi state and the network state (to start the host's
own hotspot and to join the host's Wi-Fi) and to hold Wi-Fi's multicast lock (so the two devices find each other on the same network);
vibration (touch-control feedback and alerts); on Android 13 and newer "Nearby Wi-Fi devices", declared as never used to find your
location; on Android 12 and older the fine and coarse location permissions, which those versions require before any app may start a hotspot
(the app never reads your location and sends it nowhere); the camera, asked only when you scan a QR code; and the permission to hand a
downloaded update to Android's installer, which then asks you.

## Voice chat (Experimental)

Voice chat is PC only for now: the Android app does not request the microphone permission.

Voice chat is off unless you turn it on, and the alpha offers it only in a Local game between two devices on the same Wi-Fi or hotspot (never
between two windows on one computer). Your microphone audio goes only to the other player, over your own network, and nothing is
recorded or kept. Voice chat through online rooms is not offered in this alpha; the code for it is in the repository. When it is offered:
your audio is sent only to the other players of your own room, through the relay's voice forwarder, encrypted between the players
(`docs/protocol.md`, "Voice"). The forwarder sees your IP address and the room, not the audio, and keeps nothing. The encryption protects
the call from the network and from anyone not in the room; it does not protect against a relay operator who actively swaps the keys, and
anyone who has the room code can join the room, so share a code only with people you know.

## Bug and idea reports

The only report in Settings, About is the public report, a text the app builds on your device; the app sends it nowhere by itself, and you choose whether to post it.
You can add a picture of the game and the last thing the app said. The app shows you both before saving them to a file on your device.
This version has no export of your saves. The **Open the bug form** button opens this
repository's GitHub issue form in your browser, with the values named above already in it for you to check or change; the app posts nothing
itself. The public report text it helps you paste has file paths,
user and player names, addresses, room codes, links and tokens removed (best effort) and carries no save file, no ROM and no checkpoint.
What you post on GitHub is public and handled by GitHub under its own privacy statement, so leave out anything personal.

## On your device

Settings, ROM copies, battery saves and checkpoints stay in the app's own storage on your device. With the checkpoints of each partner the
app keeps a random secret the two devices share, with which each shows the other that it is the same partner as before. It is sent to
the partner once, when it is made, through the relay, which does not keep it, and it is left out of every report. The "crash log" in Settings, About
is shown only to you; nothing is sent, and it is shared only if you copy and paste it yourself.
The app also keeps, in that storage, a list of recent partners (their name, the relay, the room code and the pair's id and secret), a list
of the partners you blocked (their name, the rooms and the pair's id to refuse), an adventure diary for each save (times, partner name,
badges, team) and the last host you joined, **with that Wi-Fi network's name and password** when the join code carried them, so you can pick
up where you left off.
"Prepare OBS" connects to OBS on your own computer; the password you type for it is not saved.
The "Public report" in the same page builds a text for a bug report: the version, the platform, the game's id and checksum, your numeric
settings and the last lines of the log, with file paths, user and player names, IP addresses, room codes, links and tokens removed (best effort:
read it before you post it). It holds no save file, no ROM and no checkpoint, and nothing is sent: you copy it and paste it yourself.

## The OBS view (PC)

The PC portal can serve a read-only page for a streaming program (Settings, OBS view). It is **off by default**, and when on it listens on
`127.0.0.1` only, so nothing outside your own computer can reach it. It shows the game's state (parties, badges, graveyard, progress); the
room code and the player names stay out unless you turn them on in the same page. Nothing is uploaded: your own skin files (CSS and PNG in the
portal's data folder) are served from your computer to your streaming program and are never sent to your partner.

If you turn on **Pokélink themes**, a theme that you pasted into your streaming program as a browser source connects to that same local server
on your computer and reads what the OBS view shows (never the room code). The theme itself is a page from Pokélink's own server
(`assets.pokelink.xyz`): it loads its own scripts (fonts, analytics, error reporting), and what Pokélink or its providers log about that page load is theirs, not
Tetherwalk's. Tetherwalk sends nothing to Pokélink. The Android app has no OBS view.

## The streamer panel (phone or tablet)

The app can draw a **streamer panel** over the game (Settings, Overlays; off by default): both teams, badges, the fallen, the lives and three
short texts you type yourself (a title, a name, a call to action). It is drawn on your own screen and leaves the phone only through the screen
capture that you start in a streaming app. Tetherwalk itself sends it nowhere, and the texts you type stay on your device. The panel shows no room
code and no real names (it uses "You" and "Partner" unless you type a name), and it asks your partner for nothing beyond the game state the OBS view
already uses. What a streaming app or a platform records, shows or keeps about the capture is theirs, not Tetherwalk's.

The app itself runs no service that stores anything about you: there is no account and no database in it, and no public relay. Bug reports,
ideas and questions go to this repository's GitHub Issues and Discussions, which are GitHub's service. The project website, if you use it,
has its own legal page and privacy text, which is the reference for the website. **Questions about this page, or a request about
something you have sent to the project** (for example to have a report you posted removed): open an issue or a discussion at
https://github.com/tetherwalk/tetherwalk, or use the contact on the website's legal page. No email address is published in this repository.

## Scope of this page

This page covers the software in this repository. Three things are outside it and are set by others:

- The website's hosting providers, and where they run, are named on its own legal page; this repository does not show them, so this page
  cannot state them.
- How long a report stays on GitHub, and how to have it removed, are set by GitHub and the maintainers, not by the app: ask in the issue.
- Whether a relay operator's own logs (for a relay you did not start) are kept is the operator's to say.
