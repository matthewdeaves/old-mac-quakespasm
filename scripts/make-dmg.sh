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
# shellcheck source=scripts/stage-app.sh
. "$REPO_ROOT/scripts/stage-app.sh"

VERSION="${1:-$(git rev-parse --short HEAD)}"

# Release gates, run on the DMG this script just built (staged leg and local leg alike).
# 1. Controls gate: the DMG must ship working keyboard and mouse defaults
#    (old-mac-build-host docs/controls-gate.md). A failure removes the DMG: nothing is published.
# 2. Notarisation precheck (old-mac-build-host docs/notarization.md): output saved next to the DMG
#    as dist/<dmg>.notary-precheck.txt and attached to the GitHub draft. A FAIL does not block an
#    ad-hoc Classic-Mac draft, but is printed loudly and the draft must say "not notarisable as
#    is: notary-precheck FAIL, see attached"; such a draft is never handed to PlayBook. It needs
#    7z + python3: run this script on u26 inside oldmac-tools:local if they are missing.
release_gates() {
  local dmg="$1" rpt
  "$REPO_ROOT/scripts/check-controls.sh" "$dmg" || {
    echo "[make-dmg] FATAL: controls gate failed for $dmg" >&2; rm -f "$dmg"; exit 1; }
  rpt="${dmg%.dmg}.notary-precheck.txt"
  local rc=0
  "$REPO_ROOT/scripts/notary-precheck.sh" "$dmg" > "$rpt" 2>&1 || rc=$?
  if [ "$rc" = 0 ]; then
    echo "[make-dmg] notary-precheck: PASS (output: $rpt)"
  else
    cat "$rpt" >&2
    echo "[make-dmg] !!! notary-precheck FAILED or could not run (exit $rc): not notarisable as is." >&2
    echo "[make-dmg] !!! Note it in the draft body, attach $rpt, never hand this draft to PlayBook." >&2
  fi
}
# DMG_HOST unset: auto-pick the first REACHABLE Tiger box, so one powered-off
# host does not break the default.
# fleet aliases whose OS (fleet-hosts.sh --os) matches the grep pattern $1
_fleet_os() {
  local a
  for a in $("$REPO_ROOT/scripts/shared.sh" fleet-hosts.sh --role bench 2>/dev/null); do
    "$REPO_ROOT/scripts/shared.sh" fleet-hosts.sh --os "$a" 2>/dev/null | grep "$1" >/dev/null && echo "$a"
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
# Contract: the claim is on DMG_HOST exactly as resolved. If it is held the run
# stops; it never moves to another candidate. Set DMG_HOST to choose another.
#
# The inner scripts/build-fat.sh claims a LION mini, a different host from this
# Tiger one, so the two locks do not interact. The RETRO_BENCH_LOCK guard is
# still checked, because acquiring is not reentrant: the picker's acquire fails
# even for the current owner, and its --run releases unconditionally, so a nested
# claim would free the box mid-run.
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
# shellcheck source=scripts/slices.sh
. "$REPO_ROOT/scripts/slices.sh"
for s in $SLICES; do
  a="$(slice_arch "$s")"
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
    # Claim it like build-fat.sh claims its Lion build host: a split
    # acquire/release pair, so BENCH_LOCK_CLAIM is required (docs/SCRIPT-CONTRACTS.md)
    # - without it the picker can only match user@host:repo, which every
    # session in this repo shares, and a sibling's --release would silently
    # drop this claim. DMG_HOST's own claim above is a single --run (acquire +
    # wrapped command + release in one call) and needs no nonce; this one does.
    export BENCH_LOCK_CLAIM="${BENCH_LOCK_CLAIM:-$$.$(date +%s).${RANDOM:-0}}"
    if STAGE_HOST_RESOLVED="$("$REPO_ROOT/scripts/shared.sh" pick-bench-host.sh --acquire "$DMG_STAGE_HOST" "make-dmg stage" 2>/dev/null)"; then
      DMG_STAGE_HOST="$STAGE_HOST_RESOLVED"
      trap '"$REPO_ROOT/scripts/shared.sh" pick-bench-host.sh --release "$DMG_STAGE_HOST" >/dev/null 2>&1 || echo "[make-dmg] warn: release of $DMG_STAGE_HOST failed" >&2
        ssh $SSH_OPTS "$DMG_STAGE_HOST" "rm -f ~/.qs-clear-launch-quarantine.sh" >/dev/null 2>&1 || true' EXIT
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

      # The remote leg has no build-host checkout to resolve the pin through
      # shared.sh: resolve here and scp the cached script for it to run directly.
      # Best-effort: an unresolvable pin skips the step remotely too.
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
      LCL_FETCH_MD5=$(_md5 "$OUT")
      [ "$RMT_FETCH_MD5" = "$LCL_FETCH_MD5" ] || {
        echo "[make-dmg] FATAL: scp from $DMG_STAGE_HOST corrupted $OUT ($RMT_FETCH_MD5 != $LCL_FETCH_MD5)" >&2
        exit 1
      }
      release_gates "$OUT"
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
REMOTE="/tmp/qs-dmg-$VERSION"   # scratch dir on DMG_HOST; removed by the EXIT trap, success or not
_cleanup() {
  rm -rf "$STAGE" ~/.qs-clear-launch-quarantine.sh
  ssh $SSH_OPTS "$DMG_HOST" "d=\$(cat '$REMOTE/dev' 2>/dev/null); [ -z \"\$d\" ] || hdiutil detach -force \"\$d\" >/dev/null 2>&1; rm -rf '$REMOTE'" >/dev/null 2>&1 || echo "[make-dmg] warn: could not remove $REMOTE on $DMG_HOST" >&2
}
trap _cleanup EXIT
IMG="$STAGE/img"                       # becomes the .dmg root
GAMEDIR="$IMG/Quakespasm"              # the one folder a player drags out
APP="$GAMEDIR/Quakespasm.app"
RESOURCES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$RESOURCES" "$GAMEDIR/id1"

echo "[make-dmg] stage Quakespasm.app"
# Defaults to $VERSION, the label this image is named after, so the DMG and the
# .app inside it cannot disagree; an explicit QS_PORT_VERSION still wins.
QS_PORT_VERSION="${QS_PORT_VERSION:-$VERSION}"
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
G4/AltiVec + PowerPC G5/970 + Intel i386 + Intel x86_64 + Apple Silicon arm64); the right code slice and the
right per-machine visual/perf config are picked automatically at launch.

