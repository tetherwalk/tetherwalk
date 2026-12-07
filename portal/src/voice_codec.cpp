// SPDX-License-Identifier: GPL-3.0-or-later

// The voice chat's codec: libopus 1.6.1, statically linked into the portal's extension.
// VoiceEncoder: what Godot captures (AudioEffectCapture: stereo float frames at the mix rate, usually 44100 Hz) is downmixed,
// resampled to Opus's 48000 Hz and cut into frames; each frame becomes one Opus packet.
// VoiceDecoder: one per remote player; a packet (or a loss, with concealment or the next packet's forward error correction) becomes
// 48000 Hz stereo frames for an AudioStreamGenerator whose mix_rate is 48000 (Godot resamples the generator to the output).
// VoiceCodec.bench(): the codec measured on a synthetic voice-like signal, without Godot's audio (latency, CPU per frame, SNR).
// The payload these classes make is the bare Opus packet: framing, sequence numbers and encryption belong to the caller
// (docs/protocol.md, "Voice").
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <opus.h>

#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <deque>
#include <vector>

using namespace godot;

namespace {

constexpr int OPUS_RATE = 48000;
constexpr int MAX_PACKET = 1275; // the largest Opus packet of one frame (RFC 6716 3.4)
constexpr int MAX_FRAME = OPUS_RATE * 60 / 1000; // 60 ms, the longest frame setup() accepts
constexpr double PI = 3.14159265358979323846;

int64_t now_usec() {
	return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

bool valid_frame_ms(int ms) {
	return ms == 10 || ms == 20 || ms == 40 || ms == 60;
}

// Linear interpolation between two rates, streaming (the fractional position carries over from one chunk to the next).
// Good enough for voice: going up 44100 -> 48000 makes no aliasing, and Opus at 24 kbit/s keeps nothing above about 12 kHz.
// A device whose mix rate is above 48000 would alias when going down; a low-pass would be needed for such a device.
struct Resampler {
	double step = 1.0; // input samples per output sample
	double pos = 0.0; // position in [last, in[0], in[1], ...]
	float last = 0.0f;

	void setup(int from, int to) {
		step = double(from) / double(to);
		pos = 0.0;
		last = 0.0f;
	}

	void run(const float *in, int n, std::deque<float> &out) {
		if (n <= 0) {
			return;
		}
		while (pos < n) {
			const int i = int(pos);
			const float f = float(pos - i);
			const float a = i == 0 ? last : in[i - 1];
			const float b = in[i];
			out.push_back(a + (b - a) * f);
			pos += step;
		}
		pos -= n;
		last = in[n - 1];
	}
};

float rms_db(const float *x, int n) {
	double e = 0.0;
	for (int i = 0; i < n; i++) {
		e += double(x[i]) * x[i];
	}
	const double r = std::sqrt(e / (n > 0 ? n : 1));
	return r > 1e-9 ? float(20.0 * std::log10(r)) : -180.0f;
}

void configure(OpusEncoder *enc, int bitrate, int complexity, int loss_pct) {
	opus_encoder_ctl(enc, OPUS_SET_BITRATE(bitrate));
	opus_encoder_ctl(enc, OPUS_SET_COMPLEXITY(complexity));
	opus_encoder_ctl(enc, OPUS_SET_SIGNAL(OPUS_SIGNAL_VOICE));
	// in-band FEC: a lost packet can be rebuilt from the next one (VoiceDecoder.recover); it costs bits only when the encoder
	// believes the loss rate it is told
	opus_encoder_ctl(enc, OPUS_SET_INBAND_FEC(1));
	opus_encoder_ctl(enc, OPUS_SET_PACKET_LOSS_PERC(loss_pct));
	opus_encoder_ctl(enc, OPUS_SET_DTX(0)); // silence is not sent at all: the caller's voice gate decides
}

} // namespace

class VoiceEncoder : public RefCounted {
	GDCLASS(VoiceEncoder, RefCounted)

