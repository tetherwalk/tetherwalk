// SPDX-License-Identifier: GPL-3.0-or-later

// The voice chat's unit checks, run in headless Godot: the jitter buffer (check_voice_jitter.gd), the cipher (check_voice_crypto.gd),
// the Local game's silence (check_voice_local.gd) and the box that says who is talking (check_voice_talk.gd). Needs Godot and the built extension; the end-to-end tests are in voice.test.mjs.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const skip = existsSync(GODOT) && existsSync(join(PROJECT, 'bin')) ? false : 'no Godot or no built extension';

// The limits only stop a hung run: these checks compute minutes of sound, and on a machine shared with other work the same checks
// take several times longer than alone (the echo canceller's were cut at 300 s with every row passing)
const SLOW = 4;
function run(script, prefix, rows, timeout = 120000) {
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
  const scratch = scratchEnv('voiceu');
  try {
    const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', `res://tests/${script}`], { encoding: 'utf8', timeout: timeout * SLOW, windowsHide: true, env: scratch.env });
    const text = `${r.stdout}\n${r.stderr}`;
    assert.notEqual(r.error?.code, 'ETIMEDOUT', `${script} was cut after ${timeout * SLOW / 1000} s\n${text.slice(-1500)}`);
    assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
    const lines = text.split('\n').filter((l) => l.startsWith(`${prefix} `));
    assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
    for (const row of rows) assert.ok(lines.some((l) => l.startsWith(`${prefix} ${row}=PASS`)), `row ${row} passed\n${text.slice(-2500)}`);
    assert.equal(r.status, 0, text.slice(-2500));
    return lines;
  } finally { scratch.cleanup(); }
}

test('jitter buffer: seq ordering, wrap, adaptive target, drop-oldest, FEC and PLC on a gap, late and duplicate packets, accounting under a storm', { skip, timeout: 150000 * SLOW }, () => {
  run('check_voice_jitter.gd', 'VJ', [
    'reordered_packets_play_in_seq_order', 'waits_for_target_before_playing', 'seq_wrap_is_no_gap', 'reorder_across_the_wrap',
    'gap_with_next_packet_uses_fec', 'two_missing_frames_one_plc_one_fec', 'dry_buffer_stops_without_plc', 'backlog_is_bounded',
    'drop_oldest_keeps_the_newest', 'late_packet_is_dropped_and_counted', 'duplicate_is_dropped_and_counted', 'late_arrival_grows_target',
    'talk_pause_does_not_grow_target', 'spurt_start_is_no_lateness', 'spurt_waits_for_the_old_frames', 'empty_pull_with_audio_downstream_keeps_playing', 'packet_before_the_output_ran_out_is_not_late', 'packet_after_the_output_ran_out_is_late', 'target_is_capped', 'target_relaxes_after_a_quiet_spell', 'jump_ahead_is_ignored',
    'storm_keeps_accounting', 'storm_plays_forward_only']);
});

test('cipher: round trip, wrong key, altered ciphertext, tag, header and nonce all rejected', { skip, timeout: 150000 * SLOW }, () => {
  run('check_voice_crypto.gd', 'VX', [
    'shared_key_is_the_same_on_both_sides', 'shared_key_differs_for_a_third_party', 'open_returns_the_plain_text', 'wrong_key_is_rejected',
    'altered_ciphertext_is_rejected', 'altered_tag_is_rejected', 'altered_header_is_rejected', 'wrong_nonce_is_rejected', 'truncated_packet_is_rejected']);
});

test('a Local game never sends a voice message; an online room starts with the chat off', { skip, timeout: 150000 * SLOW }, () => {
  run('check_voice_local.gd', 'VL', [
    'rule_same_computer_never_wants_voice', 'local_join_is_refused', 'local_chat_sent_no_message_at_all', 'online_chat_is_off_when_the_room_opens',
    'online_join_asks_for_a_token', 'online_leave_tells_the_relay']);
});

test('the remote voice is louder than the game at factory settings, limited not clipped; 0 % muted, 200 % never clips, a saved 100 % hears the gain', { skip, timeout: 150000 * SLOW }, () => {
  run('check_voice_loudness.gd', 'VLD', [
    'factory_volume_is_100', 'normal_voice_beats_the_game_rms', 'normal_voice_is_clean', 'normal_speech_peaks_stay_under_the_ceiling',
    'without_the_gain_the_voice_is_quieter_than_the_game', 'the_gain_is_what_the_bar_measures', 'quiet_voice_is_clearly_audible',
    'loud_voice_is_limited_not_clipped', 'loud_voice_keeps_its_tone', 'noise_floor_stays_far_below_the_game', 'silence_stays_silent',
    'zero_percent_stays_muted', 'two_hundred_percent_is_twice_as_loud', 'two_hundred_percent_never_clips', 'fifty_percent_is_half_as_loud',
    'saved_100_percent_hears_the_gain', 'master_volume_untouched', 'no_voice_bus_left_behind']);
});

