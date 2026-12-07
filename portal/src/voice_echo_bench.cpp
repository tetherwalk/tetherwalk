// SPDX-License-Identifier: GPL-3.0-or-later

// VoiceEcho.bench(): the echo canceller measured on signals made here, with no Godot audio: a game-like tune and two voices, a speaker that
// clips softly, a room, a device delay, two clocks that drift apart. portal/project/tests/check_voice_echo.gd asserts on what it returns.
#include "voice_echo.h"

#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/variant.hpp>

#include <algorithm>
#include <cmath>
#include <random>
#include <string>

using namespace godot;

namespace {

using Sig = std::vector<float>;
constexpr double PI = 3.14159265358979323846;

double rms(const Sig &x, int a, int b) {
	double e = 0.0;
	for (int i = a; i < b; i++) {
		e += double(x[i]) * x[i];
	}
	return std::sqrt(e / std::max(1, b - a));
}

double db(double x) {
	return 20.0 * std::log10(x + 1e-9);
}

void level(Sig &x, double to) {
	const double k = to / std::max(1e-9, rms(x, 0, int(x.size())));
	for (float &v : x) {
		v = float(v * k);
	}
}

// Voice-like: syllables of 120-300 ms with moving formants and a gliding pitch, hissed consonants, pauses
Sig voice(int n, int rate, double pitch, int seed) {
	std::mt19937 g(seed);
	auto u = [&]() { return double(g()) / 4294967296.0; };
	Sig x(n, 0.0f);
	double ph = 0.0, prev = 0.0;
	double f[3] = { 500, 1400, 2500 };
	int i = 0;
	while (i < n) {
		const int len = int(rate * (0.12 + 0.18 * u()));
		const bool pause = u() < 0.2, hiss = u() < 0.25;
		const double p0 = pitch * (0.8 + 0.4 * u()), p1 = pitch * (0.8 + 0.4 * u()), amp = 0.35 + 0.65 * u();
		const double to[3] = { 280 + 550 * u(), 850 + 1400 * u(), 2300 + 600 * u() };
		double a[64] = {}; // zeroed: the harmonics a pitch glide adds between two refreshes (every 128 samples) read what the stack held before
		for (int j = 0; j < len && i < n; j++, i++) {
			const double t = double(j) / len;
			const double f0 = p0 + (p1 - p0) * t + 3.0 * std::sin(2 * PI * 5.5 * i / rate);
			const int harmonics = std::min(63, int(6000 / f0));
			if (j % 128 == 0) {
				for (double &q : f) {
					q += 0.06 * (to[&q - f] - q);
				}
				for (int k = 1; k <= harmonics; k++) {
					const double h = k * f0;
					a[k] = (0.02 + std::exp(-0.5 * std::pow((h - f[0]) / 90, 2)) + 0.6 * std::exp(-0.5 * std::pow((h - f[1]) / 130, 2)) +
								   0.35 * std::exp(-0.5 * std::pow((h - f[2]) / 200, 2))) /
							std::sqrt(double(k));
				}
			}
			ph += 2 * PI * f0 / rate;
			if (pause) {
				continue;
			}
			double s = 0.0;
			if (hiss) {
				const double z = u() + u() - 1.0;
				s = 0.8 * (z - prev);
				prev = z;
			} else {
				for (int k = 1; k <= harmonics; k++) {
					s += a[k] * std::sin(k * ph);
				}
			}
			x[i] = float(amp * std::sqrt(std::sin(PI * t)) * s);
		}
		ph = std::fmod(ph, 2 * PI);
	}
	return x;
}

// Handheld-like music: two pulse voices, a triangle bass, a noise drum
Sig game(int n, int rate, int seed) {
	static const int scale[8] = { 0, 2, 4, 5, 7, 9, 11, 12 };
	std::mt19937 g(seed);
	Sig x(n);
	const int step = int(rate * 0.14);
	double p[3] = { 0, 0, 0 }, f[3] = { 440, 330, 110 };
	float lp = 0.0f;
	for (int i = 0; i < n; i++) {
		const int in = i % step, beat = i / step;
		if (in == 0) {
			f[0] = 440 * std::pow(2.0, scale[g() % 8] / 12.0);
			f[1] = 330 * std::pow(2.0, scale[g() % 8] / 12.0);
			if (beat % 4 == 0) {
				f[2] = 110 * std::pow(2.0, scale[g() % 8] / 12.0);
			}
		}
		for (int k = 0; k < 3; k++) {
			p[k] = std::fmod(p[k] + f[k] / rate, 1.0);
		}
		const double e = std::exp(-in / (rate * 0.12));
		double s = 0.3 * e * (p[0] < 0.25 ? 1 : -1) + 0.25 * e * (p[1] < 0.5 ? 1 : -1) + 0.35 * (std::fabs(p[2] * 4 - 2) - 1);
		if (beat % 2 == 0) {
			s += 0.4 * (double(g()) / 2147483648.0 - 1.0) * std::exp(-in / (rate * 0.02));
		}
		lp += 0.6f * (float(s) - lp);
		x[i] = lp;
	}
	return x;
}

float small_speaker(float v) { // soft clipping and an even harmonic
	return float(std::tanh(2.2 * v) / 2.2 + 0.06 * v * v);
}

// Early reflections and a tail that dies by 60 dB in 300 ms; the energy of the whole is gain squared
std::vector<std::pair<int, float>> reflections(int rate, double gain) {
	std::mt19937 g(5);
	std::vector<std::pair<int, float>> taps = { { 0, 1.0f }, { 34, 0.5f }, { 83, -0.4f }, { 194, 0.3f } };
	for (int i = 220; i < rate / 4; i += 13) {
		taps.push_back({ i, float(0.12 * (double(g()) / 2147483648.0 - 1.0) * std::exp(-6.9 * i / (rate * 0.3))) });
	}
	double e = 0.0;
	for (const auto &t : taps) {
		e += double(t.second) * t.second;
	}
	for (auto &t : taps) {
		t.second = float(t.second * gain / std::sqrt(e));
	}
	return taps;
}

// The speaker signal as the microphone hears it
Sig room(const Sig &x, int rate, double delay_ms, double gain, double drift_ppm, double jump_ms, bool nonlinear) {
	const int n = int(x.size());
	Sig s = x;
	if (nonlinear) {
		for (float &v : s) {
			v = small_speaker(v);
		}
	}
	const auto taps = reflections(rate, gain);
	Sig y(n, 0.0f);
	for (const auto &t : taps) {
		const float c = t.second;
		for (int i = t.first; i < n; i++) {
			y[i] += c * s[i - t.first];
		}
	}
	Sig o(n, 0.0f);
	for (int i = 0; i < n; i++) {
		const double d = (delay_ms + (i > n / 2 ? jump_ms : 0.0)) * rate / 1000.0;
		const double q = i * (1.0 + drift_ppm * 1e-6) - d;
		const int a = int(q);
		if (q > 0 && a + 1 < n) {
			o[i] = y[a] + (y[a + 1] - y[a]) * float(q - a);
		}
	}
	return o;
}

struct Run {
	Sig out;
	int delay = 0;
	double usec = 0.0;
	bool engaged = false;
	int64_t found = -1;
};

// Through a fresh canceller in unequal chunks, as the captures hand it
Run through(const Sig &mic, const Sig &ref, int rate, bool bypass) {
	Run r;
	EchoCore core;
	core.setup(rate);
	core.bypass = bypass;
	const int n = int(mic.size());
	static const int sizes[4] = { 735, 1024, 512, 4096 };
	for (int at = 0, k = 0; at < n; k++) {
		const int c = std::min(sizes[k % 4], n - at);
		core.push(mic.data() + at, c, ref.data() + at, c, r.out);
		at += c;
	}
	r.delay = core.delay_ms();
	r.usec = core.usec_per_frame();
	r.engaged = core.engaged();
	r.found = core.found_frame();
	return r;
}

// The energy that would leave the phone: the voice gate (dBFS of a 20 ms frame, 300 ms hangover) as voice_chat.gd runs it
double sent_rms(const Sig &x, int from, int to, double gate_db) {
	double e = 0.0;
	int hold = 0;
	for (int i = 0; i + 960 <= to; i += 960) {
		const double l = rms(x, i, i + 960);
		hold = db(l) >= gate_db ? 15 : hold - 1;
		if (i >= from && hold > 0) {
			e += l * l * 960;
		}
	}
	return std::sqrt(e / std::max(1, to - from));
}

double correlation(const Sig &x, const Sig &y, int a, int b, int &lag, double &gain) {
	double best = -2.0;
	for (int d = -96; d <= 96; d++) {
		double s = 0, xx = 0, yy = 0;
		for (int i = a; i < b; i += 3) {
			s += double(x[i]) * y[i + d];
			xx += double(x[i]) * x[i];
			yy += double(y[i + d]) * y[i + d];
		}
		const double c = s / std::sqrt(xx * yy + 1e-20);
		if (c > best) {
			best = c;
			lag = d;
			gain = s / (xx + 1e-20);
		}
	}
	return best;
}

double envelope(const Sig &x, const Sig &y, int a, int b) {
	std::vector<double> p, q;
	for (int i = a; i + 480 <= b; i += 480) {
		p.push_back(rms(x, i, i + 480));
		q.push_back(rms(y, i, i + 480));
	}
	double mp = 0, mq = 0, s = 0, pp = 0, qq = 0;
	for (size_t i = 0; i < p.size(); i++) {
		mp += p[i] / p.size();
		mq += q[i] / p.size();
	}
	for (size_t i = 0; i < p.size(); i++) {
		s += (p[i] - mp) * (q[i] - mq);
		pp += (p[i] - mp) * (p[i] - mp);
		qq += (q[i] - mq) * (q[i] - mq);
	}
	return s / std::sqrt(pp * qq + 1e-20);
}

double num(const Dictionary &d, const char *k, double def) {
	return d.has(k) ? double(d[k]) : def;
}

// One end of a call: its speaker (game and the partner, boosted and limited as the voice mix bus does), its room, its canceller, its voice gate
struct Phone {
	EchoCore core;
	Sig tune, own, heard, out, sent; // heard: what its speaker played, after the speaker; sent: what left it
	int hold = 0;
	int64_t open = 0;

