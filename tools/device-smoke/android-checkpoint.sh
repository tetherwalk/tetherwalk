#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

. "$(dirname "$0")/android-common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APK="${1:-$SCRATCH/Tetherwalk-smoke-hook.apk}"
ROM="${2:-$HOME/roms/Emerald-USA.gba}"
STATE="${3:-$ROOT/.local-bpee/states/littleroot.ss0}"
SHA=f3ae088181bf583e55daf962a92bb46f4f1d07b7
FILES=/data/data/$PKG/files
fp() { adb logcat -d | grep "$1 " | tail -1 | sed "s/.*$1 //" | tr -d '\r'; }
say "== A4c checkpoint made while playing survives force-stop and loads, on $AVD with $APK"
node "$ROOT/tools/device-smoke/png-state.mjs" "$STATE" "$SCRATCH/bench.raw" || exit 2
emu_start || exit 2
adb uninstall $PKG >/dev/null 2>&1
adb install "$APK" >/dev/null || { say "  FAIL  install of the test APK"; exit 2; }
say "  ok    installed test APK"
adb shell pm clear $PKG >/dev/null
adb shell mkdir -p $FILES/roms && adb push "$ROM" $FILES/roms/$SHA.gba >/dev/null
adb push "$SCRATCH/bench.raw" $FILES/bench.raw >/dev/null
own_files $FILES
launch "--smoke=cp-make,--smoke-state=$FILES/bench.raw"
check "A4c the game loaded the bench state" wait_log "SMK-PRE overworld=true" 300
check "A4c Save now kept a checkpoint (index names a solo id)" wait_log "SMK-CP ok" 420
CPID=$(adb logcat -d | grep "SMK-CP ok" | tail -1 | sed 's/.*id=//' | tr -d '\r')
SAVED=$(fp SMK-CPSAVED); CHANGED=$(fp SMK-CHANGED)
say "    checkpoint  : ${CPID:-none}"
say "    at checkpoint: $SAVED"
say "    after change : $CHANGED"
adb shell "find $FILES -name '*.ss' -o -name index.json" | sed 's/^/    /'
check "A4c a .ss file of that id is on the device" sh -c "adb shell 'find $FILES -name $CPID.ss' | grep -q ."
adb shell am force-stop $PKG
sleep 3
check "A4c the app is gone after force-stop" sh -c "! adb shell pidof $PKG | grep -q ."
check "A4c the checkpoint file is still there after the stop" sh -c "adb shell 'find $FILES -name $CPID.ss' | grep -q ."
launch "--smoke=cp-load"
check "A4c relaunch: the checkpoint is still in the index" wait_log "SMK-CP index id=$CPID" 300
check "A4c relaunch: the load reached the overworld" wait_log "SMK-CPLOAD done" 420
FRESH=$(fp SMK-CPBEFORE); GOT=$(fp SMK-CPLOADED)
say "    fresh game  : $FRESH"
say "    after load  : $GOT"
check "A4c the loaded game equals the checkpoint (overworld, money 12345, map and position)" sh -c "[ -n '$SAVED' ] && [ '$SAVED' = '$GOT' ] && echo '$GOT' | grep -q 'money=12345'"
check "A4c the marker moved in between (changed 54321, fresh game differs)" sh -c "echo '$CHANGED' | grep -q 'money=54321' && [ '$FRESH' != '$GOT' ]"
check "A4c no crash" no_crash
say "== A4c: $FAILS failed"
emu_stop
exit $FAILS
