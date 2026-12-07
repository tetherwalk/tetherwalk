# Privacy

Tetherwalk has no account, no analytics, no advertising and no telemetry. Over the internet the app sends exactly one thing, and only in
one case: a request to GitHub, to look for a newer build, if the build has an update source (see "Updates" below). A bug report is never
sent by the app: you read the text, copy it and post it yourself in your browser (see "Bug and idea reports" below). Nothing
else leaves your device. The game's own traffic (the relay, voice, the QR code, the OBS view and Pokélink) stays on your own network or your
own computer; on Android, the QR scanner is bundled in the app and runs on the phone (see "The QR scanner"). This page
describes the software in this repository, and whoever runs a relay is responsible for the machine it runs on. The project's website, if you
use it, has its own legal page and privacy text.

The local-network beacon (a host announces itself so a partner can find it) and the join QR code carry the game's name, the host's name and the
game's pair id, as `docs/protocol.md` describes. They stay on the local network (the QR code is shown on the host's screen); nothing of that
goes to the internet.

## What the relay sees

- **The room code** you create or join.
- **Your IP address**, as any server sees the address of a connection, while you are connected. The relay does not record it.
- **The game messages** that pass through it: the co-op data of your game (positions, battle choices, items handed over), as
  one line of JSON each (`docs/protocol.md`). Nothing from your ROM file or your save file is sent.

## What the relay keeps

- **Nothing on disk.** The relay writes no file and has no database.
- **In memory only**, per room: who sits in each seat, the number of the last joint save, and the deliveries the partner has not
  confirmed yet. A room is deleted when a player leaves on purpose, or 24 hours after both players are gone; a restart of the relay
  forgets every room.
- **A log of room events only**: a line with the time and "room XXXX created", "closed" or "expired". It holds no name, game data or address.

The host the relay runs on (a VPS, a router, a container platform) may keep its own connection logs; check with whoever runs it.
In **Local game** mode the relay runs on one of the two devices, on your own network, and the game's own traffic between the two devices
never leaves that network. The two exceptions that can reach the internet in a build, neither of them part of the game's traffic, are
described next.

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
This version has no export of your saves. The **Open the bug form** button opens this
repository's GitHub issue form in your browser; the app posts nothing itself. The public report text it helps you paste has file paths,
user and player names, addresses, room codes, links and tokens removed (best effort) and carries no save file, no ROM and no checkpoint.
What you post on GitHub is public and handled by GitHub under its own privacy statement, so leave out anything personal.

## On your device

Settings, ROM copies, battery saves and checkpoints stay in the app's own storage on your device. The "crash log" in Settings, About
is shown only to you; nothing is sent, and it is shared only if you copy and paste it yourself.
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
