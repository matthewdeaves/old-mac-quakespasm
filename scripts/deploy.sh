#!/usr/bin/env bash
# Assemble a self-contained Quakespasm.app bundle and deploy it to the
# target machine. Idempotent — safe to re-run.
#
# usage: scripts/deploy.sh <alias>   (any fleet host; scripts/shared.sh fleet-hosts.sh)
#
# pre:   build/quakespasm-fat must exist (scripts/build-fat.sh)
#
# Ships ONE fat Mach-O inside a self-contained Quakespasm.app (per-arch and
# per-machine autoexec cfgs in Contents/Resources, loaded by host.c via CFBundle).
# Installs into /Applications/QuakeSpasm/, the folder scripts/deploy-dmg.sh
# installs releases into (one game folder per Mac, #55): a dev deploy replaces the
# installed .app in place, no rollback; re-run deploy-dmg.sh to go back to a
# release. id1/ is seeded once from a retired -Bench folder or ~/Desktop/quake
# (#47), copying only.

set -euo pipefail
SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

TARGET="${1:?usage: $0 <alias>}"

# Claim this machine for the whole run (scripts/pick-bench-host.sh): re-exec under
# the picker's --run so the lock is released however this exits.
# RETRO_BENCH_LOCK stops the re-exec recursing; BENCH_NO_LOCK=1 is for debugging
# the picker itself.
_PICK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/shared.sh"
if [ "${RETRO_BENCH_LOCK:-}" != "$TARGET" ] && [ "${BENCH_NO_LOCK:-0}" != 1 ] && [ -x "$_PICK" ]; then
	export RETRO_BENCH_LOCK="$TARGET"
	exec "$_PICK" pick-bench-host.sh --run "$TARGET" "deploy" -- "$0" "$@"
fi

# SDL.framework (MacOSX/) is one 3-arch fat serving every target.
# shellcheck source=scripts/host-class.sh
. "$REPO_ROOT/scripts/host-class.sh"
HOST="$TARGET"
host_probe "$HOST"

BIN="$REPO_ROOT/build/quakespasm-fat"
if [ ! -f "$BIN" ]; then
  echo "binary not found: $BIN" >&2
  echo "run: scripts/build-fat.sh" >&2
  exit 1
fi

