# SPDX-License-Identifier: GPL-3.0-or-later

# shellcheck shell=sh disable=SC2034 # sourced: APKS is read by the scripts that source this file
# Shared helpers of the Android device-smoke scripts (source this file). Headless emulator only; the emulator is ONE background job
# these scripts start (emu_start) and stop (emu_stop). Nothing here touches ~/APKs/ except reading the candidate APKs.
SDK="${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}"
export JAVA_HOME="${JAVA_HOME:-$HOME/.local/opt/jdk-17}"
export PATH="$SDK/platform-tools:$SDK/emulator:$SDK/cmdline-tools/latest/bin:$JAVA_HOME/bin:$PATH"
PKG=com.tetherwalk
ACT=$PKG/com.godot.game.GodotAppLauncher
AVD="${SMOKE_AVD:-bl5b}"
# Optional boot tuning, all off by default: SMOKE_RAM=2048 sets the guest RAM in MB (the AVD holds 3072), SMOKE_WIPE=1 adds -wipe-data
# (a cold boot of a fresh userdata; the AVD's userdata qcow2 grows with every run).
SMOKE_RAM="${SMOKE_RAM:-}"
SMOKE_WIPE="${SMOKE_WIPE:-}"
APKS="${SMOKE_APKS:-$HOME/builds}"
SCRATCH="${SMOKE_SCRATCH:-${TMPDIR:-/tmp}/bl5}"
mkdir -p "$SCRATCH"
# Every adb call has a deadline (SMOKE_ADB_TIMEOUT, default 300 s): an emulator that hangs under memory pressure keeps answering nothing,
# and `adb logcat -d` or `adb shell` then block for ever (plat-2406: two runs sat at the 15 min outer timeout). The wrapper is first in
# PATH, so the `sh -c` checks get it too; emu_start calls the real binary for its own longer waits.
# Neither adb nor the emulator may inherit the bench lock (tetherwalk-godot.lock): they are daemons, and a daemon that holds the lock's fd
# keeps every gate waiting after this job ended. Every call below goes through nolock.sh, which closes that fd first.
DS_DIR="${DS_DIR:-$(cd "$(dirname "$0")" && pwd)}"
NOLOCK="$DS_DIR/nolock.sh"
REAL_ADB="$SDK/platform-tools/adb"
ADB_BIN="$SCRATCH/bin/adb-nolock" # the real adb without the lock fd and without a deadline (callers add their own `timeout`)
mkdir -p "$SCRATCH/bin"
printf '#!/bin/sh\nexec sh "%s" "%s" "$@"\n' "$NOLOCK" "$REAL_ADB" >"$ADB_BIN"
printf '#!/bin/sh\nexec timeout "${SMOKE_ADB_TIMEOUT:-300}" "%s" "$@"\n' "$ADB_BIN" >"$SCRATCH/bin/adb"
chmod +x "$ADB_BIN" "$SCRATCH/bin/adb"
PATH="$SCRATCH/bin:$PATH"
FAILS=0

say() { printf '%s\n' "$*"; }
check() { # check "name" <command...>: runs the command, prints ok/FAIL
  name="$1"; shift
  if "$@" >/dev/null 2>&1; then say "  ok    $name"; else say "  FAIL  $name"; FAILS=$((FAILS + 1)); fi
}

emu_running() { adb get-state 2>/dev/null | grep -q device; }

# Starts the headless emulator in the background (unless one runs) and waits for the boot to finish (deadline 8 min).
emu_start() {
  if emu_running; then say "emulator already running"; return 0; fi
  # shellcheck disable=SC2086 # the optional flags are word-split on purpose
  nohup sh "$NOLOCK" emulator -avd "$AVD" -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect -no-snapshot ${SMOKE_RAM:+-memory $SMOKE_RAM} ${SMOKE_WIPE:+-wipe-data} >"$SCRATCH/emulator.log" 2>&1 &
  EMU_T0=$(date +%s)
  echo $! >"$SCRATCH/emulator.pid"
  timeout 480 "$ADB_BIN" wait-for-device || { say "emulator never showed up as a device (8 min)"; return 1; }
  end=$(( $(date +%s) + 480 ))
  until [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do
    [ "$(date +%s)" -gt "$end" ] && { say "emulator boot timed out"; return 1; }
    sleep 5
  done
  adb root >/dev/null 2>&1; timeout 120 adb wait-for-device || { say "device gone after adb root"; return 1; }
  adb shell settings put global window_animation_scale 0 >/dev/null 2>&1
  say "emulator up in $(( $(date +%s) - EMU_T0 )) s ($(adb shell getprop ro.product.cpu.abilist | tr -d '\r'))"
}

emu_stop() {
  adb emu kill >/dev/null 2>&1
  if [ -f "$SCRATCH/emulator.pid" ]; then
    end=$(( $(date +%s) + 60 ))
    while kill -0 "$(cat "$SCRATCH/emulator.pid")" 2>/dev/null && [ "$(date +%s)" -lt "$end" ]; do sleep 2; done
  fi
  say "emulator stopped"
}

launch() {
  adb logcat -c
  if [ $# -gt 0 ]; then
    adb shell am start -n "$PKG/com.godot.game.GodotApp" --esa command_line_params "--rendering-driver,opengl3,--rendering-method,gl_compatibility,--,$1" >/dev/null
  else
    adb shell am start -n "$ACT" >/dev/null
  fi
}

# wait_log PATTERN SECONDS: true once logcat holds the pattern (deadline), else false.
wait_log() {
  end=$(( $(date +%s) + $2 ))
  while [ "$(date +%s)" -lt "$end" ]; do
    adb logcat -d 2>/dev/null | grep -q -- "$1" && return 0
    sleep 3
  done
  return 1
}

# wait_file PATTERN FILE SECONDS: true once FILE holds the pattern (deadline), else false. Every wait of these scripts has a deadline.
wait_file() {
  end=$(( $(date +%s) + $3 ))
  while [ "$(date +%s)" -lt "$end" ]; do
    grep -q -- "$1" "$2" 2>/dev/null && return 0
    sleep 2
  done
  return 1
}

own_files() {
  ctx="$(adb shell stat -c %C /data/data/$PKG | tr -d '\r')"
  adb shell chown -R "$(adb shell stat -c %U /data/data/$PKG | tr -d '\r'):$(adb shell stat -c %G /data/data/$PKG | tr -d '\r')" "$1"
  adb shell chmod -R 777 "$1"
  adb shell chcon -R "$ctx" "$1"
  bad="$(adb shell "ls -RZ $1" | tr -d '\r' | grep 'u:object_r' | grep -c -v -F "${ctx:-none}")"
  case "$ctx" in u:object_r:app_data_file:*) ;; *) bad="no context read ($ctx)" ;; esac
  [ "$bad" = 0 ] && say "  ok    pushed files carry the app's context ($ctx)" || { say "  FAIL  $bad pushed files keep another SELinux context"; FAILS=$((FAILS + 1)); }
}

alive() { [ -n "$(adb shell pidof $PKG | tr -d '\r')" ]; }
no_crash() { ! adb logcat -d 2>/dev/null | grep -E "FATAL EXCEPTION|SCRIPT ERROR|Fatal signal|SIGILL|SIGSEGV" | grep -v "bluetooth" >/dev/null; }
