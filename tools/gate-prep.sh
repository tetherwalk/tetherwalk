#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# gate_prep: make this worktree ready before any test runs, built from this worktree's own sources.
# A fresh or stale worktree used to fail 20 minutes into check.sh on setup, not on code. Linux only (the Windows host keeps its own flow).
# Sourced by check.sh (which calls it first; GATE_PREP_ONLY=1 stops check.sh right after it; GATE_PREP=0 skips it).
# Also runs alone: sh tools/gate-prep.sh
#   1. portal/project/bin/libmgba_godot.linux.template_release.x86_64.so: missing, or older than the native classes registered in
#      portal/src (a GDREGISTER_CLASS(X) whose name X is not inside the .so, e.g. VoiceCrypto after a merge) -> sh portal/build.sh --linux
#      (incremental: the libraries live in ~/.cache/coop-portal, shared by all worktrees). Also rebuilt when it is not the .so gate-prep
#      last built here from the current native sources (.local/gate-prep-extension.stamp: the hash of portal/src, CMakeLists.txt and
#      build.sh, and the hash of the .so), so a .so copied from another checkout is rebuilt once. A build is kept in
#      ~/.cache/coop-portal/by-source (the last 8), so a new worktree with the same native sources and compiler takes it from there.
#   2. .local/bin/coophost: missing, or older than harness/host/coophost.c -> sh harness/build.sh (libraries cached in ~/.cache/coop-build).
#   3. portal/project/.godot: missing, incomplete, or a `class_name X` in portal/project/**/*.gd (not under android/, the generated
#      Gradle template) that is absent from
#      .godot/global_script_class_cache.cfg (a content check, never a timestamp) -> dropped and imported again, under
#      ~/.cache/tetherwalk-godot.lock (flock) like every other Godot run. Godot 4.7.2 itself crashes in some of them (a data race between its
#      import threads): the import runs on one CPU, and a crash is retried up to 4 tries, log kept.
# A build that cannot run (missing tool) fails at once with one line saying what to install or run.
# Prints nothing when everything is in place (well under a second). Returns 0 ready, 1 not ready.

gp_run() { # gp_run <label> <cmd...>: run quietly; on failure print the tail of its output and return 1
  gp_label=$1; shift
  gp_log=$(mktemp "${TMPDIR:-/tmp}/gate-prep.XXXXXX") || return 1
  echo "gate-prep: $gp_label ..."
  gp_t0=$(date +%s)
  "$@" >"$gp_log" 2>&1
  gp_rc=$?
  echo "gate-prep: done in $(( $(date +%s) - gp_t0 )) s (exit $gp_rc)"
  if [ "$gp_rc" -ne 0 ]; then
    tail -n 20 "$gp_log" | cut -c1-300; echo "FAIL: gate-prep: $gp_label failed (exit $gp_rc)"
    [ -n "${gp_keep:-}" ] && mkdir -p "$(dirname "$gp_keep")" && cp "$gp_log" "$gp_keep" && echo "gate-prep: its whole log is kept in $gp_keep"
  fi
  rm -f "$gp_log"
  return "$gp_rc"
}

gp_need_tools() { # gp_need_tools <hint> <tool...>: one clear line when a build tool is missing
  gp_hint=$1; shift
  for gp_t in "$@"; do
    command -v "$gp_t" >/dev/null 2>&1 || { echo "FAIL: gate-prep: tool '$gp_t' is missing, cannot build ($gp_hint)"; return 1; }
  done
}

gp_lock_file() { echo "${GATE_PREP_LOCK_FILE:-$HOME/.cache/tetherwalk-godot.lock}"; }

gp_lock_held_by_ancestor() { # gp_lock_held_by_ancestor <file>: 0 when this shell's own ancestry holds a flock on it (same walk as pr-check.sh)
  [ -r /proc/locks ] || return 1
  gp_ino=$(stat -c %i "$1" 2>/dev/null) || return 1
  gp_holders=$(awk -v i="$gp_ino" '$2 != "->" { n = split($6, a, ":"); if (a[n] == i) print $5 }' /proc/locks)
  [ -n "$gp_holders" ] || return 1
  gp_p=$$
  while [ -n "$gp_p" ] && [ "$gp_p" -gt 1 ]; do
    for gp_h in $gp_holders; do
      [ "$gp_h" = "$gp_p" ] && return 0
    done
    gp_p=$(ps -o ppid= -p "$gp_p" 2>/dev/null | tr -d ' ')
  done
  return 1
}

