# Flux UI v2

UI v2 is the theme, taskbar, task manager and Settings wave. It keeps the
600 MiB idle memory target and changes nothing about the ISO build until Matt
asks for a rebuild.

## A. Theme presets

Six presets only, chosen in Flux Settings -> Appearance or with
`flux-theme preset <name>`:

| Preset | Feel |
| --- | --- |
| `midnight-blue` (default) | Deep navy, blue accent |
| `forest-night` | Dark green night |
| `ocean-deep` | Deep teal blue |
| `monochrome` | Grey, no colour noise |
| `nord-frost` | Cool Nordic blue-grey |
| `terminal-green` | Black with green phosphor |

Every preset uses:

- corner radius 20;
- a flat taskbar docked to the bottom edge;
- a soft border: the outline is mixed with 60% panel colour
  (`border_softness = 0.60`), so the lines around bubbles stay subtle;
- its own wallpaper in `/usr/share/flux/wallpapers/<preset>.png`.

Setting an accent colour by hand switches the preset to `custom`.
`flux-theme get` prints the resolved JSON, including `colors`, `apps`,
`app_themes`, `taskbar`, `center_width` and `border_softness`.

## B. Bottom taskbar

`FluxTaskbar.qml` is a bottom `PanelWindow` on every output:

- start button opens Flux search (the command palette);
- centred app icons: 64 px icons on a 96 px step (about 32 px gap);
- running marks under icons that are running;
- drag an icon to reorder it: it lifts, a blue drop slot shows where it will
  land, the other icons slide aside, and the new order is saved to
  `~/.config/flux/taskbar.json` through `flux-taskbar order`;
- right click opens Move left, Move right, Open, Close;
- tray on the right: Wi-Fi, Sound, Battery, Notifications (Bell) and the RAM
  pill. Left click opens Quick settings; right click on RAM opens Flux Monitor.

`flux-theme set taskbar flat|floating|pill` changes the style; `flat` is the
default and uses no rounded corners and one soft top line.

## C. Top bar

- The timer pill (`FluxTimerPill.qml`) sits at the top right next to the
  clock. It reads `~/.cache/flux/focus.json`; click starts a 25 minute focus
  timer, click again (or right click) stops it.
- The old top-left desktop clock/timer card is gone (widgets are now opt-in
  through the widget gallery).
- The top-centre bubble is a wide horizontal pill: its minimum width is
  `center_width` (300 px by default), clamped by the existing notch limits.
- Battery, network, sound and notifications moved from the top bar to the
  taskbar tray. The bar items are `["security", "ai", "timer", "clock"]` by
  default and can be changed with `flux-theme bar` or Settings.

The clock opens Quick settings (not the old calendar dashboard).

## D. Flux Monitor and flux-optimise

`flux-monitor` (`monitor/`, Qt 6 Widgets, built like Flux Camera) is the task
manager:

- header: RAM used/total, cache, zram ratio, CPU load, temperature, uptime, a
  RAM bar and a **Trim RAM** button that shows `Trimmed RAM: freed X MB`;
- processes sorted by RAM (grouped by app name, pinned apps on top), search by
  app or PID;
- actions on the selected row and in the right-click menu: Freeze (SIGSTOP),
  Unfreeze (SIGCONT), Lower priority (renice +10), Raise priority (renice -5
  through pkexec), Restart, End task, Protect (never auto-trim or end) and Pin
  to top. System-critical rows (systemd, niri, quickshell, dbus and friends)
  cannot be ended or restarted;
- per-app volume slider through `pactl` (PipeWire);
- optimiser panel: auto trim switch, RAM threshold, pause switch and the last
  runs from the optimiser log.

`flux-optimise` is the always-on memory service:

- `flux-optimise.service` runs `flux-optimise tick`; `flux-optimise.timer`
  fires every 15 s. Both units are enabled in `tools/build-rootfs.sh` and
  `flux-install-finalize`;
- `tick` trims only when auto trim is on, the optimiser is not paused, and RAM
  use is at or above `optimise.threshold` (default 75%);
- `trim` syncs, drops clean caches, compacts memory, compacts zram and logs
  `trim<TAB>freed<TAB>used<TAB>cache/compact` to
  `~/.local/state/flux/optimise.log`. It never kills apps;
- `upkeep` lowers swappiness to 10 (when it is higher) and reports a zram
  disk that is too small;
- `auto on|off`, `threshold N`, `pause on|off`, `status`, `log [N]`.

## E. Apps follow the theme

Every Flux app calls `flux::theme::apply(app, "<app>")` (`flux_theme.h`), which
watches `~/.config/flux/theme.json` and repaints live. In
Settings -> Appearance -> Per-app theme each app (browser, office, files, AI,
Red, terminal, settings, camera, monitor, shots) can be pinned to one of the
six presets; `Follow system` is the default. Stored in theme.toml `[apps]`.

## F. Settings control centre

`FluxSettingsPanel.qml` (SUPER+, or `flux settings`) has a search box on top
that filters every setting on every page, and these tabs:

- Appearance: six presets, radius, border softness, taskbar style, top-centre
  width, panel opacity, font scale, colour mode, animations, touch density,
  bar layout, widget gallery, per-app theme;
- Keyboard: Flux special keys and keybinds;
- Modes: focus timer length, mode looks (theme per mode), sounds, blocklist,
  start a mode;
- Touch: radial first action and quick tools;
- Panic: panic screen mode, decoy essay file, secret word;
- Network: ephemeral identity, Wi-Fi panel, firewall;
- Security: idle lock time, login lock, lock now, panic screen, AI control
  switch, security dot checks, sandbox report;
