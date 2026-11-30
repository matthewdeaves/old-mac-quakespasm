#!/usr/bin/env bash
# build-arm64.sh: build the arm64 (Apple Silicon) slice.
#
# This one runs on an Apple Silicon Mac with Xcode, not on an Intel Lion mini:
# Lion's Xcode 4.6 toolchain predates arm64 by seven years and cannot target
# it at all, so unlike the other five slices this cannot be a `build.sh`
# target: build.sh rsyncs to the mini and compiles there. From the Linux box,
# scripts/arm64-lease.sh runs it on a leased Apple Silicon VM (docs/RELEASE.md).
#
# usage: scripts/build-arm64.sh
# env:   QS_SOURCE_STAMP  the source stamp to record, computed beforehand on the
#                         Linux box over the full tree (scripts/arm64-bundle.sh).
#                         Set on a leased VM that has no build-host checkout; unset,
#                         the stamp is computed here over this tree.
# post:  build/quakespasm-arm64 present, ad-hoc signed, arm64-only
#
# The arm64 slice is the ONLY one that links SDL2 rather than SDL 1.2.
# SDL 1.2 upstream never produced an arm64 build, so there is no SDL 1.2 to
# link (docs/adr/0003). Each slice of a fat Mach-O carries its own
# LC_LOAD_DYLIB, so this changes nothing for the other four.
#
# SDL2 is a vendored, prebuilt dylib (MacOSX/codecs/lib/libSDL2.dylib +
# headers at MacOSX/codecs/include/SDL2/), not a Framework: built once from
# the same pinned libsdl.org 2.32.4 source + sha256 halflife/quake2/quake3
# verify against upstream tag retro/arm64-base (#61), packaged the same way
# this port already vendors its codec dylibs (@executable_path/<name>.dylib
# install name, picked up by deploy.sh/make-dmg.sh's existing *.dylib glob)
# rather than hand-rolling a multi-arch .framework bundle CLI-side for the
# one slice that needs it. Until #61, this linked the upstream-prebuilt
# MacOSX/SDL2.framework (2.0.22) instead.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"
if [ -z "${QS_SOURCE_STAMP:-}" ]; then
  # shellcheck source=/dev/null
  . "$("$REPO_ROOT/scripts/shared.sh" --resolve source-stamp.sh)"
  . "$REPO_ROOT/scripts/source-stamp-excludes.sh"
fi

if [ "$(uname -m)" != "arm64" ]; then
  echo "[build-arm64] this box is $(uname -m), not arm64." >&2
  echo "[build-arm64] the arm64 slice must be built on an Apple Silicon Mac." >&2
  exit 1
fi

export QS_PORT_VERSION="${QS_PORT_VERSION:-$(git -C "$REPO_ROOT" describe --tags --match 'v[0-9]*' --always --dirty 2>/dev/null || echo unknown)}"

VMIN=11.0
# 11.0 rather than 10.x: there is no arm64 Mac that shipped earlier, so a
# lower deployment target would only be a fiction. It also keeps the vendored
# SDL2 build's own minimum (built at the same 11.0 floor) satisfied.

echo "[build-arm64] compile (vmin=$VMIN, SDL2, port version $QS_PORT_VERSION)"

cd Quake
make -f Makefile.darwin clean >/dev/null 2>&1 || true

# Arch flags go through CPUFLAGS, never CFLAGS. Makefile.darwin declares
# `CFLAGS ?= -Wall -MMD` and then appends to it (-DUSE_SDL2, the codec
# defines, the framework paths); a CFLAGS set on the make command line wins
# over those `+=` lines and silently drops every one of them. The first
# attempt at this build did exactly that and linked against the SDL 1.2 API.
#
# SDL_CFLAGS/SDL_LIBS are passed whole, not via SDL_FRAMEWORK_PATH: a
# command-line-set make variable locks out every `+=` to that name inside
# Makefile.darwin (GNU Make's override rule), so this replaces the
# Makefile's own Framework-linking lines entirely rather than adding to
# them. -DNO_SDL_CONFIG keeps quakedef.h/miniz.h on the <SDL2/SDL.h>
# angle-bracket include path (the same macro the Framework build relied on
# for that); the vendored headers at MacOSX/codecs/include/SDL2 are laid
# out the same way `configure --prefix=X && make install` would produce.
# The dylib's own install name (set once, when it was vendored) is what
# ends up in quakespasm's LC_LOAD_DYLIB -- no post-link install_name_tool
# rewrite needed, unlike the old Framework path.
make -f Makefile.darwin MACH_TYPE=arm64 -j"$(sysctl -n hw.ncpu)" \
  USE_SDL2=1 \
  CC=clang \
  QS_PORT_VERSION="$QS_PORT_VERSION" \
  CPUFLAGS="-arch arm64 -mmacosx-version-min=$VMIN -O2" \
  LDFLAGS="-arch arm64 -mmacosx-version-min=$VMIN" \
  SDL_CFLAGS="-D_GNU_SOURCE=1 -D_THREAD_SAFE -DNO_SDL_CONFIG -I../MacOSX/codecs/include" \
  SDL_LIBS="-L../MacOSX/codecs/lib -lSDL2 -Wl,-framework,Cocoa"

cd "$REPO_ROOT"
mkdir -p build
mv Quake/quakespasm build/quakespasm-arm64

# Makefile.darwin runs `strip -S` as its last step, which invalidates any
# signature. arm64 is the one architecture where that is fatal rather than
# cosmetic: the kernel refuses to exec an unsigned or badly-signed arm64
# binary and the process dies on SIGKILL with no diagnostic. Re-sign ad-hoc
# AFTER the strip, and verify rather than trusting the exit code.
codesign --force --sign - build/quakespasm-arm64
codesign --verify --verbose=1 build/quakespasm-arm64

GOT=$(lipo -archs build/quakespasm-arm64)
[ "$GOT" = "arm64" ] || { echo "[build-arm64] expected arm64, got '$GOT'" >&2; exit 1; }

echo "[build-arm64] OK: build/quakespasm-arm64 ($GOT, signed)"
file build/quakespasm-arm64

# --- source stamp ------------------------------------------------------------
# This is the stamp that actually matters. arm64 is the only slice build-fat.sh
# never rebuilds, so it is the only one that can be older than the source the
# other five came from. That is issue #16.
#
# This driver compiles IN PLACE and rsyncs nothing, so there is no transferred
# file set to fingerprint. The stamp is therefore defined over the source tree,
# which is the same tree build.sh sends to the mini for the other five slices.
# A transfer-based stamp would have had no definition for the one slice the
# whole check exists for.
#
# Written last, after the codesign and lipo assertions, so a slice that failed
# either leaves no stamp.
STAMP_DIR="$REPO_ROOT/build/stamps/arm64"
mkdir -p "$STAMP_DIR"
if [ -n "${QS_SOURCE_STAMP:-}" ]; then
  printf '%s\n' "$QS_SOURCE_STAMP" > "$STAMP_DIR/SOURCE-STAMP"
else
  source_stamp_write "$STAMP_DIR" "$(source_stamp_compute "$REPO_ROOT" "$SOURCE_STAMP_EXCLUDES")"
fi
echo "[build-arm64] source stamp $(head -n1 "$STAMP_DIR/SOURCE-STAMP" | cut -c1-12) → build/stamps/arm64"
