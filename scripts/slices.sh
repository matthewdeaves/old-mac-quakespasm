#!/bin/sh
# Sourced by build-fat.sh and make-dmg.sh: the one list of slices and the Mach-O
# arch name each shows in the fat header. arm64 is optional, added by build-fat.sh
# when the build host can make it.
# shellcheck disable=SC2034  # read by the sourcing scripts
SLICES="g3 g4 g5 lion i386"
slice_arch() {
  case "$1" in
    g3) echo ppc750 ;; g4) echo ppc7400 ;; g5) echo ppc970 ;;
    lion) echo x86_64 ;; i386) echo i386 ;; arm64) echo arm64 ;;
  esac
}
