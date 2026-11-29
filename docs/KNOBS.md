# Toggleable knobs inventory

Inventory of every runtime cvar and launch flag by feature area (AltiVec opt-outs, ATI/R300, video-mode lock, visual cvars, MSAA, lightstyles, surface batcher, decals, network). Find a
knob with `grep -n <name> docs/KNOBS.md`, list sections with `grep -n '^## ' docs/KNOBS.md`, then `sed -n` one section. Per-machine defaults are in
`scripts/bundle/autoexec-<machine>.cfg`. Every per-target visual or perf decision shipped to date can be flipped without a rebuild, most via cvars, some via a launch-time `-flag` parsed
in the relevant `*_Init`. Why that is a hard requirement, and how a split result gets gated rather than dropped: ADR 0008. Per-machine shipping defaults live in
`scripts/bundle/autoexec-<machine>.cfg`. Updated 2026-06-06.

## AltiVec phase opt-outs (cmdline: G4 only, `-flag` to disable)

| Flag             | Phase  | Default     | What it gates                                  | File parsed |
|------------------|--------|-------------|------------------------------------------------|-------------|
| `-noaltivec-snd` | 4.2    | enabled     | 16-bit sound mixer (`SND_PaintChannelFrom16`)  | `snd_dma.c` `S_Init` |
| `-noaltivec-lm`  | 4.4    | **enabled** (v8.1 flipped 2026-05-10) | Lightmap compose loop (`R_BuildLightMap`). Was opt-in until v8.1; round v3 retest 2026-05-08 reclassified as net-zero (not regressed) so the conservative default became defeating-the-point. v8.1 made it the G4 default, pass `-noaltivec-lm` to disable. The legacy `-altivec-lm` remains as a backward-compat no-op. | `gl_rmisc.c` `R_Init` |
| `-noaltivec-mip` | 4.5    | enabled     | Mipmap chain build (`TexMgr_MipMap{W,H}`), load-time only | `gl_texmgr.c` `TexMgr_Init` |
| `-noaltivec-dlights` | §14.3 item 4 | **enabled** (v8.1 flipped 2026-05-10) | Per-texel attenuation in `R_AddDynamicLights`. Was opt-in until v8.1; round v3 retest 2026-05-08 confirmed neutral. Flipped to default-enabled alongside `-noaltivec-lm`. The legacy `-altivec-dlights` remains as a backward-compat no-op. | `gl_rmisc.c` `R_Init` |

## Diagnostics (cmdline + cvar: both targets)

| Flag/cvar      | Phase | Default | What it does |
|----------------|-------|---------|--------------|
| `-perfprint` (cmdline) / `gl_perfprint` (cvar) | 7 | 0 (silent) | Per-region renderer timing every 60 frames, see Quake/gl_perfprint.h for region list |

## iMac G5 / ATI R300 knobs (cmdline + cvar)

| Flag/cvar | Default | What it does | File |
|-----------|---------|--------------|------|
| `-atigl` (cmdline) | off | **Override** the ATI R300 GL-1.x gate (ADR 0007). Re-enables the full GL 2.0 path for A/B retesting, **expect a wedge**. | `gl_vidsdl.c` `GL_CheckExtensions` |
| `vid_desktopfullscreen` (cvar) | 0 | When 1, fullscreen uses the captured desktop resolution and depth: a same-mode display CAPTURE, not a mode SWITCH (ADR 0007). Auto-selects each panel's native max res (17" iMac G5 1440x900, 20" 1680x1050) with no per-model hard-coding. Set to 1 in `autoexec-ppc970.cfg` (all G5s). Engine-default 0 so external-display machines keep their tuned fixed res. | `gl_vidsdl.c` `VID_SetMode` |

The R300 gate makes the existing `-noglsl -novbo -notexturenpot -nowarpmipmaps` switches redundant on these cards (the gate already skips all four), but they remain available for finer A/B.

## GeForce 9400 knob (cmdline, 2026-09-23)

