#!/bin/bash
# The arm64 lease path with no Apple Silicon: stage a bundle, check it is self-contained and
# stamped like build-fat.sh stamps, then run arm64-lease.sh against a fake ssh/rsync that
# execute locally with a fake run.sh (no VM, no network). Staging needs the build-host
# checkout (OLDMAC_BUILDHOST_REPO); without it only the lease half runs.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

if [ -n "${OLDMAC_BUILDHOST_REPO:-}" ]; then
	"$here/scripts/arm64-bundle.sh" "$tmp/bundle" v0-test >/dev/null
	[ -f "$tmp/bundle/src/MacOSX/codecs/lib/libSDL2.dylib" ] && ok "bundle carries the vendored SDL2" || bad "no vendored SDL2 in the bundle"
	[ -f "$tmp/bundle/src/Quake/Makefile.darwin" ] && ok "bundle carries the engine source" || bad "no engine source in the bundle"
	[ ! -d "$tmp/bundle/src/Windows" ] && [ ! -d "$tmp/bundle/src/.git" ] && ok "bundle leaves out Windows and .git" || bad "bundle carries Windows or .git"
	[ "$(cat "$tmp/bundle/VERSION")" = v0-test ] && ok "version recorded" || bad "version not recorded"
	[ "$(wc -c < "$tmp/bundle/STAMP")" -eq 65 ] && ok "stamp is a sha256" || bad "stamp is not a sha256"
else
	echo "skip bundle staging (no OLDMAC_BUILDHOST_REPO)"
	mkdir -p "$tmp/bundle/src"
	printf 'abc\n' > "$tmp/bundle/STAMP"; echo v0-test > "$tmp/bundle/VERSION"
fi

# A run.sh that stands in for the VM build and honours the out/ contract.
cat > "$tmp/bundle/run.sh" <<'RUN'
#!/bin/sh
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$here/out"
printf 'slice\n' > "$here/out/quakespasm-arm64"
cp "$here/STAMP" "$here/out/SOURCE-STAMP"
( cd "$here/out" && sha256sum quakespasm-arm64 > SHA256 )
RUN
chmod +x "$tmp/bundle/run.sh"

# fake ssh: drop options, run the remote command locally. fake rsync: drop -e <cmd> and host: prefixes.
mkdir "$tmp/bin"
cat > "$tmp/bin/ssh" <<'SSH'
#!/bin/bash
while [ $# -gt 0 ]; do case "$1" in -o|-p) shift 2 ;; -*) shift ;; *) break ;; esac; done
shift
exec bash -c "$*"
SSH
cat > "$tmp/bin/rsync" <<'RS'
#!/bin/bash
args=()
while [ $# -gt 0 ]; do case "$1" in -e) shift 2 ;; *) args+=("${1#*:}"); shift ;; esac; done
args[0]=-a
exec /usr/bin/rsync "${args[@]}"
RS
cat > "$tmp/bin/shasum" <<'SH'
#!/bin/sh
shift 2
exec sha256sum "$@"
SH
chmod +x "$tmp/bin/"*

PATH="$tmp/bin:$PATH" ARM64_VM=fake@vm ARM64_VM_PORT=1 "$here/scripts/arm64-lease.sh" "$tmp/bundle" "$tmp/result" > "$tmp/lease.out" 2>&1 \
	&& ok "lease run copies the slice back" || { bad "lease run failed"; cat "$tmp/lease.out"; }
[ -f "$tmp/result/quakespasm-arm64" ] && [ "$(cat "$tmp/result/SOURCE-STAMP")" = "$(cat "$tmp/bundle/STAMP")" ] && ok "result carries the bundle's stamp" || bad "result or stamp missing"
left=0; for f in /tmp/qs-arm64.*; do [ -e "$f" ] && left=1; done
[ "$left" = 1 ] && bad "VM work dir not wiped" || ok "VM work dir wiped"

# a stamp that differs from the bundle's must fail the lease
printf 'wrong\n' > "$tmp/stamp-bad"
sed -i 's|cp "\$here/STAMP"|cp '"$tmp"'/stamp-bad|' "$tmp/bundle/run.sh"
if PATH="$tmp/bin:$PATH" ARM64_VM=fake@vm "$here/scripts/arm64-lease.sh" "$tmp/bundle" "$tmp/result2" >/dev/null 2>&1; then bad "stamp mismatch accepted"; else ok "stamp mismatch refused"; fi
exit "$fail"
