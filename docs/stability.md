# Stability labels

Labels describe how well a game or feature is proven, not how finished it is. Evidence behind them is in [testing.md](testing.md).

**No two people have played a full game from start to credits yet.** Beta means that automated tests pass: a program drives two emulated
games through story scripts, key battles, disconnects and forced closes. They do not play the whole game as a person would, and they say
little about real phones and networks.

| Label | Meaning for a player | Criteria |
|---|---|---|
| Stable | Real pairs finished this game on real devices without losing a save | At least 3 independent pairs report a finished game and none lost a save |
| Beta | Passes the automated tests; no person has played it start to finish yet | Automated suites green, no known softlock on the main story |
| Experimental | Works in the tests that exist, but they are partial or the main path was not tried by people | Anything else that is offered |
| Not offered | Built and hidden | Not selectable in the app |

No game or feature is labelled Stable yet.

## Games

| Game | Label | Notes |
|---|---|---|
| Emerald (English) | Beta | |
| FireRed (English, revision 0) | Beta | |
| LeafGreen (English, revision 0) | Beta | |
| Radical Red 4.1 | Beta | Arena battles and Extreme+ are not yet trusted |
| FireRed and LeafGreen revision 1 | Experimental | Short triage tests only |
| Spanish, French, German and Italian dumps | Experimental | |

## Features

| Feature | Label |
|---|---|
| Challenge rules and profiles, Soul Link, leash (tether) | Beta |
| Solo games and save slots, new-game flow, comfort options | Beta |
| Speed x2-x4 | Experimental |
| Phone as controller | Experimental |
| Three players | Experimental |
| Extreme+, randomizer | Experimental |
| OBS view and streamer panel, achievements, game controllers, one-window view | Experimental |
| Voice chat (PC only for now), Android build | Experimental |
| Windows build, from the release after 0.1.0-alpha.1 | Experimental |
| Online rooms | Not offered |

**Windows.** 0.1.0-alpha.1 was tried on one Windows PC. The package of the release after it has only been started on Linux with Wine, so
the app on a real Windows PC, and playing from two homes there, are still to be tried. If you use it and something fails, please report it.

A label moves up only with evidence of the kind its criteria name, mainly real pairs finishing games on real devices.
