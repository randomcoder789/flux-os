# Flux features: keyboard, modes, touch, panic, sound and Flux Link

All settings from this wave live in `~/.config/flux/prefs.json`.
Read or change them with `flux prefs` or with the Flux Settings panel
(`flux settings`, Super+Space -> Settings). The panel uses the same look as
the desktop. Firewall, vault, updates and AI control stay in the classic
Settings app, reachable from the panel.

Nothing here runs in the background when its feature is off. Modes, sound,
scanners and the touch watcher are short scripts that exit or stop when not
in use.

## Keyboard: Microsoft Designer Compact Keyboard (black, 21Y-00063)

The default keyboard profile matches Matt's keyboard: US layout, no numpad,
no Print Screen key, no right Ctrl, Fn left of Space, half-height arrows.

| Key | Default action |
| --- | --- |
| Emoji key (right of right Alt, sends Compose -> F20) | Flux AI wheel (`flux-ai-wheel`) |
| Snipping key (Print) | Screenshot of a picked area (`flux-screenshot area`) |
| Search key (XF86Search) | Flux command palette (`flux-palette`) |
| Lock key (XF86Sleep) | Lock the session (`loginctl lock-session`) |
| Fn + Esc / Delete | Delete (unchanged) |
| Super+N | Quick note overlay (`flux-quicknote toggle`) |
| Super+Alt+N | Notifications panel |
| Super+Shift+X | Panic: stop AI control, then the decoy or blank screen |
| Super+Ctrl+Shift+X | Stop AI control only |

`flux-keys` writes `~/.config/niri/flux-keys.kdl` from the prefs file.
Change any Flux key with `flux keys set emoji|snip|search|lock|quicknote KEY`
or in Flux Settings -> Keyboard. Use `flux-keycode` to see what a key sends,
then map it. keyd remaps Compose to F20 (`/etc/keyd/default.conf`); the other
special keys work without a remap.

## Mode automation (`flux mode`)

Each mode sets the look and then runs its automation. `flux mode exit`
(also `flux mode default`) restores everything the mode changed: theme,
bar, widgets, brightness, hosts block, DND, timer, sound, governor, sleep
lock, night light and the red session scratch folder.

- **focus**: mutes notifications (DND), blocks distracting domains in
  `/etc/hosts` (list editable in Settings; needs root, skipped with a note if
  not allowed), dims the screen to `focus.dim` percent, starts the countdown
  timer at 25 or 50 minutes (`focus.minutes`), sets a minimal bar (clock only)
  and optional ambient sound (`focus.ambient`).
- **red**: checks the active IP and interface, warns about VPN/Tor state,
  creates a scratch workspace in `/tmp` (removed on exit), writes a red
  terminal prompt helper with the IP and interface, logs session start and
  end times in `~/.local/state/flux/red-sessions.log` for the report maker,
  uses the red accent, and stops leftover testing tools on exit.
- **build**: pre-warms zram (background buffer), saves and sets the CPU
  governor to `performance`, appends to `~/.local/state/flux/build.log`,
  holds a sleep/idle inhibitor (`systemd-inhibit`) and opens terminal, Flux
  Browser and an editor when they are installed.
- **study**: night light at warm colour temperature (`gammastep`, `wlsunset`
  or `redshift` when installed), opens Flux Office and the Flux AI side panel,
  starts the timer with the study preset (default 50 min) and optional calm
  sound (default rain).

## Touch

- **Radial pie menu**: three-finger tap on the touchpad (watcher `flux-touchd`,
  about 3 MiB, exits when no touchpad exists) or `flux-radial open`. The action
  chosen in Settings is highlighted and first: snap, copy, paste, screenshot,
  screenshot to AI, AI wheel, quick note, panic or mode. The pie also offers
  window snap left/right, maximise and fullscreen.
- **Quick note (Super+N)**: floating scratchpad. Save writes a dated markdown
  file in `~/.local/share/flux/notes/note-YYYY-MM-DD.md`. Send to Flux AI
  summarises the note in three short bullets.

