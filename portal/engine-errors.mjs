// SPDX-License-Identifier: GPL-3.0-or-later

// The engine's own error lines ("ERROR:", "SCRIPT ERROR:", "WARNING:") in the output of a Godot check. A check passes on its
// "name=ok" lines alone, so a real defect the engine reports (a child that was never added, a request never sent) went unseen.
// check.mjs fails on any such line that is not listed here. Each entry: the check that may print it, the line, and why.

const ENGINE_LINE = /^(SCRIPT ERROR|USER SCRIPT ERROR|USER ERROR|USER WARNING|ERROR|WARNING):/;

export const EXPECTED = [
  // harmless: a check script quits with its nodes still alive (the app itself, launched and closed, prints none of these)
  { check: /./, line: /(ObjectDB instances? (was|were)|RIDs? of type .+ (was|were)|RID allocations of type .+ were) leaked|resources still in use at exit/, why: 'exit of a check script' },
  // the checks below feed broken input on purpose and test that it is refused
  { check: /check_ui_add_game/, line: /Condition "err != 1" is true\. Returning: -1/, why: 'a zip with a changed byte (the "flipped" case), unpacked to see that it is refused' },
  { check: /check_ui_core/, line: /Could not create directory: 'user:\/\/check_ui_roms\/[0-9a-f]+\.gba\/saves'/, why: 'saves folder placed inside a file' },
  { check: /check_ui_add_game/, line: /Condition "err != 1" is true/, why: 'a zip damaged on purpose: its CRC-32 does not match' },
  { check: /check_ui_extras_achievements/, line: /Parse JSON failed/, why: 'damaged achievements file' },
  { check: /check_ui_notices_report/, line: /ConfigFile parse error at .*check_ui_notices_report/, why: 'damaged settings file' },
  { check: /check_ui_settings/, line: /Cannot erase nonexistent section "settings_ui"/, why: 'the check clears a section it may not have written' },
  { check: /check_ui_settings/, line: /CryptoCore::b64_decode|Decompression failed|incorrect header check/, why: 'damaged profile codes' },
];

// The unexpected engine lines of one run's output; `check` is the run's arguments (they name the script).
export function unexpected(check, output) {
  return String(output).split('\n').filter((l) => ENGINE_LINE.test(l) && !EXPECTED.some((e) => e.check.test(check) && e.line.test(l)));
}
