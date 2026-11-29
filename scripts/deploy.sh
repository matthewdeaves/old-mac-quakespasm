#!/usr/bin/env bash
# Assemble a self-contained Quakespasm.app bundle and deploy it to the
# target machine. Idempotent — safe to re-run.
#
# usage: scripts/deploy.sh <yosemite|yosemite-tiger|sawtooth|quicksilver|mini-g4|mini-intel|mini-intel2|mini-sl|imac-2019|imac-g5|g5-desktop|g5-tiger|g5-panther|quad-leopard|quad-tiger|qemu-tiger3d>
#
# pre:   build/quakespasm-fat must exist (scripts/build-fat.sh)
#
# Ships ONE Mach-O (6 slices: ppc750 + ppc7400 + ppc970 + i386 + x86_64 +
# arm64). The .app is self-contained: per-arch + per-machine autoexec configs
# live inside Quakespasm.app/Contents/Resources/, loaded by host.c via
# CFBundle (QS_ExecConfigFromBundle). Compile-time QS_ARCH_PPC970 / __VEC__ /
# __ppc__ / __x86_64__ / __aarch64__ / __i386__ picks the per-arch baseline
# (host.c:1017, mirrored for the launcher panel at
# MacOSX/AppController.m:433); runtime sysctl hw.model picks the
# per-machine overlay. End-user install is just .app + their own
# id1/pak0.pak alongside.
#
# Ships to /Applications/QuakeSpasm/ on the target, the same folder
# scripts/deploy-dmg.sh installs releases into. It used to go to a separate
# /Applications/QuakeSpasm-Bench so dev deploys never touched the release
# copy, but the fleet rule is one game folder per Mac holding the latest
# build and its game data, nothing else (#55, 2026-09-23). A dev deploy
# therefore replaces the installed .app in place, with no rollback copy;
# re-run deploy-dmg.sh to go back to a release. Seeding id1/ from the
# retired -Bench folder or the legacy ~/Desktop/quake/ (#47) happens once,
# below, and only copies.

set -euo pipefail
SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

TARGET="${1:?usage: $0 <yosemite|yosemite-tiger|sawtooth|quicksilver|mini-g4|mini-intel|mini-intel2|mini-sl|imac-2019|imac-g5|g5-desktop|g5-tiger|g5-panther|quad-leopard|quad-tiger|qemu-tiger3d>}"

# Claim this machine for the whole run. See scripts/pick-bench-host.sh.
#
# Re-exec under the picker rather than acquire-here-and-trap: bash traps REPLACE
# rather than compose, so a release trap installed at the top of a script that
# later sets its own trap is silently discarded, and the machine stays claimed
# until the stale reclaim. `--run` makes the lock a property of the INVOCATION,
# so it is released however this exits, and no caller has to remember to do it.
#
# The lock lives on the target, so it serialises across repos, agents and
# workstations, not just this checkout. It also refuses a host booted into an OS
# its alias does not name, which the multi-boot machines otherwise allow.
#
# RETRO_BENCH_LOCK guards against the re-exec recursing.
# BENCH_NO_LOCK=1 skips the lock, for when the picker itself is what you are
# debugging. It is not a way to get past a machine someone else is using.
_PICK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/shared.sh"
if [ "${RETRO_BENCH_LOCK:-}" != "$TARGET" ] && [ "${BENCH_NO_LOCK:-0}" != 1 ] && [ -x "$_PICK" ]; then
	export RETRO_BENCH_LOCK="$TARGET"
	exec "$_PICK" pick-bench-host.sh --run "$TARGET" "deploy" -- "$0" "$@"
fi

