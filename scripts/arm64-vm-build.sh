#!/bin/sh
# arm64-vm-build.sh: runs ON the macOS VM, shipped as run.sh inside the bundle
# arm64-bundle.sh stages. Builds the arm64 slice from the bundle's src/ and leaves
# the result in <bundle>/out/. No git, no network, no build-host checkout.
#
# usage: run.sh        (from anywhere; paths come from this file's own location)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
[ "$(uname -m)" = arm64 ] || { echo "[arm64-vm] this box is $(uname -m), not arm64" >&2; exit 1; }
rm -rf "$here/out"
mkdir -p "$here/out"
cd "$here/src"
QS_PORT_VERSION=$(cat "$here/VERSION") QS_SOURCE_STAMP=$(cat "$here/STAMP") scripts/build-arm64.sh
cp build/quakespasm-arm64 "$here/out/quakespasm-arm64"
cp build/stamps/arm64/SOURCE-STAMP "$here/out/SOURCE-STAMP"
( cd "$here/out" && shasum -a 256 quakespasm-arm64 > SHA256 )
lipo -archs "$here/out/quakespasm-arm64"
