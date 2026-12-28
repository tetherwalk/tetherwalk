#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# shellcheck disable=SC2034 # LUA_CC and LUA_CFLAGS are read through an eval (the path-map flags hold escaped spaces)
# Builds the portal's native part: libmgba 0.10.5 (with its Lua scripting engine and sockets) statically linked into a
# Godot 4 GDExtension (portal/src/), output in portal/project/bin/. Silent, no windows.
# Usage: sh portal/build.sh            (Linux: the --linux target; Windows x86_64: first time: a few minutes; later runs only rebuild what changed)
#        sh portal/build.sh --linux    (Linux x86_64, the default on Linux: system gcc/g++, CMake, Ninja, Python 3, curl; the
#                                       sources and the build go to ${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal, a path without spaces)
#        sh portal/build.sh --android  (Android arm64-v8a with the NDK: the same sources and the same CMake flow)
#        sh portal/build.sh --linux-arm64 (Linux arm64, cross-built on a Linux host with aarch64-linux-gnu-gcc/g++/ar; the library to
#                                       ship comes from sh portal/build-linux-portable.sh --arm64, which has them in its container)
#        sh portal/build.sh --macos    (macOS, this Mac's own architecture, the default on macOS, experimental: Xcode command line tools,
#                                       CMake, Ninja, Python 3; sources and build in portal/.deps/ and portal/.build/macos/)
#        sh portal/build.sh --fetch    (only downloads and verifies the sources)
#        sh portal/build.sh --clean    (deletes the target's build tree first; the downloads are kept)
# On Linux runs are serialised by flock on ${BUILD_LOCK_FILE:-<cache>/build.lock} (waits up to BUILD_LOCK_WAIT s, default 3600): they
# all share one cache. It is not the Godot lock, which gate-prep.sh already holds around this script.
# On a Linux host (F11T) --windows and --android cross-build: LLVM_BIN (LLVM-MinGW, default ~/.local/opt/llvm-mingw-*-ucrt-*/bin),
# ANDROID_HOME (default ~/Android/Sdk) and ANDROID_NDK; their build trees go to the cache dir like --linux.
# Toolchain (absolute paths, overridable): LLVM-MinGW UCRT (clang), CMake, Ninja and Python 3 (godot-cpp's generator);
# --android also needs the NDK (ANDROID_NDK; default: NDK 28.1 inside ANDROID_HOME or %LOCALAPPDATA%\Android\Sdk).
# Sources go into portal/.deps/ and the build into portal/.build/ (both git-ignored, never committed). Every tarball is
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
DEPS="$P/.deps"
[ "$(uname -s)" = Linux ] && DEPS="${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/deps"
TARGET=windows
[ "$(uname -s)" = Linux ] && TARGET=linux
[ "$(uname -s)" = Darwin ] && TARGET=macos
FETCH=
CLEAN=
for a in "$@"; do
  case $a in
    --android) TARGET=android ;;
    --linux) TARGET=linux ;;
    --linux-arm64) TARGET=linux-arm64 ;;
    --windows) TARGET=windows ;;
    --macos) TARGET=macos ;;
    --fetch) FETCH=1 ;;
    --clean) CLEAN=1 ;;
    *) echo "usage: sh portal/build.sh [--linux|--linux-arm64|--windows|--android|--macos] [--fetch] [--clean]" >&2; exit 2 ;;
  esac
done
BUILD="$P/.build" # Windows: .build/{lua,mgba,ext}; Android: .build/android/{lua,mgba,ext}
[ "$TARGET" = android ] && BUILD="$P/.build/android"
[ "$TARGET" = macos ] && BUILD="$P/.build/macos"
[ "$TARGET" = linux ] && BUILD="${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/build-linux" # no spaces in the path
# A Linux host cross-building Windows or Android: its own build trees in the cache too (the worktree path may hold spaces)
if [ "$(uname -s)" = Linux ] && [ "$TARGET" != linux ]; then
  BUILD="${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/build-$TARGET"
fi

# One build at a time on the shared cache (portal/build-lock.sh): a second run waits here instead of corrupting the first one's tree.
# shellcheck source=build-lock.sh
. "$P/build-lock.sh"
build_lock_acquire "$P/build.sh" "$@"

