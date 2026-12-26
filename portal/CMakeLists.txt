# The portal's GDExtension: libmgba (static, with Lua scripting) + libopus (static, the voice chat's codec) + WebRTC's AEC3 and NS (static, its echo canceller and noise suppressor) + Monocypher (the voice chat's encryption) + godot-cpp -> portal/project/bin/.
# Configured by portal/build.sh, which passes the paths of the fetched sources and of the libraries it built.
cmake_minimum_required(VERSION 3.17)
project(mgba_godot LANGUAGES C CXX)

# godot-cpp derives the library suffix from the system processor, not just -arch.
if(APPLE)
    if(NOT CMAKE_SYSTEM_NAME STREQUAL "Darwin" OR NOT CMAKE_HOST_SYSTEM_NAME STREQUAL "Darwin"
       OR NOT CMAKE_HOST_SYSTEM_PROCESSOR STREQUAL "arm64" OR NOT CMAKE_SYSTEM_PROCESSOR STREQUAL "arm64"
       OR NOT CMAKE_OSX_ARCHITECTURES STREQUAL "arm64")
        message(FATAL_ERROR "The portal supports only native macOS arm64 on Apple platforms (set CMAKE_OSX_ARCHITECTURES=arm64)")
    endif()
endif()

set(GODOTCPP_DIR "" CACHE PATH "godot-cpp source")
set(MGBA_SRC "" CACHE PATH "mGBA source")
set(MGBA_BUILD "" CACHE PATH "mGBA build tree (libmgba.a and include/mgba/flags.h)")
set(LUA_SRC "" CACHE PATH "Lua src/ (headers)")
set(LUA_LIB "" CACHE FILEPATH "liblua54.a")
set(OPUS_INCLUDE "" CACHE PATH "libopus include/ (opus.h)")
set(OPUS_LIB "" CACHE FILEPATH "libopus.a")
set(MONOCYPHER_SRC "" CACHE PATH "Monocypher src/ (monocypher.c and monocypher.h: the voice chat's encryption, compiled into the extension)")
set(APM_SRC "" CACHE PATH "webrtc-audio-processing's webrtc/ (the voice chat's echo canceller, AEC3)")

file(GLOB AEC3_FILES "${APM_SRC}/modules/audio_processing/aec3/*.cc")
list(FILTER AEC3_FILES EXCLUDE REGEX "_(avx2|neon|unittest)\\.cc$")
file(GLOB NS_FILES "${APM_SRC}/modules/audio_processing/ns/*.cc")
list(FILTER NS_FILES EXCLUDE REGEX "_unittest\\.cc$")
list(APPEND AEC3_FILES ${NS_FILES} "${APM_SRC}/common_audio/third_party/ooura/fft_size_256/fft4g.cc")
list(APPEND AEC3_FILES
    "${APM_SRC}/api/audio/echo_canceller3_config.cc"
    "${APM_SRC}/modules/audio_processing/audio_buffer.cc"
    "${APM_SRC}/modules/audio_processing/high_pass_filter.cc"
    "${APM_SRC}/modules/audio_processing/splitting_filter.cc"
    "${APM_SRC}/modules/audio_processing/three_band_filter_bank.cc"
    "${APM_SRC}/modules/audio_processing/logging/apm_data_dumper.cc"
    "${APM_SRC}/modules/audio_processing/utility/cascaded_biquad_filter.cc"
    "${APM_SRC}/common_audio/audio_util.cc"
    "${APM_SRC}/common_audio/channel_buffer.cc"
    "${APM_SRC}/common_audio/resampler/push_sinc_resampler.cc"
    "${APM_SRC}/common_audio/resampler/sinc_resampler.cc"
    "${APM_SRC}/common_audio/signal_processing/splitting_filter.c"
    "${APM_SRC}/common_audio/third_party/ooura/fft_size_128/ooura_fft.cc"
    "${APM_SRC}/rtc_base/checks.cc"
    "${APM_SRC}/rtc_base/experiments/field_trial_parser.cc"
    "${APM_SRC}/rtc_base/memory/aligned_malloc.cc"
    "${APM_SRC}/rtc_base/platform_thread_types.cc"
    "${APM_SRC}/rtc_base/race_checker.cc"
    "${APM_SRC}/system_wrappers/source/cpu_features.cc")
string(TOLOWER "${CMAKE_SYSTEM_PROCESSOR}" AEC3_CPU)
if(AEC3_CPU MATCHES "aarch64|arm64")
    list(APPEND AEC3_FILES
        "${APM_SRC}/common_audio/resampler/sinc_resampler_neon.cc"
        "${APM_SRC}/common_audio/third_party/ooura/fft_size_128/ooura_fft_neon.cc") # AEC3's own NEON code sits inside its plain .cc files
else()
    list(APPEND AEC3_FILES
        "${APM_SRC}/common_audio/resampler/sinc_resampler_sse.cc"
        "${APM_SRC}/common_audio/third_party/ooura/fft_size_128/ooura_fft_sse2.cc")
    # chosen at run time; last in the list, so a shared inline function never comes from an object compiled for AVX2
    file(GLOB AEC3_AVX2 "${APM_SRC}/modules/audio_processing/aec3/*_avx2.cc")
    list(APPEND AEC3_AVX2 "${APM_SRC}/common_audio/resampler/sinc_resampler_avx2.cc")
    set_source_files_properties(${AEC3_AVX2} PROPERTIES COMPILE_OPTIONS "-mavx2;-mfma")
    list(APPEND AEC3_FILES ${AEC3_AVX2})
