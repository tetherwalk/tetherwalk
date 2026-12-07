#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Test: "each window, its own pad" with THREE REAL processes of the Windows build (wine, headless) on one prefix, so
# on one user:// and one seats folder, the way two windows of the portal on a Windows PC share them. Every process runs --smoke=pad-probe
# (smoke.gd): two synthetic pads (A, B) are fed GBA A presses through Gamepad.handle every second, and "SMK-PAD seat=<n> pad0 pad1" says
# which of them drove the window (the input path of portal/project/tests/check_window_pads.gd).
#   P1 alone                        both pads drive it (seat 1 listens to everything)
#   P2 starts and ticks pad B       P2 (seat 2) listens to B only; P1 stops reacting to B and keeps A
#   P2 killed with SIGKILL          no clean exit: its lock and pads file stay; wine has no /proc check, so only seats.gd STALE_S frees
#                                   the claim: B returns to P1 within STALE_S plus a margin (the seconds are printed)
#   P3 starts (no tick)             takes the dead window's seat and does NOT inherit its claim: P3 reacts to no pad, P1 keeps B
# Usage: sh tools/device-smoke/windows-pads.sh [TEST_EXE_DIR]   (default portal/dist/Tetherwalk, from sh portal/export.sh)
. "$(dirname "$0")/android-common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TEST="${1:-$ROOT/portal/dist/Tetherwalk}"
STALE_S=5
MARGIN_S=4
export WINEPREFIX="$SCRATCH/wineprefix-pads" WINEDEBUG=-all
unset COOP_PORTAL_CFG COOP_PORTAL_SELFTEST # a window takes its seat only without them (main.gd _ready)
say "== each window its own pad: three real processes under wine on one prefix"
[ -f "$TEST/Tetherwalk.exe" ] || { say "  FAIL  no test build at $TEST (run sh portal/export.sh)"; exit 2; }
rm -rf "$WINEPREFIX"; mkdir -p "$SCRATCH"
PIDS=""
start_win() { # start_win LOG [args]: a process in its own process group (killed whole, wine children included); its group id in $GROUP
  log="$1"; shift
  (cd "$TEST" && exec setsid wine64 Tetherwalk.exe --headless --smoke=pad-probe "$@" >"$log" 2>&1) &
  GROUP=$! # setsid makes the process its own group leader: the group id is its pid
  PIDS="$PIDS $GROUP"
}
kill_group() { kill -9 "$1" 2>/dev/null; pkill -9 -g "$1" 2>/dev/null; true; }
cleanup() { for g in $PIDS; do kill_group "$g"; done; wineserver -k 2>/dev/null; }
trap cleanup EXIT
waitfor() { # waitfor LOG PATTERN SECS
  end=$(( $(date +%s) + $3 ))
  until grep -q "$2" "$1" 2>/dev/null || [ "$(date +%s)" -gt "$end" ]; do sleep 1; done
  grep -q "$2" "$1" 2>/dev/null
}
last() { grep "SMK-PAD seat=" "$1" | tail -1 | tr -d '\r'; }
L1="$SCRATCH/win-pads-p1.log"; L2="$SCRATCH/win-pads-p2.log"; L3="$SCRATCH/win-pads-p3.log"
start_win "$L1"; G1=$GROUP
waitfor "$L1" "SMK-PAD seat=1 pad0=" 240
say "    P1 alone     : $(last "$L1")"
check "P1 took seat 1 and both pads drive it" sh -c "echo '$(last "$L1")' | grep -q 'seat=1 pad0=1 pad1=1'"
start_win "$L2" --smoke-tick=1; G2=$GROUP
waitfor "$L2" "SMK-PAD ticked" 240
sleep 4 # P1 reads the other seats' pads files once a second
say "    P2 ticked B  : $(last "$L2")"
say "    P1 meanwhile : $(last "$L1")"
check "P2 took seat 2" grep -q "SMK-PAD start seat=2" "$L2"
check "P2 before the tick reacted to no pad" grep -q "SMK-PAD seat=2 pad0=0 pad1=0" "$L2"
check "P2 after the tick reacts to B only" sh -c "echo '$(last "$L2")' | grep -q 'seat=2 pad0=0 pad1=1'"
check "P1 stopped reacting to B and keeps A" sh -c "echo '$(last "$L1")' | grep -q 'seat=1 pad0=1 pad1=0'"
T0=$(date +%s)
kill_group "$G2" # no clean exit: Seats.release() never runs
LOCK=$(find "$WINEPREFIX" -path "*seats/2.lock" 2>/dev/null | head -1)
say "    P2 killed (SIGKILL); lock left behind: ${LOCK:-none}"
check "the killed window left its claim behind (the test is real)" sh -c "[ -n '$LOCK' ]"
end=$(( T0 + 40 ))
until last "$L1" | grep -q "pad1=1" || [ "$(date +%s)" -gt "$end" ]; do sleep 0.5; done
BACK=$(( $(date +%s) - T0 ))
say "    P1 after kill: $(last "$L1") (B back after ${BACK} s; stale time ${STALE_S} s)"
check "B went back to P1 after the kill" sh -c "last_line='$(last "$L1")'; echo \"\$last_line\" | grep -q 'seat=1 pad0=1 pad1=1'"
check "... not before the stale time (the lock still counted)" sh -c "[ $BACK -ge $(( STALE_S - 1 )) ]"
check "... and within the stale time plus a margin" sh -c "[ $BACK -le $(( STALE_S + MARGIN_S )) ]"
start_win "$L3"
waitfor "$L3" "SMK-PAD seat=" 240
sleep 4
say "    P3 started   : $(last "$L3")"
say "    P1 meanwhile : $(last "$L1")"
check "P3 took the dead window's seat (2), no seat 3 needed" grep -q "SMK-PAD start seat=2" "$L3"
check "P3 did not inherit the dead window's claim (reacts to no pad)" sh -c "echo '$(last "$L3")' | grep -q 'seat=2 pad0=0 pad1=0'"
check "P1 still has both pads" sh -c "echo '$(last "$L1")' | grep -q 'seat=1 pad0=1 pad1=1'"
check "no SCRIPT ERROR in any log" sh -c "! grep -E 'SCRIPT ERROR' '$L1' '$L2' '$L3'"
kill_group "$G1"
say "== B4c: $FAILS failed"
exit "$FAILS"
