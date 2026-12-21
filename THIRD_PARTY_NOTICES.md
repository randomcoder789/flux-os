# Third-party notices

## Rime Shell

`shell/upstream/` is a pinned copy of Rime Shell:

- Source: https://github.com/AndreNijman/rime-shell
- Commit: `242ecd15663cadb9be3a15197084eaffdbbac28b` (2026-12-19)
- Licence: MIT
- Copyright: Andre Nijman (Rime Shell), Venkat Saahit Kamu (Brainitech)

The full licence is in `shell/upstream/LICENSE`. Flux keeps this notice and the original licence. Flux patches are applied at build time and listed in `shell/patches/`.

Parts of Rime Shell are derived from Brain_Shell (MIT). `src/shapes/material/` is a vendored port under Apache-2.0; its licence is in `shell/upstream/src/shapes/material/LICENSE`.

## Flux Browser and filters

Flux Browser is Flux's own code in `browser/` (MIT, like Flux). It uses Qt WebEngine and Chromium from the Arch `qt6-webengine` and `qt6-base` packages; those keep their own licences. EasyList and EasyPrivacy are third-party filter lists from https://easylist.to; their licence is at https://easylist.to/pages/licence.html. The starter copies keep their original headers.

## Other software

Flux Files, Flux AI (helper, client, context, terminal bridge, input broker, control CLI and Flux Settings) and Flux Red are Flux's own code in `files/`, `ai/` and `red/`, MIT licensed like Flux. Flux Red and its lab use unmodified testing tools and base images installed by the user or from distribution packages; each keeps its own licence. Bubblewrap, nftables, gnome-keyring, libsecret, Podman and Ghidra keep their own licences. Greenbone/OpenVAS is not included.

Flux installs unmodified packages from Arch Linux, the linux-surface project, Flathub, npm, and upstream projects. Each keeps its own licence. linux-surface packages are distributed by the linux-surface project. Freebuff is installed by the user from npm under its own terms. Flux Office links Qt6 (LGPLv3), libzip (BSD-3-Clause) and libxml2 (MIT); their licences apply to those libraries. The OneDrive client and optional Flatpak browsers keep their own terms. Flux Office does not include ONLYOFFICE or LibreOffice. The `ttf-jetbrains-mono-nerd` and `ttf-dejavu` fonts keep their own font licences.
