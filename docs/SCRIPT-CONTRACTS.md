# scripts/: per-script gotchas

Host matrix and script list: `scripts/README.md`. Decisions: `docs/adr/`. This file holds only the gotchas neither covers.

Build TARGET names (`g3`/`g4`/`g5`/`lion`) are chip family plus SDK, not
machines; fleet aliases name machines (`scripts/shared.sh fleet-hosts.sh`).
`deploy.sh` **always ships the fat binary**; `build.sh` exists as
`build-fat.sh`'s sub-step and for diagnosing a one-slice compile error.

## Per-script gotchas

- **build.sh** serialises by claiming the build host (the picker lock), so two
  makes never share a remote tree. `scripts/ensure-subtype.sh` asserts and repairs the
  PPC cpusubtype after every build (`macho-archs.sh` reads it back); it also
  stamps `QS_PORT_VERSION` (ADR 0004).
- **deploy.sh / bench.sh** load the two autoexec layers from the bundle;
  `bench.sh` stages them as a temp `id1/autoexec.cfg` and passes
  `-noarchautoexec` to avoid double-apply. `EXTRA_CVARS="+cvar val"` runs as a
  stuffcmd after the autoexec, so it wins for a single-cvar A/B. ADR 0006.
- **bench.sh** timeouts come from `host-class.sh` per CPU class (G3 240 s,
  G4 180 s, G5 110 s, Intel 60 s).
- **make-dmg.sh** defaults to a reachable Tiger host and content-verifies the
  binaries inside the image against source. **deploy-dmg.sh / smoke-dmg.sh**
  install and production-launch it. They are buildhost's shared scripts
  (build-host#96), run via `scripts/shared.sh` at this repo's pinned revision
  (build-host#105, #68), never edited here: change `dmg-port.conf`, or send
  buildhost the fix. ADR 0005.
- **bench-and-commit.sh** refuses dirty trees and any NA fps cell; the
  manual-commit override for a lone transient is in ADR 0009.
- **make-icon.py**, conservative defaults, Photoshop over `--scrub-interior`.
  ADR 0010.

## Host-side reboot recovery

A fullscreen hard-kill on the G3 leaves Panther's display LUT corrupt (black screen, mouse moves, ssh alive) and Finder may be wedged. Where the host already has the NOPASSWD sudoers entry, `ssh <host> 'sudo /sbin/reboot -q'` reboots at kernel level (Leopard's sudo has no `-n`). Do not power-cycle before it has failed. Details: `docs/legacy-mac-hardware.md`, ADR 0007.

## Shell traps

- `ssh host "cd /foo && ./prog &"` backgrounds the whole `cd && ./prog` chain in a subshell, so the parent's cwd never changes. Put `cd` and `rm` on foreground lines and `&` only the long command.
- `scp | tee` without `set -o pipefail` masks failures.
- Don't pass `CPUFLAGS` via env to `make -f Makefile.darwin`: the makefile resets it. Pass it on the command line (`build.sh` does).

## Command signatures

`scripts/build-fat.sh` builds the fat app; `scripts/build.sh <target>` is the one-slice entry point.
`scripts/deploy.sh <machine>` deploys; `scripts/smoke-dmg.sh <host>` checks the installed app.
`scripts/bench.sh <machine> <demo> <WxH>` measures a timedemo. `scripts/shared.sh` selects the pinned shared tools.

## Lock exports

- **`BENCH_NO_LOCK=1`** is a local escape hatch some scripts honour to skip the claim, for debugging the picker itself; the shared picker does not read it. Never use it to get past a machine someone else is holding.
- **A split acquire/release pair must export `BENCH_LOCK_CLAIM`.** Without it the picker can only match `user@host:repo`, which every session in this repo shares, so a sibling session's `--release` silently drops your lock. `--run` handles this itself; `build-fat.sh` and `build.sh` export it. Measured 2026-08-22.
- **Guard a re-exec on WHICH host is held, not whether any is.** `pick-bench-host.sh --run` exports `RETRO_BENCH_LOCK` naming the claimed host, so `[ -z "${RETRO_BENCH_LOCK:-}" ]` means "inside ANY claim" and makes a script skip claiming a DIFFERENT machine. Compare against the target: `[ "${RETRO_BENCH_LOCK:-}" != "$TARGET" ]`. Ten scripts were wrong; fixed in 77b78a02.
