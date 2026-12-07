// SPDX-License-Identifier: GPL-3.0-or-later

// VoiceEcho: the echo canceller the voice chat uses (voice_echo.h says what it does; voice_chat.gd feeds it).
#include "voice_echo.h"

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include "api/audio/echo_canceller3_config.h"
#include "common_audio/resampler/push_sinc_resampler.h"
#include "modules/audio_processing/aec3/echo_canceller3.h"
#include "modules/audio_processing/audio_buffer.h"
#include "modules/audio_processing/ns/noise_suppressor.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>

using namespace godot;

void echo_bench(const Dictionary &in, Dictionary &out); // voice_echo_bench.cpp
std::vector<float> echo_signal(const String &kind, int n, int rate, int seed, double rms);

namespace {

constexpr float SILENT = 3e-4f; // the speaker counts as silent under this RMS (-70 dBFS)

webrtc::EchoCanceller3Config config() {
	webrtc::EchoCanceller3Config c;
	// the linear filter is trusted further than the default does (its measured gain is believed up to 20 and 10, not 4 and 1.5): the same echo is
	// removed and the player's own voice loses less while both talk
	c.erle.max_l = 20.0f;
	c.erle.max_h = 10.0f;
	// 40 ms of filter, not 52, and a faster step: the same or better everywhere measured, and what the longer one left of a game's music (14-20 dB off)
	// went to 22 dB or more, and of two clocks 100 ppm apart from 17 to 23 dB; AEC3's reverb model covers the rest of a room's tail
	c.filter.refined.length_blocks = c.filter.coarse.length_blocks = 10;
	c.filter.refined_initial.length_blocks = c.filter.coarse_initial.length_blocks = 9;
	c.filter.refined.error_floor = 0.01f;
	// off: on a game's music, which repeats itself, it moved a delay that was right
	c.delay.detect_pre_echo = false;
	return c;
}

} // namespace

EchoCore::EchoCore() {}
EchoCore::~EchoCore() {}

bool EchoCore::setup(int input_rate) {
	if (input_rate < 8000 || input_rate > 192000 || input_rate % 100 != 0) {
		return false;
	}
	rate = input_rate;
	chunk = rate / 100;
	reset();
	return true;
}

void EchoCore::reset() {
	aec = std::make_unique<webrtc::EchoCanceller3>(config(), std::nullopt, RATE, 1, 1);
	render = std::make_unique<webrtc::AudioBuffer>(RATE, 1, RATE, 1, RATE, 1);
	capture = std::make_unique<webrtc::AudioBuffer>(RATE, 1, RATE, 1, RATE, 1);
	if (rate != RATE) {
		rs_mic = std::make_unique<webrtc::PushSincResampler>(chunk, FRAME);
		rs_ref = std::make_unique<webrtc::PushSincResampler>(chunk, FRAME);
	} else {
		rs_mic.reset();
		rs_ref.reset();
	}
	set_noise_level(ns_level);
	ns_dry.assign(NS_LATENCY, 0.0f);
	floor_db = -75.0f;
	idle_frames = ONSET_IDLE;
	onset_left = 0;
	keep = 0.0f;
	lv_gain_db = 0.0f;
	lv_floor = -90.0f;
	lv_applied = 1.0f;
	lv_pow = 0.0;
	lv_hold = lv_n = 0;
	dry.assign(LATENCY, 0.0f);
	found = false;
	moved = false;
	found_at = -1;
	quiet = QUIET_FRAMES;
	wet = 0.0f;
	usec = ns_usec = frames = starved = 0;
	drop_pending();
}

void EchoCore::set_noise_level(int level) {
	ns_level = std::clamp(level, -1, 3);
	if (ns_level < 0) {
		ns.reset();
		ns_buf.reset();
		return;
	}
	webrtc::NsConfig c;
	c.target_level = ns_level == 0 ? webrtc::NsConfig::SuppressionLevel::k6dB : ns_level == 1 ? webrtc::NsConfig::SuppressionLevel::k12dB : ns_level == 2 ? webrtc::NsConfig::SuppressionLevel::k18dB : webrtc::NsConfig::SuppressionLevel::k21dB;
	ns = std::make_unique<webrtc::NoiseSuppressor>(c, RATE, 1);
	ns_buf = std::make_unique<webrtc::AudioBuffer>(RATE, 1, RATE, 1, RATE, 1);
}

