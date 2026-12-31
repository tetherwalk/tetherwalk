# Room relay

The Node relay that connects the players of a co-op room. Plain TCP, one JSON message per line, plus an optional UDP voice
forwarder on the same port number. It uses only Node's standard library (Node 22 or newer): there is no `npm install`. Rooms live in
memory; nothing is written to disk unless `STATE_FILE` is set. The wire protocol is in [`docs/protocol.md`](../docs/protocol.md).

## Run

```sh
node server/index.mjs [port]          # TCP and UDP on 0.0.0.0:7777 by default
node server/healthcheck.mjs [host] [port]   # exit 0 when the relay answers ping with pong
```

Container (read-only root filesystem, handles SIGTERM):

```sh
docker build -t coop-relay server
docker run -d --restart unless-stopped --read-only --cap-drop ALL --security-opt no-new-privileges \
  --memory 1g -e EXEMPT_LOOPBACK=0 -p 7777:7777 -p 7777:7777/udp --name coop-relay coop-relay
```

The host must let TCP and UDP through on the port. Voice needs the UDP port.

## Configuration

All settings are environment variables and optional. A value of `0` turns a limit off. Loopback addresses are exempt from
the per-address limits unless `EXEMPT_LOOPBACK=0`. Set it on a public server, the container included: the relay has its own TLS
listener, so no front is needed, and behind one on the same machine everybody arrives as `127.0.0.1` with no limit at all. A public
relay (`CODE_LENGTH` above 4 or `VIEW_KEY=required`) warns once in its log while the exemption is on.

| Variable | Default | Meaning |
|---|---|---|
| `PORT`, `HOST` | `7777`, `0.0.0.0` | TCP listen address (the first command-line argument overrides `PORT`). |
| `PLAIN_HOST` | same as `HOST` | Listen address of the port without TLS only. `127.0.0.1` on a public server: players can then only come in over TLS. |
| `VOICE`, `VOICE_PORT` | on, same as `PORT` | `VOICE=off` runs without the voice forwarder; `VOICE_PORT` is its UDP port. It asks for a 4 MiB receive buffer: on Linux the host needs `net.core.rmem_max` of at least 4194304 (often 212992), else a busy server loses voice packets; the log says so at start. |
| `TLS_CERT`, `TLS_KEY`, `TLS_PORT` | off, off, 7778 | Both files set: a TLS listener (same protocol, same rooms) on `TLS_PORT`, next to the plain port. The files are read again when they change. |
| `CODE_LENGTH` | 4 (container 6) | Characters in a room code. |
| `MIN_PROTO` | 0 | Oldest protocol version that may create or join; `update_required`. |
| `VIEW_KEY` | unset (container `required`) | Require the seat secret on `view`; `view_denied`. |
| `MAINTENANCE` | unset | `1` refuses new rooms; `SIGUSR2` switches it at run time; `maintenance`. |
| `MAX_CONNS` | 6000 | Connections altogether; `server_busy`. |
| `MUTE_S` | 300 | Drop a non-viewer that has sent nothing for this long; closed. |
| `BAD_JOINS_MAX_LOCK_S` / `GUESS_GLOBAL_MAX` | 900 / 200 | Longest guessing lockout; wrong codes per window, all addresses, before one miss locks an address; `too_many_attempts`. |
| `MAX_TOTAL_MB` | 32 | Queued deliveries and unread bytes of all rooms together; past it only a seat already holding over 4 KB (or a reader over 64 KB behind) is turned away. |
| `STATE_FILE` | unset | The rooms (codes, seat secrets, pending deliveries) are kept in this file (mode 0600, needs a writable directory) and the next start takes them back, after an orderly stop or a crash. It is written within 1 s of a delivery, a confirmation, a new room or a new seat secret, within 15 s of other changes, and on SIGTERM/SIGINT (a large file is written less often, at most 4 MB a second on average; an operator's close does not wait for that); after a crash delivery ids skip 1,000. A file older than 24 h (`ROOM_TTL_H`) is ignored. It also holds, for 24 h, for each room the operator closed, its code and the key hash of its pair, so that a restart neither brings the room back nor lets the pair make it again; `admin.mjs close` answers once that is on disk, and says so when it could not be. |
| `HEALTH_PORT` / `HEALTH_HOST` | unset / 127.0.0.1 | `GET /health`: counts only. |
| `ADMIN_SOCKET` | unset (deploy/compose.yml `/state/admin.sock`) | A Unix socket, mode 0600, for the operator on the same machine: `node admin.mjs list` (room code, seats taken, viewers, waiting deliveries, seconds quiet) and `node admin.mjs close <code>`. No network port, no address, name or content. With the container: `relay.sh rooms`, `relay.sh close <code>`. |
| `MAX_ROOMS` | 1000 | Open rooms (`server_busy` past it). |
| `MAX_ROOMS_PER_IP` | 64 | Rooms one address may hold (an IPv6 address counts by its /64, here and in the other limits). At the cap, the room empty the longest makes way if it has been empty 10 minutes and no delivery waits in it. |
| `MAX_CONNS_PER_IP` | 256 | Connections one address may hold. |
| `MAX_SLOTS_PER_IP` | 64 | Voice seats one address may hold (0: no limit). |
| `MAX_MSG_PER_SEC` | 400 | Sustained messages per second per connection (a burst of twice that is allowed). |
| `MAX_LINE` | 65536 | Longest line, in bytes. |
| `IDLE_S` | 120 | A connection silent for this long is closed. |
| `NO_ROOM_S` | 60 | A connection in no room and watching none for this long is closed, pings or not (never later than `IDLE_S`). |
| `ROOM_IDLE_MIN` | 120 | A room with a seat connected but no game message for this long: its connections are closed and the room is kept empty (`ROOM_TTL_H`). |
| `ROOM_TTL_H` | 24 | How long a room with no connected seat is kept for its players to return. |
| `BAD_JOINS_MAX`, `BAD_JOINS_WINDOW_S` | 20, 60 | Wrong room codes allowed per address in the window; past it joins and views are refused for the same time. |
| `BAD_MESSAGES_MAX` | 20 | Malformed lines in a row before the connection is dropped. |
| `MAX_QUEUE_ITEMS`, `MAX_QUEUE_KB` | 2000, 1024 | Unconfirmed deliveries kept per seat. |
| `MAX_BACKLOG_KB` | 4096 | Bytes waiting on one socket before the slow socket is closed. |
| `MAX_SLOTS` | 400 | Voice seats on the whole server; further requests wait in a queue. |
| `STATS_S` | 60 | Seconds between counters lines in the log (no address or room code in them). |

The error codes each limit produces are listed in "Public-server limits" in `docs/protocol.md`.

## Tests

```sh
node --test server/*.test.mjs
COOP_RELAY=godot GODOT=<godot console executable> node --test server/    # the same tests against the portal's in-app relay
```

`contract.test.mjs` needs a Lua 5.4 interpreter (`LUA` or `lua5.4` on the path) and is skipped without one.

`node server/load.mjs [rooms ...]` measures how many rooms one relay carries on this computer: the delay between two players and the relay's CPU
and memory, with a relay of its own on a loopback port and the players in other processes (`SCENARIO=voice|picture`, `SECONDS`, `BREAK=1`;
see the head of the file).
