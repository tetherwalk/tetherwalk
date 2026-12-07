# SPDX-License-Identifier: GPL-3.0-or-later

# SCons profile of Tetherwalk's size-optimised Godot 4.7.2 Android export template. build-android.sh passes it as
# `scons profile=<this file>`; the same options can be typed on the scons command line instead.
#
# Every feature switched off was checked against portal/project/:
# no 3D node, no physics or navigation node, no XR; images are PNG only (rom_cover.gd writes them, Image.load_from_file reads them);
# no audio file (alerts.gd builds AudioStreamWAV tones, main.gd feeds an AudioStreamGenerator); no WebSocket, WebRTC, ENet, UPnP or
# high-level multiplayer (relay.gd and obs_server.gd use plain TCP); no camera feed, video, noise, JSON-RPC or visual shader.
# Kept on purpose:
#   gdscript; regex (portal.gd, settings.gd, saves_screen.gd, report_bundle.gd); zip (report_bundle.gd: ZIPPacker, ZIPReader);
#   mbedtls (Crypto in relay.gd, HashingContext, TLS); freetype and text_server_adv (fonts, shaping, line breaking: the stock text
#   server, so text lays out exactly as today); svg (the default theme's icons are SVG strings: without the module they are blank);
#   glslang, vulkan and opengl3 (the Mobile renderer compiles its shaders at run time; OpenGL is its fallback on old phones);
#   advanced GUI (FileDialog, PopupMenu, OptionButton, TextEdit, SpinBox, TabContainer are used).

platform = "android"
target = "template_release"
arch = "arm64"

# What the official templates are built with: no debug symbols, Swappy frame pacing (needs misc/scripts/install_swappy_android.py).
# LTO stays "auto", which Godot 4.7's platform/android/detect.py turns into "none" for Android, as in the official build.
production = True
optimize = "size"

disable_3d = True
disable_physics_2d = True
disable_physics_3d = True
disable_navigation_2d = True
disable_navigation_3d = True
disable_xr = True
brotli = False  # WOFF2 fonts only; the portal ships none

# Modules the portal does not use (modules/<name>/; editor-only ones such as cvtt, betsy or xatlas_unwrap are never in a template)
module_astcenc_enabled = False
module_basis_universal_enabled = False
module_bcdec_enabled = False
module_bmp_enabled = False
module_camera_enabled = False
module_csg_enabled = False
module_dds_enabled = False
module_enet_enabled = False
module_etcpak_enabled = False
module_fbx_enabled = False
module_gltf_enabled = False
module_godot_physics_2d_enabled = False
module_godot_physics_3d_enabled = False
module_gridmap_enabled = False
module_hdr_enabled = False
module_interactive_music_enabled = False
module_jolt_physics_enabled = False
module_jpg_enabled = False
module_jsonrpc_enabled = False
module_ktx_enabled = False
module_meshoptimizer_enabled = False
module_mobile_vr_enabled = False
module_mp3_enabled = False
module_msdfgen_enabled = False
module_multiplayer_enabled = False
module_navigation_2d_enabled = False
module_navigation_3d_enabled = False
module_noise_enabled = False
module_ogg_enabled = False
module_openxr_enabled = False
module_raycast_enabled = False
module_text_server_fb_enabled = False
module_tga_enabled = False
module_theora_enabled = False
module_tinyexr_enabled = False
module_upnp_enabled = False
module_vhacd_enabled = False
module_visual_shader_enabled = False
module_vorbis_enabled = False
module_webp_enabled = False
module_webrtc_enabled = False
module_websocket_enabled = False
module_webxr_enabled = False
