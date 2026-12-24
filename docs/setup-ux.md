# Setup and ease of use

This page covers the Flux setup path, the touch keyboard, dictation, the AI
model picker, the welcome tour, the help handbook, backup and restore.
Everything here works offline; nothing installs updates by itself.

## Setup on the Surface Pro 9

- **Touch works in the live image and the installer.** The live initramfs
  (`profiles/flux/airootfs/etc/mkinitcpio.conf.d/archiso.conf`) loads
  `surface_aggregator`, `surface_aggregator_registry`, `surface_aggregator_hub`,
  `surface_hid_core`, `surface_hid`, `surface_hid_device` and `ipts`, so the
  touchscreen and Type Cover work before the installed system starts.
- **Calamares is touch-first.** `installer/calamares/branding/flux/stylesheet.qss`
  uses the Flux palette (`#101624` background, `#eaf0fb` text, `#6ea8ff`
  accent), round corners and buttons, fields and list rows of at least 48 px.
  Fonts are larger for the 13" screen.
- **Live image keyboard.** `openbox/autostart` starts
  `/usr/local/bin/flux-kbd-detect watch` instead of `onboard` directly. The
  detector shows the Flux keyboard when no USB, Type Cover or Bluetooth
  keyboard is attached and hides it when one connects. `onboard --hidden`
  stays as the X11 typing backend.
- **Battery check.** `flux-battery-check` warns before the install when the
  battery is below 30 % (it reads `FLUX_BATTERY_LEVEL` when set).
- **Steps are short and can be skipped.** Wi-Fi, AI and tool groups in
  `flux-setup` are optional; the tour at the end can be skipped too.
- **First login.** `flux-firstlogin` runs `flux-tour` first (10 minute
  limit), then `flux-setup`. The tour writes `~/.config/flux/tour-done`, so
  it runs once.

## Flux touch keyboard

`FluxKeyboardOverlay.qml` is a Quickshell overlay window per screen. It is
loaded only while it is shown (one `LazyLoader` in `shell.qml`).

- **Shows by itself** when no keyboard is attached: `flux-kbd-detect` counts
  real keyboards in `/dev/input` (USB or Type Cover) and asks BlueZ for
  connected Bluetooth keyboards. Virtual keyboards (`flux ai keyboard`,
  `wvkbd`, `onboard`, `ydotool`, `uinput`) are ignored.
- **Hides** when a keyboard connects. The lock screen keeps its own
  in-surface copy (`FluxOnScreenKeyboard`), which now uses the same theme,
  symbols layer, emoji panel and keys.
- **Styled to the theme**: Flux radius 20, soft borders, flat colours from
  `FluxTheme`. Settings: `keyboard.auto`, `keyboard.mode` (`auto`, `always`,
  `never`), `keyboard.size` (`small`, `medium`, `large`), `keyboard.sound`,
  `keyboard.docked`.
- **Keys are 48 px or more** at Medium. There is a key preview on press, a
  drag grip (long press and move), a size cycle, and a numbers row.
- **Emoji key**: tap for the emoji panel, long press for the Flux AI wheel.
- **Mic key**: starts local dictation through `flux-dictate`. The text goes
  into the focused field. The first release types through `flux-keytype`
  (wtype, with ydotool as fallback); the target field text hand-off from QML
  to apps that cannot take keyboard input needs one more step and is listed
  under "Open" below.
- **Shell control**: `flux-keyboard show|hide|toggle|status` and
  `flux keyboard ...` use the `keyboard-overlay` IPC target when the shell is
  running. Without the shell (X11 live image) they fall back to onboard or
  wvkbd.
- **Low RAM**: one overlay per visible screen, active only while shown; the
  detector is a small Python loop that checks every few seconds.

## Dictation (local only)

`flux-dictate` never sends audio to the cloud.

- Engine: `whisper.cpp` with the `small` model at
  `~/.local/share/flux/models/whisper/ggml-small.bin` (override with
  `FLUX_WHISPER_BIN` and `FLUX_WHISPER_MODEL`).
