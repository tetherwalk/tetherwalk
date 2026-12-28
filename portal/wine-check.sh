#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# The Windows package, built from this tree and started under Wine: to be run on each batch of changes, on a Linux host.
# It builds the Windows extension (cached), exports portal/dist/Tetherwalk/ and runs portal/start-check.sh on it: no script errors,
# the lobby is reached, the emulator extension and the lua client load. Wine is not Windows: it does not replace a run on a real one
# (drivers, antivirus, firewall, controllers and sound are not looked at).
# Usage: sh portal/wine-check.sh [--no-build]    --no-build: the extension in portal/project/bin is current
# exit 0 = it starts, 1 = it does not or a step failed, 2 = no wine64
set -eu
P="$(cd "$(dirname "$0")" && pwd)"
command -v wine64 >/dev/null 2>&1 || { echo "wine-check: wine64 not found" >&2; exit 2; }
[ "${1:-}" = --no-build ] || sh "$P/build.sh" --windows
sh "$P/export.sh"
sh "$P/start-check.sh" "$P/dist/Tetherwalk"
