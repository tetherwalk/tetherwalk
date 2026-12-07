# 004. Pair battles over a virtual cable

## Context
Two humans must fight together against two trainers. Writing a new battle engine would mean re-implementing thousands of rules and would never match the original game.

## Decision
- Use the game's own link multi battle (the one its battle facility offers). It already splits the party (each human controls three Pokémon), assigns controllers, waits for both players to choose a turn and exchanges the parties at the start.
- Replace the missing serial cable with a virtual one. The link function that the game calls each frame is redirected to the mailbox: the command the game prepared goes to an outgoing queue and returns as received from the player itself, and the partner's command, delivered by Lua from the network, arrives as received from them.
- The player's id comes from the mailbox instead of the serial register, and everything else (player exchange, blocks, closing) stays the game's own code.
- Add what that mode does not do: starting from a trainer on the map, opponents, prize money, defeated flags, experience and items, and the script that runs afterwards.

## Alternatives considered
- **A custom battle engine.** Large, never faithful, and a source of lasting bugs.
- **One player controls the whole team.** Does not give real co-op.
- **Sending every game state change.** Needs a deep model of the engine; sending only link commands lets both games compute the same result.

## Consequences
- Battles are deterministic given the same commands, so the two games agree by construction, not by comparing results.
- Every failure of the link (a partner leaving, a stalled heartbeat) is a failure of a cable, so the lock-ups are handled in one place: a stuck battle is ended and a message tells the partner.
- The feature depends on addresses inside the link code, which are generated per ROM (see [002](002-one-mod-generated-rom-data.md)).
- Single battles are not pair battles and use other rules; the Extreme+ difficulty plays only in pairs.
