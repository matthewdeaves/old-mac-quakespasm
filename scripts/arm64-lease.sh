#!/usr/bin/env bash
# arm64-lease.sh: build the arm64 slice on a leased Apple Silicon VM (about 5 to 10
# minutes), then wipe the VM's copy. Run from the Linux box DURING a lease only.
#
# usage: ARM64_VM=<user@host> [ARM64_VM_PORT=<port>] \
#          scripts/arm64-lease.sh <bundle-dir> <result-dir>
#   bundle-dir  made by scripts/arm64-bundle.sh
#   result-dir  receives quakespasm-arm64, SOURCE-STAMP, SHA256
#
# Everything on the VM lives under /tmp and is removed on exit, success or not.
# Afterwards, for the fuse (the stamp must equal the bundle's, or build-fat.sh
# refuses the slice):
#   mkdir -p build/stamps/arm64 && cp <result-dir>/quakespasm-arm64 build/ &&
#   cp <result-dir>/SOURCE-STAMP build/stamps/arm64/
set -euo pipefail

BUNDLE="${1:?usage: $0 <bundle-dir> <result-dir>}"
RESULT="${2:?usage: $0 <bundle-dir> <result-dir>}"
: "${ARM64_VM:?set ARM64_VM to user@host of the leased VM}"
PORT="${ARM64_VM_PORT:-22}"
for f in run.sh STAMP VERSION src; do
	[ -e "$BUNDLE/$f" ] || { echo "[arm64-lease] $BUNDLE is not a bundle (no $f); run scripts/arm64-bundle.sh" >&2; exit 2; }
done

SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -p "$PORT")
REMOTE="/tmp/qs-arm64.$$"
_wipe() { ssh "${SSH_OPTS[@]}" "$ARM64_VM" "rm -rf '$REMOTE'" >/dev/null 2>&1 || echo "[arm64-lease] warn: could not remove $REMOTE on the VM" >&2; }
trap _wipe EXIT

ssh "${SSH_OPTS[@]}" "$ARM64_VM" "mkdir -p '$REMOTE'"
rsync -a -e "ssh ${SSH_OPTS[*]}" "$BUNDLE/" "$ARM64_VM:$REMOTE/"
ssh "${SSH_OPTS[@]}" "$ARM64_VM" "'$REMOTE/run.sh'"
mkdir -p "$RESULT"
rsync -a -e "ssh ${SSH_OPTS[*]}" "$ARM64_VM:$REMOTE/out/" "$RESULT/"

got="$(head -n1 "$RESULT/SOURCE-STAMP" | tr -d '[:space:]')"
want="$(head -n1 "$BUNDLE/STAMP" | tr -d '[:space:]')"
[ "$got" = "$want" ] || { echo "[arm64-lease] stamp mismatch: want $want got $got" >&2; exit 1; }
( cd "$RESULT" && shasum -a 256 -c SHA256 )
echo "[arm64-lease] OK: $RESULT/quakespasm-arm64 (stamp $(printf %s "$want" | cut -c1-12))"
