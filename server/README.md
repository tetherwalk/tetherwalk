# Room relay

The Node relay that connects the players of a co-op room. Plain TCP, one JSON message per line, plus an optional UDP voice
forwarder on the same port number. It uses only Node's standard library (Node 22 or newer): there is no `npm install`. Rooms live in
memory and nothing is written to disk. The wire protocol is in [`docs/protocol.md`](../docs/protocol.md).

## Run

```sh
node server/index.mjs [port]          # TCP and UDP on 0.0.0.0:7777 by default
node server/healthcheck.mjs [host] [port]   # exit 0 when the relay answers ping with pong
```

Container (read-only root filesystem, handles SIGTERM):

```sh
docker build -t coop-relay server
docker run -d --restart unless-stopped --read-only --cap-drop ALL --security-opt no-new-privileges \
  --memory 256m -p 7777:7777 -p 7777:7777/udp --name coop-relay coop-relay
```

The host must let TCP and UDP through on the port. Voice needs the UDP port.

## Configuration

All settings are environment variables and optional. A value of `0` turns a limit off. Loopback addresses are exempt from
the per-address limits unless `EXEMPT_LOOPBACK=0` (set it behind a local proxy).

| Variable | Default | Meaning |
|---|---|---|
| `PORT`, `HOST` | `7777`, `0.0.0.0` | TCP listen address (the first command-line argument overrides `PORT`). |
| `VOICE`, `VOICE_PORT` | on, same as `PORT` | `VOICE=off` runs without the voice forwarder; `VOICE_PORT` is its UDP port. |
| `MAX_ROOMS` | 1000 | Open rooms (`server_busy` past it). |
| `MAX_ROOMS_PER_IP` | 5 | Rooms one address may hold. |
| `MAX_CONNS_PER_IP` | 30 | Connections one address may hold. |
| `MAX_MSG_PER_SEC` | 400 | Sustained messages per second per connection (a burst of twice that is allowed). |
| `MAX_LINE` | 65536 | Longest line, in bytes. |
| `IDLE_S` | 120 | A connection silent for this long is closed. |
| `ROOM_IDLE_MIN` | 30 | A room with all seats connected but no game message for this long is closed. |
| `ROOM_TTL_H` | 24 | How long a room with no connected seat is kept for its players to return. |
| `BAD_JOINS_MAX`, `BAD_JOINS_WINDOW_S` | 8, 60 | Wrong room codes allowed per address in the window; past it joins are refused for the same time. |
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