	void block(int at, const Sig &from, int net, const std::vector<std::pair<int, float>> &taps, int delay, std::mt19937 &g, double gate_db) {
		constexpr int F = EchoCore::FRAME;
		std::normal_distribution<float> hiss(0.0f, 0.0005f);
		float spk[F], mic[F];
		for (int i = 0; i < F; i++) {
			const int q = at + i - net;
			const float v = q >= 0 && q < int(from.size()) ? from[q] : 0.0f;
			spk[i] = std::clamp(tune[at + i] + std::clamp(v * 5.0119f, -0.891f, 0.891f), -1.0f, 1.0f); // +14 dB, ceiling -1 dBFS
			heard.push_back(small_speaker(spk[i]));
		}
		for (int i = 0; i < F; i++) {
			mic[i] = own[at + i] + hiss(g);
		}
		for (const auto &t : taps) {
			for (int i = std::max(0, t.first + delay - at); i < F; i++) {
				mic[i] += t.second * heard[at + i - delay - t.first];
			}
		}
		core.push(mic, F, spk, F, out);
		while (sent.size() + 960 <= out.size()) {
			hold = db(rms(out, int(sent.size()), int(sent.size()) + 960)) >= gate_db ? 15 : hold - 1;
			open += hold > 0;
			for (int i = 0; i < 960; i++) {
				sent.push_back(hold > 0 ? out[sent.size()] : 0.0f);
			}
		}
	}
};

} // namespace