# MacOSX/SDL.framework is a 3-arch fat (x86_64 + i386 + ppc) where the
# ppc slice is the Panther-compatible build. One framework serves all
# six targets — no per-host SDL swap. See MacOSX/SDL-rebuild.md (stale
# pointer here used to say MacOSX/CLAUDE.md) if it ever needs regenerating from
# MacOSX/SDL-panther.dylib.
case "$TARGET" in
  yosemite)
    # PowerMac1,1 — G3 / Panther. Needs --protocol=29 because Panther
    # ships rsync 2.5.x, older than the orchestrator's.
    HOST="yosemite"
    RSYNC_EXTRA="--protocol=29"
    ;;
  yosemite-tiger|sawtooth|quicksilver|mini-g4|mini-intel|mini-intel2|mini-sl|imac-2019|imac-g5|g5-desktop|g5-tiger|g5-panther|quad-leopard|quad-tiger|qemu-tiger3d)
    # qemu-tiger3d: the QemuMac VM, an emulated PowerMac G4 "Sawtooth" on
    # Tiger 10.4 (docs/qemu-vm.md in old-mac-build-host). ssh alias, not a
    # physical host; pick-bench-host.sh brings the VM up on claim if it is
    # not already running. Same rsync bucket as the other Tiger boxes
    # (rsync 2.6.x, no --protocol downgrade needed).
    # mini-intel2: second Macmini2,1, same model as mini-intel. hw.model
    # matching in host.c's qs_machine_map hands it the autoexec-mini-intel
    # overlay automatically -- no per-machine file needed (issue #32).
    #
    # g5-desktop: PowerMac7,3, 2.7 GHz G5, ATY RV351, Leopard 10.5.8.
    # No qs_machine_map entry, so it runs the ppc970 baseline. Whether it
    # should get the imac-g5-style native-res overlay is deliberately open
    # (issue #32) pending its first bench data.
    # imac-g5: PowerMac8,2 iMac G5 on Leopard 10.5.8. Leopard ships
    # rsync 2.6.9 (protocol 29), same as the Tiger boxes — no
    # --protocol downgrade needed (only Panther's 2.5.x needs that).
    #
    # yosemite-tiger: the SAME PowerMac1,1 as `yosemite`, booted from its Tiger
    # partition (same IP; one OS at a time). It belongs here rather than in the
    # yosemite case because Tiger ships rsync 2.6.x — the --protocol=29 downgrade
    # is a Panther-only workaround. The ppc750 slice is min-10.3 so it loads on
    # Tiger unchanged, and hw.model still reads PowerMac1,1, so the same
    # per-machine overlay applies.
    #
    # mini-sl: Macmini3,1, Snow Leopard 10.6.8, GeForce 9400. Never deployed
    # to before 2026-08-23 (no display until then). Confirmed on the machine:
    # rsync 2.6.9 protocol 29, same generation as the rest of this branch —
    # no downgrade needed. hw.model has no per-machine overlay entry in
    # host.c's qs_machine_map yet, so it runs the autoexec-x86_64 baseline
    # only; QS_ExecConfigFromBundle returns false on a missing resource
    # (host.c:64), no crash. That is the correct first-exercise state — a
    # tuned overlay needs real fps data from this machine first.
    #
    # g5-tiger / g5-panther: the SAME PowerMac7,3 as g5-desktop, booted from
    # its Tiger or Panther partition (triple-boot; same IP, one OS at a
    # time). Belong here rather than getting their own --protocol=29 case:
    # Tiger and Leopard both ship rsync 2.6.x, only Panther's 2.5.x needs the
    # downgrade, and g5-panther boots this same PowerMac7,3 into Panther --
    # confirm on the machine before relying on that; the g3 slice min-10.3
    # loads regardless. hw.model still reads PowerMac7,3 either way.
    #
    # quad-leopard / quad-tiger: PowerMac11,2 G5 Quad, dual-boot (same IP,
    # one OS at a time). No qs_machine_map entry, runs the ppc970 baseline,
    # same open per-machine-overlay question as g5-desktop (issue #32). Was
    # missing from this case entirely until #35's launch-QA sweep found it --
    # smoke-dmg.sh already recognized both aliases and so kept "passing"
    # against whatever was last deployed by hand, not by this script.
    HOST="$TARGET"
    RSYNC_EXTRA=""
    ;;
  *)
    echo "unknown target: $TARGET" >&2
    exit 2
    ;;
