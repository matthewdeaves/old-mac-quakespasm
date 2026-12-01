#!/usr/bin/env bash
# host-class.sh, stage-app.sh, deploy.sh's md5 and quarantine gates, ensure-subtype.sh
# and build-fat.sh's stamp/lipo gates, with fake ssh, scp, rsync and codesign in a
# sandbox PATH. No hardware, no network.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
fail=0
ok () { echo "ok   $1"; }
bad () { echo "FAIL $1"; fail=1; }
# Full mode (OLDMAC_BUILDHOST_REPO set) uses the pinned macho-archs.sh; public CI has no
# build-host checkout and runs the vendored copy (test-macho-archs.sh keeps it in step).
MACHO=$("$here/scripts/shared.sh" --resolve macho-archs.sh 2>/dev/null) || MACHO="$here/tests/fixtures/macho-archs.sh"

bin="$tmp/bin"; mkdir -p "$bin"
cat > "$bin/ssh" <<'FAKE'
#!/bin/sh
# last argument is the remote command
for a; do cmd="$a"; done
[ -z "${FAKE_SSHLOG:-}" ] || echo "$cmd" >> "$FAKE_SSHLOG"
case "$cmd" in
	*mktemp*) echo /tmp/qs-fat.TEST ;;
	*"sysctl -n hw.model"*) cat "$FAKE_PROBE" ;;
	*"md5 -q"*|*md5sum*) cat "$FAKE_MD5S" ;;
