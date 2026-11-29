#!/usr/bin/env bash
# Build a distributable .dmg containing Quakespasm.app + quakespasm.pak +
# a user-facing README - the easy way to hand the build to the old Macs.
#
# The .app is staged exactly like deploy.sh (fat 6-arch binary + SDL +
# codec dylibs + per-machine autoexec cfgs + icon). Linux has no hdiutil,
# so a Mac (the cross-build host by default) does the actual hdiutil
# create; we stage locally, ship the folder over, build the .dmg there,
# and fetch it back.
#
# usage: scripts/make-dmg.sh [version-label]
#   version-label: e.g. v1.6 (default: short HEAD hash)
#
# env: DMG_HOST  Mac to run hdiutil on. DEFAULT: first reachable Tiger (10.4) bench
#               host. Tiger on purpose: a Tiger-built UDZO mounts on Panther and
#               everything newer, a Lion-built one does not mount on Panther, and
#               the oldest, flakiest hardware must not write a release image (a
#               single flipped byte once shipped a corrupt slice; the end-to-end
#               content verification below now catches that on any host).
#               The BINARY is built by build-fat.sh; DMG_HOST only packages.
#      DMG_STAGE_HOST  Mac to stage the .app and ship it to DMG_HOST FROM (#43).
#               DEFAULT: first modern-macOS bench host (has lipo/codesign, and is
#               on the fleet LAN, so the rsync to DMG_HOST is a LAN hop); falls
#               back to staging here if busy or none. Set to "" to always stage here.
#
# pre:   build/quakespasm-fat present (build with scripts/build-fat.sh;
#        this script builds it for you if missing)
# post:  dist/QuakeSpasm-OldMac-<version>.dmg
#
# The same .dmg installs on every supported Mac: the fat binary's six
# slices (ppc750 / ppc7400 / ppc970 / i386 / x86_64 / arm64) + the CFBundle per-machine
# autoexec layer mean one disk image serves G3 Panther through Apple Silicon.

set -euo pipefail
SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

VERSION="${1:-$(git rev-parse --short HEAD)}"
# DMG_HOST unset: auto-pick the first REACHABLE Tiger box, so one powered-off
# host does not break the default.
# fleet aliases whose OS (fleet-hosts.sh --os) matches the grep pattern $1
_fleet_os() {
  local a
  for a in $("$REPO_ROOT/scripts/shared.sh" fleet-hosts.sh --role bench 2>/dev/null); do
    "$REPO_ROOT/scripts/shared.sh" fleet-hosts.sh --os "$a" 2>/dev/null | grep -q "$1" && echo "$a"
  done
  return 0
}
if [ -z "${DMG_HOST:-}" ]; then
  for cand in $(_fleet_os '^10\.4'); do
    if ssh $SSH_OPTS "$cand" true 2>/dev/null; then DMG_HOST="$cand"; break; fi
  done
  [ -n "${DMG_HOST:-}" ] || { echo "[make-dmg] no reachable Tiger host; set DMG_HOST" >&2; exit 2; }
  echo "[make-dmg] DMG_HOST not set - using reachable Tiger host: $DMG_HOST"
fi

# Claim the Tiger box for the whole run. This script builds and mounts a disk
# image on it and reads files back off it, so sharing the machine corrupts the
# artifact we are about to ship. Same re-exec as bench.sh; see
# scripts/pick-bench-host.sh.
#
# Note what is NOT being fixed here: the candidate loop above picks the first
# REACHABLE box, and reachable is not free. If that box turns out to be held,
# the claim below fails and this script stops. It does not silently move to the
# next candidate, because "never work around a busy host by picking a different
# one" is the rule, and a release image built on a different machine than the
# one reported is exactly the kind of thing nobody notices. Set DMG_HOST
# explicitly to choose another.
#
# The inner scripts/build-fat.sh claims a LION mini, a different host from this
# Tiger one, so the two locks do not interact. The RETRO_BENCH_LOCK guard is
# still checked, because acquiring is not reentrant: pick-bench-host.sh:246 is a
# bare mkdir that fails even for the current owner, and cmd_run at :306 releases
# unconditionally, so a nested claim would free the box mid-run.
_PICK="$REPO_ROOT/scripts/shared.sh"
if [ "${RETRO_BENCH_LOCK:-}" != "$DMG_HOST" ] && [ "${BENCH_NO_LOCK:-0}" != 1 ] && [ -x "$_PICK" ]; then
	export RETRO_BENCH_LOCK="$DMG_HOST" DMG_HOST
	exec "$_PICK" pick-bench-host.sh --run "$DMG_HOST" "make-dmg" -- "$0" "$@"
