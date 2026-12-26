#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Builds the portal's native part: libmgba 0.10.5 (with its Lua scripting engine and sockets) statically linked into a
# Godot 4 GDExtension (portal/src/), output in portal/project/bin/. Silent, no windows.
# Usage: sh portal/build.sh            (Linux: the --linux target; Windows x86_64: first time: a few minutes; later runs only rebuild what changed)
#        sh portal/build.sh --linux    (Linux x86_64, the default on Linux: system gcc/g++, CMake, Ninja, Python 3, curl; the
#                                       sources and the build go to ${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal, a path without spaces)
#        sh portal/build.sh --android  (Android arm64-v8a with the NDK: the same sources and the same CMake flow)
#        sh portal/build.sh --fetch    (downloads, verifies and unpacks sources only; takes precedence over --clean)
#        sh portal/build.sh --clean    (removes the target's build directories after source verification; keeps downloads)
# On Linux runs are serialised by flock on ${BUILD_LOCK_FILE:-<cache>/build.lock} (waits up to BUILD_LOCK_WAIT s, default 3600): they
# all share one cache. It is not the Godot lock, which gate-prep.sh already holds around this script.
# Native macOS arm64: no target flag; xcrun, CMake, Ninja, Python 3 and curl build the template_release dylib.
# Each clone has its own tree under ${COOP_PORTAL_CACHE:-$HOME/Library/Caches/coop-portal}.
# Archive verification and native stamps use sha256sum or shasum -a 256.
# On a Linux host (F11T) --windows and --android cross-build: LLVM_BIN (LLVM-MinGW, default ~/.local/opt/llvm-mingw-*-ucrt-*/bin),
# ANDROID_HOME (default ~/Android/Sdk) and ANDROID_NDK; their build trees go to the cache dir like --linux.
# Toolchain (absolute paths, overridable): LLVM-MinGW UCRT (clang), CMake, Ninja and Python 3 (godot-cpp's generator);
# --android also needs the NDK (ANDROID_NDK; default: NDK 28.1 inside ANDROID_HOME or %LOCALAPPDATA%\Android\Sdk).
# On Windows sources go into portal/.deps/ and the build into portal/.build/ (both git-ignored, never committed). Every tarball is
# verified with the SHA-256 below. mGBA is MPL-2.0, Lua and godot-cpp are MIT: see the license files of each dependency. libopus (the
# voice chat's codec) is BSD-3-Clause.
# WebRTC's AEC3 (the echo canceller) and NS (the noise suppressor) are BSD-3-Clause with a patent grant.
set -eu

MGBA_VERSION=0.10.5
MGBA_URL="https://github.com/mgba-emu/mgba/archive/refs/tags/$MGBA_VERSION.tar.gz"
MGBA_SHA256=91d6fbd32abcbdf030d58d3f562de25ebbc9d56040d513ff8e5c19bee9dacf14
LUA_VERSION=5.4.7
LUA_URL="https://www.lua.org/ftp/lua-$LUA_VERSION.tar.gz"
LUA_SHA256=9fbf5e28ef86c69858f6d3d34eccc32e911c1a28b4120ff3e84aaa70cfbf1e30
GODOTCPP_TAG=godot-4.5-stable
GODOTCPP_URL="https://github.com/godotengine/godot-cpp/archive/refs/tags/$GODOTCPP_TAG.tar.gz"
GODOTCPP_SHA256=ac78539c0042554c494ea419549d2de88758d448721aeb0e5d41129aa87e339c
# the hash Xiph publishes in https://downloads.xiph.org/releases/opus/SHA256SUMS.txt
OPUS_VERSION=1.6.1
OPUS_URL="https://downloads.xiph.org/releases/opus/opus-$OPUS_VERSION.tar.gz"
OPUS_SHA256=6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1

# Monocypher (the voice chat's end-to-end encryption): one C file compiled into the extension; BSD-2-Clause or CC0. The hash
# is of the tarball monocypher.org serves for 4.0.2 (the project publishes none beside it), pinned here.
MONOCYPHER_VERSION=4.0.2
MONOCYPHER_URL="https://monocypher.org/download/monocypher-$MONOCYPHER_VERSION.tar.gz"
MONOCYPHER_SHA256=38d07179738c0c90677dba3ceb7a7b8496bcfea758ba1a53e803fed30ae0879c

