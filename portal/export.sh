#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

# Exports the portal, headless. Nothing here is committed (portal/dist/ is git-ignored).
# Usage: sh portal/export.sh            Windows: portal/dist/Tetherwalk/ with the executable, the extension DLL, the lua/
#                                       folder (the client, without its tests) and the licences. Needs sh portal/build.sh.
#        sh portal/export.sh --android  Android: portal/dist/android/Tetherwalk.apk (arm64-v8a, release engine, signed
#                                       with a local debug key; with --release, with the release keystore from TETHERWALK_KEYSTORE*) and the licences. Needs sh portal/build.sh --android. First run downloads JDK 17 (pinned,
#                                       SHA-256 checked) and Gradle's dependencies.
#        sh portal/export.sh --android --voice-test the voice test APK (portal/dist/android-voice/Tetherwalk-voice-test.apk, same package as the release): voice and online rooms on,
#                                       RECORD_AUDIO, COOP_VOICE_TEST_RELAY as the default relay.
#        sh portal/export.sh --linux  Linux x86_64: portal/dist/linux/Tetherwalk/. Needs sh portal/build-linux-portable.sh.
#        sh portal/export.sh --linux-arm64 Linux arm64, only when asked for (no release takes it): portal/dist/linux-arm64/Tetherwalk/
#                                       (or COOP_ARM64_OUT, an absolute path ending in /Tetherwalk). Needs sh portal/build-linux-portable.sh --arm64;
#                                       the smoke test runs under qemu-aarch64 (COOP_ARM64_SYSROOT, default /usr/aarch64-linux-gnu).
# Both need the Godot 4.7.2 export templates. Variables: GODOT (the console executable), ANDROID_HOME, JAVA17_HOME,
# COOP_GODOT_ANDROID_SO (--android: a size-optimised libgodot_android.so built by tools/godot-template/build-android.sh, packed
# instead of the stock engine; unset = the stock engine).
set -eu

P=$(cd "$(dirname "$0")" && pwd)
ROOT=$(dirname "$P")
# Host: Windows (Git Bash: cygpath, WinGet paths, .exe/.bat tools) or Linux (cross-builds both targets, no Windows machine needed).
# Linux defaults, all overridable: GODOT=godot on the PATH, TEMPLATES=~/.local/share/godot/export_templates/4.7.2.stable,
# ANDROID_HOME=~/Android/Sdk, JAVA17_HOME=~/.local/opt/jdk-17.
if [ "$(uname -s)" = Linux ]; then
  HOSTWIN=0
  EXE='' BAT='' CPSEP=: # tool suffixes and the javac classpath separator
  GODOT=${GODOT:-$(command -v godot || true)}
  TEMPLATES=${TEMPLATES:-$HOME/.local/share/godot/export_templates/4.7.2.stable}
  DEPS="${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/deps"
  cw() { printf '%s' "$1"; } # a path as the tools want it: unchanged on Linux
else
  HOSTWIN=1
  EXE=.exe BAT=.bat CPSEP=";"
  W=$(cygpath -u "${LOCALAPPDATA:-C:/Users/$USERNAME/AppData/Local}")/Microsoft/WinGet/Packages
  GODOT=${GODOT:-$W/GodotEngine.GodotEngine_Microsoft.Winget.Source_8wekyb3d8bbwe/Godot_v4.7.2-stable_win64_console.exe}
  TEMPLATES=$(cygpath -u "${APPDATA:-C:/Users/$USERNAME/AppData/Roaming}")/Godot/export_templates/4.7.2.stable
  DEPS="$P/.deps"
  cw() { cygpath -w "$1"; }
fi
# --release (after --android): sign with the release keystore from the environment instead of the dev debug key (step 3 below)
RELEASE_SIGNING=0
[ "${2:-}" != "--release" ] || RELEASE_SIGNING=1
# --voice-test (after --android): the voice test APK, for test phones only. A second export preset ("Android voice test": the SAME
# package id, label and debug key as the release, so it installs as an update and keeps the data, plus RECORD_AUDIO) plus two edits made for this export and put back after it (the same trap
# as the version code): beta_scope.gd's ONLINE_ROOMS_OFFERED true (online rooms and the Voice section appear) and portal.gd's default relay
# address (COOP_VOICE_TEST_RELAY, falling back to the older COOP_V7_RELAY, default this machine's first LAN address on port 7777). The shipped release (preset "Android") has no RECORD_AUDIO.
VOICE_TEST=0
[ "${2:-}" != "--voice-test" ] && [ "${3:-}" != "--voice-test" ] || VOICE_TEST=1

[ -x "$GODOT" ] || { echo "missing Godot: $GODOT (set GODOT)" >&2; exit 1; }
for f in mgba-0.10.5/LICENSE mgba-0.10.5.tar.gz lua-5.4.7/src/lua.h godot-cpp-godot-4.5-stable/LICENSE.md opus-1.6.1/COPYING monocypher-4.0.2/LICENCE.md webrtc-audio-processing-2.1/webrtc/LICENSE webrtc-audio-processing-2.1/webrtc/PATENTS mgba-0.10.5/res/licenses/blip_buf.txt mgba-0.10.5/res/licenses/inih.txt; do
  [ -f "$DEPS/$f" ] || { echo "missing $DEPS/$f: run sh portal/build.sh --fetch" >&2; exit 1; }
