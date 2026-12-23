# Quake for old Macs

![A grunt in Quake, on a G4 Mac mini](docs/images/readme/quake-1.jpg)

Quake for PowerPC, Intel and Apple Silicon Macs, from Mac OS X 10.3.9 Panther to today's macOS. It is one app built on [QuakeSpasm](https://github.com/sezero/quakespasm), and it picks settings to suit the Mac it is running on.

## Download

**[Get the latest release](https://github.com/matthewdeaves/old-mac-quakespasm/releases/latest)** and pick `QuakeSpasm-<version>-Classic-Mac.dmg`.

The one disk image works on every Mac listed below. It is signed and notarised by Apple, so it opens normally on new Macs too.

## Which Macs

| Mac | System |
|---|---|
| PowerPC G3, G4 and G5 | Mac OS X 10.3.9 or later |
| 32-bit Intel (Core Solo, Core Duo) | Mac OS X 10.4 or later |
| 64-bit Intel | Mac OS X 10.6 or later |
| Apple Silicon (M1 and later) | macOS 11 or later |

What has been tested on real Macs is in [docs/SUPPORT.md](docs/SUPPORT.md).

## Install

1. Open the disk image and drag the whole `Quakespasm` folder to Applications.
2. Copy your Quake data into the `id1` folder inside it: `pak0.pak`, and `pak1.pak` if you own the full game. File names must be lower case.
3. Open `Quakespasm.app`.

The game data is not included. The shareware `pak0.pak` works, and the full game is sold on Steam and GOG.

## Screenshots

<table>
<tr>
<td width="50%"><img src="docs/images/readme/quake-5.jpg" alt="Intel Mac mini"><br>Intel Mac mini</td>
<td width="50%"><img src="docs/images/readme/quake-2.jpg" alt="Power Mac G4"><br>Power Mac G4</td>
</tr>
<tr>
<td width="50%"><img src="docs/images/readme/quake-7.jpg" alt="Intel Mac mini"><br>Intel Mac mini</td>
<td width="50%"><img src="docs/images/readme/quake-3.jpg" alt="Intel Mac mini"><br>Intel Mac mini</td>
</tr>
<tr>
<td width="50%"><img src="docs/images/readme/quake-4.jpg" alt="Intel Mac mini"><br>Intel Mac mini</td>
<td width="50%"><img src="docs/images/readme/quake-menu.jpg" alt="Intel Mac mini, OS X Lion"><br>Intel Mac mini, OS X Lion</td>
</tr>
</table>

## Controls

| Action | Keys |
|---|---|
| Move and strafe | W A S D |
| Look | Mouse |
| Fire | Left mouse button, Ctrl |
| Jump | Space, right mouse button |
| Weapons | 1 to 8, mouse wheel |
| Quick save, quick load | F6, F9 |
| Menu, console | Esc, `` ` `` |

You can change these in Options > Controls. The full list is in [docs/CONTROLS.md](docs/CONTROLS.md).

The game starts full screen at your desktop's resolution, or 800x600 on a G3.

## Multiplayer

Find games with the built-in server browser. There is also a Linux server to run your own: see [server/README.md](server/README.md) before you put one on the internet.

## Building it yourself

Start with [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md), then [docs/TOOLCHAIN.md](docs/TOOLCHAIN.md) and [docs/RELEASE.md](docs/RELEASE.md).

## Licence and credits

GPL-2.0 or later, the same as QuakeSpasm: see [LICENSE.txt](LICENSE.txt). Thanks to id Software, John Fitzgibbons (FitzQuake) and the [QuakeSpasm developers](https://github.com/sezero/quakespasm). The app includes SDL 1.2.15 (LGPL-2.1) and, for Apple Silicon, SDL 2.32.4 (zlib licence).

## More games for old Macs

[Quake II](https://github.com/matthewdeaves/old-mac-quake2), [Quake III Arena](https://github.com/matthewdeaves/old-mac-quake3), [Half-Life](https://github.com/matthewdeaves/old-mac-half-life-1), [Marathon](https://github.com/matthewdeaves/alephone)
