#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Godot for the tests on macOS (harness/lib/platform.mjs findGodot). There Godot builds user:// from HOME and ignores XDG_DATA_HOME, so a
# check that asked for a private folder would write over the player's real saves and settings. This moves HOME into that folder, with
# Godot's data at the path the tests look in on Linux ($XDG_DATA_HOME/godot). exec keeps the pid. Without XDG_DATA_HOME nothing changes.
real=${GODOT:-$(command -v godot)}
if [ -n "${XDG_DATA_HOME:-}" ]; then
  support="$XDG_DATA_HOME/Library/Application Support"
  mkdir -p "$support" "$XDG_DATA_HOME/godot" || exit 1
  [ -e "$support/Godot" ] || ln -s "$XDG_DATA_HOME/godot" "$support/Godot" 2>/dev/null || [ -e "$support/Godot" ] || exit 1
  export HOME="$XDG_DATA_HOME"
fi
exec "$real" "$@"
