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
| squashfs zstd level 15 | larger than xz |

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

## Target and expectation

Target: well under 3 GB. Removing non-Intel firmware, headers/static libs,
bytecode and caches, plus xz squashfs, should remove far more than the ~2.7 GB
gap. The exact result is reported by the next ISO build (file size and QEMU
idle RAM are uploaded in the `flux-iso` artifact).
