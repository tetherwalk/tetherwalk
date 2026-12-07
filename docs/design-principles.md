# Design principles

The principles below shape what Tetherwalk does and what it leaves out. Disagreement with any of them is welcome in GitHub Discussions.

1. **Bring your own game.** The mod needs a ROM the player dumped from their own cartridge. No ROM, game patch, game asset or save file is distributed.
2. **The ROM file is never modified.** All changes are applied at runtime, in memory, while the game runs. The same ROM stays usable as a normal game.
3. **Stay close to the original games.** Co-op adaptations should not feel like pressure on the player; where the mod must change a mechanic, it prefers the engine's own functions over invented ones.
4. **Real co-op.** Both players take part in the story, battles and decisions; neither one carries the other.
5. **Stability labels describe evidence, not completeness.** *Beta*, *Experimental* and *Not offered* say how well proven a feature is. Nothing is labelled *Stable* until real pairs have finished a game on real devices. See [stability.md](stability.md).
6. **Every built feature ships with an honest label.** Weakly tested features are offered as Experimental instead of being hidden, so players can try them knowing the risk.
7. **Local first.** In the alpha the two devices connect directly on a local network. Online rooms stay hidden until they have been tried on real networks. Voice chat stays on the local network and never reaches a server.
8. **Privacy by default.** There are no accounts and no telemetry. A crash report is plain text that the player reads and copies; the app never sends anything on its own.
9. **Feedback through public channels.** Bugs go to GitHub Issues, ideas and objections to GitHub Discussions.
10. **Open source.** The code is licensed GPL-3.0-or-later. Everything in the repository is in English; the app has an English base and translations, and machine-translated texts are marked as such in the app.
