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

build_lock_file() { echo "${BUILD_LOCK_FILE:-${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/build.lock}"; }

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

# build_lock_acquire <script> [args...]: on Linux, return at once when an ancestor holds the lock (or flock is missing);
# otherwise run `sh <script> args...` under the lock, waiting for whoever holds it, and exit with its status. The lock lives as long
# as that child and is released when it ends, however it ends. Returns only when no lock is needed.
build_lock_acquire() {
  [ "$(uname -s)" = Linux ] || return 0
  command -v flock >/dev/null 2>&1 || return 0
  bl_script=$1; shift
  bl_file=$(build_lock_file)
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
