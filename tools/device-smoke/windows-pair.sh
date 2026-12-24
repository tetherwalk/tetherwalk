#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# The Windows export under wine (headless). First, boot the exe to the main screen (candidate zip OR a test build); then host a Local
# game with the --smoke=local-host flag against a Linux headless seat and both run frames; then check that a save survives closing the exe.
# Usage: sh tools/device-smoke/windows-pair.sh [EXE_DIR_OF_CANDIDATE_ZIP] [TEST_EXE_DIR] [ROM]
#   The boot check runs on the candidate (default: unzip of ~/builds/Tetherwalk-<build>-rc-windows.zip into $SMOKE_SCRATCH/win);
#   The other checks need the --smoke entry, so they run on a test build (default: portal/dist/Tetherwalk from `sh portal/export.sh`, which needs the
#   extension DLL in portal/project/bin/; it is the same DLL as the zip's).
. "$(dirname "$0")/android-common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CAND="${1:-$SCRATCH/win/Tetherwalk}"
TEST="${2:-$ROOT/portal/dist/Tetherwalk}"
ROM="${3:-$HOME/roms/Emerald-USA.gba}"
SHA=f3ae088181bf583e55daf962a92bb46f4f1d07b7
export WINEPREFIX="$SCRATCH/wineprefix" WINEDEBUG=-all
if [ ! -f "$CAND/Tetherwalk.exe" ]; then
  mkdir -p "$SCRATCH/win" && unzip -oq "$APKS/Tetherwalk-<build>-rc-windows.zip" -d "$SCRATCH/win"
fi
LIB="$SCRATCH/winlib"; rm -rf "$LIB"; mkdir -p "$LIB/roms"; cp "$ROM" "$LIB/roms/$SHA.gba"
CFG="$SCRATCH/win-portal.cfg"; rm -f "$CFG"
winpath() { printf 'Z:%s' "$1"; }
run_exe() { # run_exe DIR LOG SECS [game args]: wine under --headless, killed after SECS (a timeout is how the exe is "closed")
  d="$1"; log="$2"; secs="$3"; shift 3
  (cd "$d" && COOP_PORTAL_CFG="$(winpath "$CFG")" COOP_PORTAL_ROMS="$(winpath "$LIB/roms")" timeout "$secs" wine64 Tetherwalk.exe --headless "$@" >"$log" 2>&1)
}
say "== candidate exe boots to the main screen under wine"
run_exe "$CAND" "$SCRATCH/win-boot.log" 40 --quit-after 400
check "main screen reached ([portal] lobby)" grep -q "\[portal\] lobby" "$SCRATCH/win-boot.log"
check "no SCRIPT ERROR / parse error in the log" sh -c "! grep -E 'SCRIPT ERROR|Parse Error' '$SCRATCH/win-boot.log'"
(cd "$CAND" && COOP_PORTAL_SELFTEST=1 timeout 60 wine64 Tetherwalk.exe --headless 2>&1 | grep -q "SELFTEST extension=true lua=true")
check "extension loads and the lua client is found (SELFTEST)" test $? -eq 0
say "== Local game under wine (test build) + Linux headless seat"
if [ ! -f "$TEST/Tetherwalk.exe" ]; then say "  FAIL  no test build at $TEST (run sh portal/export.sh)"; exit 2; fi
# A port of its own: anything else on this machine may hold 7777 (a relay, another check), and the host could not listen
PORT="$(node -e 'const s=require("net").createServer().listen(0,()=>{console.log(s.address().port);s.close()})')"
export COOP_LOCAL_PORT="$PORT"
JLOG="$SCRATCH/win-joiner.log"; : >"$JLOG"; : >"$SCRATCH/win-host.log"
run_exe "$TEST" "$SCRATCH/win-host.log" 120 --smoke=local-host &
HPID=$!
end=$(( $(date +%s) + 90 )) # the joiner starts only once the host listens (wine boots slowly)
until grep -qE "local-host: (started|port)" "$SCRATCH/win-host.log" || [ "$(date +%s)" -gt "$end" ]; do sleep 2; done
XDG_DATA_HOME="$SCRATCH/win-joiner-data" godot --headless --path "$ROOT/portal/project" --script "$ROOT/tools/device-smoke/join_seat.gd" -- \
  --rom="$ROM" --server="127.0.0.1:$PORT" --secs=60 --hold=15 >"$JLOG" 2>&1
wait $HPID 2>/dev/null
check "host started a Local game" grep -q "local-host: started" "$SCRATCH/win-host.log"
check "host heartbeat in_room=true" grep -q "hb in_room=true" "$SCRATCH/win-host.log"
t1=$(grep "hb in_room" "$SCRATCH/win-host.log" | head -1 | sed 's/.*ticks=//'); t2=$(grep "hb in_room" "$SCRATCH/win-host.log" | tail -1 | sed 's/.*ticks=//')
check "host runs frames ($t1 -> $t2)" test "${t2:-0}" -gt "${t1:-0}"
check "joiner joined and stayed in the room" sh -c "grep -q 'joined_the_room=ok' '$JLOG' && grep -q 'still_in_room_after_hold=ok' '$JLOG'"
check "no SCRIPT ERROR in the host log" sh -c "! grep -E 'SCRIPT ERROR' '$SCRATCH/win-host.log'"
say "== a save survives closing the exe"
SAV=$(find "$LIB" -name '*.sav' | head -1)
check "a .sav exists after the exe was closed" test -n "$SAV"
[ -n "$SAV" ] && h1=$(sha256sum "$SAV" | cut -d' ' -f1)
run_exe "$TEST" "$SCRATCH/win-relaunch.log" 30 --quit-after 400
check "relaunch reaches the main screen" grep -q "\[portal\] lobby" "$SCRATCH/win-relaunch.log"
[ -n "$SAV" ] && h2=$(sha256sum "$SAV" | cut -d' ' -f1)
check "the .sav is unchanged after the relaunch" test -n "${h1:-}" -a "${h1:-}" = "${h2:-x}"
say "failures: $FAILS"; exit "$FAILS"
