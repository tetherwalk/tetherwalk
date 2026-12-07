// SPDX-License-Identifier: GPL-3.0-or-later

// AUD-P: the Android export must hold the VIBRATE permission, or Input.vibrate_handheld (the touch
// pad's haptic option and the vibration alerts) does nothing on the phone. Run by `node --test portal/*.test.mjs`.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const preset = readFileSync(resolve(dirname(fileURLToPath(import.meta.url)), 'project', 'export_presets.cfg'), 'utf8');

test('the Android export asks for the VIBRATE permission', () => {
  assert.match(preset, /^permissions\/vibrate=true$/m);
});