esac
exit 0
FAKE
for t in scp rsync; do printf '#!/bin/sh\nexit 0\n' > "$bin/$t"; done
chmod +x "$bin"/*
export PATH="$bin:$PATH"
_md5 () { if command -v md5sum >/dev/null 2>&1; then md5sum "$1" | awk '{print $1}'; else md5 -q "$1"; fi; }

# ---- host_probe ----
probe () {  # name "<model> <sub> <proc>" "<rsync line>" "<want vars>"
	printf '%s\n%s\n' "$2" "$3" > "$tmp/probe"
	got=$(FAKE_PROBE="$tmp/probe" bash -c '. "$1/scripts/host-class.sh"; host_probe h && echo "$ARCH_CFG $MACHINE_CFG $TIMEOUT $COOLDOWN [$RSYNC_EXTRA]"' _ "$here" 2>&1) || got="exit $?: $got"
	if [ "$got" = "$4" ]; then ok "$1"; else bad "$1: got '$got', want '$4'"; fi
}
probe "G3 on Panther gets protocol 29" "PowerMac1,1 9 powerpc" "rsync  version 2.5.7  protocol version 29" "ppc750 powermac1-1 240 5 [--protocol=29]"
probe "G4 on Tiger" "PowerMac3,1 10 powerpc" "rsync  version 2.6.9  protocol version 29" "ppc7400 powermac3-1 180 3 []"
probe "G5 with no overlay" "PowerMac11,2 100 powerpc" "rsync  version 2.6.9" "ppc970  110 3 []"
probe "Intel Lion mini" "Macmini2,1 0 i386" "rsync  version 2.6.9" "x86_64 macmini2-1 60 1 []"
probe "Snow Leopard mini by model" "Macmini3,1 0 i386" "rsync  version 2.6.9" "x86_64 geforce9400 60 1 []"
probe "unknown CPU is refused" "Foo1,1 7 sparc" "" "exit 1: host-class: h: unknown CPU 'sparc' subtype '7'"
printf 'PowerMac1,1 9 powerpc\n\n' > "$tmp/probe"
got=$(BENCH_TIMEOUT=7 FAKE_PROBE="$tmp/probe" bash -c '. "$1/scripts/host-class.sh"; host_probe h; echo "$TIMEOUT"' _ "$here")
[ "$got" = 7 ] && ok "BENCH_TIMEOUT overrides" || bad "BENCH_TIMEOUT: got '$got'"

# ---- sandbox repo for stage_app / deploy.sh ----
r="$tmp/repo"
mkdir -p "$r/scripts/bundle" "$r/MacOSX/English.lproj" "$r/MacOSX/codecs/lib" "$r/MacOSX/SDL.framework/Versions/A" "$r/Quake" "$r/build"
cp "$here/scripts/deploy.sh" "$here/scripts/stage-app.sh" "$here/scripts/host-class.sh" "$r/scripts/"
cp "$here/Quake/host.c" "$r/Quake/"
# shared.sh stub: --resolve prints a script path (FAKE_NO_RESOLVE makes it fail), anything else is a no-op
cat > "$r/scripts/shared.sh" <<'FAKE'
#!/bin/sh
if [ "${1:-}" = --resolve ]; then [ -z "${FAKE_NO_RESOLVE:-}" ] || exit 1; echo "$0"; fi
exit 0
FAKE
chmod +x "$r/scripts/shared.sh"
printf '<dict>\n    <key>CFBundleShortVersionString</key>\n    <string>0.97.0</string>\n    <key>X</key>\n</dict>\n' > "$r/scripts/bundle/Info.plist"
printf 'set a 1 // note; x\n\nset b 2   \n' > "$r/scripts/bundle/autoexec-ppc750.cfg"
echo icon > "$r/MacOSX/QuakeSpasm.icns"; echo l > "$r/MacOSX/English.lproj/x"
echo d > "$r/MacOSX/codecs/lib/libx.dylib"; echo s > "$r/MacOSX/SDL.framework/Versions/A/SDL"
ln -s A "$r/MacOSX/SDL.framework/Versions/Current"
echo rm > "$r/MacOSX/SDL.framework/ReadMe.txt"; ln -s Versions/Current/SDL "$r/MacOSX/SDL.framework/SDL"
echo pak > "$r/Quake/quakespasm.pak"; echo fatbinary > "$r/build/quakespasm-fat"

app="$tmp/out/Quakespasm.app"
bash -c '. "$1/scripts/stage-app.sh"; stage_app "$2" "$1/build/quakespasm-fat" vtest' _ "$r" "$app" >/dev/null || bad "stage_app failed"
[ "$(cat "$app/Contents/MacOS/quakespasm")" = fatbinary ] && [ -x "$app/Contents/MacOS/quakespasm" ] && [ -f "$app/Contents/MacOS/libx.dylib" ] && [ -f "$app/Contents/Resources/QuakeSpasm.icns" ] && ok "stage_app lays out the bundle" || bad "stage_app layout"
[ -L "$app/Contents/MacOS/SDL.framework/Versions/Current" ] && ok "stage_app keeps framework symlinks" || bad "framework symlink flattened"
fw="$app/Contents/MacOS/SDL.framework"; [ ! -e "$fw/ReadMe.txt" ] && [ -f "$fw/Versions/A/Resources/ReadMe.txt" ] && [ -L "$fw/SDL" ] && ok "stage_app moves loose framework-root files into Versions/A/Resources, even with no codesign" || bad "framework root not tidied: $(ls "$fw")"
[ "$(cat "$app/Contents/Resources/autoexec-ppc750.cfg")" = "$(printf 'set a 1\nset b 2')" ] && ok "autoexec cfgs ship comment-stripped" || bad "autoexec strip: $(cat "$app/Contents/Resources/autoexec-ppc750.cfg")"
[ "$(grep -c 'oldmac-vtest\|<string>vtest' "$app/Contents/Info.plist")" = 2 ] && grep -q '<key>CFBundleVersion' "$app/Contents/Info.plist" && ok "stage_app stamps both version keys in the plist" || bad "plist version stamp: $(cat "$app/Contents/Info.plist")"

# sign_app: a codesign that validates, then one that does not
cat > "$bin/codesign" <<'FAKE'
#!/bin/sh
[ "$1" = -v ] && [ -n "${FAKE_BADSIG:-}" ] && exit 1
[ "$1" = -v ] && [ -n "${FAKE_BADFILE:-}" ] && [ "${2##*/}" = "$FAKE_BADFILE" ] && exit 1
exit 0
FAKE
chmod +x "$bin/codesign"
bash -c '. "$1/scripts/stage-app.sh"; sign_app "$2"' _ "$r" "$app" >/dev/null 2>&1 && ok "sign_app passes a valid signature" || bad "sign_app valid"
FAKE_BADSIG=1 bash -c '. "$1/scripts/stage-app.sh"; sign_app "$2"' _ "$r" "$app" >/dev/null 2>&1 && bad "sign_app accepted a bad signature" || ok "sign_app fails an invalid signature"
# the per-file pass finds Mach-O by header magic: with no file(1) on PATH an unsigned one still fails the bundle
mkfat_thin () { printf '\376\355\372\316\000\000\000\022\000\000\000\012' > "$1"; chmod +x "$1"; }
mkfat_thin "$app/Contents/MacOS/badlib.dylib"; printf '\312\376\272\276\000\000\000\064' > "$app/Contents/MacOS/Foo.class"; chmod +x "$app/Contents/MacOS/Foo.class"
nf="$tmp/nofile"; mkdir -p "$nf"
for t in find od tr awk basename dirname cat head sed mkdir mv; do ln -sf "$(command -v "$t")" "$nf/$t"; done
ln -sf "$bin/codesign" "$nf/codesign"
nofile_sign () { PATH="$nf" FAKE_BADFILE="$1" "$BASH" -c '. "$1/scripts/stage-app.sh"; sign_app "$2"' _ "$r" "$app" >"$tmp/sign.log" 2>&1; }
nofile_sign badlib.dylib && bad "sign_app passed an unsigned Mach-O without file(1)" || { grep -q badlib.dylib "$tmp/sign.log" && ok "sign_app checks every Mach-O by header magic, without file(1)" || bad "sign_app named no file: $(cat "$tmp/sign.log")"; }
nofile_sign Foo.class && ok "sign_app skips a Java .class (cafebabe, version 52)" || bad "sign_app tripped on a .class: $(cat "$tmp/sign.log")"
rm -f "$app/Contents/MacOS/badlib.dylib" "$app/Contents/MacOS/Foo.class"
rm "$bin/codesign"

