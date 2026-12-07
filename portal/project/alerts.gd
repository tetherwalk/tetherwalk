# SPDX-License-Identifier: GPL-3.0-or-later

## The alerts: a short generated tone and a vibration, chosen by extras_prefs.gd's `alerts`
## (off / sound / vibration / both). The tone is made here, sample by sample: no game audio, no file. Vibration is Android's
## Input.vibrate_handheld and does nothing elsewhere.
extends RefCounted

const SoundPrefs := preload("res://sound_prefs.gd")

const RATE := 22050
const HIGH := 880.0 # an arrival, an invitation, a signal, a faint
const LOW := 440.0 # the partner is gone


static func wants_sound(mode: String) -> bool:
	return mode == "sound" or mode == "both"


static func wants_vibration(mode: String) -> bool:
	return mode == "vibration" or mode == "both"


## A sine of `hz` that fades out over `secs`: 16-bit mono PCM
static func tone(hz := HIGH, secs := 0.16) -> AudioStreamWAV:
	var n := int(RATE * secs)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var env := 1.0 - float(i) / n
		data.encode_s16(i * 2, int(sin(TAU * hz * i / RATE) * 9000.0 * env))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	return w


## Plays the alert for `mode` from `host` (a node in the tree). low: the lower tone, for a partner who left.
static func fire(host: Node, mode: String, low := false) -> void:
	if wants_sound(mode) and host.is_inside_tree():
		var p := AudioStreamPlayer.new()
		p.stream = tone(LOW if low else HIGH)
		SoundPrefs.ensure_buses()
		p.bus = SoundPrefs.UI_BUS # the interface sounds volume
		p.finished.connect(p.queue_free)
		host.add_child(p)
		p.play()
	if wants_vibration(mode) and OS.has_feature("android"):
		Input.vibrate_handheld(180)