	OpusEncoder *enc = nullptr;
	Resampler rs;
	std::deque<float> fifo; // 48 kHz mono samples not yet encoded
	std::vector<float> frame;
	std::vector<float> mono;
	int frame_size = 960;
	int input_rate = 44100;
	float level_db = -180.0f;
	int64_t last_usec = 0;

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("setup", "input_rate", "bitrate", "frame_ms", "complexity"), &VoiceEncoder::setup, DEFVAL(24000), DEFVAL(20), DEFVAL(5));
		ClassDB::bind_method(D_METHOD("push_frames", "frames"), &VoiceEncoder::push_frames);
		ClassDB::bind_method(D_METHOD("push_mono", "samples"), &VoiceEncoder::push_mono);
		ClassDB::bind_method(D_METHOD("frames_ready"), &VoiceEncoder::frames_ready);
		ClassDB::bind_method(D_METHOD("pop_packet"), &VoiceEncoder::pop_packet);
		ClassDB::bind_method(D_METHOD("get_level_db"), &VoiceEncoder::get_level_db);
		ClassDB::bind_method(D_METHOD("get_last_usec"), &VoiceEncoder::get_last_usec);
		ClassDB::bind_method(D_METHOD("get_lookahead"), &VoiceEncoder::get_lookahead);
		ClassDB::bind_method(D_METHOD("reset"), &VoiceEncoder::reset);
	}

public:
	~VoiceEncoder() {
		if (enc) {
			opus_encoder_destroy(enc);
		}
	}

	// 0 = ready; otherwise an Opus error code (negative) or -100 for arguments Opus has no mode for
	int setup(int p_input_rate, int bitrate, int frame_ms, int complexity) {
		if (!valid_frame_ms(frame_ms) || p_input_rate < 8000 || p_input_rate > 192000) {
			return -100;
		}
		if (enc) {
			opus_encoder_destroy(enc);
			enc = nullptr;
		}
		int err = OPUS_OK;
		enc = opus_encoder_create(OPUS_RATE, 1, OPUS_APPLICATION_VOIP, &err);
		if (err != OPUS_OK) {
			enc = nullptr;
			return err;
		}
		configure(enc, bitrate, complexity, 10);
		input_rate = p_input_rate;
		frame_size = OPUS_RATE * frame_ms / 1000;
		frame.assign(frame_size, 0.0f);
		rs.setup(input_rate, OPUS_RATE);
		fifo.clear();
		return 0;
	}

	void reset() {
		if (enc) {
			opus_encoder_ctl(enc, OPUS_RESET_STATE);
		}
		rs.setup(input_rate, OPUS_RATE);
		fifo.clear();
	}

	// What AudioEffectCapture.get_buffer() returns: stereo frames at input_rate
	void push_frames(const PackedVector2Array &frames) {
		const int n = int(frames.size());
		mono.resize(n);
		const Vector2 *p = frames.ptr();
		for (int i = 0; i < n; i++) {
			mono[i] = 0.5f * (float(p[i].x) + float(p[i].y));
		}
		rs.run(mono.data(), n, fifo);
	}

	// Mono samples at input_rate (fixtures, tests)
	void push_mono(const PackedFloat32Array &samples) {
		rs.run(samples.ptr(), int(samples.size()), fifo);
	}

	int frames_ready() const {
		return int(fifo.size()) / frame_size;
	}

	// One Opus packet, or an empty array when less than one frame is buffered
	PackedByteArray pop_packet() {
		PackedByteArray out;
		if (!enc || int(fifo.size()) < frame_size) {
			return out;
		}
		for (int i = 0; i < frame_size; i++) {
			frame[i] = fifo.front();
			fifo.pop_front();
		}
		level_db = rms_db(frame.data(), frame_size);
		unsigned char buf[MAX_PACKET];
		const int64_t t0 = now_usec();
		const int len = opus_encode_float(enc, frame.data(), frame_size, buf, MAX_PACKET);
		last_usec = now_usec() - t0;
		if (len > 0) {
			out.resize(len);
			std::memcpy(out.ptrw(), buf, len);
		}
		return out;
	}

	float get_level_db() const { return level_db; } // RMS of the last frame encoded, in dBFS (the voice gate's input)
	int64_t get_last_usec() const { return last_usec; }
	int get_lookahead() const {
		opus_int32 la = 0;
		if (enc) {
			opus_encoder_ctl(enc, OPUS_GET_LOOKAHEAD(&la));
		}
		return int(la);
	}
};