std::vector<float> echo_signal(const String &kind, int n, int rate, int seed, double to) {
	Sig x;
	if (kind == "game") {
		x = game(n, rate, seed);
	} else if (kind == "voice") {
		x = voice(n, rate, 120 + 10 * (seed % 8), seed);
	} else {
		std::mt19937 g(seed);
		std::normal_distribution<float> d(0.0f, 1.0f);
		x.resize(n);
		for (float &v : x) {
			v = d(g);
		}
	}
	level(x, to);
	return x;
}

// Two phones in different rooms, both on their loudspeaker, each running the voice gate and the +14 dB of the voice mix: one player talks from 4 to
// 9 s, then nobody does. in: noise_level, level_db (the leveller's target, off by default), gain (the echo path of both), delay_ms, net_ms, talk_rms, game_rms, bypass, gate_db.
// out: back_db (what the silent player's phone sends while the other talks: the talker hears it as an echo), quiet_db (what both send from 12 s to
// the end, when nobody talks), talk_db and talk_env (the talker's voice as it was sent against as it was spoken: level, and envelope correlation),
// quiet_open (share of the frames with nobody talking the gate let through)
void echo_duplex(const Dictionary &in, Dictionary &out) {
	constexpr int R = EchoCore::RATE, F = EchoCore::FRAME;
	const int n = 20 * R;
	const auto taps = reflections(R, num(in, "gain", 0.2));
	const int delay = int(num(in, "delay_ms", 120) * R / 1000), net = int(num(in, "net_ms", 150) * R / 1000);
	const double gate = num(in, "gate_db", -45.0), game_rms = num(in, "game_rms", 0.07);
	Phone p[2];
	std::mt19937 g(11);
	for (int k = 0; k < 2; k++) {
		p[k].core.setup(R);
		p[k].core.bypass = num(in, "bypass", 0) != 0.0;
		p[k].core.set_noise_level(int(num(in, "noise_level", -1)));
		p[k].core.set_level_target(float(num(in, "level_db", -100)));
		p[k].tune = game(n, R, 1 + k);
		level(p[k].tune, game_rms);
		p[k].own.assign(n, 0.0f);
	}
	Sig v = voice(5 * R, R, 130, 4);
	level(v, num(in, "talk_rms", 0.025));
	std::copy(v.begin(), v.end(), p[0].own.begin() + 4 * R);
	int64_t open = 0;
	for (int at = 0; at + F <= n; at += F) {
		if (at == 12 * R) {
			open = p[0].open + p[1].open;
		}
		p[0].block(at, p[1].sent, net, taps, delay, g, gate);
		p[1].block(at, p[0].sent, net, taps, delay, g, gate);
	}
	out["back_db"] = db(rms(p[1].sent, 4 * R + R / 2, 9 * R));
	out["quiet_db"] = 0.5 * (db(rms(p[0].sent, 12 * R, n - R)) + db(rms(p[1].sent, 12 * R, n - R)));
	out["talk_db"] = db(rms(p[0].sent, 4 * R + R / 2, 9 * R)) - db(rms(p[0].own, 4 * R + R / 2, 9 * R));
	out["talk_env"] = envelope(p[0].own, Sig(p[0].sent.begin() + EchoCore::LATENCY, p[0].sent.end()), 4 * R + R / 2, 9 * R);
	out["quiet_open"] = double(p[0].open + p[1].open - open) / (2 * 8 * 50);
}