IMPORTANT - macOS 10.12 or later (including Apple Silicon): if the game can't
find its data or won't open, run "Fix Launch Problems.command" (in the
Quakespasm folder) once. Right-click it and choose Open the first time.

FULLSCREEN
----------
The game starts fullscreen at your desktop's current resolution, with no
display mode switch, on every Mac except the G3, which starts at 800x600 (the
speed that suits its Rage 128 graphics). To play windowed on a G3 or G5, choose
it in Options and restart the game. Alt-Enter toggles windowed on the other Macs.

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

32-bit Intel Macs (Core Solo / Core Duo) run the i386 slice on 10.4.11 Tiger or later (untested on hardware).
Apple Silicon Macs run the native arm64 slice (macOS 11 or later).

WHAT'S NEW in $VERSION
----------------------
* A native Apple Silicon (arm64) slice, so M-series Macs no longer need Rosetta 2.
* Core controls (W/S, arrows, jump, fire, weapon keys, mouse look) are bound on
  every launch, so a saved config can no longer leave you without them.
* The app is ad-hoc code-signed (not notarized), see GATEKEEPER below.

INSTALL
-------
1. Copy the WHOLE "Quakespasm" folder from this disk image to your Desktop,
   Applications or anywhere else you like. Do not drag out only
   Quakespasm.app: the folder also holds quakespasm.pak, which supplies the
   default controls (WASD and mouse look), and the id1/ folder for your game
   data. The folder is self-contained.
2. Put your own Quake data in that folder's id1/ (lower case id1, files named
   pak0.pak and pak1.pak):
       Quakespasm/id1/pak0.pak              (shareware)
       Quakespasm/id1/pak0.pak + pak1.pak   (registered)
   Registered Quake is on Steam and GOG.
3. Double-click Quakespasm.app inside that folder.

DEFAULT CONTROLS
----------------
W / S or UP / DOWN arrows move, A / D or LEFT / RIGHT arrows strafe, SPACE
jumps, C crouches, SHIFT runs, MOUSE1 or CTRL fires, 1-8 or the mouse wheel
change weapon, TAB shows scores, T chats, ESC opens the menu, ~ opens the
console, F12 saves a screenshot to the Desktop. The mouse looks around by
default (not inverted); change anything in Options > Controls.

If it shows an error about gfx.wad, or does nothing at all when
double-clicked, see TROUBLESHOOTING below.

GATEKEEPER (modern macOS)
--------------------------
The bundle is ad-hoc signed but not notarized (no paid Apple Developer ID), so macOS quarantines
whatever you download. The first time you run anything not notarized from a new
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

# Inside the one folder a player drags out: the same README, the controls, and a
# note in id1/ saying where the game data goes (no game data is shipped).
cp "$IMG/README.txt" "$GAMEDIR/README.txt"
sed '/^Self-healing:/,$d' "$REPO_ROOT/docs/CONTROLS.md" > "$GAMEDIR/CONTROLS.txt"
cat > "$GAMEDIR/id1/PUT-YOUR-QUAKE-PAK-FILES-HERE.txt" <<'NOTE'
Put your Quake game data in this folder, named exactly:
    pak0.pak   (shareware or registered)
    pak1.pak   (registered only)
