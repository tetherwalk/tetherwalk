# SPDX-License-Identifier: GPL-3.0-or-later

extends Node

const SoundPrefs := preload("res://sound_prefs.gd")
const PhoneServer := preload("res://phone_server.gd")

signal changed # a server started or stopped, a phone joined or left (the Settings row redraws)
signal phone_joined(seat: int, from: String, agent: String)

static var instance: Node = null

var servers := {} # seat -> PhoneServer


func _enter_tree() -> void:
	if is_instance_valid(instance) and instance != self:
		queue_free() # one per process: the seats a shell hosts share the first one
		return
	instance = self


## This seat's server, made on first use (off until open)
func server(seat: int) -> PhoneServer:
	if not servers.has(seat):
		var s := PhoneServer.new(seat)
		s.changed.connect(func(): changed.emit())
		s.phone_connected.connect(func(from: String, agent: String): phone_joined.emit(seat, from, agent))
		servers[seat] = s
	return servers[seat]


## Turn the seat's phone server on (a fresh token and code every time the screen opens). OK, or the Godot error; ERR_UNAVAILABLE: no private LAN address.
func open(seat: int, on_ip := "") -> int:
	var s := server(seat)
	if s.running():
		s.renew() # the screen opens again: the old link and QR die
		changed.emit()
		return OK
	return s.start(on_ip)


func close(seat: int) -> void:
	if servers.has(seat):
		(servers[seat] as PhoneServer).stop()


## The mask the phone on this seat holds now (0 when none; never makes a server)
func mask_of(seat: int) -> int:
	return (servers[seat] as PhoneServer).current_mask() if servers.has(seat) else 0


## What the seat's game shows and plays, once per emulated frame (the shell's tick calls this with the core's picture and
## sound). Does nothing, and costs nothing, while no phone is live on the seat.
func feed(seat: int, image: Image, audio: PackedVector2Array, covered := false) -> void:
	var s: PhoneServer = servers.get(seat)
	if s == null or not s.connected():
		return
	if not covered: # a panel over the game: phone_seat.gd streams the seat's view instead (the game picture would hide the panel)
		s.push_picture(image)
	s.push_sound(audio)


## True when the seat's sound is going to a phone that can play it: the seat's bus on this computer is muted meanwhile
func sound_to_phone(seat: int) -> bool:
	return servers.has(seat) and (servers[seat] as PhoneServer).connected() and (servers[seat] as PhoneServer).sound_on


## The seat's own audio bus (made on first use, routed to Master): the seat's player plays on it, so the phone's sound mutes this seat only
func bus_of(seat: int, send := SoundPrefs.GAME_BUS) -> String:
	SoundPrefs.ensure_buses()
	var n := "Seat%d" % seat
	if AudioServer.get_bus_index(n) < 0:
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, n)
	AudioServer.set_bus_send(AudioServer.get_bus_index(n), send) # a shell's seat goes on through its own P1/P2 bus
	return n


func _sync_buses() -> void:
	for seat in servers:
		var i := AudioServer.get_bus_index("Seat%d" % seat)
		if i >= 0 and AudioServer.is_bus_mute(i) != sound_to_phone(seat):
			AudioServer.set_bus_mute(i, sound_to_phone(seat))


func is_on(seat: int) -> bool:
	return servers.has(seat) and (servers[seat] as PhoneServer).running()


func _process(_delta: float) -> void:
	for s in servers.values():
		s.poll()
	_sync_buses()


func _exit_tree() -> void:
	for s in servers.values():
		s.stop()
	for seat in servers: # a seat's bus must not stay muted once the phone is gone
		var i := AudioServer.get_bus_index("Seat%d" % seat)
		if i >= 0:
			AudioServer.set_bus_mute(i, false)
	if instance == self:
		instance = null
