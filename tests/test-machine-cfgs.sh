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
# Public repo: no fleet host name or LAN address anywhere in the tracked tree
# (paths or contents). Machines are named by hardware role (g4-mini-tiger,
# g5-imac, ...); the real alias lives in old-mac-build-host's private fleet
# tables. The old names are already public in history, so listing them leaks
# nothing new. Needs GNU grep -P.
fleet_re='(?<![A-Za-z])(mini-g4|g4-mini(?!-tiger)|imac-g5|quicksilver|(?<!g4-)sawtooth|yosemite(-tiger)?|mini-sl|mini-intel2?|(?<!intel-)imac-2019|g5-(desktop|panther|tiger)|(?<!g5-)quad-(tiger|leopard)|qemu-tiger3d|lion-build[12]|snow-build1|sequoia-build|macs-Computer|Hayleys-[A-Za-z-]*Air)(?![A-Za-z])|\b(10\.188|192\.168)\.[0-9]+\.[0-9]+\b|[A-Za-z0-9-]+\.lan\b'
if ! grep -qP "$fleet_re" <<<$'ssh mini-g4\n192.168.1.5\nbox.lan' \
   || grep -qP "$fleet_re" <<<'g4-mini-tiger g4-sawtooth-tower g3-bw-panther g5-tower-tiger intel-imac-2019 g5-quad-tiger Yosemite'; then
	# shellcheck disable=SC2034  # used below; newer shellcheck misses it
	FLEET_SELF_BAD=1
fi
FLEET_EXCL='^tests/test-machine-cfgs\.sh$'
fleet_hits=$( { git ls-files | grep -P "$fleet_re"
	git ls-files -z | grep -zvE "$FLEET_EXCL" | xargs -0 grep -IlP "$fleet_re" 2>/dev/null; } | sort -u | head -20 ) || true
if [ -n "${FLEET_SELF_BAD:-}" ]; then bad "fleet-name detector self-test failed"
elif [ -n "$fleet_hits" ]; then bad "fleet host names or LAN addresses in the tracked tree: $(echo $fleet_hits)"
else ok "no fleet host name or LAN address in the tracked tree"; fi


exit "$fail"
