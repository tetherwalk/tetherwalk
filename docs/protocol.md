# Client-server protocol

## Overview

Three actors take part:

- **Mod (client).** The Lua script that runs inside the emulator (`lua/lib/coop.lua`, mGBA 0.10.5). It reads and writes the game through a
  shared memory area (the "mailbox") and speaks this protocol.
- **Portal.** The Godot application that starts the emulator, shows the interface and, for a Local game, hosts a relay of its own.
- **Relay (room server).** Connects the players of a room and forwards their messages. Two implementations exist: the Node relay
  `server/server.mjs` (`net` only; the online server) and the portal's relay for the Local game, `portal/project/relay.gd` (GDScript).
  The GDScript relay forwards player messages as the original line instead of re-encoding them; everything else is identical.

Both relays and the Lua client are tested against this document (`server/server.test.mjs`, `server/contract.test.mjs`, `lua/test/`).
The same tests run against the portal relay with `COOP_RELAY=godot node --test server/*.test.mjs`. Both relays also pass
`server/trio.test.mjs` (three-seat rooms) and a golden byte stream of a two-seat session (`server/golden/pair-stream.json`) that pins
the behaviour of plain pair rooms.

The read-only OBS feed that plugins poll (`GET /api/state`) is a separate, stable contract: `docs/feed-api.md`.

### Versioning

The relay contract is versioned. **v1** is the pair room (two seats), the joint save and delivery queue, and everything outside the trio
sections. **v3** adds trio rooms and the viewer channel; it is opt-in (only `create {n:3}` makes a trio room), and pair traffic is
byte for byte what v1 sends. A relay that does not know trio rooms answers a trio `create` as a pair room (`joined` without `n`), which a
client can use to detect it.

Game-level messages (everything the relay only forwards) are versioned by compatibility rather than number: every field outside the
required ones is optional, a receiver ignores fields and message types it does not know, and a receiver ignores whatever is not valid
(wrong types, ids out of range, flags its policy does not share). A new field never changes the meaning of an old one.

## Transport and framing

- Plain TCP, port 7777 by default (`node server/index.mjs [port]`, or `PORT` and `HOST`).
- **One message = one line of JSON ended by `\n`**, encoded in UTF-8. Every message is an object with the key `"t"` (type).
- At most 65,536 bytes per line. A longer line is answered with `error line_too_long` and the connection is closed.
- A line that is not JSON, is not an object or has no `"t"` is answered with `error bad_message`; the connection stays open.
- A connection can die without closing (a phone that goes from Wi-Fi to mobile data). A `join` that names a seat (`seat`, or `was`)
  whose connection has not been heard for 4 s gets it: the old connection is closed and the partner sees `peer_left` and `peer_joined`.
  A join that names no seat never frees one.
- With no activity for 120 s the server closes the connection: the client sends `ping` every 30 s. The Node relay also closes a
  connection (a viewer apart) from which nothing has arrived for 5 minutes, even while it is being written to (`MUTE_S`). The other way round, a client
  that has heard nothing for 10 s sends a `ping` too, and with no answer in 10 s more it takes the connection as lost and joins again.
- The server keeps no state beyond the open rooms (in memory); there are no accounts or passwords. The room code is the only
  "key": random characters from `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` (no 0/O or 1/I), 4 by default; the public relay uses 6
  (`CODE_LENGTH`). A client accepts either length (up to 8).
- A room also keeps, per seat, the last joint save and the partner deliveries not yet inside a joint save (see
  "Joint save, pause and return").

## Rooms

- At most **2 players** per room (3 in a trio room, see "Trio rooms"). The first is the **host**.
- If the host leaves and another player remains, the server tells them (`promoted`) and they become the host.
- At most 1000 open rooms by default (`server_busy`); the `MAX_ROOMS` environment variable sets it (see "Relay memory bounds").
- **Leaving on purpose** (`leave`) ends the pair: the other receives `peer_left` with `quit`, the room forgets its joint saves and
  deliveries, and it is deleted when nobody is left. **A dropped connection keeps the seat**: the other receives `peer_left` without
  `quit`, and the player comes back to the same seat with `join` and `seat`. A room left empty by dropped connections is kept 24 hours
  (`ROOM_TTL_MS`), then deleted.

## Public-server limits

The Node relay (`server/server.mjs`) refuses abuse with these `error` codes. Every limit has a default and can be set (0 turns it off) when
the server starts; a loopback address is exempt from the per-address limits (`exemptLoopback`, on by default; a public server sets
`EXEMPT_LOOPBACK=0`), so local play and the tests
never meet them. The Godot relay of the Local game has smaller ones of its own ("Limits of the Local game's relay").

| `code` | When it is sent | What happens next |
|---|---|---|
| `update_required` | `create` or `join` whose protocol version `v` is under `MIN_PROTO` (none counts as 0; off by default). | The connection stays open. |
| `maintenance` | `create` while the relay refuses new rooms (`MAINTENANCE=1`, or `SIGUSR2` to switch); joins and running rooms carry on. | The connection stays open. |
| `server_busy` | `create` with `MAX_ROOMS` rooms open and none abandoned (else the one empty the longest, at least 10 minutes and with nothing waiting, makes way), or a connection past `MAX_CONNS` (6000) altogether. | The connection stays open for `create`; a refused connection is closed. |
| `view_denied` | `view` with a wrong secret `k`, or with none where the relay requires it (`VIEW_KEY=required`, the public relay); or a `private` `view` without the right secret, or in a room of three. | The connection stays open. |
| `queue_full` (whole server) | The relay's queues and unread bytes of all rooms pass `MAX_TOTAL_MB` (32 MB): a `gf` for a seat already holding over 4 KB is refused like a full queue. | As for a full queue. |
| `too_many_connections` | A new connection from an address that already holds 256. | The connection is closed at once. |
| `too_many_rooms` | `create` from an address that already holds 64 open rooms (a room counts for the address that created it). A room nobody has been in for 10 minutes, with no delivery waiting, makes way for the new one instead. | The connection stays open; it can join a room. |
| `too_many_attempts` | `join`, `look` (counted as a `join`) or `view` from an address that tried more than 20 wrong room codes in 60 s, in either (the 21st wrong code is answered with it too), and every `join`, `look` and `view` from that address (and a `remove` from no room) for the next 60 s, even with the right code. Each further lockout within a day lasts twice as long, up to 15 minutes (`BAD_JOINS_MAX_LOCK_S`). When all addresses together pass 200 wrong codes in 60 s (`GUESS_GLOBAL_MAX`), an address is locked out at its second wrong code; a right code from a clean address still works. | The connection stays open; the refusal ends when the lockout does. |
| `rate_limited` | A connection sent messages faster than 400 a second sustained (a burst of twice that is allowed; blank lines do not count). | The connection is closed (the line that broke the limit is not handled). |
| `too_many_bad_messages` | 20 malformed lines in a row (not JSON, not an object or no `"t"`; each of them is first answered with `bad_message`). A valid message resets the count. | The connection is closed. |
| (no error) | A connection that is in no room and holds no viewer channel for 60 s (`NO_ROOM_S`), `ping` or not: a new one, one that left, one whose `join` or `create` was refused. | The connection is closed without a message. |
| `room_closed` | The server's operator closed the room (`admin.mjs`, a socket on the server itself). Sent to every seat and viewer. | Those connections are closed and the room is **gone**, with its pending deliveries: `join` gets `no_such_room`, and for 24 hours `meet` with that pair's key gets `no_such_room` too, also after a restart or a crash of a relay that keeps a state file (`STATE_FILE`; without one the mark ends with the process). The closed room's code is given to no other room for the same time. The two can still make a new room with a code. The app leaves the room and says who closed it. |
| `room_idle` | A room with a seat connected, but where no game message, and no voice packet that reached another seat, has gone for 2 hours (`ping` does not count). Sent to every seat and viewer of the room. | Those connections are closed. The room is **kept**, empty, with its code, seat secrets and pending deliveries, for 24 hours like a room whose players dropped: `join` again brings the player back. It still counts toward the room caps and can make way under them. |
| `queue_full` | A `gf` delivery that would take a receiver's unconfirmed queue past 2,000 items or 1 MiB (see "Relay memory bounds"). Sent to the sender; for a `gf` with `uid` the error carries it and the connection stays. | The sender's connection is closed; the receiver's queue is untouched. |
| `line_too_long` | A line over 65,536 bytes (see "Transport and framing"). | The connection is closed. |

### Look

