#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Publish, upgrade and roll back the relay: one command per action, one line of result, non-zero exit on failure.
#   relay.sh start | upgrade <build|image> | rollback | maintenance on|off | renew | status | backup-state | rooms | close <room code>
# Settings: relay.env next to this script, or the file named in RELAY_ENV. Build folder: BUILD_DIR (default: the folder above).
# Images: <RELAY_IMAGE>:current runs, :previous is what `rollback` returns to, :rolledback is what a rollback left.
set -u

here=$(cd "$(dirname "$0")" && pwd)
env_file=${RELAY_ENV:-$here/relay.env}
build_dir=${BUILD_DIR:-$here/..}
wait_s=${WAIT_S:-30}
action=${1:-}

ok() { echo "OK $action: $*"; exit 0; }
die() { echo "FAIL $action: $*"; exit 1; }

case $action in
  start | upgrade | rollback | maintenance | renew | status | backup-state | rooms | close) ;;
  *) die "use start, upgrade <build|image>, rollback, maintenance on|off, renew, status, backup-state, rooms or close <room code>" ;;
esac
[ -r "$env_file" ] || die "no settings file at $env_file (copy relay.env.example)"
# shellcheck disable=SC1090
. "$env_file"
for name in PROJECT RELAY_IMAGE BIND TLS_PORT PLAIN_PORT VOICE_PORT HEALTH_PORT CERT_DIR CERT_FILE KEY_FILE MAX_ROOMS; do
  eval "value=\${$name:-}"
  [ -n "$value" ] || die "$name is missing in $env_file"
done

current=$RELAY_IMAGE:current
previous=$RELAY_IMAGE:previous
candidate=$RELAY_IMAGE:candidate
trial=$PROJECT-candidate
volume=${PROJECT}_state
log=$(mktemp) && kept=$(mktemp) || die "no temporary file"
trap 'rm -f "$log" "$kept"' EXIT
trap 'exit 1' HUP INT TERM # "$kept" holds room secrets: it goes on these too

if [ "$action" != status ]; then
  # the settings file is the lock: one in /tmp could be prepared by any user of the machine, and this runs as root
  exec 9<"$env_file" || die "cannot open $env_file"
  flock -w 120 9 || die "another relay.sh is running"
fi

compose() { docker compose --env-file "$env_file" -f "$here/compose.yml" "$@"; }
cid() { compose ps -aq relay 2>/dev/null; }
image_id() { docker image inspect -f '{{.Id}}' "$1" 2>/dev/null; }
running() { c=$(cid); [ -n "$c" ] && [ "$(docker inspect -f '{{.State.Running}}' "$c")" = true ]; }
health() { docker inspect -f '{{.State.Health.Status}}' "$(cid)" 2>/dev/null; }
status_json() { docker exec "$(cid)" node /probe.cjs status 2>/dev/null; }
in_maintenance() { status_json | grep -q '"maintenance":true'; }

wait_healthy() {
  i=0
  while [ $i -lt $((wait_s * 5)) ]; do
    case $(health) in
      healthy) return 0 ;;
      unhealthy) return 1 ;;
    esac
    [ "$(docker inspect -f '{{.RestartCount}}' "$(cid)" 2>/dev/null || echo 0)" -lt 2 ] || return 1
    sleep 0.2
    i=$((i + 1))
  done
  return 1
}