# ---- deploy.sh md5 gate ----
printf 'PowerMac3,1 10 powerpc\nrsync  version 2.6.9\n' > "$tmp/probe"
want_bin=$(_md5 "$r/build/quakespasm-fat"); want_icn=$(_md5 "$r/MacOSX/QuakeSpasm.icns")
run_deploy () { FAKE_PROBE="$tmp/probe" FAKE_MD5S="$tmp/md5s" QS_PORT_VERSION=vtest BENCH_NO_LOCK=1 bash "$r/scripts/deploy.sh" h >"$tmp/deploy.log" 2>&1; }
printf '%s\n%s\n' "$want_bin" "$want_icn" > "$tmp/md5s"
run_deploy && ok "deploy passes when remote md5s match" || { bad "deploy with matching md5s"; cat "$tmp/deploy.log"; }
printf '%s\n%s\n' 0000 "$want_icn" > "$tmp/md5s"
run_deploy && bad "deploy accepted a binary md5 mismatch" || ok "deploy fails on binary md5 mismatch"
printf '%s\n%s\n' "$want_bin" 0000 > "$tmp/md5s"
run_deploy && bad "deploy accepted an icon md5 mismatch" || ok "deploy fails on icon md5 mismatch"

FAKE_NO_RESOLVE=1 run_deploy && bad "deploy continued without the quarantine script" || ok "deploy fails when the quarantine script cannot be resolved"