# ---- toolchain -----------------------------------------------------------------------------------------------------
if [ "$TARGET" = linux ]; then
  for t in gcc g++ ar cmake ninja python3 curl sha256sum; do
    command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t (apt install build-essential cmake ninja-build python3 curl)" >&2; exit 1; }
  done
  LUA_CC=gcc
  LUA_CFLAGS=-fPIC
  AR=$(command -v ar)
  CROSS="-DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++ -DCMAKE_POSITION_INDEPENDENT_CODE=ON"
elif [ "$TARGET" = macos ]; then
  [ "$(uname -s)" = Darwin ] || { echo "the macos build needs a Mac" >&2; exit 1; }
  for t in clang clang++ ar cmake ninja python3 curl; do
    command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t (xcode-select --install; brew install cmake ninja python3)" >&2; exit 1; }
  done
  export MACOSX_DEPLOYMENT_TARGET=11.0
  LUA_CC=clang
  LUA_CFLAGS=-fPIC
  AR=$(command -v ar)
  CROSS="-DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_POSITION_INDEPENDENT_CODE=ON"
  CROSS="$CROSS -DCMAKE_OSX_ARCHITECTURES=$(uname -m) -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET"
elif [ "$TARGET" = linux-arm64 ]; then
  [ "$(uname -s)" = Linux ] || { echo "the linux-arm64 build needs a Linux host" >&2; exit 1; }
  for t in cmake ninja python3 curl sha256sum aarch64-linux-gnu-gcc aarch64-linux-gnu-g++ aarch64-linux-gnu-ar; do
    command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t (apt install gcc-aarch64-linux-gnu g++-aarch64-linux-gnu cmake ninja-build python3 curl, or use sh portal/build-linux-portable.sh --arm64)" >&2; exit 1; }
  done
  LUA_CC=aarch64-linux-gnu-gcc
  LUA_CFLAGS=-fPIC
  AR=$(command -v aarch64-linux-gnu-ar)
  CROSS="-DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=aarch64 -DCMAKE_C_COMPILER=aarch64-linux-gnu-gcc"
  CROSS="$CROSS -DCMAKE_CXX_COMPILER=aarch64-linux-gnu-g++ -DCMAKE_AR=$AR -DCMAKE_FIND_ROOT_PATH=/usr/aarch64-linux-gnu"
  CROSS="$CROSS -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY"
  CROSS="$CROSS -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY -DCMAKE_POSITION_INDEPENDENT_CODE=ON"
elif [ "$(uname -s)" = Linux ]; then
  # Linux host cross-building: LLVM-MinGW for the Windows DLL, the NDK's linux-x86_64 prebuilt for Android.
  for t in cmake ninja python3 curl sha256sum; do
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
  for t in clang clang++ llvm-ar cmake ninja python curl sha256sum; do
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

esc_flag() { printf %s "$1" | sed 's/[ \\]/\\&/g'; }
PATHMAP=
add_map() { # $1 = absolute prefix, $2 = what replaces it
  [ -n "$1" ] || return 0
  PATHMAP="$PATHMAP -ffile-prefix-map=$(esc_flag "$1")=$2 -fdebug-prefix-map=$(esc_flag "$1")=$2"
}
add_map "${HOME:-}" home
add_map "${SDK:-}" sdk
add_map "${NDK:-}" ndk
[ -z "${LLVM_BIN:-}" ] || add_map "$(dirname "$LLVM_BIN")" llvm-mingw
add_map "$(dirname "$BUILD")" cache
add_map "$DEPS" deps
add_map "$BUILD" build
add_map "$(dirname "$P")" .
if command -v cygpath >/dev/null 2>&1; then # Windows host: the compiler sees C:/... paths, not the /c/... ones above
  add_map "$(cygpath -m "$(dirname "$P")")" .
  add_map "$(cygpath -m "$DEPS")" deps
