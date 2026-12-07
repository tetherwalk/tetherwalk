# 001. Runtime patch and a RAM mailbox

## Context
The mod must change how a commercial game behaves (hold back a cutscene while the partner is away, draw the partner, run a battle with two humans)
without shipping any part of the game. Lua in mGBA's scripting engine can read and write memory but runs between frames, which is too coarse for
some work: a function must run at an exact point in the game's own frame, or a check must happen before a one-time scene starts.

## Decision
- The `.gba` file on disk is only read. The mod writes into the in-memory copy that mGBA holds.
- Small C functions compiled to Thumb run inside the game: they are written into an unused area of the in-memory ROM, called from a few hook instructions and from the game's main callback.
- Lua and those functions exchange commands and events through a block of free RAM (the mailbox). Its layout is defined once in `patches/mailbox.h` and mirrored in `lua/lib/mailbox.lua`; a unit test checks that the two agree.
- Before writing, the loader compares every site with the original bytes it expects and refuses to install on any mismatch.

## Alternatives considered
- **Patch the ROM file (an IPS or BPS patch).** Distributing a patched game is a legal and trust problem, and a file that is no longer the original cannot be verified. Rejected.
- **Lua only.** Simple, but it cannot hook a point inside a frame, so scenes could not be held back reliably.
- **Fork the emulator.** Gives full control but ties the project to a private emulator build; mGBA is used as it is.
- **A function-call interface instead of a mailbox.** It would need a stable calling convention across emulator and game; a plain memory block needs only reads and writes both sides already have.

## Consequences
- The same ROM stays usable as a normal game, and a wrong or altered ROM is detected rather than corrupted.
- Every hook site needs its expected original bytes per ROM (see [002](002-one-mod-generated-rom-data.md)).
- The mailbox layout is a contract with two implementations; the layout test is the guard against them drifting apart.
- A checkpoint load rewrites the in-memory part again, so the loader must be able to install more than once.
