// SPDX-License-Identifier: GPL-3.0-or-later

// Shared by the gate-prep tests: marks a fixture tree's extension as the one gate-prep built there from its current native sources,
// the way gate-prep itself records it after a build (gp_ext_stamp in tools/gate-prep.sh), so a test about the import is not also a build.
import { spawnSync } from 'node:child_process';

const SO = 'portal/project/bin/libmgba_godot.linux.template_release.x86_64.so';

export function stampBuilt(gatePrepCopy, root) {
  const r = spawnSync('sh', ['-c', '. "$1"; gp_root=$2; gp_so="$2/$3"; mkdir -p "$2/.local" && gp_ext_stamp > "$2/.local/gate-prep-extension.stamp"',
    'sh', gatePrepCopy, root, SO], { encoding: 'utf8' });
  if (r.status !== 0) throw new Error(`could not stamp the fixture's extension: ${r.stdout}${r.stderr}`);
}
