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
Xournal, Python and installer scripts.

Kept in the installed system: every Flux app, Flux Code, all Flux Red tools,
the six themes, Surface drivers and touch support.

## Target

The live squashfs should now be about 2.6-2.8 GB (2.1 GB rootfs.squashfs
plus a small live system), so the ISO should land well under 3 GB. The next
build reports the exact ISO size and QEMU idle RAM in the `flux-iso` artifact.