# WebRTC's audio processing module as packaged by the PulseAudio project (the voice chat's echo canceller AEC3 and noise suppressor NS; only the files named in
# CMakeLists.txt are compiled, Abseil is not needed). The project publishes no SHA-256; taken from the file whose SHA-512
# (6851bf40...f5d4a) is the one Alpine Linux pins for the same URL.
APM_VERSION=2.1
APM_URL="https://gitlab.freedesktop.org/pulseaudio/webrtc-audio-processing/-/archive/v$APM_VERSION/webrtc-audio-processing-v$APM_VERSION.tar.gz"
APM_SHA256=2358883a8551711f3b6169f6799c003dc1a6efd37bdb24a135a015cc9e3d7713

P=$(cd "$(dirname "$0")" && pwd)
HOST_OS=$(uname -s)
DEPS="$P/.deps"
[ "$HOST_OS" = Linux ] && DEPS="${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/deps"
case $HOST_OS in
  Linux) TARGET=linux ;;
  Darwin) TARGET=macos ;;
  *) TARGET=windows ;;
esac
FETCH=
CLEAN=
for a in "$@"; do
  case $a in
    --android) TARGET=android ;;
    --linux) TARGET=linux ;;
    --windows) TARGET=windows ;;
    --fetch) FETCH=1 ;;
    --clean) CLEAN=1 ;;
    *) echo "usage: sh portal/build.sh [--linux|--windows|--android] [--fetch] [--clean]" >&2; exit 2 ;;
  esac
done

if [ "$HOST_OS" = Darwin ]; then
  HOST_ARCH=$(uname -m)
  if [ "$HOST_ARCH" != arm64 ]; then
    echo "portal build: macOS requires native arm64 (detected $HOST_ARCH); Intel Macs and Rosetta are not supported" >&2
    exit 1
  fi
  if [ "$TARGET" != macos ]; then
    echo "portal build: cross-compiling from macOS to $TARGET is not supported" >&2
    exit 1
  fi
  # The default lock creates its parent. Check the root entry first, not its
  # ancestors (e.g. /var), and don't let a trailing slash hide a symlink.
  cache_entry=${COOP_PORTAL_CACHE:-$HOME/Library/Caches/coop-portal}
  # Command substitution strips trailing newlines from the lock's cache root.
  case $cache_entry in
    *'
') echo "portal build: unusable macOS cache directory: trailing newline" >&2; exit 1 ;;
  esac
  while :; do
    case $cache_entry in
      */) cache_entry=${cache_entry%/} ;;
      */.) cache_entry=${cache_entry%/.} ;;
      *) break ;;
    esac
  done
  if [ -L "$cache_entry" ]; then
    echo "portal build: unusable macOS cache directory: $cache_entry is a symlink" >&2
    exit 1
  fi
fi

BUILD="$P/.build" # Windows: .build/{lua,mgba,ext}; Android: .build/android/{lua,mgba,ext}
[ "$TARGET" = android ] && BUILD="$P/.build/android"
[ "$TARGET" = linux ] && BUILD="${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/build-linux" # no spaces in the path
# A Linux host cross-building Windows or Android: its own build trees in the cache too (the worktree path may hold spaces)
if [ "$HOST_OS" = Linux ] && [ "$TARGET" != linux ]; then
  BUILD="${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/build-$TARGET"
fi

# One build at a time on the shared cache (portal/build-lock.sh): a second run waits here instead of corrupting the first one's tree.
# shellcheck source=build-lock.sh
. "$P/build-lock.sh"
build_lock_acquire "$P/build.sh" "$@"

