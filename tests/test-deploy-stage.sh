#!/usr/bin/env bash
# host-class.sh, stage-app.sh and deploy.sh's md5 gate, with fake ssh, scp,
# rsync, PlistBuddy and codesign in a sandbox PATH. No hardware, no network.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
fail=0
ok () { echo "ok   $1"; }
bad () { echo "FAIL $1"; fail=1; }

bin="$tmp/bin"; mkdir -p "$bin"
cat > "$bin/ssh" <<'FAKE'
#!/bin/sh
# last argument is the remote command
for a; do cmd="$a"; done
case "$cmd" in
	*"sysctl -n hw.model"*) cat "$FAKE_PROBE" ;;
	*"md5 -q"*|*md5sum*) cat "$FAKE_MD5S" ;;
esac
exit 0
FAKE
for t in scp rsync; do printf '#!/bin/sh\nexit 0\n' > "$bin/$t"; done
cat > "$bin/PlistBuddy" <<'FAKE'
#!/bin/sh
case "$*" in *Print*) echo "$FAKE_VER" ;; esac
exit 0
FAKE
chmod +x "$bin"/*
export PATH="$bin:$PATH" PLISTBUDDY="$bin/PlistBuddy"

# ---- host_probe ----
probe () {  # name "<model> <sub> <proc>" "<rsync line>" "<want vars>"
	printf '%s\n%s\n' "$2" "$3" > "$tmp/probe"
	got=$(FAKE_PROBE="$tmp/probe" bash -c '. "$1/scripts/host-class.sh"; host_probe h && echo "$ARCH_CFG $MACHINE_CFG $TIMEOUT $COOLDOWN [$RSYNC_EXTRA]"' _ "$here" 2>&1) || got="exit $?: $got"
	if [ "$got" = "$4" ]; then ok "$1"; else bad "$1: got '$got', want '$4'"; fi
}
probe "G3 on Panther gets protocol 29" "PowerMac1,1 9 powerpc" "rsync  version 2.5.7  protocol version 29" "ppc750 yosemite 240 5 [--protocol=29]"
probe "G4 on Tiger" "PowerMac3,1 10 powerpc" "rsync  version 2.6.9  protocol version 29" "ppc7400 sawtooth 180 3 []"
probe "G5 with no overlay" "PowerMac11,2 100 powerpc" "rsync  version 2.6.9" "ppc970  110 3 []"
probe "Intel Lion mini" "Macmini2,1 0 i386" "rsync  version 2.6.9" "x86_64 mini-intel 60 1 []"
probe "Snow Leopard mini by model" "Macmini3,1 0 i386" "rsync  version 2.6.9" "x86_64 mini-sl 60 1 []"
probe "unknown CPU is refused" "Foo1,1 7 sparc" "" "exit 1: host-class: h: unknown CPU 'sparc' subtype '7'"
printf 'PowerMac1,1 9 powerpc\n\n' > "$tmp/probe"
got=$(BENCH_TIMEOUT=7 FAKE_PROBE="$tmp/probe" bash -c '. "$1/scripts/host-class.sh"; host_probe h; echo "$TIMEOUT"' _ "$here")
[ "$got" = 7 ] && ok "BENCH_TIMEOUT overrides" || bad "BENCH_TIMEOUT: got '$got'"

# ---- sandbox repo for stage_app / deploy.sh ----
r="$tmp/repo"
mkdir -p "$r/scripts/bundle" "$r/MacOSX/English.lproj" "$r/MacOSX/codecs/lib" "$r/MacOSX/SDL.framework/Versions/A" "$r/Quake" "$r/build"
cp "$here/scripts/deploy.sh" "$here/scripts/stage-app.sh" "$here/scripts/host-class.sh" "$r/scripts/"
cp "$here/Quake/host.c" "$r/Quake/"
printf '#!/bin/sh\nexit 0\n' > "$r/scripts/shared.sh"; chmod +x "$r/scripts/shared.sh"
echo plist > "$r/scripts/bundle/Info.plist"
printf 'set a 1 // note; x\n\nset b 2   \n' > "$r/scripts/bundle/autoexec-ppc750.cfg"
echo icon > "$r/MacOSX/QuakeSpasm.icns"; echo l > "$r/MacOSX/English.lproj/x"
echo d > "$r/MacOSX/codecs/lib/libx.dylib"; echo s > "$r/MacOSX/SDL.framework/Versions/A/SDL"
ln -s A "$r/MacOSX/SDL.framework/Versions/Current"
echo pak > "$r/Quake/quakespasm.pak"; echo fatbinary > "$r/build/quakespasm-fat"

app="$tmp/out/Quakespasm.app"
FAKE_VER=vtest bash -c '. "$1/scripts/stage-app.sh"; stage_app "$2" "$1/build/quakespasm-fat" vtest' _ "$r" "$app" >/dev/null || bad "stage_app failed"
[ "$(cat "$app/Contents/MacOS/quakespasm")" = fatbinary ] && [ -x "$app/Contents/MacOS/quakespasm" ] && [ -f "$app/Contents/MacOS/libx.dylib" ] && [ -f "$app/Contents/Resources/QuakeSpasm.icns" ] && ok "stage_app lays out the bundle" || bad "stage_app layout"
[ -L "$app/Contents/MacOS/SDL.framework/Versions/Current" ] && ok "stage_app keeps framework symlinks" || bad "framework symlink flattened"
[ "$(cat "$app/Contents/Resources/autoexec-ppc750.cfg")" = "$(printf 'set a 1\nset b 2')" ] && ok "autoexec cfgs ship comment-stripped" || bad "autoexec strip: $(cat "$app/Contents/Resources/autoexec-ppc750.cfg")"
FAKE_VER=other bash -c '. "$1/scripts/stage-app.sh"; stage_app "$2" "$1/build/quakespasm-fat" vtest' _ "$r" "$tmp/out2/Quakespasm.app" >/dev/null 2>&1 && bad "version readback mismatch not caught" || ok "stage_app fails on version readback mismatch"

# sign_app: a codesign that validates, then one that does not
cat > "$bin/codesign" <<'FAKE'
#!/bin/sh
[ "$1" = -v ] && [ -n "${FAKE_BADSIG:-}" ] && exit 1
exit 0
FAKE
chmod +x "$bin/codesign"
bash -c '. "$1/scripts/stage-app.sh"; sign_app "$2"' _ "$r" "$app" >/dev/null 2>&1 && ok "sign_app passes a valid signature" || bad "sign_app valid"
FAKE_BADSIG=1 bash -c '. "$1/scripts/stage-app.sh"; sign_app "$2"' _ "$r" "$app" >/dev/null 2>&1 && bad "sign_app accepted a bad signature" || ok "sign_app fails an invalid signature"
rm "$bin/codesign"

# ---- deploy.sh md5 gate ----
printf 'PowerMac3,1 10 powerpc\nrsync  version 2.6.9\n' > "$tmp/probe"
want_bin=$(md5sum "$r/build/quakespasm-fat" | awk '{print $1}'); want_icn=$(md5sum "$r/MacOSX/QuakeSpasm.icns" | awk '{print $1}')
run_deploy () { FAKE_PROBE="$tmp/probe" FAKE_MD5S="$tmp/md5s" QS_PORT_VERSION=vtest FAKE_VER=vtest BENCH_NO_LOCK=1 bash "$r/scripts/deploy.sh" h >"$tmp/deploy.log" 2>&1; }
printf '%s\n%s\n' "$want_bin" "$want_icn" > "$tmp/md5s"
run_deploy && ok "deploy passes when remote md5s match" || { bad "deploy with matching md5s"; cat "$tmp/deploy.log"; }
printf '%s\n%s\n' 0000 "$want_icn" > "$tmp/md5s"
run_deploy && bad "deploy accepted a binary md5 mismatch" || ok "deploy fails on binary md5 mismatch"
printf '%s\n%s\n' "$want_bin" 0000 > "$tmp/md5s"
run_deploy && bad "deploy accepted an icon md5 mismatch" || ok "deploy fails on icon md5 mismatch"

# ---- smoke-dmg.sh shim: runs shared smoke-dmg.sh with this port's conf ----
sh="$tmp/shim/scripts"; mkdir -p "$sh"
cp "$here/scripts/smoke-dmg.sh" "$here/scripts/dmg-port.conf" "$sh/"
printf '#!/bin/sh\necho "$DMG_PORT_CONF|$*"\n' > "$sh/shared.sh"; chmod +x "$sh/shared.sh"
got=$(sh "$sh/smoke-dmg.sh" h demo1)
[ "$got" = "$sh/dmg-port.conf|smoke-dmg.sh h demo1" ] && ok "smoke shim sets DMG_PORT_CONF and forwards args" || bad "smoke shim: '$got'"

exit "$fail"
