#!/usr/bin/env bash
#
# profile-pass.sh — capture per-function hot lists across the bench matrix.
#
# Two profilers per target class:
#   - G3 (yosemite): gprof via -pg-instrumented binary. Runs Quake with
#     `+timedemo demo3 +quit` so the program exits cleanly and libgmon
#     writes gmon.out next to the binary. Then gprof on Ubuntu (the
#     cross-build host has the symbols, but we run gprof here for
#     portability — gmon.out is architecture-agnostic in format and the
#     binary carries the symbol table).
#   - G4 trio (sawtooth/quicksilver/mini-g4): Apple `sample(1)` —
#     statistical stack sampler, no recompilation needed. Attaches to a
#     running PID for N seconds, prints stack-aggregation report.
#
# Output:
#   benchmarks/profile/<commit>/<host>_<demo>_<res>.gprof   (G3)
#   benchmarks/profile/<commit>/<host>_<demo>_<res>.sample  (G4 trio)
#   benchmarks/profile/<commit>/SUMMARY.md                  (top-30 cross-machine)
#
# Pre-requisites:
#   - For G3: build/quakespasm-g3 must be `BUILD_PG=1` instrumented.
#     Build with: `BUILD_PG=1 scripts/build.sh g3` then deploy to yosemite.
#   - For G4 trio: standard build/quakespasm-g4 deployed already.
#   - Ubuntu workstation must have gprof (binutils package) for G3 post-process.
#
# Usage:
#   scripts/profile-pass.sh [--demo demoN] [--res WxH] [--sample-secs N]
#                           [--no-yosemite] [--no-sawtooth] [--no-quicksilver]
#                           [--no-mini-g4]
#   Defaults: demo3 1024x768, sample 30 seconds.
#
# Why demo3: dlight-heavy demo where the renderer hot loops are exercised.
# Different demos surface different hot lists (demo1 = brush-heavy,
# demo2 = water-heavy, demo3 = dlight-heavy + alias-heavy); rerun for
# multiple demos to triangulate.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# This script launches the engine on up to four machines in one run, so it
# cannot claim one host up front the way bench.sh and screenshot.sh do. Each
# engine-launching ssh is wrapped in its own claim instead, via the picker's
# `--run HOST tag -- cmd` form. See scripts/pick-bench-host.sh and issue #18.
#
# KNOWN GAP, stated rather than papered over: the yosemite -pg probe below is a
# read-only `nm` and runs unclaimed, so between the probe and the claimed run
# another repo can take the box. The probe cannot disturb anyone -- it reads a
# file -- and the run itself is now serialised, which is the harm that mattered.
# Closing the gap properly means one claim around the whole per-machine section,
# which is a restructure of this script rather than a lock fix.
_PICK="$REPO_ROOT/scripts/shared.sh"
_claim () {  # _claim <host> -- run the rest under a claim on <host>
  local h="$1"; shift
  if [ "${BENCH_NO_LOCK:-0}" != 1 ] && [ "${RETRO_BENCH_LOCK:-}" != "$h" ] && [ -x "$_PICK" ]; then
    # Export the guard for the duration: anything the claimed command spawns
    # must see that this machine is already held and skip re-claiming it.
    # try_acquire is a bare mkdir (pick-bench-host.sh:246) so a second claim
    # fails even from the owner, and cmd_run releases unconditionally (:306) so
    # a nested one would free the box mid-run.
    RETRO_BENCH_LOCK="$h" "$_PICK" pick-bench-host.sh --run "$h" "profile" -- "$@"
  else
    "$@"
  fi
}

# build-host#147: the engine starts through the shared launch guard (refuses if
# any game runs on the host, guest watchdog, TERM-only stop; ADR 0009), not an
# ad-hoc `&` in an ssh string. Both helpers run inside a claim (_claim).
_profile_launch () {  # _profile_launch <host> <cmd-tail>; sets PGID or returns 3
  local h="$1"; shift
  PGID="$("$_PICK" launch-game.sh "$h" quakespasm --max-secs 900 -- \
    sh -c "cd /Applications/QuakeSpasm && exec ./Quakespasm.app/Contents/MacOS/quakespasm -nolauncher -basedir . -nosound -condebug -fullscreen -width $W -height $H -noarchautoexec +vid_wait 0 $*" \
    | awk '/^PID/ {print $2}')" || true
  [ -n "$PGID" ] || { echo "[profile-pass] $h: launch refused or failed" >&2; return 3; }
}