gp_locked() { # gp_locked <cmd...>: run under the Godot lock, unless an ancestor (pr-check.sh's gate) already holds it: taking it again would wait forever
  gp_lf=$(gp_lock_file)
  if ! command -v flock >/dev/null 2>&1; then "$@"; return; fi
  if gp_lock_held_by_ancestor "$gp_lf"; then
    echo "gate-prep: tetherwalk-godot.lock is already held by an ancestor (the gate), not taking it again"
    "$@"; return
  fi
  # the lock is held by other sessions' runs, sometimes for many minutes: wait for it (GATE_PREP_LOCK_WAIT s, default 1 h)
  gp_w0=$(date +%s)
  ( flock -w "${GATE_PREP_LOCK_WAIT:-3600}" 9 || { echo "could not take $gp_lf within ${GATE_PREP_LOCK_WAIT:-3600} s"; exit 1; }
    echo "gate-prep: waited $(( $(date +%s) - gp_w0 )) s for tetherwalk-godot.lock"
    "$@" ) 9>>"$gp_lf"
}

gp_one_cpu() { # gp_one_cpu <cmd...>: run on one allowed CPU (no taskset or no /proc: run it plainly)
  gp_cpu=$(sed -n 's/^Cpus_allowed_list:.*[^0-9]\([0-9][0-9]*\)$/\1/p' /proc/self/status 2>/dev/null)
  if [ -n "$gp_cpu" ] && command -v taskset >/dev/null 2>&1; then taskset -c "$gp_cpu" "$@"; else "$@"; fi
}

gp_ext_src() { # the hash of the native sources
  (cd "$gp_root/portal" && find src CMakeLists.txt build.sh -type f -print0 2>/dev/null | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-64)
}
gp_ext_stamp() { # two lines: the hash of the native sources, the hash of the built .so
  gp_ext_src
  sha256sum < "$gp_so" 2>/dev/null | cut -c1-64
}

