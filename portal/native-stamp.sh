#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Keeps an old native library out of a release. portal/project/bin/ is not in git, so a checkout can hold a library built from an
# earlier portal/src: the package builds, starts, and lacks whatever the C++ gained since. build.sh writes the hash of the sources
# next to each library it builds; release.sh refuses a library with no such file or with another hash.
# Usage: sh portal/native-stamp.sh --write linux|linux-arm64|windows|android|macos     sh portal/native-stamp.sh --check
set -eu
P=$(cd "$(dirname "$0")" && pwd)
BIN=${NATIVE_STAMP_BIN:-$P/project/bin}
lib() {
  case $1 in
    linux) echo libmgba_godot.linux.template_release.x86_64.so ;;
    windows) echo libmgba_godot.windows.template_release.x86_64.dll ;;
    android) echo libmgba_godot.android.template_release.arm64.so ;;
    linux-arm64) echo libmgba_godot.linux.template_release.arm64.so ;; # written by build.sh; --check leaves it out: not released
    macos) echo "libmgba_godot.macos.template_release.$(uname -m).dylib" ;; # the same: not released
    *) echo "native-stamp: unknown target $1" >&2; exit 2 ;;
  esac
}
SOURCES=$(cd "$P" && find src CMakeLists.txt build.sh -type f | LC_ALL=C sort | while IFS= read -r f; do sha256sum "$f"; done | sha256sum | cut -d' ' -f1)
case ${1:-} in
  --write) L=$(lib "${2:-}"); printf '%s %s\n' "$SOURCES" "$(sha256sum "$BIN/$L" | cut -d' ' -f1)" >"$BIN/$L.stamp" ;;
  --check)
    bad=0
    for t in linux windows android; do
      L=$(lib $t)
      if [ ! -f "$BIN/$L" ] || [ "$(cat "$BIN/$L.stamp" 2>/dev/null)" != "$SOURCES $(sha256sum "$BIN/$L" | cut -d' ' -f1)" ]; then
        case $t in linux) how="sh portal/build-linux-portable.sh" ;; *) how="sh portal/build.sh --$t" ;; esac
        echo "the $t library was not built from this source: run $how" >&2; bad=1
      fi
    done
    exit $bad ;;
  *) echo "usage: sh portal/native-stamp.sh --write linux|linux-arm64|windows|android|macos | --check" >&2; exit 2 ;;
esac