- Displays: scale, refresh rate, night light;
- Sound: master volume and sound panel;
- Power & memory: auto trim, threshold, pause, trim now, upkeep, Flux Monitor,
  charge limit, saver mode;
- Notifications: Do Not Disturb, history on/off, muted and snoozed apps, mute
  or snooze one app, open history, clear history;
- Apps: default browser and terminal, autostart, taskbar order reset/catalogue;
- System: updates, panic/decoy, snapshots, tools;
- Flux Link: pairing, devices, status.

## G. The eight extras

1. **Quick settings** - `FluxQuickSettings.qml` (`quick-settings` IPC):
   brightness and volume sliders, Wi-Fi on/off, Do Not Disturb, modes, battery
   and saver mode, Trim RAM and Flux Monitor. Opened by the clock, the tray
   power chip, or `flux-snap`-style IPC `quick-settings toggle`.
   Saver mode lives in `flux-saver on|off|status`: dims to 35%, stops
   animations, pauses auto trim and sets `battery.saver`.
2. **Widget gallery** - `flux-widgets` stores `~/.config/flux/widgets.json`
   (clock, calendar, music, weather, RAM graph, focus timer; x, y, w, h, on).
   Toggle them in Settings -> Appearance -> Widget gallery. `FluxWidgets.qml`
   draws the enabled ones on the desktop layer; drag a widget to move it and
   the position is saved with `flux-widgets move ID X Y`.
3. **Window snapping** - `flux-snap layouts|apply columns2|columns3|bigsmall|
   fullscreen|custom` drives niri columns. `FluxLayoutPicker.qml`
   (`snap-layouts` IPC, `flux-snap picker`) shows the saved layouts with a
   small preview. `FluxSnapPreview.qml` shows a translucent snap zone while a
   window is dragged to an edge; `flux-snap preview left|right|top|max|off`
   calls the `snap-preview` IPC. The preview tiles are not yet driven by the
   compositor's own drag events.
4. **Screenshot tool (Flux Shots) and Flux Shots Studio** - `flux-screenshot
   area|full|window|delayed|scroll|pick|ruler|copy|ocr|qr|redact|crop|resize|
   watermark|share|ai|pin|studio|record|last` and the editor
   (`flux-screenshot editor`, taskbar "shots" icon, `shots open PATH` IPC).
   `FluxShotEditor.qml` shows the shot on a canvas with Arrow, Box, Blur
   (mosaic), Redact, Step numbers, Text, Spotlight and Crop, plus OCR, QR,
   colour pick, ruler, pin, watermark, Flux Link share, Studio and Send to
   Flux AI. `FluxPin.qml` pins a shot on top. `FluxRecPill.qml` shows the
   recorder timer in the top bar. Flux Shots Studio is the built-in offline
   video editor: `flux-studio` (EDL to ffmpeg engine), `FluxStudio.qml`
   (projects, preview, timeline, Flux AI chat, export sheet), `studio open`
   IPC, `~/.local/share/flux/studio` projects and the offline music/SFX/b-roll
   library in `/usr/share/flux/studio`. See `docs/shots-studio.md`.
5. **Notification history** - every arrival is appended with
   `flux-notifs add APP TEXT` to `~/.local/state/flux/notifications.jsonl`
   (last 200 kept). The notification panel has a Notifications / History tab
   pair; History rows can Snooze 1h or Mute the app, and Clear history empties
   the file. `flux-notifs mute|unmute|snooze|blocked` keep the lists in
   flux-prefs. Muted and snoozed apps are blocked from the history list; the
   live toast suppression hook is still open.
6. **Flux search everywhere** - the command palette (`flux-palette-search`)
   now returns apps, files, settings pages (all of the above), saved chats
   (`flux-chats` in `~/.local/state/flux/chats.jsonl`), quick tools, web search
   and AI actions. Every result carries an `ai` action; Tab in the palette runs
   it. AI panel messages are saved as chats.
7. **Mode looks** - flux-prefs `mode.focus|build|red|study.theme` and
   `.wallpaper`. `flux-mode` applies the chosen preset (or wallpaper) when a
   mode starts and restores the saved preset when the mode exits. Set them in
   Settings -> Modes.
8. **Per-app volume and battery care** - Flux Monitor has a per-app volume
   slider (PipeWire `pactl`). Battery care: `battery.limit` (60/70/80/90/100%)
   in Settings -> Power & memory, and `battery.saver` through `flux-saver`.
   Writing the charge limit to the battery's `charge_control_end_threshold`
   depends on the hardware exposing it.

## H. Icon pack and wrapping up

Eleven SVG icons live in `/usr/share/flux/icons/`:
`flux-browser.svg`, `flux-office.svg`, `flux-files.svg`, `flux-ai.svg`,
`flux-red.svg`, `flux-terminal.svg`, `flux-settings.svg`, `flux-camera.svg`,
`flux-monitor.svg`, `flux-shots.svg`, `flux-link.svg`. They are generated by
`tools/make-icons.py`; the preset wallpapers by `tools/make-wallpapers.py`.
Desktop entries point at them with `Icon=/usr/share/flux/icons/...svg`.

## Open items / not yet verified

- Nothing in this wave has been built into an ISO or run in a live shell
  (by Matt's rule: no ISO, no CI, no push until he says so). QML and the
  Monitor C++ are checked by static tests only.
- Flux Shots Studio (video editor) is not started.
- Drag-to-edge snap preview is provided as an overlay and IPC; wiring the
  compositor's drag events to it is open.
- Live toast suppression for muted/snoozed apps is open (history records and
  the notification panel hides by list only).
- Battery charge limit writes depend on the hardware.
