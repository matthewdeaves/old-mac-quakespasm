#!/usr/bin/env bash
# Every per-machine overlay the engine or a script can select must exist in
# scripts/bundle, and every shipped overlay must be reachable and carry the
# bench-quit path: bench.sh ends a timedemo by TERM only, so no selected cfg
# may contain quit/exit or a timedemo-exit cvar that changes how it ends.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
bundle="$here/scripts/bundle"
fail=0
bad () { echo "FAIL $1"; fail=1; }
ok () { echo "ok   $1"; }

used=$( { grep -ohE '"autoexec-[a-z0-9-]+"' "$here/Quake/host.c" "$here/MacOSX/AppController.m"; } | tr -d '"' | sort -u )
[ -n "$used" ] || bad "no autoexec names found in host.c / AppController.m"
for n in $used; do
	[ -f "$bundle/$n.cfg" ] && ok "$n.cfg exists" || bad "$n referenced by the engine but $n.cfg is missing"
done

# host.c and AppController.m must agree on the hw.model table.
pairs () { grep -oE '"[A-Za-z]+[0-9]+,[0-9]+" *, *"autoexec-[a-z0-9-]+"' "$1" | tr -d ' "' | sort -u; }
[ "$(pairs "$here/Quake/host.c")" = "$(pairs "$here/MacOSX/AppController.m")" ] && ok "host.c and AppController.m maps agree" || bad "host.c and AppController.m model maps differ"

# host-class.sh: its fallback cfg name must exist, and each model resolves to one.
fb=$(sed -n 's/.*MACHINE_CFG=\([a-z0-9-]*\)$/\1/p' "$here/scripts/host-class.sh" | tail -1)
[ -f "$bundle/autoexec-$fb.cfg" ] && ok "host-class fallback autoexec-$fb.cfg exists" || bad "host-class fallback '$fb' has no cfg"
grep -q "\"autoexec-$fb\"" "$here/Quake/host.c" || bad "host-class fallback $fb is not the cfg host.c execs for the GL-renderer match"

# Every cfg: no quit/exit command lines (bench relies on TERM; a stray quit ends the run).
for f in "$bundle"/autoexec-*.cfg; do
	if sed -e 's,//.*,,' "$f" | grep -qiE '^[[:space:]]*(quit|exit|timedemo)\b'; then bad "$(basename "$f") has a quit/exit/timedemo line"; fi
done

# No leftover pre-rename alias names anywhere in code or scripts.
if grep -rnE 'autoexec-(mini-sl|mini-intel|mini-g4|imac-g[45]|imac-2019|yosemite|sawtooth|quicksilver)' "$here/Quake" "$here/MacOSX" "$here/scripts" "$here/tests" --include='*.c' --include='*.m' --include='*.sh' --include='*.cfg' | grep -v 'test-machine-cfgs.sh'; then bad "old alias cfg name still referenced"; fi

exit "$fail"
