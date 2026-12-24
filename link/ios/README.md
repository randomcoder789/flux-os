# Flux Link for iPad and iPhone

SwiftUI companion app for the Flux Link PC service (`flux-link`).
It has not been compiled on a Mac here; see "Not verified" below.

Targets:
- iPad 5th gen (A9, 2 GB, iPadOS 16 max): light worker jobs, share, control switches.
- iPhone SE 3 (A15): same app, heavier jobs later.

Deployment target: iOS / iPadOS 16.0.

## What the app does

- **Pair**: find the PC on the Wi-Fi (UDP beacon 8766), scan the QR code with
  the camera, or type the 6-digit code from `flux link pair`. The PC gives a
  token for this device.
- **Share**: send text or a link to the PC inbox, pick a photo (PhotosPicker)
  or any file and upload it in resumable 256 KB chunks, and share clipboard
  text in both directions.
- **Devices**: list trusted devices with their switches, rename this device,
  revoke another device, see items the PC queued for it (save file or copy
  text), and read mirrored notifications from the PC.
- **Settings**: worker mode on/off, forget the PC, memory limit note.

Worker mode runs `hash` and `math` jobs in the app's own memory and sends the
result back. `fetch`, `ai` and `ocr` need the PC and answer with an error
there. RAM is not shared between devices.

## Build and install

1. Open `link/ios/FluxLink.xcodeproj` in Xcode on a Mac (Xcode 14 or newer).
2. Select the FluxLink target, Signing & Capabilities, pick your free Apple
   account team. Change the bundle id if Xcode asks.
3. Connect the iPad or iPhone, select it as the run destination, and press Run.
   With a free account the app must be re-signed every 7 days (AltStore or
   SideStore can do this for you).
4. On the PC run `flux link serve`, then `flux link pair iPad1`. Scan the QR
   code or type the code in the app.

## Files

- `FluxLink/FluxLinkApp.swift`: app entry and tabs.
- `FluxLink/LinkState.swift`: saved pairing, worker loop, local job runner.
- `FluxLink/FluxLinkAPI.swift`: HTTP client, resumable upload/fetch, math, hash.
- `FluxLink/Discovery.swift`: UDP LAN discovery.
- `FluxLink/Views.swift`: Pair, Share, Devices, Settings screens.
- `FluxLink/QRScannerView.swift`: camera QR scanner and `fluxlink://` parser.
- `FluxLink/Info.plist`: local network, camera and photo permission strings.

## Not verified

These files were written without a Mac, so they were **not compiled**.
Expect to fix small Swift or Xcode-project issues on the first build.
Notifications mirroring is a PC endpoint (`POST /notify`) plus a list screen;
posting real iOS notifications and reading iPhone notifications is not built
(iOS does not let a normal app read other apps' notifications).