done

# licences into $1/licenses and the notice into $1: mGBA (MPL 2.0, with its source) and the two libraries its build always compiles in, blip_buf (LGPL 2.1) and inih (BSD-3), Lua and godot-cpp (MIT), libopus (BSD-3), Monocypher (BSD-2 or CC0), WebRTC's AEC3 and NS (BSD-3, its patent grant and the FFTs inside it), Godot (MIT,
# from the engine itself), Pixelify Sans (SIL OFL 1.1, the OBS view's pixel font), Atkinson Hyperlegible Next (SIL OFL 1.1, the UI font), Noto Sans (SIL OFL 1.1, its Cyrillic fallback), Noto Sans CJK KR (SIL OFL 1.1, its Korean fallback)
licences() {
  mkdir -p "$1/licenses"
  cp "$DEPS/mgba-0.10.5/LICENSE" "$1/licenses/mGBA-LICENSE-MPL-2.0.txt"
  cp "$DEPS/mgba-0.10.5.tar.gz" "$1/licenses/mgba-0.10.5-source.tar.gz"
  cp "$DEPS/mgba-0.10.5/res/licenses/blip_buf.txt" "$1/licenses/blip_buf-LICENSE-LGPL-2.1.txt"
  cp "$DEPS/mgba-0.10.5/res/licenses/inih.txt" "$1/licenses/inih-LICENSE-BSD-3.txt"
  sed -n '/^\* Copyright (C) 1994-2024/,/^\*\*\*\*\*/p' "$DEPS/lua-5.4.7/src/lua.h" | sed 's/^\* \{0,1\}//' >"$1/licenses/Lua-LICENSE-MIT.txt"
  cp "$DEPS/godot-cpp-godot-4.5-stable/LICENSE.md" "$1/licenses/godot-cpp-LICENSE-MIT.txt"
  cp "$DEPS/opus-1.6.1/COPYING" "$1/licenses/Opus-LICENSE-BSD-3.txt"
  cp "$DEPS/monocypher-4.0.2/LICENCE.md" "$1/licenses/Monocypher-LICENCE-BSD-2-or-CC0.txt"
  cp "$DEPS/webrtc-audio-processing-2.1/webrtc/LICENSE" "$1/licenses/WebRTC-LICENSE-BSD-3.txt"
  cp "$DEPS/webrtc-audio-processing-2.1/webrtc/PATENTS" "$1/licenses/WebRTC-PATENTS.txt"
  cp "$DEPS/webrtc-audio-processing-2.1/webrtc/common_audio/third_party/ooura/LICENSE" "$1/licenses/Ooura-FFT-LICENSE.txt"
  "$GODOT" --headless --path "$P/project" --script res://dump_licenses.gd -- "$1/licenses/Godot-LICENSE.txt" >/dev/null 2>&1
  cp "$P/project/obs/pixelify-sans-OFL.txt" "$1/licenses/Pixelify-Sans-OFL.txt"
  cp "$P/licenses/OFL-AtkinsonHyperlegibleNext.txt" "$1/licenses/OFL-AtkinsonHyperlegibleNext.txt"
  cp "$P/licenses/OFL-NotoSans.txt" "$1/licenses/OFL-NotoSans.txt"
  cp "$P/licenses/OFL-NotoSansCJK.txt" "$1/licenses/OFL-NotoSansCJK.txt"
  cp "$P/licenses/Apache-2.0.txt" "$1/licenses/Apache-2.0.txt"
  cp "$P/licenses/SameBoy-LICENSE-Expat.txt" "$1/licenses/SameBoy-LICENSE-Expat.txt"
  cp "$P/licenses/xBR-LICENSE-MIT.txt" "$1/licenses/xBR-LICENSE-MIT.txt"
  cp "$P/NOTICE.txt" "$1/NOTICE.txt"
  for f in mGBA-LICENSE-MPL-2.0.txt blip_buf-LICENSE-LGPL-2.1.txt inih-LICENSE-BSD-3.txt Lua-LICENSE-MIT.txt godot-cpp-LICENSE-MIT.txt Opus-LICENSE-BSD-3.txt Monocypher-LICENCE-BSD-2-or-CC0.txt WebRTC-LICENSE-BSD-3.txt WebRTC-PATENTS.txt Ooura-FFT-LICENSE.txt Godot-LICENSE.txt Pixelify-Sans-OFL.txt OFL-AtkinsonHyperlegibleNext.txt OFL-NotoSans.txt OFL-NotoSansCJK.txt Apache-2.0.txt SameBoy-LICENSE-Expat.txt xBR-LICENSE-MIT.txt; do
    [ -s "$1/licenses/$f" ] || { echo "empty licence file: $f" >&2; exit 1; }
  done
}

