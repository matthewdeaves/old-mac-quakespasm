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

# Resolve the port release label ONCE here and export it so all five sub-builds
# stamp the identical version into their slice (build.sh would otherwise call
# git describe per-slice — same value in practice, but pinning it is correct and
# documents intent). git describe gives "v1.9" on a tagged build, else a
# descriptive off-tag string. Overridable via the environment.
export QS_PORT_VERSION="${QS_PORT_VERSION:-$(git -C "$REPO_ROOT" describe --tags --match 'v[0-9]*' --always --dirty 2>/dev/null || echo unknown)}"
echo "[build-fat] stamping port version: $QS_PORT_VERSION"

# Claim ONE build host for the whole run. The slices accumulate in that host's
# oldmac/quakespasm/src/Quake/ tree and lipo runs there, so sub-builds must not
# drift onto different hosts. An explicit BUILD_HOST is claimed the same way.
# The nonce lets the EXIT trap's --release present the same claim as the acquire.
export BENCH_LOCK_CLAIM="${BENCH_LOCK_CLAIM:-$$.$(date +%s).${RANDOM:-0}}"
if [ -z "${BUILD_HOST:-}" ]; then
	BUILD_HOST="$(BUILD_LOCK_WAIT="${BUILD_LOCK_WAIT:-900}" \
		"$REPO_ROOT/scripts/shared.sh" pick-build-host.sh --acquire "quakespasm build-fat")" || {
		echo "[build-fat] no free build host; see scripts/shared.sh pick-build-host.sh --status" >&2
		exit 1
	}
else
	BUILD_HOST="$(BUILD_LOCK_WAIT="${BUILD_LOCK_WAIT:-900}" \
		"$REPO_ROOT/scripts/shared.sh" pick-build-host.sh --acquire-host "$BUILD_HOST" "quakespasm build-fat")" || {
		echo "[build-fat] could not claim $BUILD_HOST" >&2
		exit 1
	}
fi
export BUILD_HOST
trap '"$REPO_ROOT/scripts/shared.sh" pick-build-host.sh --release "$BUILD_HOST" >/dev/null 2>&1 || true' EXIT
echo "[build-fat] claimed build host: $BUILD_HOST (held for all five slices)"
# build.sh must not re-claim the host this script already holds.
export QS_BUILD_HOST_PRECLAIMED=1

n=0
for t in g3 g4 g5 lion i386; do
	n=$((n + 1))
	echo "[build-fat] sub-build $n/5: $t"
	scripts/build.sh "$t"
done

# All five slices present?
for arch in g3 g4 g5 lion i386; do
  if [ ! -x "build/quakespasm-$arch" ]; then
    echo "[build-fat] missing build/quakespasm-$arch — sub-build did not produce a binary" >&2
    exit 1
  fi
done

# arm64 is the ONE slice the build host cannot build: its Xcode 4.6 toolchain
# predates arm64 by seven years. It is produced separately by
# scripts/build-arm64.sh on the Apple Silicon orchestration Mac, so here it is
# OPTIONAL and picked up if present. Its absence is a Rosetta 2 downgrade on
# Apple Silicon, not a fault, and the fuse says which way it went either way
# rather than leaving it to be discovered from a lipo -archs later.
SLICES="g3 g4 g5 lion i386"

# What the source looks like RIGHT NOW. Every slice we fuse must have been built
# from exactly this. Computed once; the five slices above were just rebuilt from
# it, so this is also what their own stamps must say.
WANT_STAMP="$(source_stamp_compute "$REPO_ROOT" "$SOURCE_STAMP_EXCLUDES")"
echo "[build-fat] source stamp $(printf %s "$WANT_STAMP" | cut -c1-12)"

# The five slices are rebuilt by this script every run, so a mismatch
# here means something is wrong with the build itself, not with staleness.
# Check them anyway: the check is worthless if it only runs on the slice we
# already suspect.
for arch in g3 g4 g5 lion i386; do
  got="$(source_stamp_read "$REPO_ROOT/build/stamps/$arch")"
  if [ "$got" != "$WANT_STAMP" ]; then
    echo "[build-fat] $arch was built from different source than this tree" >&2
    echo "[build-fat]   want $WANT_STAMP" >&2
    echo "[build-fat]   got  ${got:-<no stamp>}" >&2
    exit 1
  fi
