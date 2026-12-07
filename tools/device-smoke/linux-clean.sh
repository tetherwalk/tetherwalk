#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Test: the Linux package on a CLEAN system, in a throwaway container (headless, no window on any screen).
# The container is a stock distribution image with nothing of ours and no extra packages: it holds only the unpacked archive (read-only)
# and, for the last two checks, one ROM. The first boots the executable to the main screen, the second hosts a Local game and runs frames, the third checks that a save survives closing.
# Usage: sh tools/device-smoke/linux-clean.sh [ARCHIVE.tar.gz] [IMAGE] [ROM]
#   ARCHIVE  default: the newest ~/builds/Tetherwalk-build*-linux.tar.gz, else portal/dist/linux packed on the fly
#   IMAGE    default debian:12-slim (glibc 2.36); also run it with ubuntu:22.04 (glibc 2.35) and a newer one before a release
#   ROM      default ~/roms/Emerald-USA.gba (the ROM checks are skipped, said out loud, when it is missing)
# Needs docker. Everything it writes goes under $LINUX_CLEAN_SCRATCH (default $TMPDIR/linux-clean); nothing else on this machine is touched.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ARCHIVE="${1:-}"
IMAGE="${2:-debian:12-slim}"
ROM="${3:-$HOME/roms/Emerald-USA.gba}"
SCRATCH="${LINUX_CLEAN_SCRATCH:-${TMPDIR:-/tmp}/linux-clean}"
FAILS=0
say() { printf '%s\n' "$*"; }
check() { # check "name" <command...>
  name="$1"; shift
  if "$@" >/dev/null 2>&1; then say "  ok    $name"; else say "  FAIL  $name"; FAILS=$((FAILS + 1)); fi
}
command -v docker >/dev/null 2>&1 || { say "docker is missing"; exit 2; }
rm -rf "$SCRATCH"; mkdir -p "$SCRATCH/pkg" "$SCRATCH/roms" "$SCRATCH/home"
if [ -z "$ARCHIVE" ]; then
  ARCHIVE=$(ls -t "$HOME"/builds/Tetherwalk-build*-linux.tar.gz 2>/dev/null | head -1 || true)
fi
if [ -z "$ARCHIVE" ]; then
  [ -d "$ROOT/portal/dist/linux/Tetherwalk" ] || { say "no archive and no portal/dist/linux (run sh portal/export.sh --linux)"; exit 2; }
  ARCHIVE="$SCRATCH/packed.tar.gz"
  (cd "$ROOT/portal/dist/linux" && tar -czf "$ARCHIVE" Tetherwalk)
fi
[ -f "$ARCHIVE" ] || { say "archive not found: $ARCHIVE"; exit 2; }
tar -xzf "$ARCHIVE" -C "$SCRATCH/pkg"
SHA=f3ae088181bf583e55daf962a92bb46f4f1d07b7
HAVE_ROM=0
if [ -f "$ROM" ]; then HAVE_ROM=1; cp "$ROM" "$SCRATCH/roms/$SHA.gba"; fi
chmod -R a+rX "$SCRATCH/pkg"; chmod 777 "$SCRATCH/home" "$SCRATCH/roms"
say "archive: $ARCHIVE"
say "image:   $IMAGE ($(docker run --rm "$IMAGE" sh -c 'ldd --version 2>&1 | head -1' 2>/dev/null))"

# run_in SECS LOG [game args]: the launcher inside the clean container as an ordinary user with an empty home, killed after SECS
run_in() {
  secs="$1"; log="$2"; shift 2
  docker run --rm --user 1000:1000 -e HOME=/srv/p -e XDG_DATA_HOME=/srv/p/.local/share -e XDG_CONFIG_HOME=/srv/p/.config \
    -e COOP_PORTAL_CFG=/srv/p/portal.cfg -e COOP_PORTAL_ROMS=/roms \
    -v "$SCRATCH/pkg:/app:ro" -v "$SCRATCH/home:/srv/p" -v "$SCRATCH/roms:/roms" -w /app/Tetherwalk "$IMAGE" \
    timeout "$secs" ./Tetherwalk.sh --headless "$@" >"$log" 2>&1
}

say "== the unpacked archive boots on a clean $IMAGE"
check "the launcher and the executable are executable" sh -c "test -x '$SCRATCH/pkg/Tetherwalk/Tetherwalk.sh' && test -x '$SCRATCH/pkg/Tetherwalk/Tetherwalk.x86_64'"
run_in 90 "$SCRATCH/boot.log" --quit-after 400
check "main screen reached ([portal] lobby)" grep -q "\[portal\] lobby" "$SCRATCH/boot.log"
check "no SCRIPT ERROR / parse error / missing library in the log" sh -c "! grep -E 'SCRIPT ERROR|Parse Error|cannot open shared object|GDExtension.*(failed|error)' '$SCRATCH/boot.log'"
COOP_PORTAL_SELFTEST=1 docker run --rm --user 1000:1000 -e HOME=/srv/p -e COOP_PORTAL_SELFTEST=1 -e COOP_PORTAL_CFG=/srv/p/selftest.cfg \
  -v "$SCRATCH/pkg:/app:ro" -v "$SCRATCH/home:/srv/p" -w /app/Tetherwalk "$IMAGE" timeout 90 ./Tetherwalk.sh --headless >"$SCRATCH/selftest.log" 2>&1
check "extension loads and the lua client is found (SELFTEST)" grep -q "SELFTEST extension=true lua=true" "$SCRATCH/selftest.log"

if [ "$HAVE_ROM" = 1 ]; then
  say "== a Local game runs frames on the clean system"
  run_in 60 "$SCRATCH/host.log" --smoke=local-host
  check "host started a Local game" grep -q "local-host: started" "$SCRATCH/host.log"
  check "host heartbeat in_room=true" grep -q "hb in_room=true" "$SCRATCH/host.log"
  t1=$(grep "hb in_room" "$SCRATCH/host.log" | head -1 | sed 's/.*ticks=//'); t2=$(grep "hb in_room" "$SCRATCH/host.log" | tail -1 | sed 's/.*ticks=//')
  check "host runs frames (${t1:-?} -> ${t2:-?})" test "${t2:-0}" -gt "${t1:-0}"
  check "no SCRIPT ERROR in the host log" sh -c "! grep -E 'SCRIPT ERROR' '$SCRATCH/host.log'"
  say "== a save survives closing the program"
  SAV=$(find "$SCRATCH/roms" "$SCRATCH/home" -name '*.sav' 2>/dev/null | head -1)
  check "a .sav exists after the program was closed" test -n "$SAV"
  h1=; h2=
  [ -z "$SAV" ] || h1=$(sha256sum "$SAV" | cut -d' ' -f1)
  run_in 40 "$SCRATCH/relaunch.log" --quit-after 400
  check "relaunch reaches the main screen" grep -q "\[portal\] lobby" "$SCRATCH/relaunch.log"
  [ -z "$SAV" ] || h2=$(sha256sum "$SAV" | cut -d' ' -f1)
  check "the .sav is unchanged after the relaunch" test -n "$h1" -a "$h1" = "$h2"
else
  say "== the ROM checks SKIPPED: no ROM at $ROM"
fi
say "failures: $FAILS"
exit "$FAILS"
