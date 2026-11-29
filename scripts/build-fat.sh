#!/usr/bin/env bash
# Build a 6-arch universal Quakespasm binary by composing the existing
# per-target builds with `lipo`.
#
# Output: build/quakespasm-fat — a Mach-O universal binary with six slices:
# ppc750 (G3), ppc7400 (G4 + AltiVec), ppc970 (G5), i386, x86_64 and arm64 (the
# last optional). dyld picks the slice per host CPU subtype, so one
# Quakespasm.app runs on G3 Panther through Apple Silicon.
#
# usage: scripts/build-fat.sh
# pre:   a build host reachable and claimable, with the 10.3.9 SDK and gcc-4.0
# post:  build/quakespasm-{g3,g4,g5,lion,i386,fat} all present; fat is the deliverable
#
# Strategy (docs/research/fat-binary-feasibility.md §7): claim one build host, run
# scripts/build.sh for g3, g4, g5, lion, i386 serially (parallel builds race on the
# host's one Quake/ tree), then `lipo -create` them into one fat.
#
# Why not Apple's single-pass `gcc -arch ppc -arch x86_64 ...`:
#   - Three different SDKs (10.3.9, 10.4u, Lion default); gcc only
#     supports one -isysroot per invocation.
#   - Two different compilers (gcc-4.0 for PPC, clang for x86_64).
#   - __ALTIVEC__ macro must be set for ppc7400 only, not ppc750.
#   See feasibility doc §7 for the full enumeration.

set -euo pipefail
SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
. "$("$REPO_ROOT/scripts/shared.sh" --resolve source-stamp.sh)"
. "$REPO_ROOT/scripts/source-stamp-excludes.sh"
cd "$REPO_ROOT"

# One port release label for every slice (overridable via the environment).
export QS_PORT_VERSION="${QS_PORT_VERSION:-$(git -C "$REPO_ROOT" describe --tags --match 'v[0-9]*' --always --dirty 2>/dev/null || echo unknown)}"
echo "[build-fat] stamping port version: $QS_PORT_VERSION"

# Slices this script builds on the build host, and the Mach-O arch name each must
# show in the fat header. arm64 is appended below when present.
SLICES="g3 g4 g5 lion i386"
slice_arch() {
  case "$1" in
    g3) echo ppc750 ;; g4) echo ppc7400 ;; g5) echo ppc970 ;;
    lion) echo x86_64 ;; i386) echo i386 ;; arm64) echo arm64 ;;
  esac
}

# Claim ONE build host for the whole run: the slices accumulate in its
# oldmac/quakespasm/src/Quake/ tree and lipo runs there.
. "$REPO_ROOT/scripts/claim-build-host.sh"
claim_build_host "quakespasm build-fat" || exit 1
REMOTE_TMP=""   # lipo scratch dir on the build host; removed by the EXIT trap, success or not
_cleanup() {
  if [ -n "$REMOTE_TMP" ]; then
        ssh $SSH_OPTS "$BUILD_HOST" "rm -rf '$REMOTE_TMP'" >/dev/null 2>&1 ||
      echo "[build-fat] warn: could not remove $REMOTE_TMP on $BUILD_HOST" >&2
  fi
  release_build_host
}
trap _cleanup EXIT
# build.sh must not re-claim the host this script already holds.
export QS_BUILD_HOST_PRECLAIMED=1

n=0
for t in $SLICES; do
	n=$((n + 1))
	echo "[build-fat] sub-build $n: $t"
	scripts/build.sh "$t"
	[ -x "build/quakespasm-$t" ] || { echo "[build-fat] sub-build $t produced no build/quakespasm-$t" >&2; exit 1; }
done

# What the source looks like RIGHT NOW. Every slice we fuse must have been built
# from exactly this. Computed once; the slices above were just rebuilt from it.
WANT_STAMP="$(source_stamp_compute "$REPO_ROOT" "$SOURCE_STAMP_EXCLUDES")"
echo "[build-fat] source stamp $(printf %s "$WANT_STAMP" | cut -c1-12)"

