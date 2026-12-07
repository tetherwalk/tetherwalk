// SPDX-License-Identifier: GPL-3.0-or-later

// The voice chat's end-to-end encryption: Monocypher 4.0.2 (XChaCha20-Poly1305, X25519, BLAKE2b), compiled
// into the portal's extension. The forwarder never sees a key: each player draws a secret key, the players swap public keys over
// the room's TCP line, and every voice packet's payload is sealed with a key only the players hold (docs/protocol.md, "Voice").
// VoiceCrypto is static only: the caller (voice_chat.gd) keeps the keys and the counters; random bytes come from Godot's Crypto.
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

extern "C" {
#include "monocypher.h"
#include "optional/monocypher-ed25519.h"
}

#include <cstdint>
#include <cstring>

using namespace godot;

namespace {
constexpr int KEY = 32;
constexpr int TAG = 16;
constexpr int NONCE = 24;
} // namespace

class VoiceCrypto : public RefCounted {
	GDCLASS(VoiceCrypto, RefCounted)

public:
	// The public half of a 32-byte secret key (X25519).
	static PackedByteArray public_key(const PackedByteArray &secret) {
		PackedByteArray out;
		if (secret.size() != KEY) {
			return out;
		}
		out.resize(KEY);
		crypto_x25519_public_key(out.ptrw(), secret.ptr());
		return out;
	}

	// The key two players share: X25519 of their secret and the other's public key, hashed with both public keys (the smaller
	// first) so both sides get the same 32 bytes. Empty when a size is wrong or the other key is a low-order point (all zero).
	static PackedByteArray shared_key(const PackedByteArray &secret, const PackedByteArray &their_public) {
		PackedByteArray out;
		if (secret.size() != KEY || their_public.size() != KEY) {
			return out;
		}
		uint8_t raw[KEY];
		crypto_x25519(raw, secret.ptr(), their_public.ptr());
		uint8_t zero[KEY] = {0};
		uint8_t acc = 0;
		for (int i = 0; i < KEY; i++) {
			acc |= raw[i] ^ zero[i];
		}
		if (acc == 0) {
			crypto_wipe(raw, KEY);
			return out;
		}
		uint8_t mine[KEY];
		crypto_x25519_public_key(mine, secret.ptr());
		const uint8_t *a = mine;
		const uint8_t *b = their_public.ptr();
		if (memcmp(a, b, KEY) > 0) {
			const uint8_t *t = a;
			a = b;
			b = t;
		}
		uint8_t msg[KEY * 3];
		memcpy(msg, raw, KEY);
		memcpy(msg + KEY, a, KEY);
		memcpy(msg + 2 * KEY, b, KEY);
		out.resize(KEY);
		crypto_blake2b(out.ptrw(), KEY, msg, sizeof(msg));
		crypto_wipe(raw, KEY);
		crypto_wipe(msg, sizeof(msg));
		return out;
	}

	// Seals `plain` under a 32-byte key and a 24-byte nonce, with `ad` authenticated but not encrypted. Returns the ciphertext
	// followed by the 16-byte tag (plain.size() + 16 bytes); empty when a size is wrong.
	static PackedByteArray seal(const PackedByteArray &key, const PackedByteArray &nonce, const PackedByteArray &ad, const PackedByteArray &plain) {
		PackedByteArray out;
		if (key.size() != KEY || nonce.size() != NONCE) {
			return out;
		}
		out.resize(plain.size() + TAG);
		uint8_t *p = out.ptrw();
		crypto_aead_lock(p, p + plain.size(), key.ptr(), nonce.ptr(), ad.ptr(), (size_t)ad.size(), plain.ptr(), (size_t)plain.size());
		return out;
	}

