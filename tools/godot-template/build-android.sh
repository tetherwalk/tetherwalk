#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Builds Tetherwalk's size-optimised Godot 4.7.2 Android engine (libgodot_android.so, arm64-v8a, template_release) from the
# official source tarball, with the options of tools/godot-template/tetherwalk_android.py. Output: portal/.deps/godot-template/libgodot_android.so (git-ignored), stripped, plus
# its size raw and deflated. portal/export.sh --android packs it when COOP_GODOT_ANDROID_SO points at it. Headless, no windows.
# Usage: sh tools/godot-template/build-android.sh [--jobs N]
# Needs: Python 3 with SCons (python -m pip install scons), curl, sha512sum, the Android NDK 29.0.14206865 (Godot 4.7.2's pinned
# NDK) under $ANDROID_HOME/ndk/ (Windows default: %LOCALAPPDATA%\Android\Sdk; install it with the SDK manager:
# sdkmanager "ndk;29.0.14206865"). First run: about 50 MB of source and 20-60 minutes of compiling; later runs only rebuild changes.
set -eu

GODOT_VERSION=4.7.2-stable
GODOT_URL="https://github.com/godotengine/godot/releases/download/$GODOT_VERSION/godot-$GODOT_VERSION.tar.xz"
# from the release's SHA512-SUMS.txt
GODOT_SHA512=15e23f8423003f5d32da07c34a8651e43af23b050cc0dea2d4fba6944ca445d079edb52b66fdf82b6d5739bba1fe707b9e27b8836b19f09f64f313966160f8fc
NDK_VERSION=29.0.14206865

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
JOBS=$(nproc 2>/dev/null || echo 4)
while [ $# -gt 0 ]; do
  case $1 in
    --jobs) JOBS=$2; shift 2 ;;
    *) echo "usage: sh tools/godot-template/build-android.sh [--jobs N]" >&2; exit 2 ;;
  esac
done

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)
    WIN=1
    PY=${PYTHON:-python}
    CACHE=$(cygpath -u "${LOCALAPPDATA:-C:/Users/$USERNAME/AppData/Local}")/tetherwalk-godot-template
    SDK=${ANDROID_HOME:-$(cygpath -u "${LOCALAPPDATA:-C:/Users/$USERNAME/AppData/Local}")/Android/Sdk}
    HOST=windows-x86_64 ;;
  *)
    WIN=
    PY=${PYTHON:-python3}
    CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/tetherwalk-godot-template # outside the repository: SCons dislikes spaces in paths
    SDK=${ANDROID_HOME:-$HOME/Android/Sdk}
    HOST=linux-x86_64 ;;
esac
NDK="$SDK/ndk/$NDK_VERSION"
STRIP="$NDK/toolchains/llvm/prebuilt/$HOST/bin/llvm-strip"
[ -n "$WIN" ] && STRIP="$STRIP.exe"
[ -x "$STRIP" ] || { echo "missing the Android NDK $NDK_VERSION in $NDK (sdkmanager \"ndk;$NDK_VERSION\", or set ANDROID_HOME)" >&2; exit 1; }
"$PY" -m SCons --version >/dev/null 2>&1 || { echo "missing SCons for $PY ($PY -m pip install scons)" >&2; exit 1; }
for t in curl sha512sum tar; do command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t" >&2; exit 1; }; done

# ---- source: the official tarball, SHA-512 checked, unpacked once --------------------------------------------------
SRC="$CACHE/godot-$GODOT_VERSION"
mkdir -p "$CACHE"
TAR="$CACHE/godot-$GODOT_VERSION.tar.xz"
if [ ! -f "$TAR" ] || ! echo "$GODOT_SHA512  $TAR" | sha512sum -c - >/dev/null 2>&1; then
  curl -fsSL -o "$TAR" "$GODOT_URL"
fi
echo "$GODOT_SHA512  $TAR" | sha512sum -c - >/dev/null || { echo "SHA-512 of the Godot source differs from the expected one" >&2; exit 1; }
if [ ! -f "$SRC/SConstruct" ]; then
  rm -rf "$SRC.tmp" && mkdir -p "$SRC.tmp" && tar xJf "$TAR" -C "$SRC.tmp" --strip-components=1 && mv "$SRC.tmp" "$SRC"
fi
# Swappy frame pacing, as in the official templates (Godot's own installer, pinned to the tag it names)
if [ ! -f "$SRC/thirdparty/swappy-frame-pacing/arm64-v8a/libswappy_static.a" ]; then
  (cd "$SRC" && "$PY" misc/scripts/install_swappy_android.py)
fi

# ---- build ---------------------------------------------------------------------------------------------------------
PROFILE="$HERE/tetherwalk_android.py"
[ -n "$WIN" ] && PROFILE=$(cygpath -m "$PROFILE")
SDK_ARG=$SDK
[ -n "$WIN" ] && SDK_ARG=$(cygpath -m "$SDK")
LOG="$CACHE/build-android.log"
MAPS=
add_map() { # $1 = absolute prefix, $2 = what replaces it
  case $1 in ""|*" "*) return 0 ;; esac
  MAPS="$MAPS -ffile-prefix-map=$1=$2 -fdebug-prefix-map=$1=$2"
}
add_map "${HOME:-}" home
add_map "$SDK" sdk
add_map "$CACHE" cache
add_map "$SRC" .
add_map "$ROOT" .
if [ -n "$WIN" ]; then add_map "$(cygpath -m "$SRC")" .; add_map "$(cygpath -m "$SDK")" sdk; fi
MAPS=${MAPS# }
echo "building Godot $GODOT_VERSION for Android arm64 (log: $LOG)"
(cd "$SRC" && ANDROID_HOME="$SDK_ARG" "$PY" -m SCons profile="$PROFILE" platform=android target=template_release ANDROID_HOME="$SDK_ARG" ccflags="$MAPS" linkflags="-Wl,--build-id=none" -j"$JOBS" >"$LOG" 2>&1) \
  || { tail -40 "$LOG"; echo "the engine build failed; see $LOG" >&2; exit 1; }
SO="$SRC/platform/android/java/lib/libs/release/arm64-v8a/libgodot_android.so"
[ -f "$SO" ] || { echo "the build left no $SO; see $LOG" >&2; exit 1; }

# ---- output: stripped, sized ---------------------------------------------------------------------------------------
OUT="$ROOT/portal/.deps/godot-template"
mkdir -p "$OUT"
"$STRIP" --strip-unneeded -o "$OUT/libgodot_android.so" "$SO"
grep -aq "$(echo "$GODOT_VERSION" | tr - .)" "$OUT/libgodot_android.so" || { echo "the built engine does not name version $GODOT_VERSION" >&2; exit 1; }
raw=$(wc -c <"$OUT/libgodot_android.so")
zipped=$(gzip -6 -c "$OUT/libgodot_android.so" | wc -c)
sha256sum "$OUT/libgodot_android.so" | cut -d' ' -f1 >"$OUT/libgodot_android.so.sha256"
echo "engine: $OUT/libgodot_android.so"
echo "size: $raw bytes raw, $zipped bytes deflated (the stock 4.7.2 engine: 71114944 raw, about 24000000 deflated)"
echo "sha256: $(cat "$OUT/libgodot_android.so.sha256")"
echo "next: COOP_GODOT_ANDROID_SO=\"$OUT/libgodot_android.so\" sh portal/export.sh --android"
