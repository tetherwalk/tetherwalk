// SPDX-License-Identifier: GPL-3.0-or-later

// The ring of the last seconds and a GIF89a writer of our own: a local palette per frame, only the rectangle that changed, unchanged
// pixels transparent, LZW. See game_clip.h.
#include "game_clip.h"

#include <algorithm>
#include <atomic>
#include <cstring>

namespace coop_clip {

void Ring::set_seconds(int seconds) {
	size_t want = seconds > 0 ? (size_t)seconds * PER_SECOND : 0;
	if (want != capacity) {
		clear();
		capacity = want;
	}
}

void Ring::clear() {
	std::vector<std::shared_ptr<Frame>>().swap(slots);
	next = 0;
	skip = 0;
}

void Ring::push(const uint32_t *px, int w, int h) {
	if (!capacity || w <= 0 || h <= 0) {
		return;
	}
	if (w != width || h != height) {
		clear();
		width = w;
		height = h;
	}
	if (slots.size() < capacity) {
		if (slots.empty()) {
			slots.reserve(capacity);
		}
		slots.emplace_back();
		next = slots.size() - 1;
	}
	std::shared_ptr<Frame> &slot = slots[next];
	if (!slot || slot.use_count() > 1) { // a clip still being made keeps the old one
		slot = std::make_shared<Frame>((size_t)w * h);
	} else {
		std::atomic_thread_fence(std::memory_order_acquire); // after the last read of the thread that let go of it
	}
	uint16_t *to = slot->data();
	const size_t n = (size_t)w * h;
	for (size_t i = 0; i < n; i++) {
		const uint32_t c = px[i];
		to[i] = (uint16_t)(((c >> 3) & 0x1F) | ((c >> 6) & 0x3E0) | ((c >> 9) & 0x7C00));
	}
	next = (next + 1) % capacity;
}

size_t Ring::bytes() const {
	size_t n = 0;
	for (const auto &f : slots) {
		n += f->capacity() * sizeof(uint16_t);
	}
	return n;
}

Clip Ring::snapshot() const {
	Clip c;
	c.width = width;
	c.height = height;
	c.frames.reserve(slots.size());
	const size_t oldest = slots.size() < capacity ? 0 : next;
	for (size_t i = 0; i < slots.size(); i++) {
		c.frames.push_back(slots[(oldest + i) % slots.size()]);
	}
	return c;
}

namespace {

void put16(std::vector<uint8_t> &out, unsigned v) {
	out.push_back((uint8_t)(v & 0xFF));
	out.push_back((uint8_t)(v >> 8));
}

// Codes of a growing width, packed low bit first into sub-blocks of up to 255 bytes
struct Bits {
	std::vector<uint8_t> &out;
	uint32_t held = 0;
	int count = 0;
	size_t block = 0; // where the open sub-block's length byte is
	int in_block = 0;