class VoiceDecoder : public RefCounted {
	GDCLASS(VoiceDecoder, RefCounted)

	OpusDecoder *dec = nullptr;
	int frame_size = 960;
	std::vector<float> pcm;
	int64_t last_usec = 0;

	static PackedVector2Array to_frames(const float *x, int n) {
		PackedVector2Array out;
		if (n <= 0) {
			return out;
		}
		out.resize(n);
		Vector2 *w = out.ptrw();
		for (int i = 0; i < n; i++) {
			w[i] = Vector2(x[i], x[i]);
		}
		return out;
	}

	// an empty packet: concealment of a lost frame; fec: rebuild the frame before `packet` from its FEC data
	int run(const PackedByteArray &packet, bool fec) {
		if (!dec) {
			return 0;
		}
		const int64_t t0 = now_usec();
		int n;
		if (packet.is_empty()) {
			n = opus_decode_float(dec, nullptr, 0, pcm.data(), frame_size, 0);
		} else {
			n = opus_decode_float(dec, packet.ptr(), opus_int32(packet.size()), pcm.data(), fec ? frame_size : MAX_FRAME, fec ? 1 : 0);
		}
		last_usec = now_usec() - t0;
		return n;
	}

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("setup", "frame_ms"), &VoiceDecoder::setup, DEFVAL(20));
		ClassDB::bind_method(D_METHOD("decode", "packet"), &VoiceDecoder::decode);
		ClassDB::bind_method(D_METHOD("recover", "next_packet"), &VoiceDecoder::recover);
		ClassDB::bind_method(D_METHOD("decode_mono", "packet"), &VoiceDecoder::decode_mono);
		ClassDB::bind_method(D_METHOD("get_last_usec"), &VoiceDecoder::get_last_usec);
		ClassDB::bind_method(D_METHOD("reset"), &VoiceDecoder::reset);
	}

public:
	~VoiceDecoder() {
		if (dec) {
			opus_decoder_destroy(dec);
		}
	}

	int setup(int frame_ms) {
		if (!valid_frame_ms(frame_ms)) {
			return -100;
		}
		if (dec) {
			opus_decoder_destroy(dec);
			dec = nullptr;
		}
		int err = OPUS_OK;
		dec = opus_decoder_create(OPUS_RATE, 1, &err);
		if (err != OPUS_OK) {
			dec = nullptr;
			return err;
		}
		frame_size = OPUS_RATE * frame_ms / 1000;
		pcm.assign(MAX_FRAME, 0.0f);
		return 0;
	}

	void reset() {
		if (dec) {
			opus_decoder_ctl(dec, OPUS_RESET_STATE);
		}
	}

	// A packet -> 48 kHz stereo frames; an empty packet = a lost frame (concealment). An empty result on a bad packet.
	PackedVector2Array decode(const PackedByteArray &packet) {
		const int n = run(packet, false);
		return to_frames(pcm.data(), n);
	}

	// The frame lost just before next_packet, rebuilt from next_packet's in-band FEC (concealment if it carries none).
	// next_packet itself must then be decoded too, with decode().
	PackedVector2Array recover(const PackedByteArray &next_packet) {
		const int n = run(next_packet, true);
		return to_frames(pcm.data(), n);
	}

	PackedFloat32Array decode_mono(const PackedByteArray &packet) {
		const int n = run(packet, false);
		PackedFloat32Array out;
		if (n > 0) {
			out.resize(n);
			std::memcpy(out.ptrw(), pcm.data(), sizeof(float) * n);
		}
		return out;
	}

	int64_t get_last_usec() const { return last_usec; }
};

