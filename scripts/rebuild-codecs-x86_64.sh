#!/bin/bash
# rebuild-codecs-x86_64.sh: rebuild the six x86_64 codec slices in MacOSX/codecs/lib
# against a 10.10 SDK (deployment target stays 10.6), so notarisation's "SDK older than
# 10.9" check passes. Same library versions and install names as the vendored dylibs.
#
#   build  <tarball-dir> <out-dir>    run ON a Mac with Xcode and a MacOSX10.10.sdk (SDK=/path/to/MacOSX10.10.sdk)
#   splice <thin-dir> [dylib-dir]     anywhere with lipo or llvm-lipo: put the new x86_64 slice into each fat dylib
#                                     (ppc, i386 and arm64 slices stay byte-identical)
# Apple's SDK is for Apple hardware only: never copy it to a Linux host.
set -eu
LIBS="libogg libvorbis libvorbisfile libFLAC libmad libopus"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
case "${1:-}" in
build)
  TB=${2:?tarball dir}; OUT=${3:?out dir}; SDK=${SDK:?set SDK=/path/to/MacOSX10.10.sdk}
  [ -d "$SDK" ] || { echo "no SDK at $SDK" >&2; exit 2; }
  mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd); W=$(mktemp -d -t qs-codecs); trap 'rm -rf "$W"' EXIT
  cd "$W"; P=$W/prefix; mkdir -p "$P"
  # tarball sha256 pins: any other bytes are refused
  while read -r sha f; do
    [ "$(shasum -a 256 "$TB/$f" | cut -d' ' -f1)" = "$sha" ] || { echo "bad hash $f" >&2; exit 1; }
    case $f in *.xz) xz -dc "$TB/$f" | tar xf - ;; *) tar xzf "$TB/$f" ;; esac
  done <<'SUMS'
e19ee34711d7af328cb26287f4137e70630e7261b17cbe3cd41011d73a654692 libogg-1.3.2.tar.gz
6efbcecdd3e5dfbf090341b485da9d176eb250d893e3eb378c428a2db38301ce libvorbis-1.3.5.tar.gz
fa2d64aac1f77e31dfbb270aeb08f5b32e27036a52ad15e69a77e309528010dc flac-1.3.0.tar.xz
bbfac3ed6bfbc2823d3775ebb931087371e142bb0e9bb1bee51a76a6e0078690 libmad-0.15.1b.tar.gz
191a089c92dbc403de6980463dd3604b65beb12d283c607e246c8076363cb49c opus-1.0.3.tar.gz
SUMS
  # Xcode's own toolchain first on PATH: another clang can silently ignore the SDK
  export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
  export PATH="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin:$DEVELOPER_DIR/usr/bin:$PATH"
  export MACOSX_DEPLOYMENT_TARGET=10.6 SDKROOT=$SDK
  X="-arch x86_64 -isysroot $SDK -mmacosx-version-min=10.6"
  export CC="clang $X" CFLAGS="$X -O2" CPPFLAGS="-I$P/include" LDFLAGS="$X -L$P/lib"
  b() { d=$1; shift; ( cd "$d"; ./configure --prefix="$P" --enable-shared --disable-static "$@"; make -j2; make install ); }
  b libogg-1.3.2
  b libvorbis-1.3.5 --with-ogg="$P" --disable-oggtest
  b flac-1.3.0 --disable-cpplibs --disable-ogg --disable-xmms-plugin --disable-doxygen-docs --disable-asm-optimizations --disable-thorough-tests
  b libmad-0.15.1b --disable-debugging --enable-fpm=64bit
  b opus-1.0.3 --disable-doc --disable-extra-programs
  inst() { install_name_tool -id "@executable_path/$1.dylib" "$2"; cp "$2" "$OUT/$1.dylib"; }
  inst libogg "$P/lib/libogg.0.dylib"; inst libvorbis "$P/lib/libvorbis.0.dylib"
  inst libvorbisfile "$P/lib/libvorbisfile.3.dylib"; inst libFLAC "$P/lib/libFLAC.8.dylib"
  inst libmad "$P/lib/libmad.0.dylib"; inst libopus "$P/lib/libopus.0.dylib"
  # keep the vendored cross-library install names (vorbis -> @executable_path/libogg.dylib, ...)
  for t in libvorbis libvorbisfile; do for dep in libogg libvorbis; do
    old=$(otool -L "$OUT/$t.dylib" | awk -v d="$dep" '$1 ~ "/"d"\\.[0-9.]*dylib$" && $1 !~ /^@executable_path/ {print $1}')
    [ -z "$old" ] || install_name_tool -change "$old" "@executable_path/$dep.dylib" "$OUT/$t.dylib"
  done; done
  # every lib must really link the SDK (libSystem 1213.0.0 = 10.10) and carry a version command
  for l in $LIBS; do
    v=$(otool -L "$OUT/$l.dylib" | awk '/libSystem/ {gsub(/[,)]/,"",$NF); print $NF}')
    [ "$v" = 1213.0.0 ] || { echo "$l was not linked against the 10.10 SDK (libSystem $v)" >&2; exit 1; }
    otool -l "$OUT/$l.dylib" | grep -q 'LC_VERSION_MIN_MACOSX' || { echo "$l has no version command" >&2; exit 1; }
  done
  echo "built: $OUT" ;;
splice)
  THIN=${2:?thin dir}; DST=${3:-$REPO_ROOT/MacOSX/codecs/lib}
  LIPO=$(command -v lipo || command -v llvm-lipo) || { echo "need lipo or llvm-lipo" >&2; exit 1; }
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  for l in $LIBS; do
    [ "$("$LIPO" -archs "$THIN/$l.dylib" | tr -d ' ')" = x86_64 ] || { echo "$THIN/$l.dylib is not a thin x86_64 slice" >&2; exit 1; }
    for a in ppc i386 arm64; do "$LIPO" "$DST/$l.dylib" -thin $a -output "$T/$l.$a"; done
    "$LIPO" -create "$T/$l.ppc" "$T/$l.i386" "$THIN/$l.dylib" "$T/$l.arm64" -output "$T/$l.new"
    cp "$T/$l.new" "$DST/$l.dylib"
  done
  echo "spliced into $DST" ;;
*) sed -n 2,10p "$0" >&2; exit 2 ;;
esac