gp_ext_kept() { # the kept build for the current native sources and compiler: <cache>/by-source/<hash>.so, with its own hash beside it
  gp_key=$( { gp_ext_src; g++ --version 2>/dev/null | head -n 1; } | sha256sum | cut -c1-64)
  echo "${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/by-source/$gp_key.so"
}
gp_ext_take() { # 0 when the kept build is whole and now in place (moved in at once: a running test never sees half a file)
  gp_kept=$(gp_ext_kept)
  [ -f "$gp_kept" ] && [ "$(sha256sum < "$gp_kept" | cut -c1-64)" = "$(cat "$gp_kept.sha256" 2>/dev/null)" ] || return 1
  mkdir -p "$(dirname "$gp_so")" && cp "$gp_kept" "$gp_so.part" && mv -f "$gp_so.part" "$gp_so" && touch "$gp_kept"
}
gp_ext_keep() { # keeps the build just made; a failure here is no reason to stop
  gp_kept=$(gp_ext_kept)
  mkdir -p "$(dirname "$gp_kept")" && cp "$gp_so" "$gp_kept.$$" && sha256sum < "$gp_so" | cut -c1-64 > "$gp_kept.sha256" && mv -f "$gp_kept.$$" "$gp_kept"
  # shellcheck disable=SC2012 # the names are hashes
  ls -t "$(dirname "$gp_kept")"/*.so 2>/dev/null | tail -n +9 | while IFS= read -r gp_old; do rm -f "$gp_old" "$gp_old.sha256"; done
  return 0
}

gate_prep() {
  gp_root=${ROOT:-$PWD}
  [ "$(uname -s)" = Linux ] || return 0
  { [ -d "$gp_root/portal/src" ] && [ -f "$gp_root/portal/build.sh" ]; } || return 0
  gp_so="$gp_root/portal/project/bin/libmgba_godot.linux.template_release.x86_64.so"

  # 1. the extension
  gp_build=
  gp_stamp="$gp_root/.local/gate-prep-extension.stamp"
  if [ ! -f "$gp_so" ]; then gp_build="missing"
  else
    for gp_c in $(grep -hoE 'GDREGISTER_[A-Z_]*CLASS\([A-Za-z0-9_]+\)' "$gp_root"/portal/src/*.cpp 2>/dev/null | sed 's/.*(\(.*\))/\1/'); do
      grep -q -a "$gp_c" "$gp_so" || { gp_build="lacks the native class $gp_c"; break; }
    done
    # A change inside a class that already exists keeps every class name in the .so, so the names alone miss it: a .so copied from
    # another checkout or left from before a merge would run the native checks (the echo canceller's, say) against other code.
    [ -z "$gp_build" ] && [ "$(cat "$gp_stamp" 2>/dev/null)" != "$(gp_ext_stamp)" ] && gp_build="not built here from the current portal/src"
  fi
  if [ -n "$gp_build" ] && command -v sha256sum >/dev/null 2>&1 && gp_ext_take; then
    mkdir -p "$gp_root/.local" && gp_ext_stamp > "$gp_stamp"
    gp_build=
  fi
  if [ -n "$gp_build" ]; then
    gp_need_tools "apt install build-essential cmake ninja-build python3 curl, then sh portal/build.sh --linux" gcc g++ ar cmake ninja python3 curl sha256sum || return 1
    rm -f "$gp_so" # a copied .so is newer than the cached objects, and Ninja would keep it instead of linking again
    gp_run "building the portal extension ($gp_build)" sh "$gp_root/portal/build.sh" --linux || return 1
    [ -f "$gp_so" ] || { echo "FAIL: gate-prep: portal/build.sh --linux ran but $gp_so is still missing"; return 1; }
    mkdir -p "$gp_root/.local" && gp_ext_stamp > "$gp_stamp"
    gp_ext_keep
  fi

  # 2. the bench host
  gp_host_src="$gp_root/harness/host/coophost.c"
  if [ ! -f "$gp_root/.local/bin/coophost" ] || [ "$gp_host_src" -nt "$gp_root/.local/bin/coophost" ]; then
    gp_need_tools "apt install build-essential cmake ninja-build pkg-config, then sh harness/build.sh" gcc ar cmake ninja pkg-config curl sha256sum tar || return 1
    pkg-config --exists epoxy libpng zlib gl || { echo "FAIL: gate-prep: -dev packages missing (apt install libepoxy-dev libpng-dev zlib1g-dev libgl-dev, then sh harness/build.sh)"; return 1; }
    gp_run "building the bench host (.local/bin/coophost)" sh "$gp_root/harness/build.sh" || return 1
    [ -f "$gp_root/.local/bin/coophost" ] || { echo "FAIL: gate-prep: harness/build.sh ran but .local/bin/coophost is still missing"; return 1; }
  fi

  # 3. the Godot import cache
  gp_engine=${GODOT:-$(command -v godot 2>/dev/null || true)}
  [ -x "$gp_engine" ] || return 0 # no Godot: check.sh skips the portal checks with its own warning
  gp_proj="$gp_root/portal/project"
  gp_cache="$gp_proj/.godot/global_script_class_cache.cfg"
  gp_imp=
  if [ ! -f "$gp_proj/.godot/extension_list.cfg" ] || [ ! -d "$gp_proj/.godot/imported" ]; then gp_imp="no import cache"
  else
    # portal/project/android is export.sh's generated Gradle template (git-ignored; Godot's own test scripts with class_names): not project code
    for gp_n in $(find "$gp_proj" \( -path "$gp_proj/.godot" -o -path "$gp_proj/android" \) -prune -o -name '*.gd' -type f -print0 2>/dev/null \
        | xargs -0 grep -hoE '^[[:space:]]*class_name[[:space:]]+[A-Za-z0-9_]+' 2>/dev/null | awk '{print $2}'); do
      grep -q "\"$gp_n\"" "$gp_cache" 2>/dev/null || { gp_imp="class_name $gp_n is not in the class cache"; break; }
    done
  fi
  if [ -n "$gp_imp" ]; then
    gp_imp_try() {
      rm -rf "$gp_proj/.godot"
      gp_locked gp_one_cpu timeout 180 "$gp_engine" --headless --path "$gp_proj" --import
    }
    # Two tries for an ordinary failure (exit < 128); a crash (128 + signal) of the engine gets GATE_PREP_IMPORT_TRIES in all (default 4).
    gp_n=1; gp_what="importing portal/project ($gp_imp)"; gp_tries=${GATE_PREP_IMPORT_TRIES:-4}
    while :; do
      gp_keep="$gp_root/.local/gate-prep-import.$gp_n.log"
      gp_run "$gp_what" gp_imp_try; gp_irc=$?
      gp_keep=
      [ "$gp_irc" -eq 0 ] && break
      gp_n=$((gp_n + 1))
      if [ "$gp_irc" -ge 128 ]; then
        [ "$gp_n" -gt "$gp_tries" ] && { echo "FAIL: gate-prep: Godot crashed in every import ($gp_tries tries)"; return 1; }
        echo "gate-prep: Godot crashed while importing (exit $gp_irc)"
      elif [ "$gp_n" -gt 2 ]; then return 1
      fi
      gp_what="importing portal/project again (try $gp_n)"
    done
    [ "$gp_n" -gt 1 ] && echo "gate-prep: the import passed on try $gp_n"
  fi
  return 0
}

# standalone: sh tools/gate-prep.sh
case "$0" in
  *gate-prep.sh) ROOT=$(cd "$(dirname "$0")/.." && pwd); gate_prep; exit $? ;;
esac
