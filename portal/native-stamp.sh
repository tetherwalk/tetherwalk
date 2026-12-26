#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Keeps an old native library out of a release. portal/project/bin/ is not in git, so a checkout can hold a library built from an
# earlier portal/src: the package builds, starts, and lacks whatever the C++ gained since. build.sh writes the hash of the sources
# next to each library it builds; release.sh refuses a library with no such file or with another hash.
# Usage: sh portal/native-stamp.sh --write linux|windows|android|macos
#        sh portal/native-stamp.sh --check [target]  (no target: the three release platforms)
set -eu
P=$(cd "$(dirname "$0")" && pwd)
BIN=${NATIVE_STAMP_BIN:-$P/project/bin}
# A trailing slash or /. must not hide a symlink from test -L.
while :; do
  case $BIN in
    /) break ;;
    */) BIN=${BIN%/} ;;
    */.) BIN=${BIN%/.} ;;
    *) break ;;
  esac
done

check_paths() {
  if [ -L "$BIN" ] || { [ "$BIN" = "$P/project/bin" ] && [ -L "$P/project" ]; }; then
    echo "native-stamp: refusing symlink in output directory: $BIN" >&2
    exit 1
  fi
  if [ -L "$BIN/$L" ] || [ -L "$BIN/$L.stamp" ] || { [ -e "$BIN/$L.stamp" ] && [ ! -f "$BIN/$L.stamp" ]; }; then
    echo "native-stamp: refusing symlink or invalid stamp destination for $L" >&2
    exit 1
  fi
}

lib() {
  case $1 in
    linux) echo libmgba_godot.linux.template_release.x86_64.so ;;
    windows) echo libmgba_godot.windows.template_release.x86_64.dll ;;
    android) echo libmgba_godot.android.template_release.arm64.so ;;
    macos) echo libmgba_godot.macos.template_release.arm64.dylib ;;
    *) echo "native-stamp: unknown target $1" >&2; exit 2 ;;
  esac
}
if tool=$(command -v sha256sum) && [ -f "$tool" ] && [ -x "$tool" ]; then
  sha() { sha256sum; }
elif tool=$(command -v shasum) && [ -f "$tool" ] && [ -x "$tool" ]; then
  sha() { shasum -a 256; }
else
  echo "native-stamp: missing sha256sum or shasum" >&2
  exit 1
fi

digest() {
  result=$(sha) || { echo "native-stamp: SHA-256 calculation failed" >&2; return 1; }
  hash=${result%% *}
  case $hash in *[!0-9a-f]*) return 1 ;; esac
  [ "${#hash}" -eq 64 ] || return 1
  printf '%s\n' "$hash"
}

# Keep the original sorted "digest  relative-path" records, but don't lose a
# failed find, sort or per-file digest behind the last command of a pipeline.
files=$(cd "$P" && find src CMakeLists.txt build.sh -type f)
files=$(printf '%s\n' "$files" | LC_ALL=C sort)
records=$(while IFS= read -r f; do
  sum=$(digest < "$P/$f") || exit 1
  printf '%s  %s\n' "$sum" "$f"
done <<EOF
$files
EOF
)
SOURCES=$(printf '%s\n' "$records" | digest)
case ${1:-} in
  --write)
    [ "$#" -eq 2 ] || exit 2
    L=$(lib "$2")
    check_paths
    [ -f "$BIN/$L" ] && [ -s "$BIN/$L" ] || { echo "native-stamp: missing or empty library: $L" >&2; exit 1; }
    binary=$(digest < "$BIN/$L")
    tmp=$(mktemp "$BIN/$L.stamp.XXXXXX")
    trap 'rm -f -- "$tmp"' EXIT
    trap 'exit 1' HUP INT TERM
    printf '%s %s\n' "$SOURCES" "$binary" >"$tmp"
    check_paths
    mv -f -- "$tmp" "$BIN/$L.stamp"
    trap - EXIT HUP INT TERM ;;
  --check)
    shift
    case $# in 0) set -- linux windows android ;; 1) ;; *) exit 2 ;; esac
    bad=0
    for t do
      L=$(lib "$t")
      check_paths
      if [ -f "$BIN/$L" ] && [ -s "$BIN/$L" ]; then
        binary=$(digest < "$BIN/$L")
        if stamp=$(cat "$BIN/$L.stamp" 2>/dev/null) && [ "$stamp" = "$SOURCES $binary" ]; then continue; fi
      fi
      case $t in linux) how="sh portal/build-linux-portable.sh" ;; macos) how="sh portal/build.sh" ;; *) how="sh portal/build.sh --$t" ;; esac
      echo "the $t library was not built from this source: run $how" >&2; bad=1
    done
    exit $bad ;;
  *) echo "usage: sh portal/native-stamp.sh --write linux|windows|android|macos | --check [target]" >&2; exit 2 ;;
esac
