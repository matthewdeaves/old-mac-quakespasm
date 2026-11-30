# Release inputs

Fleet release procedure governs promotion; this page maps the port's inputs.

## Build and package
`docs/TOOLCHAIN.md` covers the six slices; `docs/DEVELOPMENT.md` covers the build path. `scripts/make-dmg.sh` uses a Tiger host and content-verifies the binaries inside the DMG against source. Versioning and package decisions are in `docs/adr/README.md`, ADRs 0004 and 0005.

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