fi
VOLNAME="QuakeSpasm OldMac $VERSION"
OUT="$REPO_ROOT/dist/QuakeSpasm-OldMac-$VERSION.dmg"

BIN="$REPO_ROOT/build/quakespasm-fat"
if [ ! -f "$BIN" ]; then
  echo "[make-dmg] build/quakespasm-fat missing - building it"
  scripts/build-fat.sh
fi
# Sanity: must be the multi-slice fat, not a stray single-arch binary.
# Read the Mach headers ourselves (macho-archs.sh), not file(1) or lipo: file
# renders the ppc750 slice as "ppc_650" on an Apple-silicon workstation, and
# since Xcode/CLT 27 (macOS 26.6, 2026-09-22) the workstation's lipo cannot
# name a PowerPC slice at all ("cputype unknown").
ARCHS=$("$REPO_ROOT/scripts/macho-archs.sh" "$BIN" 2>/dev/null || echo)
# arm64 is deliberately NOT in this list. It is the one slice a Lion mini
# cannot build, so it is optional at fuse time and its absence is a Rosetta 2
# downgrade rather than a broken release. Say which way it went, though, so a
# release that quietly lost it is not mistaken for one that never had it.
for a in ppc750 ppc7400 ppc970 i386 x86_64; do
  case " $ARCHS " in
    *" $a "*) ;;
    *) echo "[make-dmg] $BIN is missing the $a slice (got: ${ARCHS:-none}), run scripts/build-fat.sh" >&2; exit 1;;
  esac
done
case " $ARCHS " in
  *" arm64 "*) echo "[make-dmg] arm64 slice present, native on Apple Silicon" ;;
  *) echo "[make-dmg] NOTE: no arm64 slice; Apple Silicon will use Rosetta 2" ;;
esac

