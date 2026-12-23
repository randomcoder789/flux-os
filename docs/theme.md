# Flux theme

> UI v2 (6 presets, midnight-blue default, radius 20, flat bottom taskbar,
> soft borders, wallpaper per preset, per-app themes) is described in
> [ui-v2.md](ui-v2.md). The `flux-theme preset <name>` command switches all of
> it at once; `midnight-blue` is the default.

## Appearance

Flux looks like Rime (github.com/AndreNijman/rime-os) in spirit: a calm dark
desktop, a top bar, tiling niri and AI first. Flux keeps its own identity:
cozy, eccentric and futuristic, warm dark tones, soft glow, clean JetBrains
Mono Nerd and DejaVu type, and small playful details such as the ticking clock
face and the tiny moon in the gradient wallpaper. It is not a pixel copy of Rime.

## One theme file

The shared file is `~/.config/flux/theme.toml`. The shipped defaults are in
`theme/theme.toml` in the repository, at `/etc/skel/.config/flux/theme.toml`
and at `/usr/share/flux/theme.toml`. Edit the file by hand, use
`flux theme set`, or use **Flux Settings -> Appearance**.

When the file changes, `flux-theme` writes:

- `~/.config/flux/theme.json` for Flux Browser, Flux Office, Flux Red, Flux Files, Flux AI and Flux Settings. Each app watches this file and repaints.
- `~/.cache/rime-shell/colors.json` for the Flux shell (bar, panels, notifications, AI panel). Rime Shell already watches this file.
- `~/.config/niri/flux-theme.kdl` for niri focus ring and borders. niri reloads its included config.
- `~/.config/foot/flux-theme.ini` for terminal colours. foot reloads on `SIGUSR1`.
- The desktop wallpaper through `awww img` (or `swaybg`).

No logout is needed. `flux-theme` applies changes as it saves them.

### Options

| Key | Default | Meaning |
|---|---|---|
| `appearance.mode` | `dark` | `dark`, `light` or `system` |
| `appearance.accent` | `#8b7cf6` | Main accent (Flux signature violet) |
| `appearance.accent2` | `#2dd4bf` | Partner accent (teal) for gradients and highlights |
| `appearance.panel` | `#141821` | Panel and window background colour |
| `appearance.panel_opacity` | `0.94` | Opacity of Flux overlays (AI panel, palette, wheel) |
| `appearance.blur` | `0` | Blur strength 0-100. 0 is off. Used by the lock screen and overlays only when above 0. |
| `appearance.radius` | `20` | Corner radius in pixels (0-40); 20 for every preset |
| `appearance.bar_height` | `44` | Top bar height in pixels (28-80) |
| `appearance.font_scale` | `1.0` | Font scale (0.8-1.5) |
| `appearance.wallpaper` | `/usr/share/flux/wallpapers/flux-default.png` | Desktop wallpaper path |
| `appearance.animation` | `false` | Motion on or off. Off by default to keep RAM and CPU low. |
| `appearance.touch_mode` | `false` | Bigger buttons and targets for finger use on the Surface |
| `appearance.widgets` | `true` | Small desktop clock, mode and focus widget |
| `bar.items` | `security, ai, clock, battery, network` | Which bar items show, and their left-to-right order |
| `mode.name` | `default` | Last mode picked with `flux mode` |
| `ai.wheel_actions` | `explain, fix, summarise, rewrite, screenshot` | AI wheel actions |

Valid bar items are `ai` (AI button with state glow), `security` (security dot),
`clock`, `battery` and `network`. An item that is absent from the list is hidden.
The order in the list is the order on the bar.

### CLI

```bash
flux theme get                         # print the resolved theme as JSON
flux theme get appearance.accent       # read one value
flux theme set appearance.accent "#ff5d6c"
flux theme set bar.items "clock,ai,security"
flux theme set animation true
flux theme apply                       # rewrite every output file and apply
flux theme reset                       # back to Flux defaults
```

`flux-theme` is the same tool behind `flux theme`.

## Appearance page

**Flux Settings -> Appearance** (also `flux settings appearance`) has a live preview and controls for:

- light / dark / system mode;
- accent colour, accent partner and panel colour, with presets;
- blur strength, corner radius, bar height and font scale;
- wallpaper (browse or **Gradient from accent**);
- animation on or off (off by default);
- touch mode for the Surface;
- desktop widgets on or off;
- bar layout: tick the items to show and move them up or down;
- Study, Build, Red and Focus mode buttons.

**Save and apply** writes `theme.toml` and repaints all Flux apps.

## Cozy clock and AI glow

The bar clock is a tiny clock face with hour and minute hands, next to tidy
digits. It ticks once a second. The colon blinks only when animation is on.
Click it to open the calendar as before.

The AI button in the bar changes its glow:

- **idle**: violet (the accent colour);
- **thinking**: teal, with a slow pulse only when animation is on;
- **in control of the computer**: red.

The security dot is soft green when quiet and red when an update is pending or
AI control is on.

## Command palette

**SUPER + Space** opens the Flux command palette. One search box finds:

- applications from `.desktop` entries;
- files and folders under the home folder (shallow search, no indexer);
- Flux Settings pages;
- Flux modes;
- AI actions: Explain, Fix, Summarise, Rewrite, Screenshot to AI and Open AI panel.

Use Up/Down and Enter, or click a result. The palette is a QML overlay built
only while open and destroyed on close.

