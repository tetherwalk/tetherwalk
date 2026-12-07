# SPDX-License-Identifier: GPL-3.0-or-later

## The microphone permission. On Android RECORD_AUDIO is a runtime permission: it is asked ONCE, when the player first turns
## voice chat on (or presses the microphone test), never at install or at start. Elsewhere the system asks by itself the first time the
## microphone opens, so there is nothing to ask here. The checks fix the answer with `test_answer`, or (to run the real code path) fake the
## platform with `test_platform` and answer through the tree's own `on_request_permissions_result` signal.
## `available` says whether this build can record at all: an Android APK that declares no RECORD_AUDIO cannot, and shows no voice control.
## 
## The trap: the engine hands the permission back under its FULL name,
## `android.permission.RECORD_AUDIO`, both in OS.get_granted_permissions and in the signal, while OS.request_permission takes either form.
## Comparing with the short name alone made granted false for ever and dropped the answer: the switch never turned on. Every comparison
## goes through `same`.
## 
## The second trap: when the microphone is accepted the engine itself opens a recorder before it emits the signal (java_godot_lib_jni.cpp,
## requestPermissionResult), behind AudioServer's back: Android's green dot lights up with nothing listening, the first microphone stream finds
## the recorder "already in use" and so never closes it. `_release` closes it; whoever needs the microphone opens it the normal way.
extends RefCounted

const PERMISSION := "RECORD_AUDIO"
const PREFIX := "android.permission."
const FEATURE := "voice_mic" # the custom feature of an export preset that declares RECORD_AUDIO (voice-build-presets.test.mjs keeps the two together)
const STALE_MS := 120000 # a request that nothing answered for this long (the activity was recreated) no longer blocks a new one

static var test_answer := "" # "", "granted" or "denied": the checks' stand-in for the system's dialog
static var test_platform := "" # the checks: a platform name to use instead of OS.get_name ("Android" runs the real request path)
static var test_granted := PackedStringArray() # the checks: what OS.get_granted_permissions holds on that fake platform
static var test_requested := PackedStringArray() # the checks: every name the system was asked for
static var test_released := 0 # the checks: how many times the recorder the engine opened by itself was closed
static var test_declared := false # the checks: whether the fake Android build declares the permission
static var asked := 0 # how many times request went to the system or to the stand-in (a check reads it)

static var _pending: Dictionary = {} # the request in flight: {tree, handler, since}; empty when none


static func needed() -> bool:
	return (OS.get_name() if test_platform == "" else test_platform) == "Android"


## False on an Android build that declares no microphone permission: every voice control hides there. PC always can.
static func available() -> bool:
	if not needed():
		return true
	return OS.has_feature(FEATURE) if test_platform == "" else test_declared


## True when `name` (short or full form) is the microphone permission
static func same(name: String) -> bool:
	return name.trim_prefix(PREFIX) == PERMISSION


static func granted() -> bool:
	if test_answer != "":
		return test_answer == "granted"
	if not needed():
		return true
	var list := OS.get_granted_permissions() if test_platform == "" else test_granted
	for p in list:
		if same(p):
			return true
	return false


## Asks when it must and calls `done(granted: bool)` once (now when nothing needs asking). `host` is a node in the tree. While a request is
## in flight a second one is not sent (the system's dialog is already up): its `done` is not called, so one answer opens the microphone once.
static func request(host: Node, done: Callable) -> void:
	if granted():
		done.call(true)
		return
	asked += 1
	if test_answer != "":
		done.call(false)
		return
	if not needed() or host == null or not host.is_inside_tree():
		done.call(false)
		return
	if not _pending.is_empty():
		if Time.get_ticks_msec() - int(_pending.since) < STALE_MS and is_instance_valid(_pending.tree):
			return
		_drop()
	var tree := host.get_tree()
	var handler := func(permission: String, ok: bool):
		if not same(permission): # another permission's answer keeps waiting for ours
			return
		_drop()
		if ok:
			_release()
		done.call(ok)
	_pending = {"tree": tree, "handler": handler, "since": Time.get_ticks_msec()}
	tree.on_request_permissions_result.connect(handler)
	if test_platform != "":
		test_requested.append(PERMISSION)
		return
	var result: Variant = OS.request_permission(PERMISSION)
	if result == true: # already granted: the engine emits no signal then
		_drop()
		done.call(true)


# Closes the recorder the engine opened on its own when the permission was accepted (nothing of ours can be recording yet). The first call only
# brings AudioServer's flag in line with the open recorder (its error, "already in use", is the expected answer), so that the second one closes it.
static func _release() -> void:
	if test_platform != "":
		test_released += 1
		return
	AudioServer.set_input_device_active(true)
	AudioServer.set_input_device_active(false)


static func _drop() -> void:
	if _pending.is_empty():
		return
	var tree: Object = _pending.tree
	if is_instance_valid(tree) and tree.on_request_permissions_result.is_connected(_pending.handler):
		tree.on_request_permissions_result.disconnect(_pending.handler)
	_pending = {}
