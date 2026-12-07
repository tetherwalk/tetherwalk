#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

. "$(dirname "$0")/android-common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TEST="${1:?TEST_APK}"; NEW="${2:?NEW_APK}"; OLD="${3:?OLD_APK}"
ROM="${4:-$HOME/roms/Emerald-USA.gba}"
STATE="${5:-$ROOT/.local-bpee/states/littleroot.ss0}"
SHA=f3ae088181bf583e55daf962a92bb46f4f1d07b7
FILES=/data/data/$PKG/files
say "== A6 save, update over $(basename "$OLD") -> $(basename "$NEW"), My games, on $AVD"
node "$ROOT/tools/device-smoke/png-state.mjs" "$STATE" "$SCRATCH/bench.raw" || exit 2
emu_start || exit 2
adb uninstall $PKG >/dev/null 2>&1
adb install "$TEST" >/dev/null || { say "  FAIL  install of the test APK"; exit 2; }
adb shell pm clear $PKG >/dev/null
adb shell mkdir -p $FILES/roms && adb push "$ROM" $FILES/roms/$SHA.gba >/dev/null
adb push "$SCRATCH/bench.raw" $FILES/bench.raw >/dev/null
own_files $FILES
launch "--smoke=save-make,--smoke-state=$FILES/bench.raw"
check "A6 the game loaded the bench state" wait_log "SMK-STATE true" 240
check "A6 START > SAVE wrote the game into the battery file" wait_log "SMK-SAVE ok" 420
adb shell am force-stop $PKG; sleep 3
PULL="$SCRATCH/saves-made"; rm -rf "$PULL"; mkdir -p "$PULL"
adb pull $FILES/saves/. "$PULL/" >/dev/null
check "A6 the save files were made ($(ls "$PULL" | tr '\n' ' '))" sh -c "ls '$PULL'/*.sav '$PULL'/*.slots.json"

say "-- the previous build gets the save"
adb uninstall $PKG >/dev/null 2>&1
check "A6 install previous build" adb install "$OLD"
launch
check "A6 previous build reaches the lobby" wait_log "\[portal\] lobby" 120
adb shell am force-stop $PKG; sleep 2
adb shell mkdir -p $FILES/roms $FILES/saves && adb push "$ROM" $FILES/roms/$SHA.gba >/dev/null
adb push "$PULL/." $FILES/saves/ >/dev/null
own_files $FILES
sums() { adb shell "cd $FILES && find saves roms -type f | sort | xargs sha256sum" | tr -d '\r'; }
BEFORE="$(sums)"; printf '%s\n' "$BEFORE" | sed 's/^/    /'

say "-- the new build over it"
check "A6 install new build over the old one (-r)" adb install -r "$NEW"
AFTER="$(sums)"
check "A6 the ROM and the save files are byte-identical after the update" [ "$BEFORE" = "$AFTER" ]
launch
check "A6 new build reaches the lobby over the old data" wait_log "\[portal\] lobby" 120
sleep 10
check "A6 new build alive" alive
check "A6 no crash over the old data" no_crash
adb shell am force-stop $PKG; sleep 2

say "-- My games on the new code"
check "A6 install test APK over it (-r, same key)" adb install -r "$TEST"
launch "--smoke=my-games"
check "A6 My games lists the saved game" wait_log "SMK-GAMES cards=[1-9]" 240
adb logcat -d | grep "SMK-GAMES" | sed 's/.*SMK-GAMES/    SMK-GAMES/' | sort -u
check "A6 Continue on the card started the game" wait_log "SMK-GAMES played core=true" 240
check "A6 no crash" no_crash
say "== A6: $FAILS failed"
exit "$FAILS"
