#!/bin/sh
# The exclude list: what this repo does NOT count as source. Separate from
# source-stamp.sh because the canonical copy is overwritten wholesale on sync.
# Sourced by build.sh, build-fat.sh and build-arm64.sh, which pass
# "$SOURCE_STAMP_EXCLUDES" to source_stamp_compute and
# source_stamp_rsync_excludes. build.sh's rsync reads it too, so the hash and the
# transfer cannot drift apart.
#
# dist/ holds release DMGs and tarballs: build output inside the tree, so left in
# the hash, cutting a DMG would invalidate every slice stamp. .claude/ is session
# state (lock files move mtimes). Newline-separated, read with `while IFS= read`,
# because word-splitting differs between sh, bash and zsh.
# shellcheck disable=SC2034 # read by the scripts that source this file
SOURCE_STAMP_EXCLUDES='.git
*.o
*.d
build/
benchmarks/
prereqs/
dist/
.claude/
quakespasm
quakespasm-g3
quakespasm-g4
quakespasm-g5
quakespasm-lion
quakespasm-i386
quakespasm-arm64'
