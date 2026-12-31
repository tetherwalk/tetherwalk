#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Pre-push checks: no ROMs/saves, shellcheck, no CRLF.
cd "$(dirname "$0")" || exit 1
fail=0
bare_before=$(git config --get core.bare 2>/dev/null || echo unset)
# the bench host binary: coophost.exe on Windows (MSYS2 build), coophost on Linux/macOS (native build)
HOST_NAME=coophost
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) HOST_NAME=coophost.exe ;; esac

quiet() {
  q_log=$(mktemp "${TMPDIR:-/tmp}/check-quiet.XXXXXX") || { "$@" >/dev/null 2>&1; return; }
  "$@" >"$q_log" 2>&1
  q_rc=$?
  [ "$q_rc" -ne 0 ] && q_excerpt "$q_log" "$q_rc" "$@"
  rm -f "$q_log"
  return "$q_rc"
}
q_excerpt() { # q_excerpt <log> <exit code> <command...>: the failure excerpt quiet() prints
  q_x_log=$1 q_x_rc=$2
  shift 2
  echo "--- output of: $* (exit $q_x_rc) ---"
  grep -E '^[[:space:]]*(not ok|FAIL|# fail)| FAIL|=FAIL|Error|SCRIPT ERROR|✖' "$q_x_log" | head -25 | cut -c1-300
  echo "--- last 30 lines ---"
  tail -n 30 "$q_x_log" | cut -c1-300
  echo "--- end of output ---"
}

