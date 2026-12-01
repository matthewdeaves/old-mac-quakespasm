#!/bin/bash
# rebuild-codecs-intel.sh: build Intel codec slices for MacOSX/codecs/lib against the 10.10 SDK,
# so every Intel slice carries a version load command (old-mac-build-host notary-precheck).
#
#   build  i386|x86_64 <tarball-dir> <out-dir> [lib...]   run ON a Mac with Xcode 4.6 and a MacOSX10.10.sdk
#                                                         (SDK=/path/to/MacOSX10.10.sdk)
#   splice i386|x86_64 <thin-dir> [lib...]                anywhere with python3: put the new slice into each
#                                                         fat dylib in MacOSX/codecs/lib (other slices byte-identical)
#
# i386 keeps the 10.4 floor (-mmacosx-version-min=10.4), x86_64 the 10.6 floor. Library versions,
# install names (@executable_path/<lib>.dylib) and compatibility/current versions match the vendored
# dylibs: a wrapper appends them to every -dynamiclib link (ld64 takes the last one given).
# Apple's SDK is for Apple hardware only: never copy it to a Linux host.
set -eu
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ALL="libogg libvorbis libvorbisfile libFLAC libmad libopus libmikmod libmpg123 libopusfile libxmp"
# lib compat current
VERS='libogg 9.0.0 9.2.0
libvorbis 5.0.0 5.8.0
libvorbisfile 7.0.0 7.7.0
libFLAC 12.0.0 12.0.0
libmad 3.0.0 3.1.0
libopus 5.0.0 5.0.0
libmikmod 4.0.0 6.0.0
libmpg123 25.0.0 43.0.0
libopusfile 5.0.0 5.5.0
libxmp 4.0.0 4.6.3'
cmd=${1:-}; ARCH=${2:-}
# i386 TAIL: Tiger has no __*_chk fortify entry points, and a source that defines
# _POSIX_C_SOURCE/_XOPEN_SOURCE would otherwise get the 10.5+ $UNIX2003 symbol names
# (mpg123: strerror$UNIX2003); cdefs.h honours a predefined __DARWIN_UNIX03.
case "$ARCH" in i386) VMIN=10.4; FPM=intel; TAIL="-U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -D__DARWIN_UNIX03=0" ;;
  x86_64) VMIN=10.6; FPM=64bit; TAIL="" ;; *) cmd=usage ;; esac
case "$cmd" in
build)
  TB=${3:?tarball dir}; OUT=${4:?out dir}; shift 4; LIBS=${*:-$ALL}
  SDK=${SDK:?set SDK=/path/to/MacOSX10.10.sdk}; [ -d "$SDK" ] || { echo "no SDK at $SDK" >&2; exit 2; }
  mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd); W=$(mktemp -d -t qs-codecs); trap 'rm -rf "$W"' EXIT
  cd "$W"; P=$W/prefix; mkdir -p "$P"
  # tarball sha256 pins: any other bytes are refused
  while read -r sha f; do
    [ "$(shasum -a 256 "$TB/$f" | cut -d' ' -f1)" = "$sha" ] || { echo "bad hash $f" >&2; exit 1; }
    case $f in *.xz) xz -dc "$TB/$f" | tar xf - ;; *.bz2) tar xjf "$TB/$f" ;; *) tar xzf "$TB/$f" ;; esac
  done <<'SUMS'
