#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Device smoke, test C: the join QR the portal renders decodes (zbarimg) to exactly the text the joiner parses, and the joiner's parse
# gives back the SSID and password that were put in. The phone camera itself has no automated path (see README.md).
# Usage: sh tools/device-smoke/qr-roundtrip.sh        Needs godot and zbarimg (apt: zbar-tools). Exit 0 = every case green.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
OUT="${SMOKE_OUT:-${TMPDIR:-/tmp}/bl5-qr.$}"
rm -rf "$OUT"; mkdir -p "$OUT"
flock -w 3600 "${GODOT_LOCK:-$HOME/.cache/tetherwalk-godot.lock}" \
  godot --headless --path "$ROOT/portal/project" --script "$HERE/qr_render.gd" -- "$OUT" >"$OUT/godot.log" 2>&1 || { echo "render failed"; tail -20 "$OUT/godot.log"; exit 1; }
fail=0
for t in "$OUT"/*.txt; do
  n="$(basename "$t" .txt)"
  want="$(cat "$t")"
  got="$(zbarimg --quiet --raw "$OUT/$n.png" 2>/dev/null)"
  if [ "$got" = "$want" ]; then
    line="$(grep "^QRCASE $n " "$OUT/godot.log" | cut -d' ' -f3-)"
    if node -e '
      const j = JSON.parse(process.argv[1]);
      const p = j.parsed;
      process.exit(!p.error && p.ssid === j.ssid && p.password === j.password ? 0 : 1);' "$line"; then
      echo "QR $n: ok (decoded payload identical, parse gives back SSID and password)"
    else
      echo "QR $n: FAIL (parse) $line"; fail=1
    fi
  else
    echo "QR $n: FAIL (decoded '$got', wanted '$want')"; fail=1
  fi
done
[ "$fail" = 0 ] && echo "QR roundtrip: green" || echo "QR roundtrip: RED"
exit "$fail"