# ---- toolchain -----------------------------------------------------------------------------------------------------
if [ "$TARGET" = macos ]; then
  # CMake records absolute source paths. Aliases of one checkout share a tree, distinct clones do not.
  CLONE_KEY=$(python3 -IB -c 'import hashlib, os, sys; print(hashlib.sha256(os.fsencode(os.path.realpath(sys.argv[1]))).hexdigest())' "$P")
  CACHE_ROOT=$(macos_cache_root)
  CACHE="$CACHE_ROOT/by-clone/$CLONE_KEY"
  DEPS="$CACHE/deps"
  BUILD="$CACHE/build-macos-arm64"
  # With a custom lock even the cache root may be missing. Only climb past absent
  # components: a dangling symlink is an existing entry, not a directory we can create.
  python3 -IB - "$CACHE_ROOT" "$CACHE_ROOT/by-clone" "$CACHE" "$DEPS" "$BUILD" "$FETCH" <<'PY'
import os, sys
from pathlib import Path

*paths, fetch = sys.argv[1:]
for path in map(Path, paths):
    for directory in (path, *path.parents):
        try:
            directory.lstat()
        except FileNotFoundError:
            continue
        except OSError as error:
            sys.exit(f"portal build: unusable macOS cache directory: {directory}: {error.strerror}")
        if (directory == path and directory.is_symlink()) or not os.path.isdir(directory) or not os.access(directory, os.W_OK | os.X_OK):
            sys.exit(f"portal build: unusable macOS cache directory: {directory}")
        break

# Do not redirect build logs, object files or cleanup through cached symlinks.
build = paths[-1]
if not fetch and os.path.isdir(build):
    for root, dirs, files in os.walk(build, onerror=sys.exit):
        for name in dirs + files:
            path = os.path.join(root, name)
            if os.path.islink(path):
                sys.exit(f"portal build: refusing symlink in macOS build tree: {path}")
PY

  # Python 3 was already checked by the lock helper.
  for t in xcrun cmake ninja curl; do
    tool=$(command -v "$t") && [ -f "$tool" ] && [ -x "$tool" ] || { echo "missing tool: $t" >&2; exit 1; }
  done
  macos_tool() {
    tool=$(xcrun --sdk macosx --find "$1") && [ "${tool#/}" != "$tool" ] && [ -f "$tool" ] && [ -x "$tool" ] || {
      echo "portal build: cannot find executable $1 with xcrun --sdk macosx" >&2
      exit 1
    }
    printf '%s\n' "$tool"
  }
  LUA_CC=$(macos_tool clang)
  CXX=$(macos_tool clang++)
  AR=$(macos_tool ar)
  RANLIB=$(macos_tool ranlib)
  SDK=$(xcrun --sdk macosx --show-sdk-path) && [ "${SDK#/}" != "$SDK" ] && [ -d "$SDK" ] || {
    echo "portal build: cannot find the macOS SDK with xcrun --sdk macosx" >&2
    exit 1
  }
  export SDKROOT="$SDK" # godot-cpp's macos.cmake reads the SDK from the environment

  # Keep SDK and developer paths as individual arguments, never a shell-expanded flag list.
  macos_lua_cc() {
    "$LUA_CC" -arch arm64 -isysroot "$SDK" -fPIC "$@"
  }
elif [ "$TARGET" = linux ]; then
  for t in gcc g++ ar cmake ninja python3 curl; do
    command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t (apt install build-essential cmake ninja-build python3 curl)" >&2; exit 1; }
  done
  LUA_CC=gcc
  LUA_CFLAGS=-fPIC
  AR=$(command -v ar)
  CROSS="-DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++ -DCMAKE_POSITION_INDEPENDENT_CODE=ON"
