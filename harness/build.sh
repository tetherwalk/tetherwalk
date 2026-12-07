#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Builds .local/bin/coophost.exe (Linux: .local/bin/coophost, natively with the system gcc, see below): the windowless host of the test bench (harness/host/coophost.c) statically linked with
# libmgba 0.10.5 (with its Lua scripting engine) and Lua 5.4.7. Official sources only, silent, no windows.
# Usage: sh harness/build.sh           (first time: a few minutes; if .local/bin/coophost.exe exists it does nothing; on Linux it
#                                       links the host again, in seconds, when harness/host/coophost.c is newer than it)
#        sh harness/build.sh --force   (rebuilds)
# MSYS2 is needed (installed with winget if missing) in C:\msys64 (another path: MSYS2_ROOT=/d/msys64). It works in
# /tmp/coop-build inside MSYS2 (a path with spaces breaks cmake and ninja).
# Linux (uname -s = Linux): no MSYS2; it builds natively with the system gcc/cmake/ninja/pkg-config and the -dev packages libepoxy,
# libpng, zlib and libgl (apt: build-essential cmake ninja-build pkg-config libepoxy-dev libpng-dev zlib1g-dev libgl-dev), in
# ${XDG_CACHE_HOME:-$HOME/.cache}/coop-build (COOP_BUILD_DIR overrides; a path without spaces) and writes .local/bin/coophost.
# Both tarballs are verified with the SHA-256 below (Lua's is the one published on lua.org).
set -eu

MGBA_VERSION=0.10.5
MGBA_URL="https://github.com/mgba-emu/mgba/archive/refs/tags/$MGBA_VERSION.tar.gz"
MGBA_SHA256=91d6fbd32abcbdf030d58d3f562de25ebbc9d56040d513ff8e5c19bee9dacf14
LUA_VERSION=5.4.7
LUA_URL="https://www.lua.org/ftp/lua-$LUA_VERSION.tar.gz"
LUA_SHA256=9fbf5e28ef86c69858f6d3d34eccc32e911c1a28b4120ff3e84aaa70cfbf1e30
PACKAGES="mingw-w64-x86_64-gcc mingw-w64-x86_64-cmake mingw-w64-x86_64-ninja mingw-w64-x86_64-libepoxy mingw-w64-x86_64-libpng mingw-w64-x86_64-zlib mingw-w64-x86_64-pkgconf"

ROOT=$(cd "$(dirname "$0")/.." && pwd)
if [ "$(uname -s)" = Linux ]; then
  OUT_EXE="$ROOT/.local/bin/coophost"
  LINK_LIBS="-lepoxy -lGL -lpng16 -lz -lpthread -lm -ldl"
  EXTRA_DEFS=""
  COOP_BUILD_INNER=1 # no outer MSYS2 part
else
  OUT_EXE="$ROOT/.local/bin/coophost.exe"
  LINK_LIBS="-static -lepoxy -lopengl32 -lgdi32 -lpng16 -lz -lws2_32 -luuid -lm"
  EXTRA_DEFS="-D_WIN32_WINNT=0x0600"
fi

