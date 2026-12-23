# Supported Macs in detail

The app is one binary with a slice per CPU family. The CPU alone selects the slice, so a Mac whose OS is older than its slice needs will not launch it.

| CPU | Slice | OS needed |
|---|---|---|
| G3 | `ppc750` | Mac OS X 10.3.9 or later |
| G4 | `ppc7400` (AltiVec) | Mac OS X 10.3.9 or later |
| G5 | `ppc970` | Mac OS X 10.3.9 or later |
| Intel 32-bit (Core Solo / Duo) | `i386` | Mac OS X 10.4 or later |
| Intel 64-bit | `x86_64` | Mac OS X 10.6 or later |
| Apple Silicon | `arm64` | macOS 11 or later |

The 32-bit Intel slice has run only under `arch -i386` on a 64-bit Intel Mac (Snow Leopard); no 32-bit-only Intel Mac is in the fleet. Since 1.15.26 every Intel slice is built against the Mac OS X 10.10 SDK, with the same minimum systems (10.4 for i386, 10.6 for x86_64). A G4 on Panther has not been run on hardware.

On the GeForce 9400, the GLSL alias-model renderer is off by default because it caused GPU faults and could panic the Mac; `-glslalias` turns it on.

## Signing

From 1.15.25 the app is signed with a Developer ID and notarised by Apple. Earlier releases are ad-hoc signed only.