# ---- ensure-subtype.sh: re-stamps a drifted PPC slice, leaves x86 alone ----
hdr () { printf '\376\355\372\316\000\000\000\022\000\000\000\%03o' "$1"; }
# A sandbox copy whose macho-archs.sh is $MACHO, so public CI (no build-host checkout) runs it too.
es="$tmp/es"; mkdir -p "$es"; cp "$here/scripts/ensure-subtype.sh" "$es/"; cp "$MACHO" "$es/macho-archs.sh"
hdr 0 > "$tmp/g4"
sh_out=$(bash "$es/ensure-subtype.sh" "$tmp/g4" g4 2>&1) || bad "ensure-subtype g4: $sh_out"
[ "$(sh "$MACHO" "$tmp/g4")" = ppc7400 ] && ok "ensure-subtype re-stamps ALL to ppc7400" || bad "g4 restamp"
hdr 100 > "$tmp/g5"; bash "$es/ensure-subtype.sh" "$tmp/g5" g5 >/dev/null 2>&1 && [ "$(sh "$MACHO" "$tmp/g5")" = ppc970 ] && ok "ensure-subtype keeps a correct ppc970" || bad "g5 keep"
printf 'junk' > "$tmp/lion"; bash "$es/ensure-subtype.sh" "$tmp/lion" lion >/dev/null 2>&1 && ok "ensure-subtype ignores x86 targets" || bad "lion target"
printf 'junk' > "$tmp/bad"; bash "$es/ensure-subtype.sh" "$tmp/bad" g3 >/dev/null 2>&1 && bad "ensure-subtype accepted a non-Mach-O" || ok "ensure-subtype fails on a non-Mach-O"

# ---- build-fat.sh: stamp gate, missing slice, lipo readback ----
f="$tmp/fat"; mkdir -p "$f/scripts" "$f/build"
cp "$here/scripts/build-fat.sh" "$here/scripts/source-stamp-excludes.sh" "$here/scripts/slices.sh" "$here/scripts/claim-build-host.sh" "$f/scripts/"
# The sandbox has a fake shared.sh, so it gets the pinned macho-archs.sh itself.
cp "$MACHO" "$f/scripts/macho-archs.sh"
cat > "$f/scripts/shared.sh" <<'FAKE'
#!/bin/sh
case "$1" in
	--resolve) echo "$(dirname "$0")/source-stamp.sh" ;;
	pick-build-host.sh) echo fakehost ;;