## Panic and Red-team polish

- **Decoy screen**: Super+Shift+X stops AI control (`flux-ai-panic`), opens
  the sample essay in Flux Office and covers every screen with an
  input-locking overlay. Input unlocks only after the secret word is typed
  (default `letmeout`). `decoy.mode = blank` gives a blank screen instead.
  Choose the .docx file, mode and secret in Settings -> Panic. `flux-decoy
  make-essay` writes a valid sample .docx.
- **Engagement report**: `flux red report TARGET --ai --pdf` (also
  `flux-red-report`) runs subfinder, ffuf and dnsrecon, keeps the raw output,
  writes `report.md` with a summary and findings, adds Flux AI findings on
  request and makes a small text PDF. Use only on owned systems with written
  permission.
- **Ephemeral identity**: `flux ephemeral on|off|toggle|status` sets a random
  hostname (`flux-xxxxxx`), shows a random locally administered MAC and
  checks the Wi-Fi random MAC policy (`/etc/systemd/network/99-flux-wifi-random.link`).
  Off restores the previous hostname. Also in Settings -> Network.

## Cozy details

- **Ambient sound**: `flux ambient brown|rain|lofi|off|status` uses sox (about
  5 MiB RAM) or ffplay. Brown noise, soft rain and a low lo-fi synth hum.
  Built into the timer (`flux-focus start N Label SOUND`) and Focus/Study
  modes.
- **Live RAM and zram pill**: bar item `ram` (add it in Appearance -> Bar
  layout, or `flux theme bar security,ai,clock,ram,network`). Shows real used
  RAM (MemTotal - MemFree - Buffers - Cached) and the zram compression ratio
  every 2 seconds. Pure QML, no helper process.

## Apps

- **Flux Camera** (`flux camera`, desktop entry Flux Camera): Qt6 Multimedia
  app for the Surface camera. Live preview, filters (Cozy warm, Noir, Cool
  dusk, Soft bloom), Document scan (black and white), burst x3, time-lapse
  every 2 seconds, privacy shutter look (stops the camera and covers the
  preview), and one-tap hand-off of the current photo or a document scan to
  Flux AI. With no camera it says so clearly and can still open an image file
  for filters and AI. `flux-camera --list` lists cameras. Low RAM: no GPU
  filters, one preview image at a time.
- **Flux Settings panel** (`flux settings`): Appearance, Keyboard, Modes,
  Touch, Panic, Network and Flux Link pages in the Flux look, plus a button
  for the classic settings app.

## RAM under real loads

`tests/measure-load-ram.sh` runs in the QEMU test after the idle measurement:
Flux Browser with 5 tabs, Flux Office + Flux Files, and a mixed load
(Browser 3 tabs + Office + Files + Camera). The page cache is dropped before
each read and memory used is MemTotal - MemFree - Buffers - Cached. The
report is in the `flux-iso` artifact as `app-ram.txt`. Idle target stays
600 MiB.

## Flux Link

See `docs/flux-link.md`. PC side: `flux link ...`. iOS companion skeleton:
`link/ios/`.

### Flux Compute (batch jobs across the PC and iPads)

`flux compute serve` starts Flux Compute v1.0.0 on port 8780: a host page at
`/compute`, a Safari worker page at `/compute/worker`, and batch jobs on the
PC and the iPads together (SHA-256, CSV/JSON parse/filter/transform, image
resize/convert, text wordcount/dedupe/regex/diff, gzip/deflate via WASM, tiny
text classifier with the model cached on the device). It pairs with the Flux
Link code and state file, retries chunks with backoff, reassigns chunks when
a device disconnects or hides its tab, ignores duplicate results and stores
every job result and download zip on the PC. Host CPU workers share the job
and the host page shows host-alone vs with-iPads speed. See
`docs/flux-compute.md` for commands, limits and iPadOS 16 Safari notes.
