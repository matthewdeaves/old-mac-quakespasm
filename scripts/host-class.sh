# shellcheck shell=bash
# Sourced by deploy.sh, bench.sh, screenshot.sh: classify a fleet host by asking
# it, so no script keeps a per-machine table.
#   host_probe <ssh-alias>   sets HOST_MODEL ARCH_CFG MACHINE_CFG TIMEOUT COOLDOWN RSYNC_EXTRA
# ARCH_CFG is the per-arch autoexec (ppc750 ppc7400 ppc970 x86_64). MACHINE_CFG is
# the per-machine overlay Quake/host.c's qs_machine_map picks for the hw.model
# (empty when none: the per-arch baseline then runs alone). BENCH_TIMEOUT
# overrides TIMEOUT (seconds a timedemo may take, scaled by CPU class).

# shellcheck disable=SC2034 # outputs, read by the scripts that source this file
host_probe() {
	local h="$1" out sub proc root
	root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
	out=$(ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 "$h" \
		'echo "$(sysctl -n hw.model) $(sysctl -n hw.cpusubtype 2>/dev/null || echo 0) $(uname -p)"; rsync --version 2>/dev/null | head -1') ||
		{ echo "host-class: cannot probe $h" >&2; return 1; }
	read -r HOST_MODEL sub proc <<EOT
$(echo "$out" | sed -n 1p)
EOT
	RSYNC_EXTRA=""
	# Panther ships rsync 2.5.x, which needs the protocol downgrade.
	case "$(echo "$out" | sed -n 2p)" in *"version 2.5"*) RSYNC_EXTRA="--protocol=29" ;; esac
	case "$proc:$sub" in
		powerpc:9)        ARCH_CFG=ppc750;  TIMEOUT=240; COOLDOWN=5 ;;
		powerpc:10|powerpc:11) ARCH_CFG=ppc7400; TIMEOUT=180; COOLDOWN=3 ;;  # the class max: a 500 MHz PowerMac3,1 needs 180 s
		powerpc:100)      ARCH_CFG=ppc970;  TIMEOUT=110; COOLDOWN=3 ;;
		i386:*|x86_64:*)  ARCH_CFG=x86_64;  TIMEOUT=60;  COOLDOWN=1 ;;
		*) echo "host-class: $h: unknown CPU '$proc' subtype '$sub'" >&2; return 1 ;;
	esac
	TIMEOUT="${BENCH_TIMEOUT:-$TIMEOUT}"
	# awk, not a grep pipeline: no match must leave MACHINE_CFG empty, not fail
	# the caller under pipefail (a model with no overlay, e.g. Macmini3,1).
	MACHINE_CFG=$(awk -v m="\"$HOST_MODEL\"," 'index($0, m) && match($0, /autoexec-[a-z0-9-]+/) { print substr($0, RSTART + 9, RLENGTH - 9); exit }' "$root/Quake/host.c")
	# host.c matches this model by GL renderer, not hw.model.
	[ -n "$MACHINE_CFG" ] || [ "$HOST_MODEL" != Macmini3,1 ] || MACHINE_CFG=geforce9400
}