elif [ "$HOST_OS" = Linux ]; then
  # Linux host cross-building: LLVM-MinGW for the Windows DLL, the NDK's linux-x86_64 prebuilt for Android.
  for t in cmake ninja python3 curl; do
    command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t" >&2; exit 1; }
  done
  if [ "$TARGET" = windows ]; then
    LLVM_BIN=${LLVM_BIN:-$(ls -d "$HOME"/.local/opt/llvm-mingw-*-ucrt-*/bin 2>/dev/null | tail -1)}
    [ -n "$LLVM_BIN" ] && [ -x "$LLVM_BIN/x86_64-w64-mingw32-clang" ] || { echo "missing LLVM-MinGW UCRT (set LLVM_BIN)" >&2; exit 1; }
    PATH="$LLVM_BIN:$PATH"
    export PATH
    LUA_CC=x86_64-w64-mingw32-clang
    LUA_CFLAGS=
    AR=$LLVM_BIN/llvm-ar
    CROSS="-DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=x86_64 -DCMAKE_C_COMPILER=x86_64-w64-mingw32-clang"
    CROSS="$CROSS -DCMAKE_CXX_COMPILER=x86_64-w64-mingw32-clang++ -DCMAKE_AR=$LLVM_BIN/llvm-ar -DCMAKE_RC_COMPILER=$LLVM_BIN/llvm-windres"
    CROSS="$CROSS -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER"
  else
    API=24
    SDK=${ANDROID_HOME:-$HOME/Android/Sdk}
    NDK=${ANDROID_NDK:-$SDK/ndk/28.1.13356709}
    NDK_BIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
    [ -x "$NDK_BIN/clang" ] || { echo "missing the Android NDK: $NDK (set ANDROID_NDK)" >&2; exit 1; }
    LUA_CC="$NDK_BIN/clang"
    LUA_CFLAGS="--target=aarch64-linux-android$API -fPIC"
    AR="$NDK_BIN/llvm-ar"
    CROSS="-DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake -DANDROID_ABI=arm64-v8a"
    CROSS="$CROSS -DANDROID_PLATFORM=android-$API -DCMAKE_POSITION_INDEPENDENT_CODE=ON"
  fi
else
  W=$(cygpath -u "${LOCALAPPDATA:-C:/Users/$USERNAME/AppData/Local}")/Microsoft/WinGet/Packages
  first() { for d in "$@"; do [ -e "$d" ] && { echo "$d"; return; }; done; echo "$1"; }
  LLVM_BIN=${LLVM_BIN:-$(first "$W"/MartinStorsjo.LLVM-MinGW.UCRT_Microsoft.Winget.Source_8wekyb3d8bbwe/llvm-mingw-*-ucrt-x86_64/bin)}
  CMAKE_BIN=${CMAKE_BIN:-$(first "$W"/Kitware.CMake_Microsoft.Winget.Source_8wekyb3d8bbwe/cmake-*/bin)}
  NINJA_DIR=${NINJA_DIR:-$W/Ninja-build.Ninja_Microsoft.Winget.Source_8wekyb3d8bbwe}
  PATH="$LLVM_BIN:$CMAKE_BIN:$NINJA_DIR:$PATH"
  export PATH
  for t in clang clang++ llvm-ar cmake ninja python curl; do
    command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t (set LLVM_BIN, CMAKE_BIN or NINJA_DIR)" >&2; exit 1; }
  done
  # Lua's compiler and archiver, and how CMake cross-compiles (on Windows: clang from the PATH, nothing to cross).
  LUA_CC=clang
  LUA_CFLAGS=
  AR=llvm-ar
  CROSS="-DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++"
  if [ "$TARGET" = android ]; then
    API=24 # Godot 4.7's minimum SDK
    SDK=${ANDROID_HOME:-$(cygpath -u "${LOCALAPPDATA:-C:/Users/$USERNAME/AppData/Local}")/Android/Sdk}
    NDK=${ANDROID_NDK:-$SDK/ndk/28.1.13356709}
    NDK_BIN="$NDK/toolchains/llvm/prebuilt/windows-x86_64/bin"
    [ -x "$NDK_BIN/clang.exe" ] || { echo "missing the Android NDK: $NDK (set ANDROID_NDK)" >&2; exit 1; }
    LUA_CC="$NDK_BIN/clang.exe"
    LUA_CFLAGS="--target=aarch64-linux-android$API -fPIC"
    AR="$NDK_BIN/llvm-ar.exe"
    CROSS="-DCMAKE_TOOLCHAIN_FILE=$(cygpath -m "$NDK")/build/cmake/android.toolchain.cmake -DANDROID_ABI=arm64-v8a"
    CROSS="$CROSS -DANDROID_PLATFORM=android-$API -DCMAKE_POSITION_INDEPENDENT_CODE=ON"
  fi
fi

