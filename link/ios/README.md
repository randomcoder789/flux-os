# Flux Link for iPad and iPhone (skeleton)

First SwiftUI skeleton for the Flux Link companion app. It is not built by
the ISO and has not been compiled yet.

Targets:
- iPad 5th gen (A9, 2 GB, iPadOS 16 max): light worker jobs and control.
- iPhone SE 3 (A15): heavier worker jobs and control.

Install with AltStore or SideStore (free Apple account, re-sign weekly).
Create an Xcode project from the `FluxLink/` folder, set a free team, build,
and install the `.ipa`.

On the PC: `flux link pair` shows a 6-digit code and a QR text. Enter the
code in the Pair screen.

Open items: device iOS version checks, real worker loop, desktop stream and
input control (through Flux AI inputd / WebDriverAgent). See
`docs/flux-link.md`.
