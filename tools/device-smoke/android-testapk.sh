#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Builds the hook-enabled test APK without the Gradle build: takes a built APK (the candidate), replaces every compiled script
# (`X.gd.remap` + `X.gdc`) by the plain source of this checkout (Godot loads source scripts when no remap exists), and signs it with the debug
# key. The native libraries, the Lua bundle and the assets stay those of the input APK. Test builds stay in scratch, never in ~/APKs/.
# Usage: sh tools/device-smoke/android-testapk.sh [BASE_APK] [OUT_APK]
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRATCH="${SMOKE_SCRATCH:-${TMPDIR:-/tmp}/bl5}"
BASE="${1:-$HOME/builds/Tetherwalk-2158-rc.apk}"
OUT="${2:-$SCRATCH/Tetherwalk-smoke-hook.apk}"
BT=$HOME/Android/Sdk/build-tools/35.0.1
KS="${SMOKE_KEYSTORE:-$HOME/.android/debug.keystore}"
W="$SCRATCH/testapk"
rm -rf "$W"; mkdir -p "$W"
python3 -I - "$BASE" "$ROOT/portal/project" "$W/unsigned.apk" <<'PY' || exit 2
import os, struct, sys, zipfile
base, proj, out = sys.argv[1:4]
zin = zipfile.ZipFile(base)
names = set(zin.namelist())
drop, add = set(), {}
for n in names:
    if n.startswith("assets/") and n.endswith(".gd.remap"):
        rel = n[len("assets/"):-len(".remap")]
        try:
            add["assets/" + rel] = open(proj + "/" + rel, "rb").read()
        except FileNotFoundError:
            continue
        drop.add(n)
        drop.add("assets/" + rel + "c")
        drop.add("assets/" + rel + ".remap")
# Scripts of this checkout that the base build does not know at all (smoke.gd) join the same way.
for n in os.listdir(proj):
    if n.endswith(".gd") and "assets/" + n not in add and "assets/" + n + ".remap" not in names:
        add["assets/" + n] = open(proj + "/" + n, "rb").read()
# The sparse pack is only an index of the APK's assets: Godot sees a file only if the index lists it, so the index is rewritten to match.
PACK = "assets/assets.sparsepck"
d = zin.read(PACK)
n_files = struct.unpack_from("<I", d, 0x68)[0]
o, ents = 0x6C, []
for _ in range(n_files):
    ln = struct.unpack_from("<I", d, o)[0]
    path = d[o + 4:o + 4 + ln].rstrip(b"\0").decode()
    rec = d[o + 4 + ln:o + 4 + ln + 36]
    ents.append((path, rec))
    o += 4 + ln + 36
gone = {x[len("assets/"):] for x in drop if x.startswith("assets/")}
ents = [e for e in ents if e[0] not in gone]
have = {e[0] for e in ents}
for k, v in add.items():
    rel = k[len("assets/"):]
    if rel not in have:
        ents.append((rel, struct.pack("<QQ", 0, len(v)) + bytes(16) + struct.pack("<I", 0)))
body = b""
for path, rec in ents:
    raw = path.encode() + b"\0"
    raw += bytes((-len(raw)) % 4)
    body += struct.pack("<I", len(raw)) + raw + rec
newpack = d[:0x68] + struct.pack("<I", len(ents)) + body
drop.add(PACK)
add[PACK] = newpack
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zout:
    for item in zin.infolist():
        if item.filename in drop or item.filename.startswith("META-INF/") and item.filename.upper().endswith((".SF", ".RSA", ".DSA", ".MF")):
            continue
        data = zin.read(item.filename)
        zi = zipfile.ZipInfo(item.filename, item.date_time)
        zi.compress_type = zipfile.ZIP_STORED if item.compress_type == 0 else zipfile.ZIP_DEFLATED
        zi.external_attr = item.external_attr
        zout.writestr(zi, data)
    for k, v in add.items():
        zout.writestr(k, v)
print("replaced %d scripts" % len(add))
PY
"$BT/zipalign" -f -p 4 "$W/unsigned.apk" "$W/aligned.apk" || exit 2
PATH="$HOME/.local/opt/jdk-17/bin:$PATH" "$BT/apksigner" sign --ks "$KS" --ks-pass pass:android --out "$OUT" "$W/aligned.apk" || exit 2
PATH="$HOME/.local/opt/jdk-17/bin:$PATH" "$BT/apksigner" verify "$OUT" && echo "test APK: $OUT"