STAGE=$(mktemp -d -t qs-deploy.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT

echo "[deploy] stage Quakespasm.app bundle"
QS_PORT_VERSION="${QS_PORT_VERSION:-$(git -C "$REPO_ROOT" describe --tags --match 'v[0-9]*' --always --dirty 2>/dev/null || echo unknown)}"
# shellcheck source=scripts/stage-app.sh
. "$REPO_ROOT/scripts/stage-app.sh"
stage_app "$STAGE/Quakespasm.app" "$BIN" "$QS_PORT_VERSION"
cp "$REPO_ROOT/Quake/quakespasm.pak" "$STAGE/"
sign_app "$STAGE/Quakespasm.app"

# Keep the signed bytes that ship (signing rewrites the Mach-O) as the
# BENCH_ARTEFACT for bench-evidence.sh; build/quakespasm-fat no longer matches.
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
# Remove the old .app first: rsync cannot replace a real directory with a symlink
# (an old flattened SDL.framework). Best-effort on a fresh target.
ssh $SSH_OPTS "$HOST" "rm -rf '$BENCH_DIR/Quakespasm.app'" 2>/dev/null || true

# Migration: pre-v1.4 builds shipped autoexec cfgs to id1/ (the engine now loads
# them from Resources/ via CFBundle). Best effort: a fresh target has no id1/.
ssh $SSH_OPTS "$HOST" "rm -f '$BENCH_DIR/id1/autoexec.cfg' '$BENCH_DIR'/id1/autoexec-*.cfg 2>/dev/null" || true

# --checksum: rsync once skipped a real icon update on size+mtime.
rsync -av --partial --checksum $RSYNC_EXTRA -e "ssh $SSH_OPTS" \
  "$STAGE/" "$HOST:$BENCH_DIR/" | tail -8

# clear-launch-quarantine.sh comes from the shared pin; the remote has no
# build-host checkout, so scp the cached copy for the remote block below to run
# and delete. Best-effort: an unresolvable pin skips the quarantine clear.
CLQ_CACHED="$("$REPO_ROOT/scripts/shared.sh" --resolve clear-launch-quarantine.sh 2>/dev/null || true)"
if [ -n "$CLQ_CACHED" ] && [ -f "$CLQ_CACHED" ]; then
  scp -pq $SSH_OPTS "$CLQ_CACHED" "$HOST:.qs-clear-launch-quarantine.sh"
fi

# Post-deploy verification: md5 the binary and icon on the target against the
# STAGED copies (signing rewrites the binary, so $BIN is not what was sent). A
# mismatch fails the deploy: rsync can silently skip a file.
_md5() { if command -v md5sum >/dev/null 2>&1; then md5sum "$1" | awk '{print $1}'; else md5 -q "$1"; fi; }
LOCAL_BIN_MD5=$(_md5 "$STAGE/Quakespasm.app/Contents/MacOS/quakespasm")
LOCAL_ICN_MD5=$(_md5 "$REPO_ROOT/MacOSX/QuakeSpasm.icns")
REMOTE_VERIFY=$(ssh $SSH_OPTS "$HOST" '
  A=/Applications/QuakeSpasm/Quakespasm.app/Contents
  for f in $A/MacOS/quakespasm $A/Resources/QuakeSpasm.icns; do
    if command -v md5 >/dev/null 2>&1; then md5 -q "$f" 2>/dev/null; else md5sum "$f" 2>/dev/null | awk "{print \$1}"; fi
  done') || { echo "[deploy] FAIL: could not read back md5s on $HOST" >&2; exit 1; }
REMOTE_BIN_MD5=$(echo "$REMOTE_VERIFY" | sed -n 1p)
REMOTE_ICN_MD5=$(echo "$REMOTE_VERIFY" | sed -n 2p)
if [ "$LOCAL_BIN_MD5" != "$REMOTE_BIN_MD5" ]; then
  echo "[deploy] FAIL: binary md5 mismatch on $HOST (local $LOCAL_BIN_MD5 vs remote $REMOTE_BIN_MD5)" >&2; exit 1
fi
if [ "$LOCAL_ICN_MD5" != "$REMOTE_ICN_MD5" ]; then
  echo "[deploy] FAIL: icon md5 mismatch on $HOST (local $LOCAL_ICN_MD5 vs remote $REMOTE_ICN_MD5)" >&2; exit 1
fi

ssh $SSH_OPTS "$HOST" 'chmod +x /Applications/QuakeSpasm/Quakespasm.app/Contents/MacOS/quakespasm 2>/dev/null

# Scrub a custom-icon overlay (Icon\r resource fork) left by a Get-Info paste: it
# wins over CFBundleIconFile. The icon lives at Contents/Resources/QuakeSpasm.icns.
APP=/Applications/QuakeSpasm/Quakespasm.app
find "$APP" -maxdepth 1 -name "Icon?" -exec rm -f {} \; 2>/dev/null
# SetFile is in /Developer/Tools on Tiger and at /usr/bin on Lion. -a c
# clears the kHasCustomIcon flag (lowercase = clear, capital = set).
if command -v SetFile >/dev/null 2>&1; then
  SetFile -a c "$APP" 2>/dev/null || true
elif [ -x /Developer/Tools/SetFile ]; then
  /Developer/Tools/SetFile -a c "$APP" 2>/dev/null || true
fi

# Quarantine clear + LaunchServices re-register (#35), copied by scp above: this
# block runs on the target.
if [ -x ~/.qs-clear-launch-quarantine.sh ]; then
  ~/.qs-clear-launch-quarantine.sh "$APP" 2>&1 | sed "s/^/[deploy] /"
  rm -f ~/.qs-clear-launch-quarantine.sh
fi

echo "[deploy] OK on $(hostname -s)"'
