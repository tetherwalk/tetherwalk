# SPDX-License-Identifier: GPL-3.0-or-later

# Unit checks of the voice cipher (the native VoiceCrypto, Monocypher X25519 + XChaCha20-Poly1305): what a voice packet and
# a sealed sending key must satisfy. Rows: VX <name>=PASS|FAIL. Exit 1 when any fails.
#   godot --headless --path portal/project --script res://tests/check_voice_crypto.gd
extends SceneTree

var fails := 0


func _row(name: String, ok: bool, detail := "") -> void:
	print("VX %s=%s %s" % [name, "PASS" if ok else "FAIL", detail])
	if not ok:
		fails += 1


func _init() -> void:
	if not ClassDB.class_exists("VoiceCrypto"):
		print("FAIL: no VoiceCrypto in the extension (sh portal/build.sh)")
		quit(1)
		return
	var cr := Crypto.new()
	var sa := cr.generate_random_bytes(32)
	var sb := cr.generate_random_bytes(32)
	var sc := cr.generate_random_bytes(32)
	var pa := VoiceCrypto.public_key(sa)
	var pb := VoiceCrypto.public_key(sb)
	var pc := VoiceCrypto.public_key(sc)
	_row("public_key_is_32_bytes_and_stable", pa.size() == 32 and pa == VoiceCrypto.public_key(sa) and pa != pb)
	var kab := VoiceCrypto.shared_key(sa, pb)
	var kba := VoiceCrypto.shared_key(sb, pa)
	var kac := VoiceCrypto.shared_key(sa, pc)
	_row("shared_key_is_the_same_on_both_sides", kab.size() == 32 and kab == kba)
	_row("shared_key_differs_for_a_third_party", kac.size() == 32 and kac != kab)
	_row("shared_key_of_a_zero_public_key_is_refused", VoiceCrypto.shared_key(sa, PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])).is_empty())

	var key := cr.generate_random_bytes(32)
	var nonce := PackedByteArray()
	nonce.resize(24)
	nonce[22] = 7
	var ad := PackedByteArray([1, 0, 7, 0, 0])
	var plain := "an opus packet, 60 bytes or so of voice".to_utf8_buffer()
	var sealed := VoiceCrypto.seal(key, nonce, ad, plain)
	_row("sealed_is_plain_plus_16_byte_tag", sealed.size() == plain.size() + 16)
	_row("sealed_does_not_contain_the_plain_text", sealed.slice(0, plain.size()) != plain)
	_row("open_returns_the_plain_text", VoiceCrypto.open(key, nonce, ad, sealed) == plain)
	_row("wrong_key_is_rejected", VoiceCrypto.open(cr.generate_random_bytes(32), nonce, ad, sealed).is_empty())
	_row("third_party_shared_key_is_rejected", VoiceCrypto.open(kac, nonce, ad, VoiceCrypto.seal(kab, nonce, ad, plain)).is_empty())
	var t1 := sealed.duplicate()
	t1[3] ^= 1
	_row("altered_ciphertext_is_rejected", VoiceCrypto.open(key, nonce, ad, t1).is_empty())
	var t2 := sealed.duplicate()
	t2[t2.size() - 1] ^= 0x80
	_row("altered_tag_is_rejected", VoiceCrypto.open(key, nonce, ad, t2).is_empty())
	var ad2 := ad.duplicate()
	ad2[2] = 8 # the header's sequence number
	_row("altered_header_is_rejected", VoiceCrypto.open(key, nonce, ad2, sealed).is_empty())
	var n2 := nonce.duplicate()
	n2[23] = 1
	_row("wrong_nonce_is_rejected", VoiceCrypto.open(key, n2, ad, sealed).is_empty())
	_row("truncated_packet_is_rejected", VoiceCrypto.open(key, nonce, ad, sealed.slice(0, sealed.size() - 1)).is_empty() and VoiceCrypto.open(key, nonce, ad, PackedByteArray()).is_empty())
	var seen := {}
	for i in 200:
		var n3 := nonce.duplicate()
		n3[23] = i
		var s3 := VoiceCrypto.seal(key, n3, ad, plain)
		seen[s3[0]] = true
	_row("first_ciphertext_byte_varies_with_the_nonce", seen.size() > 100, "%d distinct values in 200" % seen.size())
	print("VX DONE fails=%d" % fails)
	quit(1 if fails > 0 else 0)