void EchoCore::set_level_target(float target_db) {
	lv_target = std::isfinite(target_db) && target_db > -90.0f ? std::clamp(target_db, -60.0f, -6.0f) : -100.0f;
}

void EchoCore::level_frame(float *o) {
	double e = 0.0;
	float peak = 1e-6f;
	for (int i = 0; i < FRAME; i++) {
		e += double(o[i]) * o[i];
		peak = std::max(peak, std::fabs(o[i]));
	}
	e /= FRAME;
	const float edb = float(10.0 * std::log10(e + 1e-12));
	lv_floor = std::max(-90.0f, edb < lv_floor ? edb : lv_floor + 0.02f);
	if (edb > std::max(lv_floor + LV_OVER_FLOOR_DB, LV_SPEECH_DB)) {
		lv_hold = LV_HOLD;
		// the speech level: a running mean of the power of the speech frames (a plain mean for the first second, then about 1 s)
		lv_n++;
		lv_pow += (e - lv_pow) * std::max(0.01, 1.0 / lv_n);
		const float want = std::clamp(lv_target - float(10.0 * std::log10(lv_pow + 1e-12)), LV_MIN_DB, LV_MAX_DB);
		lv_gain_db += std::clamp(want - lv_gain_db, -LV_DOWN, LV_UP);
	} else if (lv_hold > 0) {
		lv_hold--;
	}
	// between words the gain is 0 dB (never above it): the noise and the echo that are left are not raised
	float g_db = lv_hold > 0 ? lv_gain_db : std::min(0.0f, lv_gain_db);
	g_db = std::min(g_db, 20.0f * std::log10(LV_PEAK / peak));
	const float g = std::pow(10.0f, g_db / 20.0f);
	const int ramp = g < lv_applied ? 96 : FRAME; // down in 2 ms (a loud onset), up in 10 ms
	for (int i = 0; i < FRAME; i++) {
		const float k = i < ramp ? lv_applied + (g - lv_applied) * float(i + 1) / ramp : g;
		o[i] = std::clamp(o[i] * k, -0.98f, 0.98f);
	}
	lv_applied = g;
}

void EchoCore::drop_pending() {
	mic_q.clear();
	ref_q.clear();
}

int EchoCore::delay_ms() const {
	return found ? aec->GetMetrics().delay_ms : 0;
}

void EchoCore::push(const float *mic, int mic_n, const float *ref, int ref_n, std::vector<float> &out) {
	if (!aec) {
		return;
	}
	mic_q.insert(mic_q.end(), mic, mic + mic_n);
	ref_q.insert(ref_q.end(), ref, ref + ref_n);
	size_t at = 0, rat = 0;
	std::vector<float> none;
	while (int(mic_q.size() - at) >= chunk) {
		const float *r = ref_q.data() + rat;
		if (int(ref_q.size() - rat) >= chunk) {
			rat += chunk;
		} else if (int(mic_q.size() - at) > rate / 5) {
			// the reference stopped coming: the microphone does not wait for it
			none.assign(chunk, 0.0f);
			r = none.data();
			starved++;
		} else {
			break;
		}
		frame(mic_q.data() + at, r, out);
		at += chunk;
	}
	mic_q.erase(mic_q.begin(), mic_q.begin() + at);
	ref_q.erase(ref_q.begin(), ref_q.begin() + rat);
	if (int(ref_q.size()) > rate / 2) { // the microphone stopped coming: the oldest reference is of no use any more
		ref_q.erase(ref_q.begin(), ref_q.end() - chunk);
	}
}