Registered Quake is on Steam and GOG. Keep this folder named id1 (lower case).
NOTE

# ---- build the .dmg on a Mac, with END-TO-END content verification -------
# `hdiutil verify` only checks the container's own checksum, not that the
# stored bytes match our source (BUGFIXES.md 2026-11-29 "DMG byte-flip"). So
# mount the finished image and md5 the binaries inside it against the source;
# retry on mismatch, fail loud if it can't be made clean.
# Panther ships rsync 2.5.x - needs --protocol=29, same as deploy.sh. (The default
# DMG_HOST is Tiger, so this only fires on a manual Panther DMG_HOST.) NOTE: dropped --partial -
# it can reuse a stale chunk from a previous interrupted run, defeating the
# point of a clean re-ship on a verification-mismatch retry.
RSYNC_EXTRA=""
case "$("$REPO_ROOT/scripts/shared.sh" fleet-hosts.sh --os "$DMG_HOST" 2>/dev/null)" in 10.3*) RSYNC_EXTRA="--protocol=29" ;; esac

# Every corruptible code artifact in the bundle, asserted end-to-end: the fat
# engine binary, the audio codec dylibs, the arm64 SDL2 dylib and the SDL 1.2
# framework binary. The one list owns both checks: $IMG md5s are the source
# sums, and the same list is passed to the remote hash loop as VERIFY_FILES.
# Paths are space-free, so word-splitting is safe.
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
# hdiutil packages it: a quarantined ad-hoc-signed app is killed by macOS's
# AppleSystemPolicy seconds after launch (BUGFIXES.md, issue #35). The shared
# primitive is old-mac-build-host's clear-launch-quarantine.sh.
# The remote leg (_QS_DMG_STAGED=1) prefers the pre-staged copy at
# ~/.qs-clear-launch-quarantine.sh (see above); the EXIT traps remove it on every path.
if [ -x ~/.qs-clear-launch-quarantine.sh ]; then
  ~/.qs-clear-launch-quarantine.sh "$APP"
  rm -f ~/.qs-clear-launch-quarantine.sh
else
  "$REPO_ROOT/scripts/shared.sh" clear-launch-quarantine.sh "$APP"
fi

SRC_SUMS=$(cd "$IMG" && for f in $VERIFY_FILES; do \
             printf '%s  %s\n' "$(_md5 "$f")" "$f"; done)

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
      -ov -format UDZO -fs HFS+ -layout SPUD '$REMOTE/out.dmg' && \
    hdiutil verify '$REMOTE/out.dmg' >/dev/null"

  # md5 the binaries INSIDE the finished image: attach (device + mount point
  # parsed from hdiutil's output, no -mountpoint), hash, detach by device. The
  # remote trap detaches on any exit; the device is also recorded in $REM/dev
  # so _cleanup can detach it if ssh dropped.
  DMG_SUMS=$(ssh $SSH_OPTS "$DMG_HOST" "VERIFY_FILES='$VERIFY_FILES' bash -s '$REMOTE'" <<'REMOTE_EOF' || true
REM="$1"; DEV=""
detach() { [ -n "$DEV" ] && { hdiutil detach "$DEV" >/dev/null 2>&1 || hdiutil detach -force "$DEV" >/dev/null 2>&1; }; DEV=""; }
trap detach EXIT HUP INT TERM
OUT=$(hdiutil attach -nobrowse -readonly "$REM/out.dmg" 2>/dev/null) || exit 7
DEV=$(echo "$OUT" | sed -n 's|^\(/dev/disk[0-9]*\).*[[:space:]]/Volumes/.*$|\1|p' | head -1)
MP=$(echo "$OUT" | sed -n 's|^/dev/[^[:space:]]*[[:space:]].*[[:space:]]\(/Volumes/.*\)$|\1|p' | head -1)
echo "$DEV" > "$REM/dev"
[ -n "$DEV" ] && [ -n "$MP" ] || exit 7
for f in $VERIFY_FILES; do
  printf '%s  %s\n' "$(md5 "$MP/$f" 2>/dev/null | awk '{print $NF}')" "$f"
done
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
LCL_DMG_MD5=$(_md5 "$OUT")
[ "$RMT_DMG_MD5" = "$LCL_DMG_MD5" ] || {
  echo "[make-dmg] FATAL: scp corrupted $OUT ($RMT_DMG_MD5 != $LCL_DMG_MD5)" >&2
  exit 1
}

release_gates "$OUT"
echo "[make-dmg] OK - $OUT (container md5 $LCL_DMG_MD5, contents verified vs source)"
ls -lh "$OUT"
