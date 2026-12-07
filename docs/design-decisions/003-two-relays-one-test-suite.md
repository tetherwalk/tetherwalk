# 003. Two relays, one protocol, one test suite

## Context
Two players need a rendezvous point that passes their messages. A standalone server fits online play. But the alpha plays on a local network
(a phone's hotspot or home Wi-Fi), where asking players to run a Node server is unacceptable, and the portal already runs on both devices.

## Decision
- `server/server.mjs` is the standalone relay (Node), written first and hardened for public use: limits per address, rate limits, bounded queues, idle-room cleanup.
- `portal/project/relay.gd` is a port of it inside the app. The device that creates a Local game is its own relay.
- Both follow the one protocol in [protocol](../protocol.md). The relay forwards game messages untouched and keeps no accounts and no state beyond the open rooms.
- The relay tests (`server/*.test.mjs`) define the behaviour, and the in-app relay must pass the same ones.
- The public-server limits belong to the Node relay only; the in-app relay serves one trusted pair and applies none.

## Alternatives considered
- **Only the Node server.** Simplest to maintain, but a local game would need a computer and a command line.
- **Peer to peer with no relay.** Pairing, reconnection and a third player or a viewer are easier with a room that both sides dial.
- **Rewrite the server in another language.** Considered only for its performance; the relay is not a bottleneck at the traffic of a pair (about 1 KB/s per room).

## Consequences
- A protocol change is made twice and proven twice; sharing the tests is what keeps the two from diverging.
- The in-app relay is deliberately weaker than the public one; it must not be exposed to the internet.
- Because game messages pass through untouched, the relay never needs to change when a game feature does.
- Online play can reuse the Node relay without a new protocol.
