#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/android-common.sh"
NEW="${1:-$APKS/Tetherwalk-2158-rc.apk}"
OLD="${2:-$APKS/Tetherwalk-2148-rc.apk}"
emu_start || exit 1

say "A1 fresh install of $(basename "$NEW")"
adb uninstall $PKG >/dev/null 2>&1
check "install" adb install "$NEW"
launch
check "main screen reached ([portal] lobby in the Godot log)" wait_log "\[portal\] lobby" 120
sleep 20
check "process still alive 20 s later" alive
check "no crash, SIGILL or SCRIPT ERROR in logcat" no_crash
adb shell am force-stop $PKG

say "A2 update: $(basename "$OLD") then $(basename "$NEW") with install -r"
adb uninstall $PKG >/dev/null 2>&1
check "install old" adb install "$OLD"
launch
check "old build reaches the lobby" wait_log "\[portal\] lobby" 120
adb shell am force-stop $PKG
MARK="bl5-marker-$(date +%s)"
adb shell "run-as $PKG sh -c 'echo $MARK > files/bl5-marker.txt'" 2>/dev/null || adb shell "echo $MARK > /data/data/$PKG/files/bl5-marker.txt"
before="$(adb shell "ls /data/data/$PKG/files" | tr -d '\r' | sort | tr '\n' ' ')"
check "install over (-r)" adb install -r "$NEW"
after="$(adb shell "ls /data/data/$PKG/files" | tr -d '\r' | sort | tr '\n' ' ')"
check "marker file survived the update" sh -c "[ \"\$(adb shell cat /data/data/$PKG/files/bl5-marker.txt | tr -d '\r')\" = '$MARK' ]"
check "user data listing unchanged by the update" [ "$before" = "$after" ]
launch
check "new build reaches the lobby over the old data" wait_log "\[portal\] lobby" 120
check "no crash over the old data" no_crash
adb shell am force-stop $PKG
[ "$FAILS" = 0 ] && say "android-install: green" || say "android-install: RED ($FAILS)"
exit "$FAILS"
