#!/usr/bin/env bash
# Assert (and repair) a thin PPC slice's exact cpusubtype: ppc750=9, ppc7400=10,
# ppc970=100. Other targets (lion, i386) are left alone. Idempotent.
# A thin 32-bit big-endian Mach-O keeps cpusubtype at byte offset 8. Read back
# with macho-archs.sh, not lipo (current lipo cannot name PowerPC).
#
# usage: scripts/ensure-subtype.sh <binary> <g3|g4|g5|lion|i386>
set -euo pipefail
BIN="${1:?usage: $0 <binary> <target>}"
TARGET="${2:?usage: $0 <binary> <target>}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$TARGET" in
  g3)   WANT=9;   NAME=ppc750  ;;
  g4)   WANT=10;  NAME=ppc7400 ;;
  g5)   WANT=100; NAME=ppc970  ;;
  *)    exit 0 ;;
esac
GOT=$("$HERE/macho-archs.sh" "$BIN")
if [ "$GOT" != "$NAME" ]; then
  echo "[build] cpusubtype is '$GOT', re-stamping -> $NAME ($WANT)"
  printf "$(printf '\\%03o\\%03o\\%03o\\%03o' 0 0 0 "$WANT")" |
    dd of="$BIN" bs=1 seek=8 count=4 conv=notrunc 2>/dev/null
  GOT=$("$HERE/macho-archs.sh" "$BIN")
  [ "$GOT" = "$NAME" ] || { echo "[build] FAILED to stamp $NAME (got '$GOT')" >&2; exit 1; }
fi
echo "[build] cpusubtype OK: $GOT"