e19ee34711d7af328cb26287f4137e70630e7261b17cbe3cd41011d73a654692 libogg-1.3.2.tar.gz
6efbcecdd3e5dfbf090341b485da9d176eb250d893e3eb378c428a2db38301ce libvorbis-1.3.5.tar.gz
fa2d64aac1f77e31dfbb270aeb08f5b32e27036a52ad15e69a77e309528010dc flac-1.3.0.tar.xz
bbfac3ed6bfbc2823d3775ebb931087371e142bb0e9bb1bee51a76a6e0078690 libmad-0.15.1b.tar.gz
191a089c92dbc403de6980463dd3604b65beb12d283c607e246c8076363cb49c opus-1.0.3.tar.gz
9fc1799f7ea6a95c7c5882de98be85fc7d20ba0a4a6fcacae11c8c6b382bb207 libmikmod-3.3.13.tar.gz
feee1374c79540e0e405df0bc45fde20ad67011425c361a2759e2146894a27a7 mpg123-1.32.8.tar.bz2
118d8601c12dd6a44f52423e68ca9083cc9f2bfe72da7a8c1acb22a80ae3550b opusfile-0.12.tar.gz
b189a2ff3f3eef0008512e0fb27c2cdc27480bc1066b82590a84d02548fab96d libxmp-4.6.3.tar.gz
SUMS
  # Xcode's own toolchain first on PATH: another clang can silently ignore the SDK
  export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
  XC=$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin
  export PATH="$XC:$DEVELOPER_DIR/usr/bin:$PATH"
  export MACOSX_DEPLOYMENT_TARGET=$VMIN SDKROOT=$SDK
  X="-arch $ARCH -isysroot $SDK -mmacosx-version-min=$VMIN"
  # cc wrapper: on a -dynamiclib link, append the vendored dylib's versions (LIBVER="compat current")
  cat > "$W/cc" <<EOF