done
echo "[build-fat] five slices match the source"

# arm64 is the slice this check exists for. It is built separately by
# scripts/build-arm64.sh on an Apple Silicon Mac and is the ONE slice this
# script never rebuilds, so it is the only one that can be older than the
# source. Absence is still allowed -- that is a Rosetta 2 downgrade, not a
# fault. Being present but STALE is a hard failure, because it silently ships
# Apple Silicon a different game from every other machine (issue #16).
if [ -x "build/quakespasm-arm64" ]; then
  got="$(source_stamp_read "$REPO_ROOT/build/stamps/arm64")"
  if [ "$got" != "$WANT_STAMP" ]; then
    echo "[build-fat] arm64 slice is STALE: built from different source than the other five." >&2
    echo "[build-fat]   want $WANT_STAMP" >&2
    echo "[build-fat]   got  ${got:-<no stamp>}" >&2
    echo "[build-fat]   Rebuild it: scripts/build-arm64.sh   (run on an Apple Silicon Mac)" >&2
    echo "[build-fat]   Refusing to fuse. A stale slice passes lipo -archs and the" >&2
    echo "[build-fat]   slice count, which is exactly why this check is a hash." >&2
    exit 1
  fi
  SLICES="$SLICES arm64"
  echo "[build-fat] arm64 slice present and built from this source, it WILL be included"
else
  echo "[build-fat] arm64 slice absent, fusing without it."
  echo "[build-fat]   Apple Silicon will run the x86_64 slice under Rosetta 2."
  echo "[build-fat]   To include it: run scripts/build-arm64.sh on an Apple Silicon Mac first."
fi

# lipo runs on the build host (a Linux orchestrator has none): send the slices
# over, lipo there, scp the fat back. BUILD_HOST is the host that built them.
echo "[build-fat] lipo -create on $BUILD_HOST"
SLICE_PATHS=""
SLICE_NAMES=""
for a in $SLICES; do
  SLICE_PATHS="$SLICE_PATHS build/quakespasm-$a"
  SLICE_NAMES="$SLICE_NAMES quakespasm-$a"
done

scp -q $SSH_OPTS $SLICE_PATHS "$BUILD_HOST:/tmp/" >/dev/null
# Lion's lipo can WRITE a correct fat containing arm64 even though its otool
# and install_name_tool refuse the file and it cannot name the slice (it
# prints a numeric `cputype (16777228)` instead). Writing is all that is
# needed here; the naming check below runs on this box, whose lipo is current.
ssh $SSH_OPTS "$BUILD_HOST" "cd /tmp && \
  lipo -create$SLICE_NAMES -output quakespasm-fat && \
  lipo -info quakespasm-fat"
scp -q $SSH_OPTS "$BUILD_HOST:/tmp/quakespasm-fat" build/quakespasm-fat
ssh $SSH_OPTS "$BUILD_HOST" "rm -f /tmp/quakespasm-fat$(for a in $SLICES; do printf ' /tmp/quakespasm-%s' "$a"; done)" 2>/dev/null || true

# Verify the fuse HERE, not on Lion: Lion's lipo cannot name an arm64 slice,
# and this box's lipo (Xcode/CLT 27) cannot name a PowerPC one, so read the
# fat header directly instead of trusting either.
echo "[build-fat] slices in the fused binary (verified on this box):"
FAT_ARCHS=$(scripts/macho-archs.sh build/quakespasm-fat)
echo "$FAT_ARCHS"
for a in $SLICES; do
  case $a in
    g3) want=ppc750 ;; g4) want=ppc7400 ;; g5) want=ppc970 ;;
    lion) want=x86_64 ;; i386) want=i386 ;; arm64) want=arm64 ;;
  esac
  case " $FAT_ARCHS " in
    *" $want "*) ;;
    *) echo "[build-fat] fuse lost the $a slice ($want)" >&2; exit 1 ;;
  esac
done

echo "[build-fat] sanity:"
file build/quakespasm-fat
echo "[build-fat] OK — build/quakespasm-fat ready"