// in: seconds, settle, rate, speaker ("mix", "game", "voice", "none"), delay_ms, gain (echo path), drift_ppm, jump_ms (the delay changes by it half
// way), nonlinear, own_rms (0: nobody talks here), bypass, gate_db
// out: echo_db (the echo at the microphone), reduction_db and sent_reduction_db (with nobody talking here), delay_ms, usec (per 10 ms), engaged;
// with own_rms: own_gain_db (how much of the own voice is left, by projection), own_corr and own_env (with it alone), raw_corr, raw_env (untouched mic)
void echo_bench(const Dictionary &in, Dictionary &out) {
	if (in.get("duplex", false)) {
		echo_duplex(in, out);
		return;
	}
	const double seconds = std::clamp(num(in, "seconds", 14.0), 4.0, 120.0);
	const double settle = std::clamp(num(in, "settle", 6.0), 0.0, seconds - 2.0);
	const int rate = int(num(in, "rate", 44100));
	const int n = int(seconds * rate);
	const bool bypass = num(in, "bypass", 0) != 0.0;
	const String what = in.get("speaker", "mix");
	const double gate = num(in, "gate_db", -45.0);
	const int seed = 100 * int(num(in, "seed", 0));
	Sig ref(n, 0.0f);
	if (what != "none") {
		Sig g = game(n, rate, 1 + seed), v = voice(n, rate, 190, 2 + seed);
		level(g, 0.07); // the levels of
		level(v, 0.125);
		for (int i = 0; i < n; i++) {
			const float s = (what != "voice" ? g[i] : 0.0f) + (what != "game" ? v[i] : 0.0f);
			ref[i] = std::clamp(s, -0.89f, 0.89f);
		}
	}
	const double gain = num(in, "gain", 0.5);
	Sig echo = room(ref, rate, num(in, "delay_ms", 120), gain, num(in, "drift_ppm", 0), num(in, "jump_ms", 0), num(in, "nonlinear", 1) != 0.0);
	std::mt19937 g(9);
	std::normal_distribution<float> hiss(0.0f, 0.0005f);
	Sig mic(n);
	for (int i = 0; i < n; i++) {
		mic[i] = echo[i] + hiss(g);
	}
	const Run dry = through(mic, ref, rate, true);
	const Run wet = through(mic, ref, rate, bypass);
	const int a = int(settle * EchoCore::RATE), b = int(dry.out.size()) - 2000;
	out["echo_db"] = db(rms(dry.out, a, b));
	out["reduction_db"] = db(rms(dry.out, a, b)) - db(rms(wet.out, a, b));
	out["sent_reduction_db"] = db(sent_rms(dry.out, a, b, gate)) - db(sent_rms(wet.out, a, b, gate));
	out["delay_ms"] = wet.delay;
	out["usec"] = wet.usec;
	out["engaged"] = wet.engaged;
	out["found_ms"] = wet.found * 10;
	const double own_rms = num(in, "own_rms", 0.0);
	if (own_rms > 0.0) {
		Sig own = voice(n, rate, 120, 3 + seed);
		level(own, own_rms);
		for (int i = 0; i < n; i++) {
			mic[i] += own[i];
		}
		const Sig alone = through(own, Sig(n, 0.0f), rate, true).out;
		const Run raw = through(mic, ref, rate, true), both = through(mic, ref, rate, bypass);
		int lag = 0;
		double k = 0.0;
		out["raw_corr"] = correlation(alone, raw.out, a, b, lag, k);
		out["raw_env"] = envelope(alone, raw.out, a, b);
		out["own_corr"] = correlation(alone, both.out, a, b, lag, k);
		out["own_gain_db"] = db(std::fabs(k));
		out["own_level_db"] = db(rms(both.out, a, b)) - db(rms(alone, a, b));
		out["own_first_db"] = db(rms(both.out, EchoCore::RATE / 2, 3 * EchoCore::RATE)) - db(rms(alone, EchoCore::RATE / 2, 3 * EchoCore::RATE));
		out["own_lag"] = lag;
		out["own_env"] = envelope(alone, both.out, a, b);
		out["own_engaged"] = both.engaged;
		out["own_found_ms"] = both.found * 10;
	}
}
