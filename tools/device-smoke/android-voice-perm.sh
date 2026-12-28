#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Microphone permission of the voice chat on Android (headless emulator): the voice test APK's Settings > Network is driven through its real
# controls (--smoke=voice-perm) while this script answers the SYSTEM's permission dialog through uiautomator. Scenarios (each starts from
# `pm clear`, so no earlier answer or preference leaks in):
#   accept   the dialog is accepted           -> the Voice chat switch ends ON (the bug: it stayed off)
#   refuse   the dialog is refused            -> the switch ends OFF and the refusal notice shows
#   granted  the permission is already granted (no dialog, no signal) -> the switch ends ON
#   mictest  Test microphone, dialog accepted -> the microphone is opened exactly once (one meter, one microphone player, one recording) and
#            closed by Stop test
# The enable scenarios go through the privacy text's own button; after them no recording may be open (no room: nothing listens).
# VP_KEEP=1 keeps the emulator across runs (boots it only when it is not up, never stops it); without it everything is as described here.
# Usage: sh tools/device-smoke/android-voice-perm.sh [VOICE_APK] [scenario ...]   (default: the APK of `sh portal/export.sh --android
#   --voice-test`, portal/dist/android-voice/Tetherwalk-voice-test.apk, and the four scenarios)
# Starts its OWN emulator on port VP_PORT (default 5588, serial emulator-5588), addresses it only with `adb -s` / ANDROID_SERIAL, and stops
# only that one (also on an early exit). Needs the AVD of the other device-smoke scripts (SMOKE_AVD, default bl5b). Exit 0 = green.
# The proof of the cause: with the old voice_perm.gd the log carries `[voice-perm] signal: permission=android.permission.RECORD_AUDIO ... (compared
# with RECORD_AUDIO)` and the `accept` scenario is RED;
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/android-common.sh"
VOICE="${1:-$HERE/../../portal/dist/android-voice/Tetherwalk-voice-test.apk}"
[ $# -gt 0 ] && shift
SCEN="${*:-accept refuse granted mictest}"
PORT="${VP_PORT:-5588}"
SER="emulator-$PORT"
export ANDROID_SERIAL="$SER" # the helpers of android-common.sh call plain `adb`: this pins them to OUR emulator
A() { "$ADB_BIN" -s "$SER" "$@"; }
[ -f "$VOICE" ] || { say "missing APK: $VOICE"; exit 2; }
EPID=""
stop_emu() { [ -n "$EPID" ] && { A emu kill >/dev/null 2>&1; EPID=""; say "emulator $SER stopped"; }; }
trap stop_emu EXIT

# VP_KEEP=1: reuse the emulator of this port when it already runs, and leave it running at the end (the caller stops it with `adb -s emulator-PORT emu kill`)
if [ -n "$VP_KEEP" ] && [ "$(A get-state 2>/dev/null | tr -d '\r')" = device ]; then say "reusing the running $SER"; else
say "booting $SER"
nohup sh "$NOLOCK" emulator -avd "$AVD" -port "$PORT" -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect -no-snapshot ${SMOKE_RAM:+-memory $SMOKE_RAM} ${SMOKE_WIPE:+-wipe-data} >"$SCRATCH/emulator-vp.log" 2>&1 &
EPID=$!
[ -n "$VP_KEEP" ] && EPID=""
fi
timeout 480 "$ADB_BIN" -s "$SER" wait-for-device || { say "no emulator"; exit 1; }
end=$(( $(date +%s) + 480 ))
until [ "$(A shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do
  [ "$(date +%s)" -gt "$end" ] && { say "boot timed out"; exit 1; }
  sleep 5
done
# root_shell: adbd restarts asynchronously after `adb root`, so wait until the shell really is uid 0 (a plain wait-for-device returns before)
root_shell() {
  n=0
  while [ "$(A shell id -u 2>/dev/null | tr -d '\r')" != 0 ] && [ $n -lt 20 ]; do
    A root >/dev/null 2>&1; sleep 3; timeout 60 "$ADB_BIN" -s "$SER" wait-for-device; n=$((n + 1))
  done
  [ "$(A shell id -u 2>/dev/null | tr -d '\r')" = 0 ] || say "  WARN  the shell is not root: the launch will be refused"
}
emu_pin "$SER" || exit 2 # before the first write (android-common.sh: emulators only)
root_shell
A shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1
# the full-screen app would first show Android's "Viewing full screen" cling over the permission dialog and take its taps
A shell settings put secure immersive_mode_confirmations confirmed >/dev/null 2>&1

say "install $(basename "$VOICE")"
# an older build (a downgrade) or another key is refused over the installed one: start from nothing. What runs must be THIS file: a refused install
# once left the newer APK in place and its green was read as the old code's.
if ! A install -r "$VOICE" >"$SCRATCH/vp-install.log" 2>&1; then
  grep -q -E "INCOMPATIBLE|DOWNGRADE" "$SCRATCH/vp-install.log" && { A uninstall $PKG >/dev/null 2>&1; A install "$VOICE" >"$SCRATCH/vp-install.log" 2>&1; }
fi
want="$(md5sum <"$VOICE" | cut -d' ' -f1)"
have="$(A shell md5sum "$(A shell pm path $PKG | tr -d '\r' | sed -n 's/^package://p' | head -1)" 2>/dev/null | cut -d' ' -f1)"
[ "$want" = "$have" ] || { say "  FAIL  the installed APK is not $VOICE: $(tail -1 "$SCRATCH/vp-install.log")"; stop_emu; exit 1; }
say "  ok    voice APK installed (md5 $want)"
check "RECORD_AUDIO requested by the APK" sh -c "'$ADB_BIN' -s $SER shell dumpsys package $PKG | grep -q 'android.permission.RECORD_AUDIO'"

# tap_button PATTERN SECONDS: finds the system dialog's button with uiautomator (PATTERN is a regex on a node's resource-id or its exact text) and
# taps its centre; true when it did. On a miss the last dump and the focused window are kept in $SCRATCH for the next look.
tap_button() {
  end=$(( $(date +%s) + $2 ))
  while [ "$(date +%s)" -lt "$end" ]; do
    A shell uiautomator dump /sdcard/vp-ui.xml >/dev/null 2>&1
    A shell cat /sdcard/vp-ui.xml 2>/dev/null | tr -d '\r' >"$SCRATCH/vp-ui.xml"
    xy="$(python3 -I -c '
import re, sys
x = open(sys.argv[2]).read()
for m in re.finditer(r"<node [^>]*>", x):
    n = m.group(0)
    rid = re.search(r"resource-id=\"([^\"]*)\"", n)
    txt = re.search(r" text=\"([^\"]*)\"", n)
    b = re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", n)
    if b and ((rid and re.search(sys.argv[1], rid.group(1))) or (txt and re.fullmatch(sys.argv[1], txt.group(1)))):
        a, c, d, e = map(int, b.groups())
        print((a + d) // 2, (c + e) // 2)
        break
' "$1" "$SCRATCH/vp-ui.xml")"
    if [ -n "$xy" ]; then A shell input tap $xy; say "  tapped $1 at $xy"; return 0; fi
    sleep 3
  done
  A shell dumpsys window 2>/dev/null | grep -E "mCurrentFocus|mFocusedApp" | head -3 | sed 's/^/  focus: /'
  say "  last dump: $(grep -o 'resource-id="[^"]*"' "$SCRATCH/vp-ui.xml" | head -12 | tr '\n' ' ')"
  return 1
}

# recordings: how many recordings of this app Android holds open now (the green dot)
recordings() { A shell dumpsys audio 2>/dev/null | tr -d '\r' | sed -n '/^RecordActivityMonitor dump/,/^$/p' | grep -c "session:.*pack:$PKG "; }

# run_case NAME FLAG PREP DIALOG EXPECT: PREP is grant|none; DIALOG is allow|deny|none; EXPECT is a pattern the SMK-VOICE line must match;
# RECS how many recordings may be open at that moment (0: no room, so nothing of ours listens, whatever the engine opened on its own)
run_case() {
  cname="$1" flag="$2" prep="$3" dialog="$4" expect="$5" recs="$6"
  say "== $cname"
  A shell am force-stop $PKG; A shell pm clear $PKG >/dev/null
  [ "$prep" = grant ] && A shell pm grant $PKG android.permission.RECORD_AUDIO
  root_shell
  launch "--smoke=voice-perm,--smoke-voice=$flag"
  wait_log "voice: step=$flag" 240 || { say "  FAIL  $cname: the settings screen never opened"; FAILS=$((FAILS + 1)); return; }
  case "$dialog" in
    allow) tap_button "permission_allow_foreground_only_button|permission_allow_button|While using the app|Allow" 90 || { say "  FAIL  $cname: no permission dialog"; FAILS=$((FAILS + 1)); } ;;
    deny)  tap_button "permission_deny_button|Don.t allow|Deny" 90 || { say "  FAIL  $cname: no permission dialog"; FAILS=$((FAILS + 1)); } ;;
    none)  sleep 5; A shell dumpsys window | grep mFocusedApp | grep -q GrantPermissionsActivity && { say "  FAIL  $cname: a dialog appeared although the permission was granted"; FAILS=$((FAILS + 1)); } ;;
  esac
  wait_log "SMK-VOICE" 60
  A logcat -d | grep -E "voice-perm|SMK-VOICE|voice: step" | sed 's/^.*\] /  log: /' | head -12
  line="$(A logcat -d | grep 'SMK-VOICE step' | tail -1)"
  sleep 2
  open="$(recordings)"
  check "$cname: $recs recording(s) open while it shows (found $open)" test "$open" = "$recs"
  if [ "$flag" = test ]; then
    wait_log "SMK-VOICE-STOPPED" 40; sleep 3
    open="$(recordings)"
    check "$cname: no recording left after Stop test (found $open)" test "$open" = 0
  fi
  check "$cname -> $expect" sh -c "echo '$line' | grep -q -E '$expect'"
  check "$cname: no crash" sh -c "! '$ADB_BIN' -s $SER logcat -d | grep -E 'FATAL EXCEPTION|SCRIPT ERROR|Fatal signal|SIGSEGV' | grep -v bluetooth | grep -q ."
}

for s in $SCEN; do
  case "$s" in
    accept)  run_case accept enable none allow 'switch=true pref=true denied=false' 0 ;;
    refuse)  run_case refuse enable none deny 'switch=false pref=false denied=true' 0 ;;
    granted) run_case granted enable grant none 'switch=true pref=true denied=false' 0 ;;
    mictest) run_case mictest test none allow 'meters=1 mics=1' 1 ;;
    *) say "unknown scenario $s"; FAILS=$((FAILS + 1)) ;;
  esac
done
A shell am force-stop $PKG
stop_emu
[ "$FAILS" = 0 ] && say "android-voice-perm: green" || say "android-voice-perm: RED ($FAILS)"
exit "$FAILS"