	// The inverse of seal(): the plain text, or an empty array when the tag does not match (a wrong key, a tampered packet, a
	// changed header) or a size is wrong. A real packet is never empty, so an empty result always means "rejected".
	static PackedByteArray open(const PackedByteArray &key, const PackedByteArray &nonce, const PackedByteArray &ad, const PackedByteArray &sealed) {
		PackedByteArray out;
		if (key.size() != KEY || nonce.size() != NONCE || sealed.size() <= TAG) {
			return out;
		}
		const int n = sealed.size() - TAG;
		out.resize(n);
		const uint8_t *c = sealed.ptr();
		if (crypto_aead_unlock(out.ptrw(), c + n, key.ptr(), nonce.ptr(), ad.ptr(), (size_t)ad.size(), c, (size_t)n) != 0) {
			out.clear();
		}
		return out;
	}

	static void _bind_methods() {
		ClassDB::bind_static_method("VoiceCrypto", D_METHOD("public_key", "secret"), &VoiceCrypto::public_key);
		ClassDB::bind_static_method("VoiceCrypto", D_METHOD("shared_key", "secret", "their_public"), &VoiceCrypto::shared_key);
		ClassDB::bind_static_method("VoiceCrypto", D_METHOD("seal", "key", "nonce", "ad", "plain"), &VoiceCrypto::seal);
		ClassDB::bind_static_method("VoiceCrypto", D_METHOD("open", "key", "nonce", "ad", "sealed"), &VoiceCrypto::open);
	}
};

// Signed updates: standard Ed25519 (RFC 8032, SHA-512 variant from Monocypher's optional file) so Node's crypto and tools/sign-manifest.mjs
// produce signatures this verifies. Only verification and a seed -> public key helper (for the tests) are exposed.
class ManifestSig : public RefCounted {
	GDCLASS(ManifestSig, RefCounted)

public:
	// The 32-byte public key of a 32-byte seed.
	static PackedByteArray public_key(const PackedByteArray &seed) {
		PackedByteArray out;
		if (seed.size() != 32) {
			return out;
		}
		uint8_t secret[64];
		uint8_t pub[32];
		uint8_t seed_copy[32];
		memcpy(seed_copy, seed.ptr(), 32);
		crypto_ed25519_key_pair(secret, pub, seed_copy);
		out.resize(32);
		memcpy(out.ptrw(), pub, 32);
		crypto_wipe(secret, sizeof(secret));
		return out;
	}

	// True only when `signature` (64 bytes) is a valid Ed25519 signature of `message` under `public_key` (32 bytes).
	static bool verify(const PackedByteArray &signature, const PackedByteArray &public_key, const PackedByteArray &message) {
		if (signature.size() != 64 || public_key.size() != 32) {
			return false;
		}
		return crypto_ed25519_check(signature.ptr(), public_key.ptr(), message.ptr(), (size_t)message.size()) == 0;
	}

	// Signs with a 32-byte seed: used by the tests only (a throwaway key); the real key never ships in the app.
	static PackedByteArray sign(const PackedByteArray &seed, const PackedByteArray &message) {
		PackedByteArray out;
		if (seed.size() != 32) {
			return out;
		}
		uint8_t secret[64];
		uint8_t pub[32];
		uint8_t seed_copy[32];
		memcpy(seed_copy, seed.ptr(), 32);
		crypto_ed25519_key_pair(secret, pub, seed_copy);
		out.resize(64);
		crypto_ed25519_sign(out.ptrw(), secret, message.ptr(), (size_t)message.size());
		crypto_wipe(secret, sizeof(secret));
		return out;
	}

	static void _bind_methods() {
		ClassDB::bind_static_method("ManifestSig", D_METHOD("public_key", "seed"), &ManifestSig::public_key);
		ClassDB::bind_static_method("ManifestSig", D_METHOD("verify", "signature", "public_key", "message"), &ManifestSig::verify);
		ClassDB::bind_static_method("ManifestSig", D_METHOD("sign", "seed", "message"), &ManifestSig::sign);
	}
};

void register_voice_crypto_classes() {
	GDREGISTER_CLASS(VoiceCrypto);
	GDREGISTER_CLASS(ManifestSig);
}