class VoiceCodec : public RefCounted {
	GDCLASS(VoiceCodec, RefCounted)

	// A voice-like test signal at 48 kHz: a harmonic series (f0 gliding 110-190 Hz) shaped by three formants, in 4 Hz syllables
	// with a 0.2 s pause each second. tone_hz > 0: a plain sine instead.
	static std::vector<float> synth(int n, double tone_hz) {
		std::vector<float> x(n, 0.0f);
		const double formant[3][2] = { { 600, 120 }, { 1400, 180 }, { 2600, 260 } };
		double ph = 0.0;
		for (int i = 0; i < n; i++) {
			const double t = double(i) / OPUS_RATE;
			if (tone_hz > 0) {
				x[i] = float(0.4 * std::sin(2 * PI * tone_hz * t));
				continue;
			}
			const double f0 = 150 + 40 * std::sin(2 * PI * 0.7 * t);
			ph += 2 * PI * f0 / OPUS_RATE;
			double s = 0.0;
			for (int k = 1; k * f0 < 7000; k++) {
				const double f = k * f0;
				double a = 0.02;
				for (const auto &fm : formant) {
					a += std::exp(-0.5 * (f - fm[0]) * (f - fm[0]) / (fm[1] * fm[1]));
				}
				s += a / k * std::sin(k * ph);
			}
			const double syl = std::fmod(t, 1.0) < 0.8 ? 0.5 * (1 - std::cos(2 * PI * 4 * t)) : 0.0;
			x[i] = float(0.25 * syl * s);
		}
		return x;
	}

	// The delay (in samples, 0..max_delay) that best lines y up with x, and the SNR at that delay over [from, to)
	static void align(const std::vector<float> &x, const std::vector<float> &y, int max_delay, int from, int to, int &best, double &snr) {
		double bestc = -1e300;
		best = 0;
		for (int d = 0; d <= max_delay; d++) {
			double c = 0.0;
			for (int i = from; i < to; i++) {
				c += double(x[i]) * y[i + d];
			}
			if (c > bestc) {
				bestc = c;
				best = d;
			}
		}
		double ex = 0.0, ee = 0.0;
		for (int i = from; i < to; i++) {
			const double e = double(x[i]) - y[i + best];
			ex += double(x[i]) * x[i];
			ee += e * e;
		}
		snr = 10.0 * std::log10(ex / (ee > 1e-30 ? ee : 1e-30));
	}

	// Correlation of the 10 ms RMS envelopes: does the speech's loudness contour survive (1.0 = identical)
	static double envelope_corr(const std::vector<float> &x, const std::vector<float> &y, int delay, int from, int to) {
		const int w = OPUS_RATE / 100;
		std::vector<double> a, b;
		for (int i = from; i + w <= to; i += w) {
			double ea = 0.0, eb = 0.0;
			for (int j = 0; j < w; j++) {
				ea += double(x[i + j]) * x[i + j];
				eb += double(y[i + j + delay]) * y[i + j + delay];
			}
			a.push_back(std::sqrt(ea / w));
			b.push_back(std::sqrt(eb / w));
		}
		if (a.empty()) {
			return 0.0;
		}
		double ma = 0.0, mb = 0.0;
		for (size_t i = 0; i < a.size(); i++) {
			ma += a[i];
			mb += b[i];
		}
		ma /= a.size();
		mb /= b.size();
		double sab = 0.0, saa = 0.0, sbb = 0.0;
		for (size_t i = 0; i < a.size(); i++) {
			sab += (a[i] - ma) * (b[i] - mb);
			saa += (a[i] - ma) * (a[i] - ma);
			sbb += (b[i] - mb) * (b[i] - mb);
		}
		return sab / std::sqrt(saa * sbb + 1e-30);
	}

