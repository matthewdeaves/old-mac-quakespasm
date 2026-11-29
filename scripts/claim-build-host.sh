# shellcheck shell=bash
# Sourced by build.sh and build-fat.sh. The claim is a lock ON the build host,
# visible to every repo and workstation; it serialises builds (two makes in one
# remote tree race on the .o files and stamp the wrong cpusubtype).
#   claim_build_host <label>  sets and exports BUILD_HOST (honours a preset one)
#   release_build_host        for the caller's EXIT trap
# The nonce lets the release present the same claim as the acquire.

claim_build_host() {
	local label="$1" root pick
	root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
	pick="$root/scripts/shared.sh"
	export BENCH_LOCK_CLAIM="${BENCH_LOCK_CLAIM:-$$.$(date +%s).${RANDOM:-0}}"
	if [ -z "${BUILD_HOST:-}" ]; then
		BUILD_HOST="$(BUILD_LOCK_WAIT="${BUILD_LOCK_WAIT:-900}" "$pick" pick-build-host.sh --acquire "$label")" || {
			echo "$label: no free build host; see scripts/shared.sh pick-build-host.sh --status" >&2
			return 1
		}
	else
		BUILD_HOST="$(BUILD_LOCK_WAIT="${BUILD_LOCK_WAIT:-900}" "$pick" pick-build-host.sh --acquire-host "$BUILD_HOST" "$label")" || {
			echo "$label: could not claim $BUILD_HOST; see scripts/shared.sh pick-build-host.sh --status" >&2
			return 1
		}
	fi
	export BUILD_HOST
	echo "[build] claimed build host: $BUILD_HOST"
}

release_build_host() {
	"$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/shared.sh" pick-build-host.sh --release "$BUILD_HOST" >/dev/null 2>&1 ||
		echo "[build] warn: release of $BUILD_HOST failed" >&2
}
