#!/usr/bin/env bash
# Run the bench matrix (demo x res x runs) on the bench machines concurrently:
# wall time is the slowest leg, not the sum.
#
# usage: scripts/parallel-bench.sh [--reset] [--quick] <alias> [<alias> ...]
#   <alias>:    the bench hosts to run (scripts/shared.sh fleet-hosts.sh --cap bench).
#               Name one alias per machine: a dual-boot Mac's second alias is a
#               different OS on the same box, and the host lock refuses it while
#               the other is booted.
#   --reset:    starts fresh epoch — wipes results.csv + raw/ first, but backs
#               up results.csv to results.csv.bak.<ts> if non-empty.
#               Use only when starting a brand new optimization round.
#   --quick:    demo1 only × both res × 3 runs.
#
# env overrides: DEMOS="demo1 demo2 demo3"  RESES="1024x768 640x480"  RUNS=3
# (--quick sets DEMOS=demo1 unless DEMOS is given).
#
# pre: bundles deployed to every target you're benching (scripts/deploy.sh
#      <machine> for each). All three G4 machines share build/quakespasm-g4.
#
# Hash stability: HEAD is resolved once at script start and exported as $COMMIT
# so every cell tags consistently in results.csv, even if a side commit lands
# while the bench is running.
#
# Safety:
#   - CSV header init in bench.sh is atomic (bash noclobber); pre-creating the
#     CSV here is belt-and-suspenders.
#   - CSV row appends (>>) are atomic on Linux/macOS for writes < PIPE_BUF (4 KB);
#     our rows are ~80 B so rows from machines won't interleave.
#   - Raw log filenames include the machine name, so legs never collide.
#   - SSH connections to the hosts are independent.

set -euo pipefail
SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"

RESET=0
QUICK=0
ACTIVE_LEGS=()
for arg in "$@"; do
  case "$arg" in
    --reset)            RESET=1 ;;
    --quick)            QUICK=1 ;;
    -h|--help)          sed -n '2,25p' "$0"; exit 0 ;;
    -*) echo "unknown arg: $arg" >&2; exit 2 ;;
    *) ACTIVE_LEGS+=("$arg") ;;
  esac
done
if [ "$QUICK" -eq 1 ]; then DEMOS="${DEMOS:-demo1}"; else DEMOS="${DEMOS:-demo1 demo2 demo3}"; fi
RESES="${RESES:-1024x768 640x480}"
RUNS="${RUNS:-3}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CSV="$REPO_ROOT/benchmarks/results.csv"
RAW="$REPO_ROOT/benchmarks/raw"

# Pin the commit hash for the whole grid. bench.sh honors $COMMIT if exported,
# else falls back to its own `git rev-parse`. Exporting here means side commits
# during the bench can't drift the tags.
COMMIT=$(git -C "$REPO_ROOT" rev-parse --short HEAD)
export COMMIT
echo "[parallel-bench] tagging all rows with commit $COMMIT"

if [ "$RESET" -eq 1 ]; then
  if [ -s "$CSV" ] && [ "$(wc -l < "$CSV")" -gt 1 ]; then
    BACKUP="$CSV.bak.$(date -u +%Y%m%dT%H%M%SZ)"
    cp "$CSV" "$BACKUP"
    echo "[parallel-bench] --reset: backed up existing results.csv → $BACKUP"
  fi
  rm -rf "$RAW"
  mkdir -p "$RAW"
  echo "timestamp,commit,machine,demo,res,run1_fps,run2_fps,run3_fps,median_fps,extra_cvars,rendered_res" > "$CSV"
  echo "[parallel-bench] --reset: wiped raw/ and results.csv (fresh epoch)"
else
  mkdir -p "$RAW"
  ( set -C; echo "timestamp,commit,machine,demo,res,run1_fps,run2_fps,run3_fps,median_fps,extra_cvars,rendered_res" > "$CSV" ) 2>/dev/null || true
  EXISTING_ROWS=$(($(wc -l < "$CSV") - 1))
  echo "[parallel-bench] appending to rolling results.csv ($EXISTING_ROWS existing rows)"
fi

if [ "${#ACTIVE_LEGS[@]}" -eq 0 ]; then
  echo "[parallel-bench] name the hosts to bench (scripts/shared.sh fleet-hosts.sh --cap bench)" >&2
  exit 2
fi

