#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# The portal build lock, sourced by portal/build.sh (and by portal/build-lock.test.mjs, which proves the logic without compiling).
# Every portal/build.sh run on a Linux host writes into the one shared cache ${COOP_PORTAL_CACHE:-~/.cache/coop-portal} (sources, libraries,
# the extension build tree, which is dropped and reconfigured whenever another worktree builds). Two runs at once corrupt it: the PR 490
# gate died on "opening dependency file ... option_button.cpp.o.d: No such file or directory" while another worktree was building.
# So a run waits for the other one instead: flock on BUILD_LOCK_FILE (default ~/.cache/coop-portal/build.lock), up to BUILD_LOCK_WAIT
# seconds (default 3600). It is NOT the Godot lock (tetherwalk-godot.lock): tools/gate-prep.sh already runs build.sh under that one, and
# taking it here would deadlock the gate. The order is always tetherwalk-godot.lock -> build.lock, never the reverse.
# Re-entrant: when an ancestor process already holds the lock (build.sh calling build.sh), it is not taken again.

macos_cache_root() { printf '%s\n' "${COOP_PORTAL_CACHE:-$HOME/Library/Caches/coop-portal}"; }

build_lock_file() {
  if [ "${1:-$(uname -s)}" = Darwin ]; then
    bl_root=$(macos_cache_root) || return 1
    printf '%s\n' "${BUILD_LOCK_FILE:-$bl_root/build.lock}"
  else
    echo "${BUILD_LOCK_FILE:-${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/build.lock}"
  fi
}

# Darwin has no flock command. FD 9 belongs to the shell, so the lock survives Python's exit.
# Cooperative builds reserve FD 9 and leave its offset untouched. The random offset
# follows the open description across fork/exec, without writing any lock file bytes.
# Never flock an inherited FD: a competing holder could exit just after our probe.
build_lock_macos_fd() {
  python3 -IB - "$1" "$2" "${BUILD_LOCK_WAIT:-3600}" "${BUILD_LOCK_QUIET:-}" <<'PY'
import fcntl, math, os, secrets, sys, time

path, mode, seconds, quiet = sys.argv[1:]
base = 1 << 42

def inherited_lock():
    offset = os.lseek(9, 0, os.SEEK_CUR)
    if not base <= offset < 2 * base or str(offset) != os.environ.get("BUILD_LOCK_MACOS_HELD"):
        return False
    with open(path, "rb") as probe:
        try:
            fcntl.flock(probe, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except BlockingIOError:
            return True
    return False

try:
    matches = os.path.samefile(9, path)
    if matches and mode == "inherit":
        matches = inherited_lock()
except OSError:
    matches = False
if mode == "inherit":
    print("locked" if matches else "open")
    sys.exit(0)
if not matches:
    sys.exit(f"portal build: wrong lock FD for {path}")

try:
    wait = float(seconds)
    if not math.isfinite(wait) or wait < 0:
        raise ValueError
except ValueError:
    sys.exit(f"portal build: invalid BUILD_LOCK_WAIT: {seconds}")

deadline = time.monotonic() + wait
while True:
    try:
        fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
        print(os.lseek(9, base + secrets.randbelow(base), os.SEEK_SET))
        break
    except BlockingIOError:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            print(f"portal build: could not take {path} within {seconds} s", file=sys.stderr)
            sys.exit(99)
        if not quiet:
            print(f"portal build: another portal build holds {path}, waiting up to {seconds} s", file=sys.stderr, flush=True)
            quiet = True
        time.sleep(min(0.1, remaining))
    except OSError as error:
        sys.exit(f"portal build: cannot lock {path}: {error}")
PY
}

build_lock_macos() {
  command -v python3 >/dev/null 2>&1 || { echo "missing tool: python3 (required for the macOS build lock)" >&2; exit 1; }
  bl_file=$(build_lock_file Darwin)
  mkdir -p "$(dirname "$bl_file")" || exit 1
  if [ -e "$bl_file" ] && [ ! -f "$bl_file" ]; then
    echo "portal build: not a regular lock file: $bl_file" >&2
    exit 1
  fi
  bl_state=open
  if [ -n "${BUILD_LOCK_MACOS_HELD:-}" ]; then
    bl_state=$(build_lock_macos_fd "$bl_file" inherit) || exit "$?"
  fi
  if [ "$bl_state" = locked ]; then
    [ -n "${BUILD_LOCK_QUIET:-}" ] || echo "portal build: using inherited lock FD for $bl_file"
    return 0
  fi
  exec 9>>"$bl_file"
  bl_token=$(build_lock_macos_fd "$bl_file" acquire) || exit "$?"
  case $bl_token in
    ''|*[!0-9]*) echo "portal build: could not verify lock FD for $bl_file" >&2; exit 1 ;;
  esac
  export BUILD_LOCK_MACOS_HELD="$bl_token"
}

build_lock_held_by_ancestor() { # build_lock_held_by_ancestor <file>: 0 when this shell's own ancestry holds a flock on it (same walk as tools/gate-prep.sh)
  [ -r /proc/locks ] || return 1
  bl_ino=$(stat -c %i "$1" 2>/dev/null) || return 1
  bl_holders=$(awk -v i="$bl_ino" '$2 != "->" { n = split($6, a, ":"); if (a[n] == i) print $5 }' /proc/locks)
  [ -n "$bl_holders" ] || return 1
  bl_p=$$
  while [ -n "$bl_p" ] && [ "$bl_p" -gt 1 ]; do
    for bl_h in $bl_holders; do
      [ "$bl_h" = "$bl_p" ] && return 0
    done
    bl_p=$(ps -o ppid= -p "$bl_p" 2>/dev/null | tr -d ' ')
  done
  return 1
}

# build_lock_acquire <script> [args...]: on Darwin, return with FD 9 locked.
# On Linux, return at once when an ancestor holds the lock (or flock is missing);
# otherwise run `sh <script> args...` under the lock, waiting for whoever holds it, and exit with its status. The lock lives as long
# as that child and is released when it ends, however it ends. Returns only when no lock is needed.
build_lock_acquire() {
  bl_host=$(uname -s) || exit 1
  case $bl_host in
    Darwin) build_lock_macos; return ;;
    Linux) ;;
    *) return 0 ;;
  esac
  command -v flock >/dev/null 2>&1 || return 0
  bl_script=$1; shift
  bl_file=$(build_lock_file Linux)
  mkdir -p "$(dirname "$bl_file")"
  : >>"$bl_file"
  if build_lock_held_by_ancestor "$bl_file"; then
    [ -n "${BUILD_LOCK_QUIET:-}" ] || echo "portal build: $bl_file is already held by an ancestor build, not taking it again"
    unset BUILD_LOCK_QUIET
    return 0
  fi
  bl_wait=${BUILD_LOCK_WAIT:-3600}
  # a held lock is announced once; the wait itself is silent
  if ! flock -n "$bl_file" true 2>/dev/null; then
    echo "portal build: another portal build holds $bl_file, waiting up to $bl_wait s for it"
  fi
  bl_rc=0
  BUILD_LOCK_QUIET=1 flock -w "$bl_wait" -E 99 "$bl_file" sh "$bl_script" "$@" || bl_rc=$?
  [ "$bl_rc" -ne 99 ] || echo "portal build: could not take $bl_file within $bl_wait s" >&2
  exit "$bl_rc"
}