endif()
add_library(aec3 STATIC ${AEC3_FILES})
target_include_directories(aec3 BEFORE PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/src/aec3_shim" "${APM_SRC}")
target_compile_definitions(aec3 PUBLIC NDEBUG WEBRTC_APM_DEBUG_DUMP=0 RTC_DISABLE_LOGGING RTC_DISABLE_METRICS RTC_DISABLE_CHECK_MSG=1)
target_compile_options(aec3 PRIVATE -w -ffunction-sections -fdata-sections)
# 2.1 forgets a few standard headers that other toolchains pull in by themselves
target_compile_options(aec3 PUBLIC "$<$<COMPILE_LANGUAGE:CXX>:SHELL:-include cstdint -include cstring -include memory>")
set_target_properties(aec3 PROPERTIES CXX_STANDARD 17 CXX_VISIBILITY_PRESET hidden C_VISIBILITY_PRESET hidden POSITION_INDEPENDENT_CODE ON)
if(WIN32)
    target_compile_definitions(aec3 PUBLIC WEBRTC_WIN NOMINMAX _USE_MATH_DEFINES WIN32_LEAN_AND_MEAN __STDC_FORMAT_MACROS=1)
elseif(ANDROID)
    target_compile_definitions(aec3 PUBLIC WEBRTC_POSIX WEBRTC_LINUX WEBRTC_ANDROID WEBRTC_ARCH_ARM64 WEBRTC_HAS_NEON)
    target_link_libraries(aec3 PUBLIC log)
elseif(APPLE)
    target_compile_definitions(aec3 PUBLIC WEBRTC_POSIX WEBRTC_MAC WEBRTC_ARCH_ARM64 WEBRTC_HAS_NEON)
else()
    target_compile_definitions(aec3 PUBLIC WEBRTC_POSIX WEBRTC_LINUX)
endif()
if(NOT AEC3_CPU MATCHES "aarch64|arm64")
    target_compile_definitions(aec3 PUBLIC WEBRTC_ENABLE_AVX2)
endif()

add_subdirectory("${GODOTCPP_DIR}" godot-cpp)

add_library(mgba_godot SHARED src/mgba_core.cpp src/game_clip.cpp src/sync_file.c src/voice_codec.cpp src/voice_crypto.cpp src/voice_echo.cpp src/voice_echo_bench.cpp "${MONOCYPHER_SRC}/monocypher.c" "${MONOCYPHER_SRC}/optional/monocypher-ed25519.c")
target_include_directories(mgba_godot PRIVATE "${MGBA_SRC}/include" "${MGBA_BUILD}/include" "${MGBA_SRC}/src" "${LUA_SRC}" "${OPUS_INCLUDE}" "${MONOCYPHER_SRC}")
# the same feature defines libmgba was compiled with (its headers change shape with them)
target_compile_definitions(mgba_godot PRIVATE BUILD_STATIC ENABLE_SCRIPTING M_CORE_GB M_CORE_GBA USE_DEBUGGERS USE_LUA)
target_link_libraries(mgba_godot PRIVATE godot-cpp aec3 "${MGBA_BUILD}/libmgba.a" "${LUA_LIB}" "${OPUS_LIB}")
if(WIN32)
    target_compile_definitions(mgba_godot PRIVATE _WIN32_WINNT=0x0600)
    target_link_libraries(mgba_godot PRIVATE ws2_32 shlwapi ole32 uuid shell32)
    # one self-contained DLL: no libc++/libunwind DLLs next to it
    target_link_options(mgba_godot PRIVATE -static -s)
elseif(APPLE)
    # libmgba's mCoreConfigPortablePath uses CFBundle and CFURL.
    target_link_libraries(mgba_godot PRIVATE "-framework CoreFoundation")
elseif(UNIX AND NOT ANDROID)
    # Linux: the C++ runtime inside the .so (nothing to install next to Godot); libmgba needs pthreads, dl and libm
    target_link_libraries(mgba_godot PRIVATE pthread dl m)
    target_link_options(mgba_godot PRIVATE -static-libstdc++ -static-libgcc -s)
elseif(ANDROID)
    # Android: the NDK links its C++ runtime statically by default (c++_static); bionic has pthreads and sockets
    target_link_options(mgba_godot PRIVATE -s)
endif()
get_target_property(GODOTCPP_SUFFIX godot-cpp GODOTCPP_SUFFIX)
set(OUT "${CMAKE_CURRENT_SOURCE_DIR}/project/bin")
set_target_properties(mgba_godot PROPERTIES
    CXX_STANDARD 17
    CXX_VISIBILITY_PRESET hidden
    PREFIX "lib"
    OUTPUT_NAME "mgba_godot${GODOTCPP_SUFFIX}"
    LIBRARY_OUTPUT_DIRECTORY "$<1:${OUT}>"
    RUNTIME_OUTPUT_DIRECTORY "$<1:${OUT}>")
