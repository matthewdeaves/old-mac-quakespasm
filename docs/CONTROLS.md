# QuakeSpasm controls (default layout)

These are the controls a fresh install gives you, with your own `id1/PAK0.PAK`
and no existing `config.cfg`. They come from the engine's built-in
`default.cfg` (`Quake/default_cfg.h`, mirrored in `Misc/qs_pak/default.cfg`).
Rebind in Options > Controls; changes persist in `id1/config.cfg`.

| Action | Keys |
|---|---|
| Move forward / back | W / S, UP / DOWN arrows |
| Strafe left / right | A / D, LEFT / RIGHT arrows, `,` / `.` |
| Jump (swim up) | SPACE |
| Crouch (swim down) | C |
| Fire | MOUSE1, CTRL |
| Alt / jump | MOUSE2 (+jump) |
| Run | SHIFT |
| Mouse look | always on (`+mlook`), not inverted, sensitivity 3 |
| Weapons | 1-8, mouse wheel (next/previous), `/` |
| Scores | TAB |
| Chat | T |
| Menu | ESC |
| Console | ` or ~ |
| Screenshot to Desktop | F12 |
| Quick save / load | F6 / F9 |

Self-healing: if `config.cfg` is ever saved without a forward key, the engine
re-applies the default binds at the next launch (`qs_ensurebinds`).
