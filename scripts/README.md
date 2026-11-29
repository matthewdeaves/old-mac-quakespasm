# scripts/: build, deploy, bench tooling for QuakeSpasm

Build, deploy and benchmark script lookup for QuakeSpasm.
Build targets name slices; fleet aliases name physical machines or boot partitions.
Detailed script contracts are in `docs/SCRIPT-CONTRACTS.md`; compiler flags in `docs/TOOLCHAIN.md`.

## Overview

Overview of the build, deploy and bench tooling: the multi-host workflow, a quick start, one line per script, parallel-safety notes and the bundle layout. Sections: Quick start, Scripts, Parallel-safety notes, Bundle layout, Why all the SSH knob-twiddling (`grep -n '^## ' scripts/README.md`). Per-script gotchas are in `scripts/CLAUDE.md`.

Multi-host workflow: edit on the orchestration Mac → build on a claimed Lion
build host (`build.sh` / `build-fat.sh` claim a free one via `scripts/claim-build-host.sh`, #68) → run on the bench hosts. Per-machine overlays are named by what the engine detects (hw.model, or GL renderer for `geforce9400`), not by fleet alias. Hosts are fleet aliases,
listed by `scripts/shared.sh fleet-hosts.sh --cap bench`; this repo names none.
Their ssh and legacy-crypto setup belongs to the build host's fleet config.

Project goal and the perf-knob inventory live in `/CLAUDE.md` and `docs/KNOBS.md`;
the decisions behind this tooling are in `docs/adr/`. Per-machine shipping
defaults: `scripts/bundle/autoexec-<machine>.cfg`. Per-script gotchas:
`scripts/CLAUDE.md`.

**Bench classes (4 distinct binaries).** `scripts/host-class.sh` asks each host for
its CPU subtype and `hw.model`, so no script keeps a per-machine table.

| class     | CPUs                             | binary            | timedemo timeout |
|-----------|----------------------------------|-------------------|------------------|
| ppc750    | G3, Panther or Tiger             | `quakespasm-g3`   | 240 s            |
| ppc7400   | G4 (Tiger)                       | `quakespasm-g4`   | 180 s            |
| ppc970    | G5 (Panther to Leopard)          | `quakespasm-g5`   | 110 s            |
| x86_64    | Core 2 Duo (Lion, Snow Leopard) to Apple Silicon-era Intel | `quakespasm-lion` | 60 s |

The per-machine overlay is the `autoexec-<name>.cfg` that `Quake/host.c`
(`qs_machine_map`) selects for the host's `hw.model`. A dual-boot Mac is benched
under each install's own alias, one at a time.

The QEMU VM target is not a Mac: start it with `scripts/shared.sh qemu-vm.sh up`
(setup in that script's header), and read its fps as relative, since it follows
the host's load. It is the one PPC target that is always free, and the loop that
fixed #70. `qemu-vm.sh`/`qemu-profile.sh` are buildhost's shared scripts
(build-host#120), not a copy in this repo — see the Scripts table below.

The R300 G5 (the only GL-2.0 GPU) is forced to the GL 1.x path and benches
**native-res only**. ADR 0007. A build-only host appears in no bench or deploy
list (`fleet-hosts.sh --role build`).
The matrix spans the GPU axis from fixed-function (Rage 128, GeForce2 MX)
through programmable-pre-shader-2.0 (Radeon 9000/9200) and early Intel
integrated (GMA 950) to modern discrete (Radeon Pro 580X), useful for
separating GPU-bound from CPU-bound effects.

The three G4 machines share `build/quakespasm-g4` (`-mcpu=7400 -maltivec`
is correct for all three; the 7450 + 7447A run 7400 baseline happily).
The two Intel machines share `build/quakespasm-lion`.

## Quick start

```bash
# Build the fat binary (ppc750 + ppc7400 + ppc970 + x86_64 + i386 sub-builds on
# ONE claimed Lion host, held for the whole run so the slices lipo together).
scripts/build-fat.sh

# Deploy (assemble Quakespasm.app + ship to /Applications/QuakeSpasm/ on the host).
# Same fat binary + same bundle layout shipped to every machine: host.c
# picks the right slice + per-machine autoexec at boot via CFBundle.
scripts/deploy.sh <alias>

# Build a distributable .dmg (Quakespasm.app + quakespasm.pak + user
# README) for handing to the Macs. One image installs on all of them.
# Builds on a reachable Tiger box by default and content-verifies the
# binaries inside the image against source (md5: 3 retries, fail loud).
# The fat binary is stamped with the git release version (build-fat.sh),
# so the engine reports e.g. "QuakeSpasm 0.97.0-oldmac-v1.9".
scripts/make-dmg.sh v1.9

# Test the .dmg the way an end user installs it, then smoke-launch it with
# the production config (the path that caught the Q2 corrupt-DMG crash).
# deploy-dmg first removes any older QuakeSpasm-OldMac-*.dmg on the target.
# It stages a fresh /Applications/QuakeSpasm install and copies legacy Desktop id1/.
# #68: run through the pin, with DMG_PORT_CONF set and a full DMG path (not
# a bare version string — see docs/DEVELOPMENT.md's "Shared fleet scripts").
DMG_PORT_CONF="$PWD/scripts/dmg-port.conf" scripts/shared.sh deploy-dmg.sh <alias> "$PWD/dist/QuakeSpasm-OldMac-v1.9.dmg"
DMG_PORT_CONF="$PWD/scripts/dmg-port.conf" scripts/shared.sh smoke-dmg.sh  <alias> demo1

# Run a single bench
scripts/bench.sh <alias> demo1 1024x768

# Full baseline matrix (3 demos × 2 res × 3 runs each) in parallel: wall time is
# the slowest leg. Name the hosts to bench (one alias per machine).
scripts/parallel-bench.sh $(scripts/shared.sh fleet-hosts.sh --cap bench)

# Quick iteration loop: demo1 only at both res: all named hosts parallel (~3-4 min)
scripts/parallel-bench.sh --quick

# Bench HEAD and commit the resulting CSV rows + raw logs in one shot.
# Canonical post-phase action: enforces the bench-and-commit cadence.
scripts/bench-and-commit.sh "Phase 2.1 BGRA lightmaps"

# Custom subsets via env vars
DEMOS=demo1 RESES=640x480 RUNS=2 scripts/parallel-bench.sh <alias>
```

`benchmarks/results.csv` is a **rolling history**, every grid run appends.
This is how we see the optimization trajectory across phases. Use
`parallel-bench.sh --reset` only when starting a fresh optimization round
(it wipes after backing up to `results.csv.bak.<ts>`).

Raw `qconsole.log`s live in `benchmarks/raw/<commit>_<machine>_<demo>_<res>_runN.log`.

**Historical CSV note:** rows before 2026-05-09 carry old machine names (`g3`, `g4`, `g4mini`, `lion`), the same hardware under today's aliases.

`deploy.sh` always ships the fat binary; per-machine settings travel
inside `Contents/Resources/`. Full Info.plist key list, install_name_tool
fixup and the bundle rationale: ADR 0010. The fat-SDL build recipes:
`MacOSX/SDL-rebuild.md`.

## SSH

Every script uses `-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4`; the legacy-crypto host config is the fleet's (see the build host's docs). `deploy.sh` adds `--protocol=29` to rsync for a host whose rsync is 2.5.x (Panther), detected by `host-class.sh`. The orchestration host needs a real rsync rather than macOS 15+'s openrsync (`/CLAUDE.md`).
