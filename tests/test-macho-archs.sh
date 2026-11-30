#!/bin/sh
# scripts/macho-archs.sh names Mach-O slices from the header bytes alone.
# No hardware, no lipo: builds tiny headers with printf in a temp dir.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
FIXTURE="$here/tests/fixtures/macho-archs.sh"
# Full mode (OLDMAC_BUILDHOST_REPO set): run the canonical script at the pin and
# check the vendored copy has not drifted. Fixture mode (public CI, no build-host
# checkout): run the vendored copy.
if [ -n "${OLDMAC_BUILDHOST_REPO:-}" ]; then
	MACHO=$("$here/scripts/shared.sh" --resolve macho-archs.sh) || { echo "FAIL: cannot resolve pinned macho-archs.sh"; exit 1; }
	echo "mode: full (canonical script from $OLDMAC_BUILDHOST_REPO)"
	cmp -s "$MACHO" "$FIXTURE" && echo "ok   vendored fixture is byte-identical to the pinned script" \
		|| { echo "FAIL tests/fixtures/macho-archs.sh differs from the pinned script (refresh it)"; exit 1; }
else
	MACHO=$FIXTURE
	echo "mode: fixture (vendored copy)"
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
fail=0

check () {  # name expected file
	got=$(sh "$MACHO" "$3" 2>/dev/null) || got="exit $?"
	if [ "$got" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1: got '$got', want '$2'"; fail=1; fi
}

printf '\376\355\372\316\000\000\000\022\000\000\000\012' > "$tmp/thin-ppc7400"
check "thin big-endian ppc7400" ppc7400 "$tmp/thin-ppc7400"

printf '\317\372\355\376\007\000\000\001\003\000\000\000' > "$tmp/thin-x86_64"
check "thin little-endian x86_64" x86_64 "$tmp/thin-x86_64"

printf '\312\376\272\276\000\000\000\002\000\000\000\022\000\000\000\011\000\000\000\000\000\000\000\000\000\000\000\000\001\000\000\007\000\000\000\003' > "$tmp/fat"
check "fat ppc750 + x86_64" "ppc750 x86_64" "$tmp/fat"

printf 'not a macho file' > "$tmp/text"
check "non-Mach-O is rejected" "exit 1" "$tmp/text"
check "missing file is rejected" "exit 1" "$tmp/nonexistent"

exit "$fail"
