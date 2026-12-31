# SPDX-License-Identifier: GPL-3.0-or-later

@tool
extends EditorPlugin

const LuaBundle := preload("res://addons/local_hotspot/lua_bundle.gd")

var export_plugin: AndroidExport


func _enter_tree() -> void:
	export_plugin = AndroidExport.new()
	add_export_plugin(export_plugin)


func _exit_tree() -> void:
	remove_export_plugin(export_plugin)


class AndroidExport extends EditorExportPlugin:
	func _get_name() -> String:
		return "LocalHotspot"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		return PackedStringArray(["local_hotspot/bin/local_hotspot.aar"])

	# ZXing's QR scan screen, fetched by Gradle from Maven Central. Keep the versions in step with the pinned files
	# portal/export.sh compiles against.
	func _get_android_dependencies(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		return PackedStringArray(["com.journeyapps:zxing-android-embedded:4.3.0", "com.google.zxing:core:3.5.3"])

	# Invitation links (invite_link.gd): "tetherwalk://join#..." opens the app. In every build: a game on a virtual network has a link too.
	# A link to an online room in a build that does not offer them opens the app, which says so (lobby_play.gd open_invite).
	func _get_android_manifest_activity_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
		return """<intent-filter>
	<action android:name="android.intent.action.VIEW" />
	<category android:name="android.intent.category.DEFAULT" />
	<category android:name="android.intent.category.BROWSABLE" />
	<data android:scheme="tetherwalk" android:host="join" />
</intent-filter>
<intent-filter android:autoVerify="true">
	<action android:name="android.intent.action.VIEW" />
	<category android:name="android.intent.category.DEFAULT" />
	<category android:name="android.intent.category.BROWSABLE" />
	<data android:scheme="https" />
	<data android:host="tetherwalk.com" />
	<data android:path="/join" />
	<data android:path="/join/" />
</intent-filter>
"""

	func _export_begin(features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
		if features.has("android"):
			var lua := ProjectSettings.globalize_path("res://").path_join("../../lua").simplify_path()
			for rel in LuaBundle.files(lua):
				add_file("res://lua_bundle".path_join(rel), FileAccess.get_file_as_bytes(lua.path_join(rel)), false)
