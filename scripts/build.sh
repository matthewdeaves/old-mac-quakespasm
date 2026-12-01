#!/usr/bin/env bash
# Build one QuakeSpasm slice on a claimed Lion build host (an Intel mini, 10.7.5).
# - g3/g4/g5: cross-compile PPC via gcc-4.0 + the 10.3.9 SDK (g5 tuned -mcpu=970)
# - lion/i386: native clang on the Lion host (x86_64 min 10.6, i386 min 10.4)
#
# Targets name chip family + SDK, not machine identity: the one g4 binary serves
# every G4 Mac. Machine identity maps to a binary in scripts/deploy.sh.
#
# usage: scripts/build.sh <g3|g4|g5|lion|i386>   (arm64: scripts/build-arm64.sh)
# output: build/quakespasm-<target>
# env:    BUILD_HOST (ssh alias of the build host; default: claimed by
#         scripts/pick-build-host.sh). BUILD_HOSTS / BUILD_LOCK_WAIT: see there.

set -euo pipefail
SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"

TARGET="${1:?usage: $0 <g3|g4|g5|lion|i386> (arm64: scripts/build-arm64.sh)}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The rsync exclude list and the stamp written at the end both come from here,
# so they cannot drift.
# shellcheck source=/dev/null
. "$("$REPO_ROOT/scripts/shared.sh" --resolve source-stamp.sh)"
. "$REPO_ROOT/scripts/source-stamp-excludes.sh"

# Claim a build host unless build-fat.sh already holds one for all its slices.
if [ -z "${QS_BUILD_HOST_PRECLAIMED:-}" ]; then
	. "$REPO_ROOT/scripts/claim-build-host.sh"
	claim_build_host "quakespasm build.sh $TARGET" || exit 1
	trap release_build_host EXIT
fi
: "${BUILD_HOST:?build.sh: BUILD_HOST unset}"
# Source tree on the build host, relative to its $HOME. Its own src/ subdir
# because the sync below runs --delete and ~/oldmac/quakespasm also holds
# deploy-dmg.sh's incoming/ and backups/.
REMOTE_TREE="oldmac/quakespasm/src"

# Port release label stamped into the binary's version string. Computed here
# (the rsync below excludes .git); build-fat.sh exports one value for all slices.
QS_PORT_VERSION="${QS_PORT_VERSION:-$(git -C "$REPO_ROOT" describe --tags --match 'v[0-9]*' --always --dirty 2>/dev/null || echo unknown)}"

# .m-only compile flags (Makefile.darwin's OBJCFLAGS) and the final-link strip.
OBJCFLAGS=""
STRIP="strip -S"