	// One pass: encode every frame, lose loss_pct % of the packets (a fixed pseudo-random pattern, never the first) and decode
	// with concealment (use_fec false) or with the next packet's FEC; y gets the decoded signal, d the timings under `prefix`
	static bool pass(const std::vector<float> &x, int frame, int bitrate, int complexity, int loss_pct, bool use_fec,
			std::vector<float> &y, Dictionary &d, const String &prefix) {
		int err = OPUS_OK;
		OpusEncoder *enc = opus_encoder_create(OPUS_RATE, 1, OPUS_APPLICATION_VOIP, &err);
		if (err != OPUS_OK) {
			return false;
		}
		OpusDecoder *dec = opus_decoder_create(OPUS_RATE, 1, &err);
		if (err != OPUS_OK) {
			opus_encoder_destroy(enc);
			return false;
		}
		configure(enc, bitrate, complexity, loss_pct > 10 ? loss_pct : 10);
		const int frames = int(x.size()) / frame;
		std::vector<std::vector<unsigned char>> pk(frames);
		std::vector<bool> lost(frames, false);
		uint32_t seed = 12345;
		int64_t enc_sum = 0, enc_max = 0, dec_sum = 0, dec_max = 0;
		int64_t bytes = 0;
		int nlost = 0;
		for (int f = 0; f < frames; f++) {
			unsigned char buf[MAX_PACKET];
			const int64_t t0 = now_usec();
			const int len = opus_encode_float(enc, x.data() + f * frame, frame, buf, MAX_PACKET);
			const int64_t dt = now_usec() - t0;
			enc_sum += dt;
			enc_max = dt > enc_max ? dt : enc_max;
			if (len < 0) {
				opus_encoder_destroy(enc);
				opus_decoder_destroy(dec);
				return false;
			}
			pk[f].assign(buf, buf + len);
			bytes += len;
			seed = seed * 1103515245u + 12345u;
			lost[f] = f > 0 && int((seed >> 16) % 100) < loss_pct;
			nlost += lost[f] ? 1 : 0;
		}
		y.assign(x.size() + MAX_FRAME, 0.0f);
		std::vector<float> out(MAX_FRAME);
		for (int f = 0; f < frames; f++) {
			const int64_t t0 = now_usec();
			int n;
			if (!lost[f]) {
				n = opus_decode_float(dec, pk[f].data(), opus_int32(pk[f].size()), out.data(), MAX_FRAME, 0);
			} else if (use_fec && f + 1 < frames && !lost[f + 1]) {
				n = opus_decode_float(dec, pk[f + 1].data(), opus_int32(pk[f + 1].size()), out.data(), frame, 1);
			} else {
				n = opus_decode_float(dec, nullptr, 0, out.data(), frame, 0);
			}
			const int64_t dt = now_usec() - t0;
			dec_sum += dt;
			dec_max = dt > dec_max ? dt : dec_max;
			for (int i = 0; i < n && f * frame + i < int(y.size()); i++) {
				y[f * frame + i] = out[i];
			}
		}
		opus_encoder_destroy(enc);
		opus_decoder_destroy(dec);
		d[prefix + String("encode_us_avg")] = double(enc_sum) / frames;
		d[prefix + String("encode_us_max")] = enc_max;
		d[prefix + String("decode_us_avg")] = double(dec_sum) / frames;
		d[prefix + String("decode_us_max")] = dec_max;
		d[prefix + String("bytes_avg")] = double(bytes) / frames;
		d[prefix + String("kbps")] = double(bytes) * 8.0 / (double(frames) * frame / OPUS_RATE) / 1000.0;
		d[prefix + String("lost")] = nlost;
		d[prefix + String("frames")] = frames;
		return true;
	}

protected:
	static void _bind_methods() {
		ClassDB::bind_static_method("VoiceCodec", D_METHOD("version"), &VoiceCodec::version);
		ClassDB::bind_static_method("VoiceCodec", D_METHOD("bench", "seconds", "bitrate", "frame_ms", "loss_pct", "complexity"),
				&VoiceCodec::bench, DEFVAL(10.0), DEFVAL(24000), DEFVAL(20), DEFVAL(5), DEFVAL(5));
	}

public:
	static String version() {
		return String(opus_get_version_string());
	}