| Flag | Default | What it does | File |
|------|---------|--------------|------|
| `-glslalias` | off on GL_RENDERER "GeForce 9400" | Forces the GLSL alias-model path back on. That path makes this GPU log NVDA channel exceptions and, on a second launch, kernel panics (old-mac-quake2#84). `-noglslalias` turns it off anywhere. | `gl_vidsdl.c` |

## Companion feed (cvar: all targets, 2026-09-22)

| Cvar | Default | What it does | File |
|------|---------|--------------|------|
| `watch_enable` | 0 (off) | Master switch for the watchlink UDP feed to the iPhone/Apple Watch companion. Set `1` in `id1/config.cfg` or the console. Bundle cfgs carry it commented out and must not set it, because they run after `config.cfg`. See `docs/WATCHLINK.md`. | `Quake/cl_watchlink.c` |

## Video-mode lock for fragile-GPU machines (cmdline/console: 2026-05-31)

| Flag/cvar | Default | What it does | File |
|-----------|---------|--------------|------|
| `vid_lock` (command) | applied on G3 + G5 | Freezes the current video mode: `vid_restart`, `vid_test`, alt-enter (`VID_Toggle`) and the video-menu resolution/bpp/rate items all become **inert** until `vid_unlock`. Last line of `autoexec-ppc750.cfg` and `autoexec-ppc970.cfg`, after the boot `vid_restart`. Upstream only locked internally during gamedir changes; this port exposes it as a console command. ADR 0007. | `gl_vidsdl.c` `VID_Lock` |
| `vid_unlock` (command) |, | Re-enables in-game mode switching (upstream command). Type it at the console on a G3/G5 if you know your GPU tolerates a mode switch (e.g. a GeForce-equipped Power Mac G5 tower), then `vid_width N; vid_height M; vid_restart`. | `gl_vidsdl.c` `VID_Unlock` |

The lock sticks only on a real `.app` launch, by boot order (ADR 0006); on a bench run the staged `vid_lock` is cleared, so benching and `-width`/`-height` overrides are unaffected. The G4 and Intel slices are NOT locked, their GPUs switch modes fine.

## Visual cvars (runtime: set in per-machine autoexec)

Per-machine configs live at
`scripts/bundle/autoexec-{powermac1-1,powermac3-1,powermac3-5,powermac10-1,macmini2-1,imac19-1}.cfg`.

| Cvar                    | G3 default | G4 default | Lion default | Notes |
|-------------------------|------------|------------|--------------|-------|
| `r_oldwater`            | 1 (classic warp) | 0 (new shader) | (engine default) | G3 set 1 because Rage 128 R128 has a refraction bug at 640 with new shader; G4 has the headroom. Phase 0 + Round v2 epilogue. |
| `r_particles`           | 2          | (default 1) | (default)    | G3 reduced particle quality. Phase 0. |
| `gl_texture_anisotropy` | 2 (v1.5; silent no-op on R128 driver) | 8 | (default) | G4 anisotropic filtering. Phase 0. G3 set defensively in case a future driver build exposes the ext (qconsole confirms `texture_filter_anisotropic not supported` on current Panther driver). |
| `r_shadows`             | (default 0) | 1           | (default)    | G4 alias drop-shadow. §13.6, costs -11% but stays > 60 fps. Defensively re-cleared in autoexec because CVAR_ARCHIVE makes a stale `1` from any past session sticky. |
| `gl_texturemode`        | (default GL_LINEAR_MIPMAP_NEAREST) | `GL_LINEAR_MIPMAP_LINEAR` (trilinear) | (default) | G4 trilinear pairs with anisotropy 8. §13.6. |
| `r_shadow_distance`     | (default 0 = unlimited) | 512 | 512 | Pass C HIGH (Round v3 Task #10): elide shadow draws past N units from viewer. Engine default 0 preserves upstream; G4 sets 512 for ~4-7% on dlight-heavy demos. Lion mirror added Round v5 wrap pass 2 (2026-05-09) to free GMA 950 fillrate on demo3 1024 (was fillrate-bound at 44.90 fps with shadows + trilinear + aniso). Squared compare in `R_DrawShadows`. **iMac G5 (#69, 2026-09-25):** raised to 0 (unlimited), overriding the ppc970 baseline's 512 in `autoexec-ppc970-native-res.cfg` — same-session A/B, demo3 1024 (native 1440x900): 87.55 fps both ways, zero measured cost at this class's ~3.5x floor margin. Scoped to iMac G5 only; the ppc970-baseline G5 towers (G5/G5/G5/Quad G5/Quad G5) have no A/B data and stay at 512. |
| `gl_texture_lodbias`    | (default 0)            | -1.5         | 0            | Round v4 Task #20: bias the diffuse-texture mipmap LOD selection. User reported soft mips on G4 / Radeon 9000 distant brick walls; Lion / GMA 950 unaffected on the same engine. Negative pulls sharper mip chains. Wired via `glTexEnvf(GL_TEXTURE_FILTER_CONTROL_EXT, GL_TEXTURE_LOD_BIAS_EXT, …)` in `gl_texmgr.c`. Inert if neither GL 1.4 nor `EXT_texture_lod_bias` is present (R128 falls back silently). |
| `r_dynamic_distance`    | 768                    | (default 0)  | (default 0)  | Round v5 B1: elide dlight BSP-mark + surface-reblend pass past N units from viewer. R128 has no fragment-shader dlight path, so each dlight = full extra GPU pass per touched surface. G3 GPU-bound regime ⇒ removing GPU work is the only fps lever. G4/Lion left at 0 = unlimited (they have headroom). Squared compare in `R_PushDlights`. Headline G3 lever, expect +5–15% on demo3 (dlight-heavy). |
| `r_wateralpha`          | 0.6                    | 0.6 (all 3)  | 0.6          | Round v5 wrap pass 2 (2026-05-09): plain water translucency. Same path as the existing `r_lavaalpha`/`r_telealpha`/`r_slimealpha` 0.6 family, see-through liquid surfaces. On classic-warp targets (G3/G4/Lion mini) goes through the `R_DrawTextureChains_Water` `R_OldWaterEffective()` branch; on shader-water targets (PowerMac3,5/PowerMac10,1) goes through the GLSL alpha uniform. Negligible cost across all targets. |
| `r_lavaalpha` / `r_telealpha` / `r_slimealpha` | (default 1.0 = opaque) | 0.6 (all 3) | 0.6 | Round v5 wrap enabled these across PowerMac1,1 + 3 G4s + Lion mini. Round v8 bisect (2026-05-10) on PowerMac1,1 demo3 1024 (e1m6, lava-heavy): `r_lavaalpha 0.6` **alone** drops 19.65 → 14.40 fps, **−26%**, below the 20-fps floor; tele + slime together also regressed. Dropped on G3 only; `r_wateralpha 0.6` kept there. G4 trio + Lion + iMac keep all four. ADR 0008. |
| `gl_clear`              | 0 | 0 (PowerMac3,5 + G4 mini only, PowerMac3,1 stays at 1) | 0 | Round v5 wrap pass 3 (2026-05-09): skip per-frame backbuffer clear. Quake's world+sky covers 100% of the screen so the clear is a redundant fillrate-bound write. Wins: PowerMac1,1 +4.7%, Lion mini +3.5%, PowerMac3,5 +7.1%, G4 mini +9.3% on demo3 1024. **PowerMac3,1 regresses -2.1%** (GeForce2 MX driver quirk, no-clear path is slower than the explicit clear), so PowerMac3,1 stays at engine default 1. Visually verified clean on PowerMac1,1 e1m1 (sky + water, no ghosting at sky edges, no garbage artifacts). |

## Round v8 lightmap + multitex hygiene knobs (2026-05-10)

| Knob                     | Type    | Default | What it gates                                                    | File parsed |
|--------------------------|---------|---------|------------------------------------------------------------------|-------------|
| `gl_lightmap_subrect`    | cvar (CVAR_ARCHIVE) | 1 (on) | **Round v8 item 1, subrect lightmap upload.** Pre-v8 the per-frame `glTexSubImage2D` in `R_UploadLightmap` ignored the dirty rect's `l`/`w` and uploaded the full LMBLOCK_WIDTH (256-pixel) row regardless of the actual touched extent. Honoring `rectchange.l/w` plus `glPixelStorei(GL_UNPACK_ROW_LENGTH, LMBLOCK_WIDTH)` cuts upload bytes by ~16× for typical 16×16 dlight touches. Visually identical (same pixel data, narrower frame). G3-headline lever, pure AGP bandwidth win exactly where R128 is bottlenecked. | `gl_rmisc.c` `R_Init` |
| `-nomtexhoist`           | cmdline | enabled | **Round v8 item 2, multitex enable/disable hoist.** Default-on path enables TMU1 once before `R_DrawTextureChains_Multitexture`'s texture loop and disables it once after, instead of toggling per chain (~30-50× per frame in pre-v8). Hygiene cleanup; sub-1% on R128 (driver shrugs at no-op enables). Pass `-nomtexhoist` to revert to per-chain toggles. | `gl_rmisc.c` `R_Init` |
| `-nodirtylmlist`         | cmdline | enabled | **Round v8 item 3, dirty-lightmap list.** Default-on path tracks dirty lightmap indices in an int[] populated at the modified-edge in `R_RenderDynamicLightmaps` so `R_UploadLightmaps` walks only dirty entries instead of all `lightmap_count`. Sub-1% on G3 (pre-v8 walk is L1-resident). Pass `-nodirtylmlist` to revert to the linear walk. | `gl_rmisc.c` `R_Init` |
| `-nolmunroll`            | cmdline | enabled | **Round v8 item 4, 2-texel scalar unroll in `R_BuildLightMap`.** G3-only relevant (G4 takes the `__ALTIVEC__` path when not opt-out). Batches 6 byte loads ahead of 6 mul-adds to expose ILP to PPC 750's integer pipeline. Up to ~2% best case on dlight-heavy demos. Pass `-nolmunroll` to revert to the per-texel form. | `gl_rmisc.c` `R_Init` |

## Round v11 alias state-cache knob (2026-05-11)

| Knob | Type | Default | What it gates | File |
|------|------|---------|---------------|------|
| `gl_aliasstate_cache` | cvar (CVAR_ARCHIVE) | 1 (on) on G4/Lion/iMac slices; **compile-time excluded on G3 ppc750 slice** via `QS_DISABLE_ALIAS_STATE_CACHE` in `r_alias.c` | **Round v11, per-frame GL state cache in `R_DrawAliasModel`.** Intercepts `glTexEnvf(GL_TEXTURE_ENV_MODE, ...)`, `glDepthMask`, and `glEnable/Disable(GL_BLEND)` and no-ops calls that match the cached value. `R_DrawAliasModel` is the hottest state-change site in the engine (~50 calls per alias entity in default config, ~46 of which the cache helpers wrap); each case path's explicit "reset to REPLACE/TRUE/disable" at the end of its block is followed by the function-end cleanup label re-emitting the same defensive resets. The cache catches the cleanup-line redundancy and the rare adjacent same-value calls across case paths. TexEnvMode is tracked per-active-TMU (via `mtexenabled`) so multitex paths cache correctly. Same-session A/B bench data: PowerMac3,1 +31.5%, PowerMac3,5 +38.1%, G4 mini +44.9%, Lion mini +21.2%, 2019 iMac +16.0%, **PowerMac1,1 −4.1%** (the regression that drives the compile-time exclusion on G3). Reset once per frame from `R_RenderScene` (`gl_rmain.c:1126`). Cvar registered conditionally in `gl_rmisc.c` `R_Init`. | `r_alias.c`, `gl_rmain.c`, `gl_rmisc.c` |

## v1.5 Q2-borrow round (2026-05-24)

| Knob | Type | Default | What it gates | File |
|------|------|---------|---------------|------|
| `gl_fog` | cvar (CVAR_ARCHIVE) | 0 (off) | **Cvar-driven default fog** for maps that don't ship `_fog` in worldspawn. When enabled and the loaded map has no fog AND nobody has typed `fog <args>` this map, the engine uses `gl_fog_density` / `gl_fog_red` / `gl_fog_green` / `gl_fog_blue` (also CVAR_ARCHIVE, defaults `0.05 / 0.3 / 0.3 / 0.3`). Map-shipped fog and the `fog` console command always win when present; `fog 0` from console truly disables (tracked via `fog_explicit` flag reset on map load). Adapted from yquake2-ppc commit `c3d1de3`. | `gl_fog.c` `Fog_Init` |
| `r_waterwarp` | cvar (was `CVAR_NONE` → `CVAR_ARCHIVE`) | 1 (full magnitude) | Underwater FOV sine-wobble. Now doubles as a magnitude scale (clamped 0..1): `r_waterwarp 0.5` halves the wobble, `0` disables. Formula matches the original FitzQuake effect at the default value. Persistence flip lets per-machine autoexec dial it down without rebuild. | `gl_warp.c`, `gl_rmain.c` |

## Framebuffer depth + MSAA per-machine (2026-05-29: code-review cheap wins)

| Knob | Type | Per-machine default | What it gates | File |
|------|------|---------------------|---------------|------|
| `vid_bpp` | cvar (CVAR_ARCHIVE) | **32** PowerMac3,5 + 2019 iMac; **16** (engine default) everywhere else | Colour depth, but really the depth/stencil allocation: `vid_bpp 16` → 16-bit z-buffer + **0 stencil** (so `r_shadows`' stencil self-intersection mask is inert, `gl_rmain.c:1081`, `if (gl_stencilbits)`); `vid_bpp 32` → 24-bit z-buffer + 8-bit stencil. 32 on PowerMac3,5 (Radeon 9000, verified, ~3%, holds the 60 floor) and 2019 iMac (Radeon Pro 580X, verified on real hardware 2026-09-25 — the "unverified, machine offline" note here was stale, see #69). **NOT** on G4 mini, nor on the fillrate-bound G3 / PowerMac3,1 / Lion mini. Needs a boot `vid_restart` in the per-machine autoexec to apply (VID_Init runs before the autoexec). ADR 0007. | `scripts/bundle/autoexec-{powermac3-5,imac19-1}.cfg` |
| `vid_fsaa` | cvar (CVAR_ARCHIVE) | **8** 2019 iMac, **4** PowerMac3,5; 0 elsewhere | MSAA sample count. 2019 iMac (Radeon Pro 580X) and PowerMac3,5 (Radeon 9000) get it; the PPC GPUs lack `ARB_multisample` (PowerMac3,1's GeForce2 MX, the G3's Rage 128) or are fillrate-bound near floor (G4 mini's Radeon 9200, Lion mini's GMA950). **Two required engine fixes, both real bugs found on real hardware, not routed around:** (1) `VID_Restart` (gl_vidsdl.c) re-reads the file-scope `fsaa` global from `vid_fsaa` before `VID_SetMode` — upstream only ever set it in `VID_Init` / the `-fsaa` cmdline path, so a live restart kept the stale value. (2) **#69 round, 2026-09-28:** `vid_fsaa`'s own cvar callback (`VID_FSAA_f`) only printed a warning and, unlike every other `vid_*` cvar (which use `VID_Changed_f`), never set `vid_changed = true` — so `VID_Restart`'s own `if (vid_locked \|\| !vid_changed) return;` guard silently skipped the restart whenever `vid_fsaa` was the only thing that changed (e.g. `vid_bpp` already archived at its target value from a prior launch, which is exactly PowerMac3,5's normal state and is why the 2019 iMac verification on 2026-09-25 didn't catch this — `vid_bpp` changed in that same launch too, legitimately setting `vid_changed` and masking the missing callback). Fixed by also setting `vid_changed = true` in `VID_FSAA_f`. Verified via two sequential **production-launch** runs (the actual `QS_ExecConfigFromBundle` + post-`vid_unlock` path real players and `smoke-dmg.sh` use, NOT `bench.sh`'s `-noarchautoexec`-staged path, which skips `QS_ExecConfigFromBundle` and applies the machine cfg's `vid_restart` while still `vid_locked` — see the `bench.sh`-methodology-gap comment at `gl_vidsdl.c` ~780-800): first launch shows `0x FSAA` then a live restart correctly picks up `4x FSAA`, archives it to `config.cfg`; second launch shows `4x FSAA` from the very first mode creation. Inert where `vid_fsaa` is 0. | `gl_vidsdl.c` `VID_Restart`, `VID_FSAA_f`; `scripts/bundle/autoexec-{imac19-1,powermac3-5}.cfg` |

**PowerMac3,5 `vid_fsaa` A/B, #69, 2026-09-28 — measured and shipped.** Fresh
same-session baseline (the ticket's stale 63.6-63.8 fps table entry predates
`vid_desktopfullscreen`, so real current margin is ~1.46x floor, not ~2.5x):
demo3 1024 (rendered at desktop 1680x1050) 36.45 fps. 2x FSAA: 36.95 fps
(confirmed applied via qconsole.log "2x FSAA initialized", not a no-op) —
free, within noise. 4x FSAA: 43.30 fps same-session, 45.1 fps on a clean
production-launch re-check — also free, no measurable cost at either level
on this 733 MHz G4 (CPU-bound at this workload, not fillrate-bound, unlike
the G5's R300 which cost -40.8% at 2x). Shipped 4x, the highest level
tested; every leg here clears the 25 fps floor by >=1.46x. See the
`vid_fsaa` row above for the real engine bug this uncovered and fixed.

**iMac G5 A/B, #69, 2026-09-25 — measured, NOT shipped.** Tested via the
boot-time `-fsaa N` cmdline flag (`COM_CheckParm`, `gl_vidsdl.c` ~2285), which
applies at the SAME one-shot mode creation `-width`/`-height` use — never a
live `vid_restart` mid-session, so it doesn't touch the R300 live-mode-switch
hazard `vid_lock` exists for (ADR 0007). Machine confirmed responsive after
each run. Results, demo3 1024 (native 1440x900), vs the 87.55 fps baseline:
2x = 51.85 fps median (**-40.8%**, still 2.07x the 25 fps floor); 4x = 31.9
fps single-run (**-63.6%**, only 1.28x the floor — too close given demo3 is
already this port's heaviest demo, not shipped). 2x clears the floor with
real margin but at a much steeper cost than any other G5 knob shipped so far
(for comparison, G4's `r_shadows` was called out as expensive at -11%).
**Not shipped as the autoexec default**, for a second reason beyond cost:
`autoexec-ppc970-native-res.cfg` (the per-machine overlay) loads AFTER the ppc970
baseline's own boot-time `vid_restart` + `vid_lock` (`autoexec-ppc970.cfg`
lines ~82/117), so a `vid_fsaa` cvar set in the overlay cannot trigger its
own restart to take visual effect on a fresh deploy the way `-fsaa` did in
this test — verifying whether a real player's *second* launch would pick it
up via the CVAR_ARCHIVE config.cfg round-trip (like `vid_width`/`vid_height`
does on G3) is unverified engineering, not just an A/B call, and out of
scope for this pass. Open question, not re-proposable as a quick cvar flip
without resolving it first.

## Smooth lightstyle interpolation (2026-05-29: code-review finding #5)

`r_lerplightstyles` (cvar, CVAR_ARCHIVE, default 0) interpolates the 10 Hz
lightstyle step in `R_AnimateLight` (`gl_rlight.c`) so torches / pulsing
lights ramp smoothly instead of stepping. Deliberate hard flicker
(fluorescent buzz, strobes) is preserved by an engine guard: steps larger
than `R_LERPLIGHT_MAXDELTA` (8, in a..z units) are kept sharp. Costs a
per-frame lightmap rebuild on every surface touching an animated style
(`d_lightstylevalue` changes every frame instead of every 0.1 s,
`r_brush.c:494` cached_light compare), so it's enabled only where the GPU
has bandwidth headroom: **on** PowerMac3,5 / G4 mini / 2019 iMac / **Lion mini**
autoexec, **off** (defensive 0) in the ppc7400 / ppc970 / x86_64 / ppc750
baselines so it never drifts onto PowerMac3,1 / iMac G5 / G3. Same-session A/B
2026-05-29: PowerMac3,5 demo2 1024 62.9 vs 63.5 / demo3 61.4 vs 62.5 (~1.5%,
holds 60 floor); G4 mini within noise (~0%). Registered in `gl_rmisc.c` `R_Init`.

**#69 round, 2026-09-25:** Lion mini (Lion, GMA 950 + Core 2 Duo) same-session
A/B, demo3 (rendered at desktop 1920x1080): **44.35 fps both ways**, identical
per-run numbers (44.3/44.4/44.3) — zero measurable cost. Lion is CPU-strong /
fillrate-weak, the opposite of the constraint that keeps this off elsewhere, so
this is a free win; shipped `r_lerplightstyles 1` in `autoexec-macmini2-1.cfg`.
PowerMac1,1 (G3) same-session A/B, demo3 800x600, tested post-v1.15.19-install:
29.40 fps off vs 27.80 fps on (median of runs 2,3) — a directional ~5% cost,
consistent with the existing "no fillrate for per-frame lightmap rebuilds"
reasoning. G3 sits at the tightest floor margin (~1.5x) of any class, so this
stayed off rather than shipping a borderline-negative result; recorded as
tested, not re-proposable without new evidence (`autoexec-ppc750.cfg`).

## G3 client-array brush pool (2026-05-29: code-review finding #4)

`-g3clbrush` (cmdline, G3/Rage128 only, inert where `gl_apple_var_able`)
builds the same contiguous brush-vert pool the G4/Lion VAR path uses, but
in plain application memory (no `APPLE_vertex_array_range` registration),
so the world multitexture pass binds vertex/texcoord pointers ONCE at the
pool base and issues one `glDrawArrays(var_firstvert)` per surface instead
of the legacy per-vertex `glBegin` trampoline (`R_DrawTextureChains_Multi`
else branch, `r_world.c`). Shares the `BMODEL_POOL_LIVE` predicate +
build/delete path with the VAR pool; only the APPLE range registration is
gated to VAR mode (`r_brush.c`). **Default OFF.** Same-session PowerMac1,1
A/B 2026-05-29: NET-NEUTRAL at 800×600 (demo1 27.90→27.85, demo3
30.05→30.05), G3 is GPU/fillrate-bound so removing CPU draw-dispatch
frees headroom without moving fps. Notably NOT a regression (the bind-once
design avoided the MISTAKES.md Phase 1.1c −3–4% client-array regression).
Kept as an inert lever for a future less-GPU-bound G-class target (e.g. a
G4/nVidia or faster-GPU machine running the ppc750 slice). Parsed in
`gl_vidsdl.c` `GL_CheckExtensions`.

## gl_surfbatch: GL1 indexed surface batcher (experiment, 2026-05-31)

`gl_surfbatch` (cvar, CVAR_ARCHIVE, **default 0 / OFF**) coalesces consecutive
same-lightmap world surfaces in `R_DrawTextureChains_Multitexture` into a single
`glDrawElements(GL_TRIANGLES)` instead of one `glDrawArrays` (or, on the poolless
default, one per-vertex `glBegin`) per surface. It is the **fixed-function
back-port** of the Q2 sister port's `gl_groupdraw`, and of the batcher QuakeSpasm
already has but only on the GLSL/VBO path that never runs on this PPC hardware
(`R_BatchSurface`/`R_FlushBatch`, locked behind `r_world_program != 0`). When on,
it auto-builds the same plain client-memory brush-vert pool the **G3 client-array
brush pool** lever above (`-g3clbrush`) uses, extends `BMODEL_POOL_LIVE` +
`GL_BuildBModelVAR` to honour the cvar, on every arch, **never** the
`APPLE_vertex_array_range` VRAM path (VAR is measured net-negative), then indexes
it by `s->var_firstvert` (reusing `R_TriangleIndicesForSurf` via a base-param
variant + `R_FlushBatch`). Effective at map load (the pool is built in
`R_NewMap`); A/B via separate launches, which is how `bench.sh` runs anyway.

**Tested across the whole live fleet 2026-05-31, same-warm-machine A/B (median
run2,3):**

| Machine | GPU | Scene | `gl_surfbatch` 0 → 1 | Delta |
|---------|-----|-------|----------------------|-------|
| PowerMac1,1 (G3) | Rage 128 | demo2 640×480 | 34.15 → 32.50 | **−4.8%** |
| PowerMac1,1 (G3) | Rage 128 | demo1 640×480 | 35.20 → 35.15 | neutral |
| G4 mini (G4) | Radeon 9200 | demo2 1024×768 | 40.90 → 41.00 | neutral |
| G4 mini (G4) | Radeon 9200 | demo1 640×480 | ~90 → ~90 | neutral |
| Lion mini (Lion) | GMA 950 | demo1 640×480 | 171.80 → 164.55 | **−4.2%** |
| Lion mini (Lion) | GMA 950 | demo2 640×480 | 127.50 → 127.75 | neutral |
| Lion mini (Lion) | GMA 950 | demo2 1024×768 | 39.40 → 40.50 | neutral |
| iMac G5 (G5) | Radeon 9600 | demo1 1440×900 | 100.65 → 101.05 | neutral |

**Verdict: no machine wins; G3 + Lion regress slightly, G4 + G5 neutral.** The
Rage 128's immediate-mode `glBegin` fast path beats indexed `glDrawElements` over
an un-cached client pool, and draw-call coalescing doesn't reclaim enough to
overcome it, the same wall the Q2 `gl_groupdraw` (−3% on R128, gated off) and
QS's own Phase 1.1c client-array conversion (−3/−4% on R128, MISTAKES.md) hit. An
initial Lion mini demo2-1024 "−30%" reading was **bench noise** (retracted on
re-confirm: baseline 39.40 vs batch 40.50). Visually identical on G3 + G4 + G5
(confirmed live), so the code is correct, it just doesn't pay here.

**Kept default-OFF, correct, and fully toggleable** (OFF is byte-identical to the
shipping path, zero risk) as a parked lever for a possible future GL-1.x target
whose driver handles client-array indexed draws *well*; the GMA 950's instability
hints that weak-driver array paths can actively hurt, so don't assume a future
win. Truly modern Macs never run this path, they use the GLSL/VBO batcher.
Declared `gl_rmain.c`, registered `gl_rmisc.c`, implemented `r_world.c` +
`r_brush.c`.

## §14.3 hygiene flag

`-nowarpedarrays` falls the `R_UpdateWarpTextures` water-warp
procedural-update loop back to its pre-§14.3 glBegin/glEnd path.
Default is the new client-array path (submission-overhead reduction;
smoke neutral on standard demos because they barely exercise warp updates).

## Pass B B6 retest hatch

`-r128-cva` (G3 only, Rage 128 detection) overrides the default skip
of `glLockArraysEXT` on R128 so we can revisit whether the Phase 2.x
lightmap pipeline incidentally fixed the in-game colour-band corruption.
Default unchanged: R128 still skips Lock automatically. Parsed in
`gl_vidsdl.c` `GL_CheckExtensions`. G4/Lion are unaffected, they get
CVA Lock as before.

## Network / download (cvar: both targets)

| Cvar | Default | What it does | File |
|------|---------|--------------|------|
| `allow_download` | `0` | Master gate for DP-style in-protocol file download. `0` = off (recommended for LAN and solo play on vintage unpatched OSes; no untrusted data hits the filesystem). `1` = on, enables both client fetch and server serve. Only effective over remote connections; loopback is never offered downloads. Per-machine autoexec can opt in: `allow_download 1`. Registered in `common.c`; enforces path/extension allowlist via `COM_DownloadNameOkay` regardless of value. | `common.c` `COM_InitFilesystem` |

## ATI emissive-glow z-bias (cvar: all targets)

| Cvar | Default | What it does | File |
|------|---------|--------------|------|
| `gl_fullbright_zbias` | `0` | Fixes ATI fixed-function dropping the additive fullbright glow pass at grazing/far angles (light/lava/tech-panel emissive texels flash **black**). The base pass blacks out the emissive texels and a second additive pass adds the glow back; on R200/R300 the depth comparator rejects the equal-Z coincident fragments, so the glow drops out. Non-zero biases the glow pass toward the camera (`GL_PolygonOffset`, value = offset units) so `GL_LEQUAL` always passes, keeps the glow, unlike the old `gl_fullbrights 0` workaround. Armed per-machine: **iMac G5 `1`** (24-bit depth, replaced its `gl_fullbrights 0`), **G4 mini `2`** (16-bit depth, coarser step), **PowerMac3,5 `1`** (R200, pre-emptive). Default-off on Rage128/GeForce2/Intel (don't need it; avoids 16-bit-depth bleed-through on the G3). Bump the value if any flicker survives at distance. | `r_world.c` glow block / `gl_rmain.c` |

## Weapon damage marks / decals (2026-06-06)

World decals (bullet holes, energy scorches, explosion burns) carved out
of the BSP geometry at weapon-impact points. Ported from the sister Quake
II port's fragment clipper (`r_decals.c`). Q1 temp-entity packets carry no
surface normal, so each impact traces six cardinal axes against the world
hull (`SV_RecursiveHullCheck`) to recover the nearest surface + normal
before clipping. Textures are generated procedurally at startup (like the
particle textures), nothing ships in `id1/`. Drawn alpha-blended in
`R_RenderScene` after the opaque world/entities, before dlights, with a
camera-ward `GL_PolygonOffset` so the coplanar marks never z-fight.

| Cvar | Default | What it does | File |
|------|---------|--------------|------|
| `r_decals`     | `1` (on)  | Master on/off for the whole decal subsystem. When off, `R_SpawnDecal`/`R_DrawDecals` both early-out (the draw pass also early-outs every frame when no decal is currently live, so an idle subsystem costs only one bool scan, matters on the Tiger ATI driver which flushes the pipeline on each GL enable/disable). | `r_decals.c` |
| `r_decal_max`  | `32`      | Max simultaneous decals (FIFO-recycled). Capped at 128. Each slot owns a fixed 64-vertex window of the pool, so recycling a slot can never stomp a still-live decal's geometry. Shrinking at runtime leaves already-placed decals in slots ≥ the new cap drawing until they fade (cosmetic over-budget, not a leak). | `r_decals.c` |
| `r_decal_life` | `30`      | Seconds a decal stays fully opaque before it starts to fade. | `r_decals.c` |
| `r_decal_fade` | `5`       | Seconds the fade-out takes once life expires. `0` = pop out instantly (guarded, no divide-by-zero). | `r_decals.c` |

All four are `CVAR_ARCHIVE`. Per-machine sizing belongs in the autoexec
cfgs, e.g. drop `r_decal_max` (or `r_decals 0`) on PowerMac1,1 (Rage128
16 MB VRAM) if end-of-round bench shows the extra blended quads cost it
the 20-fps floor; bump it on 2019 iMac (Polaris) headroom.

## Hard-coded (no runtime toggle yet)

Flag if a future round wants to A/B these: Phase 1 `frsqrte` mathlib,
Phase 1.1 client vertex arrays + CVA, Phase 2.1 BGRA `8_8_8_8_REV`
lightmap upload, Phase 2.2 APPLE_client_storage, Phase 2.3
STORAGE_CACHED_APPLE per-texture hint, Phase 3.1/3.2/3.3
APPLE_vertex_array_range pool + multitex array conversion, Phase 4.1 +
4.6 alias lerp + color fuse AltiVec. Most are foundational and
bisected at landing time; not worth a runtime toggle unless a
regression is suspected. Add a `-noaltivec-lerp` (Phase 4.1 + 4.6)
follow-up if end-of-round review wants to A/B alias-side AltiVec
specifically.

## Why this matters

ADR 0008.

## Rendering and audio work reuse (2026-09-08)

These cvars default to 1 and are non-archived. Set any to 0 in the console
or with `+name 0` at launch to select its original path. No visual quality
setting is reduced. Defaults were enabled at the user's request after fleet A/B.

| Cvar | Work avoided |
|---|---|
| `gl_shadowstate` | Repeated shared GL state setup between alias shadows |
| `gl_shadowlight_reuse` | A repeated light sample at the same model origin in one scene |
| `gl_lightmap_reuse` | Recomposition of unchanged, consecutive-frame world lightmaps |
| `r_particle_cull` | Vertex preparation and drawing of fully offscreen particles |
| `r_decal_cull` | Drawing of fully offscreen decals |
| `r_decal_uvcache` | Recalculating immutable decal texture coordinates |
| `snd_filter_reuse` | Allocating supported audio filter scratch blocks |

Audio output equivalence is tested separately; the FPS timedemos use `-nosound`.
See [the plan](PERFORMANCE_PLAN.md) and benchmark experiment records for limits.
