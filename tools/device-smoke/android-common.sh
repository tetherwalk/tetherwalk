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

# The scripts uninstall the app, clear its data and push files: on a real phone that is the player's game and saves. So they act on an
# emulator only: adb's serial "emulator-<port>" AND the system itself saying it runs under QEMU. The one that passes is written to
# ANDROID_SERIAL, which pins every later adb call to it, a phone plugged in meanwhile included.
SMOKE_PORT="${SMOKE_PORT:-5554}" # the console port of the emulator emu_start boots: its serial is emulator-<port>
EMU_PINNED=""
emu_serial_ok() { case "$1" in emulator-*) return 0 ;; *) return 1 ;; esac; }
emu_refuse() { say "  FAIL  $1 is not an emulator: nothing is done to it"; return 1; }
# The serial of a running emulator ("" none): the one on SMOKE_PORT, else the first listed. Phones are not looked at.
running_emulator() {
  adb devices 2>/dev/null | tr -d '\r' | awk -v want="emulator-$SMOKE_PORT" \
    '$1 ~ /^emulator-/ && $2 == "device" { if ($1 == want) w = $1; else if (f == "") f = $1 } END { print (w != "" ? w : f) }'
}
emu_pin() { # emu_pin SERIAL: false, and nothing pinned, unless it is an emulator
  emu_serial_ok "$1" || { emu_refuse "'$1'"; return 1; }
  [ "$(adb -s "$1" shell getprop ro.kernel.qemu 2>/dev/null | tr -d '\r')" = 1 ] ||
    [ "$(adb -s "$1" shell getprop ro.boot.qemu 2>/dev/null | tr -d '\r')" = 1 ] || { emu_refuse "$1 (no QEMU property)"; return 1; }
  export ANDROID_SERIAL="$1"
  EMU_PINNED="$1"
}
emu_guard() { # what writes to the device calls this first, in case no emu_start ran before it
  [ -n "$EMU_PINNED" ] && [ "$EMU_PINNED" = "${ANDROID_SERIAL:-}" ] && return 0
  _es="${ANDROID_SERIAL:-$(running_emulator)}"
  emu_pin "${_es:-no running emulator}"
}

# Starts the headless emulator in the background (unless one runs) and waits for the boot to finish (deadline 8 min).
emu_start() {
  [ -z "${ANDROID_SERIAL:-}" ] || emu_serial_ok "$ANDROID_SERIAL" || { emu_refuse "ANDROID_SERIAL=$ANDROID_SERIAL"; return 1; }
  _es="${ANDROID_SERIAL:-$(running_emulator)}"
  if [ -n "$_es" ] && [ "$(adb -s "$_es" get-state 2>/dev/null | tr -d '\r')" = device ]; then
    emu_pin "$_es" || return 1
    say "emulator already running ($_es)"
    return 0
  fi
  _port="${ANDROID_SERIAL:-emulator-$SMOKE_PORT}"
  _port="${_port#emulator-}"
  _es="emulator-$_port"
  # shellcheck disable=SC2086 # the optional flags are word-split on purpose
  nohup sh "$NOLOCK" emulator -avd "$AVD" -port "$_port" -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect -no-snapshot ${SMOKE_RAM:+-memory $SMOKE_RAM} ${SMOKE_WIPE:+-wipe-data} >"$SCRATCH/emulator.log" 2>&1 &
  EMU_T0=$(date +%s)
  echo $! >"$SCRATCH/emulator.pid"
  timeout 480 "$ADB_BIN" -s "$_es" wait-for-device || { say "emulator never showed up as a device (8 min)"; return 1; }
  end=$(( $(date +%s) + 480 ))
  until [ "$(adb -s "$_es" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do
    [ "$(date +%s)" -gt "$end" ] && { say "emulator boot timed out"; return 1; }
    sleep 5
  done
  emu_pin "$_es" || return 1
  adb root >/dev/null 2>&1; timeout 120 adb wait-for-device || { say "device gone after adb root"; return 1; }
  adb shell settings put global window_animation_scale 0 >/dev/null 2>&1
  say "emulator up in $(( $(date +%s) - EMU_T0 )) s ($(adb shell getprop ro.product.cpu.abilist | tr -d '\r'))"
}

emu_stop() {
  _es="${ANDROID_SERIAL:-$(running_emulator)}"
  if emu_serial_ok "$_es"; then adb -s "$_es" emu kill >/dev/null 2>&1; fi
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

# apk_version APK: the versionName written in it. installed_version: the one the device reports for the installed app.
apk_version() { "$SDK/build-tools/35.0.1/aapt" dump badging "$1" | sed -n "s/^package: .*versionName='\([^']*\)'.*/\1/p"; }
installed_version() { adb shell dumpsys package $PKG | tr -d '\r' | sed -n 's/^ *versionName=//p' | head -1; }

# fresh_install APK [VERSIONNAME]: removes whatever build is installed, installs APK and checks that what is installed is it.
# A development build of another key left on the device makes Android refuse the new APK, and every later check would then run
# against the old one. VERSIONNAME defaults to the one written in the APK.
fresh_install() {
  emu_guard || { FAILS=$((FAILS + 1)); return 1; }
  want="${2:-$(apk_version "$1")}"
  adb uninstall $PKG >/dev/null 2>&1
  adb install "$1" >"$SCRATCH/install.log" 2>&1 || { say "  FAIL  install of $(basename "$1"): $(tail -n 1 "$SCRATCH/install.log")"; FAILS=$((FAILS + 1)); return 1; }
  got="$(installed_version)"
  [ -n "$want" ] && [ "$got" = "$want" ] || { say "  FAIL  installed versionName is '$got', expected '$want'"; FAILS=$((FAILS + 1)); return 1; }
  say "  ok    installed $(basename "$1"), versionName $got"
}

alive() { [ -n "$(adb shell pidof $PKG | tr -d '\r')" ]; }
no_crash() { ! adb logcat -d 2>/dev/null | grep -E "FATAL EXCEPTION|SCRIPT ERROR|Fatal signal|SIGILL|SIGSEGV" | grep -v "bluetooth" >/dev/null; }
