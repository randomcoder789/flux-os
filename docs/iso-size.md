# Making the Flux ISO smaller

## Before

Matt reported the current image at about **5.7 GB**. The previous GitHub
Actions run (run 51274942585, commit a8c43b1) passed, but its artifact is not
reachable without a GitHub token, so the exact byte size was not measured in
this workspace. The cuts below are written into the build scripts; the real
before/after number comes from the next build's `out/flux-os-*.iso`.

Main weight in the old image (estimated from the package lists):

| Part | Rough share of the old ISO |
| --- | --- |
| `linux-firmware` (all GPU/SoC vendors) | large, hundreds of MB |
| Preinstalled security tools (metasploit, zaproxy, exploitdb, radare2, hashcat, ...) | large, kept on purpose |
| Docs, man pages, locales for every language | tens to ~100 MB |
| Headers, static libraries, Python bytecode | ~80-150 MB |
| Package caches, sync DB, build leftovers | tens of MB |
| squashfs zstd level 15 | larger than zstd |

## What changed

- `profiles/flux/profiledef.sh` and `tools/build-rootfs.sh` now pack
  squashfs with **xz + x86 BCJ filter + 100% dictionary** instead of
  zstd level 15. This usually shrinks the image by 15-25% at the cost of a
  longer compress step.
- `tools/build-rootfs.sh` trims inside the chroot before packing:
  - removes docs, man pages, info, gtk-doc and help (already done before);
  - removes non-English locales (already done before);
  - removes `/usr/include`, `/usr/share/aclocal`, static libraries (`*.a`),
    `__pycache__` and `*.pyc`, locale source tables, and pacman sync DB/cache;
  - keeps only Surface Pro 9 firmware: Intel Wi-Fi (`iwlwifi`, `intel`),
    Bluetooth (`ibt-*`), graphics (`i915`, `xe`, Intel) and the regulatory DB.
    Other GPU/SoC firmware sets are removed. Identical firmware files are
    hardlinked.
- `packages/pacman-build.conf`, `rootfs/etc/pacman.conf` and
  `profiles/flux/pacman.conf` add `NoExtract` for docs, man, info, gtk-doc
  and help, so those files are never unpacked in the first place.
- Added small feature packages needed by the new tools: `qpdf`, `poppler`,
  `p7zip`, `espeak-ng`. They add only a few MB.

Kept on purpose: `linux-surface` kernel and headers, `iptsd`, `linux-firmware-intel`
and the Intel firmware files, the live installer stack, touch keyboard,
all Flux apps, Flux Code, the six theme presets and the preinstalled Flux Red
tool packages.

Never added: Vivaldi or ONLYOFFICE. Browser and office stay Flux's own apps.

## First measured result

Run 51596102051 (2026-12-24) built a **4.7 GB** ISO, down from about 5.7 GB.
That was not enough. The reason was clear in the build log:

- `rootfs.squashfs` (the installed system) was 2.1 GB.
- The live installer image also installed all of `packages/base.list` (the
  full desktop and Red tool stack) a second time, and it holds
  `rootfs.squashfs` inside its own squashfs. So the live squashfs was about
  4.4 GB and dominated the ISO.

## Second cut: minimal live installer image

`tools/build-iso.sh` now builds the live image from the new
`packages/live-base.list` (kernel, Surface hardware, firmware, network,
storage tools, sudo and the live scripts) plus `packages/live.list` (X11,
Calamares, touch keyboard, installer tools, Python). It no longer installs
the full desktop and Red tool stack into the live image. The full installed
system is still inside `rootfs.squashfs`, and Calamares unpacks it as before.

Kept in the live image: linux-surface kernel and headers-free boot, Intel
firmware for Surface Pro 9, iptsd touch, iwd/BlueZ, Calamares, Xorg, Openbox,
onboard touch keyboard, Xournal, Python and installer scripts.

Kept in the installed system: every Flux app, Flux Code, all Flux Red tools,
the six themes, Surface drivers and touch support.

## Live boot fix

The minimal live package list accidentally dropped two packages that the live
initramfs needs: `mkinitcpio-archiso` (the `archiso` hook that finds and mounts
the live medium) and `syslinux` (which provides `memdiskfind` for the `memdisk`
hook). The ISO built from that list dropped to an emergency shell at boot
(`memdiskfind: not found`, then `Failed to mount '' on real root`).

Both packages are back in `packages/live-base.list`, before `linux-surface`, so the kernel package hook builds the initramfs with the archiso hooks already present. The stale `surface_hid_device` module name (not in the current linux-surface kernel) was removed from the live `MODULES` list so `mkinitcpio -P` succeeds. The live hooks in
`profiles/flux/airootfs/etc/mkinitcpio.conf.d/archiso.conf` are now the minimal
set (`base udev microcode modconf memdisk archiso block filesystems keyboard`),
with no PXE or loop-from-disk hooks. `customize_airootfs.sh` now rebuilds the
live initramfs with `mkinitcpio -P` and fails the build if the archiso hook or
`memdiskfind` is missing, so a broken ISO cannot be uploaded again.

## Target

Target: well under 3 GB. The live squashfs should now be about 2.6-2.8 GB
(2.1 GB rootfs.squashfs plus a small live system), so the ISO should land
well under 3 GB. The exact size and QEMU idle RAM are reported by the next
build in the `flux-iso` artifact.