`{"t":"look","room":CODE,"name":NAME}` (on the Local game's relay the room is `CODE~KEY`, or `~KEY`, as in a `join`), from a
connection in no room. It is a `join` that stops before the seat: **no seat is taken or freed and nobody in the room hears of it**.

- The answer is `{"t":"looked","peer":bool}`: `peer` is what `joined` would say, that another seat of the room is taken. It carries no
  name, seat number, secret or save number.
- Everything a `join` is refused with refuses a `look` in the same words (`no_such_room`, `bad_key`, `room_full`, `update_required`,
  `too_many_attempts`, `already_in_room`), and a wrong code or secret **counts in the same limit as a `join`'s**: looking finds codes
  no faster than joining.
- Either way the relay closes the connection after the answer.
- A relay without `look` (0.1.0-alpha.1) answers `error not_in_room`: the client then sends the `join` it used before, on the same
  connection. A client without `look` keeps looking with a `join`.
- The Local game's relay remembers, for the room, the last `look` it answered with `looked` and its `name`: the host's screen says that
  partner is ready while such looks keep coming (5 s after the last one it goes back to waiting).

### Limits of the Local game's relay

`relay.gd` answers with the same `error` codes. This device's own game (loopback) is exempt from all of these but the queue, viewer and
backlog caps, and from the messages only the relay sends.

| Limit | On overflow |
|---|---|
| 64 connections from one address, 128 from other devices together | `too_many_connections` / `server_busy`, then closed |
| 400 messages and 1 MiB a second for one connection (bursts of 800 and 4 MiB; what piled up while the app was held still is allowed for) | `rate_limited`, closed |
| In no room and watching none for 60 s | closed without a message |
| 64 rooms, 8 made by one address (an abandoned one makes way) | `server_busy` / `too_many_rooms` |
| 2,000 deliveries or 512 Ki characters waiting for a seat; 4 Mi characters in all rooms, for a seat already over 4 Ki | `queue_full` |
| `hi` answered with over 4 Ki characters more than 5 times in 10 s | `rate_limited`, closed |
| 24 viewers of a room | `room_full` |
| 4 MiB unread by one connection, 16 MiB by all together | the slow one is closed |
| 20 refused `join`, `look` or `view` without the secret from one address in 60 s | `too_many_attempts` for 60 s, unless the request carries a secret of the room |

A `view` without a seat secret is taken only from this device or from an address that joined with the room's secret (`view_denied`).

### Relay memory bounds

The relay holds data for a peer that may never read or confirm; each of these is capped so that one hostile client cannot grow the
process. The caps sit orders of magnitude above honest use, which is 0.2-1 KB/s of game lines per room and a `gf` of a few dozen bytes
cleared by every joint save (`sd`); an honest pair never meets them.

| Bound | Default | Variable | On overflow |
|---|---|---|---|
| Unconfirmed `gf` deliveries held for one seat (`r.q`, until its `sd`) | 2,000 items and 1 MiB | `MAX_QUEUE_ITEMS`, `MAX_QUEUE_KB` | `error queue_full` to the sender, which is closed; logged as `delivery queue full` (no address, no code) |
| Bytes written to one socket and not yet taken by its peer | 4 MiB | `MAX_BACKLOG_KB` | The slow socket is closed (its seat is kept like any dropped connection and the deliveries wait); logged as `connection closed: ... waiting for a peer that does not read` |
| Open rooms | 1000 | `MAX_ROOMS` | `server_busy` |
| Voice seats (UDP forwarder) | 400 | `MAX_SLOTS` | The request waits in the voice queue |

A value of 0 turns the queue and backlog caps off (not for a public server). The viewer channel already drops old frames for a slow reader.

**Restarts.** A relay run with `STATE_FILE` keeps its rooms across a restart or a crash: after it, `join` with the same code and seat
secret brings a player back, and `hi` resends what had not been confirmed. After an unplanned stop the relay numbers new `gf` deliveries
1,000 higher than the last it saved, because one given out just before the crash may already be in a partner's game: **a client must accept
gaps in the delivery ids** (and go on dropping an id it has already applied). A delivery without `uid` sent in the last second before a
crash may be lost; for one with `uid`, see "Deliveries named by their sender".

**Counters line.** Once a minute (`STATS_S`, 0 = off) the relay logs one `stats` line: `rooms`, `seats`, `views`, `voice_slots`,
`voice_queued`, `in_kb` and `out_kb` (bytes of the last minute), `drops_queue`, `drops_backlog`, `drops_rate`, `refusals_other`, `bad_codes`
(totals since the start) and `rss_mb`. No log line of the Node relay carries an address or a room code.

**Status output.** With `HEALTH_PORT` set (off by default, loopback unless `HEALTH_HOST`), `GET /health` answers one JSON object: `rooms`,
`players`, `viewers`, `connections`, `maintenance`, `proto`, `uptime_s`.

**TLS.** With `TLS_CERT` and `TLS_KEY` set, the same protocol is also served over TLS 1.2 or newer on `TLS_PORT` (7778); both ports share
the rooms. The files are read again when they change.

A refused connection is given 2 s to receive the error before it is destroyed. A room that dropped connections left empty keeps its own
24-hour limit (see "Rooms").

## Removing a player

The host (seat 0) can take the player of a guest seat out of its room and keep them out. Only the host's seat may ask.

- From the host's room connection: `{"t":"remove","seat":N}`.
- From a connection in no room: `{"t":"remove","room":CODE,"k":HOST_SEAT_SECRET,"seat":N}`. A wrong secret is `no_such_room` and
  counts as a wrong code.
- Reply: `{"t":"removed","seat":N,"invite":NEWCODE}` (the Local game's relay adds `"key"`, the new join secret).
- Seat 0 is the host's only for who created the room, showed the host's seat secret, was promoted, or took the seat while nobody
  had been given that secret. A `join` that takes it without the secret while the host is away (the room code alone) plays as before,
  is not told the secret (`joined` has no `vk`), and gets `not_host`. Its `leave` counts as a dropped connection: the room, the host's
  secret and what waits stay, and the other player gets `peer_left` without `quit` (before 0.1.0-alpha.4 it ended the pair). On the Local
  game's relay this device's own game is always the host's.
- Errors: `not_host` (a guest asked, or such a seat 0), `bad_message` (seat 0 or a seat the room does not have).

What the relay does:

- The removed connection gets `error removed` and is closed about 2 seconds later. It is never taken back by its seat secret.
- That seat's secrets, numbering and the deliveries waiting for it are dropped, and so is the room's pair key (the removed player holds it).
- The others get `peer_left {"quit":true}` (a trio room: with `seat`, plus its `trio` news). Their seats, secrets and queues stay.
  Deliveries the removed player had sent them are still delivered. Viewers that hold no remaining seat's secret are dropped.
- The room keeps its own code, which its members go on using with their seat secrets, and gets a new **invitation code**. A newcomer
  needs the newest invitation code: the old code, and links and QR made from it, answer `no_such_room`. On the Local game's relay
  the join secret also changes, and no address stays trusted for having known the old one. A second removal replaces both again.
  `joined.room` still answers the room's own code.

**The find word** (Local games). The saved game's pair id cannot change (it is the identity of the joint saves) and the removed player
knows it, so at every removal the host's app makes a new word of 8 lower-case hex digits for that pair, replacing the old one, and keeps
it (`[portal] find_words`). From then on discovery answers a `pair` find only when it says that word (see "Local game discovery"); a
closed room is then answered with its current invitation code. A guest learns the word wherever it learns the pair id from the host (a
`here` answer, the join QR), keeps it in its slot record, and says it when it asks by pair id (Continue, playing alone). So whoever joins
with the new code or QR is found by Continue again, and the removed player is not. A guest that was not removed but was away (a trio's
other guest) joins once with the new code first. A pair that never removed anybody has no word and nothing changes.

Older versions: an older relay does not know `remove` (`not_in_room` with no room; in a room it forwards it, and nothing happens). An
older client that is removed shows its usual "server refused" notice, tries once more, gets `no_such_room` and stops.

## Blocking a partner

For online rooms only, not for the Local game. There are no accounts, so a block is a note kept on the blocking player's device
(`[friends] blocked`: the name shown, the server, room codes and, for a guest, the saved game's pair id). Nothing about it is sent.

- **A host blocks a guest**: it sends `remove` for that seat (above), which is what keeps the person out, and drops them from "Play
  again". A new code handed to the same person by the host lets them in again.
- **A guest blocks the host**: it leaves the room, forgets the pair's key and seat secret, and refuses those codes at once. If it meets
  the same saved game again under a new code, it leaves again as soon as the games compare pair ids, and remembers that code too. A new
  game under a new code cannot be told from a stranger's.
- "Play again" lists the blocked players, each with a way back.
- Reporting is outside the protocol: the app opens the project's contact page in the browser and sends nothing itself.

## Protocol version and the viewer secret

`create` and `join` carry `v`, the client's protocol version (now 4); a message without it counts as 0. A relay answers a client that sent
`v` with `joined` plus `vk`, the secret of that seat in that room (24 hex characters; a `joined` to a client without `v` is as before).
`view` carries it as `k`: publishing (`pub: true`) needs the secret of the seat named, watching needs the secret of any seat of the room.
`join` may carry it too, as `k`: when
it is a seat's secret the sender gets that very seat back, past the guess lockout and the global counter and even if its old connection
is still open; a wrong one is answered and counted exactly as an unknown room (`no_such_room`). It is ignored when the seat named
(`seat`, else `was`) has no secret. A seat that leaves on purpose takes its secret with it.

**A guest's seat taken with the code alone.** The secret of seat 1 (and 2) belongs to its first holder. Whoever takes the seat later
without showing it (the first holder dropped, the room code is all they have) is given a **secret of their own**, never the first one's.
They come back with it like anybody. Whoever returns with a secret ends the ones given after it: they are answered `no_such_room` from
then on, and their viewers are dropped, so the code alone never puts out somebody who sat there before. A seat keeps the first secret and
the last 4 at most; past that the newest is replaced. The `leave` of such a later holder ends its own secret only and counts as a dropped
connection (`peer_left` without `quit`): the room, the first holder's secret and what waits for them stay. Coming in by `meet` counts as
the first holder. A promoted guest keeps the secret it holds, and `remove` ends every secret of the seat. Before 0.1.0-alpha.4 the relay
gave the seat's one secret to whoever sat there. No message changed.

A wrong `k` is refused (`view_denied`); a missing one is accepted by the Local
game's relay and by a Node relay without `VIEW_KEY=required`, so released apps keep working there.

## Pair key and meet

Two players who have played together meet again without a code, even after the relay has forgotten their room. The Node relay only,
rooms of two only.

**Getting the key.** With both seats taken, each client sends `{"t":"pairkey","have":H}`, where `H` is the lower-case hex SHA-256 of the
64-character key it holds for this partner (hashed as lower-case text), or `""` when it holds none. It sends it after a `joined` with
`peer: true` and after every `peer_joined`: a new arrival makes the relay forget what was asked before. Nothing is answered until both
have asked; then both get the same message, never forwarded as such between them:

| Answer | Meaning | The client |
|---|---|---|
| `{"t":"pairkey","ok":true}` | Both hold the same key. | Keeps it. |
| `{"t":"pairkey","k":"<64 hex>"}` | A new key (one or both held none, or they differed). | Stores it for this partner, replacing any other. |
| `{"t":"pairkey","wait":s}` | They differ, but the room was given a new key less than a minute ago. | Sends `pairkey` again after `s` seconds. |

So a key that reached only one of the two in a cut is replaced the next time they are together.

A relay with pair keys always knows `ga` too. Where `joined` did not answer `ga: true`, the relay is an older one that forwards
`pairkey` like any game message, so the client neither sends it nor takes a key from it: it would be the partner's own.

**Meeting.** `{"t":"meet","k":K,"v":4}`, with optional `seat` (the seat this device remembers, 0 or 1) and `sk` (the seat secret `vk`
it was given there), from a connection in no room. It is answered like `join`: `joined` with `room`, `seat`, `vk` and `peer`, and the
other player gets `peer_joined`. The relay looks for a room that carries the key; there the rules of `join` apply (`sk` gets its own
seat back, then the remembered or a free seat, then a silent one). With no such room it makes one, as `create` would, taking seat 1
when the sender named it and seat 0 otherwise. Whoever comes first, both end in one room. A stale `sk` is ignored (the key is proof
enough), so `meet` can always carry the last one. Keep the `room` of the answer: it is the code of this session.

| `error` in answer to `meet` | Meaning |
|---|---|
| `room_full` | Both seats are taken by others (a third device). It counts as a wrong room code. The client asks 5 more times, 3 s apart, before it believes it: the seat may be the one it held itself until it was closed a moment ago. |
| `too_many_attempts` | A `meet` refused as `room_full` counts as a wrong code, and one more of them while the address is locked out gets this. A lockout caused by wrong codes does not stop a `meet` into a free seat: a key cannot be guessed, and many players can share one address. |
| `update_required`, `maintenance`, `server_busy`, `too_many_rooms` | As for `create` (the last three only when a room has to be made). |
| `bad_message` | `k` is not 64 hex digits (`pairkey`: `have` is neither that nor empty). |
| `already_in_room` | The connection has a room. |
| `not_available` | A room of three, or a relay with no pair keys (the Local game's): do not ask again. `pairkey` gets it too. |

**Waiting.** `{"t":"waiting","have":H}`, with `H` the SHA-256 of the pair key as `pairkey` sends it (the key itself is not sent), from a
connection in no room, answers `{"t":"waiting","here":true}` when somebody else is in the room of that pair, else `false`. Optional `seat`
and `sk` name the asker's own seat as in `meet`, with the secret deciding before the number: that seat does not count, so an old connection
of the asker or their other device is not taken for the partner. Without either the relay cannot tell, and any seat counts. A pair whose
room the operator closed is answered `false`. Nothing is joined or made. An older relay answers `not_in_room`.

**Somebody new in the guest's seat.** In a room that already has a pair key, while seat 1 is held by who took it with the code alone (see
"Protocol version and the viewer secret"), `pairkey` gets no answer from either side: a new key would end the one the pair meets with.
Remove, which drops the pair key, makes the room theirs.

**An older relay** does not know either message. `meet` is answered with `not_in_room`; `pairkey` is forwarded to the partner, so a
`pairkey` that arrives carrying `have` (no `ok`, `k` or `wait`) means "this server cannot do it": ignore it and use the room code.

**What the relay keeps.** Never the key: a room that two players agreed on carries `SHA-256(hex SHA-256(key))`, in memory and in the
state file, so neither can be sent back as `meet`'s `k` or `pairkey`'s `have`. It is not logged. The room keeps it while it exists, also
after one player leaves on purpose (the one who stays can still be met), and loses it with the room or when its two players are given
another key. Two rooms can carry the same one (a kept room and a newer one): `meet` picks the one with a player in it, else the one with
deliveries waiting, else the one used last; the other stays reachable by its code.

## Client to server

| `t` | Fields | Effect |
|---|---|---|
| `create` | optional `n` (2 or 3) | Creates a room and enters as host. `n: 3` makes a trio room; no `n` or `2` is the usual pair room. Any other `n`: `error bad_message`. Response: `joined`. |
| `view` | `room`, `seat` (0 to 2), optional `pub` (`true`), `k` (a seat's secret), `private` (`true`) and, from a private publisher, `to` (the partner's `pid`) | Opens the **viewer channel** on this connection: it takes no seat. Response: `viewing`. See "Trio rooms". |
| `got` | `i` | Viewer channel: a private viewer has the picture number `i` (see "A private picture"). |
| `join` | `room`; optional `seat` (0 or 1, 0 to 2 in a trio room: coming back to it after a drop), optional `was` (the seat an app that was closed remembers), optional `name` | Enters the room (upper or lower case, spaces are ignored), in the seat asked for if it is free, otherwise the free one. `was` is only a hint: with no `seat`, that seat is given back when it is free (in a trio room, when it is reserved for a dropped player); otherwise it is ignored. Response: `joined`; the other player receives `peer_joined`. A first-time `join` may carry `name` (the joiner's device name): the Local game's relay keeps it for the room and the host's screen records it as the partner. |
| `look` | `room`; optional `name`, and what a `join` may carry (`v`, `k`, `seat`, `was`) | Asks how the room stands without entering it (see "Look"). Response: `looked`, or the error a `join` would get. The relay then closes the connection. |
| `leave` | | Leaves the room on purpose without closing the connection; the other receives `peer_left` with `quit`. |
| `ping` | | Response: `pong`. |
| `voice` | optional `off: true` | Joins or leaves the voice chat (see "Voice"). |
| `create`, `join`, `meet` | optional `ga: true` | The client wants `ga` for its deliveries: `joined` answers `ga: true` when this relay gives it (see "Deliveries named by their sender"). |
| anything else | free | Forwarded **as is** to the other player in the room (a trio room: to both others, with `from`; see "Trio rooms"). With no room: `error not_in_room`. The server also reads three of them (`gf`, `hi`, `sd`; see "Joint save, pause and return"). |

The portal's relay in **single-room mode** (the Local game) also accepts `join` with an empty `room`: it enters the only room somebody is in
(`no_such_room` when there is none or more than one). The joining phone asks its "is the host in its game yet" question with a
`look` of the same shape (`no_such_room` or `peer: false` = not yet; `peer: true` = yes; see "Look"), then starts its game. The online relay has no such
mode. This relay also forwards voice (UDP beside its TCP port) between players on different devices, never between two windows of one
computer; see "Voice in a Local game".

**Join secret.** Each room of the single-room relay has a secret `key` of 14 characters (70 bits), made when the room is created or
reserved. The Lua client only sends `room`, so the secret rides inside that string: `CODE~KEY`, or `~KEY` when the joiner has no code (the
`*` of "any room" becomes `~KEY`). A `join` from another device with no key, a wrong or a short one is refused with `error bad_key`, and an
empty room with no key is refused the same way. A valid key adds the sender's IP to the room's trusted set, so a later reconnect (`room` +
`seat`, no key) from that address works. The host's own device (loopback) needs no key. Held seats are never given away to a refused join.
The online relay has no join secret.

### The join QR

The host screen shows one QR that carries everything a partner needs (`qr.gd` `join_text` / `join_parse`). With a Wi-Fi to join (the phone's
hotspot) it is a standard Wi-Fi QR with extra fields, so cameras and portals that only know Wi-Fi QR codes still read the Wi-Fi part:

    WIFI:T:WPA;S:<ssid>;P:<password>;V:1;A:<host>:<port>;R:<room code>;G:<game>;N:<host name>;;

Without a Wi-Fi (a PC host) it is `COOP:V:1;A:<host>:<port>;R:<room code>;G:<game>;N:<host name>;;`. `V` is the format version (1), `A` the relay
address, `R` the room code, `G` the game identity (hack id or ROM sha1), `N` the host's name. `;`, `:`, `,` and `\` inside a value are escaped
with a backslash. A `K:<key>` field (letters and digits) follows `R:` and carries the room's join secret; `join_parse` returns it as `key`. The
pairing saved on disk never keeps it. An `F:<8 hex>` field carries the host's find word, only when it has one (see "Removing a player");
an older app ignores it, and it is never dropped for length. An `L:<game name>` field carries the host's name for the game (see "The game's name"). The text stays within 213 bytes: the game name, then the host's name, then the game, are dropped when it would not fit. `join_parse`
An `O:1;` field says the host has "Each player in their own language" on; it is the last one added and the first left out: it goes only when the text fits with it once the others are settled, and a reader that does not know it, or does not find it, takes the host's switch for off. `join_parse`
returns version 0 for a plain `WIFI:` QR (no server, no room) and an error for anything else. The room is reserved on the relay (held, empty
seats, 24 h) before the code is shown; it is released when the host leaves without anyone having joined.

### The pair id

A game's identity is its pair id: 8 lower-case hex digits. The host's portal makes it when the game is created (or opened for the first time
without one), keeps it in the slot record and hands it to the Lua client (`coop.checkpoints(root, { pair = "..." })`), which starts from it
instead of inventing one at the first joint checkpoint (`lua/lib/coop/checkpoint.lua`). A pair the checkpoints already hold always wins.
It travels with the room's join secret, wherever that goes: the join QR carries it as `I:<pair>;` (after `K:`; `P` is the Wi-Fi
password), a `here` answer for a `room` carries `pair` like the one for a `pair` find, and the guest keeps it in its slot record,
together with the host's find word when there is one (see "Removing a player"). A guest
that joins by any route (hotspot QR, same Wi-Fi, room code) looks for its own slot with that pair before it makes one, so the same game
is always the same save file. Every field is optional: an older build ignores `I:` and `pair`, and a host that sends none is matched by
partner name instead.

### The game's name

A co-op game has a name that belongs to the host. The host's portal asks for it (and for the partner's name) before the first start of a new
game; a guest joining a pair it has no slot for is asked only for the partner's name and sees the game's name read-only. The host's name for
the game travels as `gname`: the join QR carries it as `L:<name>;` (after `I:`, dropped first when the text would not fit) and a `here`
answer carries it for both a `pair` and a `room` find. Every time the guest connects it stores the received `gname` in its slot, so a host
rename reaches it at the next connection; the guest's own Rename is disabled. A host that sends none (an older build) changes nothing. The
partner's name is each device's own and is renamed locally.

Names follow one set of rules (`slot_store.gd` `clean_name` / `name_problem`), applied to stored and received names: at most 24 characters;
letters of any language, digits, spaces and `. , ' - _ ! ? & ( ) :`; no emoji, symbols or control characters; ends trimmed and inner
whitespace collapsed; never empty. A received name that fails is cleaned, and when nothing is left the stored name is kept.

### Local game discovery (UDP)

The Local game's relay is not always at the joining phone's Wi-Fi gateway: on the host phone's own hotspot it is, on a home router it is
one more device on the network. So the host also listens for UDP datagrams on **`FIND_PORT`** (the relay's port + 1, 7778 by default;
`COOP_FIND_PORT`), on every IPv4 interface, and the joining phone asks the whole network for it:

| Datagram | Fields | Who sends it |
|---|---|---|
| `{"t":"find"}` | optional `room` (a room code typed by hand), optional `pair` (the game's pair id), with `pair` an optional `alone`: 1 (the guest is playing that game on its own and listens for its host; the host whose room holds the pair answers as usual and tells its player once that the partner plays alone), with `pair` an optional `find` (the host's find word, when the guest keeps one). A host that has a word for that pair takes an ask without it, or with another one, as a miss like an unknown pair (counted, not answered) | The joining phone, once a second while its waiting screen has no host that answers: to `255.255.255.255` and to the `x.y.z.255` of each of its private IPv4 addresses, port `FIND_PORT`. |
| `{"t":"here"}` | `port` (the relay's TCP port), `id` (random, per beacon); when the `find` carried a `room`: `room`, `game` (the game identity) and `name` (the host's name); `gname` (the game's name) for a `room` or `pair` find; `find` (the host's find word for that pair) on both when it has one, never on the answer to a bare ask | The host, to the address and port the `find` came from. Its source address is the host. |

One JSON object per datagram, UTF-8, at most 512 bytes (bigger ones and non-objects are ignored). A joiner takes only a `here` whose
`port` is the relay port it wants, never one of its own process's `id`s, and only while it has no server or the one it has did not answer:
a server that answers is never second-guessed. Nothing here is authenticated: discovery only says where the relay is. A `find` that carries
a `room` is answered only by the beacon whose relay holds that room (the code typed on the Join screen), and its `here` names the room's game
so the joiner can check it has it; a `find` without a room is answered with the beacon alone. A `here` for a correct room code (or a pairing)
also carries `key`, the room's join secret, and `own` (`true`) when the host has "Each player in their own language" on, as the
switch stands at that moment; an older app leaves it unread. Wrong room codes are answered with nothing and back the asking address off per IP (3 free
misses, then 1, 2, 4... s, up to 300 s); a wrong pairing is not counted.

**The same question over TCP.** A firewall may drop the UDP datagrams and let the relay's port through. When an address the player
gave (typed, pasted, or the last host's) is silent over UDP for 3 s, the joiner sends the same `find` as one line to the relay's TCP
port. The Local game's relay answers it with the beacon's own `here` line, under the beacon's rules and backoff, only when the `find`
carries a `room` or a `pair`, and closes the connection whether it answered or not. What the line did is what the player is told when
the join fails: refused (the device answers, no game open), closed without a `here` (a game, but not this code or pair), nothing.

**The invitation to an online room** is `https://tetherwalk.com/join#v=1&r=CODE&g=<game>&n=<players>[&s=host[:port]]` (`invite_link.gd`).
It adds `&l=1` when the host has "Each player in their own language" on, as the switch stands when the link is made; an older app
leaves the field unread.

**One link on a virtual network.** The host's "Copy address and code" gives `https://tetherwalk.com/join#v=1&r=CODE&a=host:port[&g=<game>]`. An IPv6 host goes as `a=<address>&p=<port>` (no brackets).
Pasted (or scanned) on a join screen it fills the code and the host's address. It carries no room secret: the host's `here` gives it.

**Playing the shared game alone and joining live.** Once the starter is chosen and a battle ended after it, the client's status line says so
(`al.ms`; `al.bt` is true while a battle is on) and the portal lets the guest open its together game on its own: a room on this device's relay,
not advertised, with nobody in it, so every story gate that waits for the partner stays shut (the slot's run digest is the host's already: no
refused "other run"). While it plays alone the guest asks by pair id with `alone: 1` (see `find`), and when the host's room answers, the guest is
asked "Join?" (after the battle, if one is on). Joining calls `coop.switch(code, addr, port)`: the client leaves its own room without a notice
and joins the host's, in the same emulator, with the game as it is in RAM. The host's beacon, on a pair `find` with `alone`, tells its player
once per session that the partner plays alone.

## Server to client

| `t` | Fields | When |
|---|---|---|
| `looked` | `peer` (bool: another seat of the room is taken) | After a `look` (see "Look"). |
| `joined` | `room`, `host` (bool), `peer` (bool: there is already another player), `saved` (the room's last joint save, the lowest over the occupied seats); trio rooms add `n: 3` and `seat`; `pid` (16 hex digits; rooms of two, and only when both seats have a secret): who holds the other seat, the same one after a reconnection with that secret, another one for anybody else and in every other room, and never the secret itself; `ga: true` when the client sent it | After `create` or `join`. |
| `peer_joined` | `seat` (trio rooms), `pid` (rooms of two; as in `joined`) | Another player has entered your room. Trio rooms: sent to both others. |
| `peer_left` | `quit` (`true`: they left on purpose), `seat` (trio rooms) | The other player left or their connection dropped. Trio rooms: sent to both others. |
| `promoted` | | You are now the host (pair rooms only; a trio room never promotes). |
| `trio` | `seats` (3 bools: occupied), `you`, `why`, `who` | Trio rooms: how the room stands. Sent to every seat on a join, leave and quit. |
| `viewing` | `room`, `seat`, `pub`, and `private: true` when `view` asked for it and the relay holds to it; a publisher that is not private also gets `viewers`, how many plain viewers its seat has | Answer to `view`. |
| `viewers` | `n` | To a publisher that is not private, when a plain viewer of its seat comes or goes: how many there are now. |
| `fr` | `from` plus the publisher's fields (`w`, `h`, `z`, `d`; `i` in a private picture) | Viewer channel only: a frame of the watched seat. |
| `got` | `i` | To the publisher of a private picture: its viewer has picture `i`. The relay says it itself when nobody watches. |
| `pong` | | Response to `ping`. |
| `ga` | `uid` | The relay holds the delivery sent with that `uid`. See "Deliveries named by their sender". |
| `voice`, `voice_peer` | see "Voice" | Voice chat answers and news. |
| `error` | `code`, `msg` | `bad_message`, `line_too_long`, `no_such_room`, `room_full`, `already_in_room`, `not_in_room`, `server_busy`, `bad_key` (single-room relay), `removed` and `not_host` (see "Removing a player"), `no_voice` (this relay runs no voice forwarder; see "Voice"), and the public-server limits (`too_many_connections`, `too_many_rooms`, `too_many_attempts`, `rate_limited`, `too_many_bad_messages`, `room_idle`, `queue_full`; see "Public-server limits"); a viewer connection adds `view_only` and `frame_too_big`. |

## Trio rooms (relay contract v3)

A room made with `create {n:3}` holds three seats (0, 1, 2), all three playing: a **mesh**. Both relays (`server/server.mjs`, `portal/project/relay.gd`)
implement it the same way.

- **Fan-out.** A game message from a seat goes to **both other seats** with `from: seat` added. `to: seat` sends it to that seat only
  (pairwise traffic). `echo: true` sends it to all three seats, **the sender included**, in the order the relay took them (the pick).
  Each sender's order is kept; the interleaving of two senders is not promised the same at both receivers. A `to` that is the sender, not
  an integer 0 to 2, goes to both others; a message to an empty seat is lost. The sender never gets its own message without `echo`.
- **Deliveries.** `gf` is queued **per receiver** (`to`, or both others): each receiver's copy carries `from` and an `id` from that
  receiver's own counter. `hi {q}` resends the receiver's own queue after `q`. `hi {f}` drops, from **both other seats' queues**, the
  deliveries `from` the sender with `b` >= `n` (what the sender gave after the save it was reloaded from); other senders' deliveries
  stay. `sd {n, q}` trims the sender's own queue and records its save. `joined.saved` is the **lowest save over the occupied seats**.
- **News.** `peer_joined {seat}` and `peer_left {seat, quit?}` go to **both** other seats. `trio {seats, you, why, who}` goes to every
  seat on a join, leave and quit (`why`: `joined`, `left` for a dropped connection, `quit` for `leave`; `who` the seat concerned).
  **Nobody is promoted.** A seat that dropped comes back with `join {room, seat}` to its own seat. A quit forgets that seat's saves
  and queues only. A trio room closes when its last seat leaves on purpose, and is kept like any room left empty by dropped connections
  when the last one drops.
- **Away seats stay reserved.** A seat whose connection dropped (not a quit) is *away*: it stays reserved for its player until that
  player quits (`leave`) or the room closes (there is no timer of its own; the room's retention applies when all dropped).
  A `join` without a seat, or asking for a seat that is held or away, takes the **lowest seat that is empty and not away** (never held,
  or released by a quit); so a newcomer never takes the host's seat 0 while the host is away. `join {seat}` to an away seat gives it back. A
  `join` **without a seat** that finds no empty seat that is not away (an app opened again after it was closed, with no memory of its seat)
  takes the **lowest away seat**, with the same `joined` and news as the rejoin of that seat; a `join` that asks for a held seat never does.
- **Full.** A `join` when every seat is held, or away and the join named a seat that is held, gets `room_full` ("the room already has three players"), also with a seat dropped (but see "Transport and framing": a named seat not heard for 4 s is given back).
- **Viewer channel.** A second connection sends `view {room, seat}` and is answered `viewing {room, seat, pub}`. It takes **no seat**
  (a full room can still be viewed), and gets only the `fr` frames of that seat: `{t:"fr", from, w, h, z, d}`. `view` with a missing
  room is `no_such_room`; a bad seat is `bad_message`; a game seat cannot `view` (`already_in_room`). The frames come from a viewer
  connection that asked `pub: true` and sends `{t:"fr", w, h, z, d}` (`w`, `h` numbers, `d` a string; `z` free): the relay adds `from`
  (the seat) and passes it to that seat's other viewers. Limits: a frame over **48 KB** gets `frame_too_big`; a publisher is held to
  about **15 frames a second** (one per 66 ms): when it sends faster only the newest waits and goes out when the cap allows; a reader
  that does not drain its socket gets only the **newest** frame when it does. `fr` is **never sent to a game seat**, and a game seat that
  sends `fr` gets `bad_message`. A viewer connection may only `ping`, `leave` (stops viewing) and, with `pub`, `fr`; anything else is
  `view_only`. The ordinary line limit applies. Viewers also work in pair rooms.
  `w` and `h` are whole numbers from 1 to 512, `z` is a text of at most 16 characters and `d` a text; anything else is `bad_message`. The
  relay passes on `w`, `h`, `z`, `d`, `i` and `from`, nothing else. A room takes 24 plain viewers and, apart, 4 private viewers and 4
  private publishers; the next one is `room_full`.
  A publisher that is not private is told how many plain viewers its seat has: `viewers` in its `viewing`, then `viewers {n}` when one comes,
  leaves, drops or is cut. While the number is 0 the app sends no frame; when it rises it sends one at once, also of a still screen. To a
  relay that gives no number the app sends all the time. The relay passes on the frames of a publisher that pays the number no attention, as
  before. A private publisher is told no number.
- **A private picture** (`view {room, seat, k, private: true}`, rooms of two only) is the partner's own screen. The relay always asks for
  the secret, also where `VIEW_KEY` is not `required`: publishing needs the secret of the seat named, watching needs the secret of the other
  seat. Anything else, a missing secret and a room of three included, is `view_denied`. The answer carries `private: true`; a relay from
  before this flag answers without it, and the client must then close the channel and send nothing.
  - *One partner.* A private publisher is for one partner, fixed when it opens: the `pid` given as `to` or, without `to`, that of the
    secret then in the other seat (nobody if it is empty). Its frames reach only private viewers whose secret is the one in the other seat
    at that moment and has that `pid`: the same partner goes on receiving after a reconnection; a player who left, or whoever took the seat,
    gets nothing until the publisher opens a channel for them. A private viewer gets no frame from a publisher that is not private. When a
    private publisher goes, the relay drops the pictures it still holds and closes the private viewers that had one unsent or unconfirmed.
  - *One picture at a time.* Each `fr` of a private publisher carries `i`, a number from 1 up. The publisher sends the next one after the
    `got` of the last one, or after a wait that starts at 2 s and grows to 30 s at most. A viewer confirms the newest picture it has read;
    the relay passes a `got` on once, only for a number it delivered, and only while both players still sit there. The picture of a battle
    of three carries no `i` and waits for nobody.
- **Pair rooms.** Byte for byte as in v1 (`server/golden/pair-stream.json`): a pair forwards messages as they came, no `from`.

### Game-level messages of the trio (forwarded untouched)

The relay does not read these; they are listed so the Lua side and the relay agree on the envelope (`from`, `to`, `echo`).

| `t` | Fields | Meaning |
|---|---|---|
| `bb` | `on`, `with` (the partner seat of a double, or empty) | Broadcast "in a battle": sent when the sender's game enters or leaves any battle, on hello and on every join. A seat in a battle closes the story gate and the wild pick for the others. Pair rooms carry it too; a duo's client ignores it. A seat's `bb` is cleared by its `peer_left`. Class: broadcast (never addressed, never a barrier; `peers.CLASSES.bb`). |
| `ov` | `r` (`busy`, `battle`, `map`, `panel`; absent = covered) | Broadcast: this seat needs its own picture (`r`, the reason) or no longer does. Player 1 (the host, seat 0) never sends a reason: its game is the window. Sent after the state has held 10 frames, and again on every hello. Pair rooms carry it too. Class: broadcast (`peers.CLASSES.ov`). The portal reads it through the status line's `ov` field (see "Status line additions"). |
| `bz` | `k` (`battle`, `talk` or `busy`; absent = no bubble), `f` (`true` when the sender has no battle, no script, waiting ones included, and no NPC talk open; absent otherwise, and from older clients) | Broadcast, partner bubbles: what this seat is busy with, for the bubble over its ghost and the reply to A (`battle` shows "!", `talk` a steady "?", `busy` a blinking "?"; a `busy` held a minute is answered "away" by the one who asks, nothing new on the wire). Every seat sends it, the host included (`ov` never carries the host's state). Sent when the kind (held 10 frames) or `f` changes, and again on every hello. Nothing is sent while the seat is alone; in a joint activity (pair battle, pick, trade) or in the same shared dialogue as the partner `k` is absent. A receiver ends an NPC hold whose `ne` never came once that seat has said `f` for 2 seconds since the hold began; without it the hold ends after 60 seconds. Class: broadcast (`peers.CLASSES`). |
| `ax` | none | Pair master to its battle partner, at the end of a battle in which Extreme+ failed. Both games say so once; the run keeps its badge. An older client ignores it. Class: addressed |
| `bs` | `k` (`on`, `no` or `off`), `m` (up to 2 rows `{b, n, s, l, h, x, t}`: battler 0 or 1, nickname, species, level, HP, max HP, status word), `tx` (up to 4 battle text lines, 80 characters each), `o` (result: `won`, `lost`, `draw`, `ran`, `foe_ran`, `caught`; absent while the battle runs) | Broadcast, watching the partner's battle: a read-only feed of a solo battle (the seat's `bz` is `battle`) for the other player's panel. Every message is a full snapshot, sent when it changes (at most one every 6 frames, memory polled every 4), so the next one repairs a lost one and a viewer who misses them all sees nothing. The fighter sends only battlers 0 and 1, never the party. `k=no` is sent instead while the personal setting `own_watchable` is off (the viewer is told the partner does not want to be watched); `k=off` is sent once when the setting goes back on, to clear a `no`. The panel ends when `bz` leaves `battle`. The receiver clamps every field (`lib/watch.lua` `sanitize`). Class: broadcast (`peers.CLASSES`). The portal reads it as the status line's `watch` field (`state` waiting, on, ended or refused; `who`, `m`, `tx`, `o`) and closes the panel with `coop.watch_stop()`. Between two games in different languages `tx` is absent (the lines are the game's own text), and `m[].n` is absent for the foe and for a name its player did not choose: the receiver writes the species name of its own game. |
| `bq` | `s`, `kind`, `a`, `b`, `lone`, `kb` (keep_b), `sp` (split), `hold` (seats whose script waits) | `echo`. The challenged player opens the pick; all three are always in it. The first `bq` in the relay's order counts; a second challenged player's script is released. `a`, `b`, `lone`, `kb`, `sp` are what `pair.decide` gave, so the fighters run the usual pair battle. A seat that is free and not challenged adds itself to `hold` with `bl` + `ready`. |
| `bj` | `s` | `echo`. The sender joins the queue (the relay's order decides the place). Ignored if the seat is not in `hold` (busy), already queued, or the order is fixed. The third `bj` makes the challenged player send `bg`. There is no time limit. |
| `bl` | `s`, `ready` (optional) | `echo`. Without `ready`: the sender leaves the queue (Circle); the ones behind move up. With `ready: true`: the sender's game is free and waits on the card (it joins `hold`). Ignored once `bg` arrived. |
| `bg` | `s`, `f` (`[first, second]`), `r` (reserve) | `echo`. The challenged player, once all three are in the queue. The first fights as link id 0 and sends `pb` with `bp: true` to the second; the reserve waits (its Pokemon enter through `rm`). |
| `bx` | `s`, `why` | `echo`. Cancel (any drop, a refusal, or the second fighter not answering); the challenged player's script ends and the trainer stays undefeated. |
| `br` | `s`, `won` | `echo`. Sent by the first fighter when the pair battle ends. A challenged player who sat out stands in: won = the trainers' flags are written and the script goes on, lost = the script ends. |
| `vs` (not a message) | none | A Lua event, not a network message: the game's native VS screen is up (fighters) or the reveal delay ended (the reserve). The portal closes the pick card. `bx` and `br` are also emitted as events. The status line's `pick` carries `{phase: open or reveal, challenged, kind, queue, hold}`; absent means closed. |
| `rm` | `s` (the lend key), `mon` (100 bytes in hex, absent for none), `nm` (the reserve's name, 8 bytes in hex, as `gLinkPlayers` keeps it) | Addressed (`to`), the reserve to each fighter on `bg`: its first Pokémon that can fight to the first fighter (slot 2 of the battle party), its second to the second (slot 5). A reserve with one sends the second `rm` without `mon`; with none, both go without `mon` and it is no reserve. A fighter that has no `rm` after 600 frames, or whose reserve left first, battles without it. The fighter's own `ps` says `lt: 1` when it carries one. At the claim both fighters' games write `nm` into the beaten fighter's `gLinkPlayers` entry, so the battle's texts name the reserve; nothing restores it: the next link's exchange writes every entry again. Class: addressed (`peers.CLASSES.rm`); the fighter's exchange partner stays the other fighter. |
| `gf` kind `br` | `s` (the first fighter's seat), `won`, `ta`, `tb` (the two trainers' ids), `b` | Addressed (`to`), the first fighter to the challenged player who sat out as the reserve, on the delivery queue, next to the `br` echo: a reserve whose game dropped during the battle misses the echo and gets this on rejoin. Still waiting for the result, it is the echo's effect; already released (its script ended when it dropped), a win writes the trainers' flags so they stay beaten, a loss changes nothing. Counts in the joint save's `q` like any delivery. |
| `gf` kind `rb` | `s` (the lend key), `mons` (each lent Pokémon as the battle left it, hex), `share`, `won`, `lost`, `ml` (money_loss), `b`; or `s`, `x: true` (nothing comes back) | Addressed (`to`), the master to the reserve, on the relay's delivery queue (`id`), so a reserve that dropped gets it on rejoin. Each Pokémon is the copy with more experience of the two fighters' (`pair.pick`). The reserve overwrites its own copies (matched by personality and trainer id), adds `share` on a win (its third of the prize and of Pay Day, rounded down; the master keeps the remainder), evolves the ones that levelled up, and on a loss runs the native whiteout (`CB2_WhiteOut`) and pays `money_loss` % of half its money, as the fighters do. `x` is sent when the battle ended without the reserve's Pokémon (cancelled, or the `rm` never came). Its `id` counts in the joint save's `q` like any delivery. |
| `bc` | `s` (the pair session), `q` (the request's number), `b` (the claimed battler, 0 or 2), `kind` (`action`, `move` or `mon`; the engine's bag request is answered inside the item flow and never shown), `items` (true: the fighter's game can use items here; absent when it cannot), `mons` (the reserve's two: `[{slot, species, name, hp, max, lvl, moves: [{id, pp}], field}]`), `foes` (`[{b, species, name, hp, max}]` x2), `ally` (the same for the other fighter's battler), `cant` (true: the last switch was refused, it cannot switch now), `bad` (true: the previous answer was refused, ask again) | Addressed (`to` the reserve's seat), the beaten fighter's game to the reserve: one choice to make. The patch parks that battler on `reserve_ctrl` (`RC_B`) from the claim on and answers the engine's CHOOSEACTION, CHOOSEMOVE and CHOOSEPOKEMON with the value Lua writes (`RC_KIND`, `RC_V`); everything else goes to the native controller. The reserve's game keeps the newest `s`/`q`, holds its controls until it answers and shows it in the status line's `rc`. Move names are not sent (ids only). `items` is a boolean on the wire (`lua/lib/coop_reserve.lua` sets the portal's `can_items` from `items == true`); it is absent on foreign-language builds, where the portal greys the item list. The reserve's game adds `items: [{i, n}]` (its own bag) to its status `rc`, never to the wire. After the reserve's `peer_joined`, the beaten fighter's game sends the pending `bc` again; the reserve's game answers only the newest `s`. Class: addressed (`peers.CLASSES.bc`). |
| `bk` | `s`, `q`, `c` (the choice: `{a: move, switch or item, m: move slot 0-3, tg: target battler 0-3, p: party slot, i: item id}`; `{a: "item", i, p}` uses item `i` (`reserve.ITEM_LIST`: Potions, status cures, X items, Dire Hit, Guard Spec, Revive, Max Revive; no Poke Balls) on the reserve's own Pokémon in slot `p`: a revive needs a fainted lent Pokémon, every other item a standing one); or `s`, `go: true` | Addressed, the reserve to the beaten fighter's game: its answer to request `q` (`lib/reserve.lua` M.check: a move needs PP, a Pokémon must be in the battler's pool, standing and off the field; an action may carry its move or Pokémon, played without asking again). A refused answer sends the same request again with `bad`. With `go: true`, from the other fighter while the reserve is away: "Go on without them", the beaten fighter commands the reserve's Pokémon to the end of the battle. Class: addressed. |
| `bi` | `s`, `to` (the reserve's seat), `q` (the request whose answer named the item), `i` (item id), `ok` (true: the fighter's game applied it, false: the engine refused it) | Addressed, the fighter's game to the reserve, once per `{a: item}` answer, after the engine's `PokemonUseItemEffects` ran (0 = applied). The reserve's game takes one `i` out of its own bag only when `ok` is true and it sent that item; a refused item stays in the bag. The relay keeps nothing for an absent seat, so it is sent again at each return of that seat until the next item; the reserve takes only the one with the `s` and `q` of the choice it sent. Class: addressed. |
| `bw` | `s`, `who` (the reserve's seat, or empty), `why` (`choosing`, `slow` or `away`) | Broadcast by the beaten fighter's game: the reserve is choosing, it has not answered for a minute (`slow`: the fighters may go on without it, and its answer still counts until they do), or it dropped while a choice waits (`away`, on its `peer_left`: the battle waits, no abort and no time limit, the parked battler counts as busy in `pk.x` so the stuck cut never fires); `who` empty when the choice is in (the closing `bw` then carries `why: ""` too). On the reserve's `peer_joined` the pending `bc` goes again and its controls are held again. Its `quit` hands its Pokémon to the beaten fighter. Class: broadcast. |
| `rf` | `s`, `b` (the claimed battler) | Addressed, the master to the slave: the master's patch claimed the reserve's two for battler `b` (`RESERVE_FOR` = b + 1) when that fighter's own two were down (battler 0 first on a double KO; once claimed it never moves). The slave's Lua writes it into its own mailbox before the cable carries the next command, so both games refuse the same slots. Class: addressed (`peers.CLASSES.rf`). |
| `sk` (trio) | guest to host (`to` 0): `c`, `n` as a duo's, `d` optional; host to both: `a` (`[b0, b1, b2]`, each seat's ball, -1 none), `m` (`[0, n1, n2]`, the last request of seats 1 and 2 it handled) | The exclusive starter pick over three seats. The host decides with `story.trio_claim`: a ball one seat holds is refused to the others, and seat 2 may hold only the ball seats 0 and 1 left (if both have the same one, after choosing apart, the one after it, which is the rival's too). It decides on the claims and on the starters the seats already have (`sc`; the newer of the two), its own included. Host first: seat 1's YES waits (`PICK_REFUSE` 1) until seat 0 holds a ball, seat 2's until both do. A pick of two things (FireRed's fossils, the dojo's Pokémon) leaves nothing over: seats 0 and 1 take one each in any order, seat 2 the one it wants of the two, held from nobody. `d` true on a guest's request: it already has that ball (taken while its connection was down); the host writes it down, never refuses it, or the third player's ball would never be known. A guest drops its own entry when `m` is not its last request (the duo's "old grant" rule). A duo's `{h, g}` table is ignored in a trio and the trio's `a` never reaches a duo. Seat 2's game gives a fourth species on that ball (its own ROM copy only: the starter sites, `Coop:_fourth_tick`); the rival takes that ball's own species in all three games. Class: broadcast (the guest's request is routed to the host: `peers.TO_HOST`). |
| `sc` (trio) | as a duo's | Each receiver keeps one record per seat (`peers[s].sc`, never the duo's `peer_sc`). Emerald settles the rival on `third(p0, p1)` (`story.trio_settle`); FireRed's line gives him that ball (`story.trio_line`); the host-first gate holds seat 1 until seat 0's `p`, seat 2 until seats 0's and 1's (`story.trio_gate_open`; seats 0 and 1 send `sc` the frame they hold the starter). |
| `tb`, `te` (trio) | as a duo's | The scene barrier of three. Each receiver keeps a `tb` per round and per sender seat (`from`), and a wait for all goes on once it has the press of every present seat whose scene has not ended (`te` from that seat), its own included; a menu compares the answers of all of them (`"agree"`: any difference asks the three again; `"host"`: the lowest present seat's answer counts). A `tb` without a seat counts for nobody. A seat that leaves the room stops being waited for, and so does one whose last press, 1.5 s old, was at another wait this game has not passed (the ways parted). Class: barrier (`tb`), broadcast (`te`). |
| `td` | `k` (wait keys, at most 64), `e` (optional, true), `to` | To a seat that appears (a rejoin after a cut): the waits of a shared scene this game has passed, so the seat does not wait for this one at them; `e`: this game's shared scene is over (as `te`). Ignored by a game with no script running. A press still waiting here is sent again as `tb`. Between two players it is also sent while one waits, with one key: the wait the other was last seen at; only that word, never a clock, ends a crossed wait. Between two games in different languages the keys are those of `tb` there. |

In a trio, `iv`, `iy`, `ix`, `zn`, `zr`, `zx` and `sf_no` are addressed with `to` (the counterpart the exchange is with), like `zq`/`zg`;
the other seat never sees them.

### Watching the partner's battle

The `bz`, `bs` and `ov` messages above carry the feature. While a seat's `bz` is `battle`, the other seats may show a read-only panel fed by that seat's `bs` snapshots. The fighter sends `bs` only while its personal setting `own_watchable` is on (`k=no` otherwise). A viewer ends the panel when `bz` leaves `battle`, when `bs` carries `o`, or with `coop.watch_stop()`; the status line's `watch` field mirrors it.

## Deliveries named by their sender (`uid`, `ga`)

A `gf` cut on its way up used to be gone. Its sender can now name it, keep it until the relay answers, and send it again.

**Messages.** The sender adds `uid` to the `gf`: a string of 8 to 32 hex digits, random, its own for each delivery (16 recommended), the
same each time it sends that delivery again. (`u` is something else: the game's "only if they lack it".) Once the relay holds the
delivery it answers `{"t":"ga","uid":...}`. `uid` is not forwarded to the receiver. A `uid` of any other form is `bad_message` and
nothing is delivered. Without `uid` nothing changes. A room of three works the same; name the receiver with `to`. A delivery to both
others is taken for both or for neither.

**Given once.** For each sending seat the relay remembers the last 256 `uid` it took. A repeat is answered `ga` again and not delivered.
The memory survives a dropped connection, a room put away, a restart and a crash (it is in the state file). It belongs to the player in
the seat: it goes when that player leaves on purpose (`leave`), and moves with a guest who is promoted to host. Someone else who takes a
seat that only dropped finds the old names there, which is harmless because names are random. A room made again remembers nothing.

**What the sender does.**

- It asks with `ga: true` in `create`, `join` or `meet`. Only when `joined` says `ga: true` does it keep deliveries and send them again;
  otherwise the relay is older (it forwards `uid` unread and never answers) and each one is sent once.
- It keeps each delivery until its `ga`. A `ga` can come in any order: match it by `uid`.
- After `joined` it sends `hi` first, then the unanswered ones in the order they were given, then new ones.
- It never sends a new one while 255 have been sent after the oldest unanswered one: the rest wait (the relay's memory is 256).
- A copy belongs to the room code and seat it was made in. It is **dropped**, never sent, when `joined` shows another room or seat, on
  `no_such_room`, and when its receiver leaves on purpose (`peer_left` with `quit`). There the relay may not remember it, and the room
  has lost what it held for that receiver anyway: better not given than given twice.
- When the game is loaded from joint save `n` (`hi` with `f`), copies with `b` >= `n` are dropped: they never happened.

**Refusals.** A well-formed delivery from a seated player is never refused for good. `error queue_full` **with `uid`** means not yet: the
connection stays, the sender keeps the copy and sends it again later (after its next `hi`, or after 30 seconds). Errors without `uid`
(`rate_limited`, `not_in_room`, ...) say nothing about a delivery: keep it. What ends a copy is `ga` or one of the drop rules above.

**When `ga` goes out.** At once when the delivery has gone on to a receiver that said its `hi`, and on a relay with no state file. While
the only copy is in the relay's memory (the receiver away, or back without its `hi`), when the state file holds it (about half a second)
or when the receiver's `hi` takes it, whichever comes first; a repeat in between is not answered before that. So a `kill -9` loses no
delivery that was waiting: it was not answered, is sent again and given once. What is left is a delivery forwarded live and then a crash
in that half second: it is lost only if the receiver's connection broke in the same moment, and given twice only if the sender's `ga`
was lost too. Holding it back until written would give it twice in the ordinary case (receiver connected), and holding the forward back
too would delay every delivery and let later messages overtake it. While the state file cannot be written, waiting deliveries stay
unanswered. A relay that restarts with no state file loses its rooms, and with them the copies (rules above).

## Messages between players (the client understands them; the server only forwards them)

Each client sends them when there is a partner in the room. Messages are grouped by function.

### Position, state and settings

| `t` | Fields | Meaning |
|---|---|---|
| `pos` | `g` map group, `m` map number, `x`, `y` (map coordinates, without the `MAP_OFFSET` offset), `d` direction (1 south, 2 north, 3 west, 4 east), `e` elevation, `s` gender (0 Brendan, 1 May); optional `a` = `[g, m, x, y]`; optional `v` = the avatar flags (`gPlayerAvatar.flags & 0x1E`: 2 Mach bike, 4 Acro bike, 8 surfing, 16 diving), absent on foot; optional `ma` = `[action, x, y]`: a step the player starts this frame; optional `f` = the graphics id of the CFRU follower the player has out (Radical Red; absent without one, or while the player's own game does not show it). The receiver draws it on the tile the partner walked off last, worked out from the `pos` messages; until one step has been seen it draws none; optional `k` = the skin tone the player chose for their own character (1 light, 2 tan, 3 brown, 4 dark; `lua/lib/skin.lua`), absent for the game's own; an older client ignores it, any other number counts as absent; optional `ss` = the side of Emerald's story this game plays (0 the boy's home and rival, 1 the girl's; `lua/lib/story_side.lua`), only in Emerald: a guest whose new game is still in the moving truck takes the host's; an older client ignores it, any other number counts as absent | Where the player is. Sent on a change of position, map or direction (at most every 2 frames). `a` is present only on a map that is not outdoors (a house, a cave): the outdoor place it belongs to, the game's escape warp (`SaveBlock1` +0x24, the tile in front of the door the player went in by). The partner indicator uses it (see "Story invitation"). `v` is a duo's partner-avatar state: the receiver draws the ghost with the matching graphics (bike, surf, dive; a variant the game has no sheet for stays the normal one) and spawns it again when `v` changes. `ma` is sent at once, on the frame a step starts, outside the 2-frame limit: `action` is the movement action the game runs, in Emerald's numbering on every game (FireRed and its hacks number these 8 higher: the receiver adds its own offset back), one of the walk (slow, normal, fast, faster), run, ice slide, water current or 2-tile ledge jump groups (first id = south, then north, west, east); `x`, `y` the tile the step starts from. A step that crosses a map connection is sent with the new map's `g`/`m` and the tile it starts from as the new map lays it: one row or column outside it (`-1`, or the width or height). The receiver queues it and the ghost (each ghost of a trio too) runs the same action from that tile, the frame its previous one ends (`lib/partner.lua` replay), placing a step on a connected map through its own map's connections; when steps pile up (a network stall), the one replayed runs a speed faster, or as an ice slide once the backlog is 3 tiles of walking (`catch_up`). Anything else (a malformed `ma`, a ghost drawn away from the partner's tile, another avatar state) leaves the ghost to the position. `f` makes a game draw a second ghost object (local id 0xF3, graphics id `f`, at most 255) one tile behind the partner's tile, opposite the way he faces; it moves and turns with him and goes when `f` goes. In a trio each receiver draws its first ghost's follower as local id 0xF3 and its second ghost's as 0xF0. A game that does not know `v`, `ma` or `f` ignores it.; optional `c` = their clothes colour (1 red, 2 blue, 3 green, 4 yellow, 5 purple, 6 orange, 7 pink, 8 teal), absent for the game's own, ignored by an older client (one that knows only 1 to 5 draws the game's own colours for 6 to 8); optional `h` = their hair colour (1 black, 2 blond, 3 red, 4 blue, 5 silver), only for May and Leaf, absent for the game's own, ignored by an older client. An `s` other than 0 or 1 is read as 0 |
| `away` | `on` | The sender's app went to the background (`true`, sent as it pauses: it runs no frame after it) or came back (`false`); once per change, only with a partner in the room. The receiver shows "away" in the status line and says it in the game half a second later (at most one away / back pair of notices every 30 s); any other message of that player ends it too. Story waits, saves, battles and timeouts are the same as without it. An older client ignores it. |
| `flags` | `f`: list of `[id, value]` flags; `v`: list of `[index, value]` vars | Story changes since the last read (every 20 frames). Only flags and vars marked by the policy table, and the clear (never the set) of a flag that earlier versions shared and this one does not (`flagsync.TELL_CLEAR`), which this version ignores. A `ping` goes right behind it, in the same packet: its `pong` says that the relay passed the write on. In a trio room also `echo` (`true`: the relay sends it back to its sender too) and `w`, the sender's count of these messages: the copy that comes back says the same. A write with neither yet when the news of a player arrives was sent on after it, however long ago it was written, so every game orders a write and a returning player the same way. A "received" flag of an HM or key item goes in only together with its item. In Emerald, flag 0x63 and var 0x4093 (the barriers of Mauville's gym) are still sent here and in `state`, with each story its own too, but not applied: the receiver keeps them per sender and writes them only when it places its player on that sender's tile. A `zq` for one of the gym's switches (an older build asks it) is answered `zr` at once. When two writes of the same flag or variable cross, the later one in the relay's order stays: a receiver leaves out an entry while a write of its own of the same thing, with another value, is not yet confirmed by its `pong` (three players: by its `echo`). Older builds apply it. |
| `state` | `flags`: 300 bytes in hexadecimal (a "received" flag whose item is still to come in the sender's game counts as set), `vars`: 512 bytes in hexadecimal; `pz` (optional): 1 when the sender's build keeps the pieces of a gym's puzzle per player (see `flags`); with each story its own, a player is not placed in that gym beside a sender without it; `zb` (optional): the `k` of the partner's `zb` this story answers | Full state when the two join (sent at the same time in both directions), again when one hears the other after a silence, and when a game is loaded (a partner at its title let go of the story told before that load). It is also told again when the partner's `hi` shows that it loaded another game and this one does not go back too: what the partner had heard went with the game it left. And after a merge in which a partner's story, as told, differs from this game's: that one carries `r`, how many times in a row it was told again (0 or absent: not a retelling), at most 6. An older build ignores `r`. The receiver also sends its position again, even standing still (the sender may have dropped its avatar during a silence only the sender noticed). Between two games in different languages `rzb` replaces `zb`: the `rk` it answers. `sp` (optional, the sender's life): from a guest of three players whose save last played its own story; the receiver keeps that state aside until `ru.cl` names the seat and that life. |
| `ru` | `r`: the shared rules (the shared keys of `lua/lib/rules.lua`; the receiver fills any missing key with its default) | The host's shared settings count in both games. The host sends it when the partner arrives and every time any shared rule changes (capture, experience, legendaries, story mode, ...). Personal keys never travel. A guest counts every `ru` it takes (the status line's `settings.host_cfg.n`), so the portal writes the agreed values into the guest's game slot (see "Pair play and the game slot"). `hold` (`true` or absent): "together" is chosen and held back until the stories are compared, so `r.free_mode` reads `true` for now and the guest leaves its save's mark alone. `cl` (optional): `[[seat, life], ...]`, the present seats whose separate story the host has cleared to be merged; only from the host of three players, in its game, with "together" in force, and only for seats whose `hi` said `sp: true`; each list replaces the one before, the rules are sent again when it changes, and absent means nobody is cleared. An older build ignores both. |
| `rq` | `id` (integer, the sender's counter), `k` a shared rule key, `v` the value asked (same type as the rule's default) | The guest asks the host to change a shared setting (`docs/settings.md`, "Who decides"). Nothing changes until the host accepts. The host keeps one request per key (the newest; with three players, one per key and guest, told apart by the seat its `id` carries); a `v` equal to the host's current value withdraws the pending one. Ignored when the receiver is not the host, or `k` is not a shared key, or `v` has the wrong type. A host's `rq` with `lock` true may carry `items` (a list of `{k, v}`): a profile applied mid-game asks the guest once for all its locked rules, and the one `ra` for that `id` accepts or refuses them as a whole. With three players the host also sends `rq` with `done` = true once one guest's word has settled a rule of a started game: `id` the host's own question it closes (absent when a guest had asked), `ok`, `by` the seat that decided or asked, `set` = the list of `{k, v}` that changed. The other guest drops its copy of the question and, when `ok`, marks its save as modified; an earlier build ignores it. |
| `ra` | `id`, `k`, `v` (as in the `rq`), `ok` (boolean) | The host's answer. When `ok` is true the new value reaches the guest in a `ru`. Also sent with `ok` true when the host already had the value (it changed it by hand). |
| `ro` | `m`: the game's own randomizer mode bits, `s`: its seed, `c`: its level-cap choice, `o`: its EXP option bits | Only for a game with a randomizer of its own: the host sends its state when the partner arrives and when it changes; the guest writes it into its game, so both meet the same randomized Pokémon and give EXP alike. |
| `rt` | `m`: the game's own randomizer switches (bits of the record's `own_rnd.flags`), `id`: the trainer ID they draw with; `dm` the hack's difficulty flags (bits of `own_mode.flags`), `dv` its difficulty vars' values; `hf` the bits of every flag `lua/data/hackcfg.lua` names for this hack, `hv` the value of every var it names (sorted by id) | Only for a game whose own randomizer follows the trainer ID or that has a mode of its own (Radical Red): the host sends it when the partner arrives and when any field changes; the guest writes it into its game every tick until its starter (`FLAG_SYS_POKEMON_GET`); a started game keeps its own and says so once. With `hf`/`hv` the guest writes the whole configuration instead of `dm`/`dv`'s subset; a malformed pair (wrong count, bits beyond the flags, a var outside 0..0xFFFF) is ignored. A guest that does not know `hf`/`hv` takes `dm`/`dv`; from a host that sends no `hf`/`hv` the guest takes `dm`/`dv`. `fv`: the values of the vars `lua/data/hackcfg.lua` lists as `follow` (Radical Red: the start region answer, which decides the lab's three starters), in the list's order; the guest writes them until its starter, a 0 (question not answered by the host yet) leaves the guest's own answer, a started game keeps its own and logs it once; a host without `fv` or a malformed list (wrong count, outside 0..0xFFFF) leaves the guest's answer alone. |
| `dx` | `s`: the sender's Pokédex "seen" bitmap (52 bytes in hexadecimal, `SaveBlock2` +0x5C, by national number - 1) | Only while the host's `seen` rule is `"shared"` and the partner is present. Sent in the 20-frame sync when the bitmap changed since the last one (and again after a hello, and when the partner's `hi` names a new game life: the save it loaded may lack what was told before). The receiver ORs it into its three "seen" copies (`SaveBlock2` +0x5C, `SaveBlock1` +0x988 and +0x3B24, which the game wants equal); a malformed `s` is ignored, and so is a `dx` from a game its player is sent back from (as `flags`). |
| `cl` | `f`: the areas where the sender's fallen Pokémon were met, its starter not counted, and those whose encounter failed (32 bytes in hexadecimal, a bitmap by met location; only with `soul_link`), `c`: the sender's Pokédex "owned" bitmap (52 bytes in hexadecimal, `SaveBlock2` +0x28; only with `species_clause`), `s`: optional, `1` when the sender's starter fell (only with `soul_link`), `l`: the sender's game life, as in `hi` (the receiver drops the message's content once the sender's `hi` names another one) | Only while Soul Link or the species clause is on and the partner is present. Sent in the 20-frame sync when either changed since the last one (and again after a hello). The receiver keeps the last one: a party Pokémon met in an area of `f` falls too, a starter only with `s` (Soul Link), and a wild Pokémon of a species in `c` cannot be caught (species clause). A malformed field is ignored, and so is a `cl` from a game its player is sent back from (as `flags`): its loaded game tells its own. |
| `rd` | `h` this game's story digest (32-bit FNV-1a over the class 1 flags and the shared vars), `p` its progress (0-100) | Story mode "individual" only: sent every 20 frames when the digest changed, and again on hello. The receiver keeps the last one for the pair (also over a dropped connection) to tell whether the two stories differ: the Reunite is offered and the host's switch back to "together" is refused while they do (see "Reunite"). A Gym Leader's mark without its badge counts as clear, here and in what a Reunite copies, when every `hi.b` in the room is equal; with another build in the room both are read as 0.1.0-alpha.4 does: the mark counts, and so does Radical Red's var 0x511B, which is each player's own since then. The same goes for the marks of gifts each player collects for themselves and the vars that go with them (`continue_marks.plain`): left out when every `hi.b` is equal, counted with another build in the room. `o` (`true` or absent): the digest is in the form older builds use; sent again when the form changes. |
| `ck` | `on` (`true`), `l` the sender's life | This game's save is flagged as cheat mode. The partner takes the flag only when it is in the game, together and at the same point, and it has seen that very life (`hi.l`); if the sender's game was loaded again meanwhile the message is dropped. Sent on hello and on activation. |
| `ac` | `c` the sender's clean/assisted bit (`0` clean, `1` its save has had cheat mode on, ever), `q` (optional, `1`) = "tell me yours too" | Each host tells the other whether its own game is clean, so a pair achievement unlocks for both with the right tag. Sent only while the sender's portal shows achievements (`extras.ac`): once when the pair forms (with `q` while the partner's bit is unknown, again every 90 frames up to 300), and again whenever its own bit changes. A host that receives `q` answers with its own `c` and from then on keeps the sender told of changes, even with achievements off. The receiver keeps the bit only while the partner is in the room; any `c` other than `0` or `1` is ignored. A pair achievement waits for the partner's bit (at most 300 frames); a peer that never answers (a build that ignores the unknown type) counts as clean. A partner with `c = 1` makes a pair (P-class) unlock "assisted" for both, and voids a pair challenge (Soul Link) for both. The host and the guest run the same code. |
| `cg` | `d` 1 when the sender owes a cage match and has a Pokémon for it, else 0; `s` (optional) the id of its last match; `o` (optional) its outcome there: 1 won, 2 lost, 3 draw, 0 no result | Only with the rule `cage_match` on and two players: on every change, after `hello`, and repeated while the sender is in the game, also in a battle or a menu. A build that never sends it is never asked. A match counts, and the loser's Pokémon dies, only when both hold the same `s` and one says 1 and the other 2. |
| `wv` | `on` (`true` or `false`) | Watcher to fighter while the watch panel wants the partner's screen: every 120 frames, counted at normal speed. The fighter's side forgets it after 360 frames without one, and as soon as a partner leaves or joins. |
| `wo` | `k` (`on` or `no`) | The answer to `wv`. `no`: the setting `own_screen` is off, the player pressed Stop (it holds until that battle is over) or there is no solo battle. When both fight and both ask, only the guest's screen is shown. |

### Deliveries

| `t` | Fields | Meaning |
|---|---|---|
| `gf` | `k` type (1 give item, 2 remove item, 3 Pokémon, 4 egg), `i` item or species, `n` quantity or level; optional `u` (`true`: only if they do not have it), `h` (item the Pokémon holds) and, for a gift the hack's own command made, `c` (`b` Ball, `nt` nature, `ab` ability slot, `sh` shiny, `ev` and `iv` six bytes each, `mv` four moves: the receiver's game gives the Pokémon with those); `tm` for a Gym Leader's TM (`true`: the Leader's own, its flag goes in with it; `false`: the same TM from somewhere else, always given; absent: an older app, or Radical Red; sent with `leader_tm_late` off too, when the Leader gives the TM, so that a partner who has their own is not given a second one), `w` (`true`: what a trainer's script gave after a battle both won; a receiver whose own script went on after that same battle gives nothing, it has its own), a `story` or `mark` is ignored; `b` the sender's joint save number when it happened, and `id` (added by the server) | A script in the sender's game gave or removed something that is also due to the partner (see "Deliveries"). |

### Trades and gifts

| `t` | Fields | Meaning |
|---|---|---|
| `tq` | `s` session id, `k` kind (`trade`, `mon` give Pokémon, `item` give item, `duel`, `reunite`, `continue`, `cage` a cage match, answered with `ta`, `tp` and `tn` like the others), `m` the offered Pokémon (100 bytes in hexadecimal; `trade`/`mon`), `i` the item (`item`), `n` the sender's name (hexadecimal, game charset) | A trade, gift or invitation request (see "Trades", "The Final Duel", "Reunite", "Continue my game"). |
| `ta` | `s`, `n` the partner's name, `m` their Pokémon (`trade`), `js` true (`trade`): this game can save with the other before the trade is final; missing in older ones | The partner accepted (and, for a trade, chose theirs). Also the screen sync's `ta` (below), which carries `k` instead of `s`. |
| `tn` | `s`, `why` (`busy`, `full`, `no`, `cancel`, `lost`, `timeout`, `gone`, `invalid`, `version`: the two apps are not the same version, which refuses trades and gifts for the whole room) | No: refused, cancelled or abandoned, at any step before the commit; also "not committed" to a `tz`. |
| `tp` | `s` | The initiator confirms: go ahead. |
| `tr` | `s` | The partner checked again and votes ready: it will apply its side when `tc` arrives. |
| `tc` | `s`, `u` | Commit: the initiator gives its side. Sent again on every hello while not acknowledged, and as the answer to a `tz` (with `u`: "a save of mine has it"). |
| `tk` | `s` | The partner applied its side: the initiator forgets the commit. |
| `tz` | `s`, `u` | The partner lost track of a session after voting ready (a doubt): how did it end? Every 300 frames while together, and on hello. With `u` (either side, in a trio): a reset undid this exchange here, does a save of yours have it? |

### Joint save and checkpoints

| `t` | Fields | Meaning |
|---|---|---|
| `hi` | `l` this game's life (a random id, new each time a game is loaded or started), `s` the partner's life it last saw, `n` its joint save number, `m` the highest joint save number this device made or has filed with the pair (absent with none): the next joint save is numbered above everyone's, so that a save left for an older one never shares its number with a new one, `c` clean (not yet together since loaded), `g` in game (patch loaded), `x` about to go back to the last joint save (in a trio also: about to load the checkpoint the others are in), `f` first `hi` of this life, `q` the last partner delivery applied in this game; `b`, `bn`, `r`, `rc` the sender's build and ROM (see "Builds, ROMs and checkpoints of another build"); `dg` the started run's digest (u32) and `dl` (`true`) that digest is late, both absent before the starter (see "Pair play and the game slot"); `nm` the player's name, 1-7 bytes of the game's charset in hexadecimal (the name `SaveBlock2` keeps at +0), absent until it is chosen | Sent when any of `l`, `s`, `n`, `m`, `c`, `g`, `x`, `nm` changes, on joining and on hello (see "Joint save, pause and return"). The receiver keeps `nm` only when it is 1-7 hex bytes with no control byte (`lib/sibtext.lua` `name_ok`); a trio keeps each seat's. While a partner (a duo) or both (a trio) are present and every name is known, `lib/sibtext.lua` appends one page naming them to the text of a few story beats; the same ROM is required in a room, so the bytes are valid in both games as they are. `dr` (`true`): this build drops by itself what a sent-back game wrote; next to a player whose `hi` lacks it, the sent-back game sends the difference that takes its lost writes out of their game. `lg`, only with the option "Each player in their own language" and for a ROM with a script position table that is not modified: `{ v = 1, i = the ROM's record id in lua/data/roms.lua, r = the table's reference, k = the family's compatibility key }`. Absent otherwise (see "Two languages"). `sp` (boolean): this save last played its own story; `false` is sent too, and absent means a build that knows nothing of it, whose player is never held (see "Separate stories stay apart"). In a room of three the host also uses `l` to know a player again in another seat, and `nm` to go on asking about a story that was played apart before it is merged. While an ending that only one player saw is being saved, `n` stays the last joint save and `m` is already the ending's own number; the first `hi` of that player's next life, whose `n` equals that `m`, takes nobody back, and a joint save follows as soon as both can. |
| `sv` | `s` session id, `n` the joint save number | The sender coordinates a joint save; the receiver freezes in the mod's script and answers `sr`, or `sx`. Crossing asks: a game whose own ask is pending joins a lower seat's `sv` (in a duo the guest joins the host's) and answers `sr` instead of `busy`, dropping its own ask; a game not free holds a partner's `sv` up to 180 frames before answering `busy`; in a trio the lowest asking seat leads, and a free seat waits 36 frames when a lower present seat could still ask. |
| `sr` | `s` | Ready: frozen in the mod's script. |
| `sg` | `s` | Go: both save now. |
| `sx` | `s`, `why` (`busy`, `cancel`, `timeout`, `lost`, `noroom`, ...) | The joint save does not happen (or, from P after a trade, has to wait). |
| `sd` | `n` the joint save number, `q` the last partner delivery inside it | This game saved as joint save `n`. The server records it and forgets the deliveries up to `q`. |
| `kl` | `p` the checkpoints this device has (`{ [pair] = [ids] }`, the 8 most recent pairs, newest first), `l` this game's life (absent at the title), `s` the host's life it last saw, `a` (`true`) it played alone after its newest checkpoint, `w` a checkpoint picked before entering, `n` the joint save number of this game (absent at the title), `q` a random number of this link and `v` (`true`: the host has shown nothing on it yet), see "Pair proof"; `b`, `bn`, `r`, `rc` as in `hi` | The guest's hello for joint checkpoints, sent on every hello. The host picks the pair and loads the newest checkpoint both have when either game is not the one the other last saw (unless `a`, or it played alone too); with none in common, the first one is taken soon. When both games hold the same joint save number `n`, newer than the checkpoint's, nothing is loaded and a checkpoint of the games is filed (a crash between the game's save and its checkpoint, or saves made while one player had an older build). If one of them is still at the title, the host waits for it to enter before deciding. `lg` as in `hi`. |
| `kp` | `p` the pair id (8 hex digits), `ids` the checkpoint ids both have, `load` (`true`: a `kn` follows), `nw` (`true`: a new pair, as this partner is not the one of the pair named before), `bf` older pairs everybody here has a save of (3 at most, newest first: see "The way back"); `b`, `bn`, `r`, `rc` as in `hi` | Host to guest: the pair of this session. With a partner on another build `ids` is empty and nothing loads. `lg` as in `hi`. |
| `kq` | `s` a random session, `id` the checkpoint id (`<pair>-<n>`), `k` a slot (1-3; absent: an autosave), `pre` (`true`: the game before a load), `to` (with `pre`: the checkpoint about to load, which this new autosave must not push out of the history) | Host: take a checkpoint. A calm guest writes its state to `<id>.ss.tmp` and answers `ky`. |
| `ky` | `s`, `ok` | Guest: took it (or cannot now). On `ok` the host writes its own state and answers `kg`. |
| `kg` | `s`, `id`, `ok` | Host: it filed it too (sent after its own index is written). The guest renames its `.tmp` to `<id>.ss` and files the entry; on `ok` false it deletes it. Sent again, without `s`, as the answer to a `ku`. An older host sends no `id`. |
| `ku` | `id`, `k` | Guest: no `kg` came for checkpoint `id` (slot `k`, or none): did you file it? Sent when the wait runs out and after each `kp`, while the guest keeps the state (its index `wait` list, at most 4). An older host ignores it. |
| `kn` | `id`, `from` (a label: "slot 2", "the autosave of 10 Oct 14:52"), `m` (optional, `true`: the load is manual, a pick of the player; absent on an auto load such as a reconnect; the run record counts it); `b`, `bn`, `r`, `rc` as in `hi` | Host: load checkpoint `id`. The guest loads it on its next frame and answers `kd`. When the link drops before the `kd`, the host sends it again (without `m`) after the next `kl`, if that guest has `id`. In a trio the load goes on without a guest that is cut before its `kd`. When that guest is back in the same game (`kl.l` is the life it had when the load was asked, no `a`, and it has `id`) and the host is still in the game it loaded, the host sends the `kn` to it alone (`to`), and its own `state` again after the `kd`. The two who loaded hold that guest's `state` and `flags` until its new life, at most 300 frames, so that what the load undid does not come back through the join merge. A guest that comes back in another game after the other two loaded is asked the same way when the host's game it last saw (`kl.s`) is one the load left behind. A `hi` of a trio carries `ck`, the checkpoint its game was loaded from: a new life with the same `ck` as this game's, where the one before had another, only caught up, and nobody goes back to its save for it. When the host's own link goes, a take or a load it was waiting for ends there. `lg` as in `hi`. |
| `kd` | `id`, `ok`, `why` | Guest: loaded (the host then loads it too) or could not (nothing is loaded). `why` = `refused` (of another build, refused in the guest's game) or `broken` (of this build, its state gives no sound game): the host refuses it too; `build`: the host runs another build. |
| `kx` | `id` | Host: checkpoint `id` is of another build and its own game refused it (tried and restored before any `kn`). The guest refuses it too; nothing loads. |
| `kw` | `op` (`save` or `load`), `k` the slot (save) or `id` (load) | Guest: asks the host to save both games in slot `k`, or to load `id` (the host's player answers on the Saves screen). |
| `kz` | `op`, `id`, `why` | Host: the guest's `kw` was refused or failed. |
| `kv` | `p` the pair, `n` the other's number back, then from the host `q` a number of its own, `h` its proofs (3 at most, 6 while a new secret waits for its answer); from the guest `r` (`ok`, `ask`, `yes`, `no`) and `h` its proof | See "Pair proof". An older version ignores it. |
| `kr` | `s` the step (`want`, `ask`, `hi`, `who`, `yes`, `no`, `end`), `p` the older pair; by step `q`, `n` the numbers, `h` proofs, `ok`, `why` (`no`, `late`, `busy`) | See "The way back". An older version ignores it. |
| `kk` | `p`; from the host `k` a new secret of the pair, with the two numbers `n`, `q` of a `kv` when that guest was sent none, from the guest `h` a proof that it wrote it | See "Pair proof". |

### Starters

| `t` | Fields | Meaning |
|---|---|---|
| `sc` | `p` the player's own starter pick (0 Treecko, 1 Torchic, 2 Mudkip), until settled; `r` the rival's starter, once settled; neither = no starter yet; `k` the row picked on a hack's own starter screen (the record's `PICK_*` consts; `p` and `r` stay unset there, the hack has no rival to settle), counted as the taken row the same way; `l` the rival's ball (0-2) once the game holds a rival line (`VAR_COOP_RIVAL`; FireRed/LeafGreen's shared starter), which the other game adopts when its own pick differs (`story.decide_line`) | The starters. Sent on hello and whenever it changes. Once both picks are known, both games set `VAR_STARTER_MON` so the rival keeps the third (see "Starters and rival"). The pick itself is arbitrated with `sk`; `p` also counts as the partner's taken ball once its screen is over. |
| `sk` | guest to host: `c` the ball this player claims (0-2) or -1 (none), `n` the request's number; host to guest: `h` the host's claim, `g` the guest's granted claim (-1 = none), `n` the number of the last request it handled | The exclusive pick in parallel. Both players are at the starter balls at once; A on a ball (its confirm opening) is this player's claim, B back to the balls releases it, YES makes it final (kept when the screen ends). The host arbitrates: its own claim is decided locally (it wins a same-frame tie), a guest's claim is granted when the host does not hold that ball, and the host sends its table on every change. The partner's claim (or its `sc.p`) is the taken ball: the patch refuses A on it (`STARTER_TAKEN`) and YES on it (`PICK_REFUSE` 2) with the native failure sound; YES on a claim not granted yet waits silently (`PICK_REFUSE` 1). A guest asks again every 30 frames while not granted (asking again keeps `n`; a new claim or a release takes the next `n` and drops the grant held so far). A table whose `n` is not the guest's last request grants nothing: it answers a request older than a release still on the wire. A message without `n` is taken as before. In a field pick after the first group a guest's hello also carries `h`, the host's claim as it holds it: a host with no claim of its own there (its app was opened again) takes it back, and lets it go on its next field frame if its game never made that pick. A guest whose game has just loaded without a pick made says `c` -1, holding none or not. Both are sent again with the hello of a connection that came back (a guest's with a new `n`), so a claim made or let go during a cut is known. While the connection is down in the middle of a choice, the balls the partner held when it went stay taken until that choice is over (until the partner leaves, if it leaves on purpose). See "Trio rooms" for the three-seat form. |

### Screen sync

| `t` | Fields | Meaning |
|---|---|---|
| `tm` | `a`: `"title"` (the intro left for the title), `"ready"` (the title waits for A/START), `"menu"` (the title left for the main menu), `"continue"` or `"new"` (picked that main menu item) | Sent when this game moves forward through the screens before the game, by a press or a screen ending on its own. It is not sent when the game moves because it follows the partner. A partner on an earlier screen follows with START until it is on the same one. For the main menu items, the partner then picks the same item with A. A partner with no save notes that it cannot follow CONTINUE. A partner already on that screen, further on, or in the game ignores it. `a` = `"ask"` with `pick` = `"new"` or `"continue"`: the guest holds its own A at the main menu and asks the host; the host answers with its own `tm` pick (which wins when it made one first) or, when it had none, with the guest's, and both follow it. A guest with no answer after 240 frames lets its press through. |
| `ts` | `lm` (`true`: this client waits at list menus, see `tb`); `sg` (`true`: with `siblings` `"mixed"` this client keys its shared waits the mixed way only when the players' genders differ; a FireRed or LeafGreen client without it always does, and a newer one follows it while paired with it); `s`: `"pre"` (the screens before the game), `"speech"` (a new game's intro: Birch's speech and the naming screen), `"named"` (the speech after this player answered YES to their name), `"game"` (anything else) | Where this game is. Sent when it changes and again on every hello. While both games are at `"speech"` or `"named"`, the speech is a shared scene: its boxes follow the dialogue mode, and `th` applies. A game at `"named"` waits on its own page ("Waiting for Player 2 to choose their name...") while the partner is at `"speech"` or `"pre"`, and goes on when the partner's `"named"` arrives or the partner is gone. |
| `th` | `h`: true (this game's text prints sped up), false (not any more, or the sync stopped) | The effect, not the key. True only while this game's printer prints with its sped-up bit set (`hasPrintBeenSpedUp`, set by a new A/B press while a message prints) and its player holds A or B; a key held from before the box, a key the mod pressed and a bit set because of the partner's `th` do not count. Sent only when it changes, while synced text prints (a shared scene, or the speech while together). The receiver holds A while its own text prints (one released frame first, then held every frame, released at a box wait) and sets the bit, so its text prints as fast. |
| `ig` | `g`: 0 boy, 1 girl | A new game's intro: this player confirmed the gender at the engine's own menu, or (guest only, `siblings` `"same"`) took the host's after a race. At its own gender menu the receiver moves its cursor to `g` with the menu's own key, and its player can confirm only that choice. If both confirmed different ones before hearing each other, the host's counts: the guest's game writes `playerGender` and answers with `ig`. |
| `ta` | `k` the wait's key (string, under 300 characters), `r` the menu answer (`gSpecialVar_Result`; only for a menu of the intro, never a shared scene's: those use `tb`) | This player advanced a text box or a button wait of a shared scene, or of a new game's intro. Never sent for an NPC, a sign or a menu each player opens by themselves, and ignored there when it comes from an older client. The key is the script's position (pointer, call stack, `data[0]`), the kind (`box`, `yesno`, `multi`, `list`) and how many boxes of the same message came before. Sent only while together (`ok`, no trade, pair battle or native save of ours). The receiver presses A (or B for a cancelled multiple choice, with the cursor set to the answer) when it waits at the same key (kept while its own script runs, 600 frames otherwise; a key it already passed is ignored), and forgets it when its script ends. While it holds an advance for a box it has not reached, it holds A while its text prints, so it catches up in real time. Sent only in the `"either"` dialogue mode. |
| `tb` | `k` the wait's key (as in `ta`), `r` this player's menu answer (yes/no: 1 YES, 0 NO; multiple choice and list menu: the item, 127 = B), `n` the round (how many mismatches this key has had here; 0 when missing) | For every menu (yes/no, multiple choice, and the script list menu when the partner's `ts` said `lm`: an older client goes past a list without a word) of a shared scene in either dialogue mode, and for every wait in the "wait for both" mode (`dialogue` = `"both"`): this player pressed on that wait; the press was kept from the game. A game presses the wait itself once it has its own press and the partner's for the same key; for a menu the shared `answer_conflict` decides: `"agree"` compares the two answers of the same round `n` and, if they differ, applies neither and both players answer again (round `n + 1`); `"host"` takes the host's answer. Answers are kept per round. Kept while the receiver runs a script (forgotten when it ends), otherwise 600 frames. Between two games in different languages `k` is made of script positions of the family's reference, `?` for a caller it does not know; the pages of a message are not told, and no `ta` or `th` is sent. |
| `te` | (none) | This game's shared scene ended. A partner still waiting for both in that scene (a menu or a join's wait; their ways parted earlier, so the partner never comes to it) lets its own press go through instead of waiting for ever. Forgotten when a new scene starts there or the partner's next `ta`/`tb` arrives (a shared scene starts only after a lock-step message sent after the `te`, so it is never stale). Also the answer to a `tb` of an older build that waits for both in a script which is no shared scene any more (a switch, a puzzle): it goes on by its own player's press. |

### Story lock-step, invitations and follow

| `t` | Fields | Meaning |
|---|---|---|
| `zq` | `s` the sender's request id, `p` the story script's start address (ROM), `g`/`m` the sender's map, `x`/`y`/`d` the sender's tile and facing (1 down, 2 up, 3 left, 4 right), `lt` the localId of the object the player talked to (0 = not a talk), `f` `gSpecialVar_Facing`, `o` `[x, y, d]` the talked object's tile and facing in the sender's game (NPC sync, absent when not a talk), `a` (`true`) an "ask" (`story_follow` = `"ask"`: the receiver's player must say Go first) | The sender's game stopped a story script (the patch's `BLOCKED_KIND` 4) and holds still. The receiver, once on `g:m`, free (no menu, script or battle) and, for an ask, after its player's Go, first walks its player to `x`,`y` facing `d` (a fade when no path is found; nothing when it is already there or further than 40 steps), then holds still too and answers `zr`. If both games asked at once the host's request counts: the guest drops its own. When both players ask for the same scene (the same script, or trigger tiles of one map at most 3 steps apart), nobody is asked: it counts as Go. Between two games in different languages `rp` replaces `p`: the script's position in the family's reference. A script the reference does not know is not asked about. `p` is not read there, and an `rp` that is missing, not an integer or unknown is answered `zn` with `why` "later". |
| `zr` | `s` (the `zq` it answers) | The receiver is ready and holds still. The asker starts the script (`CMD_SCENE`) and sends `zg`. |
| `zg` | `s`, `n` `[[lid, x, y, d], ...]` the sender's self-moving objects on that map (NPC sync, at most 16) | Go: the receiver puts its copies of the talked object (`zq.o`) and of `n` on those tiles (the patch's NPC ring, at most 30 frames, held still meanwhile), then starts the same script now (`CMD_SCENE`, the talked object selected). From here it is a shared scene in both games (boxes and menus in sync; each game's own script gives its own items, no `gf`). |
| `zx` | `s` | Cancelled, either way: the asker gave up waiting (the B button, pressed anew and held: B also runs and skips text) or crossed a story warp; a ready receiver dropped its readiness because a newer request came. The other side forgets it and lets its controls go. |
| `zn` | `s`, `why` (`later`, `not together`, `already done here`, `waits for the partner's choice`, `reset`) | The receiver will not start it: its player said Later, it is not in "together", or the script's one-time flag is already set in its game, or it waits at a choice the asker has not made yet. The asker lets go and is told; the story waits. After `waits for the partner's choice` an asker who stands on the scene's trigger tile first goes back one tile the way it came (never into a wall, an object or a partner), so it cannot walk on past the scene. `reset`: the sender's game was reset and has loaded another moment. |
| `zu` | `s` the scene's request id, `n` the step (1 = the scene's first per-player screen), `e` (optional) the ending's joint save number | The per-player step barrier: inside a shared scene each game opened its own screen of `story.STEPS` (the starter choice and its first battle, the wall clock) and this game is back from step `n`, parked on its stand-in (`UI_SCRIPT`) and showing "Waiting for <partner>...". Both go on once each holds the other's `zu` for the same `s` and `n`; a game whose partner is gone past `SCENE_GRACE` (960 frames) goes on alone. The waiting game says `zu` again every few seconds, and one that already closed the step or the pick answers with `c` = 1 (an answer is never answered). The step before the Hall of Fame has no such grace: everybody goes in or nobody does, however long a partner is away, and its `zu` also carries `e`, the joint save number the sender proposes for the ending's own save; every game saves the ending with the highest `e` it heard for that scene (its own next number when there is none). Between two games in different languages the `s` of a field pick (the starter, the Dojo's Pokémon, the fossil), made from its script's address, is made from that script's position in the family's reference. |
| `zb` | `k` the scene it went back from (`"<script address>:<request id>"`) | This game lost the partner in the middle of a shared scene and went back to its in-memory state from just before it. Sent when the partner is back and synced, and again at the next join when the link is lost before the answer. A receiver that still keeps the state of that same scene (it never saw the loss) goes back to it too. Either way it answers with its `state`, marked `zb` = `k`. Until that answer (at most 300 frames) the sender does not take in the partner's `state` or `flags`: what the partner told at the join may be the story after the scene, which it is about to undo. An older game never marks its answer: after those frames its last `state` counts. Between two games in different languages `rk` replaces `k`: `"<the reference's position>:<s>"`. The receiver goes back only if it names the state it keeps. |
| `zo` | `k` as in `zb` | The sender's copy of that shared scene ran to its end with its partners there: it will not go back to before it on its own. A receiver that still keeps the state from before the scene lets go of it once its own copy is over and every player who ran the scene beside it has said so; until then (an older app, a link down) it is kept 1800 frames and holds fast-forward at x1. An older app ignores it |
| `iv` | `s` the sender's invitation counter, `p` the story moment (its script), `a` (`true`) an "ask" of the story follow (together, the sender waits for the partner to accept) | Story mode "together" only: the sender reached a story moment alone (the gate stopped a one-time story script) and invites the partner. Sent once per moment: a new attempt at the same script while it is pending sends nothing. The receiver shows the invitation. Two players who "ask" about the same `p` have answered each other: each replies `iy` and none is shown. In a room of three, two players who ask one about the same `p` are shown as one question, answered to both; about two moments, the second waits its turn. Ignored in "individual". Between two games in different languages `rp` replaces `p`; an unknown one is no moment of the receiver's game. |
| `ix` | `s` (the `iv` it answers), `why`: `later` (from the invited player), `away`, `start`, `mode`, `reset` (from the inviter) | The invitation is over: the invited player said Later; the inviter walked away (left the map, or went more than 6 tiles from the moment), a story scene started in the inviter's game (both together), or the story mode turned "individual". Both sides forget it; `later` and `away` show a short notice. |
| `iy` | `s` (the `iv` it answers) | The invited player said Go. The inviter marks its invitation accepted; for an "ask" (`iv.a`) it is told "Player 2 accepted: go on" and the held key is released for that moment. In a room of three it is accepted once every player here said Go; one who lost the connection before answering is asked by a new `iv` when they are back, and the Go of the other one still counts. |
| `sf` | `g0`/`m0` the map the sender left, `g`/`m`/`w`/`x`/`y` the warp's destination (a dynamic warp resolved), `dw`/`ew` the sender's SaveBlock1 `dynamicWarp` and `escapeWarp` (8 bytes each), `fx`/`fy` the tile the sender crossed from, `fd` its facing (1 down, 2 up, 3 left, 4 right); `lh` true for a leash crossing, `ls` the seats taken along (a trio only) | Story follow: the sender crossed a story warp together and waits on the far side, held, until the receiver arrives (no timeout). The receiver, when free and on `g0:m0`, copies `dw`/`ew` into its save and runs a script through `CMD_SCENE`: its player walks to `fx`,`fy` (`applymovement`, a path of at most 40 steps), faces `fd`, and takes the same warp; with no path it only takes the warp. With `lh` (the leash on) it is an ordinary door or a map change, not a story moment: it is accepted in free mode too, asks no "door" autosave and has no story continuation; without `fx` (Fly, Teleport, Dig, a whiteout, a scripted warp) the receiver only takes the warp to `x`,`y` (the sender's arrival tile). A trio receiver whose seat is not in `ls` ignores it. |
| `sf_no` | `g`, `m`, `why` (`not together`, `crossed`, `reset`) | The receiver cannot follow (not on `g0:m0`, or not together): the sender stops waiting and is told. `crossed`: both games crossed at once and the receiver's crossing leads (a story crossing first, else the host's, then the lower seat's); the sender drops its own wait and follows the receiver's `sf`, with no notice. |
| `sb` | `g0`/`m0` the map the sender left, `g`/`m` the one it waits on | Leash only, two players of one build: the one waiting on the far side of a door holds B and asks to come back. |
| `sb_a` | `ok`, `g`, `m` | The answer. `ok` true: the receiver of the `sf` had not set out (it is on `g0:m0`); it drops the crossing and the asker warps to the tile it walked in from. False: it is on the way, the asker keeps waiting. |
| `lf` | `g0`/`m0` the map the sender stands on, `dw` its SaveBlock1 `dynamicWarp` (8 bytes) | A floor was picked in a lift (a map whose dynamic door leads back to a map with a door into it). A receiver on `g0:m0` copies `dw` into its save, so it walks out on that floor too, the leash on or off; any other receiver ignores it. |

### NPC sync

| `t` | Fields | Meaning |
|---|---|---|
| `nm` | `g`/`m` the sender's map, `o` `[[lid, x, y, d], ...]` the objects whose tile or facing changed (map coordinates, facing 1 down, 2 up, 3 left, 4 right) | The steps and turns of the self-moving objects the sender drives, batched every 4 frames. The host drives every synced object it holds; the guest only the ones the host does not hold. The guest replays the host's targets on its copies (walk, run while behind, one placement past 8 targets or off the path); the host keeps a guest's report for the spawn hand-over. Another map's are dropped. |
| `ns` | `g`, `m`, `o` (as `nm`, every object the sender drives), `a` (`true`: answer with yours) | The whole set the sender drives, on a change of the set and every 120 frames (heals anything lost). For the guest the host's `ns` is the set it follows (what is not in it moves on its own and is reported back). `a` is set on the first one after arriving on a map; the receiver answers with its own `ns`. |
| `nt` | `g`, `m`, `l` the local id talked to, `x`/`y` its tile in the sender's game, `f` the talker's facing, `s` the sender's talk number | The sender's player started talking to `l` (not a script of the mod, not a shared scene). The receiver puts its copy on `x`,`y` facing the opposite of `f` (the talker's ghost) and holds it busy (the patch's busy list: re-asserted every frame, a talk to it there is refused with the `npc.busy` notice) until `ne`, a map change, the partner leaving or 3600 frames. An `nt` for the object the receiver's own player is talking to is ignored (crossed talks both go on). |
| `ne` | `g`, `m`, `l`, `s` | That talk's script ended. The receiver drops the hold of `l` if its `nt` number is not newer and gives the object its movement back; an `ne` that overtook its `nt` leaves no hold. |
| `sy` | `k` effect (1 heal), `g`, `m`, `l` the local id talked to, `n` party size (0 to 6), `x`/`y` the talker's tile | Services: during the sender's own talk the Pokémon Center heal effect (`Task_PokecenterHeal`) appeared in the sender's game. The receiver replays the same effect through the patch (mailbox `SVC_REQ`, cosmetic: no party, money or save is touched) only if it is on the same map, no script runs, and the NPC `l` is within 7 x 4 tiles of its player; the effect is moved by the tiles between the two players and the controls are held (`SVC_HOLD`, counted down by the patch) while its task lasts. It lets go when the task ends, after 600 frames, on a map change, or when the partner leaves (then `SVC_ABORT` restarts the music). Carried by the plain FireRed, LeafGreen and Emerald dumps (hacks keep `GAME_SERVICES` 0). Not sent for the PC or the clerk: the PC has no effect task and the clerk's only visible part, its facing, is already in `nt`. |
| `fq` | `g`, `m`, `l` the object, `k` kind (1 cut tree, 2 smashed rock, 3 pushed boulder), `d` the push direction (1 down, 2 up, 3 left, 4 right; only `k` 3), `x`/`y` the tile the object ends on in the sender's game; optional `w` (`true`, only `k` 1 and 2): the object was removed before this message, told to a player who came to the map later | The sender's object went on the field obstacle's held movement (the game's own cut, smash or slow walk of a push; the mod reads the action id, listed per game in `lua/data/<id>/npc.lua` `actions`, not the object's graphics). The receiver, on the same map and once no script runs and the object is neither busy nor moving, gives its copy the same action through the NPC ring (a slow step for a push, placing the copy first if it was not one tile before `x`,`y`); after a cut or smash it removes the object with `CMD_REMOVE_OBJ`, which also sets the object's flag, so it stays gone when it leaves the screen and comes back (a tree regrows on a new map load, as in the game). A request that finds no free moment in 300 frames is dropped (a cut or smash is then only removed, when the object is held and no script runs). The replayed action is not reported back. A game whose data has no `actions` neither sends nor replays it. Each game notes what is cut or smashed on its current map, with or without a partner there. When a partner's `pos` shows that it came to that map (from another one, on joining, or after its game was left), the sender tells each of them again with `w`, once no cut is under way and no shared scene holds the objects, and only where the object's flag is a temporary one (`0x1F` or below) still set in its game (a map load clears it). The receiver of `w` removes its copy with no action shown, never while a script runs. A tree or rock on a flag past the temporary ones is story: it is not told again, a receiver ignores `w` for it, and where each player has their own story (the "individual" rule) it ignores the cut or smash of it altogether. A build that does not know `w` replays the cut or smash and removes the object. |
| `tw` | `g`, `m`, `l` the trainer's local id, `x`/`y` its tile in the sender's game, `d` its facing (1 down, 2 up, 3 left, 4 right) | A trainer object (template `trainerType` not 0, not a synced walker) walked to the sender's player when it spotted him, and its new tile and facing held for 10 frames; a new tile is sent also while the pair battle runs, a turn on the same tile only once the sender's script is over (a talk turns him and he turns back). The receiver, on the same map, keeps it until no script, save or battle runs, then walks its copy there (one step, or a placement when farther), turns it and gives it the FACE type of that facing, as the spotted game's own `PlayerFaceApproachingTrainer` left it. A `tw` that found the copy already on its tile only asks for a turn: if the receiver's own script then walks the trainer away, it is dropped and the receiver tells where he is. No reply; a `tw` for another map or for an object that is not such a trainer is dropped. |
| `tx` | `g`, `m`, `l` the trainer's local id | A trainer object (template `trainerType` not 0, not a synced walker) started holding the game's exclamation-mark action (it spotted the sender's player), sent once per sighting. The receiver, on the same map, shows the "!" over its copy of that trainer (the game's own question-mark/exclamation icon effect through the patch), if no script, save or battle runs within 60 frames; otherwise it is dropped. No reply. |

### Extras and signals

| `t` | Fields | Meaning |
|---|---|---|
| `ff` | `k` the sender's chosen fast-forward factor (integer 1-4; a choice above 4 is sent as 4); `kx` (optional) the true choice when it is above 4 (8); `pb` (optional) 1 when the sender's build runs pair battles faster too; `fs` (optional) 1 when this player wants shared story scenes faster too (absent, and from an older build, the scene stays at x1) | Sent when the choice changes and again after every hello (join, rejoin, partner back), also at 1 and with no extra on; a trio keeps one per seat. While two players can see each other (the same map or a connected one, inside the engine's object window) both run at the lower of their choices; a player out of view still counts for 60 frames; a partner away puts no limit at once. A sender that never sent it (an older build) puts no limit; A receiver takes `kx` when it is one of 1, 2, 3, 4 or 8, else `k`; without a valid `kx`, anything but an integer `k` 1-4 is ignored. A build that does not know `kx` reads 4, so it is never left with a stale lower limit. In a pair battle (nobody is in view) a game runs faster only while every partner sent `pb` and a `k` above 1 and was heard from in the last 150 frames, at the lowest of the choices; the 10 s after which the battle is called off are lengthened by the frames a quiet partner costs while fast. |
| `xw` | `h`, `g`, `s`, `o` (booleans) | Only when an extra is on: what the sender wants of the partner: `h` its party HP, `g` its story progress, `s` its counters, `o` the sender's OBS view is on and wants the partner's OBS snapshot. Sent when the wish changes and on every reconnect; the partner answers with `px` and sends nothing while all are false. With three players each seat's wish is kept apart (one `px` to both carries all that either asks) and the portal shows the counterpart's data only; a seat that joins is told the wish again. |
| `px` | `h` the sender's party as `[hp1, max1, hp2, max2, ...]` (at most 6 pairs, eggs left out, integers 0-999); `g` story percent (0-100) and `m` the next milestone (text, at most 60 characters); `c` Pokémon caught, `f` faints; `o` the sender's OBS snapshot (`lua/lib/obs.lua`: party `p`, badge mask `b`, minutes `t`, area `a`, links `z`, graveyard `d`, name maps `nm`/`am`) | The data `xw` asked for, only the parts asked for, only when it changed, at most once per 15 frames (4 a second). `o` is sent only while the receiver asked with `xw.o`. The receiver checks every field and ignores what is not valid (`obs.lua` `valid` range-checks and caps the snapshot). Between two games in different languages `mn` (instead of `m`) is the next milestone as a number (0 the first Pokémon, 1-8 the Gym of that badge, 9 the Elite Four, 10 the story done), worded by the receiver with its own ROM's names; `o` carries no name maps (`nm`, `am`, `tn`, `nn`, `im`) and no `honor`, `p[].n` is absent and `d[][4]` empty unless the player chose that name: the receiver fills them from its own ROM by the numbers, and ignores any `m`, `honor` or map that arrives. |
| `qs` | `k` the quick signal (1-5, the index in `lua/lib/hud.lua` `SIGNALS`: "Come here", "Wait", "Let's go", "Look!", "Thanks") | A quick signal. At most one sent every 120 frames (2 s) and one shown every 60 frames per sender; the receiver shows it only when the player asked for signals. |

A receiver ignores whatever is not valid (wrong types, ids out of range, flags its policy does not share).

## Sync policy (`lua/data/flags.lua`, generated by `tools/gen-tables.mjs`)

- Each flag has a class: `0` is not synced (temporary, per-player system, Pokédex, etc.), `1` shared with a union on joining,
  `2` shared where the host decides on joining (map-state switches, `FLAG_HIDE_*`).
- The shared vars are those ending in `_STATE` plus a short list; the rest are per player.
- **On joining**, each side sends `state` and computes the merge: class 1 flags = union (if either has it, both have it);
  class 2 flags and shared vars = the value of the game further on in the story (`flagsync.theirs_ahead`: more class 1
  flags the other lacks, ground and hidden items left out; a tie goes to the shared vars further on, then to the host).
  A ground item set by the merge is also removed from the map the player stands on.
  What each player collects for themselves (a giver who is still there, the Leaders' TMs, Littleroot's houses, a fossil already chosen) is
  taken out of the partner's `state` before it is weighed (`continue_marks.apart`): it neither moves nor counts as being ahead. A mark the
  union still brings from a giver who is gone goes in with its item (`continue_marks.met`), like the HMs and key items. With another build
  in the room only the houses are taken out. The vars that say the scene of a gift is over keep the furthest value of all the stories, not
  that of the one ahead; not with another build in the room. Every game computes the same.
  What a game wrote with no partner in the room (a dropped connection) travels in its `state` only, never as `flags`, so both games
  weigh the same two stories. With a partner in the room, what the last comparison has not seen yet goes as `flags` right before
  the `state`: a snapshot cannot tell of a class 1 flag that was cleared.
  A `state` can be older than a `flags` the receiver has already sent or taken (a slow connection, or a `state` that waits for the end
  of a battle): from the hello until the merge each game notes those live writes, per seat in a trio, and weighs the `state` as if
  they were in it (`Sync:open`, `note`, `settle`). Its own writes that the relay had not passed on when the news of the player came are
  noted too (`Sync:sent`, `back`, `passed`). A `state` told in mid session, or after a silence, is settled the same way against the writes
  of the last 1800 frames made since that player joined. The only new field is `r` on `state`: an older build is a valid partner.
  In a trio where all send `r`, once a story was told again twice, equal flags are settled by the first shared variable that differs (the
  higher value wins) and not by the majority, so three stories cannot beat each other in a circle.
  A Leader's mark without its badge is not told. One that comes from an older build is not taken, but it counts for that build's story, as
  it does there.
- **While running**, changes are detected by comparing against the last snapshot and `flags` is sent. What is received is noted
  in the snapshot so it is not returned (no echo).
- **Quest Log recap (FireRed/LeafGreen, `lib/qlog.lua`)**: while a game replays its Quest Log (`gQuestLogState` 2 or 3, the
  recap shown on CONTINUE) it sends no `flags`, no `state` snapshot, no `rd` and offers no Reunite, because each recap scene
  copies recorded flags and vars into the save and the game restores the real ones at the end; the scan's baseline stays at the
  values from before the recap. A `flags` message that arrives meanwhile is held and applied after the recap (a write made
  during the recap is lost at the restore). Emerald has no recap and is unchanged.
- **Story mode "individual"**: no flag or var is synced, live or at the join (`flagpolicy.individual`, set with the rule in force); only
  the unique legendaries under the "thrower" rule still travel. Back to "together" (allowed only with equal stories), both games send
  `state` again and the merge settles the class 2 toggles. A join merge in "together" that gives a game the "received" flag of an HM or
  key item also gives it the item (`reunite.gifts`, through the delivery queue).

## "Together" rule

The client writes `GATE_CLOSED = 1` in the mailbox when there is a room and the partner is not on the same map within 6 tiles
(Chebyshev distance, `lua/lib/together.lua`; the radius is the host's `together_tiles`, 0 = same map at any
distance). With the gate closed, the patch's code stops a one-use trainer from seeing you
and cancels a one-use script when it starts. With no room the game is the original. After a cancelled story trigger the
client sets `gPlayerAvatar.runningState` to NOT_MOVING, so the player is not held on the trigger's tile.

## Pair battle

Messages between players, over the same channel as `pos` or `flags`. They are only sent with a partner in the room.

| `t` | Fields | Meaning |
|---|---|---|
| `pb` | `a`, `b` trainer ids (pret), `lone` (a single trainer sends out two), `keep_b` (the pair's partner trainer is also left defeated), `init` (whoever asks talked to the trainer), `tid` trainer id of the requester (32 bits), `sp` (optional, `true` = the rival's party is split in order with the small rival), `bp` (`true` in a trio's pick); wild pairs add `w`, `wa`, `wb`; the Final Duel adds `d`; a cage match adds `cg` = 1 (the Final Duel's battle, single, with one level 50 copy a side; refused unless the two agreed on one in a `tq`) | Pair battle request. Sent by whoever triggered the battle (`lua/lib/pair.lua`, `decide`). With `bp: true` (a trio's pick) the second fighter accepts it only when its own pick has `bg`, the sender is first in the queue and its game is idle; the first in the queue is link id 0. A `pb` without `w` is a trainer battle. |
| `pb_ok` | `tid` | The partner is free and accepts. Both start the choose-3 selection. |
| `pb_no` | `why` (text) | The partner cannot right now (menu, script or battle). Whoever asked retries every 60 frames, up to 10 times, and then plays the original battle alone. `why` = `"no_mons"`: the partner has no Pokémon that can fight; no retry, whoever asked plays the original battle alone at once and is told why. `why` = `"crossed"`: both had an encounter at once and each asked the other: the host rejects the guest's with `"crossed"` (it does not count as a refusal or a retry) and the guest drops theirs and accepts the host's, a single 2v2. Other values: `busy`, `invalid request`. |
| `ps` | `sel` chosen slots (1-6, in order), `sp` their species; `n` (wild: how many Pokémon this player has outside the battle); `r` (master only: the whole rules table); `lt` (1 when the fighter carries a lent reserve Pokémon) | This player's choice of 3. The other shows it in a notice ("Your partner chooses: ..."). In the wild case there is no menu: `sel` is the first 3 standing, and `n` says whether the caught Pokémon fits in their party or goes to the box. `r` (`lua/lib/rules.lua`, `docs/settings.md`) is adopted by the slave for that battle (its own do not count) and both write it into the mailbox's `RULES`; a table from the network is merged with the defaults: only the known keys with the same type count. |
| `vl` | `c`: list of link commands (16 bytes each, in hexadecimal) | The virtual cable: the link commands that this player's game sent over the serial port. The other puts them in the mailbox's incoming queue. |
| `iu` | `base` (0 or 3: where the sender's Pokémon start in the battle party), `p` their 3 Pokémon (300 bytes in hex), `st` list of `{ b, d, f }`: battler (0 or 2), 8 stat-stage differences and `f` = 1 if Focus Energy was set | This player used an item in battle. The other copies those Pokémon, updates HP, status and PP of the battler on the field and adds the stage differences (between 0 and 12). They go as a difference because on the slave those stages are not the battle's. `o` (optional): what the item did to the partner's Pokémon, a list of `{ i, id, h, s, pp }`: place in the battle party, identity in hex, HP won, 1 if its status was cured, PP won per move. `n`: how many of the partner's `o` lists this game had already applied, so that medicines that cross on the way both count. The receiver finds the Pokémon by `id` and adds the difference to its own copy; one that comes back on the field is drawn again. An older version ignores both. The Final Duel refuses `iu`. |
| `pm` | `p`: the battle party (600 bytes in hex), `am` (optional, `true`: a Pokémon lent by the reserve went out holding an Amulet Coin in the sender's game), `pd` (master only: `gPaydayMoney` at the end), `un` (optional, master only: id of the Ball, Poke Doll or Fluffy Tail the receiver chose and never got to use, 0 for none; the receiver puts one back only if it left its bag in that battle) | On ending, the battle party as it was left in this game. Each keeps, of their own Pokémon, the copy with more experience (experience is gained in the game that handles the Pokémon). With `pd`, each adds their share of Pay Day money on winning (`prize_split`, half by default; with their Amulet Coin) and asks for `CMD_PICKUP` in their game. |
| `pk` | (none); in battle `s` and `x`: this player's bits in `gBattleControllerExecFlags` (0-15, the battlers whose controller is still running in their game) | Heartbeat: with a partner in the room, every 30 frames. Any message from the partner counts as a sign of life; 600 frames (10 s) without any during a pair battle (or its request) cancel it. If for 20 heartbeats in a row (10 s) a game waits for the partner to finish a battler that, according to their `x`, the partner is not running, and the cable has not moved between heartbeats, the battle is stuck and is cancelled (`pc`). |
| `pc` | `why` (text) | This player cancelled the pair battle (the partner stopped answering or the battle got stuck for 10 s). The other cancels it too and notices it in their console. |
| `lq` | `k` (1 learn: "Delete a move?" and which; 2 "Stop learning it?"; 3 level box; 4 Pokédex "caught"; 5 its page; 6 "nickname?"; 0 = just the Pokémon as it ended up), `q` request number, `mon` slot 3-5, `p` the Pokémon (100 bytes in hex) and, if `k` is 1 to 3, `mv` the move and `st` the 6 stats from before the level-up (12 bytes in hex) | From the master to the slave. One of the slave's Pokémon leveled up in battle (the master applies the experience, in its copy). The slave copies the Pokémon and, if `k` > 0, shows that native screen to its player. After each answer another arrives with `k` = 0. `k` 4 to 6 (wild battle, without `mon`, `p`, `mv` or `st`) are sent when B threw: that native capture command runs in B's game. |
| `la` | `q`, `a` (`k` = 1: forgotten move 0-3 or 4 = do not learn it; `k` = 2: 0 yes, 1 no; `k` = 3: 0; `k` = 4: 0 new, 1 already there; `k` = 5: 0; `k` = 6: 0 continue (no nickname and party full: box text), 1 skip) | From the slave to the master. The answering player's reply; the master applies it with the same native battle command and, for `k` 4 to 6, continues the script on that side. It is ignored if `q` is not the request in progress. |
| `cs` | `w` (1 = A threw, 2 = B threw), `sw` (1 = the caught Pokémon was opponent 3 and slots 0 and 3 of the opponent party were swapped), `p0`, `p3` (slots 0 and 3 of the opponent party, 100 bytes each in hex), `s` | Wild battles: from the master to the slave, once, as soon as the Ball captures. The slave copies the two slots (and the caught Pokémon's personality and id in battler 1, which the Pokédex page reads) and notes who threw. Discarded outside a running wild battle, from another session, or with invalid `w` or sizes. |
| `ct` | `c` (0-3, the "sent to the PC" text that applies), `str1`, `str2`, `str3` (10, 11 and 10 bytes in hex: destination box, nickname, box full from before), `s` | Wild battles: from the thrower's game to the other, once, as soon as its code has the box texts ready. The other copies them into `STR1..3` and prints them with the same texts. Ignored outside a running wild battle, with another session or with invalid sizes. Between two games in different languages a box nobody renamed comes as its number (`b` instead of `str1`, `f` instead of `str3`, 1-14) and a Pokémon nobody named as its species (`n` instead of `str2`): the receiver writes its own game's words. |

A receiver ignores a `pb` without numeric `a`, `b` or `tid` (it answers `pb_no`) and the `vl`, `ps`, `iu` and `pm` that
arrive with no battle running or with a size different from the expected one.

**Session.** All the messages in the table above except `pk` outside battle carry `s`: the battle session identifier (a
random 31-bit integer set by whoever sends `pb`, the same in its retries). `pb_ok` and `pb_no` return it; whoever asked
ignores the answer with another `s`. `vl`, `ps`, `iu`, `pm`, `lq`, `la`, `pc` and the `x` of `pk` with an `s` that is not the
running (or requested) battle's are discarded: after a cut, what was still on its way from the previous battle does not slip
into the next. In addition, at the start of each session the cable queues in the mailbox are emptied (the commands the cut
battle did not get to send are not from the new session).

Mailbox commands (`patches/mailbox.h`): `CMD_PAIR_BATTLE` (starts the link multi battle with the two trainers),
`CMD_TRAINER_BATTLE` (the original battle that was requested), `CMD_CHOOSE_HALF` (native "choose 3" screen),
`CMD_HEAL_PARTY` (heals the whole party after losing) and `CMD_PAIR_RELEASE` (the request was cancelled before the battle: the waiting
trainer script ends without a battle). Mailbox fields: `PB_ABORT` (0x48, Lua asks to cut a battle that has already started: 1 requested,
2 cut), `PB_SHOW_A` and `PB_SHOW_B` (0x4C and 0x4E, u16: the trainer shown as opponent 1 and 2) and `PB_TEXT_A` and `PB_TEXT_B` (0x50
and 0x54, u32: their defeat text in the ROM, or 0).

### Wild pairs

A wild pair battle is the same pair battle with `pb` carrying `w` (true: wild) and `wa`, `wb` (the two wild Pokémon, 100 bytes each in hex),
sent by whoever had the encounter; `a` and `b` go as 0. The receiver answers `pb_no` if `w` arrives without valid `wa`/`wb`. If it cannot be
done (the partner is not free after the retries, or it is cancelled before the battle), whoever asked plays the encounter's original 1v1
(`CMD_WILD_BATTLE`). The extra fields of `ps`, `cs`, `lq`, `la`, `ct` and `pb_no` are in the table above.

Mailbox: `PB_WILD` (0x49), `WB_ENABLED` (0x4A, Lua: the partner is near and free; an encounter waits for Lua), `WB_REQ` (0x4B, the code:
there is a pending encounter with its two wild Pokémon in `WILD_A`/`WILD_B`), `WG_INFO`/`WG_KIND`/`WG_ARG` (0x58-0x5D: the table and method
of the wild Pokémon generated on this frame), `PARTY_N_A`/`PARTY_N_B` (0x5E-0x5F), `CATCH_WHO`, `CATCH_WAIT`, `END_SENT`, `CATCH_SWAP`
(0x46B-0x46E), `WILD_A` (0x480) and `WILD_B` (0x4E4), 100 bytes each, `RULES` (0x548: bit 0 capture "one", bit 1 experience "half", bit 2
guaranteed fleeing, bit 3 friendly fire off, bit 4 last Pokémon not in turns, bit 5 fleeing needs both), `BALL_T` (0x549, the opponent the
Ball aims at while choosing), `BALL_WHO` (0x54A), `BALL_RIGHT` (0x54B), `CATCH_READY` (0x54C), `CATCH_STR_IN` (0x54D), `CATCH_STR_C`
(0x54E), `STR1` (0x550), `STR2` (0x55A), `STR3` (0x566). `MB_SIZE` = 0x570. Commands: `CMD_WILD_BATTLE` (11, the original 1v1 of the
pending encounter), `CMD_GIVE_MON` (12, `WILD_A` to the party or the box: `CMD_RESULT` 0 party, 1 box, 2 does not fit; it gives the caught
Pokémon as is with `CopyMon`/`CopyMonToPC`, without touching its original trainer, which Lua already changed), `CMD_EVOLVE` (13, `arg` =
slot: native evolution scene; `CMD_RESULT` 1 = does not evolve) and `CMD_PICKUP` (14, native Pickup on this game's party, in the world).

Guaranteed fleeing (`RULES` bit 2): outside pair battles Lua writes only this bit; a pair battle writes the whole encoding (bit 2 from the
master's rule, only if every save is flagged). `HandleAction_Run` ends the battle with outcome RAN when the bit is on and the battle is a
wild one.

### Trio wild battle

A trio plays the same wild pair battle as a duo, always between two seats (never a triple).

- **The pick.** At the encounter the finder takes the nearest partner: present, not refused, not silent, not in a battle (`bb`), its position known
  and on the finder's GBA screen. Distance is Chebyshev; a tie goes to the lower seat. No partner: the original 1v1. `WB_ENABLED` follows the pick,
  not the story gate. A pinned ally (pair busy, `pb` pending, trade) that is not the pick also gives the 1v1.
- **Addressing.** `pb`, `pb_ok`, `pb_no` go with `to` the partner; the third seat sees nothing and its story waits.
- **Link id.** The lower seat of the pair is link id 0 (master), the other 1. A crossing (both ask at once) is only between the two asking each
  other; the lower seat's request wins (`pb_no crossed` to the higher).
- **Busy.** A partner in a battle or busy answers `pb_no busy`; after `WB_RETRIES` the finder plays the 1v1. Either player may catch either wild Pokémon.

### Status line additions

The status line is the console line `@@coop-status` that the client prints and the portal reads. It carries optional fields while a feature is in use:

- **Away:** `away` is `true` while a partner's app is in the background (the `away` message); the portal shows it before "not
  responding".
- **Trio room:** `trio {you, seats:[{state: empty|here|away, place, name, bb, with}], split, hold}` and, during a battle,
  `battle {on, fight, seat, watch?, fighter:{name,hp,max}, foe:{name,hp,max}}`. The duo status is unchanged.

#### The partner's screen

- `screen {role, seat, vk, who, to}`, in a room of two while a picture is to travel: `role` `pub` (this game's picture goes out) or `view`,
  `seat` whose picture it is, `vk` this seat's viewer secret, `who` the watcher's name and `to` the partner's `pid` (the last two from the
  publisher only). The app stops it with `coop.screen_stop()`.
- `screen_for`: the `pid` the screen is shared with, `?` for a partner without one, empty for nobody. The app keeps it and says it back at
  the start of a game with `coop.client:screen_for(id)`.
- A refusal with the code `new_partner`: `own_screen` went off because somebody it was not switched on for sits there.

#### Own view

- `ov` while some seat needs its own picture: `me` (the reason this seat holds, absent when none) and `seats` (a map from a
  seat number as text to the reason that seat sent in `ov`, only for seats in the room). The key follows Coop's `ov_rev`. The portal tells
  Lua that a panel of its own is open with `coop.panel(true|false)`. The rule is `lua/lib/own_view.lua`; `Portal.own_view(status)` reads the field.

#### Other fields

- **Leash:** `leash {n, far}`: `n` the leash in tiles, `far` true once this player has been stretched (a partner beyond `n` or on an
  unconnected map) for `LEASH_FAR` frames (600, 10 s) while not itself waiting or following. Absent while the leash is off or nobody is here,
  with one exception: under the "ask" rule it is also sent, `far` true, to a player shut inside the Pokemon League whose partner is outside.
  The key follows Coop's `leash_rev`. The portal's in-game Menu shows "Go to my partner" while `far` is true.
- **Watch, pick, reserve:** `watch`, `pick` and `rc` as described with `bs`, `vs` and `bc`.
- **Extras:** `x` while an extra is in use: `me` (own `g` percent and `m` milestone), `peer` (the partner's `hp` list, `g`, `m`, `c` caught,
  `f` faints), `st` (this pair's counters `steps`, `won`, `caught`, `pcaught`, `secs`, `faints`, `pfaints`), `ff` (the fast-forward is safe
  now), `sig` (`n` a counter, `k` the last signal received) and, while the portal shows achievements, `ach`: `fam`, the unlocks of
  this session (`seq` and `ev`, the last 16, more when one look unlocks more; both absent before the first one) and `p`, how far the locked counting achievements are:
  `who` and `tid` (the save's trainer name and visible ID) and `n`, one number per counter, cut at the goal (`dx` Pokedex, `tr` trainers,
  `bt` battles, `ct` caught, `ev` evolved, `st` steps, `bg` badges, `lb` leaders beaten as a pair; `pw` pair wins, `pc` caught together and
  `pm` minutes together, only while the two are in a room). `p` changes at most every 600 frames (10 s), and only when a number does. The key follows `x.rev`. The settings view gains `rnd_fixed` (true once the
  randomizer is fixed by the started game). The portal calls `coop.extras({hp, pr, st, ff})` to say what it wants and `coop.signal(i)` to
  send a signal. Extras are sent only when the sender's player turned one on (and `qs` when the player pressed a signal), so at the defaults
  a pair exchanges nothing for them. A partner that leaves clears what it sent and asked on the other side.
- **Game slot:** see "Pair play and the game slot".

A console line is cut at 4095 bytes by the portal's core, so the randomizer's spoiler log (about 130 KB with every option on) is not in
the status line. The settings view carries `rnd_log_sig` instead, and the log goes out once per configuration as lines
`@@coop-debug rndlog {"sig","i","n","t"}` (whole lines of text, under 3500 bytes each). The portal puts them together and fills
`rnd_log` back in the status that names the same `sig`.

## Battle latency

No message or field is involved: what travels inside `vl` and the order in which the slave applies it are specified here. The virtual
cable is 16 bytes per command, one block per player. Inside the battle each block is a command, an answer or a "finished" from
`PrepareBufferDataTransferLink` (byte 0: 0, 1 or 2).

- **Commands that wait for the slave** (`link_sync` in `patches/coop.c`): those answered by the player controller, on
  battlers 0 and 2: `GETMONDATA` (0), `GETRAWMONDATA` (1), `CHOOSEACTION` (18), `YESNOBOX` (19), `CHOOSEMOVE` (20), `OPENBAG`
  (21), `CHOOSEPOKEMON` (22), `EXPUPDATE` (25) and the `*RETURNVALUE*` ones (33-36); and `ENDLINKBATTLE` (55) on any battler.
  With these, the master waits for the slave's answer and "finished".
- **The rest is shown without waiting**: the master, on receiving the command, does not set the slave's bit; the slave **does
  not send** the answer or the "finished" of those commands (its `link_send` discards them) and clears its own bit itself.
- **Bit 7 of byte 0** (`LINK_GROUP`): the master sets it on the first command of each script step (the one it sends with no
  controller in progress). The slave does not start that command until its controllers have finished everything before it,
  nor any command to a battler that is still running the previous one. It never holds back a command that its own game sent
  (the `GETMONDATA` of a Potion used from its bag). The bit is removed before the game reads the block.
- **Backpressure**: the slave can be several commands behind. The cable does not deliver the `0xBBBB` of a new block while its
  ring of battle blocks (`gLinkBattleRecvBuffer`, 0x1000 bytes, with no overflow control in the game) has more than half
  unread.
- **`lq`, `cs` and `ct` in their place**: in the slave they are applied only when every `vl` that arrived earlier has already
  gone into the game (the mailbox's incoming queue empty); until then they wait in Lua's tray, in order with the `vl`s. In
  addition, a mailbox command for the slave (`lm_run`) waits until it has shown everything the master sent. With the battle
  running (`VL_ACTIVE` = 1), a `vl` goes to the queue as soon as it arrives, without waiting for the next frame.

## Deliveries

- **What a script gave.** Four `bl` hooks on the script commands (`ScrCmd_additem`, `ScrCmd_removeitem`, `ScrCmd_givemon`
  and `ScrCmd_giveegg`) call the native function. If it succeeds, they note it in a mailbox ring (`MB_OFF_GIFT`, 8 entries of
  8 bytes: id, held item, type, quantity or level, pocket). `giveitem` and `finditem` go through `additem`. The client
  empties the ring on every frame, decides what is also due to the partner (`lua/lib/gifts.lua`) and sends it in a `gf`.
- **The receiver** puts it in a queue and applies it one at a time with `CMD_GIFT` (15), when free: in the world, with no
  script, menu or battle. `CMD_GIFT` calls its game's native functions directly, without going through the hooks: that is
  the "already replicated" mark and nothing goes back to the sender.
  - Fields: `arg` type; `x` id; `y` the other item that counts as "already has it" (one bike for the other) or the item the
    Pokémon holds; `obj` quantity or level; `gfx` = 1 if it is "only if they do not have it".
    A Pokémon of a hack's own give command: the sender's hook notes it as 4 consecutive ring entries (type 5: the first holds
    species, held item, level, Ball and nature, the other three ability, shiny, six EVs, six IVs and four moves) and the receiver
    sets `gfx` = 2 with those bytes written to the mailbox's `STR1` area (Ball, nature, ability, shiny, EVs, IVs, moves): the patch
    then calls the hack's own function with them.
  - `CMD_RESULT`, for items: 0 given, 1 does not fit, 2 already had it. For Pokémon: 0 to the party, 1 to the PC, 2 does not
    fit.
- **A legendary the partner already caught** (only with the `"thrower"` rule). When its set flag arrives through `flags`
  (or the join merge) and the object is on the current map, the client removes it with `CMD_REMOVE_OBJ` (16): `obj` is the
  localId, `x` the map and `y` the group. Ground and hidden items are per player: their flags never travel.
- **When a `gf` is sent**: only in story mode "together", when both were together as the script began (a partner who walks off
  or drops while it is being read still gets it: the flags it sets are shared) or are when it gives, and only when the partner's
  game did not run
  the same script (a shared scene it declined or never answered, or a script that is not a shared scene, such as a Gym Leader's TM
  after the pair battle, or what any trainer hands over once both have won: field `w`). Never in "individual" and never for a script that began apart.
- **Battles.** `reset_battle_state` clears the battle mailbox only up to `MB_OFF_BATTLE_END`; the deliveries ring is outside
  it and survives the battle.

## Trades

- **The mod's script.** The patch runs a small script that only shows what Lua asks (`tr_step`, `patches/coop.c`). Lua writes one
  step into the mailbox (`TR_TEXT`, `TR_ARG`, `TR_ITEM`, `TR_POS`, then `TR_UI`); when the step is done the patch writes the
  answer in `TR_ANS` and increments `TR_SEQ`.
  - UI steps: `SAY` (message, A), `SHOW` (message without waiting), `ASK` (native yes/no), `MENU` (native multichoice),
    `PARTY_MENU` (native party screen; answer the slot), `BAG` (native bag in choose mode; answer the item, 0 = closed),
    `SCENE` (the native in-game trade scene, evolution by trade included).
  - Synchronous steps: `CHECK` (room bits: party, PC, bag for `TR_ITEM`, important item), `STORE` (the Pokémon in `WILD_A`
    to the party or the PC, friendship and Pokédex as in a trade), `TAKE` (remove a party or box slot), `ADD_ITEM` /
    `REMOVE_ITEM` (one unit). `END` releases the player.
  - `TR_ACTIVE` = 1 while the script runs. `TR_CAN_B` = 1 lets B cancel a network wait (`TR_CANCEL`).
- **Opening it.** Pressing A on the partner's avatar starts the script in the talker's game (`TR_TALK` = 1). For a request
  from the partner, `CMD_TRADE_OPEN` (17) starts it when the player is free; `CMD_RESULT` 1 = busy (answered `tn busy`).
- **Handover in two steps** between the initiator I (who talked) and the partner P:
  1. I: menu, then its choice (party or bag); sends `tq`.
  2. P: `CHECK` (refuses `full` before asking: no room in party and PC, no room in the pocket, or an important item); native
     yes/no; for a trade, its choice; sends `ta`.
  3. I: for a trade, its own yes/no with both names; sends `tp`. If either game has no joint save yet, both save together first
     (`sv`, `sr`, `sg`): without one a reset during the scene would leave a Pokémon doubled and the other lost. No save, no trade (`tn`).
  4. P: notes a doubt and sends `tr`.
  5. I: notes the commit, sends `tc` and only then gives its side (trade scene, `TAKE` or `REMOVE_ITEM`).
  6. P: on `tc`, applies its side (trade scene, `STORE` or `ADD_ITEM`), sends `tk` and forgets the doubt.
- **A save on one side only.** The link can go between the two games' saves after an exchange. If the game without the save is then
  reset, the exchange is undone there and kept in the other. In a trio each game remembers the exchanges it made; one that a reset undid is asked
  for with `tz` `u` while both are together: `tc` `u` (a save of the partner has it) makes it again here and the room saves; `tn` (the
  partner went back too) forgets it; no answer while the partner has not saved it either. A checkpoint load undoes it on every side.
  The exchanges remembered, undone and in doubt are also in `trades.json`, in the folder of the trio's joint checkpoints, written in the
  frame they change. Every partner is asked, and only the "no" of both others forgets an undone exchange. With two players there is no
  such file and nothing is remembered.
- **Failures.** Before step 5 nothing has moved: any `tn`, B, a timeout (I waits 600 frames for `tr`) or a lost partner
  cancels both sides, and the side that gives up sends `tn` so the other does not wait. After step 5 the trade completes:
  P waits 1200 frames for `tc`; without it, P ends "in doubt" and asks with `tz` until I answers. A late `tc` is applied in
  a session of its own when P is free. If P has no room by then, it holds it and retries on the next hello.

## Starters and rival

- **Mailbox.** `PICK_REFUSE` (0x1F, u8, Lua): 1 = YES on the open confirm is held (this player's claim is not granted yet), 2 = refused
  with the failure sound (the partner holds that ball). `STARTER_TAKEN` (0x25, u8, Lua): the partner's claim or pick + 1; A on it in the
  native starter scene is refused with the failure sound. `PB_PIC_B` (0x3B, u8, Lua): the front picture of opponent 2 (0 = that of the
  trainer shown), sent with every `CMD_PAIR_BATTLE`. `PB_LONE` = 2: the trainer's party is split in order, the first half (rounded up) for
  opponent 1 and the rest for opponent 2.
- **Commands.** Birch's bag is an ordinary lock-step scene in both games; the pick is arbitrated with `sk`. `CMD_SET_GENDER` (19):
  `CMD_ARG` is the new gender (SaveBlock2 and the avatar, which is redrawn on foot). Sent only with `siblings` `"same"`.
- **The rival's pair battle.** Rival trainers are kind 5 in `lua/data/pairs.lua`. One Pokémon: `lone` as any lone trainer.
  More: `lone` and `sp`; both games then send `PB_LONE` 2, `PB_TEXT_B` 0 (the small rival does not talk) and `PB_PIC_B`
  from `lua/data/sprites.lua`. A rival already defeated (the partner's game still shows her until the map reloads) answers
  with `CMD_PAIR_RELEASE`: no battle.

## Convenience, cheat mode and free mode

- **Mailbox.** `CMD_PC` (20): `CMD_ARG` 0 opens the Pokémon storage, 1 the item storage (the native screens, run from a
  small script so the controls are locked and given back; answer 1 = refused because a script is already running).
  `CMD_HEAL_PARTY` arg 1 also plays the item sound.
- **The cheat flag and log** live in unused saved script variables, so a save and a joint save carry them and a return to
  the last joint save takes them back. All are policy 0 (not synced): `VAR_COOP_CHEAT` (0x40F7) holds `0x8000` (on) plus
  the mask of kinds ever used (bit k-1 for kind k); `VAR_COOP_LOG` (0x40F8..0x40FE) is a ring of 7 entries
  `(kind << 12) | (play minutes / 5)`; `VAR_COOP_LOG_N` (0x40FF) counts uses. Kinds: 1 enable, 2 candies, 3 money,
  4 flee, 5 balls, 6 items, 7 badges, 8 partner (the flag came from the partner).
- **Activation.** `enable_cheat_mode` flags this save and sends `ck`. The partner flags its own on the `ck` once both
  games are at the same point (see `ck` above). Both saves get it; neither can be un-flagged.
- **Free mode (story mode "individual").** A shared setting: the host's value counts in both games (`ru`; the guest asks with `rq`).
  When it is effective the mailbox gate is forced open for the story (Calvin, bags, deliveries) while `real_gate` keeps the true
  distance for wild 2v2, trades, pair battle decisions and the starter hold. A trainer battle on its own is then the original one against
  the trainer alone and the whole prize is the player's.
- **Separate stories stay apart.** A save remembers that it last played its own story (`hi.sp`). When such a player comes back to a room
  whose rule is "together", nothing is merged unasked: the host holds the rule back (`ru.hold`) until the two digests (`rd`) are compared.
  Equal stories go on together; different ones stay separate and the players are asked to meet, as with the switch made by hand. With three
  players the two who share a story go on together and only the returning seat waits (`state.sp`, `ru.cl`). A player on a build without `sp`
  is merged as before.

## Joint save, pause and return

- **The numbers.** `VAR_COOP_SAVE` (0x40DB) is the joint save number, written into the game just before every joint save,
  so the save carries it. `VAR_COOP_QIN` (0x40DC) is the id of the last partner delivery applied in this game. Neither is
  synced. Each joint save is `max(this game's n, the partner's n) + 1`.
- **Mailbox.** `SV_PAIRED` (0x5C5, u8, Lua): 1 = this game has a partner, so the start menu's save waits for the partner's
  game. `SV_STATE` (0x5C6, u8): the code sets ASK (1) when the start menu reaches "SAVING..."; Lua answers GO (2) or CANCEL
  (3); the code runs the save on GO and sets IDLE (0) when it is done (`gSaveAttemptStatus` 1 = saved). B on the message
  cancels. Script steps: `TR_SAVE` (14, the native save; answer 1 = saved) and `TR_RESET` (15, `DoSoftReset`).
- **A joint save.** The coordinator sends `sv {s, n}`. The partner opens the mod's script ("Your partner is saving.") and sends
  `sr`. The coordinator writes `n`, sends `sg` and saves; the partner saves on `sg`. Each game then sends `sd {n, q}`. `sx`
  cancels at any step; two `sv` crossing each other both cancel (`busy`). From the start menu the coordinator is the game
  whose player chose SAVE; after a trade or gift it is P, in the same session, once its side is in (I waits up to 1200
  frames for `sv`); a late commit applied in its own session also ends with one. A `sv` with no session starts one of its
  own in the receiver (or gets `sx busy`).
- **Together and at the same point** (`_synced`): both games are in the room and in game, neither is about to go back, and
  the partner has seen this game's life (or this game is clean or has no joint save yet). When a partner was seen and the
  two are not synced, the game waits in the mod's script ("Waiting for your partner...") and goes on when they are. A `leave`
  forgets the partner: no wait.
- **Back to the last joint save.** When the partner's life changes (their game was loaded again) while this game went on
  after a joint save (`n` > 0, not clean), this game goes back too: "Back to the last save you made with your partner.",
  then `TR_RESET`; the player picks CONTINUE. Its `hi` carries `x` meanwhile.
- **A save made alone is progress.** A game that saves with START > SAVE while nobody is paired (a guest playing the shared game alone) is
  newer than the pair's checkpoints: at the next rejoin neither game loads a checkpoint (`kl` `a`), each keeps its own save, and the next pair
  checkpoint ends the mark. It is not a joint save and does not change the number. The same holds for the host that stays after a `leave`: with no partner seen it
  is never sent back to the last joint save, and after a mere drop its save waits for the partner, so none is made alone.
- **Coming back.** A dropped connection (not `leave`) makes the client join the same room and seat every 300 frames by
  itself. `error no_such_room` forgets the room and the partner.
- **Deliveries kept by the server.** On `gf` the server numbers the delivery for its receiver (`id`) and keeps it. On a
  `hi` it sends what that seat has not applied (`id` > `q`); until its first `hi` after taking the seat, new deliveries wait too, so
  that none overtakes an older one. When `q` is past every number given here (a room made again) the waiting ones are numbered anew
  after it. A `gf` with `uid` is answered `ga` and never given twice ("Deliveries named by their sender"). And, if the `hi` carries `f`, forgets the deliveries that
  seat sent from its joint save `n` on (`b` >= `n`: they never happened). On `sd` it forgets the receiver's deliveries up to
  `q`. A receiver ignores an `id` it already has, and applies deliveries only when the two are synced.
- **No deliveries made alone or in "individual".** Items belong to each player: a `gf` is only sent in story mode "together"
  while both are together, when the partner's game did not run the script itself.

### Pair proof

A pair id is no secret: every partner is told it. So on each connection the two games show each other that they are the ones the pair was
saved with (`lua/lib/coop/pairproof.lua`), before anything of the pair is saved, loaded or told to the portal.

- **The secret.** 32 random bytes per pair, as 64 hex digits, kept next to the pair's saves in the checkpoint index of both devices
  (`keys`, the 3 newest; `nkeys`, sent and not confirmed yet). The host makes it when the two first play as that pair and sends it
  once, in a `kk`. It is not sent again, is in no log, and a problem report leaves it out. It goes where the saves go: a backup and a
  move to another device carry it.
- **The proof.** HMAC-SHA-256 with that secret over `tetherwalk pair 1|<role>|<pair>|<guest's number>|<host's number>|<guest's seat>|<room>`,
  the role being `host`, `guest` or `ack`. Both numbers are new on each connection, so a proof seen before, sent back to its sender or
  taken to another room is worth nothing.
- **In order.** `kl` with `q`; the host's `kv` with its number and a proof for each secret it has; the guest checks it and answers `kv`
  `ok` with its own; then the host goes on with `kp` as always. With no answer the host says its `kv` again after 600 frames.
  A secret one device made and never heard back about counts too, on whichever side of the room that device is.
- **No proof, or a wrong one.** Both players are asked "Is this <name>?" (`r` = `ask` while the guest's is). The one whose device has the
  secret is told that the other could not show it, and to say yes only after checking with that person: a device put back from an old copy
  and a stranger with the same name look the same from here. Two yes make a new secret, for both. With a no the partner is a new one: the
  host makes a new pair and says so in `kp` (`nw`), and the saves, the secret and the friends list entry of the old pair stay as they are.
  After a no nobody is asked about a partner of that pair again while the app runs, and a question left open comes back 5 times at most,
  30 seconds apart or more. A partner that names nothing of the pair is a new one with no question.
- **A pair with no secret yet** (saved by an earlier version) is asked about in the same way, without the warning. A pair neither device has anything of needs no question. If both went on playing before the last yes,
  the load of their newest shared save first keeps a save of the two games as they were, which they can load together.
- **An older partner** (its `kl` has no `q`, or its `kp` comes with no `kv` before) can show nothing. The player is asked once while the
  app runs, and until the answer this game has no pair: nothing is saved or loaded, and `kq` and `kn` are answered with a no.
- **A room of three.** The host does this with each guest, the seat being in the proof. The three share the secret. One player who fails
  makes it a new pair for the three. A guest that has a secret the host cannot show is asked: the other two may have made theirs while it
  was away. The host's word is no proof, so only that player's yes counts.
- **While a question is open** nothing of the pair is saved, loaded or told. Each device keeps a copy of its own game, for itself alone.
- **The portal** reads it in the status line's `saves`: `p` the pair, once shown; `nw`; and `who` = `{ p, q, name, seat, risk, back }` while
  the question waits for `coop.cp_who(yes, q)` (`q`: the question's number; an answer that names another one is ignored, and an app from
  before it sends none and answers the one open) (`risk`: the other device could not show the secret; `back`: it is about the way back). A `pairkey` answered `ok` counts for the friends list alone, never for the saves.
- **What it does not stop.** Whoever runs the relay and answers for both sides at the moment the secret is made.

### The way back

A no is never final. Players that are together in one pair and share an older one can go back to its saves when all of them want to
(`lua/lib/coop/pairback.lua`). The older pairs are in `kp` (`bf`) and in the status line's `saves.backs` = `[{ p, name, t, zone }]`;
`coop.cp_back(p)` asks for one, and `saves.back` is `asked` while the others have not answered and `going` once all have.

- **The steps**, each a `kr`: `want` (a guest asks for it), `ask` (the host's number), `hi` (the guest's number and a proof with each secret
  it has of the older pair), `who` (the host's proofs), `yes` or `no` (the guest's player), `end` (`ok` or not). The proofs are those of
  "Pair proof", with the roles `back host`, `back guest`, `back yes` and `back go`. When both showed the secret, `yes` and `end` carry
  one too, so nobody on the way can say them for a player.
- **Who is asked.** The guests' players first, the host's last. The one that asked for it has said yes already, unless its device has the
  secret and another could not show it: then that player too is asked, with the same warning as above.
- **Until the last yes** nothing is saved, loaded or told, and the question ends by itself after 2 minutes, with a no, or when a player
  leaves. A no answers that partner's next requests of the session without asking the player; that player can still ask for it.
- **After it** the games being played are saved together in the pair they leave, which is then one to go back to. Then the host makes a
  new secret for the older pair, names it (`kp`) and both load its newest save. If the games are not still at the same time within a
  minute, or no save loads, they stay in the pair they were in. Nothing is deleted.
- **Across builds** there is no way back, as nothing is loaded between them (`bf` is empty and `kr` is refused).

### Joint checkpoints

Emulator save states both games take at once under one id, kept on each device. Loading one is
not a return to the last joint save: the loading game takes a new life and, for the next 600 frames, a partner `hi` of a new life
does not set `must_reload` or the pause, and the partner's game messages other than `hi`, `pk`, `pos`, `ts`, `ru`, `ck` and
`rd` are dropped. Deliveries: no checkpoint is taken while a delivery waits to be applied or within 600 frames of one sent, so
every delivery before a checkpoint is inside it; after a load, the first `hi` of the new life (`f`) drops the deliveries after
the joint save it carries, and the rest are sent again from `q`.

### Builds, ROMs and checkpoints of another build

`lua/lib/build.lua`.

- **The fingerprint.** Every checkpoint entry in `index.json` carries `fp` = { `s` the patch's sha1 (first 16 hex digits), `l` the
  Lua bundle's hash (FNV-1a 64 over every file `coop_main.lua` reaches through `require`, this ROM's `data/<dir>/` first; 16
  hex), `m` the mailbox layout's hash (size, magic, address and every field offset; 8 hex), `v` the battery save layout
  (below), `b` the portal's export number when it passed one }. Two builds are the same mod when `s`, `l`, `m`, `v` match; `b`
  is for people. An entry written by a build that did not record a fingerprint has no `fp`.
- **The identity in messages.** `hi`, `kl`, `kp` and `kn` carry `b` = `"<s>.<l>.<m>.<v>"`, `bn` the export number, `r` the ROM
  file's sha1 (the portal's `coop.build_info({ build, rom })`, sent before it connects; absent in the bench) and `rc` the CRC32
  of the image the emulator runs (8 hex). Another ROM: `r` both present and different, or `rc` different. Another build:
  `b` different or absent.
- **Two languages.** Two games play together in two languages when both send `lg` with the same `v`, `r` and `k`, the record `i`
  is one of this family and its CRC32 and sha1 are the `rc` and `r` of the same message; two games of one language must run the
  same file. In a room of three it is decided seat by seat: a third that does not qualify is the only one refused. There, a game
  with the mode on adds `lg.on = true` (and `lg.w = true` while it waits for a seat that dropped) and sends `rc` as `2:` followed by
  the CRC32, so that a game outside the mode reads another ROM. Then the other ROM and the other bundle hash are accepted (`k` is
  compared instead), and what `bs`, `px`, `ct`, `tb`, `td`, `zq`, `zu`, `zb`, `state` and `iv` say about two languages applies.
  Anything else, a malformed `lg` included, is **Another ROM** below.
- **Another ROM.** Both players see "Your partner is playing another game or another version of it. You can't play together:
  pick the same game on both devices." Nothing of the partner's is taken but the four messages above (which tell it again).
- **Another build ("one updated").** Both see "Your partner has another version of the app. Update both devices to the same
  version. Until then, trades, gifts and shared saves are off." The pair plays on together; no checkpoint is taken, offered or loaded (`kp` with
  no ids, `kn` answered `kd` `why = build`, slots and loads refused). Seen once per partner and per change.
- **Both updated.** The same build again: checkpoints as before. A checkpoint of the old build loads by the rule below, once.
- **A checkpoint of another build.** `m` or `v` differs: refused unloaded (the old game's data would be read at the wrong
  places). Only `s` or `l` differ: migrated. The game as it is is kept in memory, the
  state loads, `gMain.callback1` back to `CB1_Overworld` when it points into the old patch, the mailbox's magic cleared (install
  starts the whole mailbox again), the patch installed, and the game is kept only when it is sound: the patch is in, the
  player is in the overworld with no script running and the controls free, no command of the mod under way, and neither the CPU
  (`pc`, `lr`) nor a return address on the user stack points into the patch region. Else the kept game comes back. The host
  tries its own state first (and restores it) before any `kn`; refused, it sends `kx`. The guest checks its own on `kn` and
  answers `kd` `why = refused`. Both players see "This shared save is from another version of the app and can't be loaded,
  so nothing was loaded. To go back, use your in-game save: CONTINUE."
- **A damaged file.** The host tries a checkpoint of its own build the same way before any `kn` (load, then restore): a file it
  cannot read starts no load, so the two games never end at different moments.
- **Never twice.** A refused entry is marked `x` in the index (its file stays) and is never announced, shared, shown on the
  Saves screen or loaded again; the older entries of that pair from another build are marked with it, so a rejoin never goes
  further back. A checkpoint of the current build is then due.
- **The battery save layout.** `SAVE_LAYOUT` = 1: the vars `VAR_COOP_SAVE` (16603, 0x40DB), `VAR_COOP_QIN` (16604, 0x40DC),
  `VAR_COOP_CHEAT` and its log (16631-16639, 0x40F7-0x40FF), `VAR_COOP_DUELS` (16568, 0x40B8) and `VAR_COOP_DUEL_WINS` (16571,
  0x40BB), and the solo home's areas. The marker: in the solo home (`Save:home()`, `SB1_UNUSED`), offset
  0x10, u16 0x5356 ("VS"), u8 the layout, u8 0; written once per game life after the patch is in, so the next in-game save
  carries it. No marker = layout 1. A build that moves one of these bumps `SAVE_LAYOUT`, which also refuses every checkpoint of the old layout.

### Pair play and the game slot

`lua/lib/coop.lua` (`_peer_ident`, `_digest_write`, `_own_cfg_apply`, `settings_view`), `lua/lib/runrec.lua`.

- **The run's digest in `hi`.** The run record's creation digest (below) rides in `hi` as `dg` (an integer 0..0xFFFFFFFF) with `dl = true`
  when it is late; both are absent while the game has not reached its starter. `hi` is sent again whenever either changes.
- **Another run.** When both games have a digest, neither is late and the two differ, both refuse the partner (`peer_bad =
  "cfg"`): as for another ROM nothing of the partner's is taken but `hi`, `kl`, `kp` and `kn` (which tell it again), no checkpoint,
  and both players see "Your partner's game started with other settings than yours, so it is another run. You can't play these
  two games together: pick the game you share on both devices, or start a new one." (`note.peer_cfg`, once per refusal). The
  refusal is weighed again at every `hi` and whenever this game's own digest changes; when it ends ("the same run again") both
  say hello again, so the rules and the rest go round as at a join.
- **Never refused.** A game before its starter (no `dg`), a late digest (a game this build first saw already started: its state
  is that of the moment it was seen, not of its starter) and a partner of a build that sends no `dg` are never refused.
- **The empty slot.** A guest before its starter takes everything of its host's that fixes the run: the shared rules (`ru`),
  the trainer ID and own randomizer switches (`rt` `m`, `id`), and the hack's whole configuration (`rt` `hf`, `hv`). When it
  reaches its starter in its host's room while the host's started run has told a digest that is not late, it writes the host's
  digest into its own run record, so a later change of the host's game after its own starter never splits the pair; a state that
  hashes otherwise is logged ("run: the host's run taken ...").
- **The digest, version 2.** Version byte 2 (+0x12). The hash adds the hack's whole configuration state where
  `lua/data/hackcfg.lua` has a record (every flag bit and var value it names), where version 1 had only `own_mode`'s subset. A version 1
  record reads as none and is written again (late, since the game is seen already started).
- **The status line's game-slot fields** (`settings`, all optional): `rnd_cfg` the started game's randomizer as its save keeps it
  (absent before the starter); `run_hack` = { `digest` (8 hex), `late`, `hack_config` (`"hack"` / `"portal"`), `hack_mode` (the
  `hackcfg` mode whose whole state the game holds, absent when none matches), `hack_rnd` (own randomizer switches) }, present
  once the game has started; `host_cfg` = { `n` how many `ru` this guest took, `fresh` its game has not reached its starter },
  on a guest only; `peer_cfg` = { `mine`, `theirs` } the two digests (8 hex) while another run is refused. The agreed values
  themselves stay in `settings.shared`.
- **Compatibility.** Every field is optional. A partner that does not know `dg`, `dl`, `hf` or `hv` ignores them (and, sending no `dg`,
  is never refused); a portal that does not know a status field ignores it.

## The Final Duel

- **The battle.** The pair battle's messages and session (`pb`, `pb_ok`, `pb_no`, `vl`, `ps`, `pk`, `pc`), with one more
  field in `pb`: `d` = 1 (single) or 2 (double). `a` and `b` are 0. The receiver accepts it only if it agreed on that very
  duel in the last 600 frames (the invitation's `duel_allow`); otherwise `pb_no` with `invalid request`. A busy partner
  is asked again every 60 frames, up to 10 times. `ps` carries an empty `sel` (nothing is chosen) and `pm`, `iu`, `lq`,
  `la`, `cs` and `ct` are never sent.
- **Mailbox.** `PB_DUEL` (0x571, u8, Lua): 0 = a pair battle, 1 = the duel as a single, 2 = as a double; written before
  every `CMD_PAIR_BATTLE`. `PB_DUEL_OUT` (0x572, u8, the code): the duel's `gBattleOutcome` as this game saw it (1 won,
  2 lost, 3 drew).
- **The invitation.** A trade session with `k` = `duel`: `tq {s, k, d, w, c, n}` (`d` = the initiator's duels played, `w`
  its wins, `c` who holds the crown as its save knows it: 0 nobody, 1 the sender, 2 the other player), `ta {s, d, w, c, f,
  n}` (`f` = the partner's pick, 0 when the format is forced), `tp {s, f}` (the agreed format), `tn {s, why}` (`no`,
  `busy`, `differ`, `invalid`, or a cancel). Nothing is committed: no `tr`, `tc`, `tk` or joint save follow. A request or
  answer without `w` comes from an older client: no counts are shown and the duel goes on as before.
  The counts are bounded (0 <= `w` <= `d` <= 65535, `w` <= 8191, `c` in 0-2): a `w` out of bounds is as if not sent, and a
  `c` out of bounds counts as nobody.
- **The crown.** Each save says who holds it. When the two differ, the save with more duels played decides; with equal
  counts a holder beats "nobody", and two that contradict each other mean nobody. Both write the result when they agree
  to a duel; the winner takes it, a draw or a cut duel leaves it.
- **The record.** `VAR_COOP_DUELS` (0x40B8) and `VAR_COOP_DUEL_WINS` (0x40BB) in each player's own save, never synced.
  The second holds the wins (bits 0-12), the mark of the hint shown after the League (bit 13) and the crown (bits 14-15).

## Story invitation

`iv` and `ix` in the tables above, and `pos.a`. A dropped partner clears both sides'
invitations without a message. Both relays forward them as any other message between players.

## Story follow

`zq`, `zr`, `zg`, `zx`, `zn`, `zu`, `zb`, `zo`, `sf`, `sf_no`, `iy` and `iv.a` in the tables above. Every story start, a trigger's, an NPC's or
a map's arrival scene, goes through the lock-step request; both relays forward the messages unchanged. The patch's mailbox fields for it:
`LOCKSTEP` (0x654, the client's switch), `STORY_N`/`STORY_LIST` (0x655/0x658, the current map's story scripts, at most 32), `UI_SCRIPT`
(0x6D8, the stand-in of the per-player step barrier: `waitstate; goto <itself>`, the goto pointed on at the release) and `FOLLOW` (0x6E0,
the follower's walk and warp script, run with `CMD_SCENE`). The patch stops a story script that is not the mod's own `CMD_SCENE` while
`LOCKSTEP` is on (`BLOCKED_KIND` 4).

## NPC sync

`nm`, `ns`, `nt`, `ne`, `sy` (services) and `fq` (field obstacles) in the tables above; `zq.o` and `zg.n` are optional (a mod that sends
neither starts the scene without NPC sync). Both relays forward the messages unchanged. A message holds at most 16 objects (the
engine's object slots) x 4 numbers; `nm` goes at most every 4 frames per game and only while both players are on the same map.

## Leash through doors and map changes

No message of its own: `sf` carries `lh`/`ls` and `sf_no` carries `why = crossed` (the table above); both relays forward them unchanged.
With `leash_tiles` above 0 a player never changes map alone: a warp tile sends `sf` with `lh` and the tile crossed from, a map change
with no warp tile (Fly, a whiteout) sends it with the arrival tile and no `fx`, and the one who went first waits there, held, until
every player taken along arrived. A partner in a battle, a menu or a script follows once free. A partner behind a door is measured at
its anchor (the warp tile it left by) until it comes back.

- **Status line.** `leash {n, far}` (see "Status line additions").
- **Lua call.** `coop.go_partner()`: a warp to the partner's tile (a trio: the first other player apart or beyond `n`), run as a
  followed warp-only crossing once this game is free; the partner, waiting, stops waiting on arrival. Returns `false` and the reason
  (`the leash is off`, `no partner in the room`, `already on the way`, `not in the overworld`, `the partner's position is not known`)
  and shows the `note.go_partner_cant` notice when it cannot.
- **Bench.** `COOP_BENCH_LEASH=n` turns the leash on (host rule `leash_tiles = n`) right after `Duo.connect`, for running any scenario
  with it on.

## Reunite

Story mode "individual" only, with stories that differ (`rd`).

- **The session.** A trade session with `k` = `reunite`: `tq {s, k, c, n}` (`c` = the initiator's pick: 1 Player 1's story,
  the host's; 2 Player 2's; in a trio `c` is the initiator's position in the pair, 1 = the lower seat), `ta {s, c}` (the partner's pick; no `k`, so it is never taken for the screen sync's `ta`).
  Different picks: both end, nothing changes. The same pick: the game whose story was chosen sends it, in `ta {s, c, f, v}`
  when that is the partner or `tp {s, f, v}` when it is the initiator (`f` 300 bytes of flags, `v` 512 bytes of vars, in
  hexadecimal as in `state`); the other game adopts it and answers `tr {s}`. `tn {s, why}` (`no`, `busy`, `invalid`, or a
  cancel) ends it before that. Nothing is committed: no `tc`, `tk` or joint save follow.
- **Adopting.** Every story flag (class 1 and 2, set and clear) and every shared var is written as in the chosen story;
  ground and hidden items and per-player flags stay. The items that story
  assumes and the adopter lacks go through the delivery queue (`CMD_GIFT`): the HMs and key items (`reunite.gifts`), the gifts whose
  giver is gone, a scene's gift, and what is still to be handed over there (`continue_marks.adopt`). The flag that says "received" goes in
  with its item, never before; with a full bag it is asked again every 600 frames. The Pokédex and the National Pokédex are written if the
  chosen story has them. What each player collects for themselves (see "On joining") stays as it was. With another build in the room only
  the houses and the class 2 flags do: every class 1 flag is copied, as 0.1.0-alpha.4 does. Radical Red has no table of gifts and copies
  everything. In the story sent, a "received" flag whose item is still to come in the sender's game counts as set, as in `state`.
- **A delivery already had.** A partner's live gift is dropped by who receives it when this player already had it for good: the Pokémon of a
  fossil they revived, that fossil again, or a key item they handed over (`continue_marks.had`). It is asked when the `gf` arrives, before
  the partner's own mark does; the Pokémon is not asked about while the randomizer changes gift Pokémon.

## Continue my game

- One player offers the story of their saved game; the partner goes on from there with their own team, boxes, money and Pokédex. Separate
  stories, two players, both on the same build, both in a Pokémon Center. Not in Radical Red.
- **The session.** `tq {s, k = "continue", n}`; the partner accepts with `ta`; the one who offered sends `tp {s, f, v}` (`f` flags and `v` vars
  in hexadecimal, as in "Reunite", and nothing else). Then a joint save led by the one who receives (`sv`, `sr`, `sg`); if it fails, the
  receiver's game is put back as it was. A copy of the receiver's game is kept as a checkpoint first.
- **Refusals** (`tn` `why`): `trio`, `copy` (no checkpoint could be kept), `place` (somebody is not in a Pokémon Center), `same` (nothing to
  bring), `apart` (each story has scenes the other lacks: that is for Reunite), `early`, `full` (no room in the bag), `invalid`, and the ones
  every trade has.
- **What is not copied**: marks of ground items, and of gifts without the gift; each such mark follows `lua/lib/coop/continue_marks.lua`.

## Voice

Voice travels over UDP, beside the TCP room line, through the relay's own voice forwarder (`server/voice.mjs`): the TCP line
hands out a token, the UDP socket carries Opus packets between the seats of one room. The forwarder never reads, logs or
stores a payload; the payload is encrypted end to end and the header below stays plaintext.

Defaults the client follows: voice is **off** when a room opens; joining it is the player's choice, then the microphone is
open (push-to-talk is an option); in a Local game there is voice **only between players on different devices** (a Wi-Fi or hotspot
join), see "Voice in a Local game" below; two windows on one computer never send `voice`.

### TCP messages (on the room line)

| `t` | Direction | Fields | Meaning |
|---|---|---|---|
| `voice` | client to server | none | Join the voice chat. Asking again while in it revokes the old token and issues a new one (for a network change: the new address binds the new token). |
| `voice` | client to server | `off: true` | Leave the voice chat. |
| `voice` | server to client | `token` (32 hex chars), `port`, `seat` | Joined: send UDP to the relay's host on `port` with this token. A forwarded peer message never carries `token`, so the client tells the two apart. |
| `voice` | server to client | `queued` | The server's voice slots are full; this is the place in the queue. A slot is granted (a `voice` with `token`) when one frees up; the queue is renumbered on every change. |
| `voice` | server to client | `off: true`, `why` | Out of the voice chat: `off` (asked), `idle` (no voice packet for the idle limit) or `same_device` (Local game relay, see below). |
| `voice_peer` | server to client | `seat`, `on` | Another seat of the room joined (`on: true`) or left (`on: false`) the voice chat. |
| `error` | server to client | `code: no_voice` | This relay runs without voice (`VOICE=off`). Without a room: `not_in_room`. |

Leaving the room or closing the line takes the seat out of the voice chat and revokes its token.

### UDP packets

All integers big-endian. Client to forwarder:

| Bytes | Field |
|---|---|
| 1 | version, `1` |
| 1 | type: `0x01` audio (forwarded), `0x02` hello (answered, not forwarded: binds the address, proves UDP works and keeps a NAT mapping open) |
| 16 | the token, raw bytes |
| 2 | `seq`, the sender's packet number (wraps at 65536) |
| rest | audio: one Opus packet (the encrypted payload); hello: nothing, or the 8-byte number the forwarder asked back |

Forwarder to client: version `1`, type `0x81` (audio from `seat`) or `0x82` (hello acknowledged, with the client's own
`seat`), 1 byte `seat`, 2 bytes `seq`, then the payload. An `0x82` with 8 more bytes means "not yet: say hello again with this number". The seat is the sender's seat now (a promoted host is seat 0).

Rules the forwarder enforces:

- A packet with an unknown token, a bad version or type, or shorter than its header is dropped without an answer (no
  reflection, no amplification). Over 512 bytes, dropped.
- **Return address.** A hello from an address that has not proved it reads what is sent to it is answered with a number (8 bytes, a keyed
  hash of the token, the address and the port under a secret of that run: nothing is stored). The client repeats it in its next hello, at
  once, and gets a plain `0x82`: voice works. Until then no voice goes to that address and none is taken from it, and the 13-byte answer
  is shorter than the 20-byte hello. A client that gets no plain `0x82` says hello every 500 ms, with the number if it has one. The Local
  game's relay asks for no number: its `0x82` is always plain.
- A token is bound to the first address and port that proved so; packets with that token from anywhere else are dropped. After a
  network change the client asks `voice` again for a new token.
- An audio packet reaches the other seats of the same room that have a token and a proved address; never the sender, never another room.
- Rate cap per seat: a token bucket of 60 packets per second (burst 25) and 16,000 bytes per second; packets over it are
  dropped. 20 ms Opus at 32 kbit/s is 50 packets and about 3,100 bytes per second.
- When nobody in a room has spoken and no game message has gone in it for 10 minutes, its seats are released (`voice` `off` `why: idle`);
  hellos and `ping` do not count. A player who only listens keeps the voice. The other half of the idle rule (no game input for
  10 minutes) is the client's to apply, since the relay cannot see input: it sends `voice` `off`. Both limits are settings.
- At most 400 voice seats per server; requests beyond that wait in the queue.

### Voice in a Local game

The in-app relay (`portal/project/relay.gd`) carries the same voice protocol, with a UDP socket beside its TCP port (the same port number
when it is free; the `voice` reply's `port` says which). It is there only in Local-game mode (`single_room_join`) and answers `voice`
itself instead of forwarding it. It grants a token only while the room has a seat that dials from another device; otherwise it answers
`voice` with `off: true, why: "same_device"`, so two windows of one computer never get voice. The caps are the online forwarder's (size,
per-seat packet and byte rates, idle release, room-scoped, payload opaque), and a token is bound to the first address that uses it.
Voice stays off until the player turns it on, and it is marked Experimental.

### Server settings

`VOICE=off` runs the relay without a forwarder (`voice` is answered with `no_voice`). `VOICE_PORT` is the UDP port, by default
the same number as the TCP `PORT`; the host must let UDP through on it. The Local game's own relay has a forwarder of its own (see above).

### Codec (client)

Opus (libopus 1.6.1, in the portal's native extension: `VoiceEncoder`, `VoiceDecoder`, `VoiceCodec`), 48 kHz mono, VOIP mode,
32 kbit/s, 20 ms frames, complexity 5, in-band FEC on with a 10 % expected loss, DTX off (the client's own voice gate decides
when to send). The encoder resamples the capture bus's rate (usually 44.1 kHz) to 48 kHz. A lost packet is rebuilt from the
next packet's FEC, or concealed when that one is lost too.

**Talk spurts.** The voice gate sends nothing while it is closed, so a pause leaves no gap in `seq` and no timestamp: a receiver cannot
tell it from a late packet. The first packet of every talk spurt after the first therefore carries a `seq` 16 higher than the
previous packet's (the sender skips 16 numbers; the 32-bit counter of the encryption skips with it, so no nonce repeats). A receiver
reads a jump of 8 or more as the start of a spurt: it conceals nothing for the skipped numbers, does not count the wait as lateness,
and plays the old spurt's queued frames out first. A loss burst of 8 or more packets reads the same way, which is harmless.

### Encryption of the payload

The relay and the forwarder carry ciphertext only. The cipher is XChaCha20-Poly1305, key agreement is X25519, both from Monocypher
4.0.2 (class `VoiceCrypto` in the native extension). Each player draws, when it joins the voice chat, a secret X25519 key and a
random 32-byte **sending key**. Every packet that player sends is sealed with its sending key; the other seats learn that key
through the room line, sealed under the secret they share with that player.

Messages on the room line, `t: "vc"` (a game-layer message: the relay forwards it untouched, to every other seat in a pair or trio
room; a trio relay adds `from`, which the receiver trusts over the claimed `seat`). Ignored by a client that is not in the voice chat.

| `k` | Fields | Meaning |
|---|---|---|
| `pk` | `seat`, `pk` (64 hex chars) | My X25519 public key. Sent when I join the voice chat, and again when somebody joins it or when I hear a public key I had not heard (so a newcomer gets it before the key sealed to it). |
| `key` | `seat`, `to`, `n` (48 hex, the nonce), `c` (96 hex, 32 B key + 16 B tag) | My sending key, sealed for seat `to` under the BLAKE2b hash of the X25519 shared secret and both public keys; the associated data is `"vck" || from || to`. A seat answers a new `pk` with one. |
| `in` | `seat` | "My player touched the game", at most every 30 s: the input half of the idle rule (no game input from any player of the room for 10 minutes and every client leaves the voice chat). |

An audio packet's payload (the part after the 5-byte forwarder header) is `hi16 || ciphertext || tag`: `hi16` is the high half of a
32-bit packet counter (the header's `seq` is the low half), the nonce is 24 zero bytes with `hi16 || seq` in the last four, the
associated data is `version || seq || hi16` (the header fields the forwarder reads, so changing one breaks the tag), the key is the
sender's sending key. A packet that fails its tag, or comes from a seat whose sending key has not arrived, is dropped like a lost
one (the jitter buffer rebuilds the frame from the next packet's FEC). A packet is 18 bytes longer than its Opus frame, inside the
forwarder's 512-byte cap.

What it protects: the relay operator, the network and anyone who is not in the room cannot hear the call. A player in the room can
(they hold the room code, which is the secret of the room), and the room line itself is not encrypted (a relay operator could swap
public keys and listen; the transport is as trusted as the TCP line is). It is end-to-end between the players of a room, not
against a hostile relay that actively substitutes keys.