void EchoCore::frame(const float *mic, const float *ref, std::vector<float> &out) {
	const auto t0 = std::chrono::steady_clock::now();
	float m[FRAME], r[FRAME], o[FRAME];
	if (rs_mic) {
		rs_mic->Resample(mic, chunk, m, FRAME);
		rs_ref->Resample(ref, chunk, r, FRAME);
	} else {
		std::memcpy(m, mic, sizeof(m));
		std::memcpy(r, ref, sizeof(r));
	}
	double e = 0.0;
	for (int i = 0; i < FRAME; i++) {
		e += double(r[i]) * r[i];
	}
	quiet = std::sqrt(e / FRAME) < SILENT ? std::min(quiet + 1, QUIET_FRAMES) : 0;

	const webrtc::StreamConfig mono(RATE, 1);
	const float *in = r;
	render->CopyFrom(&in, mono);
	render->SplitIntoFrequencyBands();
	aec->AnalyzeRender(render.get());
	in = m;
	capture->CopyFrom(&in, mono);
	aec->AnalyzeCapture(capture.get());
	capture->SplitIntoFrequencyBands();
	aec->ProcessCapture(capture.get(), false);
	capture->MergeFrequencyBands();
	float *to = o;
	capture->CopyTo(mono, &to);

	// Until an echo has been found the canceller can only guess, and its guess would cut the voice of a player with headphones: the microphone
	// goes untouched. It is found 2-4 s after the speaker is first heard (the delay moves in under half a second, the filter takes a little longer).
	const auto metrics = aec->GetMetrics();
	const int delay = metrics.delay_ms;
	if (frames == 0) {
		start_delay = delay; // where the canceller starts from, before it has estimated anything
	}
	// A moved delay alone is not an echo: with headphones the estimator settles on a chance match between the microphone and the speaker's signal
	// after 3-30 s (7 of 12 runs of 40 s), and the filter then removes nothing (ERLE stays at its floor, 0.2 dB). A real echo takes the filter above
	// 1 dB within 2.3-3.7 s of being heard. Only both together count.
	moved = moved || delay != start_delay;
	found = found || (moved && metrics.echo_return_loss_enhancement >= FOUND_ERLE_DB);
	if (found && found_at < 0) {
		found_at = frames;
	}
	const float want = found && quiet < QUIET_FRAMES && !bypass ? 1.0f : 0.0f;
	const float step = (want - wet) / FRAME;
	for (int i = 0; i < FRAME; i++) {
		const float d = i < LATENCY ? dry[i] : m[i - LATENCY];
		const float w = wet + step * (i + 1);
		o[i] = d + (o[i] - d) * w;
	}
	if (ns) {
		const auto n0 = std::chrono::steady_clock::now();
		float pre[FRAME];
		std::memcpy(pre, o, sizeof(pre));
		// where the sound begins (energy over the quietest of the last seconds), for the onset protection
		double en = 0.0;
		for (int i = 0; i < FRAME; i++) {
			en += double(pre[i]) * pre[i];
		}
		const float edb = float(10.0 * std::log10(en / FRAME + 1e-12));
		floor_db = std::max(-75.0f, edb < floor_db ? edb : floor_db + 0.1f);
		if (edb > floor_db + ONSET_DB) {
			if (idle_frames >= ONSET_IDLE) {
				onset_left = ONSET_HOLD;
			}
			idle_frames = 0;
		} else {
			idle_frames++;
		}
		const float want_keep = onset_left > 0 ? ONSET_KEEP : 0.0f;
		onset_left = std::max(0, onset_left - 1);
		const float *p = o;
		ns_buf->CopyFrom(&p, mono);
		ns_buf->SplitIntoFrequencyBands();
		ns->Analyze(*ns_buf);
		ns->Process(ns_buf.get());
		ns_buf->MergeFrequencyBands();
		float *q = o;
		ns_buf->CopyTo(mono, &q);
		const float kstep = (want_keep - keep) / FRAME;
		for (int i = 0; i < FRAME; i++) {
			const float d = i < NS_LATENCY ? ns_dry[i] : pre[i - NS_LATENCY];
			o[i] += (keep + kstep * (i + 1)) * (d - o[i]);
		}
		keep = want_keep;
		std::memcpy(ns_dry.data(), pre + FRAME - NS_LATENCY, sizeof(float) * NS_LATENCY);
		ns_usec += std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - n0).count();
	}
	if (lv_target > -90.0f) {
		level_frame(o);
	}
	out.insert(out.end(), o, o + FRAME);
	wet = want;
	std::memcpy(dry.data(), m + FRAME - LATENCY, sizeof(float) * LATENCY);
	frames++;
	usec += std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - t0).count();
}

class VoiceEcho : public RefCounted {
	GDCLASS(VoiceEcho, RefCounted)

	EchoCore core;
	std::vector<float> mic_mono, ref_mono, out;