# ---- optionally stage + ship from a modern-macOS fleet host, not here ------
# Staging here pins the ~20 MB bundle to ship over this workstation's link to
# DMG_HOST, which has hung mid-transfer before (old-mac-build-host#64). A modern
# Mac on the fleet LAN has lipo/codesign and makes that hop a LAN one (#43); only
# the fat binary and the finished .dmg cross the workstation link.
#
# _QS_DMG_STAGED marks "this process IS the remote leg" - checked first so the
# re-exec below cannot recurse when this same script runs again on
# DMG_STAGE_HOST, and so a run started directly ON the stage host just stages
# locally instead of trying to relay to itself. DMG_STAGE_HOST="" (explicitly
# empty) opts out and always stages here, same as pre-#43.
if [ -z "${_QS_DMG_STAGED:-}" ]; then
  DMG_STAGE_HOST="${DMG_STAGE_HOST-$(_fleet_os '^1[1-9]\.' | head -1)}"
  if [ -n "$DMG_STAGE_HOST" ]; then
    # Claim it like build-fat.sh claims its g3/g4/i386 host: a split
    # acquire/release pair, so BENCH_LOCK_CLAIM is required (ticketing-workflow.md)
    # - without it the picker can only match user@host:repo, which every
    # session in this repo shares, and a sibling's --release would silently
    # drop this claim. DMG_HOST's own claim above is a single --run (acquire +
    # wrapped command + release in one call) and needs no nonce; this one does.
    export BENCH_LOCK_CLAIM="${BENCH_LOCK_CLAIM:-$$.$(date +%s).${RANDOM:-0}}"
    if STAGE_HOST_RESOLVED="$("$REPO_ROOT/scripts/shared.sh" pick-bench-host.sh --acquire "$DMG_STAGE_HOST" "make-dmg stage" 2>/dev/null)"; then
      DMG_STAGE_HOST="$STAGE_HOST_RESOLVED"
      trap '"$REPO_ROOT/scripts/shared.sh" pick-bench-host.sh --release "$DMG_STAGE_HOST" >/dev/null 2>&1 || echo "[make-dmg] warn: release of $DMG_STAGE_HOST failed" >&2' EXIT
      echo "[make-dmg] staging + shipping on $DMG_STAGE_HOST instead of this workstation"

      # shellcheck source=/dev/null
      . "$("$REPO_ROOT/scripts/shared.sh" --resolve source-stamp.sh)"
      . "$REPO_ROOT/scripts/source-stamp-excludes.sh"
      # Same tree as build.sh's sync (#46): its own src/ subdir under
      # ~/oldmac/quakespasm, so --delete cannot reach deploy-dmg.sh's
      # incoming/ + backups/ or anything else parked beside it.
      REMOTE_TREE="oldmac/quakespasm/src"
      echo "[make-dmg] sync sources this workstation -> $DMG_STAGE_HOST"
      ssh $SSH_OPTS "$DMG_STAGE_HOST" "mkdir -p $REMOTE_TREE"
      read -r -a RSYNC_EXCL <<< "$(source_stamp_rsync_excludes "$SOURCE_STAMP_EXCLUDES")"
      rsync -av --partial --inplace --delete \
        "${RSYNC_EXCL[@]}" \
        -e "ssh $SSH_OPTS" \
        "$REPO_ROOT/" "$DMG_STAGE_HOST:$REMOTE_TREE/" | tail -3
      # build/ is in the exclude list (same reason as build.sh's sync to the
      # Lion mini: an output dir that should not bounce through another host),
      # so the one binary this whole relay exists to avoid re-staging locally
      # still has to be sent explicitly - it is the one part of the ~190 MB
      # that is genuinely new every release, everything else (frameworks,
      # dylibs, cfgs, README) already lives in $DMG_STAGE_HOST's own checkout.
      ssh $SSH_OPTS "$DMG_STAGE_HOST" "mkdir -p $REMOTE_TREE/build"
      scp -q $SSH_OPTS "$BIN" "$DMG_STAGE_HOST:$REMOTE_TREE/build/quakespasm-fat"

      # The remote leg's own clear-launch-quarantine.sh call (below, via
      # _QS_DMG_STAGED=1) has no old-mac-build-host checkout to resolve the
      # shared-scripts pin from -- $DMG_STAGE_HOST's rsynced tree is just this
      # port's source. Same gap deploy.sh's remote quarantine-clear call
      # solves (docs/DEVELOPMENT.md): resolve the script here, where the
      # checkout exists, and scp the cached copy over to run directly,
      # bypassing shared.sh on the remote end entirely. Best-effort -- an
      # unresolvable pin just skips the quarantine-clear step remotely too.
      CLQ_CACHED="$("$REPO_ROOT/scripts/shared.sh" --resolve clear-launch-quarantine.sh 2>/dev/null || true)"
      if [ -n "$CLQ_CACHED" ] && [ -f "$CLQ_CACHED" ]; then
        scp -pq $SSH_OPTS "$CLQ_CACHED" "$DMG_STAGE_HOST:.qs-clear-launch-quarantine.sh" || true
      fi

      mkdir -p "$REPO_ROOT/dist"
      echo "[make-dmg] running make-dmg.sh on $DMG_STAGE_HOST"
      ssh $SSH_OPTS "$DMG_STAGE_HOST" "cd $REMOTE_TREE && \
        DMG_HOST='$DMG_HOST' RETRO_BENCH_LOCK='$DMG_HOST' \
        QS_PORT_VERSION='${QS_PORT_VERSION:-}' _QS_DMG_STAGED=1 \
        scripts/make-dmg.sh '$VERSION'"

      echo "[make-dmg] fetch finished .dmg back from $DMG_STAGE_HOST"
      scp -q $SSH_OPTS "$DMG_STAGE_HOST:$REMOTE_TREE/dist/QuakeSpasm-OldMac-$VERSION.dmg" "$OUT"
      # Same paranoia as the local path's own final scp check below: confirm
      # THIS hop didn't corrupt it either, not just the workstation->DMG_HOST
      # one the remote leg already verified.
      RMT_FETCH_MD5=$(ssh $SSH_OPTS "$DMG_STAGE_HOST" "md5 '$REMOTE_TREE/dist/QuakeSpasm-OldMac-$VERSION.dmg' | awk '{print \$NF}'")
      LCL_FETCH_MD5=$(md5sum "$OUT" | cut -d' ' -f1)
      [ "$RMT_FETCH_MD5" = "$LCL_FETCH_MD5" ] || {
        echo "[make-dmg] FATAL: scp from $DMG_STAGE_HOST corrupted $OUT ($RMT_FETCH_MD5 != $LCL_FETCH_MD5)" >&2
        exit 1
      }
      echo "[make-dmg] OK - $OUT (staged + shipped via $DMG_STAGE_HOST)"
      ls -lh "$OUT"
      exit 0
    else
      echo "[make-dmg] $DMG_STAGE_HOST busy or unreachable - staging here instead"
    fi
  fi