# Intel slices: Xcode 4.6.3's clang 4.2 and ld64-136 against the real MacOSX10.10.sdk on the
# build mini, so each slice carries an honest version load command (sdk 10.10) for Developer ID
# notarisation; the floors (VMIN) are unchanged. $HOME is the build host's: SYSROOT reaches the
# remote shell inside double quotes, which expands it. INTEL_SDK_PREP runs there before make and
# writes a shadow NSObjCRuntime.h (found first via -I, outside the SDK): clang 4.2 cannot parse
# the 10.10 Foundation headers (NS_RETURNS_INNER_POINTER on @property, an ARC-only macro; this
# code is not ARC). Lion's /usr/bin install_name_tool, otool and strip predate the load commands ld64-136
# writes, so the Intel targets use Xcode's. BUGFIXES.md "Notarisation: Intel slices against the 10.10 SDK".
# shellcheck disable=SC2016
INTEL_SDK='$HOME/local/sdks/MacOSX10.10.sdk'
# shellcheck disable=SC2016
INTEL_SYSROOT='-isysroot $HOME/local/sdks/MacOSX10.10.sdk -I$HOME/oldmac/quakespasm-sdk1010-ovl'
INTEL_CC=/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang
INTEL_TOOLS=/Applications/Xcode.app/Contents/Developer/usr/bin
# shellcheck disable=SC2016
INTEL_SDK_PREP='mkdir -p "$HOME/oldmac/quakespasm-sdk1010-ovl/Foundation" && sed "s/^\(#define NS_RETURNS_INNER_POINTER\).*/\1/" "$HOME/local/sdks/MacOSX10.10.sdk/System/Library/Frameworks/Foundation.framework/Headers/NSObjCRuntime.h" > "$HOME/oldmac/quakespasm-sdk1010-ovl/Foundation/NSObjCRuntime.h"'
SDK_PREP=""
MACHO_TOOLS=/usr/bin
case "$TARGET" in
  g3|g4|g5)
    MACH_TYPE=ppc
    CC=/usr/bin/gcc-4.0
    # 10.3.9 SDK at min-10.3 for every PPC slice (issue #1): dyld grades slices
    # by CPU subtype alone, so a G4 on Panther is handed the ppc7400 slice and
    # there is no fallback to the ppc750 one. AltiVec codegen comes from -mcpu,
    # not the SDK, so nothing is lost on Tiger.
    SDK=/Developer/SDKs/MacOSX10.3.9.sdk
    VMIN=10.3
    SYSROOT="-isysroot $SDK -mmacosx-version-min=$VMIN -arch ppc"
    # -Wl,-w silences the harmless -mlong-branch warnings from the 10.3.9 SDK's crt1.o.
    EXTRA_LDFLAGS='-Wl,-w'
    case "$TARGET" in
      g3) CPUFLAGS='-mcpu=750 -O3' ;;
      # -faltivec is required because the 10.3.9 SDK's MachineExceptions.h declares
      # an AltiVec `vector` field. -isystem: <altivec.h> is a compiler header and
      # -isysroot confines the search to the SDK.
      g4) CPUFLAGS='-mcpu=7400 -faltivec -maltivec -mabi=altivec -O3 -mtune=7450 -isystem /usr/lib/gcc/powerpc-apple-darwin10/4.0.1/include' ;;
      # The 970 has AltiVec but a different pipeline, so it gets its own
      # scheduling. Apple gcc defines no __ppc970__, so -DQS_ARCH_PPC970 lets
      # host.c load the G5 autoexec baseline. -arch ppc (32-bit ABI) runs on Leopard.
      g5) CPUFLAGS='-mcpu=970 -faltivec -maltivec -mabi=altivec -O3 -DQS_ARCH_PPC970 -isystem /usr/lib/gcc/powerpc-apple-darwin10/4.0.1/include' ;;
    esac
    # BUILD_PG=1 adds -pg (gprof); run a `+timedemo demoN +quit` for a clean exit.
    if [ "${BUILD_PG:-0}" = "1" ] && [ "$TARGET" = g3 ]; then
      CPUFLAGS="$CPUFLAGS -pg"
      EXTRA_LDFLAGS="$EXTRA_LDFLAGS -pg"
      echo "[build] BUILD_PG=1: adding -pg (gprof instrumentation)"
    fi
    ;;
  lion)
    # Native x86_64 on Lion, against the real MacOSX10.10.sdk (see INTEL_* above). -Qunused-arguments silences
    # clang's noise about gcc-only flags. min-10.6, not 10.7 (issue #4): dyld
    # grades by CPU alone, so a 64-bit Intel Mac on Snow Leopard is handed this
    # slice. Built correct for 10.6, run only on 10.7: no Snow Leopard Mac to test.
    MACH_TYPE=x86_64
    CC="$INTEL_CC"
    SDK="$INTEL_SDK"
    VMIN=10.6
    CPUFLAGS='-arch x86_64 -mmacosx-version-min=10.6 -O3 -Qunused-arguments'
    EXTRA_LDFLAGS=''
    SYSROOT="$INTEL_SYSROOT"
    SDK_PREP="$INTEL_SDK_PREP"
    MACHO_TOOLS="$INTEL_TOOLS"
    STRIP="$INTEL_TOOLS/strip -S"
    ;;
  i386)
    # 32-bit-only Intel (the 2006 Core Solo/Duo Macs, up to 10.6.8). dyld never
    # hands them the x86_64 slice, so without this one they do not launch. min-10.4
    # because there is no lower Intel slice to catch a Tiger/Leopard one. Not tested
    # on hardware: no such Mac in the fleet.
    MACH_TYPE=x86
    CC="$INTEL_CC"
    SDK="$INTEL_SDK"
    VMIN=10.4
    SYSROOT="$INTEL_SYSROOT"
    SDK_PREP="$INTEL_SDK_PREP"
    MACHO_TOOLS="$INTEL_TOOLS"
    STRIP="$INTEL_TOOLS/strip -S"
    CPUFLAGS='-arch i386 -mmacosx-version-min=10.4 -O3 -Qunused-arguments'
    EXTRA_LDFLAGS=''
    ;;
  arm64)
    echo "build.sh: arm64 cannot be built here (Lion's Xcode 4.6 predates it)." >&2
    echo "build.sh: run scripts/build-arm64.sh on the Apple Silicon Mac." >&2
    exit 2
    ;;
  *)
    echo "unknown target: $TARGET (expected: g3|g4|g5|lion|i386)" >&2
    echo "  arm64 is built by scripts/build-arm64.sh, not here." >&2
    exit 2
    ;;