	// as the audio driver gets it: each channel cut at full scale after the volume
	static void to_mono(const PackedVector2Array &f, float gain, std::vector<float> &to) {
		const int n = int(f.size());
		const Vector2 *p = f.ptr();
		to.resize(n);
		for (int i = 0; i < n; i++) {
			to[i] = 0.5f * (std::clamp(gain * float(p[i].x), -1.0f, 1.0f) + std::clamp(gain * float(p[i].y), -1.0f, 1.0f));
		}
	}

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("setup", "input_rate"), &VoiceEcho::setup);
		ClassDB::bind_method(D_METHOD("process", "mic", "speaker", "speaker_gain"), &VoiceEcho::process, DEFVAL(1.0));
		ClassDB::bind_method(D_METHOD("drop_pending"), &VoiceEcho::drop_pending);
		ClassDB::bind_method(D_METHOD("set_bypass", "on"), &VoiceEcho::set_bypass);
		ClassDB::bind_method(D_METHOD("set_noise_level", "level"), &VoiceEcho::set_noise_level);
		ClassDB::bind_method(D_METHOD("set_level_target", "db"), &VoiceEcho::set_level_target);
		ClassDB::bind_method(D_METHOD("get_level_gain_db"), &VoiceEcho::get_level_gain_db);
		ClassDB::bind_method(D_METHOD("get_noise_usec_per_frame"), &VoiceEcho::get_noise_usec_per_frame);
		ClassDB::bind_method(D_METHOD("get_delay_ms"), &VoiceEcho::get_delay_ms);
		ClassDB::bind_method(D_METHOD("is_engaged"), &VoiceEcho::is_engaged);
		ClassDB::bind_method(D_METHOD("get_usec_per_frame"), &VoiceEcho::get_usec_per_frame);
		ClassDB::bind_method(D_METHOD("get_starved"), &VoiceEcho::get_starved);
		ClassDB::bind_static_method("VoiceEcho", D_METHOD("bench", "options"), &VoiceEcho::bench);
		ClassDB::bind_static_method("VoiceEcho", D_METHOD("bench_signal", "kind", "samples", "rate", "seed", "rms"), &VoiceEcho::bench_signal);
	}

public:
	// 0 = ready; -100 = a rate the canceller has no framing for
	int setup(int input_rate) { return core.setup(input_rate) ? 0 : -100; }

	// What AudioEffectCapture.get_buffer() returned for the microphone and for the speaker (the Master bus) over the same stretch, and the volume
	// Master applies after its capture; the answer is 48 kHz mono, in whole 10 ms frames (what is left waits for the next call)
	PackedFloat32Array process(const PackedVector2Array &mic, const PackedVector2Array &speaker, double speaker_gain) {
		to_mono(mic, 1.0f, mic_mono);
		to_mono(speaker, float(speaker_gain), ref_mono);
		out.clear();
		core.push(mic_mono.data(), int(mic_mono.size()), ref_mono.data(), int(ref_mono.size()), out);
		PackedFloat32Array a;
		a.resize(int64_t(out.size()));
		if (!out.empty()) {
			std::memcpy(a.ptrw(), out.data(), sizeof(float) * out.size());
		}
		return a;
	}

	void drop_pending() { core.drop_pending(); }
	void set_noise_level(int level) { core.set_noise_level(level); }
	void set_level_target(double db) { core.set_level_target(float(db)); }
	double get_level_gain_db() const { return core.level_gain_db(); }
	double get_noise_usec_per_frame() const { return core.noise_usec_per_frame(); }
	void set_bypass(bool on) { core.bypass = on; }
	int get_delay_ms() const { return core.delay_ms(); }
	bool is_engaged() const { return core.engaged(); }
	double get_usec_per_frame() const { return core.usec_per_frame(); }
	int64_t get_starved() const { return core.starved; }

	// The canceller measured without Godot's audio, on signals made here: voice_echo_bench.cpp
	static Dictionary bench(const Dictionary &options) {
		Dictionary d;
		echo_bench(options, d);
		return d;
	}

	// "game", "voice" or "noise", as the bench makes them (the checks play it through Godot's audio)
	static PackedFloat32Array bench_signal(const String &kind, int samples, int rate, int seed, double rms) {
		const std::vector<float> x = echo_signal(kind, std::clamp(samples, 0, 60 * 192000), std::max(rate, 8000), seed, rms);
		PackedFloat32Array a;
		a.resize(int64_t(x.size()));
		if (!x.empty()) {
			std::memcpy(a.ptrw(), x.data(), sizeof(float) * x.size());
		}
		return a;
	}
};

void register_voice_echo_classes() {
	GDREGISTER_CLASS(VoiceEcho);
}