# Check every slice's stamp, rebuilt ones included: the check is worthless if it
# only runs on the slice we already suspect.
for arch in $SLICES; do
  got="$(source_stamp_read "$REPO_ROOT/build/stamps/$arch")"
  if [ "$got" != "$WANT_STAMP" ]; then
    echo "[build-fat] $arch was built from different source than this tree" >&2
    echo "[build-fat]   want $WANT_STAMP" >&2
    echo "[build-fat]   got  ${got:-<no stamp>}" >&2
    exit 1
  fi
done
echo "[build-fat] slices match the source"

# arm64 is the one slice the build host cannot build (Xcode 4.6 predates it): it
# comes from scripts/build-arm64.sh on an Apple Silicon Mac, so it is optional
# here. Absent = Rosetta 2 on Apple Silicon, not a fault. Present but STALE is a
# hard failure: it would silently ship Apple Silicon a different game (issue #16).
if [ -x "build/quakespasm-arm64" ]; then
  got="$(source_stamp_read "$REPO_ROOT/build/stamps/arm64")"
  if [ "$got" != "$WANT_STAMP" ]; then
    echo "[build-fat] arm64 slice is STALE: built from different source than the other slices." >&2
    echo "[build-fat]   want $WANT_STAMP" >&2
    echo "[build-fat]   got  ${got:-<no stamp>}" >&2
    echo "[build-fat]   Rebuild it: scripts/build-arm64.sh   (run on an Apple Silicon Mac)" >&2
    exit 1
  fi
  SLICES="$SLICES arm64"
  echo "[build-fat] arm64 slice present and built from this source, it WILL be included"
else
  echo "[build-fat] arm64 slice absent, fusing without it (Apple Silicon runs x86_64 under Rosetta 2)."
  echo "[build-fat]   To include it: run scripts/build-arm64.sh on an Apple Silicon Mac first."
fi

# lipo runs on the build host (a Linux orchestrator has none): send the slices
# over, lipo there, scp the fat back. Lion's lipo can WRITE a correct fat with
# arm64 though it cannot name that slice; the check below uses macho-archs.sh.
echo "[build-fat] lipo -create on $BUILD_HOST"
REMOTE_TMP="$(ssh $SSH_OPTS "$BUILD_HOST" 'mktemp -d /tmp/qs-fat.XXXXXX')"
SLICE_PATHS=""
SLICE_NAMES=""
for a in $SLICES; do
  SLICE_PATHS="$SLICE_PATHS build/quakespasm-$a"
  SLICE_NAMES="$SLICE_NAMES quakespasm-$a"
done
scp -q $SSH_OPTS $SLICE_PATHS "$BUILD_HOST:$REMOTE_TMP/" >/dev/null
ssh $SSH_OPTS "$BUILD_HOST" "cd '$REMOTE_TMP' && \
  lipo -create$SLICE_NAMES -output quakespasm-fat && \
  lipo -info quakespasm-fat"
scp -q $SSH_OPTS "$BUILD_HOST:$REMOTE_TMP/quakespasm-fat" build/quakespasm-fat

# Verify the fuse HERE, not on Lion: Lion's lipo cannot name an arm64 slice and
# this box's lipo cannot name a PowerPC one, so read the fat header directly.
echo "[build-fat] slices in the fused binary (verified on this box):"
FAT_ARCHS=$(scripts/macho-archs.sh build/quakespasm-fat)
echo "$FAT_ARCHS"
for a in $SLICES; do
  want="$(slice_arch "$a")"
  case " $FAT_ARCHS " in
    *" $want "*) ;;
    *) echo "[build-fat] fuse lost the $a slice ($want)" >&2; exit 1 ;;
  esac
done

echo "[build-fat] sanity:"
file build/quakespasm-fat
echo "[build-fat] OK - build/quakespasm-fat ready"
