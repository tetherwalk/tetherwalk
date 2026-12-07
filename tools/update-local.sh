#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Publishes a build into the local update manifest, or serves it. See tools/update-local.mjs for the arguments.
exec node "$(dirname "$0")/update-local.mjs" "$@"