_profile_yosemite () {
  # +quit so libgmon writes gmon.out on a clean exit; capped in case the
  # timedemo hangs (then gmon.out is sacrificed, the demo didn't run anyway).
  ssh yosemite "cd /Applications/QuakeSpasm && rm -f gmon.out && { [ -f qconsole.log ] && mv -f qconsole.log qconsole.prev.log; true; }"
  _profile_launch yosemite "+timedemo $DEMO +quit" || return 3
  ssh yosemite "i=0; while [ \$i -lt 360 ] && kill -0 $PGID 2>/dev/null; do sleep 1; i=\$((i+1)); done" || true
  if ssh yosemite "kill -0 $PGID" 2>/dev/null; then
    echo "[profile-pass] yosemite timedemo did not exit cleanly; stopping"
  fi
  "$_PICK" launch-game.sh --stop yosemite "$PGID" >&2 || echo "[profile-pass] yosemite pid $PGID survived TERM; quit it by hand" >&2
  ssh yosemite "cd /Applications/QuakeSpasm && ls -la gmon.out qconsole.log 2>/dev/null | head -3"
}

_profile_sample () {
  # Long timedemo, then `sample` against the engine pid for SAMPLE_SECS.
  ssh "$HOST" "cd /Applications/QuakeSpasm && { [ -f qconsole.log ] && mv -f qconsole.log qconsole.prev.log; true; }"
  _profile_launch "$HOST" "+timedemo $DEMO" || return 3
  # Give SDL+OpenGL ~3s to come up before sample attaches; otherwise sample's
  # first samples land in window-creation code, not the perf loop we want.
  ssh "$HOST" "sleep 3
    if kill -0 $PGID 2>/dev/null; then
      sample $PGID $SAMPLE_SECS -file /tmp/sample.out > /dev/null 2>&1 || true
    else
      echo '[profile-pass] $HOST quakespasm exited before sample could attach'
      ls -la /tmp/sample.out 2>/dev/null || true
    fi"
  "$_PICK" launch-game.sh --stop "$HOST" "$PGID" >&2 || echo "[profile-pass] $HOST pid $PGID survived TERM; quit it by hand" >&2
  ssh "$HOST" "cd /Applications/QuakeSpasm && ls -la /tmp/sample.out qconsole.log 2>/dev/null | head -3"
}
# _claim runs its command under the picker in a child process, so the helpers
# and the variables they read have to be exported.
export -f _profile_launch _profile_yosemite _profile_sample
export W H DEMO SAMPLE_SECS _PICK

DEMO=demo3
RES=1024x768
SAMPLE_SECS=30
SKIP_YOSEMITE=0
SKIP_SAWTOOTH=0
SKIP_QUICKSILVER=0
SKIP_MINI_G4=0

while [ $# -gt 0 ]; do
  case "$1" in
    --demo)         DEMO="$2"; shift 2 ;;
    --res)          RES="$2";  shift 2 ;;
    --sample-secs)  SAMPLE_SECS="$2"; shift 2 ;;
    --no-yosemite)    SKIP_YOSEMITE=1; shift ;;
    --no-sawtooth)    SKIP_SAWTOOTH=1; shift ;;
    --no-quicksilver) SKIP_QUICKSILVER=1; shift ;;
    --no-mini-g4)     SKIP_MINI_G4=1; shift ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

W="${RES%x*}"
H="${RES#*x}"
COMMIT=$(git -C "$REPO_ROOT" rev-parse --short HEAD)
OUT_DIR="$REPO_ROOT/benchmarks/profile/$COMMIT"
mkdir -p "$OUT_DIR"

echo "[profile-pass] commit $COMMIT, demo=$DEMO, res=${W}x${H}"
echo "[profile-pass] output → $OUT_DIR/"