# ---- part inside MSYS2 ------------------------------------------------------------------------------------------
if [ "${COOP_BUILD_INNER:-}" = 1 ]; then
  if [ "$(uname -s)" = Linux ]; then
    W=${COOP_BUILD_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-build}
    # a host older than its source (harness/host/coophost.c changed, e.g. BS1's nodelay) is linked again: seconds, the libraries
    # below stay in the cache
    if [ -f "$OUT_EXE" ] && [ "${1:-}" != "--force" ] && [ ! "$ROOT/harness/host/coophost.c" -nt "$OUT_EXE" ]; then
      echo "already exists: .local/bin/coophost (use --force to rebuild)"
      exit 0
    fi
    [ "${1:-}" = "--force" ] && rm -rf "$W"
    for t in gcc ar cmake ninja pkg-config curl sha256sum tar; do
      command -v "$t" >/dev/null 2>&1 || { echo "missing tool: $t (apt install build-essential cmake ninja-build pkg-config)" >&2; exit 1; }
    done
    pkg-config --exists epoxy libpng zlib gl || { echo "missing -dev packages (apt install libepoxy-dev libpng-dev zlib1g-dev libgl-dev)" >&2; exit 1; }
  else
    W=/tmp/coop-build
  fi
  mkdir -p "$W"
  cd "$W"
  fetch() { # url sha256 file
    if [ ! -f "$3" ] || ! echo "$2  $3" | sha256sum -c - >/dev/null 2>&1; then
      curl -fsSL -o "$3" "$1"
    fi
    echo "$2  $3" | sha256sum -c - >/dev/null || { echo "SHA-256 of $3 differs from the expected one" >&2; exit 1; }
  }
  fetch "$LUA_URL" "$LUA_SHA256" lua.tar.gz
  fetch "$MGBA_URL" "$MGBA_SHA256" mgba.tar.gz

  # Lua as a static library (liblua54.a): all of src/ except the interpreter and the compiler
  if [ ! -f lua/inst/lib/liblua54.a ]; then
    rm -rf lua && mkdir lua && tar xzf lua.tar.gz -C lua --strip-components=1
    mkdir -p lua/inst/lib lua/inst/include
    (cd lua/src && for f in *.c; do
       case $f in lua.c|luac.c) continue ;; esac
       gcc -O2 -std=gnu99 -c "$f"
     done && ar rcs ../inst/lib/liblua54.a ./*.o)
    cp lua/src/lua.h lua/src/luaconf.h lua/src/lualib.h lua/src/lauxlib.h lua/src/lua.hpp lua/inst/include/
  fi

  # static libmgba with scripting (LIBMGBA_ONLY is not used: it would disable scripting; BUILD_LTO=OFF: with LTO the scripting engine
  # fails when calling emu:checksum() from our host)
  if [ ! -f "mgba-$MGBA_VERSION/build/libmgba.a" ]; then
    rm -rf "mgba-$MGBA_VERSION" && tar xzf mgba.tar.gz
    cmake -S "mgba-$MGBA_VERSION" -B "mgba-$MGBA_VERSION/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DBUILD_LTO=OFF \
      -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_STATIC=ON -DBUILD_SHARED=OFF -DBUILD_GL=ON \
      -DM_CORE_GB=ON -DM_CORE_GBA=ON -DUSE_DEBUGGERS=ON -DUSE_EPOXY=ON -DUSE_PNG=ON -DUSE_ZLIB=ON \
      -DENABLE_SCRIPTING=ON -DUSE_LUA=ON \
      -DUSE_FFMPEG=OFF -DUSE_LIBZIP=OFF -DUSE_LZMA=OFF -DUSE_SQLITE3=OFF -DUSE_ELF=OFF -DUSE_EDITLINE=OFF \
      -DUSE_DISCORD_RPC=OFF -DUSE_GDB_STUB=OFF -DUSE_MINIZIP=OFF \
      -DLUA_INCLUDE_DIR="$W/lua/inst/include" -DLUA_LIBRARY="$W/lua/inst/lib/liblua54.a"
    cmake --build "mgba-$MGBA_VERSION/build"
  fi

  M="$W/mgba-$MGBA_VERSION"
  mkdir -p "$ROOT/.local/bin"
  gcc -O2 -std=gnu11 -Wall -Wno-format -DBUILD_STATIC -DENABLE_SCRIPTING -DM_CORE_GB -DM_CORE_GBA -DUSE_DEBUGGERS \
    -DUSE_LUA -DUSE_PNG -DUSE_ZLIB -D_GNU_SOURCE $EXTRA_DEFS \
    -I"$M/include" -I"$M/build/include" -I"$M/src" -I"$W/lua/inst/include" \
    "$ROOT/harness/host/coophost.c" -o "$OUT_EXE" \
    "$M/build/libmgba.a" "$W/lua/inst/lib/liblua54.a" \
    $LINK_LIBS
  echo "done: $OUT_EXE"
  exit 0
fi

# ---- outside part: sets MSYS2 up and calls itself inside ----------------------------------------------------------
if [ -f "$ROOT/.local/bin/coophost.exe" ] && [ "${1:-}" != "--force" ]; then
  echo "already exists: .local/bin/coophost.exe (use --force to rebuild)"
  exit 0
fi
MSYS2_ROOT=${MSYS2_ROOT:-/c/msys64}
MSYS_BASH="$MSYS2_ROOT/usr/bin/bash.exe"
if [ ! -x "$MSYS_BASH" ]; then
  echo "installing MSYS2 (winget, silent)..."
  winget install --id MSYS2.MSYS2 -e --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
  [ -x "$MSYS_BASH" ] || { echo "MSYS2 did not end up in $MSYS2_ROOT (set MSYS2_ROOT)" >&2; exit 1; }
fi
export MSYSTEM=MINGW64
if [ "${1:-}" = "--force" ]; then "$MSYS_BASH" -lc "rm -rf /tmp/coop-build"; fi
"$MSYS_BASH" -lc exit >/dev/null 2>&1 || "$MSYS_BASH" -lc exit >/dev/null 2>&1 || true # the first time it prepares the environment
"$MSYS_BASH" -lc "pacman -S --noconfirm --needed $PACKAGES"
"$MSYS_BASH" -lc "COOP_BUILD_INNER=1 sh '$ROOT/harness/build.sh'"
