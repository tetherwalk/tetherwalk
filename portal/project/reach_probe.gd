# SPDX-License-Identifier: GPL-3.0-or-later

## "Does anything answer on host:port?", asked without blocking. The Lua client's socket:connect blocks the emulator, and so the app's
## main thread, until the host answers or the system gives up; on an unreachable host that is a freeze (Android: "not responding").
## The portal asks here first, one frame at a time, and only lets the client connect to a host that answered.
##   start(host, port); then poll once per frame: "" while waiting, "yes" (the port accepted a connection) or "no" (refused, no
##   route, no such name, or nothing within timeout_ms). A host name is resolved by the engine's queue, not on this thread.
extends RefCounted

var timeout_ms := 3000
var host := ""
var port := 0
var result := "" # the last verdict
var _tcp := StreamPeerTCP.new()
var _resolving := IP.RESOLVER_INVALID_ID
var _started := 0
var _busy := false


func busy() -> bool:
	return _busy


func start(h: String, p: int) -> void:
	cancel()
	host = h
	port = p
	result = ""
	_busy = true
	_started = Time.get_ticks_msec()
	if h.is_valid_ip_address():
		_open(h)
	else:
		_resolving = IP.resolve_hostname_queue_item(h)
		if _resolving == IP.RESOLVER_INVALID_ID:
			_finish("no")


func cancel() -> void:
	if _resolving != IP.RESOLVER_INVALID_ID:
		IP.erase_resolve_item(_resolving)
		_resolving = IP.RESOLVER_INVALID_ID
	_tcp.disconnect_from_host()
	_busy = false


func poll() -> String:
	if not _busy:
		return result
	if _resolving != IP.RESOLVER_INVALID_ID:
		match IP.get_resolve_item_status(_resolving):
			IP.RESOLVER_STATUS_WAITING:
				pass
			IP.RESOLVER_STATUS_DONE:
				var ip := IP.get_resolve_item_address(_resolving)
				IP.erase_resolve_item(_resolving)
				_resolving = IP.RESOLVER_INVALID_ID
				_open(ip)
			_:
				IP.erase_resolve_item(_resolving)
				_resolving = IP.RESOLVER_INVALID_ID
				_finish("no")
	elif _busy:
		_tcp.poll()
		match _tcp.get_status():
			StreamPeerTCP.STATUS_CONNECTED:
				_finish("yes")
			StreamPeerTCP.STATUS_ERROR, StreamPeerTCP.STATUS_NONE:
				_finish("no")
	if _busy and Time.get_ticks_msec() - _started > timeout_ms:
		_finish("no")
	return result


func _open(ip: String) -> void:
	if ip == "" or _tcp.connect_to_host(ip, port) != OK:
		_finish("no")


func _finish(verdict: String) -> void:
	_tcp.disconnect_from_host() # the relay sees a connection that says nothing and closes: it seats nobody
	_busy = false
	result = verdict