	explicit Bits(std::vector<uint8_t> &o) : out(o) {}
	void byte(uint8_t b) {
		if (in_block == 0) {
			block = out.size();
			out.push_back(0);
		}
		out.push_back(b);
		if (++in_block == 255) {
			out[block] = 255;
			in_block = 0;
		}
	}
	void code(unsigned c, int size) {
		held |= (uint32_t)c << count;
		count += size;
		while (count >= 8) {
			byte((uint8_t)held);
			held >>= 8;
			count -= 8;
		}
	}
	void end() {
		if (count > 0) {
			byte((uint8_t)held);
		}
		if (in_block) {
			out[block] = (uint8_t)in_block;
		}
		out.push_back(0);
	}
};

// The image data of one frame: `w` x `h` palette indices, each pixel repeated `scale` times both ways
void lzw(std::vector<uint8_t> &out, const uint8_t *idx, int w, int h, int scale, int min_size) {
	static const unsigned SLOTS = 8192; // a hash of (code, next index) -> code; never more than 4096 entries
	std::vector<uint32_t> keys(SLOTS, 0); // key + 1, 0 is free
	std::vector<uint16_t> vals(SLOTS, 0);
	const unsigned clear = 1u << min_size, eoi = clear + 1;
	unsigned next = eoi + 1;
	int size = min_size + 1;

	out.push_back((uint8_t)min_size);
	Bits bits(out);
	bits.code(clear, size);
	std::vector<uint8_t> row((size_t)w * scale);
	int prefix = -1;
	for (int y = 0; y < h; y++) {
		for (int x = 0; x < w; x++) {
			memset(&row[(size_t)x * scale], idx[(size_t)y * w + x], scale);
		}
		for (int again = 0; again < scale; again++) {
			for (const uint8_t sym : row) {
				if (prefix < 0) {
					prefix = sym;
					continue;
				}
				const uint32_t key = (((uint32_t)prefix << 8) | sym) + 1;
				unsigned at = (key * 2654435761u) >> 19;
				while (keys[at] && keys[at] != key) {
					at = (at + 1) & (SLOTS - 1);
				}
				if (keys[at]) {
					prefix = vals[at];
					continue;
				}
				bits.code((unsigned)prefix, size);
				if (next < 4096) {
					keys[at] = key;
					vals[at] = (uint16_t)next;
					if (next == (1u << size)) {
						size++;
					}
					next++;
				} else { // the table is full: start it again
					bits.code(clear, size);
					std::fill(keys.begin(), keys.end(), 0);
					next = eoi + 1;
					size = min_size + 1;
				}
				prefix = sym;
			}
		}
	}
	if (prefix >= 0) {
		bits.code((unsigned)prefix, size);
		if (next == (1u << size) && size < 12) { // the reader widens after that last code: the end code follows suit
			size++;
		}
	}
	bits.code(eoi, size);
	bits.end();
}

// Colour reduction, tried in order until a frame fits its palette: how many bits of red, green and blue are kept
const int DEPTHS[][3] = { { 5, 5, 5 }, { 5, 5, 4 }, { 4, 5, 4 }, { 4, 4, 4 }, { 4, 4, 3 }, { 3, 4, 3 }, { 3, 3, 3 }, { 3, 3, 2 }, { 2, 3, 2 } };

// The channel cut to `keep` bits, its top bits repeated below so that white stays white
unsigned cut(unsigned v, int keep) {
	const unsigned top = v >> (5 - keep);
	unsigned out = top << (5 - keep);
	for (int shift = 5 - 2 * keep; shift > -keep; shift -= keep) {
		out |= shift >= 0 ? top << shift : top >> -shift;
	}
	return out & 0x1F;
}

uint16_t reduce(uint16_t c, const int *d) {
	return (uint16_t)(cut(c & 0x1F, d[0]) | (cut((c >> 5) & 0x1F, d[1]) << 5) | (cut((c >> 10) & 0x1F, d[2]) << 10));
}

} // namespace

std::vector<uint8_t> Clip::encode(int scale) const {
	std::vector<uint8_t> out;
	const int w = width, h = height;
	scale = std::max(1, std::min(scale, 8));
	if (frames.empty() || w <= 0 || h <= 0 || w * scale > 0xFFFF || h * scale > 0xFFFF) {
		return out;
	}
	const size_t n = (size_t)w * h;
	out.reserve(1 << 20);
	const char *head = "GIF89a";
	out.insert(out.end(), head, head + 6);
	put16(out, w * scale);
	put16(out, h * scale);
	out.insert(out.end(), { 0x70, 0, 0 }); // no global palette
	const char *loop = "\x21\xFF\x0BNETSCAPE2.0\x03\x01";
	out.insert(out.end(), loop, loop + 16);
	out.insert(out.end(), { 0, 0, 0 }); // for ever

	std::vector<uint16_t> canvas(n, 0xFFFF); // what a viewer shows; 0xFFFF is no colour, so the first frame draws it all
	std::vector<int16_t> where(0x8000, -1); // colour -> palette index of the current frame
	std::vector<uint16_t> palette, want(n);
	std::vector<uint8_t> idx;
	for (const auto &shared : frames) {
		const Frame &f = *shared;
		int x0 = w, y0 = h, x1 = -1, y1 = -1;
		for (int y = 0; y < h; y++) {
			for (int x = 0; x < w; x++) {
				if (f[(size_t)y * w + x] != canvas[(size_t)y * w + x]) {
					x0 = std::min(x0, x);
					x1 = std::max(x1, x);
					y0 = std::min(y0, y);
					y1 = y;
				}
			}
		}
		if (x1 < 0) { // nothing moved: one transparent pixel keeps the time
			x0 = y0 = x1 = y1 = 0;
		}
		const int rw = x1 - x0 + 1, rh = y1 - y0 + 1;
		bool holes = false; // some pixel of the rectangle stays as it is
		for (const int *d : DEPTHS) {
			for (const uint16_t c : palette) {
				where[c] = -1;
			}
			palette.clear();
			holes = false;
			bool fits = true;
			for (int y = y0; y <= y1 && fits; y++) {
				for (int x = x0; x <= x1; x++) {
					const size_t at = (size_t)y * w + x;
					const uint16_t c = d == DEPTHS[0] ? f[at] : reduce(f[at], d);
					want[at] = c;
					if (c == canvas[at]) {
						holes = true;
					} else if (where[c] < 0) {
						where[c] = (int16_t)palette.size();
						palette.push_back(c);
						if (palette.size() > 256) {
							fits = false;
							break;
						}
					}
				}
			}
			if (fits && palette.size() + (holes ? 1 : 0) <= 256) {
				break;
			}
		}
		const int transparent = holes ? (int)palette.size() : -1;
		int colours = (int)palette.size() + (holes ? 1 : 0), bits = 1;
		while ((1 << bits) < colours) {
			bits++;
		}
		idx.resize((size_t)rw * rh);
		for (int y = 0; y < rh; y++) {
			for (int x = 0; x < rw; x++) {
				const size_t at = (size_t)(y + y0) * w + (x + x0);
				if (want[at] == canvas[at]) {
					idx[(size_t)y * rw + x] = (uint8_t)transparent;
				} else {
					idx[(size_t)y * rw + x] = (uint8_t)where[want[at]];
					canvas[at] = want[at];
				}
			}
		}
		out.insert(out.end(), { 0x21, 0xF9, 0x04, (uint8_t)(holes ? 0x05 : 0x04) }); // left in place under the next one
		put16(out, DELAY_CS);
		out.insert(out.end(), { (uint8_t)(holes ? transparent : 0), 0 });
		out.push_back(0x2C);
		put16(out, x0 * scale);
		put16(out, y0 * scale);
		put16(out, rw * scale);
		put16(out, rh * scale);
		out.push_back((uint8_t)(0x80 | (bits - 1)));
		for (int i = 0; i < (1 << bits); i++) {
			const uint16_t c = i < (int)palette.size() ? palette[i] : 0;
			for (int shift = 0; shift <= 10; shift += 5) {
				const unsigned v = (c >> shift) & 0x1F;
				out.push_back((uint8_t)((v << 3) | (v >> 2)));
			}
		}
		lzw(out, idx.data(), rw, rh, scale, std::max(2, bits));
	}
	out.push_back(0x3B);
	return out;
}

} // namespace coop_clip