test('the echo canceller: what the speaker plays (game and partner) is sent at least 20 dB lower, the own voice is kept, nothing playing or headphones leave the microphone untouched', { skip, timeout: 330000 * SLOW }, () => {
  run('check_voice_echo.gd', 'VE', [
    'without_it_the_echo_stays', 'takes_20_db_out_mix_40_ms', 'takes_20_db_out_mix_120_ms', 'takes_20_db_out_mix_250_ms', 'takes_20_db_out_mix_400_ms',
    'takes_20_db_out_game_alone', 'takes_20_db_out_voice_alone', 'takes_20_db_out_loud_speaker', 'takes_20_db_out_rate_48000', 'takes_20_db_out_clocks_100_ppm_apart',
    'takes_20_db_out_delay_jumps_60_ms_up', 'takes_20_db_out_delay_jumps_40_ms_down', 'own_voice_kept_as_loud_as_the_echo', 'own_voice_kept_louder',
    'headphones_leave_the_voice_untouched', 'headphones_never_engage_whatever_the_signal', 'a_silent_speaker_leaves_the_voice_untouched', 'cheap_enough', 'no_acoustic_path_no_echo_no_noise',
    'without_it_the_room_howls', 'with_it_the_room_is_quiet', 'with_it_the_talker_is_still_heard', 'drift_is_a_rare_click_not_a_constant_echo',
    'gaps_are_rare_on_a_40_ms_network', 'the_partner_is_played_once', 'own_microphone_is_not_played', 'reference_follows_the_window_volume',
    'speaker_capture_goes_with_the_chat', 'chain_without_it_sends_the_game_and_the_partner_back', 'chain_takes_20_db_out_of_what_is_sent',
    'chain_keeps_the_own_voice_over_game_and_partner', 'chain_with_headphones_sends_the_voice_as_it_is',
    'ship_chain_takes_20_db_out_of_what_is_sent', 'ship_chain_keeps_the_own_voice_over_game_and_partner', 'ship_chain_loop_is_quiet_at_5', 'ship_chain_loop_is_quiet_at_10', 'ship_chain_loop_is_quiet_at_20'], 300000);
});

test('the leveller: a quiet voice sounds louder than the game at factory settings, a loud one is not clipped, nothing between words is raised, the volumes still scale, 0 % mutes', { skip, timeout: 150000 * SLOW }, () => {
  run('check_voice_level.gd', 'VL', [
    'native_quiet_reaches_the_target', 'native_normal_tone_kept_no_clipping', 'native_loud_tone_kept_no_clipping', 'native_silence_and_hiss_are_not_raised',
    'sent_quiet_voice_reaches_the_target', 'sent_loud_voice_reaches_the_target', 'sent_normal_voice_does_not_pump',
    'between_words_the_room_is_not_raised_quiet_room', 'between_words_the_room_is_not_raised_normal_room',
    'quiet_voice_beats_the_game_at_factory_settings', 'without_the_leveller_the_quiet_voice_is_under_the_game', 'normal_voice_beats_the_game',
    'loud_voice_is_not_clipped', 'loud_at_200_percent_never_clips', 'player_volume_still_scales_50_percent', 'player_volume_still_scales_200_percent', 'zero_percent_still_mutes'], 100000);
});

test('the noise suppressor: at least 12 dB less steady noise sent than captured, own voice within 3 dB, starts and ends of words kept, with and without the gate; 7 ms of delay, a few microseconds per 10 ms', { skip, timeout: 120000 * SLOW }, () => {
  run('check_voice_noise.gd', 'VN', [
    'suppressor_adds_at_most_10_ms', 'suppressor_cost_is_small', 'words_found', 'no_microphone_gaps', 'hiss_is_12_db_down', 'fan_is_12_db_down', 'babble_is_not_made_worse',
    'voice_level_kept_hiss_on', 'voice_level_kept_fan_on', 'voice_level_kept_babble_on', 'voice_level_kept_clean_on',
    'suppressor_keeps_start_and_end_of_loud_words_clean', 'suppressor_keeps_start_and_end_of_quiet_words_clean', 'suppressor_keeps_start_and_end_of_soft_words_clean',
    'suppressor_keeps_start_and_end_of_loud_words_hiss', 'suppressor_keeps_start_and_end_of_quiet_words_hiss', 'suppressor_keeps_start_and_end_of_loud_words_fan',
    'suppressor_keeps_start_and_end_of_quiet_words_fan', 'gate_keeps_start_and_end_of_loud_words_gate_clean', 'gate_keeps_start_and_end_of_quiet_words_gate_clean',
    'gate_keeps_start_and_end_of_soft_words_gate_clean', 'gate_keeps_start_and_end_of_loud_words_gate_quiet_room', 'gate_keeps_start_and_end_of_quiet_words_gate_quiet_room',
    'loud_room_no_longer_opens_the_gate', 'muted_speech_is_not_kept'], 100000);
});

test('who is talking: the box appears only while someone talks or the own microphone is sent, keeps off the touch keys, and the room page of a Local game across two devices lists the other player', { skip, timeout: 200000 * SLOW }, () => {
  run('check_voice_talk.gd', 'VT', [
    'silent_is_not_there', 'talking_shows_the_name', 'nothing_changes_nothing_is_done', 'takes_no_click_and_no_focus', 'silent_again_it_goes',
    'own_microphone_is_said', 'two_talkers_one_line_each', 'it_looks_by_itself', 'switch_off_hides_it', 'switch_on_shows_it_again', 'voice_off_hides_it',
    'room_line_silent', 'room_line_talking', 'no_packet_no_sending', 'a_fresh_packet_is_sending', 'an_old_packet_is_not', 'switch_is_on_by_default',
    'made_with_the_voice_node_360x800', 'inside_safe_frame_360x800', 'off_the_keys_360x800', 'off_the_keys_320x568_cutout', 'off_the_keys_800x360_cutout',
    'local_room_page_has_the_other_player', 'one_computer_room_page_has_no_voice', 'freed_with_the_voice_node'], 150000);
});
