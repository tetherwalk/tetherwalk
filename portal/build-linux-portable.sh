#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Builds the Linux extension (libmgba_godot.linux.template_release.x86_64.so) against an OLD glibc, so the package runs on any
# 64-bit desktop distribution from Debian 11 / Ubuntu 20.04 (glibc 2.31) on. A build made directly on a new host links its
# newest symbols (a current build machine gave GLIBC_2.43 for acosf and friends) and fails to load anywhere older.
# It runs `sh portal/build.sh --linux` inside a throwaway container of an old Ubuntu, as the current user, with the sources
# mounted at /src (a path without spaces) and its own cache directory, so the normal build tree is left alone.
# Usage: sh portal/build-linux-portable.sh [--clean]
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
ARGS=--linux
[ "${1:-}" != "--clean" ] || ARGS="--linux --clean"
# the image gets its tools once and keeps them in a local image named after the base, so a later run needs no network for apt
TOOLS=tetherwalk-linux-build-$(printf %s "$IMAGE" | tr ':/' '--')
if ! docker image inspect "$TOOLS" >/dev/null 2>&1; then
  printf 'FROM %s\nRUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends build-essential cmake ninja-build python3 curl ca-certificates binutils && rm -rf /var/lib/apt/lists/*\n' "$IMAGE" | docker build -q -t "$TOOLS" - >/dev/null
fi
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e COOP_PORTAL_CACHE=/cache \
  -v "$ROOT:/src" -v "$CACHE:/cache" -w /src "$TOOLS" sh -c "sh portal/build.sh $ARGS"
SO="$P/project/bin/libmgba_godot.linux.template_release.x86_64.so"
NEWEST=$(objdump -T "$SO" | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1)
echo "built: $SO (needs up to $NEWEST)"
