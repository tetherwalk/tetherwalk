#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Test: a portal checkpoint (.ss) made while playing survives closing the Windows exe (wine, headless) and LOADS. Run 1
# (--smoke=cp-make) loads a bench state, sets the money to 12345, keeps a checkpoint with the Saves screen's own "Save now" call and changes
# the money to 54321; it is killed. Run 2 (--smoke=cp-load) starts a fresh game and loads the checkpoint with the Saves screen's Load call.
# The fingerprint (overworld, money, map, position) after the load must equal the checkpoint's and differ from the changed one.
# Needs the es_ES.UTF-8 locale of the system.
# Usage: sh tools/device-smoke/windows-checkpoint.sh [TEST_EXE_DIR] [BENCH_STATE.ss0] [ROM]   (defaults as windows-save.sh)
. "$(dirname "$0")/android-common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TEST="${1:-$ROOT/portal/dist/Tetherwalk}"
STATE="${2:-$ROOT/.local-bpee/states/littleroot.ss0}"
ROM="${3:-$HOME/roms/Emerald-USA.gba}"
SHA=f3ae088181bf583e55daf962a92bb46f4f1d07b7
export WINEPREFIX="$SCRATCH/wineprefix" WINEDEBUG=-all
say "== checkpoint made while playing survives closing the exe and loads, under wine"
[ -f "$TEST/Tetherwalk.exe" ] || { say "  FAIL  no test build at $TEST (run sh portal/export.sh)"; exit 2; }
node "$ROOT/tools/device-smoke/png-state.mjs" "$STATE" "$SCRATCH/bench.raw" || exit 2
# the library sits in a folder with an accent and Windows runs in a code page that is not UTF-8, as for a user called José
LIB="$SCRATCH/winlib-cp/José"; rm -rf "$SCRATCH/winlib-cp"; mkdir -p "$LIB/roms"; cp "$ROM" "$LIB/roms/$SHA.gba"
CFG="$LIB/portal.cfg"
run_exe() { # run_exe LOG SECS [game args]: wine under --headless, killed after SECS
  log="$1"; secs="$2"; shift 2
  (cd "$TEST" && LC_ALL=es_ES.UTF-8 COOP_PORTAL_CFG="Z:$CFG" COOP_PORTAL_ROMS="Z:$LIB/roms" timeout "$secs" wine64 Tetherwalk.exe --headless "$@" >"$log" 2>&1)
}
fp() { grep "$2 " "$1" | tail -1 | sed "s/.*$2 //" | tr -d '\r'; }
MAKE="$SCRATCH/win-cp-make.log"; LOAD="$SCRATCH/win-cp-load.log"
run_exe "$MAKE" 420 --smoke=cp-make --smoke-state="Z:$SCRATCH/bench.raw" &
MPID=$!
end=$(( $(date +%s) + 400 ))
until grep -q "SMK-CP ok" "$MAKE" || grep -q "SMK-CP fail" "$MAKE" || [ "$(date +%s)" -gt "$end" ]; do sleep 3; done
check "the game loaded the bench state" grep -q "SMK-PRE overworld=true" "$MAKE"
check "Save now kept a checkpoint (index names a solo id)" grep -q "SMK-CP ok" "$MAKE"
CPID=$(grep "SMK-CP ok" "$MAKE" | tail -1 | sed 's/.*id=//' | tr -d '\r')
SAVED=$(fp "$MAKE" SMK-CPSAVED); CHANGED=$(fp "$MAKE" SMK-CHANGED)
pkill -f "Tetherwalk.exe --headless --smoke=cp-make" 2>/dev/null; kill $MPID 2>/dev/null; wait $MPID 2>/dev/null
sleep 3
SS=$(find "$WINEPREFIX" "$LIB" -name "${CPID:-none}.ss" 2>/dev/null | head -1)
say "    checkpoint  : ${CPID:-none} (${SS:-no file})"
say "    at checkpoint: $SAVED"
say "    after change : $CHANGED"
check "the .ss file of that id is on disk after the exe was closed" sh -c "[ -n '$SS' ] && [ -s '$SS' ]"
run_exe "$LOAD" 420 --smoke=cp-load &
LPID=$!
end=$(( $(date +%s) + 400 ))
until grep -q "SMK-CPLOAD " "$LOAD" || [ "$(date +%s)" -gt "$end" ]; do sleep 3; done
check "relaunch: the checkpoint is still in the index" grep -q "SMK-CP index id=$CPID" "$LOAD"
check "relaunch: the load reached the overworld" grep -q "SMK-CPLOAD done" "$LOAD"
FRESH=$(fp "$LOAD" SMK-CPBEFORE); GOT=$(fp "$LOAD" SMK-CPLOADED)
pkill -f "Tetherwalk.exe --headless --smoke=cp-load" 2>/dev/null; kill $LPID 2>/dev/null; wait $LPID 2>/dev/null
say "    fresh game  : $FRESH"
say "    after load  : $GOT"
check "the loaded game equals the checkpoint (overworld, money 12345, map and position)" sh -c "[ -n '$SAVED' ] && [ '$SAVED' = '$GOT' ] && echo '$GOT' | grep -q 'money=12345'"
check "the marker moved in between (changed 54321, fresh game differs)" sh -c "echo '$CHANGED' | grep -q 'money=54321' && [ '$FRESH' != '$GOT' ]"
check "the settings were written in the same folder" test -s "$CFG"
check "no SCRIPT ERROR in either log" sh -c "! grep -E 'SCRIPT ERROR' '$MAKE' '$LOAD'"
say "== $FAILS failed"
exit "$FAILS"
