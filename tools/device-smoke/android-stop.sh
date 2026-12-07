#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Stops the headless emulator the device-smoke scripts started.
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/android-common.sh"
emu_stop
