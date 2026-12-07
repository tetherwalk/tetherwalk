#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

. "$(dirname "$0")/android-common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APK="${1:-$SCRATCH/Tetherwalk-smoke-hook.apk}"
ROM="${2:-$HOME/roms/Emerald-USA.gba}"
SHA=f3ae088181bf583e55daf962a92bb46f4f1d07b7
FILES=/data/data/$PKG/files
say "== A3-A5 pair on $AVD with $APK"
emu_start || exit 2
adb uninstall $PKG >/dev/null 2>&1
adb install "$APK" >/dev/null || { say "  FAIL  install of the test APK"; exit 2; }
say "  ok    installed test APK"
adb shell pm clear $PKG >/dev/null
adb shell mkdir -p $FILES/roms && adb push "$ROM" $FILES/roms/$SHA.gba >/dev/null
own_files $FILES
launch --smoke=local-host
check "A3 host started a Local game (rom selected, relay up)" wait_log "local-host: started" 120
adb forward tcp:7777 tcp:7777 >/dev/null
JLOG="$SCRATCH/joiner.log"; : >"$JLOG"
XDG_DATA_HOME="$SCRATCH/joiner-data" godot --headless --path "$ROOT/portal/project" --script "$ROOT/tools/device-smoke/join_seat.gd" -- \
  --rom="$ROM" --server=127.0.0.1:7777 --secs=90 --hold=240 >"$JLOG" 2>&1 &
JPID=$!
check "A3 both seats in the room (host heartbeat in_room=true)" wait_log "hb in_room=true" 120
check "A3 joiner reports joined_the_room" wait_file "joined_the_room=ok" "$JLOG" 120
t1=$(adb logcat -d -s godot | grep "hb in_room" | tail -1 | sed 's/.*ticks=//'); sleep 10
t2=$(adb logcat -d -s godot | grep "hb in_room" | tail -1 | sed 's/.*ticks=//')
check "A3 host runs frames ($t1 -> $t2)" test "${t2:-0}" -gt "${t1:-0}"
say "== A5 screen off/on"
adb shell input keyevent 26; sleep 8
adb shell input keyevent 26; adb shell input keyevent 82; sleep 12
check "A5 app alive after screen off/on" alive
check "A5 host still in_room, not paused" sh -c "adb logcat -d -s godot | grep 'hb ' | tail -1 | grep -q 'in_room=true paused=false'"
check "A5 joiner still in room (no JS FAIL)" sh -c "! grep -q 'FAIL' '$JLOG'"
say "== A4 the room's files, then force-stop"
check "A4 the room made this ROM's checkpoint folder" sh -c "adb shell 'ls -d $FILES/checkpoints/$SHA*' | grep -q $SHA"
adb shell "find $FILES/checkpoints" | tr -d '\r' | sed 's/^/    /'
adb shell "find $FILES -type f -not -path '*/shader_cache/*' -not -path '*/logs/*' -not -path '*/lua/*' | sort" >"$SCRATCH/files-before.txt"
kill $JPID 2>/dev/null; wait $JPID 2>/dev/null
adb shell am force-stop $PKG; sleep 3
launch
check "A4 relaunch reaches the main screen" wait_log "\[portal\] lobby" 120
adb shell "find $FILES -type f -not -path '*/shader_cache/*' -not -path '*/logs/*' -not -path '*/lua/*' | sort" >"$SCRATCH/files-after.txt"
check "A4 the checkpoint folder survives force-stop" sh -c "adb shell 'ls -d $FILES/checkpoints/$SHA*' | grep -q $SHA"
check "A4 ROM and checkpoint files survive force-stop (every file listed before is still there)" sh -c "grep -q 'roms/$SHA.gba' '$SCRATCH/files-after.txt' && ! grep -v 'last_session' '$SCRATCH/files-before.txt' | grep -vxFf '$SCRATCH/files-after.txt' | grep -q ."
check "no crash or SCRIPT ERROR in the run" no_crash
adb forward --remove tcp:7777 >/dev/null 2>&1
say "failures: $FAILS"; exit "$FAILS"