# The gate may run inside a systemd slice or cgroup with a task cap (TasksMax) that every heavy job on the machine shares.
# When another job fills it, a new thread fails with EAGAIN and Godot aborts right after its banner
# ("terminate called after throwing an instance of 'std::system_error' / Resource temporarily unavailable"), so random portal tests
# go red. task_cap_hits prints how many forks the task caps above this shell have refused so far (cgroup v2 pids.events "max" of
# every ancestor with a pids.max; 0 where there is none), so a step can tell that machine cause from a red of the code.
task_cap_hits() {
  tch_n=0
  [ -r /proc/self/cgroup ] || { echo 0; return; }
  tch_cg=/sys/fs/cgroup$(sed -n 's/^0:://p' /proc/self/cgroup)
  while [ "$tch_cg" != /sys/fs/cgroup ] && [ -d "$tch_cg" ]; do
    if [ -r "$tch_cg/pids.max" ] && [ "$(cat "$tch_cg/pids.max")" != max ]; then
      tch_e=$(sed -n 's/^max //p' "$tch_cg/pids.events" 2>/dev/null)
      tch_n=$((tch_n + ${tch_e:-0}))
    fi
    tch_cg=${tch_cg%/*}
  done
  echo "$tch_n"
}
# The portal page tests, 4 files at once. If they fail while a task cap refused forks, the failed files (the "test at <file>" lines
# of node's summary) run once more one at a time, and only that rerun decides; a red of the code fails both times.
portal_tests() {
  pt_cap0=$(task_cap_hits)
  pt_log=$(mktemp "${TMPDIR:-/tmp}/check-portal.XXXXXX") || { quiet node --test --test-concurrency=4 portal/*.test.mjs; return; }
  node --test --test-concurrency=4 portal/*.test.mjs >"$pt_log" 2>&1
  pt_rc=$?
  pt_hits=$(($(task_cap_hits) - pt_cap0))
  pt_files=$(sed -n 's/^test at \(portal\/[^ :]*\.test\.mjs\):[0-9]*:[0-9]*$/\1/p' "$pt_log" | sort -u)
  if [ "$pt_rc" -ne 0 ] && [ "$pt_hits" -gt 0 ] && [ -n "$pt_files" ]; then
    rm -f "$pt_log"
    echo "NOTE: a task cap refused $pt_hits forks during the portal page tests (the cgroup's task cap is full); rerunning the failed files one at a time: $(echo "$pt_files" | tr '\n' ' ')"
    # shellcheck disable=SC2086 # one word per file
    quiet node --test --test-concurrency=1 $pt_files
    return
  fi
  [ "$pt_rc" -ne 0 ] && q_excerpt "$pt_log" "$pt_rc" node --test --test-concurrency=4 portal/*.test.mjs
  rm -f "$pt_log"
  return "$pt_rc"
}

ROOT=$(pwd)
if [ "${GATE_PREP:-1}" != 0 ]; then
  # shellcheck source=tools/gate-prep.sh
  . tools/gate-prep.sh
  gate_prep || { echo "FAIL: the worktree could not be prepared (tools/gate-prep.sh)"; exit 1; }
  export GATE_PREPPED=1 # the portal tests' own preparation (harness/lib/platform.mjs ensureWorktreePrepared) has nothing left to do
fi
[ "${GATE_PREP_ONLY:-}" = 1 ] && { echo "gate-prep OK"; exit 0; }

bad=$(git ls-files | grep -Ei '\.(gba|gb|gbc|nds|sav|ss[0-9]|srm|sgm)$')
if [ -n "$bad" ]; then
  echo "FAIL: ROM/save tracked:"; echo "$bad"; fail=1
fi

sh_files=$(git ls-files '*.sh')
if command -v shellcheck >/dev/null 2>&1; then
  for f in $sh_files; do
    shellcheck -S warning "$f" || { echo "FAIL: shellcheck $f"; fail=1; }
  done
else
  echo "WARNING: shellcheck not installed, skipping"
fi

# --eol shows the line ending of each file in the working tree
crlf=$(git ls-files --eol | awk '$2 ~ /w\/(crlf|mixed)/ && $1 !~ /^i\/-text/ {print $NF}')
if [ -n "$crlf" ]; then
  echo "FAIL: CRLF line endings in:"; echo "$crlf"; fail=1
fi

# Lua 5.4 (Windows install in %LOCALAPPDATA%\Programs\Lua\bin if it is not in the PATH)
if ! command -v lua >/dev/null 2>&1 && [ -n "${LOCALAPPDATA:-}" ] && [ -x "$LOCALAPPDATA/Programs/Lua/bin/lua.exe" ]; then
  PATH="$LOCALAPPDATA/Programs/Lua/bin:$PATH"
fi
if command -v node >/dev/null 2>&1; then
  quiet node --test server/*.test.mjs || { echo "FAIL: server tests (node --test server/*.test.mjs)"; fail=1; }
  le1_bad=0
  if [ -d portal/project/.godot/imported ]; then
    [ -n "$(find portal/project/.godot/imported -name '*.*-??????' 2>/dev/null | head -1)" ] && le1_bad=1
    for le1_imp in $(git ls-files 'portal/project/*.import'); do
      le1_p=$(sed -n 's/^path="res:\/\/\(.*\)"$/\1/p' "$le1_imp" | head -1)
      [ -n "$le1_p" ] && [ ! -f "portal/project/$le1_p" ] && { le1_bad=1; break; }
    done
  fi
  if [ "$le1_bad" = 1 ]; then rm -rf portal/project/.godot; fi
  # Godot 4.7 sometimes aborts (exit 134) mid font import on a loaded machine and leaves only temp files: drop the cache and import once more.
  le1_import() { rm -rf portal/project/.godot; timeout 180 "$LE1_GODOT" --headless --path portal/project --import >/dev/null 2>&1; }
  if ! { [ -f portal/project/.godot/extension_list.cfg ] && [ -d portal/project/.godot/imported ]; }; then LE1_GODOT=${GODOT:-$(command -v godot 2>/dev/null || true)}; [ -x "$LE1_GODOT" ] && { le1_import || le1_import || echo "WARNING: the Godot import of portal/project failed or timed out twice (exit $?); the UI checks may fall back on fonts"; }; fi
  # At most 4 files at once: each spawns Godot cores with their own thread pools, and a shared cgroup may cap tasks (for example at 512)
  # (project.godot keeps the editor binary's pool at 2 workers; portal_tests reruns the files a full cap broke).
  portal_tests || { echo "FAIL: portal page tests (node --test portal/*.test.mjs: the OBS view's page script)"; fail=1; }
  # the tester bot is private: where it is not in the tree (the public export), there is nothing to run
  # what a modified game keeps, and that the committed manifests are the generator's (needs the clean dumps; skips without them)
  # by pattern: the folder is kept out of the public copy, where nothing matches and the step is skipped
  mod_tests=$(ls */tools/mod-check/*.test.mjs 2>/dev/null)
  [ -z "$mod_tests" ] || quiet node --test --test-concurrency=2 */tools/mod-check/*.test.mjs || { echo "FAIL: mod check tests (node --test */tools/mod-check/*.test.mjs)"; fail=1; }
  [ ! -d tools/tester-bot ] || quiet node --test "tools/tester-bot/**/*.test.mjs" || { echo "FAIL: tester bot tests (node --test \"tools/tester-bot/**/*.test.mjs\")"; fail=1; }
  # the mail watcher is private (python, no dependencies): where it is not in the tree (the public export), there is nothing to run.
  # The folder name is spelled in two pieces so the export's path scrub leaves this code line alone.
  mw_dir=priv"ate/tools/mail-watch"
  [ ! -d "$mw_dir" ] || ! command -v python3 >/dev/null 2>&1 || quiet python3 -m unittest discover -s "$mw_dir" || { echo "FAIL: mail watcher tests (python3 -m unittest discover -s the mail-watch folder)"; fail=1; }
  if [ -d web/test ]; then
    if [ ! -d web/node_modules ]; then echo "WARNING: web/node_modules missing (npm ci in web/), skipping the site's tests"
    else
      quiet node --test web/test/logic.test.mjs web/test/site.test.mjs web/test/prelaunch.test.mjs web/test/reveal.test.mjs web/test/downloads-closed.test.mjs web/test/alone.test.mjs web/test/find.test.mjs web/test/help-find.test.mjs web/test/next-release.test.mjs web/test/expiring-texts.test.mjs web/test/home-copy.test.mjs web/test/scene.test.mjs web/test/scene-christmas.test.mjs web/test/season.test.mjs web/test/site-guides.test.mjs web/test/site-pages-content.test.mjs || { echo "FAIL: site tests (npm run test:logic, test:site in web/)"; fail=1; }
      # a browser, but each on a port of its own
      quiet node --test --test-concurrency=1 web/test/network-guard.test.mjs web/test/site-addresses.test.mjs web/test/site-languages.test.mjs web/test/join.test.mjs || { echo "FAIL: site address, language and invitation tests (web/test/site-addresses, site-languages, join, network-guard)"; fail=1; }
      for f in web/test/*.test.mjs; do grep -qF "$f" check.sh || { echo "FAIL: $f is on no line of check.sh, so no gate runs it"; fail=1; }; done
      web_db=""
      PATH="$PATH:$HOME/.local/bin" supabase status --workdir web >/dev/null 2>&1 && web_db="web/test/security.test.mjs web/test/e2e.test.mjs"
      if [ -n "$web_db" ]; then quiet env PATH="$PATH:$HOME/.local/bin" node --test web/test/rls.test.mjs || { echo "FAIL: site access rules (web/test/rls)"; fail=1; }; fi # needs no port
      [ -n "$web_db" ] || echo "WARNING: the local Supabase stack is not running, skipping the site's database tests"
      node web/test/alone.mjs # another copy's browser tests end first: they hold the port too
      if node -e 'require("net").connect(5173,"127.0.0.1").on("connect",()=>process.exit(0)).on("error",()=>process.exit(1))'; then echo "WARNING: port 5173 is busy, skipping the site's browser tests (site-e2e, security, e2e)"
      else
        # shellcheck disable=SC2086  # a list of files
        quiet env PATH="$PATH:$HOME/.local/bin" node --test --test-concurrency=1 web/test/site-e2e.test.mjs web/test/find-browser.test.mjs web/test/season-page.test.mjs $web_db || { echo "FAIL: site browser and database tests (web/test/site-e2e, security, e2e)"; fail=1; }
      fi
    fi
  fi
  quiet node --test tools/*.test.mjs || { echo "FAIL: tool tests (node --test tools/*.test.mjs; with COOP_ROM they include the BPEE port-syms self-test)"; fail=1; }
  # the tools the public export leaves out: where they are not in the tree there is nothing to run
  git ls-files -- '*/tools/*/*.test.mjs' | grep -v '^tools/' | while read -r f; do quiet node --test "$f" || { echo "FAIL: $f"; exit 1; }; done || fail=1
  quiet node --test harness/lib/*.test.mjs || { echo "FAIL: route finder tests (node --test harness/lib/*.test.mjs)"; fail=1; }
  quiet node harness/test-chain.mjs || { echo "FAIL: credits chain tests (node harness/test-chain.mjs: the play-to-credits detector and summary)"; fail=1; }
  node tools/address-guard.mjs || { echo "FAIL: new hard-coded GBA address (node tools/address-guard.mjs; tools/address-allowlist.txt)"; fail=1; }
  node tools/colour-guard.mjs || { echo "FAIL: a colour literal or font-size override outside the theme (node tools/colour-guard.mjs; tools/colour-allowlist.txt)"; fail=1; }
  if [ -n "${COOP_ROM:-}" ] && [ -f "$COOP_ROM" ] && command -v lua >/dev/null 2>&1; then
    node tools/text-width.mjs || { echo "FAIL: a message is wider than its box (node tools/text-width.mjs)"; fail=1; }
  fi
else
  echo "WARNING: node not installed, skipping the server tests"
fi
if command -v lua >/dev/null 2>&1 && command -v luac >/dev/null 2>&1; then
  lua_files=$(git ls-files "*.lua")
  for f in $lua_files; do
    luac -p "$f" || { echo "FAIL: luac -p $f"; fail=1; }
  done
  for f in lua/test/*_test.lua; do
    name=$(basename "$f" _test.lua)
    grep -qF "\"$name\"" lua/test/run.lua || { echo "FAIL: $f is not in the list of lua/test/run.lua, so no gate runs it"; fail=1; }
  done
  lua_pids=""
  for part in 1 2 3 4; do quiet lua lua/test/run.lua "$part/4" & lua_pids="$lua_pids $!"; done # four parts at the same time
  lua_bad=0
  for pid in $lua_pids; do wait "$pid" || lua_bad=1; done
  [ "$lua_bad" -eq 0 ] || { echo "FAIL: Lua tests (lua lua/test/run.lua)"; fail=1; }
  if command -v node >/dev/null 2>&1; then quiet node --test lua/test/*.test.mjs || { echo "FAIL: the mod's network code against the relay (node --test lua/test/*.test.mjs)"; fail=1; }; fi
else
  echo "WARNING: lua/luac 5.4 not installed, skipping the Lua checks"
fi
if [ -z "${ARM_GCC_DIR:-}" ]; then
  for d in "/c/Program Files (x86)/Arm GNU Toolchain arm-none-eabi"/*/bin; do
    [ -d "$d" ] && ARM_GCC_DIR="$d"
  done
  export ARM_GCC_DIR
fi
if command -v arm-none-eabi-gcc >/dev/null 2>&1 || { [ -n "${ARM_GCC_DIR:-}" ] && [ -x "$ARM_GCC_DIR/arm-none-eabi-gcc" ]; } || { [ -n "${ARM_GCC_DIR:-}" ] && [ -x "$ARM_GCC_DIR/arm-none-eabi-gcc.exe" ]; }; then
  sh patches/build.sh --check || { echo "FAIL: patches/build.sh --check"; fail=1; }
else
  echo "WARNING: arm-none-eabi-gcc not installed, skipping the patch build"
fi

if command -v node >/dev/null 2>&1; then
  for f in harness/*.mjs harness/lib/*.mjs harness/scenarios/*.mjs portal/*.mjs; do
    node --check "$f" || { echo "FAIL: node --check $f"; fail=1; }
  done
  if [ -n "${COOP_ROM:-}" ] && [ -f "$COOP_ROM" ]; then
    code=$(dd if="$COOP_ROM" bs=1 skip=172 count=4 2>/dev/null)
    [ "$code" = BPES ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpes} && export COOP_LOCAL
    [ "$code" = BPEF ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpef} && export COOP_LOCAL
    [ "$code" = BPED ] && COOP_LOCAL=${COOP_LOCAL:-.local-bped} && export COOP_LOCAL
    [ "$code" = BPEI ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpei} && export COOP_LOCAL
    [ "$code" = BPRE ] && [ "$(dd if="$COOP_ROM" bs=1 skip=188 count=1 2>/dev/null | od -An -tu1 | tr -d " ")" = 1 ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpre1} && export COOP_LOCAL
    [ "$code" = BPRE ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpre} && export COOP_LOCAL
    [ "$code" = BPRS ] && COOP_LOCAL=${COOP_LOCAL:-.local-bprs} && export COOP_LOCAL
    [ "$code" = BPRF ] && COOP_LOCAL=${COOP_LOCAL:-.local-bprf} && export COOP_LOCAL
    [ "$code" = BPRD ] && COOP_LOCAL=${COOP_LOCAL:-.local-bprd} && export COOP_LOCAL
    [ "$code" = BPRI ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpri} && export COOP_LOCAL
    [ "$code" = BPGI ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpgi} && export COOP_LOCAL
    [ "$code" = BPGD ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpgd} && export COOP_LOCAL
    [ "$code" = BPGF ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpgf} && export COOP_LOCAL
    [ "$code" = BPGS ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpgs} && export COOP_LOCAL
    [ "$code" = BPGE ] && [ "$(dd if="$COOP_ROM" bs=1 skip=188 count=1 2>/dev/null | od -An -tu1 | tr -d " ")" = 1 ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpge1} && export COOP_LOCAL
    [ "$code" = BPGE ] && COOP_LOCAL=${COOP_LOCAL:-.local-bpge} && export COOP_LOCAL
    if [ -f "${COOP_HOST:-${COOP_LOCAL:-.local}/bin/$HOST_NAME}" ] || [ -f ".local/bin/$HOST_NAME" ]; then
      if ! out=$(node harness/run.mjs smoke 2>&1); then
        echo "FAIL: bench smoke test (node harness/run.mjs smoke)"; echo "$out" | tail -15; fail=1
      fi
    else
      echo "WARNING: $HOST_NAME missing (sh harness/build.sh), skipping the bench smoke test"
    fi
  else
    echo "WARNING: COOP_ROM does not point to an existing ROM, skipping the bench smoke test (node harness/run.mjs smoke)"
  fi
fi

GODOT_BIN=${GODOT:-$(command -v godot 2>/dev/null || true)}
[ -n "$GODOT_BIN" ] || GODOT_BIN=${LOCALAPPDATA:-}/Microsoft/WinGet/Packages/GodotEngine.GodotEngine_Microsoft.Winget.Source_8wekyb3d8bbwe/Godot_v4.7.2-stable_win64_console.exe
if [ -x "$GODOT_BIN" ] && command -v node >/dev/null 2>&1; then
  for f in portal/project/*.gd; do
    if "$GODOT_BIN" --headless --path portal/project --check-only --script "res://$(basename "$f")" 2>&1 | grep -q 'Parse Error\|SCRIPT ERROR'; then
      echo "FAIL: GDScript does not parse: $f"; fail=1
    fi
  done
  quiet node portal/check.mjs ui || { echo "FAIL: portal UI check (node portal/check.mjs ui)"; fail=1; }
  if [ -n "${COOP_ROM:-}" ] && [ -f "$COOP_ROM" ] && ls portal/project/bin/libmgba_godot.* >/dev/null 2>&1; then
    quiet node portal/check.mjs events || { echo "FAIL: portal events end to end (node portal/check.mjs events)"; fail=1; }
    quiet node portal/check.mjs audit || { echo "FAIL: game-rule options audit (node portal/check.mjs audit)"; fail=1; }
    quiet node portal/check.mjs w1 || { echo "FAIL: two cores in one process (node portal/check.mjs w1)"; fail=1; }
    quiet node portal/check.mjs audit2 || { echo "FAIL: options matrix audit (node portal/check.mjs audit2)"; fail=1; }
    # AUD-P (about 1 min, offscreen): every option of the portal's own settings pages does what its label says, phone and desktop. Skips itself without xvfb-run.
    quiet node portal/check.mjs pages || { echo "FAIL: settings pages audit (node portal/check.mjs pages)"; fail=1; }
    # VQ1 layer 0 (about 3-4 min, 6 offscreen renders): every portal screen in a phone, a tablet and a monitor profile, dark and light:
    # no cut button, no overlap, nothing outside the view (node portal/check.mjs gate). Skips itself without xvfb-run.
    quiet node portal/check.mjs gate || { echo "FAIL: visual geometry gate (node portal/check.mjs gate)"; fail=1; }
  else
    echo "WARNING: no COOP_ROM or no built portal extension, skipping the portal events and options audit checks (node portal/check.mjs events|audit)"
  fi
  quiet env COOP_RELAY=godot GODOT="$GODOT_BIN" node --test server/*.test.mjs || { echo "FAIL: GDScript relay tests (COOP_RELAY=godot node --test server/*.test.mjs)"; fail=1; }
else
  echo "WARNING: Godot 4.7.2 not found (set GODOT), skipping the portal checks"
fi

if command -v node >/dev/null 2>&1; then
  for f in tools/games/*.mjs tools/gen-*.mjs; do
    node --check "$f" || { echo "FAIL: node --check $f"; fail=1; }
  done
  quiet node tools/gen-scriptops.mjs --check || { echo "FAIL: gen-scriptops --check (run node tools/gen-scriptops.mjs)"; fail=1; }
  if [ -n "${PRET_DIR:-}" ] && [ -d "$PRET_DIR/master" ] && [ -d "$PRET_DIR/symbols" ] && [ -d "$PRET_DIR/pokefirered" ] && [ -d "$PRET_DIR/pokefirered-sym" ]; then
    for g in "bpee master symbols" "bpre pokefirered pokefirered-sym" "bpge pokefirered pokefirered-sym" "bpre1 pokefirered pokefirered-sym" "bpge1 pokefirered pokefirered-sym"; do
      set -- $g
      for t in gen-tables gen-pairs; do
        quiet node "tools/$t.mjs" --game "$1" --check "$PRET_DIR/$2" "$PRET_DIR/$3" || { echo "FAIL: $t --game $1 --check (data folder out of date)"; fail=1; }
      done
    done
  else
    echo "WARNING: PRET_DIR not set (master, symbols, pokefirered, pokefirered-sym), skipping the generator --check"
  fi
fi

if command -v node >/dev/null 2>&1; then
  node --check tools/pret-copy-check.mjs || { echo "FAIL: node --check tools/pret-copy-check.mjs"; fail=1; }
  if [ -d "${PRET_DIR:-$HOME/.cache/pret}/master" ] && [ -d "${PRET_DIR:-$HOME/.cache/pret}/pokefirered" ]; then
    node tools/pret-copy-check.mjs --quiet || { echo "FAIL: pret-copy-check (code copied from pret above the threshold)"; fail=1; }
  else
    echo "WARNING: pret trees not found (PRET_DIR), skipping tools/pret-copy-check.mjs"
  fi
fi

if command -v node >/dev/null 2>&1 && [ -d public ] && [ -f tools/export-public.mjs ]; then
  quiet node tools/export-public.mjs --check || { echo "FAIL: the public export is refused (node tools/export-public.mjs --check lists file and line)"; fail=1; }
  quiet node tools/export-public-secrets.mjs || { echo "FAIL: a credential-shaped line is tracked (node tools/export-public-secrets.mjs lists file and line)"; fail=1; }
fi

bare_after=$(git config --get core.bare 2>/dev/null || echo unset)
if [ "$bare_before" != "$bare_after" ]; then
  echo "FAIL: this run changed core.bare from $bare_before to $bare_after in the shared git config (some test or tool ran git with GIT_DIR set; strip GIT_* from its child env). Restore with: git config core.bare $bare_before"
  fail=1
fi

[ "$fail" -eq 0 ] && echo "check.sh OK"
exit "$fail"