# A new image is started next to the running one, with no network and a throwaway state, and must answer over TLS.
trial_run() {
  docker rm -f "$trial" >/dev/null 2>&1
  docker run -d --name "$trial" --network none --init --read-only --cap-drop ALL --security-opt no-new-privileges \
    --memory 1g --cpus 1 --no-healthcheck --tmpfs /state:mode=1777 \
    -v "$CERT_DIR:/tls:ro" -v "$here/probe.cjs:/probe.cjs:ro" \
    -e HOST=127.0.0.1 -e PORT="$PLAIN_PORT" -e TLS_PORT="$TLS_PORT" -e TLS_CERT="/tls/$CERT_FILE" -e TLS_KEY="/tls/$KEY_FILE" \
    -e VOICE_PORT="$VOICE_PORT" -e HEALTH_PORT="$HEALTH_PORT" -e STATE_FILE=/state/rooms.json -e CANDIDATE=1 \
    "$1" >"$log" 2>&1 || { why=$(tail -n 1 "$log"); return 1; }
  i=0
  while [ $i -lt 25 ]; do
    if docker exec "$trial" node /probe.cjs health >/dev/null 2>&1; then docker rm -f "$trial" >/dev/null 2>&1; return 0; fi
    [ "$(docker inspect -f '{{.State.Running}}' "$trial")" = true ] || break
    sleep 0.2
    i=$((i + 1))
  done
  why=$(docker logs "$trial" 2>&1 | grep -m 1 -iE 'error|cannot' || echo 'no answer over TLS')
  docker rm -f "$trial" >/dev/null 2>&1
  return 1
}

build() {
  docker build -q -t "$1" "$build_dir" >"$log" 2>&1 || die "the build failed: $(tail -n 1 "$log")"
}

up() { compose up -d relay >"$log" 2>&1 && wait_healthy; }

# Stop the running relay (it writes its rooms), run what :current now names, and go back to image $1 if that is not healthy.
switch_from() {
  was_maintenance=
  in_maintenance && was_maintenance=1
  compose stop relay >"$log" 2>&1 || die "could not stop the relay: $(tail -n 1 "$log")"
  # the new relay rewrites the saved rooms while it runs: keep a copy in case it has to be undone
  : >"$kept"
  docker cp "$(cid):/state/rooms.json" - 2>/dev/null | tar -xO >"$kept" 2>/dev/null
  if up; then
    [ -z "$was_maintenance" ] || docker kill -s USR2 "$(cid)" >/dev/null
    return 0
  fi
  compose stop relay >"$log" 2>&1
  docker tag "$1" "$current"
  if [ -s "$kept" ]; then
    docker run --rm -i --network none -v "$volume:/state" "$1" sh -c 'umask 077; cat >/state/rooms.json' <"$kept" >/dev/null 2>&1
  fi
  up || die "the new image is not healthy AND the old one did not come back: see docker logs $(cid)"
  [ -z "$was_maintenance" ] || docker kill -s USR2 "$(cid)" >/dev/null
  return 1
}