- Fallback: `vosk` (`FLUX_VOSK_BIN`, `FLUX_VOSK_MODEL`).
- Commands: `flux dictate start`, `flux dictate stop`, `flux dictate status`,
  `flux dictate transcribe FILE`.
- The packages `whisper.cpp` and `vosk` are not in the official Arch
  repositories under checked names; the model download is manual. Flux does
  not download models by itself.

## Flux AI model picker

`flux-ai-pick` picks the AI backend in this order:

1. **Local** (default): `ollama` or `FLUX_AI_LOCAL_CMD` or `llama-cli`, model
   from `~/.config/flux/ai.toml` `[pick] local_model`.
2. **OpenRouter**: through `flux-ai-client` (key stays on the PC).
3. **Freebuff**.

Commands: `flux ai model show`, `flux ai model set auto|local NAME|openrouter MODEL|freebuff`,
`flux ai model reset`, `flux ai model status`. `flux-studio` asks
`flux-ai-pick` first, so the Shots AI tools and the keyboard's AI wheel
follow the same choice.

## Tour, help, backup, reset

- **Welcome tour**: `flux-tour` (6 short steps: theme, keyboard and touch,
  screen and sound, camera and mic, AI, the rest). GUI with zenity when
  available, plain text otherwise. `flux tour --again` runs it again;
  `flux tour --check` checks the system.
- **Flux Help**: `flux-help` is an offline handbook. `flux help-app list`,
  `flux help-app shortcuts`, `flux help-app gestures`, `flux help-app search WORD`,
  `flux help-app fix [PROBLEM]` shows the fix steps for a problem (for
  example "no wifi", "keyboard", "touch", "slow", "camera", "audio").
  Desktop entry: Flux Help.
- **Backup and restore**: `flux-backup export [FILE]` writes a tar with theme,
  Flux prefs, keybinds, taskbar order, app themes and mode looks.
  `flux-backup import FILE` checks every entry first, saves the current state
  as `before-restore`, then restores. `flux-backup check` checks for updates
  through `flux-update-check` and never installs anything.
- **Reset an app**: `flux reset-app NAME` moves that app's config folder to
  `NAME.reset-<stamp>` (kept as a backup). Names: browser, office, studio,
  link, keyboard.
- **Reduce motion**: `appearance.reduce_motion` in Flux Settings turns
  animations into short, soft ones and turns `animation` off.
- **Clear errors**: scripts print the problem and the next step, for example
  `flux-link: unknown device iPad2. Next step: flux link devices`.

## Flux Link (PC side and iOS)

See `docs/flux-link.md`. Short list:

- `flux link pair [NAME]`: code, QR text, and a QR code in the terminal when
  `qrencode` is installed.
- `flux link discover`: UDP beacon on port 8766 finds the PC; `flux link serve`
  answers.
- `flux link devices`, `flux link device NAME rename NEW|revoke|control-in|control-out|jobs on|off`.
- `flux link send [--to NAME] --file F | --text T | --link URL`: items wait in
  the outbox when the device is away and are sent when it connects;
  `flux link queue list|flush|cancel ID`.
- `flux link clipboard get|set TEXT|clear`: shared clipboard.
- `flux link inbox list|open|clear`: files, links and text from the device land
  in `~/FluxLink/inbox`; uploads resume after a stop.
- `flux link notifications list|clear`: mirrored notifications from the device.
- iOS app: `link/ios/FluxLink.xcodeproj` (SwiftUI, iPadOS/iOS 16). Not
  compiled here; see `link/ios/README.md`.

## Not verified / open

- The QML overlay, detector and IPC changes were checked by static checks and
  `apply.sh` into a temp tree, not in a running Quickshell session on the
  Surface.
- The iOS app has not been compiled in Xcode.
- Listening for the on-screen keyboard request from every app (for example
  Qt and Electron apps that do not raise a text-input context) needs a small
  helper; the detector + mode setting covers "show by itself" today.
- Package names `qrencode` and `wtype` are Arch packages; `whisper.cpp` and
  `vosk` are not in the official repositories (manual install or AUR).
- The iOS app does not read or post system notifications; the PC endpoint and
  the list screen exist.
