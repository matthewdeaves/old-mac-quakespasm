#!/usr/bin/env bash
# arm64-bundle.sh: stage a self-contained bundle that builds the arm64 slice on a
# macOS box with Xcode and nothing else (a leased Apple Silicon VM, no internet,
# no build-host checkout). Runs on the Linux box; scripts/arm64-lease.sh ships it.
#
# usage: scripts/arm64-bundle.sh <bundle-dir> [version]
#   version  engine version label, the SAME as the other slices'
#            (default: git describe). The fuse needs one label across slices.
#
# Bundle layout:
#   src/      the tree build-arm64.sh builds, minus the stamp excludes and the
#             Windows/docs/benchmark trees the build never reads
#   STAMP     source stamp of the FULL tree, as build-fat.sh computes it
#   VERSION   the label above
#   run.sh    scripts/arm64-vm-build.sh: the one command that runs on the VM
#
# Nothing is fetched: libSDL2.dylib (2.32.4, arm64) and the codec dylibs are
# vendored in MacOSX/codecs, so the bundle needs no tarballs.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUNDLE="${1:?usage: $0 <bundle-dir> [version]}"
VERSION="${2:-$(git -C "$REPO_ROOT" describe --tags --match 'v[0-9]*' --always --dirty)}"

# shellcheck source=/dev/null
. "$("$REPO_ROOT/scripts/shared.sh" --resolve source-stamp.sh)"
. "$REPO_ROOT/scripts/source-stamp-excludes.sh"

MACHO="$("$REPO_ROOT/scripts/shared.sh" --resolve macho-archs.sh)"
SDL2_ARCHS="$(sh "$MACHO" "$REPO_ROOT/MacOSX/codecs/lib/libSDL2.dylib")" || SDL2_ARCHS=""
case " $SDL2_ARCHS " in
	*" arm64 "*) ;;
	*) echo "[arm64-bundle] vendored libSDL2.dylib has no arm64 slice (got '$SDL2_ARCHS')" >&2; exit 1 ;;
esac

STAMP="$(source_stamp_compute "$REPO_ROOT" "$SOURCE_STAMP_EXCLUDES")"
[ -n "$STAMP" ] || { echo "[arm64-bundle] empty source stamp" >&2; exit 1; }

mkdir -p "$BUNDLE/src"
# The stamp excludes plus what the arm64 build never reads. The stamp itself was
# computed above over everything, so trimming here cannot change it.
# shellcheck disable=SC2046 # the helper prints separate --exclude= words
rsync -a --delete $(source_stamp_rsync_excludes "$SOURCE_STAMP_EXCLUDES") \
	--exclude=/Windows/ --exclude=/docs/ --exclude=/analysis/ --exclude=/Linux/ \
	--exclude=/tests/ --exclude=/server/ --exclude=/Misc/ \
	"$REPO_ROOT/" "$BUNDLE/src/"
printf '%s\n' "$STAMP" > "$BUNDLE/STAMP"
printf '%s\n' "$VERSION" > "$BUNDLE/VERSION"
install -m 755 "$REPO_ROOT/scripts/arm64-vm-build.sh" "$BUNDLE/run.sh"
echo "[arm64-bundle] $BUNDLE ready: version $VERSION, stamp $(printf %s "$STAMP" | cut -c1-12), $(du -sh "$BUNDLE" | cut -f1)"