esac

echo "[build] sync sources to $BUILD_HOST"
# prereqs/, benchmarks/ and build/ are excluded; rsync creates only the last path component.
ssh $SSH_OPTS "$BUILD_HOST" "mkdir -p $REMOTE_TREE"
read -r -a RSYNC_EXCL <<< "$(source_stamp_rsync_excludes "$SOURCE_STAMP_EXCLUDES")"
rsync -av --partial --inplace --delete \
  "${RSYNC_EXCL[@]}" \
  -e "ssh $SSH_OPTS" \
  "$REPO_ROOT/" "$BUILD_HOST:$REMOTE_TREE/" | tail -3

echo "[build] compile $TARGET on $BUILD_HOST (SDK=${SDK:-default}, vmin=$VMIN, arch=$MACH_TYPE)"
ssh $SSH_OPTS "$BUILD_HOST" "${SDK_PREP:+$SDK_PREP && }cd $REMOTE_TREE/Quake && \
  LOG=\$(mktemp -t qs-build) && \
  make -f Makefile.darwin clean >/dev/null 2>&1
  make -f Makefile.darwin MACH_TYPE=$MACH_TYPE -j2 \
    CC=$CC \
    QS_PORT_VERSION=$QS_PORT_VERSION \
    CPUFLAGS=\"$SYSROOT $CPUFLAGS\" \
    OBJCFLAGS=\"$OBJCFLAGS\" \
    STRIP=\"$STRIP\" \
    LDFLAGS=\"$SYSROOT $CPUFLAGS $EXTRA_LDFLAGS\" \
    > \"\$LOG\" 2>&1
  RC=\$?
  if [ \$RC -ne 0 ]; then tail -30 \"\$LOG\"; rm -f \"\$LOG\"; exit \$RC; fi
  rm -f \"\$LOG\"
  $MACHO_TOOLS/install_name_tool -change \
    @executable_path/../Frameworks/SDL.framework/Versions/A/SDL \
    @executable_path/SDL.framework/Versions/A/SDL \
    quakespasm
  # Verify the result, not the exit code: install_name_tool exits nonzero
  # when the path was already right.
  if ! $MACHO_TOOLS/otool -L quakespasm | grep -q '@executable_path/SDL.framework/Versions/A/SDL'; then
    echo 'install_name_tool fixup failed AND the SDL path is not already correct' >&2
    $MACHO_TOOLS/otool -L quakespasm >&2
    exit 1
  fi
  mv quakespasm quakespasm-$TARGET"

mkdir -p "$REPO_ROOT/build"
echo "[build] fetch -> build/quakespasm-$TARGET"
scp -q $SSH_OPTS "$BUILD_HOST:$REMOTE_TREE/Quake/quakespasm-$TARGET" "$REPO_ROOT/build/quakespasm-$TARGET"
command -v file >/dev/null 2>&1 && file "$REPO_ROOT/build/quakespasm-$TARGET"  # informational only

# Every PPC slice MUST carry its exact cpusubtype: the compiler does not always
# stamp it (-faltivec yields ALL), and a generic ppc (ALL) slice makes the
# Tiger/Leopard kernel refuse a fat on a 750 host (ADR 0002).
"$REPO_ROOT/scripts/ensure-subtype.sh" "$REPO_ROOT/build/quakespasm-$TARGET" "$TARGET"

# Record WHAT THIS SLICE WAS BUILT FROM so build-fat.sh can refuse a mismatched
# fuse. Written last: a slice that failed a check above leaves no stamp.
STAMP_DIR="$REPO_ROOT/build/stamps/$TARGET"
mkdir -p "$STAMP_DIR"
source_stamp_write "$STAMP_DIR" "$(source_stamp_compute "$REPO_ROOT" "$SOURCE_STAMP_EXCLUDES")"
echo "[build] source stamp $(source_stamp_read "$STAMP_DIR" | cut -c1-12) -> build/stamps/$TARGET"
