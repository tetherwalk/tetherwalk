#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Test: a save made while playing survives closing the Windows exe (wine, headless). The test build loads a bench state, presses
# START > SAVE through the game's own menu (--smoke=save-make), is killed, then a second run (--smoke=save-resume) must load the slot
# and land on the overworld with the same money, map and position (the Lua fingerprint), not merely find a .sav file.
# Usage: sh tools/device-smoke/windows-save.sh [TEST_EXE_DIR] [BENCH_STATE.ss0] [ROM]
#   TEST_EXE_DIR defaults to portal/dist/Tetherwalk (sh portal/export.sh); the state defaults to the bench's .local-bpee/states/littleroot.ss0.
. "$(dirname "$0")/android-common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TEST="${1:-$ROOT/portal/dist/Tetherwalk}"
STATE="${2:-$ROOT/.local-bpee/states/littleroot.ss0}"
ROM="${3:-$HOME/roms/Emerald-USA.gba}"
SHA=f3ae088181bf583e55daf962a92bb46f4f1d07b7
export WINEPREFIX="$SCRATCH/wineprefix" WINEDEBUG=-all
say "== save while playing survives closing the exe, under wine"
[ -f "$TEST/Tetherwalk.exe" ] || { say "  FAIL  no test build at $TEST (run sh portal/export.sh)"; exit 2; }
node "$ROOT/tools/device-smoke/png-state.mjs" "$STATE" "$SCRATCH/bench.raw" || exit 2
LIB="$SCRATCH/winlib-save"; rm -rf "$LIB"; mkdir -p "$LIB/roms"; cp "$ROM" "$LIB/roms/$SHA.gba"
CFG="$SCRATCH/win-save-portal.cfg"; rm -f "$CFG"
run_exe() { # run_exe LOG SECS [game args]: wine under --headless, killed after SECS (that kill is how the exe is closed)
  log="$1"; secs="$2"; shift 2
  (cd "$TEST" && COOP_PORTAL_CFG="Z:$CFG" COOP_PORTAL_ROMS="Z:$LIB/roms" timeout "$secs" wine64 Tetherwalk.exe --headless "$@" >"$log" 2>&1)
}
MAKE="$SCRATCH/win-save-make.log"; RES="$SCRATCH/win-save-resume.log"
run_exe "$MAKE" 420 --smoke=save-make --smoke-state="Z:$SCRATCH/bench.raw" &
MPID=$!
end=$(( $(date +%s) + 400 ))
until grep -q "SMK-SAVE ok" "$MAKE" || grep -q "SMK-SAVE fail" "$MAKE" || [ "$(date +%s)" -gt "$end" ]; do sleep 3; done
check "the game loaded the bench state" grep -q "SMK-STATE true" "$MAKE"
check "START > SAVE wrote the game into the battery file" grep -q "SMK-SAVE ok" "$MAKE"
MADE=$(grep "SMK-SAVED" "$MAKE" | tail -1 | sed 's/.*SMK-SAVED //' | tr -d '\r')
pkill -f "Tetherwalk.exe --headless --smoke=save-make" 2>/dev/null; kill $MPID 2>/dev/null; wait $MPID 2>/dev/null
sleep 3
SAV=$(find "$LIB" "$WINEPREFIX" -name '*.sav' 2>/dev/null | head -1)
say "    battery file: ${SAV:-none} ($(wc -c <"${SAV:-/dev/null}") bytes)"
run_exe "$RES" 420 --smoke=save-resume &
RPID=$!
end=$(( $(date +%s) + 400 ))
until grep -q "SMK-RESUME done" "$RES" || [ "$(date +%s)" -gt "$end" ]; do sleep 3; done
check "relaunch: CONTINUE loaded the slot to the overworld" grep -q "SMK-RESUME done" "$RES"
GOT=$(grep "SMK-RESUME overworld" "$RES" | tail -1 | sed 's/.*SMK-RESUME //' | tr -d '\r')
pkill -f "Tetherwalk.exe --headless --smoke=save-resume" 2>/dev/null; kill $RPID 2>/dev/null; wait $RPID 2>/dev/null
say "    saved game : $MADE"
say "    resumed    : $GOT"
check "the resumed game equals the saved one (overworld, money 12345, map and position)" sh -c "[ -n '$MADE' ] && [ '$MADE' = '$GOT' ] && echo '$GOT' | grep -q 'money=12345'"
check "no SCRIPT ERROR in either log" sh -c "! grep -E 'SCRIPT ERROR' '$MAKE' '$RES'"
say "== $FAILS failed"
exit "$FAILS"
