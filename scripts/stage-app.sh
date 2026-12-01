#!/usr/bin/env bash
# Sourced by deploy.sh and make-dmg.sh: the one place Quakespasm.app is staged
# and signed, so a bench deploy and a release DMG ship the same bundle.
#   stage_app <app> <fat-binary> <port-version>
#   sign_app  <app>              ad-hoc sign, fatal if it does not validate
#   _md5      <file>             md5 hex of a file (md5sum on Linux, md5 on macOS)

_md5() { if command -v md5sum >/dev/null 2>&1; then md5sum "$1" | awk '{print $1}'; else md5 -q "$1"; fi; }

# Mach-O by header magic (thin feedface/feedfacf/cefaedfe/cffaedfe; fat cafebabe with
# 1..29 slices, which a Java .class is not), never file(1): minimal images lack it.
_is_macho() {
	local magic n
	magic=$(od -An -tx1 -N4 "$1" 2>/dev/null | tr -d ' \n')
	case "$magic" in
		feedface|feedfacf|cefaedfe|cffaedfe) return 0 ;;
		cafebabe)
			n=$(od -An -tu1 -j4 -N4 "$1" 2>/dev/null | awk '{ print $1 * 16777216 + $2 * 65536 + $3 * 256 + $4 }')
			[ -n "$n" ] && [ "$n" -ge 1 ] && [ "$n" -lt 30 ] ;;
		*) return 1 ;;
	esac
}

# codesign refuses loose files at a versioned framework's root: move every
# non-symlink other than Versions into Versions/A/Resources. Idempotent.
tidy_framework() {
	local fw="$1" stray
	for stray in "$fw"/*; do
		[ -L "$stray" ] && continue
		[ "$(basename "$stray")" = Versions ] && continue
		mkdir -p "$fw/Versions/A/Resources"
		mv "$stray" "$fw/Versions/A/Resources/"
	done
}

# autoexec cfgs ship comment-stripped: Cbuf_Execute splits on ';' before it
# looks for '//', so a semicolon in a comment would run the rest of the line.
# They land in Resources/ BEFORE sign_app, which seals Resources at sign time.
stage_app() {
	local app="$1" bin="$2" ver="$3" root cfg got
	root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
	mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
	# Stamp the port release version: the static plist carries upstream's 0.97.0
	# and no CFBundleVersion. awk, not PlistBuddy, so this runs on Linux too.
	awk -v v="$ver" '{ print }
		/<key>CFBundleShortVersionString<\/key>/ { getline
			print "    <string>0.97.0-oldmac-" v "</string>"
			print "    <key>CFBundleVersion</key>"
			print "    <string>" v "</string>" }' "$root/scripts/bundle/Info.plist" > "$app/Contents/Info.plist"
	got=$(sed -n '/<key>CFBundleVersion<\/key>/{n;s,.*<string>\(.*\)</string>.*,\1,p;}' "$app/Contents/Info.plist")
	[ "$got" = "$ver" ] || { echo "stage-app: CFBundleVersion is '$got', expected '$ver'" >&2; return 1; }
	echo "stage-app: bundle version 0.97.0-oldmac-$ver"
	cp "$root/MacOSX/QuakeSpasm.icns" "$app/Contents/Resources/"
	cp -R "$root/MacOSX/English.lproj" "$app/Contents/Resources/"
	cp "$root/MacOSX/codecs/lib"/*.dylib "$app/Contents/MacOS/"
	# cp -a, not -r: -r follows the framework's Versions/Current symlink, which
	# flattens it and makes codesign refuse the bundle.
	cp -a "$root/MacOSX/SDL.framework" "$app/Contents/MacOS/"
	# Tidy here, not only in sign_app: a bundle staged where codesign is missing
	# goes on to be Developer ID signed elsewhere, and must already be signable.
	tidy_framework "$app/Contents/MacOS/SDL.framework"
	cp "$bin" "$app/Contents/MacOS/quakespasm"
	chmod +x "$app/Contents/MacOS/quakespasm"
	for cfg in "$root"/scripts/bundle/autoexec-*.cfg; do
		sed -e 's,//.*,,' -e 's/[[:space:]]*$//' "$cfg" | grep -v '^[[:space:]]*$' \
			> "$app/Contents/Resources/$(basename "$cfg")"
	done
}

# Apple Silicon kills a page whose signature does not validate; the prebuilt
# codec dylibs are signed-then-lipo'd, so they are re-signed here. Nested code
# first, the .app last. No codesign (Tiger/Lion hosts): skipped with a note.
sign_app() {
	local app="$1" f fw bad
	command -v codesign >/dev/null 2>&1 || {
		echo "stage-app: no codesign here; the bundle will NOT run on Apple Silicon" >&2; return 0; }
	find "$app" -type f -name '*.dylib' -not -path '*.framework/*' -print0 |
		while IFS= read -r -d '' f; do
			codesign --force --sign - "$f" >/dev/null 2>&1 ||
				echo "stage-app: WARN: could not sign ${f#"$app"/}" >&2
		done
	for fw in "$app"/Contents/MacOS/*.framework "$app"/Contents/Frameworks/*.framework; do
		[ -d "$fw" ] || continue
		tidy_framework "$fw"
		codesign --force --sign - "$fw" >/dev/null 2>&1 ||
			echo "stage-app: WARN: could not sign $(basename "$fw")" >&2
	done
	codesign --force --sign - "$app" >/dev/null 2>&1 ||
		echo "stage-app: WARN: could not sign the .app bundle" >&2
	codesign -v "$app" >/dev/null 2>&1 || {
		echo "stage-app: FATAL: the .app signature does not validate" >&2; return 1; }
	bad=$(find "$app" -type f \( -name '*.dylib' -o -perm -u+x \) 2>/dev/null |
		while IFS= read -r f; do
			_is_macho "$f" || continue
			codesign -v "$f" >/dev/null 2>&1 || echo "  ${f#"$app"/}"
		done)
	[ -z "$bad" ] || { echo "stage-app: FATAL: not validly signed:" >&2; echo "$bad" >&2; return 1; }
	echo "stage-app: signatures verified: bundle + every Mach-O inside it"
}
