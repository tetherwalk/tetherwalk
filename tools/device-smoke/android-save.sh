#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

. "$(dirname "$0")/android-common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APK="${1:-$SCRATCH/Tetherwalk-smoke-hook.apk}"
ROM="${2:-$HOME/roms/Emerald-USA.gba}"
STATE="${3:-$ROOT/.local-bpee/states/littleroot.ss0}"
SHA=f3ae088181bf583e55daf962a92bb46f4f1d07b7
FILES=/data/data/$PKG/files
say "== A4b save while playing survives force-stop, on $AVD with $APK"
node "$ROOT/tools/device-smoke/png-state.mjs" "$STATE" "$SCRATCH/bench.raw" || exit 2
emu_start || exit 2
adb uninstall $PKG >/dev/null 2>&1
adb install "$APK" >/dev/null || { say "  FAIL  install of the test APK"; exit 2; }
say "  ok    installed test APK"
adb shell pm clear $PKG >/dev/null
adb shell mkdir -p $FILES/roms && adb push "$ROM" $FILES/roms/$SHA.gba >/dev/null
adb push "$SCRATCH/bench.raw" $FILES/bench.raw >/dev/null
own_files $FILES
launch "--smoke=save-make,--smoke-state=$FILES/bench.raw"
check "A4b the game loaded the bench state" wait_log "SMK-STATE true" 240
check "A4b START > SAVE wrote the game into the battery file (the sector signature)" wait_log "SMK-SAVE ok" 420
adb logcat -d | grep -E "SMK-(PRE|SAVED|SAVE) " | sed 's/.*\] //' | sort -u
MADE=$(adb logcat -d | grep "SMK-SAVED" | tail -1 | sed 's/.*SMK-SAVED //' | tr -d '\r')
adb shell ls -l $FILES/saves/ | sed 's/^/    /'
adb shell am force-stop $PKG
sleep 3
check "A4b the app is gone after force-stop" sh -c "! adb shell pidof $PKG | grep -q ."
launch "--smoke=save-resume"
check "A4b relaunch: CONTINUE loaded the slot to the overworld" wait_log "SMK-RESUME done" 420
RES=$(adb logcat -d | grep "SMK-RESUME overworld" | tail -1 | sed 's/.*SMK-RESUME //' | tr -d '\r')
say "    saved game : $MADE"
say "    resumed    : $RES"
check "A4b the resumed game equals the saved one (overworld, money 12345, map and position)" sh -c "[ -n '$MADE' ] && [ '$MADE' = '$RES' ] && echo '$RES' | grep -q 'money=12345'"
check "A4b no crash" no_crash
say "== A4b: $FAILS failed"
exit $FAILS