fi

# ---- stage the disk-image contents (Quakespasm.app + pak + README) -------
# Everything a player needs lives inside one "Quakespasm" folder at the DMG
# root (matches alephone's "Aleph One" folder; user, 2026-09-02: "make it
# like how the others work" -- no copy-to-~/Applications, the fix script
# just operates on wherever the player drags this one folder). A single
# folder-drag always brings the .app, the pak, id1/ and the fix script
# along together; loose DMG-root siblings only travel if dragged separately.
STAGE=$(mktemp -d -t qs-dmg.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT
IMG="$STAGE/img"                       # becomes the .dmg root
GAMEDIR="$IMG/Quakespasm"              # the one folder a player drags out
APP="$GAMEDIR/Quakespasm.app"
RESOURCES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$RESOURCES" "$GAMEDIR/id1"

echo "[make-dmg] stage Quakespasm.app"
# Defaults to $VERSION, the label this image is named after, so the DMG and the
# .app inside it cannot disagree; an explicit QS_PORT_VERSION still wins.
QS_PORT_VERSION="${QS_PORT_VERSION:-$VERSION}"
# shellcheck source=scripts/stage-app.sh
. "$REPO_ROOT/scripts/stage-app.sh"
stage_app "$APP" "$BIN" "$QS_PORT_VERSION"
# Engine's own pak (menu/UI assets) ships in the gamedir root, beside id1/.
cp    "$REPO_ROOT/Quake/quakespasm.pak" "$GAMEDIR/"

# Launch-fix script (issue: 2019 iMac DMG launch, 2026-09-02; folder-drag
# rework same day). Self-contained -- see the script's own header for why it
# does not depend on a sidecar copy of clear-launch-quarantine.sh. Lives
# INSIDE $GAMEDIR, next to Quakespasm.app, so it travels with a single
# folder-drag.
cp "$REPO_ROOT/scripts/bundle/Fix-Launch-Problems.command" "$GAMEDIR/Fix Launch Problems.command"
chmod +x "$GAMEDIR/Fix Launch Problems.command"
# ---- user-facing README inside the image ---------------------------------
cat > "$IMG/README.txt" <<EOF
QuakeSpasm - Old-Mac fat build ($VERSION)
=========================================

A QuakeSpasm fork tuned to look as good as possible while staying playable
on retro Macs from 1999 to today. ONE universal binary (PowerPC G3 + PowerPC
G4/AltiVec + PowerPC G5/970 + Intel x86_64); the right code slice and the
right per-machine visual/perf config are picked automatically at launch.

WHICH MAC OS X YOU NEED
-----------------------
The slice is chosen by CPU, and the OS plays no part in that choice, so each
CPU family has a real floor:

   G3  (750)               10.3.9 Panther or later     tested on 10.3.9 + 10.4.11
   G4  (7400/7450/7447A)   10.3.9 Panther or later     tested on 10.4.11
   G5  (970)               10.5 Leopard ONLY           tested on 10.5.8
   Intel, 64-bit           10.6 Snow Leopard or later  tested on 10.7.5 + 15.7

A G4 on Panther and an Intel Mac on Snow Leopard should both work, but neither
has been run on real hardware - there is no such machine here to try it on. The
G5 line is a genuine floor, not an untested gap: its slice needs 10.5.

32-bit-only Intel Macs (Core Duo / Core Solo) have no slice and cannot run this.
On Apple Silicon the Intel slice runs under Rosetta 2; there is no native arm64
slice.

WHAT'S NEW in $VERSION
----------------------
* The G3 slice is now tested on Tiger as well as Panther. Every PowerPC slice
  carries its exact CPU subtype (ppc750 / ppc7400 / ppc970), which is what lets
  Tiger and Leopard grade the fat binary correctly on a G3.
* The G4 slice is built for 10.3.9 instead of 10.4, so a G4 left on Panther can
  load it. AltiVec is unchanged and the Tiger G4s bench identically.
* The Intel slice is built for 10.6 instead of 10.7, covering 64-bit Macs left
  on Snow Leopard.

INSTALL
-------
1. Drag the "Quakespasm" folder (not just the .app) to your Desktop or
   Applications folder, or anywhere else you like -- it's self-contained.
2. Add your Quake data - put your own pak files inside that folder's id1/:
       Quakespasm/id1/pak0.pak              (shareware)
       Quakespasm/id1/pak0.pak + pak1.pak   (registered)
   Registered Quake is on Steam and GOG.
3. Double-click Quakespasm.app inside that folder.

If it shows an error about gfx.wad, or does nothing at all when
double-clicked, see TROUBLESHOOTING below.

GATEKEEPER (modern macOS)
--------------------------
The bundle is unsigned (no paid Apple Developer ID), so macOS quarantines
whatever you download. The first time you run anything unsigned from a new
location -- the app, or the fix script below -- right-click it and choose
Open instead of double-clicking; that one click can't be removed without
notarization we don't have. Not needed on Panther / Tiger / Lion, which
predate Gatekeeper.

TROUBLESHOOTING: "couldn't load gfx.wad" / Basedir is .../AppTranslocation/...
-------------------------------------------------------------------------------
Only possible on macOS 10.12 Sierra or later. This means Quakespasm.app still
carries the quarantine flag from being downloaded, and macOS ran it from a
temporary sandboxed copy instead of its real folder, so it can't see its own
data files next to it. Fix: open the "Quakespasm" folder and right-click "Fix
Launch Problems.command", choose Open once (see GATEKEEPER above), then try
Quakespasm.app again. Or from Terminal, inside that same folder:
    xattr -dr com.apple.quarantine .
This only needs doing once per copy of the game.

On Panther, Tiger, Leopard or Lion this cannot happen -- those all predate
App Translocation -- so "Fix Launch Problems.command" isn't needed there.
Running it anyway is safe: it checks the OS version itself and tells you so
instead of working through steps that would only ever be a no-op.

PER-MACHINE CONFIG
------------------
The app detects the Mac it's on (sysctl hw.model) and applies a hand-tuned
visual + performance config - anisotropic filtering, trilinear, alias
drop-shadows, translucent liquids, smooth lightstyles, and more on the
machines that can afford them; leaner settings where they can't. Every knob
is a runtime cvar or launch -flag, so nothing is locked in.

Project: https://github.com/matthewdeaves/old-mac-quakespasm
License: GPL-2.0-or-later (see the project repo).
EOF

# ---- build the .dmg on a Mac, with END-TO-END content verification -------
# CRITICAL (learned from the Q2 sister port - see MISTAKES.md 2026-05-31
# "DMG byte-flip"): `hdiutil verify` only checks the UDIF container's *internal*
# checksum - that the compressed blocks decompress to whatever was stored. It
# does NOT verify that what was stored matches our source. A single byte flipped
# anywhere in the rsync→hdiutil chain (e.g. a bad sector / RAM glitch on an old
# build host) passes `hdiutil verify` and ships a corrupt binary. That exact
# failure turned a register-save (stw r31) in Q2's ppc7400 slice into an illegal
# 64-bit opcode → EXC_PPC_PRIVINST → instant crash on every G4, while deploy.sh
# (which ships the fat binary directly, no DMG) was fine. So: after building,
# mount the finished image and md5 the actual binaries inside it against the
# source. Retry on mismatch; fail loud if it can't be made clean.
REMOTE="/tmp/qs-dmg-$VERSION"
# Panther ships rsync 2.5.x - needs --protocol=29, same as deploy.sh. (The default
# DMG_HOST is Tiger, so this only fires on a manual Panther DMG_HOST.) NOTE: dropped --partial -
# it can reuse a stale chunk from a previous interrupted run, defeating the
# point of a clean re-ship on a verification-mismatch retry.
RSYNC_EXTRA=""
case "$("$REPO_ROOT/scripts/shared.sh" fleet-hosts.sh --os "$DMG_HOST" 2>/dev/null)" in 10.3*) RSYNC_EXTRA="--protocol=29" ;; esac

