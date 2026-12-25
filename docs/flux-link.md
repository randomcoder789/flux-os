# Flux Link: iPad and iPhone companion

Flux Link connects Matt's Apple devices to the Flux desktop over the LAN.
This page is the plain English plan and the state of each part.

## Devices

| Device | Chip | RAM | iOS / iPadOS | Role |
| --- | --- | --- | --- | --- |
| 3x iPad 5th gen | A9 | 2 GB | iPadOS 16 max (one works, two condition unknown) | light jobs: small AI tasks, OCR, hashing, crawling, video/audio batch pieces |
| 1x iPhone SE 3 | A15 | 4 GB | current iOS | heavier jobs: Core ML AI inference, video encode |

**Plain fact about memory:** iOS limits how much memory each app may use and
pauses apps in the background. Flux Link does not share or pool RAM between
the PC and the device. RAM is not shared across devices. A worker device runs
a job in its own memory and sends the result back.

## Plan (option 1: safe, no jailbreak)

- Companion app **Flux Link**, installed with AltStore or SideStore (free
  Apple account, re-sign every 7 days).
- **Worker mode**: PC sends jobs over the LAN; the device runs them in its own
  memory and returns the result. The PC keeps a per-device `jobs` switch.
- **Control**: the device shows the Flux desktop stream and sends touch,
  mouse and keyboard events that drive Flux's virtual inputs (AI control
  inputd), so the phone or iPad can control the PC. Each device has
  `control-in` (device controls PC) and `control-out` (PC sends actions to the
  device) switches.
- PC to iPad actions and Shortcuts work through the app. Full remote touch
  control from the PC needs WebDriverAgent or a jailbreak. palera1n on A9
  iPad 5 may work on some iPadOS 15/16 versions; check each device. iPhone SE 3
  cannot be jailbroken.
- Jobs may use the OpenRouter key through Flux AI; the key stays in the PC
  keyring and is never sent to the device.

## PC side (done)

`flux-link` (Python, standard library only):

```
flux link pair [NAME]                 make a 6-digit pairing code, QR text and QR code
flux link discover [--timeout S]      find Flux Link on the LAN (UDP beacon 8766)
flux link devices                     list trusted devices and switches
flux link device NAME control-in|control-out|jobs on|off
flux link device NAME rename NEW      rename a trusted device
flux link device NAME revoke          revoke a trusted device (token stops working)
flux link send [--to NAME] --file F | --text T | --link URL
                                      send now, or queue when the device is away
flux link queue [list|flush|cancel ID]  outbox: waiting, fetching, delivered
flux link clipboard [get|set TEXT|clear]  shared clipboard
flux link inbox [list|open|clear]     files and links from the device
flux link notifications [list|clear]  mirrored notifications from the device
flux link job add --device D --type TYPE --data TEXT
flux link job list
flux link job run ID                  run a pending job locally (test helper)
flux link serve [--port 8765]         LAN service (HTTP JSON on 0.0.0.0:8765, UDP 8766)
flux link status
```

`pair` shows a QR code in the terminal when `qrencode` is installed, and
prints the `fluxlink://` QR text either way. The code works once.

**QR pairing**: the QR holds `fluxlink://<pc-ip>:8765/pair?code=<6 digits>&name=<device>`.
The iOS app scans it, or the code can be typed by hand.

**LAN auto-discovery**: `serve` answers UDP beacons on port 8766 with the PC's
LAN address and port. `flux link discover` sends the beacon and prints the
PCs it finds. The iOS app sends the same beacon.

**Trusted devices**: each paired device has a token. Rename it or revoke it
from the PC (`device NAME rename`, `device NAME revoke`) or from another
paired device (`POST /devices/rename`, `POST /devices/revoke`). A revoked
token gets 403. A device counts as online for 15 seconds after its last
call (heartbeat every 3 seconds from the app).

**Shared clipboard**: `flux link clipboard set TEXT` / `get` / `clear`.
The device reads `GET /clipboard` and writes `POST /clipboard`. Last write
wins; `clipboard_updated` lets the app notice changes.

**Send (PC to device)**: `send` adds the item to the outbox. If the device is
away, the item waits and is sent when the device connects. The device asks
`GET /outbox`, downloads files with `GET /outbox/file` (supports `Range` for
resume), then calls `POST /outbox/ack`. `queue list` shows `pending`,
`fetching` or `done`; `queue cancel ID` removes a waiting item.

**Send (device to PC)**: text, links and notifications go to `POST /inbox`.
Files use `POST /transfers/begin`, then `POST /transfers/chunk?id=&offset=`
with raw bytes. Uploads resume: if the offset does not match what the PC has,
the reply carries the PC's `offset` and the app continues from there. Finished
files land in `~/FluxLink/inbox` (`FLUX_LINK_INBOX` overrides) and appear in
`flux link inbox list`.

**Notifications mirror**: `POST /notify` adds a notification from the device;
the PC shows it with `notify-send` when available and keeps the last 50 for
`flux link notifications list`.

Worker job types: `hash` (SHA-256), `math` (simple arithmetic), `fetch`
(page title and first links), `ai` (through `flux-ai-client`), `ocr`
(tesseract when installed).

HTTP endpoints: `GET /status`, `POST /pair` (pairing code), `POST /jobs/next`
(device token), `POST /jobs/result`, plus the device, clipboard, outbox,
inbox, transfer and notify endpoints above. State is in
`~/.local/state/flux/link/state.json` (`FLUX_LINK_STATE` overrides).

The iOS app is `link/ios/FluxLink.xcodeproj` (SwiftUI, iOS/iPadOS 16): QR
scan, discovery, send text/link/photo/file, clipboard, trusted devices,
outbox and worker loop. It has not been compiled on a Mac yet; see
`link/ios/README.md`.

The Flux Settings panel has a Flux Link page (pair, discover, devices, send,
clipboard, queue, inbox). The palette has "Flux Link devices".

## iOS companion app (skeleton in `link/ios/`)

The app is planned as a small SwiftUI app. `link/ios/FluxLink/` holds the
first skeleton files: pairing screen, device settings, worker loop and a
control view placeholder. It is not built by the ISO.

Steps to build and install it on a Mac:

1. Open `link/ios/FluxLink/FluxLink.xcodeproj` (create it in Xcode from the
   folder if needed), set your free Apple team, bundle id `dev.flux.fluxlink`.
2. Build and export the `.ipa`, then install with AltStore or SideStore and
   re-sign weekly.
3. On the PC run `flux link pair` and type the 6-digit code in the app.

## Open items

- Device iOS versions are not known yet (needed to pick the exact AltStore/
  SideStore build and WDA options). Left open on purpose.
- The SwiftUI app is a skeleton only; it is not compiled or tested yet.
- Control loop through Flux AI inputd and desktop streaming are planned, not
  wired.

## Flux Compute (batch work on the iPads)

Flux Compute is the batch-work part of Flux Link: the iPads open a Safari
worker page, pull small tasks over WebSocket, run them in Web Workers and
send results back while the PC also works on the job. It runs as a separate
service on port 8780 (`flux compute serve`), pairs with the same 6-digit code
and state file (`~/.local/state/flux/link/state.json`), and does not change
the Flux Link service or app above. Jobs: SHA-256, CSV/JSON parse and
transform, image resize and convert, text wordcount/dedupe/regex/diff,
gzip/deflate via WASM and a tiny text classifier with the model cached on
the device. Commands, limits, and what works on iPadOS 16 Safari are in
`docs/flux-compute.md`.
