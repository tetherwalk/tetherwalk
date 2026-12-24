// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <vector>

namespace coop_clip {

static const int EVERY = 3; // one frame kept every 3 emulated ones: 20 a second of game time, whatever the speed it runs at
static const int PER_SECOND = 20;
static const int DELAY_CS = 5; // of each GIF frame, in hundredths of a second

// Pixels are 15-bit: red in bits 0-4, green 5-9, blue 10-14 (the GBA's own layout)
typedef std::vector<uint16_t> Frame;

// A snapshot of the ring, oldest frame first. The ring never writes into a frame that a clip still holds, so encode() may run on any
// thread while the game goes on.
struct Clip {
	int width = 0, height = 0;
	std::vector<std::shared_ptr<const Frame>> frames;
	// GIF89a, looping for ever, each frame scaled up `scale` times without smoothing; empty when there is no frame
	std::vector<uint8_t> encode(int scale) const;
};

class Ring {
	std::vector<std::shared_ptr<Frame>> slots; // grows up to `capacity`, then `next` is the oldest
	size_t capacity = 0, next = 0;
	int width = 0, height = 0;
	int skip = 0;

public:
	// 0 frees everything; another length starts again empty
	void set_seconds(int seconds);
	void clear(); // frees the frames, keeps the length
	// Once for every emulated frame: every third one is kept. `px` is the core's 32-bit picture (bytes R, G, B, unused).
	void tick(const uint32_t *px, int w, int h) {
		if (capacity && ++skip >= EVERY) {
			skip = 0;
			push(px, w, h);
		}
	}
	void push(const uint32_t *px, int w, int h);
	int frames() const { return (int)slots.size(); }
	size_t bytes() const;
	Clip snapshot() const; // shares the frames (no pixel is copied): the ring goes on
};

} // namespace coop_clip