case $action in
  start)
    [ -n "$(image_id "$current")" ] || build "$current"
    if ! running; then
      trial_run "$current" || die "the relay does not start with these settings: $why"
    fi
    up || die "the relay is not healthy: $(docker logs --tail 1 "$(cid)" 2>&1)"
    ok "relay healthy, TLS on port $TLS_PORT"
    ;;
  upgrade)
    source=${2:-}
    [ -n "$source" ] || die "say what to run: build, or an image"
    running || die "the relay is not running: use start"
    if [ "$source" = build ]; then
      build "$candidate"
    else
      docker tag "$source" "$candidate" 2>/dev/null || die "no image called $source"
    fi
    old=$(image_id "$current")
    [ "$(image_id "$candidate")" != "$old" ] || ok "that image is already running"
    trial_run "$candidate" || die "the new image does not work, the old one was not touched: $why"
    older=$(image_id "$previous")
    docker tag "$old" "$previous"
    docker tag "$candidate" "$current"
    if switch_from "$old"; then ok "new image running ($(image_id "$current" | cut -c8-19)), rollback available"; fi
    [ -z "$older" ] || docker tag "$older" "$previous"
    die "the new image was not healthy once live: back on the old one, which is healthy"
    ;;
  rollback)
    old=$(image_id "$current")
    back=$(image_id "$previous")
    [ -n "$back" ] || die "there is no previous image"
    running || die "the relay is not running: use start"
    trial_run "$previous" || die "the previous image does not work, nothing changed: $why"
    docker tag "$back" "$current"
    if switch_from "$old"; then
      docker tag "$old" "$RELAY_IMAGE:rolledback"
      docker rmi "$previous" >/dev/null 2>&1
      ok "back on the previous image ($(echo "$back" | cut -c8-19))"
    fi
    die "the previous image was not healthy: still on the one from before"
    ;;
  maintenance)
    case ${2:-} in on) want=true ;; off) want=false ;; *) die "use maintenance on or off" ;; esac
    running || die "the relay is not running"
    have=false
    in_maintenance && have=true
    [ $have = $want ] || docker kill -s USR2 "$(cid)" >/dev/null || die "could not signal the relay"
    i=0
    while [ $i -lt 25 ]; do
      now=false
      in_maintenance && now=true
      [ $now = $want ] && ok "maintenance is $2"
      sleep 0.2
      i=$((i + 1))
    done
    die "the relay did not report maintenance $2"
    ;;
  renew)
    running || die "the relay is not running"
    if [ -n "${CERT_SOURCE_DIR:-}" ]; then
      for f in "$CERT_FILE" "$KEY_FILE"; do
        [ -r "$CERT_SOURCE_DIR/$f" ] || die "cannot read $CERT_SOURCE_DIR/$f"
        cmp -s "$CERT_SOURCE_DIR/$f" "$CERT_DIR/$f" && continue
        # written next to it and renamed over it, so the relay never reads half a file. `install` makes a new file: `cp` and `chown`
        # would follow a link left there by whoever owns the folder (user 1000), as root
        owner=
        [ "$(id -u)" != 0 ] || owner='-o 1000 -g 1000'
        # shellcheck disable=SC2086
        install -T -m 600 $owner "$CERT_SOURCE_DIR/$f" "$CERT_DIR/.$f.new" || die "cannot write in $CERT_DIR"
        mv -T "$CERT_DIR/.$f.new" "$CERT_DIR/$f" || die "cannot replace $CERT_DIR/$f"
      done
    fi
    i=0
    while [ $i -lt 20 ]; do
      if seen=$(docker exec "$(cid)" node /probe.cjs fingerprint 2>"$log"); then ok "the listener serves the certificate in the folder ($seen), nobody was dropped"; fi
      sleep 1
      i=$((i + 1))
    done
    die "the listener did not take the certificate: $(tail -n 1 "$log")"
    ;;
  status)
    running || die "the relay is not running"
    line="health $(health), image $(docker inspect -f '{{.Image}}' "$(cid)" | cut -c8-19), $(status_json)"
    [ "$(health)" = healthy ] || die "$line"
    ok "$line"
    ;;
  rooms)
    running || die "the relay is not running"
    docker exec "$(cid)" node admin.mjs list 2>"$log" || die "could not list the rooms: $(tail -n 1 "$log")"
    ok "no address, name or content is shown"
    ;;
  close)
    [ -n "${2:-}" ] || die "use close <room code>"
    running || die "the relay is not running"
    said=$(docker exec "$(cid)" node admin.mjs close "$2" 2>&1) || die "$said"
    ok "$said"
    ;;
  backup-state)
    [ -n "${BACKUP_DIR:-}" ] || die "BACKUP_DIR is missing in $env_file"
    [ -n "$(cid)" ] || die "there is no relay container"
    docker cp "$(cid):/state/rooms.json" - 2>/dev/null | tar -xO >"$kept" 2>/dev/null
    [ -s "$kept" ] || ok "no saved rooms on disk, nothing to copy"
    file=$BACKUP_DIR/rooms-$(date +%Y%m%d-%H%M%S).json
    (umask 077 && mkdir -p "$BACKUP_DIR" && install -T -m 600 "$kept" "$file") || die "cannot write in $BACKUP_DIR"
    ok "saved rooms copied to $file"
    ;;
esac
