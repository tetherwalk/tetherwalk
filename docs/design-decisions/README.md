# Design decisions

Short notes on the choices that shape the code, each with its context, the alternatives and what it costs. For the product principles see
[design-principles](../design-principles.md); for how the parts fit see [architecture](../architecture.md).

| Note | Decision |
|---|---|
| [001](001-runtime-patch-and-mailbox.md) | Patch the game in memory at runtime and talk to it through a RAM mailbox |
| [002](002-one-mod-generated-rom-data.md) | One mod for every ROM, driven by generated per-ROM data |
| [003](003-two-relays-one-test-suite.md) | Two relay implementations that share one protocol and one test suite |
| [004](004-virtual-cable-pair-battles.md) | Pair battles reuse the game's own link multi battle over a virtual cable |
| [005](005-one-commit-public-history.md) | One-commit public history cut from an allow-list |
