#!/bin/sh
# Starts Tetherwalk from its own folder. What this system lacks is named first: in the terminal and, for a double click,
# in a window where the desktop already has a program that shows one.
# export.sh fills in the words between @ signs, which shellcheck reads as they stand:
# shellcheck disable=SC2194,SC2195,SC2145
cd "$(dirname "$0")" || exit 1

window=1
for a in "$@"; do [ "$a" != --headless ] || window=0; done

# no_window <messages>: a window program says it never reached the display
no_window() {
  case $1 in *'open display'*|*'connect to display'*|*'initialize GTK'*) return 0 ;; esac
  return 1
}
# popup <text>: with the first of these that is installed and does not fail. Status 1 of the first two is the player
# closing the window, so no second one follows it, unless they also end with 1 without a window: their messages tell.
popup() {
  if command -v zenity >/dev/null 2>&1; then
    noise=$(zenity --error --no-markup --width=480 --title=Tetherwalk --text="$1" 2>&1 >/dev/null)
    case $? in 0|5) return ;; 1) no_window "$noise" || return 0 ;; esac
  fi
  if command -v kdialog >/dev/null 2>&1; then
    noise=$(kdialog --title Tetherwalk --error "$1" 2>&1 >/dev/null)
    case $? in 0) return ;; 1) no_window "$noise" || return 0 ;; esac
  fi
  if command -v xmessage >/dev/null 2>&1; then
    xmessage -center "$1" && return
  fi
  if command -v notify-send >/dev/null 2>&1; then
    notify-send Tetherwalk "$1"
  fi
}
# say <line>...: in the terminal, and keeps the text for a window. Without a display no window program is run at all.
say() {
  printf '%s\n' "$@" >&2
  text=$(printf '%s\n' "$@")
  [ "$window" = 1 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]
}
refuse() {
  ! say "$@" || popup "$text" >/dev/null 2>&1
  exit 1
}
# the window of a warning stays beside the start, which does not wait for it
warn() {
  ! say "$@" || popup "$text" </dev/null >/dev/null 2>&1 &
}

# the processor this package was built for, the number a translator registers for its programs, and translators by name
case @ARCH@ in
  arm64) cpus='64-bit ARM processors' elf=b700 translators='qemu-aarch64 qemu-aarch64-static' ;;
  *) cpus='64-bit Intel and AMD processors' elf=3e00 translators='box64 FEXInterpreter FEX qemu-x86_64 qemu-x86_64-static' ;;
esac
machine=$(uname -m 2>/dev/null)
foreign=
case @ARCH@:$machine in
  *: | x86_64:x86_64 | x86_64:amd64 | arm64:aarch64 | arm64:arm64) ;;
  *) foreign=1 ;;
esac

if [ -n "$foreign" ]; then
  # Another processor. A translator the kernel knows (box64, FEX, qemu) starts the program as if it were its own: say
  # nothing. It brings its own libraries, so none of the checks below holds here.
  if ! grep -q "^magic 7f454c46.\{28\}$elf" /proc/sys/fs/binfmt_misc/* 2>/dev/null; then
    # refuse only when a translator can be ruled out: the kernel's list is there to read (not so in some containers)
    # and neither the loader of this package nor a translator is installed
    doubt=
    [ -e /proc/sys/fs/binfmt_misc/register ] || doubt=1
    [ ! -e @LOADER@ ] || doubt=1
    for t in $translators; do ! command -v "$t" >/dev/null 2>&1 || doubt=1; done
    why="this computer's processor is $machine, and this download is for $cpus."
    [ -n "$doubt" ] ||
      refuse "Tetherwalk cannot start: $why" "No translator for it (such as box64, FEX or qemu) was found on this system."
    warn "Tetherwalk: $why" "It starts only if a translator such as box64, FEX or qemu runs it."
  fi
else
  # the program is built for glibc: without its loader the shell only answers "not found"
  [ -e @LOADER@ ] ||
    refuse "Tetherwalk cannot start: this system has no glibc loader (@LOADER@)." \
      "It needs a 64-bit Linux with glibc 2.31 or newer. Alpine and other musl systems are not supported."

  # The window and the graphics come from the system's own libraries. A missing one is only reported, never a refusal:
  # the list of the linker cache does not know every place a library can live.
  have=
  [ "$window" = 0 ] || have=$(ldconfig -p 2>/dev/null || /sbin/ldconfig -p 2>/dev/null)
  if [ -n "$have" ]; then
    # in the linker cache, or in a folder of LD_LIBRARY_PATH, where the loader looks too and the cache knows nothing
    has() {
      case $have in *"$1 "*) return 0 ;; esac
      (IFS=':;'; set -f; for d in ${LD_LIBRARY_PATH:-}; do [ ! -e "${d:-.}/$1" ] || exit 0; done; exit 1)
    }
    missing=
    if [ -z "${WAYLAND_DISPLAY:-}" ] || ! has libwayland-client.so.0; then
      for lib in libX11.so.6 libXcursor.so.1 libXinerama.so.1 libXrandr.so.2 libXi.so.6; do
        has "$lib" || missing="$missing $lib"
      done
    fi
    has libGL.so.1 || has libEGL.so.1 || has libvulkan.so.1 || missing="$missing libGL.so.1"
    [ -z "$missing" ] ||
      warn "Tetherwalk: this system seems to lack:$missing" \
        "If the game does not open, install them with your package manager (they belong to the X11 and OpenGL packages) and start it again."
  fi
fi

exec ./Tetherwalk.@ARCH@ @LAUNCH@"$@"
