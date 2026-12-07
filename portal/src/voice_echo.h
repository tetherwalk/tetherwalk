// SPDX-License-Identifier: GPL-3.0-or-later

// The voice chat's echo canceller: what the speaker plays is taken out of what the microphone hears before the
// voice gate and the codec see it. WebRTC's AEC3, one reference channel; this class adds the framing, the two resamplers and the decision
// of when the canceller's output is used at all.
#pragma once
#include <cstdint>
#include <memory>
#include <vector>

namespace webrtc {
class EchoCanceller3;
class AudioBuffer;
class NoiseSuppressor;
class PushSincResampler;
}

class EchoCore {
public:
	static constexpr int RATE = 48000;
	static constexpr int FRAME = RATE / 100; // the canceller works on 10 ms
	static constexpr int LATENCY = 430; // samples the canceller's filter bank holds back: the untouched path waits as long, so switching is seamless
	static constexpr double FOUND_ERLE_DB = 1.0; // the filter must take this much out of the echo (its floor is 0.2 dB) before the canceller is used
	static constexpr int QUIET_FRAMES = 150; // the speaker silent for this long (its echo has died, whatever the device's delay): the microphone goes untouched

	EchoCore();
	~EchoCore();
	bool setup(int input_rate); // false: a rate 10 ms of which is no whole number of samples
	void reset();
	// mono samples at the input rate: the microphone and what the mixer sent to the speaker meanwhile; appends 48 kHz samples to out
	void push(const float *mic, int mic_n, const float *ref, int ref_n, std::vector<float> &out);
	void drop_pending(); // both queues emptied (a capture overflowed): the canceller keeps what it learned

	// The noise suppressor runs on what the canceller leaves, after the echo/untouched choice: level -1 = off,
	// else WebRTC's target 0..3 = 6, 12, 18, 21 dB. Its own cost is timed apart.
	void set_noise_level(int level);
	int noise_level() const { return ns_level; }
	double noise_usec_per_frame() const { return frames ? double(ns_usec) / frames : 0.0; }

	// The leveller, after the suppressor: brings the speech to `target_db` dBFS RMS (a quiet voice up to
	// LV_MAX_DB, a loud one down to LV_MIN_DB). The gain is only learned and only applied while there is speech (and 250 ms after); between words
	// it is 0 dB, so the room's residual noise and echo are never raised. NaN or below -90: off.
	void set_level_target(float target_db);
	float level_target() const { return lv_target; }
	float level_gain_db() const { return lv_gain_db; }

	bool bypass = false; // the checks: the microphone goes untouched
	int delay_ms() const; // the echo's delay as the canceller sees it, 0 until it has found one
	double usec_per_frame() const { return frames ? double(usec) / frames : 0.0; }
	int64_t starved = 0; // 10 ms frames processed with no reference at hand
	bool engaged() const { return wet > 0.0f; }
	int64_t found_frame() const { return found_at; } // the 10 ms frame an echo was first found in, -1: none yet

private:
	void frame(const float *mic, const float *ref, std::vector<float> &out);

	int rate = 0;
	int chunk = 0; // 10 ms at the input rate
	std::unique_ptr<webrtc::EchoCanceller3> aec;
	std::unique_ptr<webrtc::AudioBuffer> render, capture;
	std::unique_ptr<webrtc::PushSincResampler> rs_mic, rs_ref;
	std::unique_ptr<webrtc::NoiseSuppressor> ns;
	std::unique_ptr<webrtc::AudioBuffer> ns_buf;
	// Onset protection: the suppressor takes the first 100 ms of a sound after a quiet spell for noise (a hissed consonant, a soft
	// vowel), so for that long part of the untouched signal, delayed as the suppressor delays, is mixed back in
	static constexpr int NS_LATENCY = 334; // samples the suppressor holds back (measured: voice_echo_bench / check_voice_noise.gd)
	static constexpr float ONSET_DB = 12.0f; // a frame this far over the quietest of the last seconds begins a sound
	static constexpr int ONSET_IDLE = 20; // 10 ms frames below that line before a new sound counts as a beginning
	static constexpr int ONSET_HOLD = 10;
	static constexpr float ONSET_KEEP = 0.85f; // share of the untouched signal during the onset
	std::vector<float> ns_dry; // the last NS_LATENCY samples before the suppressor
	float floor_db = -75.0f;
	int idle_frames = 0, onset_left = 0;
	float keep = 0.0f;
	int ns_level = -1; // off until set: voice_chat.gd sets its own level, the echo checks measure the canceller alone
	int64_t ns_usec = 0;
	static constexpr float LV_MAX_DB = 18.0f; // the most a quiet voice is raised
	static constexpr float LV_MIN_DB = -10.0f; // the most a loud one is lowered
	static constexpr float LV_SPEECH_DB = -54.0f; // a 10 ms frame under this (dBFS RMS) is never speech
	static constexpr float LV_OVER_FLOOR_DB = 10.0f; // ... nor one under the quietest of the last seconds plus this
	static constexpr int LV_HOLD = 25; // 10 ms frames the speech gain stays on after the last speech frame
	static constexpr float LV_UP = 0.2f, LV_DOWN = 0.5f; // dB per 10 ms frame the gain may rise / fall (20 and 50 dB/s)
	static constexpr float LV_PEAK = 0.178f; // no peak over -15 dBFS: after the receiver's +14 dB that is its limiter's ceiling
	float lv_target = -100.0f;
	float lv_gain_db = 0.0f, lv_floor = -90.0f, lv_applied = 1.0f;
	double lv_pow = 0.0;
	int lv_hold = 0, lv_n = 0;
	void level_frame(float *o);
	std::vector<float> mic_q, ref_q;
	std::vector<float> dry; // the last LATENCY microphone samples
	int start_delay = 0;
	int64_t found_at = -1;
	bool found = false; // the canceller has found an echo of the speaker in this microphone: its delay moved and its filter removes something
	bool moved = false; // its delay has left where it starts
	int quiet = 0;
	float wet = 0.0f;
	int64_t usec = 0, frames = 0;
};