configure() {
  if [ "$TARGET" = macos ]; then
    cmake "-DCMAKE_C_COMPILER=$LUA_CC" "-DCMAKE_CXX_COMPILER=$CXX" "-DCMAKE_AR=$AR" "-DCMAKE_RANLIB=$RANLIB" \
      -DCMAKE_OSX_ARCHITECTURES=arm64 "-DCMAKE_OSX_SYSROOT=$SDK" -DCMAKE_POSITION_INDEPENDENT_CODE=ON "$@"
  else
    # shellcheck disable=SC2086 # CROSS is the existing list of non-Apple toolchain flags.
    cmake $CROSS "$@"
  fi
}

# ---- sources -------------------------------------------------------------------------------------------------------
if tool=$(command -v sha256sum) && [ -f "$tool" ] && [ -x "$tool" ]; then
  archive_sha256() { sha256sum; }
elif tool=$(command -v shasum) && [ -f "$tool" ] && [ -x "$tool" ]; then
  archive_sha256() { shasum -a 256; }
else
  echo "missing SHA-256 tool: install sha256sum or shasum" >&2
  exit 1
fi

archive_matches() { # file sha256
  # Hash stdin, never a checksum manifest containing a user-controlled path.
  digest=$(archive_sha256 < "$1") || { echo "portal build: cannot calculate SHA-256 of $1" >&2; exit 1; }
  [ "${digest%% *}" = "$2" ]
}

fetch() { # url sha256 file dir
  f="$DEPS/$3"
  if [ -L "$f" ] || [ -L "$DEPS/$4" ]; then
    echo "portal build: refusing symlink in source cache for $3" >&2
    exit 1
  fi
  if [ ! -f "$f" ] || ! archive_matches "$f" "$2"; then
    curl -fsSL -o "$f" "$1"
    archive_matches "$f" "$2" || { echo "SHA-256 of $3 differs from the expected one" >&2; exit 1; }
  fi
  if [ ! -d "$DEPS/$4" ]; then
    tmp=$(mktemp -d "$DEPS/$4.tmp.XXXXXX")
    if tar xzf "$f" -C "$tmp" --strip-components=1 && mv "$tmp" "$DEPS/$4"; then
      return 0
    else
      rc=$?
      rm -rf -- "$tmp" || echo "portal build: could not remove $tmp" >&2
      return "$rc"
    fi
  fi
}
mkdir -p "$DEPS"
fetch "$MGBA_URL" "$MGBA_SHA256" "mgba-$MGBA_VERSION.tar.gz" "mgba-$MGBA_VERSION"
fetch "$LUA_URL" "$LUA_SHA256" "lua-$LUA_VERSION.tar.gz" "lua-$LUA_VERSION"
fetch "$GODOTCPP_URL" "$GODOTCPP_SHA256" "godot-cpp-$GODOTCPP_TAG.tar.gz" "godot-cpp-$GODOTCPP_TAG"
fetch "$OPUS_URL" "$OPUS_SHA256" "opus-$OPUS_VERSION.tar.gz" "opus-$OPUS_VERSION"
fetch "$MONOCYPHER_URL" "$MONOCYPHER_SHA256" "monocypher-$MONOCYPHER_VERSION.tar.gz" "monocypher-$MONOCYPHER_VERSION"
fetch "$APM_URL" "$APM_SHA256" "webrtc-audio-processing-$APM_VERSION.tar.gz" "webrtc-audio-processing-$APM_VERSION"
[ -n "$FETCH" ] && { echo "sources ready in $DEPS"; exit 0; }

if [ "$TARGET" = macos ]; then
  export NATIVE_STAMP_BIN="$P/project/bin"
  DYLIB="$NATIVE_STAMP_BIN/libmgba_godot.macos.template_release.arm64.dylib"
  for path in "$P/project" "$NATIVE_STAMP_BIN" "$DYLIB" "$DYLIB.stamp"; do
    if [ -L "$path" ]; then
      echo "portal build: refusing symlink in macOS output: $path" >&2
      exit 1
    fi
  done
  # Ninja may skip linking a newer replacement. Verify the previous binary,
  # not the source hash: sources and build.sh can legitimately have changed.
  if [ -e "$DYLIB" ]; then
    if [ ! -f "$DYLIB" ] || [ ! -s "$DYLIB" ] || [ ! -f "$DYLIB.stamp" ] ||
       ! proof=$(cat "$DYLIB.stamp") || [ "${#proof}" -ne 129 ] ||
       ! printf '%s\n' "$proof" | LC_ALL=C grep -Eq '^[0-9a-f]{64} [0-9a-f]{64}$' ||
       ! archive_matches "$DYLIB" "${proof#* }"; then
      echo "portal build: cannot verify existing dylib; move $DYLIB aside and rebuild with sh portal/build.sh" >&2
      exit 1
    fi
  fi
