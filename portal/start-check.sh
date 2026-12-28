#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Does a package start? Runs its Tetherwalk.exe headless under wine, or its Tetherwalk.x86_64 as it is, for up to 60 s, with a wine prefix,
# a config and a ROM folder of its own (all removed at the end), and fails if the log has a script error, if a node could not be added while
# the window was set up (the check for a new version was lost that way), if it never reaches the lobby, or if its emulator extension
# or its lua client does not load (the lobby is reached without them too). A release build can
# fail to load a script that the editor compiles, so this looks at the exported package, not at the sources.
# Usage: sh portal/start-check.sh <package folder>      exit 0 = it starts, 1 = it does not, 2 = nothing to run
# It stops only the processes of its own wine prefix.
set -u

PKG="${1:-}"
EXE=""
for f in Tetherwalk.exe Tetherwalk.x86_64; do [ -n "$PKG" ] && [ -f "$PKG/$f" ] && EXE=$f && break; done
[ -n "$EXE" ] || { echo "usage: sh portal/start-check.sh <folder with Tetherwalk.exe or Tetherwalk.x86_64>" >&2; exit 2; }
[ "$EXE" = Tetherwalk.x86_64 ] || command -v wine64 >/dev/null 2>&1 || { echo "start-check: wine64 not found" >&2; exit 2; }
W=$(mktemp -d "${TMPDIR:-/tmp}/start-check.XXXXXX") || exit 2
export WINEPREFIX="$W/prefix" WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml="
unset DISPLAY WAYLAND_DISPLAY

stop_own() { # every process whose environment names this run's prefix, never anyone else's
  for p in /proc/[0-9]*; do
    { tr '\0' '\n' <"$p/environ" | grep -qx "WINEPREFIX=$WINEPREFIX"; } 2>/dev/null || continue
    [ "${p#/proc/}" = "$$" ] || kill -9 "${p#/proc/}" 2>/dev/null
  done
}
trap 'stop_own; rm -rf "$W"' EXIT
trap 'exit 130' INT TERM

mkdir -p "$W/roms"
LOG="$W/start.log"
if [ "$EXE" = Tetherwalk.x86_64 ]; then
  (cd "$PKG" && HOME="$W" COOP_PORTAL_CFG="$W/portal.cfg" COOP_PORTAL_ROMS="$W/roms" timeout 60 ./Tetherwalk.x86_64 --headless --quit-after 1500 >"$LOG" 2>&1)
else
  timeout 180 wine64 wineboot -i >/dev/null 2>&1
  (cd "$PKG" && COOP_PORTAL_CFG="Z:$W/portal.cfg" COOP_PORTAL_ROMS="Z:$W/roms" timeout 60 wine64 Tetherwalk.exe --headless --quit-after 1500 >"$LOG" 2>&1)
fi

rc=0
if grep -E "SCRIPT ERROR|Parse Error|Compile Error|Failed to load script" "$LOG"; then echo "start-check: FAIL, script errors"; rc=1; fi
if grep -E "busy setting up children|is_inside_tree" "$LOG"; then echo "start-check: FAIL, something was lost while the window was set up"; rc=1; fi
if ! grep -q "\[portal\] lobby" "$LOG"; then echo "start-check: FAIL, the lobby was never reached"; tail -n 20 "$LOG"; rc=1; fi
# the portal's own smoke test (main.gd COOP_PORTAL_SELFTEST): it says whether the emulator extension and the lua client are there
SELF="$W/selftest.log"
if [ "$EXE" = Tetherwalk.x86_64 ]; then
  (cd "$PKG" && HOME="$W" COOP_PORTAL_CFG="$W/selftest.cfg" COOP_PORTAL_ROMS="$W/roms" COOP_PORTAL_SELFTEST=1 timeout 60 ./Tetherwalk.x86_64 --headless >"$SELF" 2>&1)
else
  (cd "$PKG" && COOP_PORTAL_CFG="Z:$W/selftest.cfg" COOP_PORTAL_ROMS="Z:$W/roms" COOP_PORTAL_SELFTEST=1 timeout 60 wine64 Tetherwalk.exe --headless >"$SELF" 2>&1)
fi
if ! grep -q "SELFTEST extension=true lua=true" "$SELF"; then
  echo "start-check: FAIL, the emulator extension or the lua client does not load"
  grep -E "SELFTEST|ERROR|rror loading|cannot open" "$SELF" | head -n 10
  rc=1
fi
[ "$rc" = 0 ] && echo "start-check: OK, $PKG starts"
exit "$rc"
