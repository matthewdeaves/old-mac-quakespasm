# QuakeSpasm: old-Mac port

[QuakeSpasm](https://github.com/sezero/quakespasm), the NetQuake engine, as one app for PowerPC, Intel and Apple Silicon Macs, from Mac OS X 10.3.9 Panther to current macOS. On start it reads the Mac model (`sysctl hw.model`) and applies per-machine settings; every setting is a runtime cvar.

## Latest release

[Latest release](https://github.com/matthewdeaves/old-mac-quakespasm/releases/latest), disk image `QuakeSpasm-<version>-Classic-Mac.dmg`. One DMG covers every supported Mac.

From 1.15.25 the app is signed with a Developer ID and notarised by Apple. Earlier releases are ad-hoc signed only.

## Supported Macs

The app is one binary with a slice per CPU family. The CPU alone selects the slice, so a Mac whose OS is older than its slice needs will not launch it.

| CPU | Slice | OS needed |
|---|---|---|
| G3 | `ppc750` | Mac OS X 10.3.9 or later |
| G4 | `ppc7400` (AltiVec) | Mac OS X 10.3.9 or later |
| G5 | `ppc970` | Mac OS X 10.3.9 or later |
| Intel 32-bit (Core Solo / Duo) | `i386` | Mac OS X 10.4 or later |
| Intel 64-bit | `x86_64` | Mac OS X 10.6 or later |
| Apple Silicon | `arm64` | macOS 11 or later |

The 32-bit Intel slice has not been run on hardware. A G4 on Panther has not been run on hardware.

On the GeForce 9400, the GLSL alias-model renderer is off by default because it caused GPU faults and could panic the Mac; `-glslalias` turns it on.

## Game data

Your own Quake data goes in `Quakespasm/id1/` (lower case), named exactly:

- `pak0.pak` (shareware or registered)
- `pak1.pak` (registered only)

No game data is in the DMG. Registered Quake is sold on Steam and GOG.

## Install

1. Open the DMG and drag the whole `Quakespasm` folder (not only the `.app`) to `/Applications`. It holds `Quakespasm.app`, `quakespasm.pak`, an empty `id1/` and `Fix Launch Problems.command`.
2. Put the game data in its `id1/` folder.
3. Double-click `Quakespasm.app`.

If the game shows `couldn't load gfx.wad` or does not open on macOS 10.12 or later, App Translocation is hiding `id1/`. Right-click `Fix Launch Problems.command` and choose Open, once, then start the app again. The manual equivalent, run inside the folder, is `xattr -dr com.apple.quarantine .`. Not needed before 10.12.

If you keep the folder on the Desktop, macOS asks for folder access on each launch of an app it cannot identify consistently; `/Applications` avoids the prompt.

## Controls and fullscreen

| Action | Keys |
|---|---|
| Move | W / S, UP / DOWN |
| Strafe | A / D, LEFT / RIGHT, `,` / `.` |
| Jump (swim up) | SPACE |
| Crouch (swim down) | C |
| Run | SHIFT |
| Fire | MOUSE1, CTRL |
| Jump | MOUSE2 |
| Weapons | 1-8, mouse wheel, `/` |
| Scores / chat | TAB / T |
| Menu / console | ESC / `` ` `` or `~` |
| Quick save / load | F6 / F9 |
| Screenshot | F12 |

Mouse look is always on, not inverted, sensitivity 3. Rebind in Options > Controls; changes are saved to `id1/config.cfg`. The full list is in [`docs/CONTROLS.md`](docs/CONTROLS.md).

The game starts fullscreen at the desktop's current resolution, without a display mode switch. The exception is the G3, which starts at 800x600. On a G3 or G5 the video mode is locked: to play windowed, change it in Options and restart.

## Multiplayer and Linux server

The in-game server browser queries DPMaster. In-protocol map download exists and is off by default (`allow_download 0`).

A headless Linux dedicated server (x86_64 and aarch64, glibc 2.31 or newer) is built from the same tree and released separately as `server-v*`. It ships no game data. NetQuake has no password and no rcon, so read [`server/README.md`](server/README.md) before exposing it.

## Build

Build with `Quake/Makefile.darwin`, not the Xcode project. See [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md), [`docs/TOOLCHAIN.md`](docs/TOOLCHAIN.md) and [`docs/RELEASE.md`](docs/RELEASE.md).

## License

GPL-2.0-or-later, inherited from upstream QuakeSpasm; see [`LICENSE.txt`](LICENSE.txt). Credit: id Software, John Fitzgibbons (FitzQuake), and the [QuakeSpasm developers](https://github.com/sezero/quakespasm). Bundled SDL 1.2.15 is LGPL-2.1; the SDL2 2.32.4 build (arm64 only) is zlib.

Sister ports: [Quake II](https://github.com/matthewdeaves/old-mac-quake2), [Quake III Arena](https://github.com/matthewdeaves/old-mac-quake3).