# Every corruptible code artifact we ship inside the bundle, asserted end-to-end:
# the 6-arch engine binary, the audio codec dylibs, the vendored arm64 SDL2
# dylib, and the SDL 1.2 framework binary.
# The staged $IMG copies are plain local `cp` of the source tree, so the $IMG
# md5s ARE the true-source md5s. (Paths are space-free, so word-splitting them
# into the SRC_SUMS loop is safe; the IN-DMG list is hardcoded in the remote
# heredoc because `ssh host bash -s "$VAR"` word-splits a multi-path arg down to
# its first element - keep the two lists in sync.)
VERIFY_FILES="Quakespasm/Quakespasm.app/Contents/MacOS/quakespasm \
Quakespasm/Quakespasm.app/Contents/MacOS/libFLAC.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/libmad.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/libmikmod.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/libmpg123.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/libogg.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/libopus.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/libopusfile.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/libvorbis.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/libvorbisfile.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/libxmp.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/libSDL2.dylib \
Quakespasm/Quakespasm.app/Contents/MacOS/SDL.framework/Versions/A/SDL"

# ---- ad-hoc code-sign the staged bundle (before SRC_SUMS, so the byte check
# below hashes the files as they ship; DMG_HOST is a Tiger G4 with no codesign)
sign_app "$APP"

