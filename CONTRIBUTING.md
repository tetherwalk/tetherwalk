# Contributing

Thanks for helping. Everything about the project is documented in [docs/](docs/README.md); documentation lives in `docs/` only.

## Prerequisites

- **Git** and **Node.js** 20 or newer (the relay, the tools and most tests).
- **Lua 5.4** with `luac` (the mod and its tests).
- **Godot 4.7** (the portal) and, to build the emulator extension, a C/C++ toolchain with CMake, Ninja and Python 3 (on Debian or Ubuntu: `apt install build-essential cmake ninja-build python3 curl`).
- A ROM dump is needed only for the game-level tests; see "Tests that need a ROM". Never commit it.

## Get the code

```sh
git clone https://github.com/tetherwalk/tetherwalk.git
cd tetherwalk
```

## Run the tests

These suites run without a ROM:

```sh
lua lua/test/run.lua                  # the Lua mod
node --test server/*.test.mjs         # the room relay
node --test tools/*.test.mjs          # the tools
node --test portal/*.test.mjs         # the portal's page logic (some tests need Godot)
./check.sh                            # all of the above that your installed tools allow, plus syntax and line-ending checks
GATE_PREP=0 ./check.sh                # the same without first building the native extension and the test host (that build takes several minutes)
```

`./check.sh` skips a block, with a warning, when its tool is not installed, so it is the best single command before a pull request.

### Tests that need a ROM

Set `COOP_ROM` to the path of your own dump of a supported game (see [the release notes](RELEASE-alpha.md) for the accepted SHA-1 values); `./check.sh` then adds the game-level checks.

## Run the portal

The portal is a Godot 4 project in `portal/project/` with mGBA built in as a native extension:

```sh
sh portal/build.sh                    # builds the extension into portal/project/bin/ (first run downloads and verifies mGBA)
godot --path portal/project           # runs the portal
```

`sh portal/build.sh --linux` builds for Linux; the other targets are `--windows` and `--android` (`portal/export.sh` makes the packages). `portal/build.sh` documents the targets and their toolchains at the top of the file. The first run of the project imports its assets, which takes a moment.

### macOS on Apple silicon

Build from source in a native ARM64 shell with Xcode Command Line Tools (including the macOS SDK), CMake, Ninja, Python 3, curl and `shasum` or `sha256sum`. Use native ARM64 builds of Node.js and Godot 4.7. Set `GODOT` to the executable inside the app:

```sh
export GODOT="/Applications/Godot.app/Contents/MacOS/Godot"
sh portal/build.sh
sh portal/native-stamp.sh --check macos
"$GODOT" --headless --path portal/project --import
node --test portal/run-lua.test.mjs    # exercises the extension without a game ROM
"$GODOT" --path portal/project         # opens the portal without a ROM
```

Each checkout caches dependencies and build files under `~/Library/Caches/coop-portal` (override with `COOP_PORTAL_CACHE`). Intel Macs and Rosetta are not supported. No macOS `.app` is distributed.

**What was tested.** The portal built and its UI opened natively on an M1 Mac. M2, M3, M4 and newer chips are untested. The tested binary listed macOS 26.0 as its minimum, not necessarily the minimum for other builds. Earlier macOS versions are untested.

Gameplay checks used a temporary copy with the relay bound only to `127.0.0.1`. That restriction is not in the shipped code. A solo game was saved and resumed, and an automated test connected two mGBA instances to the same room on that Mac. These checks did not cover extended play by two people, LAN play or cross-platform play.

## Security problems

Do not post details in a public issue. Use GitHub's private vulnerability report (the repository's Security tab) if it is enabled; otherwise open an issue that only says you have a security problem, and what it concerns, without the details.

## Open an issue or a pull request

- **Bug:** open a GitHub issue and say the game, language and the SHA-1 of your dump. **Idea or question:** open a GitHub Discussion.
- **Pull request:** branch from `main`, keep it small, run the checks above, and describe what changed and why. Every pull request is
  reviewed before it is merged.
- **Conduct:** everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).

## Rules

1. **Licence.** Everything you contribute is licensed under **GPL-3.0-or-later**, the same as the project ([LICENSE](LICENSE)).
   There is no contributor licence agreement.
2. **Sign-off.** End each commit message with `Signed-off-by: Your Name <you@example.com>` (`git commit -s`), certifying the
   [Developer Certificate of Origin](https://developercertificate.org/).
3. **Never attach or commit a ROM, a save file, a game patch or a link to where one can be had** to an issue, a pull request, a
   commit or a comment. They will be deleted.
4. **No game assets and no game text.** Nothing extracted from a ROM may be committed (the project carries only the names of moves and
   items as labels and a few short functional lines, see [DISCLAIMER](DISCLAIMER.md); do not add more). Addresses and structure names from the
   [pret](https://github.com/pret) projects may be used as reference; their code may not be copied. ROM addresses live in `lua/data/`, not in `lua/lib/`.
5. **Style.** English only: code, comments, documents and commit messages. Comments say what a module is for and why a non-obvious value or
   offset is what it is, not what the next line does. The app's translations live in `portal/project/lang/`; a new text goes through
   `Lang.t("...")` and `node portal/lang.mjs check` must pass. Match the surrounding code's formatting.
6. **No money.** No donation, sponsor or payment links, and no paid features.
7. **Stay faithful to the original games.** Changes should keep the essence of the originals; see [docs/design-principles.md](docs/design-principles.md).
8. **Documentation lives in `docs/`.** The root files (README, CONTRIBUTING, CODE_OF_CONDUCT, DISCLAIMER, PRIVACY, the release notes) are the only exceptions; do
   not add other documentation files.