# Pre-flight: kill any stale quakespasm on every active machine.
# Each leg's machine name == its SSH alias after the rename round.
#
# Through the picker, one claim per leg. This kill used to run bare, before the
# legs below claim anything, so it killed the engine on machines this run did
# not hold -- truncating another repo's timedemo mid-flight, silently, with no
# error on either side. A shortened run does not look like a failure; it looks
# like a slow machine. See issue #18.
#
# Claiming here also means a leg whose machine is genuinely busy is skipped by
# the picker rather than cleared out from under its owner.
#
# RETRO_BENCH_LOCK guard, and it is load-bearing rather than decoration.
# pick-bench-host.sh:246 ends try_acquire with a bare `mkdir "$L" || exit 1`, so
# acquiring is NOT reentrant: it fails even when the caller already holds the
# lock. And cmd_run at :306 releases UNCONDITIONALLY when its command finishes,
# so a nested --run would hand the machine away while the outer work is still
# running. Both checked in this repo's copy of the picker. So a script that is a
# STEP INSIDE already-claimed work must not re-claim, and the guard is what
# tells the two cases apart.
echo "[parallel-bench] pre-flight: clearing stale quakespasm processes (TERM-grace-KILL — Rage 128 LUT fix)"
_PICK="$REPO_ROOT/scripts/shared.sh"
for LEG in "${ACTIVE_LEGS[@]}"; do
  if [ "${RETRO_BENCH_LOCK:-}" != "$LEG" ] && [ "${BENCH_NO_LOCK:-0}" != 1 ] && [ -x "$_PICK" ]; then
    "$_PICK" pick-bench-host.sh --run "$LEG" "preflight" -- \
      ssh $SSH_OPTS "$LEG" 'if killall -TERM quakespasm 2>/dev/null; then sleep 2; fi
        killall -KILL quakespasm 2>/dev/null || true' &
  else
    ssh $SSH_OPTS "$LEG" 'if killall -TERM quakespasm 2>/dev/null; then sleep 2; fi
      killall -KILL quakespasm 2>/dev/null || true' &
  fi
done
wait

mkdir -p /tmp/parallel-bench-logs
declare -A LEG_LOG LEG_PID LEG_RC
for LEG in "${ACTIVE_LEGS[@]}"; do
  LEG_LOG[$LEG]="/tmp/parallel-bench-logs/${LEG}.log"
done

echo "[parallel-bench] start: $(date)"
echo "[parallel-bench] active legs: ${ACTIVE_LEGS[*]}"
for LEG in "${ACTIVE_LEGS[@]}"; do
  printf "[parallel-bench] %-12s log: %s\n" "$LEG" "${LEG_LOG[$LEG]}"
done

# One leg = the whole demo x res matrix on one machine; bench.sh writes its rows
# directly to the shared CSV (atomic small appends — see header comment).
sweep () {
  local m=$1 r d
  for r in $RESES; do
    for d in $DEMOS; do
      "$REPO_ROOT/scripts/bench.sh" "$m" "$d" "$r" "$RUNS"
    done
  done
}
for LEG in "${ACTIVE_LEGS[@]}"; do
  sweep "$LEG" > "${LEG_LOG[$LEG]}" 2>&1 &
  LEG_PID[$LEG]=$!
  printf "[parallel-bench] %-12s pid=%s\n" "$LEG" "${LEG_PID[$LEG]}"
done

# Wait for all legs regardless of failure — we want the partial CSV either way.
for LEG in "${ACTIVE_LEGS[@]}"; do
  RC=0
  wait "${LEG_PID[$LEG]}" || RC=$?
  LEG_RC[$LEG]=$RC
done

EXIT_LINE="[parallel-bench]"
for LEG in "${ACTIVE_LEGS[@]}"; do
  if [[ -n "${LEG_PID[$LEG]:-}" ]]; then
    EXIT_LINE+=" $LEG=${LEG_RC[$LEG]}"
  fi
done
echo "$EXIT_LINE"
echo "[parallel-bench] done: $(date)"
echo
echo "=== rows for $COMMIT ==="
{ head -1 "$CSV"; grep ",$COMMIT," "$CSV" || true; } | column -t -s,

# Non-zero if any benched machine failed; preserves CSV and raw logs.
ANY_FAIL=0
for LEG in "${ACTIVE_LEGS[@]}"; do
  [ "${LEG_RC[$LEG]}" -ne 0 ] && ANY_FAIL=1
done
if [ "$ANY_FAIL" -ne 0 ]; then
  echo "[parallel-bench] FAIL: at least one leg returned non-zero" >&2
  for LEG in "${ACTIVE_LEGS[@]}"; do
    if [ "${LEG_RC[$LEG]}" -ne 0 ]; then
      echo "[parallel-bench]       $LEG (rc=${LEG_RC[$LEG]}): ${LEG_LOG[$LEG]}" >&2
    fi
  done
  echo "[parallel-bench]       also see benchmarks/raw/ for per-cell qconsole logs" >&2
  exit 1
fi