# Quarantine clear + LaunchServices re-register on the STAGED bundle, before
# hdiutil packages it (issue #35, shared primitive from
# old-mac-build-host#34). This is the fix for the actual reported symptom: a
# real published DMG downloaded via a browser measured
# `com.apple.quarantine` on 2026-08-28, and an ad-hoc-signed (not
# Developer-ID) app under quarantine gets killed by macOS's AppleSystemPolicy
# a few seconds into an apparently-normal launch — confirmed on 2019 iMac
# (Sequoia) by log: "ASP: Security policy would not allow process", ~18s
# after launch, no crash report. Clearing it here does not stop the
# quarantine flag being set again on THIS Mac's own download of the DMG we
# ship (that's the browser/Finder's doing, out of our control, and needs the
# one-time right-click-Open a real Developer ID + notarization would remove
# entirely) -- it stops it being set on files nested one level down that
# would otherwise inherit it independently, and it means an install that
# reaches a machine any other way than a fresh browser download (rsync,
# scp+ditto, a file share) is never quarantined via this DMG's own contents.
# On the DMG_STAGE_HOST remote leg (_QS_DMG_STAGED=1) the local invocation
# above pre-stages a resolved copy at ~/.qs-clear-launch-quarantine.sh,
# because this leg's rsynced tree has no old-mac-build-host checkout of its
# own to resolve the pin through shared.sh. Prefer that if present; it is
# never left behind on a normal (non-staged) run.
if [ -x ~/.qs-clear-launch-quarantine.sh ]; then
  ~/.qs-clear-launch-quarantine.sh "$APP"
  rm -f ~/.qs-clear-launch-quarantine.sh
else
  "$REPO_ROOT/scripts/shared.sh" clear-launch-quarantine.sh "$APP"
fi

SRC_SUMS=$(cd "$IMG" && for f in $VERIFY_FILES; do \
             printf '%s  %s\n' "$(md5sum "$f" | cut -d' ' -f1)" "$f"; done)

mkdir -p "$REPO_ROOT/dist"