fi
PATHMAP=${PATHMAP# }
LINKMAP=
case $TARGET in windows|macos) ;; *) LINKMAP="-Wl,--build-id=none" ;; esac
# a tree configured without the maps is dropped so it is configured again with them (the Lua objects are checked by a marker)
for d in "$BUILD/opus" "$BUILD/mgba" "$BUILD/ext"; do
  if [ -f "$d/CMakeCache.txt" ] && ! grep -q 'ffile-prefix-map' "$d/CMakeCache.txt"; then rm -rf "$d"; fi
done
# and so is an mGBA tree that was configured without finding Lua (see the Lua flags below)
if grep -q 'LUA_INCLUDE_DIR-NOTFOUND' "$BUILD/mgba/CMakeCache.txt" 2>/dev/null; then rm -rf "$BUILD/mgba"; fi
if [ -d "$BUILD/lua" ] && [ ! -f "$BUILD/lua/.pathmap" ]; then rm -rf "$BUILD/lua"; fi

# ---- sources -------------------------------------------------------------------------------------------------------
command -v sha256sum >/dev/null 2>&1 || sha256sum() { shasum -a 256 "$@"; } # macOS has shasum instead
fetch() { # url sha256 file dir
  f="$DEPS/$3"
  if [ ! -f "$f" ] || ! echo "$2  $f" | sha256sum -c - >/dev/null 2>&1; then
    curl -fsSL -o "$f" "$1"
  fi
  echo "$2  $f" | sha256sum -c - >/dev/null || { echo "SHA-256 of $3 differs from the expected one" >&2; exit 1; }
  if [ ! -d "$DEPS/$4" ]; then
    rm -rf "$DEPS/$4.tmp" && mkdir -p "$DEPS/$4.tmp" && tar xzf "$f" -C "$DEPS/$4.tmp" --strip-components=1 && mv "$DEPS/$4.tmp" "$DEPS/$4"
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
[ -n "$CLEAN" ] && rm -rf "$BUILD/lua" "$BUILD/mgba" "$BUILD/opus" "$BUILD/ext"
mkdir -p "$BUILD"
echo "sources verified; building for $TARGET"

# ---- Lua 5.4 as a static library: all of src/ except the interpreter and the compiler --------------------------------
LUA_SRC="$DEPS/lua-$LUA_VERSION/src"
LUA_LIB="$BUILD/lua/liblua54.a"
# Windows: Lua's own file calls read a path in the system's code page; ours are UTF-8 (src/utf8_files.h)
LUA_FILES=
[ "$TARGET" = windows ] && LUA_FILES="-include utf8_files.h"
if [ "$TARGET" = windows ] && ! cat "$P/src/utf8_files.h" "$P/src/utf8_files.c" | cmp -s - "$BUILD/lua/.utf8_files"; then rm -f "$LUA_LIB"; fi
if [ ! -f "$LUA_LIB" ]; then
  mkdir -p "$BUILD/lua"
  cp "$P/src/utf8_files.h" "$BUILD/lua/" # no spaces in the path
  for f in "$LUA_SRC"/*.c; do
    case $f in */lua.c|*/luac.c) continue ;; esac
    # eval: PATHMAP holds backslash-escaped spaces (see above); LUA_CFLAGS is a list of flags
    o="$BUILD/lua/$(basename "$f" .c).o"
    eval "\"\$LUA_CC\" \$LUA_CFLAGS $PATHMAP -I\"\$BUILD/lua\" $LUA_FILES -O2 -std=gnu99 -c \"\$f\" -o \"\$o\""
  done
  [ "$TARGET" != windows ] || eval "\"\$LUA_CC\" \$LUA_CFLAGS $PATHMAP -O2 -std=gnu99 -c \"\$P/src/utf8_files.c\" -o \"\$BUILD/lua/utf8_files.o\""
  "$AR" rcs "$LUA_LIB" "$BUILD"/lua/*.o
  [ "$TARGET" != windows ] || cat "$P/src/utf8_files.h" "$P/src/utf8_files.c" >"$BUILD/lua/.utf8_files"
  : >"$BUILD/lua/.pathmap"
fi

# ---- libopus: static, float API, no programs, no tests, none of the optional neural features (DRED, OSCE, deep PLC) -------
# The voice chat's codec. Its own CMake build with the same cross flags; NEON/SSE are picked by its configure.
# Windows: no stack protector (LLVM-MinGW would need libssp in the DLL).
OPUS_SRC="$DEPS/opus-$OPUS_VERSION"
OPUS_BUILD="$BUILD/opus"
OPUS_EXTRA=
[ "$TARGET" = windows ] && OPUS_EXTRA="-DOPUS_STACK_PROTECTOR=OFF -DOPUS_FORTIFY_SOURCE=OFF"
if [ ! -f "$OPUS_BUILD/build.ninja" ]; then
  # shellcheck disable=SC2086 # CROSS and OPUS_EXTRA are lists of flags
  cmake -S "$OPUS_SRC" -B "$OPUS_BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release $CROSS $OPUS_EXTRA -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    "-DCMAKE_C_FLAGS=$PATHMAP" "-DCMAKE_CXX_FLAGS=$PATHMAP" \
    -DOPUS_BUILD_SHARED_LIBRARY=OFF -DOPUS_BUILD_TESTING=OFF -DOPUS_BUILD_PROGRAMS=OFF -DOPUS_DRED=OFF -DOPUS_OSCE=OFF \
    -DOPUS_INSTALL_PKG_CONFIG_MODULE=OFF -DOPUS_INSTALL_CMAKE_CONFIG_MODULE=OFF -Wno-dev >"$BUILD/opus-configure.log" 2>&1 \
    || { tail -30 "$BUILD/opus-configure.log"; exit 1; }
fi
cmake --build "$OPUS_BUILD" --target opus >"$BUILD/opus-build.log" 2>&1 || { tail -30 "$BUILD/opus-build.log"; exit 1; }
echo "libopus: $OPUS_BUILD/libopus.a"

# ---- libmgba: static, with scripting (Lua + sockets), no OpenGL, no frontends --------------------------------------
# LIBMGBA_ONLY is not used: it sets DISABLE_DEPS, which drops Lua. Without it, mGBA's CMakeLists refuses Windows without
# libepoxy, which only its OpenGL frontends use: that one guard is turned into a status line in the fetched copy (the only
# change made to mGBA's source). BUILD_LTO=OFF: with LTO the scripting engine fails (see harness/build.sh).
MGBA_SRC="$DEPS/mgba-$MGBA_VERSION"
MGBA_BUILD="$BUILD/mgba"
[ "$TARGET" = macos ] || sed -i 's/message(FATAL_ERROR "Windows requires epoxy module!")/message(STATUS "portal: no epoxy, no OpenGL")/' "$MGBA_SRC/CMakeLists.txt"
# CMake before 3.18 (Ubuntu 20.04, where the portable Linux libraries are built, ships 3.16) does not know Lua 5.4: it throws
# away the LUA_INCLUDE_DIR given below and mGBA turns Lua off. There the answer is handed over instead of looked up.
CMAKE_NUM=$(cmake --version | sed -n '1s/[^0-9]*//p')
CMAKE_MAJOR=${CMAKE_NUM%%.*}
CMAKE_MINOR=${CMAKE_NUM#*.}
CMAKE_MINOR=${CMAKE_MINOR%%.*}
LUA_GIVEN=
if [ "$CMAKE_MAJOR" -eq 3 ] && [ "$CMAKE_MINOR" -lt 18 ]; then
  LUA_MINOR=${LUA_VERSION#*.}
  LUA_GIVEN="-DLua_FOUND=ON -DLUA_VERSION_MAJOR=${LUA_VERSION%%.*} -DLUA_VERSION_MINOR=${LUA_MINOR%%.*} -DLUA_VERSION_STRING=$LUA_VERSION"
fi
if [ ! -f "$MGBA_BUILD/build.ninja" ]; then
  # shellcheck disable=SC2086 # CROSS and LUA_GIVEN are lists of flags
  cmake -S "$MGBA_SRC" -B "$MGBA_BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    $CROSS "-DCMAKE_C_FLAGS=$PATHMAP" "-DCMAKE_CXX_FLAGS=$PATHMAP" -DBUILD_LTO=OFF \
    -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_STATIC=ON -DBUILD_SHARED=OFF \
    -DBUILD_GL=OFF -DBUILD_GLES2=OFF -DBUILD_GLES3=OFF -DUSE_EPOXY=OFF \
    -DM_CORE_GB=ON -DM_CORE_GBA=ON -DUSE_DEBUGGERS=ON -DENABLE_SCRIPTING=ON -DUSE_LUA=ON \
    -DUSE_PNG=OFF -DUSE_ZLIB=OFF -DUSE_FFMPEG=OFF -DUSE_LIBZIP=OFF -DUSE_LZMA=OFF -DUSE_SQLITE3=OFF -DUSE_ELF=OFF \
    -DUSE_EDITLINE=OFF -DUSE_DISCORD_RPC=OFF -DUSE_GDB_STUB=OFF -DUSE_MINIZIP=OFF \
    -DLUA_INCLUDE_DIR="$LUA_SRC" -DLUA_LIBRARY="$LUA_LIB" $LUA_GIVEN -Wno-dev >"$BUILD/mgba-configure.log" 2>&1 || { tail -30 "$BUILD/mgba-configure.log"; exit 1; }
fi
cmake --build "$MGBA_BUILD" --target mgba >"$BUILD/mgba-build.log" 2>&1 || { tail -30 "$BUILD/mgba-build.log"; exit 1; }
grep -q "define USE_LUA" "$MGBA_BUILD/include/mgba/flags.h" || { echo "libmgba was configured without Lua" >&2; exit 1; }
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
# a build tree configured before libopus was added has no OPUS_LIB: configured again
if [ -f "$EXT_BUILD/CMakeCache.txt" ] && ! grep -q '^OPUS_LIB:' "$EXT_BUILD/CMakeCache.txt"; then rm -rf "$EXT_BUILD"; fi
# and one configured before Monocypher has no MONOCYPHER_SRC
if [ -f "$EXT_BUILD/CMakeCache.txt" ] && ! grep -q '^MONOCYPHER_SRC:' "$EXT_BUILD/CMakeCache.txt"; then rm -rf "$EXT_BUILD"; fi
# and one configured before the echo canceller has no APM_SRC
if [ -f "$EXT_BUILD/CMakeCache.txt" ] && ! grep -q '^APM_SRC:' "$EXT_BUILD/CMakeCache.txt"; then rm -rf "$EXT_BUILD"; fi
if [ ! -f "$EXT_BUILD/build.ninja" ]; then
  # shellcheck disable=SC2086 # CROSS is a list of flags
  cmake -S "$P" -B "$EXT_BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release $CROSS \
    "-DCMAKE_C_FLAGS=$PATHMAP" "-DCMAKE_CXX_FLAGS=$PATHMAP" "-DCMAKE_SHARED_LINKER_FLAGS=$LINKMAP" \
    -DGODOTCPP_TARGET=template_release -DGODOTCPP_DIR="$DEPS/godot-cpp-$GODOTCPP_TAG" -DMGBA_SRC="$MGBA_SRC" \
    -DMGBA_BUILD="$MGBA_BUILD" -DLUA_SRC="$LUA_SRC" -DLUA_LIB="$LUA_LIB" \
    -DOPUS_INCLUDE="$OPUS_SRC/include" -DOPUS_LIB="$OPUS_BUILD/libopus.a" -DMONOCYPHER_SRC="$DEPS/monocypher-$MONOCYPHER_VERSION/src" \
    -DAPM_SRC="$DEPS/webrtc-audio-processing-$APM_VERSION/webrtc" -Wno-dev >"$BUILD/ext-configure.log" 2>&1 \
    || { tail -30 "$BUILD/ext-configure.log"; exit 1; }
fi
cmake --build "$EXT_BUILD" --target mgba_godot >"$BUILD/ext-build.log" 2>&1 || { grep -E "error|Error" "$BUILD/ext-build.log" | head -30; exit 1; }
sh "$P/native-stamp.sh" --write "$TARGET"
case $TARGET in
  windows) ls -l "$P"/project/bin/*.dll ;;
  linux) ls -l "$P"/project/bin/*.linux.*.so ;;
  linux-arm64) ls -l "$P"/project/bin/*.linux.*.arm64.so ;;
  android) ls -l "$P"/project/bin/*.android.*.so ;;
  macos) ls -l "$P"/project/bin/*.macos.*.dylib ;;
esac