esac
exit 0
FAKE
cat > "$f/scripts/source-stamp.sh" <<'FAKE'
source_stamp_compute () { echo HASH; }
source_stamp_read () { cat "$1/stamp" 2>/dev/null || true; }
FAKE
cat > "$f/scripts/build.sh" <<'FAKE'
#!/bin/sh
d=$(dirname "$0")/..
[ "$1" != "${FAKE_MISSING:-}" ] && echo bin > "$d/build/quakespasm-$1"
chmod +x "$d/build/quakespasm-$1" 2>/dev/null
mkdir -p "$d/build/stamps/$1"
if [ "$1" = "${FAKE_STALE:-}" ]; then echo OLD; else echo HASH; fi > "$d/build/stamps/$1/stamp"
FAKE
chmod +x "$f/scripts"/*.sh
be32 () { printf "\\$(printf %03o $(($1 >> 24 & 255)))\\$(printf %03o $(($1 >> 16 & 255)))\\$(printf %03o $(($1 >> 8 & 255)))\\$(printf %03o $(($1 & 255)))"; }
mkfat () {  # file cputype/subtype ...
	{ printf '\312\376\272\276'; be32 $(($# - 1)); shift
	  for e in "$@"; do be32 "${e%/*}"; be32 "${e#*/}"; be32 0; be32 0; be32 0; done; } > "$1"
}
mkfat "$tmp/fat5" 18/9 18/10 18/100 16777223/3 7/3
mkfat "$tmp/fat4" 18/9 18/10 18/100 7/3
cat > "$bin/scp" <<'FAKE'
#!/bin/sh
for a; do last="$a"; done
case "$last" in build/*) cp "$FAKE_FAT" "$last" ;; esac
exit 0
FAKE
chmod +x "$bin/scp"
run_fat () { (cd "$f" && rm -rf build/* && FAKE_FAT="$1" bash scripts/build-fat.sh >"$tmp/fat.log" 2>&1); }
run_fat "$tmp/fat5" && ok "build-fat fuses five matching slices" || { bad "build-fat happy path"; cat "$tmp/fat.log"; }
FAKE_STALE=g4 run_fat "$tmp/fat5" && bad "build-fat fused a slice with a stale stamp" || ok "build-fat refuses a slice built from different source"
FAKE_MISSING=i386 run_fat "$tmp/fat5" && bad "build-fat accepted a missing slice" || ok "build-fat fails when a sub-build leaves no binary"
: > "$tmp/sshlog"
FAKE_SSHLOG="$tmp/sshlog" run_fat "$tmp/fat4" && bad "build-fat accepted a fat that lost x86_64" || ok "build-fat fails when lipo loses a slice"
grep -q "rm -rf '/tmp/qs-fat.TEST'" "$tmp/sshlog" && ok "build-fat removes the build host's lipo scratch dir after a failure" || bad "lipo scratch dir left behind: $(cat "$tmp/sshlog")"

# ---- smoke-dmg.sh shim: runs shared smoke-dmg.sh with this port's conf ----
sh="$tmp/shim/scripts"; mkdir -p "$sh"
cp "$here/scripts/smoke-dmg.sh" "$here/scripts/dmg-port.conf" "$sh/"
printf '#!/bin/sh\necho "$DMG_PORT_CONF|$*"\n' > "$sh/shared.sh"; chmod +x "$sh/shared.sh"
got=$(sh "$sh/smoke-dmg.sh" h demo1)
[ "$got" = "|smoke-dmg.sh h demo1" ] && ok "smoke shim is a pure exec: forwards args, sets nothing" || bad "smoke shim: '$got'"

# ---- make-dmg.sh verify leg: mount by device, always detach ----
vb="$tmp/vbin"; mkdir -p "$vb" "$tmp/rem"
printf '%s\n' '#!/bin/sh' 'echo "$*" >> "$FAKE_HDI"' \
  '[ "$1" != attach ] || printf "/dev/disk3\t\tGUID_partition_scheme\t\n/dev/disk3s2\t\tApple_HFS\t\t/Volumes/Quakespasm 1\n"' > "$vb/hdiutil"
printf '#!/bin/sh\necho "MD5 ($1) = abc"\n' > "$vb/md5"; chmod +x "$vb"/*
sed -n "/<<'REMOTE_EOF'/,/^REMOTE_EOF/p" "$here/scripts/make-dmg.sh" | sed '1d;$d' > "$tmp/verify.sh"
FAKE_HDI="$tmp/hdi.log" PATH="$vb:$PATH" VERIFY_FILES="a" bash "$tmp/verify.sh" "$tmp/rem" > "$tmp/verify.out"
{ grep -q '^attach -nobrowse -readonly' "$tmp/hdi.log" && ! grep -q mountpoint "$tmp/hdi.log" && grep -qx 'detach /dev/disk3' "$tmp/hdi.log" \
  && grep -qx "abc  a" "$tmp/verify.out" && [ "$(cat "$tmp/rem/dev")" = /dev/disk3 ]; } \
  && ok "verify leg mounts without -mountpoint and detaches the device" || bad "verify leg: $(cat "$tmp/hdi.log" "$tmp/verify.out")"
grep -q -- '-fullscreen' "$here/scripts/profile-pass.sh" && bad "profile-pass.sh launches fullscreen" || ok "profile-pass.sh stays windowed"

exit "$fail"
