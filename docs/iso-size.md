# Making the Flux ISO smaller

## Before

Matt reported the old image at about **5.7 GB**. Run 51274942585 built it
before this work.

## What changed

- `profiles/flux/profiledef.sh` and `tools/build-rootfs.sh` pack squashfs with
  **xz + x86 BCJ filter + 100% dictionary** instead of zstd level 15.
- `tools/build-rootfs.sh` trims inside the chroot before packing: docs, man
  pages, info, gtk-doc and help; non-English locales; `/usr/include`,
  `/usr/share/aclocal`, static libraries (`*.a`), `__pycache__`, `*.pyc`,
  locale source tables and pacman sync DB/cache. It keeps only Surface Pro 9
  firmware (Intel Wi-Fi, Bluetooth, graphics and IPU camera plus the
  regulatory DB) and hardlinks identical firmware files.
- `packages/pacman-build.conf`, `rootfs/etc/pacman.conf` and
  `profiles/flux/pacman.conf` add `NoExtract` for docs, man, info, gtk-doc and
  help, so those files are never unpacked.
- Small feature packages added for the new tools: `qpdf`, `poppler`, `7zip`,
  `espeak-ng`.

Kept on purpose: `linux-surface` kernel and headers, `iptsd`, Intel firmware,
the live installer stack, touch keyboard, all Flux apps, Flux Code, the six
theme presets and the preinstalled Flux Red tool packages. Never added:
Vivaldi or ONLYOFFICE.

## First measured result (run 51596102051)

The ISO was **4.7 GB**, down from about 5.7 GB. That was not enough.

- `rootfs.squashfs` (the installed system) was 2.1 GB.
- The live installer image also installed all of `packages/base.list` (the
  full desktop and Red tool stack) a second time, and it holds
  `rootfs.squashfs` inside its own squashfs. So the live squashfs was about
  4.4 GB and dominated the ISO.

## Second cut: minimal live installer image

- New `packages/live-base.list`: kernel, Surface hardware, Intel firmware,
  network, storage tools, sudo and small live helpers.
- `tools/build-iso.sh` builds the live image from `packages/live-base.list` +
  `packages/live.list` (X11, Calamares, touch keyboard, installer tools). It no
  longer installs the full desktop and Red tool stack into the live image.
- The full installed system is still inside `rootfs.squashfs`, and Calamares
  unpacks it as before.
- `profiles/flux/airootfs/root/customize_airootfs.sh` now also trims headers,
  static libraries, bytecode, locale source tables and non-Intel firmware from
  the live image.

Kept in the live image: linux-surface kernel, Intel firmware for Surface Pro 9,
iptsd touch, iwd/BlueZ, Calamares, Xorg, Openbox, onboard touch keyboard,
Python and installer scripts.

Kept in the installed system: every Flux app, Flux Code, all Flux Red tools,
the six themes, Surface drivers and touch support.

## Second measured result (run 51608536270)

- ISO: **2.8 GiB** (`du -h`: `2.8G`; `flux-iso` artifact zip 2,967,393,106
  bytes), sha256 `b964527ff6d2522aeb7f4c73154508c2905e1a8dc1771c0cc8f4c6718b6c1105`.
- `rootfs.squashfs`: 2.1 GB. The live squashfs is about 0.65 GB.
- Static checks passed; QEMU idle RAM **337 MiB** (target <= 600 MiB), PASS.
- That is under 3 GB, but with too little margin.

## Third cut: drop Xournal and its GTK stack from the live image

`xournalpp` moved out of `packages/live.list` (it stays installed on the
system through the `schoolwork` group). Its Openbox menu entry is removed
from the live image. This drops the GTK3/poppler/gtksourceview stack from the
live squashfs only; the installed system keeps Xournal. `xournalpp` is still
in `packages/base.list` so the installed system is unchanged.

## Target

The next build should be around 2.6-2.7 GiB. The exact ISO size and QEMU idle
RAM are reported by the build in the `flux-iso` artifact.