fi

# Lua needs individual arguments; CMake takes a single escaped flags string.
LLVM_ROOT=
WIN_ROOT=
WIN_DEPS=
[ -z "${LLVM_BIN:-}" ] || LLVM_ROOT=$(dirname "$LLVM_BIN")
if [ "$TARGET" != macos ] && command -v cygpath >/dev/null 2>&1; then
  WIN_ROOT=$(cygpath -m "$(dirname "$P")")
  WIN_DEPS=$(cygpath -m "$DEPS")
fi
set --
PATHMAP=
for map in "${HOME:-}=home" "${SDK:-}=sdk" "${NDK:-}=ndk" "$LLVM_ROOT=llvm-mingw" "$(dirname "$BUILD")=cache" \
  "$DEPS=deps" "$BUILD=build" "$(dirname "$P")=." "$WIN_ROOT=." "$WIN_DEPS=deps"; do
  [ -n "${map%=*}" ] || continue
  set -- "$@" "-ffile-prefix-map=$map" "-fdebug-prefix-map=$map"
  escaped=$(printf %s "$map" | sed 's/[ \\]/\\&/g')
  PATHMAP="$PATHMAP -ffile-prefix-map=$escaped -fdebug-prefix-map=$escaped"
done
PATHMAP=${PATHMAP# }
LINKMAP=
case $TARGET in
  linux|android) LINKMAP="-Wl,--build-id=none" ;;
esac

# Reconfigure trees without path maps. On macOS only an explicit --clean may remove them.
for component in opus mgba lua ext; do
  d="$BUILD/$component"
  if [ -z "$CLEAN" ]; then
    case $component in
      lua) if [ ! -d "$d" ] || [ -f "$d/.pathmap" ]; then continue; fi ;;
      *) if [ ! -f "$d/CMakeCache.txt" ] || grep -q 'ffile-prefix-map' "$d/CMakeCache.txt"; then continue; fi ;;
    esac
    if [ "$TARGET" = macos ]; then
      echo "portal build: missing path maps in $d; rerun with --clean" >&2
      exit 1
    fi
  fi
  rm -rf "$d"
done
mkdir -p "$BUILD"
echo "sources verified; building for $TARGET"

check_archive() {
  if [ "$TARGET" = macos ] && ! { [ -f "$1" ] && [ -s "$1" ]; }; then
    echo "portal build: missing or empty static library: $1" >&2
    exit 1
  fi
}

