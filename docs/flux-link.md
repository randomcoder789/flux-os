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
flux link pair [NAME]                 make a 6-digit pairing code and QR text
flux link devices                     list paired devices and switches
flux link device NAME control-in|control-out|jobs on|off
flux link job add --device D --type TYPE --data TEXT
flux link job list
flux link job run ID                  run a pending job locally (test helper)
flux link serve [--port 8765]         LAN service (HTTP JSON on 0.0.0.0:8765)
flux link status
```

Worker job types: `hash` (SHA-256), `math` (simple arithmetic), `fetch`
(page title and first links), `ai` (OpenRouter through `flux-ai-client`),
`ocr` (tesseract when installed).

HTTP endpoints: `GET /status`, `POST /pair` (pairing code), `POST /jobs/next`
(device token), `POST /jobs/result`. Pairing state is in
`~/.local/state/flux/link/state.json`.

The Flux Settings panel has a Flux Link page (pair, list, status). The
palette has "Flux Link devices".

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