# The version the app shows (Settings > About, the lobby footer, the report's manifest): "<commits> <short hash>" in project/build.txt,
# which the presets' include_filter packs. Written for the export only and removed after it (git-ignored); a run from the source tree has none.
# COOP_BUILD_REV: the revision whose commit count is the build number (default HEAD), e.g. main's tip when this branch carries extra commits.
REV=${COOP_BUILD_REV:-HEAD}
BUILD=$(git -C "$ROOT" rev-list --count "$REV")
printf '%s %s\n' "$BUILD" "$(git -C "$ROOT" rev-parse --short "$REV")" >"$P/project/build.txt"
# Self-update source (only when COOP_UPDATE_SOURCE (local|github|supabase) and COOP_UPDATE_URL are both set,
# project/update.txt ("<source> <url>") is packed so the build knows where to look; with neither, the build carries no address at all and the
# update check stays off (the player's cfg can still set it). Never a key: [portal] update_key is the player's own cfg.
if [ -n "${COOP_UPDATE_SOURCE:-}" ] && [ -n "${COOP_UPDATE_URL:-}" ]; then
  printf '%s %s\n' "$COOP_UPDATE_SOURCE" "$COOP_UPDATE_URL" >"$P/project/update.txt"
fi
# Settings > About shows the notices from inside the app: NOTICE.txt and the licence texts are packed under res://notices/ (the presets'
# include_filter), made for the export only and removed after it (git-ignored). The mGBA source tarball stays beside the app only: it is
# large, and NOTICE.txt gives its public address.
notices_into_app() {
  nt=$(mktemp -d)
  licences "$nt"
  rm -rf "$P/project/notices"
  mkdir -p "$P/project/notices/licenses"
  cp "$nt/NOTICE.txt" "$P/project/notices/NOTICE.txt"
  cp "$nt"/licenses/*.txt "$P/project/notices/licenses/"
  rm -rf "$nt"
  [ -s "$P/project/notices/NOTICE.txt" ] && [ -s "$P/project/notices/licenses/mGBA-LICENSE-MPL-2.0.txt" ] || { echo "the notices for the app are empty" >&2; exit 1; }
}
trap 'rm -f "$P/project/build.txt" "$P/project/update.txt"; rm -rf "$P/project/notices"' EXIT
notices_into_app

# ---- Android ---------------------------------------------------------------------------------------------------------
if [ "${1:-}" = "--android" ]; then
  SO=libmgba_godot.android.template_release.arm64.so
  OUT="$P/dist/android"
  PRESET_NAME=Android APK_NAME=Tetherwalk.apk
  if [ "$VOICE_TEST" = 1 ]; then OUT="$P/dist/android-voice" PRESET_NAME="Android voice test" APK_NAME=Tetherwalk-voice-test.apk; fi
  if [ "$HOSTWIN" = 1 ]; then SDK=${ANDROID_HOME:-$(cygpath -u "${LOCALAPPDATA:-C:/Users/$USERNAME/AppData/Local}")/Android/Sdk}; else SDK=${ANDROID_HOME:-$HOME/Android/Sdk}; fi
  BT="$SDK/build-tools/35.0.1"
  [ -f "$P/project/bin/$SO" ] || { echo "missing the Android extension: run sh portal/build.sh --android" >&2; exit 1; }
  [ -f "$TEMPLATES/android_source.zip" ] || { echo "missing the Android build template: $TEMPLATES/android_source.zip" >&2; exit 1; }
  [ -x "$BT/aapt$EXE" ] || { echo "missing Android build-tools 35.0.1 in $SDK (set ANDROID_HOME)" >&2; exit 1; }

  # JDK 17: Gradle 8.11 (Godot's build template) runs on Java 17-23 and a JRE cannot compile. JAVA17_HOME, else this
  # pinned Temurin, fetched once into portal/.deps/.
  if [ "$HOSTWIN" = 1 ]; then JDK=${JAVA17_HOME:-$DEPS/jdk-17.0.20.1+1}; else JDK=${JAVA17_HOME:-$HOME/.local/opt/jdk-17}; fi
  if [ "$HOSTWIN" = 0 ]; then
    [ -x "$JDK/bin/javac" ] || { echo "missing JDK 17: $JDK (set JAVA17_HOME)" >&2; exit 1; }
  elif [ ! -x "$JDK/bin/javac.exe" ]; then
    zip="$DEPS/OpenJDK17U-jdk_x64_windows_hotspot_17.0.20.1_1.zip"
    sum=e53a79c3c3d86865bd7e787903884331068e71321714ffd44f145785affc7cb0
    if [ ! -f "$zip" ] || ! echo "$sum  $zip" | sha256sum -c - >/dev/null 2>&1; then
      curl -fsSL -o "$zip" "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.20.1%2B1/OpenJDK17U-jdk_x64_windows_hotspot_17.0.20.1_1.zip"
    fi
    echo "$sum  $zip" | sha256sum -c - >/dev/null || { echo "SHA-256 of the JDK zip differs from the expected one" >&2; exit 1; }
    (cd "$DEPS" && unzip -q -o "$zip")
  fi

  # 1. the LocalHotspot plugin as an AAR (javac + jar: a library with one class needs no Gradle project of its own),
  #    compiled against android.jar and the godot-lib of the same build template
  if [ "$HOSTWIN" = 1 ]; then H="$P/.build/android/hotspot"; else H="${COOP_PORTAL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/coop-portal}/export-android/hotspot"; fi
  rm -rf "$H" && mkdir -p "$H/classes" "$H/aar"
  (cd "$H" && unzip -q -o -j "$TEMPLATES/android_source.zip" libs/release/godot-lib.template_release.aar && unzip -q -o godot-lib.template_release.aar classes.jar)
  # ZXing (Apache-2.0): the QR scan screen, only to compile against. The APK gets the real libraries from Gradle (the
  # dependencies named in addons/local_hotspot/plugin.gd), so these files are not packed into ours. SHA-256 pinned.
  ZX="$DEPS/zxing"
  mkdir -p "$ZX" "$H/zxing"
  cp="$(cw "$SDK/platforms/android-35/android.jar")${CPSEP}$(cw "$H/classes.jar")"
  while read -r path ext sum; do
    f="$ZX/$(basename "$path").$ext"
    if [ ! -f "$f" ] || ! echo "$sum  $f" | sha256sum -c - >/dev/null 2>&1; then
      curl -fsSL -o "$f" "https://repo1.maven.org/maven2/$path.$ext"
    fi
    echo "$sum  $f" | sha256sum -c - >/dev/null || { echo "SHA-256 of $f differs from the expected one" >&2; exit 1; }
    if [ "$ext" = aar ]; then unzip -q -o -p "$f" classes.jar >"$H/zxing/$(basename "$path").jar"; else cp "$f" "$H/zxing/$(basename "$path").jar"; fi
    cp="$cp${CPSEP}$(cw "$H/zxing/$(basename "$path").jar")"
  done <<EOF
com/google/zxing/core/3.5.3/core-3.5.3 jar 8d8064c1636fdaef7189dd9055c7d59950a8940a12f2293956446ec3c109fd82
com/journeyapps/zxing-android-embedded/4.3.0/zxing-android-embedded-4.3.0 aar 4ab03353127c34e55cbb80fbc9a34031decbcfb1ec5e8f991944d2d494621a33
EOF
  "$JDK/bin/javac" -nowarn --release 17 -d "$(cw "$H/classes")" \
    -cp "$cp" \
    "$(cw "$P/android/local_hotspot/src/com/tetherwalk/localhotspot/LocalHotspot.java")" 2>"$H/javac.log" \
    || { cat "$H/javac.log"; exit 1; }
  "$JDK/bin/jar" cf "$(cw "$H/aar/classes.jar")" -C "$(cw "$H/classes")" .
  cp "$P/android/local_hotspot/AndroidManifest.xml" "$H/aar/AndroidManifest.xml"
  : >"$H/aar/R.txt"
  mkdir -p "$P/project/addons/local_hotspot/bin"
  rm -f "$P/project/addons/local_hotspot/bin/local_hotspot.aar"
  (cd "$H/aar" && "$JDK/bin/jar" cfM "$(cw "$P/project/addons/local_hotspot/bin/local_hotspot.aar")" AndroidManifest.xml classes.jar R.txt)

  # 2. Godot's Gradle build template (portal/project/android/, git-ignored), told to build on the JDK, without a daemon
  "$GODOT" --headless --path "$P/project" --import >/dev/null 2>&1 || true
  # (installed the way the editor does it: --install-android-build-template alone opens the editor and never returns)
  if [ ! -f "$P/project/android/build/build.gradle" ]; then
    mkdir -p "$P/project/android/build"
    (cd "$P/project/android/build" && unzip -q -o "$TEMPLATES/android_source.zip")
    printf '4.7.2.stable' >"$P/project/android/.build_version"
    : >"$P/project/android/build/.gdignore"
  fi
  props="$P/project/android/build/gradle.properties"
  grep -q '^org.gradle.java.home' "$props" || printf '\norg.gradle.java.home=%s\norg.gradle.daemon=false\n' "$(if [ "$HOSTWIN" = 1 ]; then cygpath -m "$JDK"; else printf %s "$JDK"; fi)" >>"$props"
  # NIGHT-apk: classes.dex compressed too. With minSdk 29 AGP stores it uncompressed (6.6 MB); deflated it is 2.3 MB. The native
  # libraries are compressed by the preset (gradle_build/compress_native_libraries=true: 75 MB stored, 25 MB deflated).
  gradle="$P/project/android/build/build.gradle"
  grep -q 'NIGHT-apk' "$gradle" || printf '\n// Tetherwalk (portal/export.sh, NIGHT-apk): compressed classes.dex for a smaller download\nandroid { packagingOptions { dex { useLegacyPackaging true } } }\n' >>"$gradle"
  # The engine: the stock one from the build template every time (so an earlier custom engine never lingers), or COOP_GODOT_ANDROID_SO
  # put in its place inside godot-lib's AAR (the Java side of that AAR is the same 4.7.2 source, so only the native library changes).
  AAR="$P/project/android/build/libs/release/godot-lib.template_release.aar"
  (cd "$P/project/android/build/libs/release" && unzip -q -o -j "$TEMPLATES/android_source.zip" libs/release/godot-lib.template_release.aar)
  if [ -n "${COOP_GODOT_ANDROID_SO:-}" ]; then
    [ -f "$COOP_GODOT_ANDROID_SO" ] || { echo "COOP_GODOT_ANDROID_SO names no file: $COOP_GODOT_ANDROID_SO" >&2; exit 1; }
    grep -aq '4\.7\.2\.stable' "$COOP_GODOT_ANDROID_SO" || { echo "COOP_GODOT_ANDROID_SO is not a Godot 4.7.2 engine" >&2; exit 1; }
    E="$P/.build/android/engine"
    rm -rf "$E" && mkdir -p "$E/jni/arm64-v8a"
    cp "$COOP_GODOT_ANDROID_SO" "$E/jni/arm64-v8a/libgodot_android.so"
    "$JDK/bin/jar" ufM "$(cw "$AAR")" -C "$(cw "$E")" jni/arm64-v8a/libgodot_android.so
    echo "engine: custom $(sha256sum "$COOP_GODOT_ANDROID_SO" | cut -d' ' -f1) ($(wc -c <"$COOP_GODOT_ANDROID_SO") bytes)"
  else
    echo "engine: stock Godot 4.7.2"
  fi

  # 3. the signing key. Two modes:
  #    - dev build (default): the debug keystore, ONE per machine, outside every worktree, so each export signs with the same key and
  #      Android accepts the update (a new key means uninstalling, which wipes saves, ROM and pairing). Created only if missing,
  #      never overwritten, never committed. COOP_ANDROID_KEYSTORE moves it. The release engine is a third of the size and faster
  #      than the debug one, which matters for emulation on a phone.
  #    - release build (--release, used by the publish step): the release keystore, read from the environment only
  #      (TETHERWALK_KEYSTORE, TETHERWALK_KEY_ALIAS, TETHERWALK_KEYSTORE_PASSWORD, optional TETHERWALK_KEY_PASSWORD, default = the
  #      store password). Missing = stop; there is no fallback to the debug key. No value is printed or written anywhere.
  #      It is created outside the repository.
  if [ "$RELEASE_SIGNING" = 1 ]; then
    for v in TETHERWALK_KEYSTORE TETHERWALK_KEY_ALIAS TETHERWALK_KEYSTORE_PASSWORD; do
      eval "val=\${$v:-}"
      [ -n "$val" ] || { echo "release signing: $v is not set ; refusing to fall back to the debug key" >&2; exit 1; }
    done
    [ -f "$TETHERWALK_KEYSTORE" ] || { echo "release signing: TETHERWALK_KEYSTORE does not point to a file" >&2; exit 1; }
    GODOT_ANDROID_KEYSTORE_RELEASE_PATH=$(cw "$TETHERWALK_KEYSTORE")
    GODOT_ANDROID_KEYSTORE_RELEASE_USER=$TETHERWALK_KEY_ALIAS
    GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD=${TETHERWALK_KEY_PASSWORD:-$TETHERWALK_KEYSTORE_PASSWORD}
    echo "signing: release keystore (alias $TETHERWALK_KEY_ALIAS)"
  else
    KS=$HOME/.android-keys/coop-portal-debug.keystore # the key every delivered APK carries, where this machine holds it
    [ -f "$KS" ] || KS=$HOME/.android/coop-portal-debug.keystore
    KS=${COOP_ANDROID_KEYSTORE:-$KS}
    if [ ! -f "$KS" ]; then
      mkdir -p "$(dirname "$KS")"
      "$JDK/bin/keytool" -genkeypair -noprompt -keystore "$(cw "$KS")" -storepass android -keypass android \
        -alias androiddebugkey -dname "CN=Android Debug,O=Android,C=US" -keyalg RSA -keysize 2048 -validity 10000 >/dev/null 2>&1
    fi
    GODOT_ANDROID_KEYSTORE_RELEASE_PATH=$(cw "$KS")
    GODOT_ANDROID_KEYSTORE_RELEASE_USER=androiddebugkey
    GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD=android
    echo "signing: DEBUG key (dev build; not for publishing)"
  fi
  JAVA_HOME=$(cw "$JDK")
  [ "$HOSTWIN" = 1 ] || PATH="$JDK/bin:$PATH" # apksigner (a shell script on Linux) runs `java` from the PATH
  export PATH
  if [ "$HOSTWIN" = 0 ]; then
    # Godot on Linux reads the JDK and the SDK from its editor settings (an empty java_sdk_path fails the export), so the export
    # runs with a throw-away config dir that names them; the user's own editor settings are not touched.
    XDG_CONFIG_HOME="$P/dist/.godot-config"
    rm -rf "$XDG_CONFIG_HOME" && mkdir -p "$XDG_CONFIG_HOME/godot"
    printf '[gd_resource type="EditorSettings" format=3]\n\n[resource]\nexport/android/java_sdk_path = "%s"\nexport/android/android_sdk_path = "%s"\n' "$JDK" "$SDK" >"$XDG_CONFIG_HOME/godot/editor_settings-4.7.tres"
    export XDG_CONFIG_HOME
  fi
  export GODOT_ANDROID_KEYSTORE_RELEASE_PATH GODOT_ANDROID_KEYSTORE_RELEASE_USER GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD JAVA_HOME

  # 4. the export (Gradle runs inside it; the first time it downloads Gradle, the Android plugin and SDK 36 pieces)
  # Each build gets a higher version code (the commit count) so Android always sees it as an update. The preset is
  # patched only for the export and put back afterwards. The version name keeps the preset's release version in front.
  PRESETS="$P/project/export_presets.cfg"
  cp "$PRESETS" "$PRESETS.bak"
  trap 'mv "$PRESETS.bak" "$PRESETS"; rm -f "$P/project/build.txt"; [ ! -f "$P/project/beta_scope.gd.bak" ] || mv "$P/project/beta_scope.gd.bak" "$P/project/beta_scope.gd"; [ ! -f "$P/project/portal.gd.bak" ] || mv "$P/project/portal.gd.bak" "$P/project/portal.gd"' EXIT
  if [ "$VOICE_TEST" = 1 ]; then
    RELAY=${COOP_VOICE_TEST_RELAY:-${COOP_V7_RELAY:-$(hostname -I | cut -d' ' -f1):7777}}
    cp "$P/project/beta_scope.gd" "$P/project/beta_scope.gd.bak"
    cp "$P/project/portal.gd" "$P/project/portal.gd.bak"
    sed -i 's/^const ONLINE_ROOMS_OFFERED := false/const ONLINE_ROOMS_OFFERED := true/' "$P/project/beta_scope.gd"
    sed -i "s/^const DEFAULT_SERVER := .*/const DEFAULT_SERVER := \"$RELAY\"/" "$P/project/portal.gd"
    grep -q '^const ONLINE_ROOMS_OFFERED := true' "$P/project/beta_scope.gd" && grep -q "^const DEFAULT_SERVER := \"$RELAY\"" "$P/project/portal.gd" \
      || { echo "the voice-test edits did not apply" >&2; exit 1; }
    echo "voice test build: online rooms and voice on, relay $RELAY"
  fi
  sed -i -e "s/^version\/code=.*/version\/code=$BUILD/"     -e "s/^version\/name=\"\(.*\)\"/version\/name=\"\1 build $BUILD ($(git -C "$ROOT" rev-parse --short HEAD))\"/" "$PRESETS"
  rm -rf "$OUT" && mkdir -p "$OUT"
  "$GODOT" --headless --path "$P/project" --export-release "$PRESET_NAME" "../dist/$(basename "$OUT")/$APK_NAME" >"$P/dist/export-android.log" 2>&1 || true
  mv "$PRESETS.bak" "$PRESETS" && rm -f "$P/project/build.txt"
  for f in beta_scope portal; do [ ! -f "$P/project/$f.gd.bak" ] || mv "$P/project/$f.gd.bak" "$P/project/$f.gd"; done
  trap - EXIT
  APK="$OUT/$APK_NAME"
  [ -f "$APK" ] || { tail -40 "$P/dist/export-android.log"; echo "the export produced no APK; see $P/dist/export-android.log" >&2; exit 1; }

  # 5. what is inside: the arm64 extension, the plugin, the client, the permissions
  files=$(unzip -l "$APK")
  perms=$("$BT/aapt$EXE" dump permissions "$APK")
  for want in "lib/arm64-v8a/$SO" "lua_bundle/coop_main.lua" "lua_bundle/lib/coop.lua" "lua_bundle/data/bpes/stub.lua" "lua_bundle/data/bpes/names.lua" "lua_bundle/data/bpre/stub.lua" "lua_bundle/data/bpre/names.lua" "lua_bundle/data/bpge/stub.lua" "lua_bundle/data/bpge/names.lua" "lua_bundle/data/bpef/stub.lua" "lua_bundle/data/bped/stub.lua" "lua_bundle/data/bpei/stub.lua"; do
    echo "$files" | grep -q "$want" || { echo "the APK lacks $want" >&2; exit 1; }
  done
  for want in INTERNET ACCESS_WIFI_STATE CHANGE_WIFI_STATE CHANGE_NETWORK_STATE CHANGE_WIFI_MULTICAST_STATE NEARBY_WIFI_DEVICES ACCESS_FINE_LOCATION REQUEST_INSTALL_PACKAGES; do
    echo "$perms" | grep -q "android.permission.$want" || { echo "the APK lacks the permission $want" >&2; exit 1; }
  done
  "$BT/aapt$EXE" dump xmltree "$APK" AndroidManifest.xml | grep -q "org.godotengine.plugin.v2.LocalHotspot" \
    || { echo "the APK does not register the LocalHotspot plugin" >&2; exit 1; }
  "$BT/aapt$EXE" dump xmltree "$APK" AndroidManifest.xml | grep -q 'android:scheme.*"tetherwalk"' \
    || { echo "the APK does not open invitation links (tetherwalk://join)" >&2; exit 1; }
  # NIGHT-apk: the engine, the extension and the dex are deflated in the APK (stored, the APK is about 85 MB instead of about 30)
  for want in "lib/arm64-v8a/libgodot_android.so" "lib/arm64-v8a/$SO" classes.dex; do
    unzip -v "$APK" "$want" | grep -q " Defl:" || { echo "the APK stores $want uncompressed" >&2; exit 1; }
  done
  # RECORD_AUDIO only where voice is on: the voice test APK holds it, the release APK never does
  if [ "$VOICE_TEST" = 1 ]; then
    echo "$perms" | grep -q "android.permission.RECORD_AUDIO" || { echo "the voice test APK lacks RECORD_AUDIO" >&2; exit 1; }
  else
    ! echo "$perms" | grep -q "android.permission.RECORD_AUDIO" || { echo "the release APK must not hold RECORD_AUDIO" >&2; exit 1; }
  fi
  "$BT/apksigner$BAT" verify "$(cw "$APK")" >/dev/null || { echo "the APK signature does not verify" >&2; exit 1; }
  "$BT/aapt$EXE" dump badging "$APK" | grep -q "versionCode='$BUILD'" || { echo "the APK's version code is not $BUILD" >&2; exit 1; }
  echo "$BUILD" >"$OUT/BUILD"
  licences "$OUT"
  echo "exported: $APK"
  ls -l "$APK"
  exit 0
fi

# ---- Linux -----------------------------------------------------------------------------------------------------------
# portal/dist/linux/Tetherwalk/: the x86_64 executable (the .pck embedded), the extension .so next to it, lua/ and the licences,
# the same layout as the Windows folder. A Linux host runs the export's own smoke test (headless), so the build is checked here.
if [ "${1:-}" = "--linux" ] || [ "${1:-}" = "--linux-arm64" ]; then
  [ "$HOSTWIN" = 0 ] || { echo "the Linux export needs a Linux host" >&2; exit 1; }
  if [ "$1" = "--linux-arm64" ]; then
    ARCH=arm64 PRESET_NAME="Linux arm64" LOG=export-linux-arm64.log SELFCFG=selftest-linux-arm64.cfg
    OUT=${COOP_ARM64_OUT:-$P/dist/linux-arm64/Tetherwalk}
    case $OUT in /*/Tetherwalk) ;; *) echo "COOP_ARM64_OUT must be an absolute path ending in /Tetherwalk" >&2; exit 1 ;; esac
    EXPORT_TO="$OUT/Tetherwalk.arm64"
    BUILDER="sh portal/build-linux-portable.sh --arm64"
    LAUNCH='--rendering-method gl_compatibility --rendering-driver opengl3_es ' # the GPUs of small arm64 boards: OpenGL ES 3, no Vulkan
    # readelf reads any architecture; the host's objdump may not
    symbols() { readelf -W --dyn-syms "$1"; }
  else
    ARCH=x86_64 PRESET_NAME=Linux LOG=export-linux.log SELFCFG=selftest-linux.cfg
    OUT="$P/dist/linux/Tetherwalk"
    EXPORT_TO=../dist/linux/Tetherwalk/Tetherwalk.x86_64
    BUILDER="sh portal/build-linux-portable.sh" LAUNCH=''
    symbols() { objdump -T "$1"; }
  fi
  SO=libmgba_godot.linux.template_release.$ARCH.so
  [ -f "$P/project/bin/$SO" ] || { echo "missing the extension: run $BUILDER" >&2; exit 1; }
  [ -f "$TEMPLATES/linux_release.$ARCH" ] || { echo "missing export templates: $TEMPLATES" >&2; exit 1; }
  # a library built on a new host links new glibc symbols and fails to load on older distributions: it must come from
  # sh portal/build-linux-portable.sh (glibc 2.31). COOP_LINUX_MAX_GLIBC overrides the limit for a deliberate newer floor.
  MAXG=${COOP_LINUX_MAX_GLIBC:-2.31}
  NEED=$(symbols "$P/project/bin/$SO" | grep -o 'GLIBC_[0-9.]*' | sed 's/GLIBC_//' | sort -uV | tail -1)
  [ "$(printf '%s\n%s\n' "$NEED" "$MAXG" | sort -V | tail -1)" = "$MAXG" ] || { echo "the extension needs glibc $NEED, newer than $MAXG: run $BUILDER" >&2; exit 1; }
  if [ "$ARCH" = x86_64 ]; then rm -rf "$P/dist/linux"; else rm -rf "$OUT"; fi
  mkdir -p "$OUT" "$P/dist"
  "$GODOT" --headless --path "$P/project" --import >/dev/null 2>&1 || true
  "$GODOT" --headless --path "$P/project" --export-release "$PRESET_NAME" "$EXPORT_TO" >"$P/dist/$LOG" 2>&1 || true
  [ -f "$OUT/Tetherwalk.$ARCH" ] || { echo "the export produced no executable; see $P/dist/$LOG" >&2; exit 1; }
  [ -f "$OUT/$SO" ] || { echo "the extension .so was not exported next to the executable; see $P/dist/$LOG" >&2; exit 1; }
  chmod +x "$OUT/Tetherwalk.$ARCH"
  cp -r "$ROOT/lua" "$OUT/lua"
  rm -rf "$OUT/lua/test"
  for want in data/stub.lua data/bpes/stub.lua data/bpes/names.lua data/bpre/stub.lua data/bpre/names.lua data/bpge/stub.lua data/bpge/names.lua data/bpre1/stub.lua data/bpre1/names.lua data/bprs/stub.lua data/bprs/names.lua data/bprf/stub.lua data/bprf/names.lua data/bprd/stub.lua data/bprd/names.lua data/bpri/stub.lua data/bpri/names.lua data/bpgi/stub.lua data/bpgi/names.lua data/bpgd/stub.lua data/bpgd/names.lua data/bpgf/stub.lua data/bpgf/names.lua data/bpgs/stub.lua data/bpgs/names.lua data/bpge1/stub.lua data/bpge1/names.lua data/bpef/stub.lua data/bped/stub.lua data/bpei/stub.lua; do [ -f "$OUT/lua/$want" ] || { echo "the export lacks lua/$want" >&2; exit 1; }; done
  licences "$OUT"
  # the player starts it by double-click or from a terminal; this launcher keeps the folder as the working directory
  LOADER=/lib64/ld-linux-x86-64.so.2
  [ "$ARCH" != arm64 ] || LOADER=/lib/ld-linux-aarch64.so.1
  sed -e "s|@ARCH@|$ARCH|g" -e "s|@LOADER@|$LOADER|g" -e "s|@LAUNCH@|$LAUNCH|g" "$P/linux-launcher.sh" >"$OUT/Tetherwalk.sh"
  chmod +x "$OUT/Tetherwalk.sh"
  SMOKE=1
  TAIL=/dist/linux/Tetherwalk/lua/coop_main.lua
  set -- # what runs the executable: nothing on a host of its own architecture
  if [ "$ARCH" = arm64 ]; then
    TAIL=/Tetherwalk/lua/coop_main.lua
    if [ "$(uname -m)" != aarch64 ]; then
      if command -v qemu-aarch64 >/dev/null 2>&1; then set -- qemu-aarch64 -L "${COOP_ARM64_SYSROOT:-/usr/aarch64-linux-gnu}"
      else SMOKE=0; echo "WARNING: the export smoke test was SKIPPED: no qemu-aarch64 (apt install qemu-user libc6-arm64-cross)" >&2; fi
    fi
  fi
  if [ "$SMOKE" = 1 ]; then
    st=$(COOP_PORTAL_CFG="$P/dist/$SELFCFG" COOP_PORTAL_SELFTEST=1 "$@" "$OUT/Tetherwalk.$ARCH" --headless 2>&1 | grep '^SELFTEST' || true)
    case "$st" in
      "SELFTEST extension=true lua=true path="*"$TAIL") ;;
      *) echo "export smoke test failed: $st" >&2; exit 1 ;;
    esac
    [ "$ARCH" != arm64 ] || echo "$st"
  fi
  echo "exported: $OUT"
  du -sh "$OUT" | cut -f1
  ls -l "$OUT"
  exit 0
fi

# ---- Windows ---------------------------------------------------------------------------------------------------------
DLL=libmgba_godot.windows.template_release.x86_64.dll
OUT="$P/dist/Tetherwalk"
[ -f "$P/project/bin/$DLL" ] || { echo "missing the extension: run sh portal/build.sh" >&2; exit 1; }
[ -f "$TEMPLATES/windows_release_x86_64.exe" ] || { echo "missing export templates: $TEMPLATES" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"
# register the extension and the scripts (a fresh clone has no .godot yet)
"$GODOT" --headless --path "$P/project" --import >/dev/null 2>&1 || true
"$GODOT" --headless --path "$P/project" --export-release "Windows Desktop" ../dist/Tetherwalk/Tetherwalk.exe >"$P/dist/export.log" 2>&1 || true
[ -f "$OUT/Tetherwalk.exe" ] || { echo "the export produced no executable; see $P/dist/export.log" >&2; exit 1; }
[ -f "$OUT/$DLL" ] || { echo "the extension DLL was not exported next to the executable; see $P/dist/export.log" >&2; exit 1; }

# the client: libmgba opens scripts by file path, so lua/ goes next to the executable, not inside the .pck
cp -r "$ROOT/lua" "$OUT/lua"
rm -rf "$OUT/lua/test"
# every supported ROM carries its own data folder (lua/data/roms.lua): a stub per ROM, or the client refuses it at install
for want in data/stub.lua data/bpes/stub.lua data/bpes/names.lua data/bpre/stub.lua data/bpre/names.lua data/bpge/stub.lua data/bpge/names.lua data/bpre1/stub.lua data/bpre1/names.lua data/bprs/stub.lua data/bprs/names.lua data/bprf/stub.lua data/bprf/names.lua data/bprd/stub.lua data/bprd/names.lua data/bpri/stub.lua data/bpri/names.lua data/bpgi/stub.lua data/bpgi/names.lua data/bpgd/stub.lua data/bpgd/names.lua data/bpgf/stub.lua data/bpgf/names.lua data/bpgs/stub.lua data/bpgs/names.lua data/bpge1/stub.lua data/bpge1/names.lua data/bpef/stub.lua data/bped/stub.lua data/bpei/stub.lua; do [ -f "$OUT/lua/$want" ] || { echo "the export lacks lua/$want" >&2; exit 1; }; done
licences "$OUT"

# smoke test of the export itself: the extension loads and the shipped client is found next to the executable
if [ "$HOSTWIN" = 1 ]; then
  st=$(COOP_PORTAL_CFG="$P/dist/selftest.cfg" COOP_PORTAL_SELFTEST=1 "$OUT/Tetherwalk.exe" --headless 2>&1 | grep '^SELFTEST' || true)
  case "$st" in
    "SELFTEST extension=true lua=true path="*"/dist/Tetherwalk/lua/coop_main.lua") ;;
    *) echo "export smoke test failed: $st" >&2; exit 1 ;;
  esac
else
  echo "WARNING: the export smoke test (runs Tetherwalk.exe) was SKIPPED: a Linux host cannot run a Windows executable; run it on Windows" >&2
fi

echo "exported: $OUT"
du -sh "$OUT" | cut -f1
ls -l "$OUT"
