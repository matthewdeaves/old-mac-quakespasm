---
description: Run a QuakeSpasm timedemo benchmark on one or more bench machines
argument-hint: [alias] [demo1|demo2|demo3] [1024x768|640x480]
---

Run a QuakeSpasm timedemo benchmark via the project's bench scripts.

Arguments: $ARGUMENTS

Hosts are fleet aliases: `scripts/shared.sh fleet-hosts.sh --cap bench` lists them.

Behavior:
- 1 arg (an alias) → `scripts/parallel-bench.sh $ARGUMENTS`: demo1/2/3 ×
  1024x768/640x480 × 3 runs. Wall time scales with CPU class: ~1 min on
  Intel, ~3 min on a G4, ~25 min on a G3.
- 3 args (`<alias> <demo> <res>`) → single bench via `scripts/bench.sh $ARGUMENTS`.
- No args → `scripts/parallel-bench.sh $(scripts/shared.sh fleet-hosts.sh --cap bench)`
  (one alias per dual-boot machine: drop the extra aliases first).

Run the appropriate script with `Bash`. Don't try to rebuild manually with
inline ssh+make, the scripts already handle build, deploy, and bench.

Append rows go to `benchmarks/results.csv`. Raw `qconsole.log`s land in
`benchmarks/raw/` keyed by `<commit>_<machine>_<demo>_<res>_run<N>.log`.

After completion, summarize what was added to the CSV and flag any rows
where median fps changed >3% from the previous baseline at the same
(machine, demo, res) cell, that's our "is this a real win?" threshold.
