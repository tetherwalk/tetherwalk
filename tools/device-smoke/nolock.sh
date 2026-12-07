#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Usage: sh nolock.sh <command> [args...]   Runs the command with every inherited file descriptor that points at the bench lock closed.
# Why: ~/.cache/tetherwalk-godot.lock is a flock, and a flock belongs to the open file description, so ANY process that inherits the lock's
# fd keeps the lock for as long as it lives. The adb server (and the emulator) are daemons: the first `adb` call under a locked job
# forks one that outlives the job, and every later gate then waited out its 3600 s. Everything in android-common.sh
# that can start such a daemon goes through this file. The locked job itself keeps its own copy of the fd: nothing here unlocks it.
# Limit: dash can only close fds 0-9, which covers what flock(1) uses (3, or the N of `flock N`).
for lock in "${GODOT_LOCK:-}" "${TETHERWALK_GODOT_LOCK:-}" "${GATE_PREP_LOCK_FILE:-}" "$HOME/.cache/tetherwalk-godot.lock"; do
  [ -n "$lock" ] && [ -e "$lock" ] || continue
  for n in 3 4 5 6 7 8 9; do
    [ -e "/proc/self/fd/$n" ] && [ "/proc/self/fd/$n" -ef "$lock" ] && eval "exec $n>&-"
  done
done
exec "$@"
