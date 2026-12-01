# Release inputs

Fleet release procedure governs promotion; this page maps the port's inputs.

## Build and package
`docs/TOOLCHAIN.md` covers the six slices; `docs/DEVELOPMENT.md` covers the build path. `scripts/make-dmg.sh` uses a Tiger host and content-verifies the binaries inside the DMG against source. Versioning and package decisions are in `docs/adr/README.md`, ADRs 0004 and 0005.

## Gates on every DMG
`scripts/make-dmg.sh` builds `-format UDZO -fs HFS+ -layout SPUD` (Apple Partition Map + HFS+, never APFS or GPT), then runs `scripts/check-controls.sh` (spec: `controls.tsv`; a failure deletes the DMG, nothing is published) and `scripts/notary-precheck.sh`, saving the output as `dist/<dmg>.notary-precheck.txt`. Attach that file to the GitHub draft (`gh release upload`). The precheck needs 7z and python3: run in `oldmac-tools:local` (`docker run --rm --init`) if u26 lacks them. A FAIL does not block an ad-hoc Classic-Mac draft, but the draft body must say "not notarisable as is: notary-precheck FAIL, see attached", and such a draft is never handed to PlayBook.

## Developer ID notarisation
Flow and rules: old-mac-build-host `docs/notarization.md`. In short: PlayBook signs on Matt's Mac (Developer ID, hardened runtime, timestamp; no certificates on build hosts or VMs). A ppc-only Mach-O inside a bundle fails (fuse a stub Intel slice, or ship it outside the bundle). i386/x86_64 slices must link against a 10.9 or newer SDK with an honest SDK record (never edit the sdk field with vtool); arm64 needs an 11.0 or newer SDK and a signature; dylib compatibility versions must not exceed what the slice's minos OS ships. Ad-hoc builds are not notarisable and ship as Classic-Mac DMGs. "Fix Launch Problems.command" stays.

## Installed checks
Use `scripts/deploy-dmg.sh` and `scripts/smoke-dmg.sh` through their pinned shared-tool shims. Run `scripts/selfhost-download-test.sh` for download acceptance. Detailed script contracts: `docs/SCRIPT-CONTRACTS.md`.

## The arm64 slice (leased Apple Silicon VM)
The one slice no mini can build. `build-fat.sh` fuses `build/quakespasm-arm64` when its stamp matches the tree it is run from, and fuses without it otherwise.

Stage the bundle from the commit being released (the stamp covers the whole tree, so any later commit makes it stale), then build on the VM during a lease and install the result:
```
scripts/arm64-bundle.sh /tmp/qs-arm64-bundle <version-label>      # same label build-fat.sh will stamp
ARM64_VM=<user@host> ARM64_VM_PORT=<port> scripts/arm64-lease.sh /tmp/qs-arm64-bundle /tmp/qs-arm64-out   # about 5 to 10 min
mkdir -p build/stamps/arm64 && cp /tmp/qs-arm64-out/quakespasm-arm64 build/ && cp /tmp/qs-arm64-out/SOURCE-STAMP build/stamps/arm64/
```
Nothing is fetched on the VM: SDL2 and the codec dylibs are vendored in `MacOSX/codecs`. Work happens under `/tmp` on the VM and is removed on exit. `tests/test-arm64-bundle.sh` exercises both scripts with a fake ssh.
