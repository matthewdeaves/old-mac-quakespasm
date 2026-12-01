#!/usr/bin/env bash
# gate.sh - the repo's gate: shellcheck, the hardware-free tests CI runs, and the standard checks.
# No fleet host, no network. shellcheck/python3 clang run via docker (--init) when not installed;
# the step prints SKIP when neither is available.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO" || exit 1
FAILED=0
step () { local n="$1"; shift; if "$@"; then echo "PASS $n"; else echo "FAIL $n"; FAILED=1; fi; }

lint () {
	if command -v shellcheck >/dev/null 2>&1; then shellcheck -S warning scripts/*.sh tests/*.sh
	elif command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
		docker run --rm --init -v "$REPO:/mnt:ro" -w /mnt koalaman/shellcheck-alpine sh -c 'shellcheck -S warning scripts/*.sh tests/*.sh'
	else echo "SKIP shellcheck (no shellcheck, no docker)"; fi
}
perf_reuse () { PERF_REUSE_ALLOW_SKIP=1 python3 tests/perf-reuse-check.py; }

step shellcheck lint
step test-macho-archs sh tests/test-macho-archs.sh
step test-machine-cfgs bash tests/test-machine-cfgs.sh
step test-deploy-stage bash tests/test-deploy-stage.sh
step test-arm64-bundle bash tests/test-arm64-bundle.sh
step perf-reuse-check perf_reuse
step test-standard bash tests/test-standard.sh
[ "$FAILED" = 0 ] && echo "gate: PASS" || echo "gate: FAIL"
exit "$FAILED"