## AI wheel and the emoji key

Hold or press the AI key (**SUPER + A**) or press the emoji button on Matt's
Microsoft Bluetooth keyboard to open the AI wheel. A short press opens the
ring; flux does not detect a long hold. The ring has five actions on what is on
screen: Explain, Fix, Summarise, Rewrite and Screenshot to AI. The answer
appears in the card at the bottom of the ring.

The emoji button usually sends `KEY_COMPOSE`. `/etc/keyd/default.conf` maps
`compose = f20` and niri binds `F20` to `flux-ai-wheel`. If the button does
nothing, run:

```bash
flux keycode
```

Press the emoji button while it runs. It prints the key name and code. Change
`compose` in `/etc/keyd/default.conf` to that key name, then run
`sudo systemctl restart keyd`. The emoji picker is now on **SUPER + E**
(`flux emoji`). `SUPER + Period` still expels a window from a column.

**AI Start** (OpenRouter chat and Freebuff together) is on **SUPER + Alt + A**,
the AI Start launcher and `flux ai start`. The AI side panel stays on
**SUPER + Shift + A**.

## Modes

`flux mode study|build|red|focus` (or the buttons in Appearance) sets accent,
bar items, wallpaper, widgets and mode shortcuts in one step. Modes write
`~/.config/niri/flux-mode.kdl` with extra shortcuts:

| Mode | Look | Bar items | Shortcuts |
|---|---|---|---|
| Study | Warm amber | clock, network, ai, security | `Super+Alt+E` palette, `Super+Alt+N` study notes |
| Build | Violet to teal | all five | `Super+Alt+T` terminal, `Super+Alt+E` palette |
| Red | Red accent | security, ai, clock | `Super+Alt+R` Flux Red, `Super+Alt+E` palette |
| Focus | Soft green | clock only, widgets off, DND on | `Super+Alt+N` DND toggle, `Super+Alt+E` palette |

`flux mode status` shows the current mode.

## Small touches

- **Gradient wallpaper:** `flux wallpaper set` (or the Appearance button) makes a small warm gradient PNG from the accent colours with a tiny moon. `flux wallpaper make out.png` writes to a chosen path.
- **Focus timer and Do Not Disturb:** at the top of the notification panel are DND, Focus 25, Stop and a running countdown. `flux focus start 25`, `flux focus stop`, `flux focus status`, `flux focus dnd on|off|toggle`. State is in `~/.cache/flux/focus.json`.
- **Terminal colours:** foot reads `~/.config/foot/flux-theme.ini`, generated from the theme.
- **Icons and fonts:** the same two fonts only (`ttf-jetbrains-mono-nerd`, `ttf-dejavu`). No extra icon theme is added.
- **Lock screen:** big clock (already in Rime Shell), with soft wallpaper blur only when `appearance.blur` is above 0.
- **Desktop widgets:** small clock, date, mode and focus state, toggled by `appearance.widgets`.
- **Overview:** keeps niri/Rime's window thumbnails; no separate overview was added.

## Flux AI context

The Flux AI context helper tells the model that the UI is Rime-inspired with its
own Flux identity and is user-customisable through `theme.toml`, so it can
suggest restyles when asked. It never claims to have changed files itself.

## Files

| File | Role |
|---|---|
| `theme/theme.toml` | Shipped defaults (also in `/etc/skel` and `/usr/share/flux`) |
| `theme/flux_theme.h` | Header-only Qt theme reader (copied into each app's source) |
| `rootfs/usr/local/bin/flux-theme` | Read, write, resolve and apply the theme |
| `rootfs/usr/local/bin/flux-mode` | Study, Build, Red and Focus modes |
| `rootfs/usr/local/bin/flux-wallpaper` | Gradient wallpaper maker |
| `rootfs/usr/local/bin/flux-focus` | Focus timer and DND state |
| `rootfs/usr/local/bin/flux-palette-search` | Command palette search |
| `rootfs/usr/local/bin/flux-emoji` | Small emoji picker |
| `rootfs/usr/local/bin/flux-keycode` | Show a key's name and code |
| `rootfs/etc/keyd/default.conf` | Emoji key to F20 remap |
| `shell/patches/overlays/FluxTheme.qml` | Shell watcher for `theme.json` |
| `shell/patches/overlays/FluxClock.qml` | Cozy ticking clock |
| `shell/patches/overlays/FluxAiButton.qml` | AI state glow |
| `shell/patches/overlays/FluxRightContent.qml` | Theme-driven bar layout |
| `shell/patches/overlays/FluxPalette.qml` | Command palette overlay |
| `shell/patches/overlays/FluxAiWheel.qml` | AI wheel overlay |
| `shell/patches/overlays/FluxFocusBar.qml` | DND and focus row in notifications |
| `shell/patches/overlays/FluxWidgets.qml` | Desktop widget |
| `ai/src/settings.cpp` | Flux Settings, including Appearance |

## What is not tested yet

The QML, C++/Qt, niri include reload, foot reload, keyd remap, awww wallpaper
swap and the Surface touch/keyboard behaviour could not be run on the Windows
build host. `tests/static-checks.sh` and `tests/test-theme.sh` check the files,
helper logic and patch steps only. See `docs/test-plan.md`.

## Bar items

Valid bar items: `ai`, `security`, `clock`, `battery`, `network` and `ram`
(live RAM used and zram compression ratio pill).
