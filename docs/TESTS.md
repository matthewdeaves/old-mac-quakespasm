# Test entry points

## Local checks
`tests/test-macho-archs.sh` (slice naming from Mach headers) and `tests/test-deploy-stage.sh` (host classification, bundle staging and signing, deploy md5 gate, smoke shim; fake ssh and codesign, no hardware) run in CI. `tests/test-arm64-bundle.sh` stages the arm64 lease bundle and runs the lease script against a fake ssh. `tests/frame-check.py` compares frames; `tests/perf-reuse-check.py` checks rendering/audio reuse. Their command-line interfaces live in those files.

## The gate
`tests/gate.sh` runs shellcheck, the tests above (no hardware, no network) and `tests/test-standard.sh`. `scripts/push.sh` runs it and then pushes; `.githooks/pre-push` runs it for a plain `git push` (set `core.hooksPath` to `.githooks` once per clone).

## Commit-level CI
`.github/workflows/build-mac.yml` and `.github/workflows/build-linux.yml` are the only commit-level CI workflows. A commit deleted both on 2026-08-28; retain both when changing the build path.

## Runtime checks
Use `scripts/smoke-dmg.sh` for installed production-launch checks and `scripts/bench.sh` for timedemos. `docs/qemu-loop.md` describes the VM loop.