# ---- Lua 5.4 as a static library: all of src/ except the interpreter and the compiler --------------------------------
LUA_SRC="$DEPS/lua-$LUA_VERSION/src"
LUA_LIB="$BUILD/lua/liblua54.a"
if [ ! -f "$LUA_LIB" ]; then
  mkdir -p "$BUILD/lua"
  for f in "$LUA_SRC"/*.c; do
    case $f in */lua.c|*/luac.c) continue ;; esac
    o="$BUILD/lua/$(basename "$f" .c).o"
    if [ "$TARGET" = macos ]; then
      macos_lua_cc "$@" -O2 -std=gnu99 -c "$f" -o "$o"
    else
      # shellcheck disable=SC2086 # LUA_CFLAGS contains only fixed compiler flags.
      "$LUA_CC" $LUA_CFLAGS "$@" -O2 -std=gnu99 -c "$f" -o "$o"
    fi
  done
  "$AR" rcs "$LUA_LIB" "$BUILD"/lua/*.o
  : >"$BUILD/lua/.pathmap"
fi
check_archive "$LUA_LIB"

# ---- libopus: static, float API, no programs, no tests, none of the optional neural features (DRED, OSCE, deep PLC) -------
# The voice chat's codec. Its own CMake build with the same cross flags; NEON/SSE are picked by its configure.
# Windows: no stack protector (LLVM-MinGW would need libssp in the DLL).
OPUS_SRC="$DEPS/opus-$OPUS_VERSION"
OPUS_BUILD="$BUILD/opus"
OPUS_EXTRA=
[ "$TARGET" = windows ] && OPUS_EXTRA="-DOPUS_STACK_PROTECTOR=OFF -DOPUS_FORTIFY_SOURCE=OFF"
if [ ! -f "$OPUS_BUILD/build.ninja" ]; then
  # shellcheck disable=SC2086 # OPUS_EXTRA is a list of flags
  configure -S "$OPUS_SRC" -B "$OPUS_BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release $OPUS_EXTRA -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    "-DCMAKE_C_FLAGS=$PATHMAP" "-DCMAKE_CXX_FLAGS=$PATHMAP" \
    -DOPUS_BUILD_SHARED_LIBRARY=OFF -DOPUS_BUILD_TESTING=OFF -DOPUS_BUILD_PROGRAMS=OFF -DOPUS_DRED=OFF -DOPUS_OSCE=OFF \
    -DOPUS_INSTALL_PKG_CONFIG_MODULE=OFF -DOPUS_INSTALL_CMAKE_CONFIG_MODULE=OFF -Wno-dev >"$BUILD/opus-configure.log" 2>&1 \
    || { tail -30 "$BUILD/opus-configure.log"; exit 1; }
fi
cmake --build "$OPUS_BUILD" --target opus >"$BUILD/opus-build.log" 2>&1 || { tail -30 "$BUILD/opus-build.log"; exit 1; }
check_archive "$OPUS_BUILD/libopus.a"
echo "libopus: $OPUS_BUILD/libopus.a"

# ---- libmgba: static, with scripting (Lua + sockets), no OpenGL, no frontends --------------------------------------
# LIBMGBA_ONLY is not used: it sets DISABLE_DEPS, which drops Lua. Without it, mGBA's CMakeLists refuses Windows without
# libepoxy, which only its OpenGL frontends use: that one guard is turned into a status line in the fetched copy (the only
# change made to mGBA's source). BUILD_LTO=OFF: with LTO the scripting engine fails (see harness/build.sh).
MGBA_SRC="$DEPS/mgba-$MGBA_VERSION"
MGBA_BUILD="$BUILD/mgba"
if [ "$TARGET" = windows ]; then
  sed -i 's/message(FATAL_ERROR "Windows requires epoxy module!")/message(STATUS "portal: no epoxy, no OpenGL")/' "$MGBA_SRC/CMakeLists.txt"
fi
if [ ! -f "$MGBA_BUILD/build.ninja" ]; then
  configure -S "$MGBA_SRC" -B "$MGBA_BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    "-DCMAKE_C_FLAGS=$PATHMAP" "-DCMAKE_CXX_FLAGS=$PATHMAP" -DBUILD_LTO=OFF \
    -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_STATIC=ON -DBUILD_SHARED=OFF \
    -DBUILD_GL=OFF -DBUILD_GLES2=OFF -DBUILD_GLES3=OFF -DUSE_EPOXY=OFF \
    -DM_CORE_GB=ON -DM_CORE_GBA=ON -DUSE_DEBUGGERS=ON -DENABLE_SCRIPTING=ON -DUSE_LUA=ON \
    -DUSE_PNG=OFF -DUSE_ZLIB=OFF -DUSE_FFMPEG=OFF -DUSE_LIBZIP=OFF -DUSE_LZMA=OFF -DUSE_SQLITE3=OFF -DUSE_ELF=OFF \
    -DUSE_EDITLINE=OFF -DUSE_DISCORD_RPC=OFF -DUSE_GDB_STUB=OFF -DUSE_MINIZIP=OFF \
    -DLUA_INCLUDE_DIR="$LUA_SRC" -DLUA_LIBRARY="$LUA_LIB" -Wno-dev >"$BUILD/mgba-configure.log" 2>&1 || { tail -30 "$BUILD/mgba-configure.log"; exit 1; }
fi
cmake --build "$MGBA_BUILD" --target mgba >"$BUILD/mgba-build.log" 2>&1 || { tail -30 "$BUILD/mgba-build.log"; exit 1; }
check_archive "$MGBA_BUILD/libmgba.a"
grep -Eq '^[[:space:]]*#[[:space:]]*define[[:space:]]+USE_LUA([[:space:]]+1)?[[:space:]]*$' "$MGBA_BUILD/include/mgba/flags.h" \
  || { echo "libmgba was configured without Lua" >&2; exit 1; }
echo "libmgba: $MGBA_BUILD/libmgba.a"

# ---- the GDExtension (godot-cpp + portal/src) -> portal/project/bin/ -----------------------------------------------
# template_release: optimised, and Godot loads it both in the editor/debug runs and in exported games (see the .gdextension).
EXT_BUILD="$BUILD/ext"
# A Linux host keeps one build dir per target for every worktree. CMake refuses a build dir configured for another source directory ("The source
# directory ... does not exist"), so a cache that points at a different portal/ is dropped and the extension reconfigured.
if [ "$(uname -s)" = Linux ] && [ -f "$EXT_BUILD/CMakeCache.txt" ]; then
  cached=$(sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' "$EXT_BUILD/CMakeCache.txt")
  if [ "$cached" != "$P" ]; then
    echo "portal build: the cached extension build was configured for ${cached:-another source}; reconfiguring for $P"
    rm -rf "$EXT_BUILD"
  fi
fi
# Older extension trees may predate Opus, Monocypher or the echo canceller.
if [ -f "$EXT_BUILD/CMakeCache.txt" ]; then
  for key in OPUS_LIB MONOCYPHER_SRC APM_SRC; do
    if ! grep -q "^$key:" "$EXT_BUILD/CMakeCache.txt"; then
      if [ "$TARGET" = macos ]; then
        echo "portal build: missing $key in the extension cache; rerun with --clean" >&2
        exit 1
      fi
      rm -rf "$EXT_BUILD"
      break
    fi
  done
fi
if [ ! -f "$EXT_BUILD/build.ninja" ]; then
  configure -S "$P" -B "$EXT_BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    "-DCMAKE_C_FLAGS=$PATHMAP" "-DCMAKE_CXX_FLAGS=$PATHMAP" "-DCMAKE_SHARED_LINKER_FLAGS=$LINKMAP" \
    -DGODOTCPP_TARGET=template_release -DGODOTCPP_DIR="$DEPS/godot-cpp-$GODOTCPP_TAG" -DMGBA_SRC="$MGBA_SRC" \
    -DMGBA_BUILD="$MGBA_BUILD" -DLUA_SRC="$LUA_SRC" -DLUA_LIB="$LUA_LIB" \
    -DOPUS_INCLUDE="$OPUS_SRC/include" -DOPUS_LIB="$OPUS_BUILD/libopus.a" -DMONOCYPHER_SRC="$DEPS/monocypher-$MONOCYPHER_VERSION/src" \
    -DAPM_SRC="$DEPS/webrtc-audio-processing-$APM_VERSION/webrtc" -Wno-dev >"$BUILD/ext-configure.log" 2>&1 \
    || { tail -30 "$BUILD/ext-configure.log"; exit 1; }
fi
cmake --build "$EXT_BUILD" --target mgba_godot >"$BUILD/ext-build.log" 2>&1 || { grep -E "error|Error|Undefined symbols|referenced from|^ld:" "$BUILD/ext-build.log" | head -30; exit 1; }
if [ "$TARGET" = macos ]; then
  if [ ! -f "$DYLIB" ] || [ ! -s "$DYLIB" ] || ! arch=$(lipo -archs "$DYLIB") || [ "$arch" != arm64 ]; then
    echo "portal build: missing or invalid arm64 dylib: $DYLIB" >&2
    exit 1
  fi
fi
sh "$P/native-stamp.sh" --write "$TARGET"
case $TARGET in
  macos) ls -l "$DYLIB" ;;
  windows) ls -l "$P"/project/bin/*.dll ;;
  linux) ls -l "$P"/project/bin/*.linux.*.so ;;
  android) ls -l "$P"/project/bin/*.android.*.so ;;
esac
