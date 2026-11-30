# QuakeSpasm old-Mac port

One fat `Quakespasm.app` for PowerPC, Intel and Apple Silicon, from Mac OS X 10.3.9 Panther to current macOS. Floor: 20 fps G3, 25 fps G4/G5/Lion. Above it, effects beat fps; win fps by optimising code.

## Traps
- Check `MISTAKES.md` before revisiting an optimisation; failed experiments live there and in its archive.
- Export `BENCH_LOCK_CLAIM` for split acquire/release; a re-exec guard must check WHICH host is held (see docs/SCRIPT-CONTRACTS.md, Lock exports).
- Start fleet games through shared `launch-game.sh` (see docs/LAUNCH.md, #80).
- Public repo: never copy addresses, keys, tunnel tokens or `.env` content from build-host or retro-server-infra, in code, docs or commit messages; naming a server release tag is fine, saying where it runs is not.
- Issues: do not file or track GitHub issues or tickets. Fix obvious work in a commit or PR; record a fixed bug in BUGFIXES.md and a failed experiment in MISTAKES.md; anything that needs Matt (a decision, a device check, a real-hardware test) goes in the session's final report.
- Keep both named commit-level CI workflows, `build-mac.yml` and `build-linux.yml`; they were deleted on 2026-08-28 (see docs/TESTS.md).
- Each agent works in its own git worktree (`git worktree add`); never run tests or commit in a checkout another agent is using, because they would run over, or commit, that agent's unfinished changes.

## Where to look
- Docs → `docs/README.md`
- Build → `docs/DEVELOPMENT.md`, `docs/TOOLCHAIN.md`
- Deploy → `scripts/deploy.sh`
- Script gotchas → `docs/SCRIPT-CONTRACTS.md`, `scripts/README.md`
- Hardware rules → `.claude/rules/legacy-mac-hardware.md`, `docs/legacy-mac-hardware.md`
- Cvars, decisions → `docs/KNOBS.md`, `docs/adr/README.md`
- Smoke → `scripts/smoke-dmg.sh`
- Bench → `scripts/bench.sh`
- Tests → `docs/TESTS.md`
- Release → `docs/RELEASE.md`
- History → `BUGFIXES.md`, `MISTAKES.md`, `docs/archive/`
- VM → `docs/qemu-loop.md`