#!/bin/sh
for a in "\$@"; do [ "\$a" = -dynamiclib ] && [ -n "\${LIBVER:-}" ] && set -- "\$@" -compatibility_version \${LIBVER% *} -current_version \${LIBVER#* } && break; done
exec "$XC/clang" $X "\$@" $TAIL
EOF
  chmod +x "$W/cc"
  export CC="$W/cc" CFLAGS="-O2" CPPFLAGS="-I$P/include" LDFLAGS="$X -L$P/lib"
  # (libvorbis' package also links vorbisenc and vorbisfile, so it keeps its own libtool versions, which match)
  b() { lib=$1; d=$2; shift 2; LIBVER=$(echo "$VERS" | awk -v l="$lib" '$1==l && l!="libvorbis" {print $2" "$3}')
        ( cd "$d"; LIBVER="$LIBVER" ./configure --host=$ARCH-apple-darwin --prefix="$P" --enable-shared --disable-static "$@"
          LIBVER="$LIBVER" make -j2; LIBVER="$LIBVER" make install ) > "$W/$lib.log" 2>&1 || { tail -40 "$W/$lib.log" >&2; exit 1; } ; }
  want() { case " $LIBS " in *" $1 "*) return 0 ;; esac; return 1; }
  # dependencies are always built (vorbis/opusfile need ogg+opus in the prefix)
  b libogg libogg-1.3.2
  b libopus opus-1.0.3 --disable-doc --disable-extra-programs
  want libvorbis || want libvorbisfile && b libvorbis libvorbis-1.3.5 --with-ogg="$P" --disable-oggtest
  want libFLAC && b libFLAC flac-1.3.0 --disable-cpplibs --disable-ogg --disable-xmms-plugin --disable-doxygen-docs \
    --disable-asm-optimizations --disable-thorough-tests --disable-examples
  want libmad && b libmad libmad-0.15.1b --disable-debugging --enable-fpm=$FPM
  # libmikmod: only the "nosound" driver, as vendored (MacOSX/codecs/include/mikmod_config.txt)
  want libmikmod && b libmikmod libmikmod-3.3.13 --disable-alldrv --disable-dl --disable-sdl --disable-sdl2 --disable-openal
  if want libmpg123; then
    # as vendored (mpg123_config.txt): debug and verbose messages compiled out
    sed -i '' -e 's/^#define NOQUIET .*/#define NOQUIET 0/' -e 's/^#define VERBOSE\([2-4]*\) .*/#define VERBOSE\1 0/' \
      -e 's/^#define PVERB(mp, level) .*/#define PVERB(mp, level) 0/' mpg123-1.32.8/src/libmpg123/mpg123lib_intern.h
    b libmpg123 mpg123-1.32.8 --disable-components --enable-libmpg123 --disable-modules --disable-debug --disable-fifo \
      --disable-ipv6 --disable-network --disable-messages --disable-lfs-alias --with-audio=dummy
  fi
  want libopusfile && b libopusfile opusfile-0.12 --disable-http --disable-examples --disable-doc \
    DEPS_CFLAGS="-I$P/include -I$P/include/opus" DEPS_LIBS="-L$P/lib -logg -lopus"
  if want libxmp; then
    LIBVER=$(echo "$VERS" | awk '$1=="libxmp" {print $2" "$3}')
    ( cd libxmp-4.6.3; LIBVER="$LIBVER" ./configure --host=$ARCH-apple-darwin --prefix="$P"
      LIBVER="$LIBVER" make -j2; LIBVER="$LIBVER" make install ) > "$W/libxmp.log" 2>&1 || { tail -40 "$W/libxmp.log" >&2; exit 1; }
  fi
  IT=$DEVELOPER_DIR/usr/bin/install_name_tool; OT=$DEVELOPER_DIR/usr/bin/otool
  src() { case $1 in libvorbisfile) echo libvorbisfile.3 ;; libFLAC) echo libFLAC.8 ;; libmikmod) echo libmikmod.3 ;;
          libopusfile) echo libopusfile.0 ;; libxmp) echo libxmp.4 ;; *) echo $1.0 ;; esac; }
  for l in $LIBS; do
    f="$P/lib/$(src $l).dylib"; [ -f "$f" ] || { echo "no $f" >&2; ls "$P/lib" >&2; exit 1; }
    cp "$f" "$OUT/$l.dylib"; chmod u+w "$OUT/$l.dylib"
    "$IT" -id "@executable_path/$l.dylib" "$OUT/$l.dylib"
    # keep the vendored cross-library install names (vorbis -> @executable_path/libogg.dylib, ...)
    for dep in libogg libvorbis libopus; do
      old=$("$OT" -L "$OUT/$l.dylib" | sed 1,2d | awk -v d="$dep" '$1 ~ "/"d"\\.[0-9.]*dylib$" && $1 !~ /^@executable_path/ {print $1}')
      [ -z "$old" ] || "$IT" -change "$old" "@executable_path/$dep.dylib" "$OUT/$l.dylib"
    done
  done
  # (clang links /usr/lib/libgcc_s.1.dylib below a 10.6 floor; Tiger ships it)
  # every lib: the 10.10 SDK's libSystem, a version command, the vendored versions, no libiconv, no stray path
  for l in $LIBS; do
    L=$("$OT" -L "$OUT/$l.dylib"); want=$(echo "$VERS" | awk -v l="$l" '$1==l {print "(compatibility version "$2", current version "$3")"}')
    echo "$L" | sed -n 2p | grep -qF "@executable_path/$l.dylib $want" || { echo "$l id/versions wrong: $(echo "$L" | sed -n 2p)" >&2; exit 1; }
    echo "$L" | grep -q 'libSystem.B.dylib.*current version 1213.0.0' || { echo "$l was not linked against the 10.10 SDK" >&2; exit 1; }
    echo "$L" | grep -q libiconv && { echo "$l links libiconv" >&2; exit 1; }
    echo "$L" | sed 1,2d | awk '{print $1}' | grep -v -E '^(/usr/lib/libSystem\.B\.dylib|/usr/lib/libgcc_s\.1\.dylib|@executable_path/lib[a-z]+\.dylib)$' && { echo "$l has an unexpected dependency" >&2; exit 1; }
    "$OT" -l "$OUT/$l.dylib" | grep -q LC_VERSION_MIN_MACOSX || { echo "$l has no version command" >&2; exit 1; }
    echo "$l: $(echo "$L" | sed -n 2p | sed 's/^[[:space:]]*//')"
  done
  echo "built $ARCH: $OUT" ;;
splice)
  THIN=${3:?thin dir}; shift 3; LIBS=${*:-$ALL}; DST=$REPO_ROOT/MacOSX/codecs/lib
  for l in $LIBS; do python3 "$REPO_ROOT/scripts/fatsplice.py" "$DST/$l.dylib" "$DST/$l.dylib" "$ARCH=$THIN/$l.dylib"; done ;;
*) sed -n 2,14p "$0" >&2; exit 2 ;;
esac
