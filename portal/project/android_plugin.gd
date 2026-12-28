# SPDX-License-Identifier: GPL-3.0-or-later

# What the Android plugin (LocalHotspot) can do. The engine hands a plugin over as a JNISingleton, whose has_method() knows nothing of its
# Java methods and answers false for every one of them; has_java_method() is the one that knows. A check's stand-in is a plain object.
extends RefCounted


## True when `plugin` has the method `name`: a Java method of the real plugin, or a script method of a stand-in
static func has(plugin: Object, name: String) -> bool:
	if plugin == null:
		return false
	if plugin.has_method("has_java_method") and plugin.call("has_java_method", name):
		return true
	return plugin.has_method(name)
