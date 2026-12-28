#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Voice test APK as an UPDATE of the release (Android, headless emulator): the release APK is installed, a marker file is written in its data, then the
# voice test APK goes over it with `adb install -r` (never an uninstall of the app). Checks: one package, versionCode raised, firstInstallTime
# unchanged, RECORD_AUDIO requested, the marker kept, a launch with no crash.
# Usage: sh tools/device-smoke/android-voice-update.sh [BETA_APK] [VOICE_APK]
#   defaults: ~/builds/Tetherwalk-2476.apk and portal/dist/android-voice/Tetherwalk-voice-test.apk
# Starts its OWN emulator on port VU_PORT (default 5586, serial emulator-5586), addresses it only with `adb -s`, and stops only that one.
# Exit 0 = green, 2 = the two APKs cannot be an update of each other. Needs the AVD of the other device-smoke scripts (SMOKE_AVD, default bl5b).
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/android-common.sh"
BETA="${1:-$APKS/Tetherwalk-2476.apk}"
VOICE="${2:-$HERE/../../portal/dist/android-voice/Tetherwalk-voice-test.apk}"
PORT="${VU_PORT:-5586}"
SER="emulator-$PORT"
A() { timeout "${SMOKE_ADB_TIMEOUT:-300}" "$ADB_BIN" -s "$SER" "$@"; }
BT="$SDK/build-tools/35.0.1"
[ -f "$BETA" ] && [ -f "$VOICE" ] || { say "missing APK: $BETA or $VOICE"; exit 2; }

# the two APKs must share package, label and signer, else an update is impossible: stop and say so
sig() { "$BT/apksigner" verify --print-certs "$1" 2>/dev/null | grep "SHA-256 digest" | head -1; }
pk() { "$BT/aapt" dump badging "$1" | sed -n "s/^package: name='\([^']*\)'.*/\1/p"; }
lbl() { "$BT/aapt" dump badging "$1" | sed -n "s/^application-label:'\(.*\)'/\1/p"; }
[ "$(pk "$BETA")" = "$(pk "$VOICE")" ] && [ "$(lbl "$BETA")" = "$(lbl "$VOICE")" ] || { say "package or label differ: $(pk "$BETA") / $(pk "$VOICE")"; exit 2; }
[ "$(sig "$BETA")" = "$(sig "$VOICE")" ] || { say "signing certificate differs between the two APKs"; exit 2; }
say "same package $(pk "$VOICE"), label '$(lbl "$VOICE")', $(sig "$VOICE")"

say "booting $SER"
nohup sh "$NOLOCK" emulator -avd "$AVD" -port "$PORT" -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect -no-snapshot ${SMOKE_RAM:+-memory $SMOKE_RAM} ${SMOKE_WIPE:+-wipe-data} >"$SCRATCH/emulator-vu.log" 2>&1 &
EPID=$!
timeout 480 "$ADB_BIN" -s "$SER" wait-for-device || { say "no emulator"; kill $EPID; exit 1; }
end=$(( $(date +%s) + 480 ))
until [ "$(A shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do
  [ "$(date +%s)" -gt "$end" ] && { say "boot timed out"; A emu kill; exit 1; }
  sleep 5
done
emu_pin "$SER" || { kill $EPID; exit 2; } # before the first write (android-common.sh: emulators only)
A root >/dev/null 2>&1; timeout 120 "$ADB_BIN" -s "$SER" wait-for-device

info() { A shell dumpsys package $PKG | tr -d '\r'; }
field() { info | sed -n "s/^ *$1=\([^ ]*\).*/\1/p" | head -1; }
if A shell pm list packages | tr -d '\r' | grep -q "package:$PKG\$"; then say "$PKG already on $SER: refusing to touch it"; A emu kill; exit 2; fi

say "beta: install $(basename "$BETA")"
check "install beta" A install "$BETA"
V1="$(field versionCode)"; T1="$(info | sed -n "s/^ *firstInstallTime=//p" | head -1)"
A shell am start -n "$ACT" >/dev/null; sleep 25; A shell am force-stop $PKG
MARK="vu-marker-$(date +%s)"
A shell "run-as $PKG sh -c 'echo $MARK > files/vu-marker.txt'" 2>/dev/null || A shell "echo $MARK > /data/data/$PKG/files/vu-marker.txt"
say "  before: versionCode=$V1 firstInstallTime=$T1; files: $(A shell ls /data/data/$PKG/files | tr -d '\r' | tr '\n' ' ')"

say "update: $(basename "$VOICE") over it with install -r"
check "install -r voice APK" A install -r "$VOICE"
V2="$(field versionCode)"; T2="$(info | sed -n "s/^ *firstInstallTime=//p" | head -1)"
say "  after:  versionCode=$V2 firstInstallTime=$T2"
check "one package id (exactly one tetherwalk package)" sh -c "[ \$(\"$ADB_BIN\" -s $SER shell pm list packages | grep -c tetherwalk) = 1 ]"
check "versionCode raised ($V1 -> $V2)" sh -c "[ '$V2' -gt '$V1' ]"
check "firstInstallTime unchanged" sh -c "[ -n '$T1' ] && [ '$T1' = '$T2' ]"
check "RECORD_AUDIO requested" sh -c "\"$ADB_BIN\" -s $SER shell dumpsys package $PKG | grep -q 'android.permission.RECORD_AUDIO'"
check "marker file survived" sh -c "[ \"\$(\"$ADB_BIN\" -s $SER shell cat /data/data/$PKG/files/vu-marker.txt | tr -d '\r')\" = '$MARK' ]"
say "  files after: $(A shell ls /data/data/$PKG/files | tr -d '\r' | tr '\n' ' ')"
A logcat -c
A shell am start -n "$ACT" >/dev/null
check "voice build reaches the lobby over the old data" sh -c "end=\$((\$(date +%s)+120)); while [ \$(date +%s) -lt \$end ]; do \"$ADB_BIN\" -s $SER logcat -d | grep -q '\\[portal\\] lobby' && exit 0; sleep 3; done; exit 1"
sleep 15
check "process alive" sh -c "[ -n \"\$(\"$ADB_BIN\" -s $SER shell pidof $PKG)\" ]"
check "no crash in logcat" sh -c "! \"$ADB_BIN\" -s $SER logcat -d | grep -E 'FATAL EXCEPTION|SCRIPT ERROR|Fatal signal|SIGILL|SIGSEGV' | grep -v bluetooth | grep -q ."
A shell am force-stop $PKG
A emu kill >/dev/null 2>&1
say "emulator $SER stopped"
[ "$FAILS" = 0 ] && say "android-voice-update: green" || say "android-voice-update: RED ($FAILS)"
exit "$FAILS"