# ---------------------------------------------------------------------------
# G3 yosemite: gprof via -pg instrumented binary
# ---------------------------------------------------------------------------
if [ "$SKIP_YOSEMITE" = "0" ]; then
  echo ""
  echo "[profile-pass] === G3 yosemite gprof capture ==="

  # Sanity check: the binary on yosemite must be -pg instrumented. The
  # `nm` symbol __mcount appears in any -pg binary (libgmon hook).
  if ! ssh yosemite "nm /Applications/QuakeSpasm/Quakespasm.app/Contents/MacOS/quakespasm 2>/dev/null | grep -q __mcount\\\$"; then
    echo "[profile-pass] WARN: yosemite binary not -pg instrumented."
    echo "[profile-pass]       Build with: BUILD_PG=1 scripts/build.sh g3"
    echo "[profile-pass]       Deploy:     scripts/deploy.sh yosemite"
    echo "[profile-pass]       Skipping G3 gprof capture."
  else
    echo "[profile-pass] yosemite binary is -pg instrumented (good)"

    # Run with +quit so libgmon writes gmon.out on clean exit.
    # Don't kill the process; let timedemo+quit drive it. Use a
    # timeout in case timedemo hangs (paranoia).
    _claim yosemite bash -c _profile_yosemite

    # Fetch gmon.out + the timedemo line for cross-check.
    scp -q "yosemite:/Applications/QuakeSpasm/gmon.out" "$OUT_DIR/yosemite_${DEMO}_${RES}.gmon" || {
      echo "[profile-pass] FAIL: gmon.out missing on yosemite (timedemo may have hung)"
    }
    scp -q "yosemite:/Applications/QuakeSpasm/qconsole.log" "$OUT_DIR/yosemite_${DEMO}_${RES}.qconsole" || true

    # Run gprof on Ubuntu against the local binary copy.
    if [ -f "$OUT_DIR/yosemite_${DEMO}_${RES}.gmon" ]; then
      if ! command -v gprof >/dev/null 2>&1; then
        echo "[profile-pass] WARN: gprof not installed on Ubuntu workstation"
        echo "[profile-pass]       sudo apt install binutils"
      else
        # We need the SAME binary that wrote gmon.out for symbol resolution.
        # build/quakespasm-g3 is the local copy.
        gprof -b -p -l "$REPO_ROOT/build/quakespasm-g3" \
          "$OUT_DIR/yosemite_${DEMO}_${RES}.gmon" \
          > "$OUT_DIR/yosemite_${DEMO}_${RES}.gprof" 2>&1 || {
          echo "[profile-pass] WARN: gprof failed (likely PPC vs x86 mismatch — gprof"
          echo "[profile-pass]       on Ubuntu can't always parse Mach-O PPC symbols)."
          echo "[profile-pass]       Falling back: gmon.out captured, parse on a PPC host."
        }
        if [ -s "$OUT_DIR/yosemite_${DEMO}_${RES}.gprof" ]; then
          echo "[profile-pass] yosemite gprof report → $OUT_DIR/yosemite_${DEMO}_${RES}.gprof"
          head -50 "$OUT_DIR/yosemite_${DEMO}_${RES}.gprof"
        fi
      fi
    fi
  fi
fi

# ---------------------------------------------------------------------------
# G4 trio: Apple sample(1) statistical profiler
# ---------------------------------------------------------------------------
for HOST in sawtooth quicksilver mini-g4; do
  case "$HOST" in
    sawtooth)    [ "$SKIP_SAWTOOTH" = "1" ] && continue ;;
    quicksilver) [ "$SKIP_QUICKSILVER" = "1" ] && continue ;;
    mini-g4)     [ "$SKIP_MINI_G4" = "1" ] && continue ;;
  esac

  echo ""
  echo "[profile-pass] === G4 $HOST sample($SAMPLE_SECS s) capture ==="

  # Start quakespasm with a long timedemo, then run `sample` against the PID
  # for SAMPLE_SECS seconds. Kill quakespasm cleanly after sample finishes.
  export HOST
  _claim "$HOST" bash -c _profile_sample

  scp -q "$HOST:/tmp/sample.out" "$OUT_DIR/${HOST}_${DEMO}_${RES}.sample" || {
    echo "[profile-pass] FAIL: sample.out missing on $HOST"
    continue
  }
  scp -q "$HOST:/Applications/QuakeSpasm/qconsole.log" "$OUT_DIR/${HOST}_${DEMO}_${RES}.qconsole" || true

  # Sample's output format: a header, then for each thread a tree of
  # call-stacks with sample counts. The "Total number in stack" line
  # near the start tells us total samples.
  echo "[profile-pass] $HOST sample report → $OUT_DIR/${HOST}_${DEMO}_${RES}.sample"
  awk '/Sort by top of stack|^[[:space:]]*[0-9]+ [A-Za-z_]/ { print }' \
    "$OUT_DIR/${HOST}_${DEMO}_${RES}.sample" | head -40 || true
done

echo ""
echo "[profile-pass] all captures landed in $OUT_DIR/"
echo "[profile-pass] next: hand-curate SUMMARY.md cross-referencing top hot functions"