	// Keys: encode/decode microseconds per frame (avg, max), bytes per packet, kbit/s, the codec delay found by alignment (ms),
	// SNR of the voice signal and of a 1 kHz sine (dB), envelope correlation; with loss_pct > 0 the same with that share of the
	// packets lost (loss_plc_*: concealment only; loss_fec_*: the next packet's FEC when it arrived). error: set on a failure.
	static Dictionary bench(double seconds, int bitrate, int frame_ms, int loss_pct, int complexity) {
		Dictionary d;
		if (!valid_frame_ms(frame_ms) || seconds < 1.0 || seconds > 120.0) {
			d["error"] = "bad arguments";
			return d;
		}
		const int frame = OPUS_RATE * frame_ms / 1000;
		const int n = int(seconds * OPUS_RATE) / frame * frame;
		const int from = OPUS_RATE / 5; // the first 200 ms are the codec settling
		const int to = n - 2 * frame;
		const int max_delay = 2 * frame;
		d["opus"] = version();
		d["bitrate"] = bitrate;
		d["frame_ms"] = frame_ms;
		d["complexity"] = complexity;
		d["seconds"] = double(n) / OPUS_RATE;
		const std::vector<float> x = synth(n, 0.0);
		std::vector<float> y;
		if (!pass(x, frame, bitrate, complexity, 0, false, y, d, "")) {
			d["error"] = "opus failed";
			return d;
		}
		int delay = 0;
		double snr = 0.0;
		align(x, y, max_delay, from, to, delay, snr);
		d["delay_ms"] = double(delay) * 1000.0 / OPUS_RATE;
		d["snr_db"] = snr;
		d["envelope_corr"] = envelope_corr(x, y, delay, from, to);
		{
			int err = OPUS_OK;
			OpusEncoder *e = opus_encoder_create(OPUS_RATE, 1, OPUS_APPLICATION_VOIP, &err);
			opus_int32 la = 0;
			if (e) {
				opus_encoder_ctl(e, OPUS_GET_LOOKAHEAD(&la));
				opus_encoder_destroy(e);
			}
			d["lookahead_ms"] = double(la) * 1000.0 / OPUS_RATE;
		}
		const std::vector<float> tone = synth(n, 1000.0);
		std::vector<float> yt;
		Dictionary scratch;
		if (pass(tone, frame, bitrate, complexity, 0, false, yt, scratch, "")) {
			int dt = 0;
			double st = 0.0;
			align(tone, yt, max_delay, from, to, dt, st);
			d["tone_snr_db"] = st;
		}
		if (loss_pct > 0) {
			for (int fec = 0; fec < 2; fec++) {
				const String p = fec ? "loss_fec_" : "loss_plc_";
				std::vector<float> yl;
				if (!pass(x, frame, bitrate, complexity, loss_pct, fec == 1, yl, d, p)) {
					continue;
				}
				// the clean pass's delay: a lost frame must not move the alignment
				std::vector<float> ys(yl.begin() + delay, yl.end());
				int dl = 0;
				double sl = 0.0;
				align(x, ys, 0, from, to, dl, sl);
				d[p + String("snr_db")] = sl;
				d[p + String("envelope_corr")] = envelope_corr(x, ys, 0, from, to);
			}
		}
		return d;
	}
};

void register_voice_classes() {
	GDREGISTER_CLASS(VoiceEncoder);
	GDREGISTER_CLASS(VoiceDecoder);
	GDREGISTER_CLASS(VoiceCodec);
}
