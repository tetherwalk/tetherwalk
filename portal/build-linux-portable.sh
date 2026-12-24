#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Builds the Linux extension (libmgba_godot.linux.template_release.x86_64.so) against an OLD glibc, so the package runs on any
# 64-bit desktop distribution from Debian 11 / Ubuntu 20.04 (glibc 2.31) on. A build made directly on a new host links its
# newest symbols (a current build machine gave GLIBC_2.43 for acosf and friends) and fails to load anywhere older.
# It runs `sh portal/build.sh --linux` inside a throwaway container of an old Ubuntu, as the current user, with the sources
# mounted at /src (a path without spaces) and its own cache directory, so the normal build tree is left alone.
# Usage: sh portal/build-linux-portable.sh [--arm64] [--clean]
# --arm64: the Linux arm64 library instead, cross-built in the same old distribution (its own image with the aarch64 compiler), so the
# host needs no cross toolchain. It is not part of a release.
# Variables: PORTABLE_IMAGE (default ubuntu:20.04), COOP_PORTABLE_CACHE (default ~/.cache/coop-portal-portable; the verified source
# downloads are copied there from ~/.cache/coop-portal/deps when it has none, else build.sh fetches them again, SHA-256 checked).
# Needs docker. The output replaces portal/project/bin/libmgba_godot.linux.template_release.x86_64.so; `export.sh --linux` refuses a
# library that needs a glibc newer than 2.31 (COOP_LINUX_MAX_GLIBC).
set -eu
P=$(cd "$(dirname "$0")" && pwd)
ROOT=$(dirname "$P")
IMAGE=${PORTABLE_IMAGE:-ubuntu:20.04}
CACHE=${COOP_PORTABLE_CACHE:-$HOME/.cache/coop-portal-portable}
command -v docker >/dev/null 2>&1 || { echo "docker is missing" >&2; exit 1; }
mkdir -p "$CACHE" "$P/project/bin"
if [ ! -d "$CACHE/deps" ] && [ -d "$HOME/.cache/coop-portal/deps" ]; then cp -r "$HOME/.cache/coop-portal/deps" "$CACHE/deps"; fi
TARGET=--linux ARCH=x86_64 EXTRA='' SUFFIX='' CLEAN=''
for a in "$@"; do
  case $a in
    --clean) CLEAN=' --clean' ;;
    --arm64) TARGET=--linux-arm64 ARCH=arm64 EXTRA=' gcc-aarch64-linux-gnu g++-aarch64-linux-gnu' SUFFIX=-arm64 ;;
    *) echo "usage: sh portal/build-linux-portable.sh [--arm64] [--clean]" >&2; exit 2 ;;
  esac
done
ARGS=$TARGET$CLEAN
# the image gets its tools once and keeps them in a local image named after the base, so a later run needs no network for apt
TOOLS=tetherwalk-linux-build-$(printf %s "$IMAGE" | tr ':/' '--')$SUFFIX
if ! docker image inspect "$TOOLS" >/dev/null 2>&1; then
  printf 'FROM %s\nRUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends build-essential cmake ninja-build python3 curl ca-certificates binutils%s && rm -rf /var/lib/apt/lists/*\n' "$IMAGE" "$EXTRA" | docker build -q -t "$TOOLS" - >/dev/null
fi
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e COOP_PORTAL_CACHE=/cache \
  -v "$ROOT:/src" -v "$CACHE:/cache" -w /src "$TOOLS" sh -c "sh portal/build.sh $ARGS"
SO="$P/project/bin/libmgba_godot.linux.template_release.$ARCH.so"
NEWEST=$(readelf -W --dyn-syms "$SO" | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1)
echo "built: $SO (needs up to $NEWEST)"