esac

BIN="$REPO_ROOT/build/quakespasm-fat"
if [ ! -f "$BIN" ]; then
  echo "binary not found: $BIN" >&2
  echo "run: scripts/build-fat.sh" >&2
  exit 1
fi

STAGE=$(mktemp -d -t qs-deploy.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT

echo "[deploy] stage Quakespasm.app bundle"
RESOURCES="$STAGE/Quakespasm.app/Contents/Resources"
mkdir -p "$STAGE/Quakespasm.app/Contents/MacOS"
mkdir -p "$RESOURCES"

cp "$REPO_ROOT/scripts/bundle/Info.plist" "$STAGE/Quakespasm.app/Contents/Info.plist"

# Stamp the PORT release version into the bundle so a human can tell which build
# is installed from Finder's Get Info, not just from the engine console. The
# static plist carries upstream's engine version (0.97.0), which never changes
# between our releases and so identifies nothing. Same source of truth as the
# binary's own version string: QS_PORT_VERSION, i.e. `git describe`.
QS_PORT_VERSION="${QS_PORT_VERSION:-$(git -C "$REPO_ROOT" describe --tags --match 'v[0-9]*' --always --dirty 2>/dev/null || echo unknown)}"
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleShortVersionString 0.97.0-oldmac-$QS_PORT_VERSION" \
  -c "Add :CFBundleVersion string $QS_PORT_VERSION" \
  "$STAGE/Quakespasm.app/Contents/Info.plist" >/dev/null 2>&1 || \
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleShortVersionString 0.97.0-oldmac-$QS_PORT_VERSION" \
  -c "Set :CFBundleVersion $QS_PORT_VERSION" \
  "$STAGE/Quakespasm.app/Contents/Info.plist" >/dev/null
echo "[deploy] bundle version: 0.97.0-oldmac-$QS_PORT_VERSION"

cp "$REPO_ROOT/MacOSX/QuakeSpasm.icns"    "$RESOURCES/"
cp -r "$REPO_ROOT/MacOSX/English.lproj"   "$RESOURCES/"
cp "$REPO_ROOT/MacOSX/codecs/lib"/*.dylib "$STAGE/Quakespasm.app/Contents/MacOS/"
# -a, not -r: BSD cp -r FOLLOWS symlinks it meets while recursing (only the
# top-level argument itself is preserved as a link), which flattens
# SDL.framework's Versions/Current -> Versions/A symlink and everything
# under it into real files/dirs -- one of the three stacked causes of the
# "damaged or incomplete" Finder-launch failure on mini-sl (MISTAKES.md,
# 2026-08-23), still unfixed on this side until now (#30, #35). -a (= -pPR)
# never follows a symlink, matching make-dmg.sh's own `cp -a` for the same
# framework.
cp -a "$REPO_ROOT/MacOSX/SDL.framework"   "$STAGE/Quakespasm.app/Contents/MacOS/"

cp "$BIN" "$STAGE/Quakespasm.app/Contents/MacOS/quakespasm"
chmod +x "$STAGE/Quakespasm.app/Contents/MacOS/quakespasm"
cp "$REPO_ROOT/Quake/quakespasm.pak" "$STAGE/"

# Per-arch baselines + per-machine overlays. host.c picks the right
# baseline at compile time and the right overlay at runtime via sysctl
# hw.model. All ship inside the .app so the bundle is self-contained.
# Comment-stripped, for the same reason make-dmg.sh strips them: Cbuf_Execute
# splits on ';' before it decides a line is a '//' comment, so a semicolon
# inside a comment ends the comment and the rest of the sentence is executed.
#
# Staged BEFORE signing below, not after: codesign seals Contents/Resources
# at sign time, and these cfgs land in Resources/ too. Signing first and
# adding these after (the first cut of this fix did exactly that) leaves the
# codesign block's own "signed" report true while `codesign -v` on the
# result fails with "a sealed resource is missing or invalid" -- caught
# deploying to imac-2019 today.
for cfg in ppc750 ppc7400 ppc970 i386 x86_64 arm64 yosemite sawtooth quicksilver mini-g4 mini-intel mini-sl imac-2019 imac-g5 imac-g4; do
  sed -e 's,//.*,,' -e 's/[[:space:]]*$//' \
      "$REPO_ROOT/scripts/bundle/autoexec-$cfg.cfg" \
    | grep -v '^[[:space:]]*$' \
    > "$RESOURCES/autoexec-$cfg.cfg"
done

# Ad-hoc code-sign the staged bundle, same recipe and same reasons as
# make-dmg.sh (issue #35): REQUIRED for Apple Silicon, where macOS refuses to
# map a page whose code signature does not validate (EXC_BAD_ACCESS, "Code
# Signature Invalid") — deploy.sh ships the same fat binary make-dmg.sh does,
# arm64 slice included, so it needs the same signature. It also stabilises the
# app's code identity so macOS's per-app privacy grants (Desktop folder
# access) don't re-prompt on every deploy. codesign only exists on the
# workstation running this script (Lion/PPC hosts never run it locally); a
# fresh build host without codesign silently skips, same fallback as
# make-dmg.sh.
if command -v codesign >/dev/null 2>&1; then
  echo "[deploy] ad-hoc code-signing the staged bundle"
  SAPP="$STAGE/Quakespasm.app"
  find "$SAPP" -type f -name '*.dylib' -not -path '*.framework/*' -print0 \
    | while IFS= read -r -d '' f; do
        codesign --force --sign - "$f" >/dev/null 2>&1 \
          || echo "[deploy] WARN: could not sign ${f#$SAPP/}" >&2
      done
  for fw in "$SAPP"/Contents/MacOS/*.framework "$SAPP"/Contents/Frameworks/*.framework; do
    [ -d "$fw" ] || continue
    # A versioned framework may only have symlinks and Versions/ at its root.
    # SDL.framework ships License.rtf, ReadMe.txt and UniversalBinaryNotes.rtf
    # there, and codesign refuses the lot with "unsealed contents present in
    # the root directory of an embedded framework" -- missed on the first cut
    # of this block, silently downgraded to a WARN and left the whole bundle
    # unsigned (verified on imac-2019: "code object is not signed at all").
    # Same fix as make-dmg.sh: move them under Versions/A/Resources rather
    # than delete, they're the upstream licence and notes and should ship.
    for stray in "$fw"/*; do
      [ -L "$stray" ] && continue
      [ "$(basename "$stray")" = "Versions" ] && continue
      mkdir -p "$fw/Versions/A/Resources"
      mv "$stray" "$fw/Versions/A/Resources/" 2>/dev/null || true
    done
    codesign --force --sign - "$fw" >/dev/null 2>&1 \
      || echo "[deploy] WARN: could not sign $(basename "$fw")" >&2
  done
  codesign --force --sign - "$SAPP" >/dev/null 2>&1 \
    || echo "[deploy] WARN: could not sign the .app bundle" >&2
  codesign -v "$SAPP" >/dev/null 2>&1 \
    || echo "[deploy] WARN: signature still does not validate after signing" >&2
fi

# Preserve the EXACT bytes about to ship (post ad-hoc-sign, since codesign
# rewrites the Mach-O's LC_CODE_SIGNATURE and changes its hash) as a stable
# local build artefact. bench-evidence.sh's BENCH_ARTEFACT/INSTALL_BIN hash
# check compares raw bytes with no thinning (old-mac-build-host's
# bench-evidence.sh has no lipo step), and its own contract requires
# BENCH_ARTEFACT to come from "the release DMG or build output, never pulled
# fresh from the host under test" (docs/bench-evidence.md) -- so the
# pre-sign build/quakespasm-fat can never satisfy it after this script
# signs the copy that actually gets rsynced. Point BENCH_ARTEFACT at this
# file, not build/quakespasm-fat, for any bench-evidence run following a
# deploy.sh dev/bench deploy.
cp "$STAGE/Quakespasm.app/Contents/MacOS/quakespasm" "$REPO_ROOT/build/quakespasm-fat-deployed"
echo "[deploy] signed binary saved: build/quakespasm-fat-deployed (BENCH_ARTEFACT for bench-evidence.sh)"

# One game folder per Mac (fleet rule, #55): dev and bench builds install into
# the same /Applications/QuakeSpasm that deploy-dmg.sh installs releases into,
# so /Applications holds the latest build and nothing else. bench.sh,
# profile-pass.sh and screenshot.sh all run from here.
BENCH_DIR="/Applications/QuakeSpasm"

# One-time migrations (#47, #55). If the install has no id1/ yet, seed it from
# the retired /Applications/QuakeSpasm-Bench or the legacy ~/Desktop/quake,
# copying (ditto) so the source is never modified. Then delete the -Bench
# folder, but only once the install's own id1/ holds pak0.pak, and only if it
# has no saved games the install lacks. No attic copy: the user's rule
# (2026-09-04) is that generated leftovers go. No-op after the first run.
ssh $SSH_OPTS "$HOST" "mkdir -p '$BENCH_DIR'
  if [ ! -e '$BENCH_DIR/id1' ]; then
    for src in /Applications/QuakeSpasm-Bench/id1 ~/Desktop/quake/id1; do
      if [ -d \"\$src\" ]; then
        ditto \"\$src\" '$BENCH_DIR/id1'
        echo \"seeded $BENCH_DIR/id1 from \$src\"
        break
      fi
    done
  fi
  if [ -d /Applications/QuakeSpasm-Bench ]; then
    if ! ls '$BENCH_DIR/id1' 2>/dev/null | grep -qi '^pak0.pak\$'; then
      echo 'keeping /Applications/QuakeSpasm-Bench: $BENCH_DIR/id1 has no pak0.pak yet'
    else
      extra=''
      for sv in /Applications/QuakeSpasm-Bench/id1/*.sav; do
        [ -f \"\$sv\" ] && [ ! -f '$BENCH_DIR/id1/'\"\$(basename \"\$sv\")\" ] && extra=\"\$extra \$(basename \"\$sv\")\"
      done
      if [ -n \"\$extra\" ]; then
        echo \"keeping /Applications/QuakeSpasm-Bench: saves not in the install:\$extra\"
      else
        rm -rf /Applications/QuakeSpasm-Bench && echo 'removed retired /Applications/QuakeSpasm-Bench'
      fi
    fi
  fi" 2>&1 | sed 's/^/[deploy] /' || true

echo "[deploy] ship to $HOST:$BENCH_DIR/"
# Remove any previously-installed Quakespasm.app wholesale before rsync, same
# reasoning as deploy-dmg.sh. rsync updates a symlink target fine but refuses
# to REPLACE an existing real file/directory with a symlink ("could not make
# way for new symlink") -- exactly what happens upgrading a target that still
# has an old cp -r-flattened SDL.framework (every target deployed before this
# fix) to today's cp -a one. Best-effort: nothing to remove on a fresh target.
ssh $SSH_OPTS "$HOST" "rm -rf '$BENCH_DIR/Quakespasm.app'" 2>/dev/null || true

# Migration: pre-v1.4 builds shipped autoexec cfgs to id1/. Remove any
# stragglers on the target so user-visible id1/ stays clean (engine
# now loads from Resources/ via CFBundle). Best effort — failure on a
# fresh target with no id1/ is fine.
ssh $SSH_OPTS "$HOST" "rm -f '$BENCH_DIR/id1/autoexec.cfg' \
                   '$BENCH_DIR/id1/autoexec-ppc750.cfg' \
                   '$BENCH_DIR/id1/autoexec-ppc7400.cfg' \
                   '$BENCH_DIR/id1/autoexec-ppc970.cfg' \
                   '$BENCH_DIR/id1/autoexec-x86_64.cfg' \
                   '$BENCH_DIR/id1/autoexec-yosemite.cfg' \
                   '$BENCH_DIR/id1/autoexec-sawtooth.cfg' \
                   '$BENCH_DIR/id1/autoexec-quicksilver.cfg' \
                   '$BENCH_DIR/id1/autoexec-mini-g4.cfg' \
                   '$BENCH_DIR/id1/autoexec-mini-intel.cfg' \
                   '$BENCH_DIR/id1/autoexec-imac-2019.cfg' \
                   '$BENCH_DIR/id1/autoexec-imac-g5.cfg' 2>/dev/null" || true

# --checksum: force file-content comparison instead of trusting size+mtime.
# Saw at least one stale-icon case on sawtooth where rsync's size+mtime
# heuristic skipped a real update (298 KB stale icns left in place
# despite the local 2.6 MB version having a different mtime). On a
# 12 MB bundle the checksum cost is negligible (seconds at most) and it
# is the only way to guarantee the deployed bytes match the local repo.
rsync -av --partial --checksum $RSYNC_EXTRA -e "ssh $SSH_OPTS" \
  "$STAGE/" "$HOST:$BENCH_DIR/" | tail -8

# Shared primitive (issue #35), routed through the build-host#105 pin
# (quakespasm#68) and scp'd over for the remote block below to run and then
# delete. shared.sh always execs once it resolves a script rather than
# offering a resolve-only mode (no such flag exists yet -- flagged to
# buildhost as a gap in the pin model, same shape as alephone#43's
# BENCH_ADAPTER/DMG_PORT_CONF findings), so populate its on-disk cache with a
# harmless no-arg call (usage-exits 2, `|| true` absorbs that under
# set -euo pipefail) and scp the cached copy straight off disk instead: the
# remote $HOST has no old-mac-build-host checkout of its own to resolve the
# pin. Best-effort — an unresolvable pin just skips the quarantine-clear/
# lsregister step, same as command -v codesign above.
"$REPO_ROOT/scripts/shared.sh" clear-launch-quarantine.sh >/dev/null 2>&1 || true
CLQ_PIN="$(tr -d '[:space:]' < "$REPO_ROOT/shared-scripts.pin" 2>/dev/null || true)"
CLQ_BUILDHOST_REPO="${OLDMAC_BUILDHOST_REPO:-$REPO_ROOT/../old-mac-build-host}"
CLQ_RESOLVED="$(git -C "$CLQ_BUILDHOST_REPO" rev-parse --verify -q "${CLQ_PIN}^{commit}" 2>/dev/null || true)"
CLQ_CACHED="${RETRO_SHARED_CACHE:-$HOME/.cache/retro-shared}/$CLQ_RESOLVED/clear-launch-quarantine.sh"
if [ -n "$CLQ_RESOLVED" ] && [ -f "$CLQ_CACHED" ]; then
  scp -pq $SSH_OPTS "$CLQ_CACHED" "$HOST:.qs-clear-launch-quarantine.sh"
fi

# Post-deploy verification: md5 the binary and the icon on the target
# and compare to the local source. Catches silent rsync-skipped files
# (we saw this with --partial leaving a 298 KB stale icns on sawtooth).
# From the STAGED copy, not $BIN: ad-hoc signing (above) rewrites the
# binary's Mach-O signature in place, so $BIN and the shipped copy diverge
# by design once signing is on -- comparing against $BIN here always
# false-positives the WARN below. The staged copy is what was actually sent.
LOCAL_BIN_MD5=$(md5sum "$STAGE/Quakespasm.app/Contents/MacOS/quakespasm" | awk '{print $1}')
LOCAL_ICN_MD5=$(md5sum "$REPO_ROOT/MacOSX/QuakeSpasm.icns" | awk '{print $1}')
# Back to a single-quoted remote block (matching every other block in this
# script): BENCH_DIR is always the same literal path, so it is spliced in as
# plain text below rather than reopened as a bash-interpolated double-quoted
# string, which would also require re-escaping every remote-side $ in this
# block — the exact mistake caught in review before this shipped.
REMOTE_VERIFY=$(ssh $SSH_OPTS "$HOST" '
  if command -v md5 >/dev/null 2>&1; then
    BIN_MD5=$(md5 -q /Applications/QuakeSpasm/Quakespasm.app/Contents/MacOS/quakespasm 2>/dev/null)
    ICN_MD5=$(md5 -q /Applications/QuakeSpasm/Quakespasm.app/Contents/Resources/QuakeSpasm.icns 2>/dev/null)
  else
    BIN_MD5=$(md5sum /Applications/QuakeSpasm/Quakespasm.app/Contents/MacOS/quakespasm 2>/dev/null | awk "{print \$1}")
    ICN_MD5=$(md5sum /Applications/QuakeSpasm/Quakespasm.app/Contents/Resources/QuakeSpasm.icns 2>/dev/null | awk "{print \$1}")
  fi
  echo "$BIN_MD5 $ICN_MD5"
' 2>/dev/null)
REMOTE_BIN_MD5=$(echo "$REMOTE_VERIFY" | awk '{print $1}')
REMOTE_ICN_MD5=$(echo "$REMOTE_VERIFY" | awk '{print $2}')
if [ "$LOCAL_BIN_MD5" != "$REMOTE_BIN_MD5" ]; then
  echo "[deploy] WARN: binary md5 mismatch on $HOST (local $LOCAL_BIN_MD5 vs remote $REMOTE_BIN_MD5)"
fi
if [ "$LOCAL_ICN_MD5" != "$REMOTE_ICN_MD5" ]; then
  echo "[deploy] WARN: icon md5 mismatch on $HOST (local $LOCAL_ICN_MD5 vs remote $REMOTE_ICN_MD5)"
fi

ssh $SSH_OPTS "$HOST" 'chmod +x /Applications/QuakeSpasm/Quakespasm.app/Contents/MacOS/quakespasm 2>/dev/null

# Round v4 §14.7: scrub any custom-icon overlay left from a previous
# Get-Info-paste icon edit. The canonical icon now lives at
# Contents/Resources/QuakeSpasm.icns (sourced from MacOSX/QuakeSpasm.icns
# in the repo). Without this scrub Finder would keep showing the old
# pasted overlay because kHasCustomIcon makes the Icon\r resource fork
# win over CFBundleIconFile. find -name "Icon?" matches the literal
# Icon-followed-by-CR filename without the inline-CR-quoting hell.
APP=/Applications/QuakeSpasm/Quakespasm.app
find "$APP" -maxdepth 1 -name "Icon?" -exec rm -f {} \; 2>/dev/null
# SetFile is in /Developer/Tools on Tiger and at /usr/bin on Lion. -a c
# clears the kHasCustomIcon flag (lowercase = clear, capital = set).
if command -v SetFile >/dev/null 2>&1; then
  SetFile -a c "$APP" 2>/dev/null || true
elif [ -x /Developer/Tools/SetFile ]; then
  /Developer/Tools/SetFile -a c "$APP" 2>/dev/null || true
fi

# Defensive quarantine clear + LaunchServices re-register (issue #35, shared
# primitive from old-mac-build-host#34, copied over by scp above since this
# whole block runs ON THE TARGET over ssh and the script itself is not part
# of the shipped bundle). rsync never sets com.apple.quarantine, so the clear is
# normally a no-op — belt and suspenders against anything upstream of this
# step (Time Machine metadata, a future transport that does set it) leaving
# the fleet copy quarantined. lsregister -f matters independently of
# quarantine: a stale LaunchServices registration for a rebuilt app at this
# same path can make Finder open the wrong old copy.
if [ -x ~/.qs-clear-launch-quarantine.sh ]; then
  ~/.qs-clear-launch-quarantine.sh "$APP" 2>&1 | sed "s/^/[deploy] /"
  rm -f ~/.qs-clear-launch-quarantine.sh
fi

echo "[deploy] OK on $(hostname -s)"'
