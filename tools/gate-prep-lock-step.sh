#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Test helper for tools/gate-prep-lock.test.mjs: runs the lock step of gate-prep.sh around a trivial command.
# Usage: GATE_PREP_LOCK_FILE=<file> sh tools/gate-prep-lock-step.sh
d=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=tools/gate-prep.sh
. "$d/gate-prep.sh"
gp_locked echo STEP-RAN