attempt=0; verified=no
while [ "$attempt" -lt 3 ]; do
  attempt=$((attempt + 1))
  echo "[make-dmg] attempt $attempt/3: ship staged image to $DMG_HOST and run hdiutil"
  ssh $SSH_OPTS "$DMG_HOST" "rm -rf '$REMOTE' && mkdir -p '$REMOTE'"
  rsync -a $RSYNC_EXTRA -e "ssh $SSH_OPTS" "$IMG/" "$DMG_HOST:$REMOTE/img/"
  # UDZO = zlib-compressed read-only image; widest compatibility incl. Panther.
  ssh $SSH_OPTS "$DMG_HOST" "rm -f '$REMOTE/out.dmg' && \
    hdiutil create -volname '$VOLNAME' -srcfolder '$REMOTE/img' \
      -ov -format UDZO '$REMOTE/out.dmg' && \
    hdiutil verify '$REMOTE/out.dmg' >/dev/null"

  # md5 the binaries INSIDE the finished image (mount → hash → detach). Mount at
  # a private mountpoint (not /Volumes) to dodge BSD-grep parsing and any stale
  # same-name mount left by a previous run. Tolerant of detach races. md5 ...
  # | awk '{print $NF}' is portable across Panther/Tiger/Lion (md5 -q isn't).
  DMG_SUMS=$(ssh $SSH_OPTS "$DMG_HOST" bash -s "$REMOTE" <<'REMOTE_EOF' || true
REM="$1"; MP="$REM/mnt"
mkdir -p "$MP"
hdiutil detach "$MP" >/dev/null 2>&1 || true
hdiutil attach -nobrowse -readonly -mountpoint "$MP" "$REM/out.dmg" >/dev/null 2>&1 || exit 7
for f in Quakespasm/Quakespasm.app/Contents/MacOS/quakespasm \
         Quakespasm/Quakespasm.app/Contents/MacOS/libFLAC.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/libmad.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/libmikmod.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/libmpg123.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/libogg.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/libopus.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/libopusfile.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/libvorbis.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/libvorbisfile.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/libxmp.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/libSDL2.dylib \
         Quakespasm/Quakespasm.app/Contents/MacOS/SDL.framework/Versions/A/SDL; do
  printf '%s  %s\n' "$(md5 "$MP/$f" 2>/dev/null | awk '{print $NF}')" "$f"
done
hdiutil detach "$MP" >/dev/null 2>&1 || hdiutil detach -force "$MP" >/dev/null 2>&1 || true
REMOTE_EOF
)
  if [ "$DMG_SUMS" = "$SRC_SUMS" ]; then verified=yes; break; fi
  echo "[make-dmg] WARNING: DMG contents differ from source (attempt $attempt) - retrying" >&2
  echo "--- source ---"; echo "$SRC_SUMS"
  echo "--- in dmg ---"; echo "$DMG_SUMS"
done

[ "$verified" = yes ] || {
  echo "[make-dmg] FATAL: could not produce an uncorrupted DMG after $attempt attempts on $DMG_HOST." >&2
  echo "           The build host may have a failing disk/RAM. Try a different DMG_HOST." >&2
  exit 1
}
echo "[make-dmg] verified: engine binary + codec dylibs + SDL inside the DMG match source byte-for-byte"

# Fetch the container back and confirm scp didn't corrupt it in transit either.
scp -q $SSH_OPTS "$DMG_HOST:$REMOTE/out.dmg" "$OUT"
RMT_DMG_MD5=$(ssh $SSH_OPTS "$DMG_HOST" "md5 '$REMOTE/out.dmg' | awk '{print \$NF}'")
LCL_DMG_MD5=$(md5sum "$OUT" | cut -d' ' -f1)
[ "$RMT_DMG_MD5" = "$LCL_DMG_MD5" ] || {
  echo "[make-dmg] FATAL: scp corrupted $OUT ($RMT_DMG_MD5 != $LCL_DMG_MD5)" >&2
  exit 1
}
ssh $SSH_OPTS "$DMG_HOST" "rm -rf '$REMOTE'" 2>/dev/null || true

echo "[make-dmg] OK - $OUT (container md5 $LCL_DMG_MD5, contents verified vs source)"
ls -lh "$OUT"
