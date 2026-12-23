# Test plan and current results

## Status of this repo

This repository was written on a Windows host with no Linux container runtime, no Linux distribution, and no QEMU. Only the checks listed under **Results on this host** were run. The ISO has **not** been built here. It has **not** booted in QEMU. It has **not** run on a Surface Pro 9.

Do not treat a green static check as proof that the system boots.

## Try it from the USB first

Do this before installing. In the live "try it" session, the USB does not write to the internal disk until **Install** is clicked in Calamares. Windows, its partitions and the boot entries stay unchanged. Close Calamares with **X** or **Alt + F4** to test the desktop; run `sudo -E calamares` in a terminal to open it again.

- [ ] Boot the USB. The Flux live desktop and Calamares start within 60 seconds.
- [ ] **Touchscreen and Onboard:** tap buttons and text fields. Onboard types into the field it is focused on. If Onboard is hidden, run `onboard` in a terminal or use its panel icon.
- [ ] **Bluetooth:** Blueman (bottom panel) powers on the adapter and pairs a device (mouse, keyboard or headset). Blueman is for pairing only.
- [ ] **Wi-Fi:** right-click the desktop and choose **Wi-Fi networks** (`flux-wifi-menu`). It scans and joins a network through iwd. No NetworkManager or nm-applet is present.
- [ ] **Type Cover:** type, tap to click, two-finger scroll, right-click and drag on the trackpad.
- [ ] **Installer starts:** open Calamares, move through Welcome, Language, Keyboard and Partitions, then close it without clicking Install. On a disk with Windows, Replace and Alongside must not be shown.
- [ ] Shut down (`sudo poweroff`), remove the USB, and start Windows normally.

Record failures here before installing.

## Results on this host (2026-12-21)

Commands run in Git Bash on Windows with Python 3.15:

```bash
bash tests/static-checks.sh
python tests/check-packages.py --json build/package-check.json
```

| Check | Result |
|---|---|
| `bash -n` on all 40 shell scripts | Pass |
| Python syntax (`check-packages.py`, `check-ooxml.py`, `flux-calamares-safety.py`) | Pass |
| TOML parse (`boot.toml`, `greetd/config.toml`, `regreet.toml`) | Pass |
| Calamares YAML/descriptor checks (leading `---`, no tabs; PyYAML was not installed here) | Pass (13 files, including `mount.conf`) |
| niri KDL brace and key check (SUPER+A, SUPER+SHIFT+R, autostart) | Pass |
| `shell/patches/apply.sh` on a temp copy of `shell/upstream` | Pass (7 patched files; 8 log lines) |
| Patched QML: required touch hooks, no-poll patches, iwd Wi-Fi patch and brace balance | Pass |
| Desktop entries: keys, `Exec` target present in `rootfs` | Pass (10 entries: 9 app entries plus the session, including **Flux Browser** and **Wi-Fi**) |
| Required source files present | Pass (163) |
| Package list hygiene (names, duplicates, empty non-default lists, no ONLYOFFICE/LibreOffice, no Vivaldi/NetworkManager/wpa_supplicant/ModemManager, 2 font packages, iwd + qt6-webengine + flux-browser + flux-office present, Flux Office MIME defaults) | Pass |
| Profile consistency (base packages in live list, linux-surface entry, Calamares sequence, btrfs zstd+discard, zram, sysctl, earlyoom, iwd/networkd/resolved in built/live/finalize, Flux Browser sources and filters, OneDrive, printer auto-scan off) | Pass |
| Secret scan for OpenRouter-style keys and OneDrive `refresh_token` files | Pass |
| `tests/test-boot-entries.sh` (fake root, fake ESP, stub bootctl/findmnt/df) | Pass |
| `tests/test-flux-cli.sh` (built-in Flux Browser default, Flatpak swap and return, AI key save/reject, group install args, `install-printer` CUPS-only setup) | Pass |
| `tests/test-onedrive.sh` (OneDrive config/excludes/status/pause/resume, no token in status, `flux perf`) | Pass |
| `tests/test-wifi.sh` (stub iwctl: status/list, connect with and without password, disconnect, forget, radio, enterprise refusal) | Pass |
| `tests/test-office.sh` (Flux Office launcher path, built-in listing, schoolwork install/remove with stubs, MIME defaults, no ONLYOFFICE) | Pass |
| `tests/check-ooxml.py` (tiny docx/xlsx/pptx fixtures: ZIP, content types, relationships, XML; corrupt file rejected) | Pass |
| Flux Office source checks (formula list, unknown-function preservation, safe-save calls, OOXML/UI strings, no Qt WebEngine in CMake) | Pass (text only; no C++ build) |
| `tests/test-rollback.sh` (fake btrfs: snapshot, rollback entry, zstd/discard/noatime kept, low-space refusal, ext4 refusal) | Pass |
| CRLF check on Linux config, script, C++ and browser source files | Pass |
| Online package names against archlinux.org and AUR RPC | Pass: 131 official, 4 AUR, 2 local (`flux-browser`, `flux-office`), 3 linux-surface-repo names not checked online |

The three names not checked online are `linux-surface`, `linux-surface-headers`, and `iptsd`; they come from `https://pkg.surfacelinux.com/arch/` and are resolved by pacman inside the build container.

The AUR names checked are `calamares 3.4.2-2`, `wvkbd 0.21-1`, and `onedrive-abraunegg 2.5.12-1`. Their PKGBUILDs were read: `calamares` depends only on official packages; `onedrive-abraunegg` needs `d-runtime` (provided by official `liblphobos`) and `d-compiler` (provided by official `ldc`). `tools/build-aur.sh` installs `ldc` and `liblphobos` before building.

`flux-browser` is **local source** in `browser/`, not on the AUR. `tools/build-aur.sh` copies `browser/` and runs `makepkg` with `browser/PKGBUILD`; it is reported as `local source` by `tests/check-packages.py`. Vivaldi is gone from every package list, the default apps, the desktop entries and `docs/browser.md`. `qt6-webengine 6.140.1-1`, `iwd 3.12-2` and `earlyoom 1.9.0-1` are in `extra`. Base fonts are only `ttf-jetbrains-mono-nerd` and `ttf-dejavu`. Flux Office is local source in `office/`, built by `tools/build-aur.sh` as `flux-office` and reported as `local source` by `tests/check-packages.py`. It is in the base image through `packages/aur.list` and `profiles/flux/packages.x86_64`; ONLYOFFICE and LibreOffice are absent from every package list and control script. `flux-office.desktop` is named **Flux Office**, and `.docx`, `.xlsx` and `.pptx` default to it. The `schoolwork` group does not install or remove Flux Office.

**Flux Browser and Flux Office C++ have not been compiled here.** This host has no `cmake`, `g++`, `qmake6`, Qt6 or `libzip` development files (`command -v` found only Python and curl). The static checks inspect the source text and package recipe; the first real compile happens in the Linux build.

### Installer safety patch: what was checked

`installer/calamares/flux-calamares-safety.py` was run against the Calamares 3.4.2 `ChoicePage.cpp`, `PartitionPage.cpp`, `DeletePartitionJob.cpp`, `FormatPartitionJob.cpp`, and `ResizePartitionJob.cpp` sources fetched from the Calamares repository. All six edits applied to the exact source text. The patched C++ has **not** been compiled here; CI builds it through the Calamares AUR package.

What the patch does:

- Hides **Replace a partition** and **Install alongside**.
- Refuses **New Partition Table** in manual mode when the disk has NTFS, BitLocker, FAT/EFI, exFAT or unknown existing partitions.
- Makes Delete, Format and Resize jobs fail before any disk command if the target is NTFS, BitLocker, FAT/EFI, exFAT or unknown.
- Shows a clear message on the partition page when no Windows install is found.
- Leaves **Erase disk** (explicit whole-disk wipe) and creating a new partition in free space working.

### Not available on this host

`podman`, `docker`, `qemu-system-x86_64`, `mkarchiso`, `pacman`, `shellcheck`, `qmllint`, `jq`, `PyYAML`, `cmake`, `g++` and Qt6 are not installed. No check that needs Linux, a container, QEMU, a C++/Qt build, `qmlint`/`qmllint`, or a real Surface was run.

## Static checks

Run:

```bash
bash tests/static-checks.sh
python3 tests/check-packages.py
```

| Check | What it proves | Limit |
|---|---|---|
| `bash -n` | Shell syntax parses | Does not run the script |
| Optimisation and cut config | btrfs zstd+discard; zram; swappiness; earlyoom args; iwd/networkd/resolved; no NetworkManager/wpa_supplicant/ModemManager/Vivaldi; 2 font packages; printer off; Flux Browser and Flux Office files/features; OneDrive | Static text only; does not compile the apps or prove services run |
| Python compile | Python syntax is valid | Does not run the tool |
| TOML/KDL checks | Config files are well formed | Does not prove the program accepts every key |
| Calamares YAML check | Files start with `---` and have no tab indentation | PyYAML not present here; schema not validated |
| Calamares safety patch | Patch script applies cleanly to fetched 3.4.2 sources (run here) | Not compiled here; AUR build tests that |
| Shell patch apply + QML checks | Patches match upstream, QML delimiters balance, touch hooks exist | Does not run QML or type-check properties |
| Desktop entries | Required keys and `Exec` targets exist | Does not prove launch works |
| Secret scan | No OpenRouter-style key is in the repo | Does not prove runtime privacy |
| Boot entry tests | Entry names, kernel paths, Windows detection, btrfs subvol option, ESP backup, low-space refusal | Stub `bootctl`, `findmnt`, `df`; real `efibootmgr` untested |
| CLI tests | Built-in Flux Browser default, Flatpak swap and return, AI key file and input rejection, group package arguments, `install-printer` enables only `cups.socket` and disables auto-scan | Stub `flatpak`, `pacman`, `id`, `systemctl`; no real package manager |
| Flux Office CLI tests | `flux office` calls `/usr/bin/flux-office`, groups show Flux Office built in, schoolwork installs only its packages, restores launcher/defaults, no Flatpak ONLYOFFICE, remove keeps Flux Office and launcher | Stub `pacman`, `flatpak`, `systemctl`, `xdg-mime`, `runuser`; no real packages or desktop |
| Flux Office fixtures | DOCX/XLSX/PPTX have content types, root relationships, main parts and valid XML; corrupt files are not ZIPs | Does not run the C++ reader/writer |
| OneDrive/perf tests | OneDrive config has sync folder and excludes, token not printed, pause/resume markers, `flux perf` plain-text output | Stub `onedrive`, `systemctl`, `free`, `swapon`, `zramctl`, `ps`, `systemd-analyze`; no Microsoft sign-in |
| Wi-Fi helper tests | `flux-wifi` status/list output, connect with/without password, disconnect, forget, radio on/off, enterprise refusal | Stub `iwctl`; no real Wi-Fi hardware or iwd daemon |
| Flux Browser source checks | C++ contains tabs, find, zoom, full screen, print to PDF, private window, tab discard, keyboard toggle, ad block interceptor and cosmetic CSS; starter filters >100 KiB; weekly timer; build script builds `browser/` | Not compiled; no runtime UI, network, filter, RAM or sleep test |
| Rollback tests | Snapshot fstab rewrite, rollback kernel copy, entry rewrite, default change, low-space refusal, ext4 refusal | Stub btrfs/findmnt/df; real boot from a snapshot untested |

## What must be checked on Linux, before the Surface

Run one of:

- the **Flux build** GitHub Actions workflow, or
- `./tools/build-iso.sh` on a Linux machine with podman or docker, about 20 GB free.

The build must produce `out/flux-os-0.1.0-x86_64.iso` and `out/flux-os-0.1.0-x86_64.iso.sha256`. A failed build is a failed test. The build is where these unverified risks are exercised:

- **Flux Browser compile and link** with Qt6 WebEngine from `browser/CMakeLists.txt` (first real C++/Qt build). This is the largest untested risk.
- AUR builds of Calamares (with the Flux safety patch), wvkbd, and onedrive-abraunegg (D build with `ldc` + `liblphobos`).
- `flux-browser` makepkg from local `browser/` source.
- `linux-surface`, `linux-surface-headers`, and `iptsd` from the Surface repository (stock kernel, not trimmed).
- `pacstrap` resolving `iwd` + `qt6-webengine` + `ttf-dejavu` + `ttf-jetbrains-mono-nerd` only (no Vivaldi/NetworkManager).
- `earlyoom.service`, `iwd.service`, `systemd-networkd.service`, `systemd-resolved.service`, `flux-browser-filters.timer` enabled; docs/man/locales trimmed in built rootfs and live image.
- `mkinitcpio -P` in the installed rootfs and live archiso image.
- `mkarchiso` with our EFI systemd-boot entry and linux-surface kernel name.

### QEMU boot and install

Use OVMF (UEFI) with Secure Boot off. Helper scripts:

```bash
# Headless boot check: waits for multi-user.target on serial, saves build/qemu-serial.log
bash tests/smoke-qemu.sh out/flux-os-0.1.0-x86_64.iso boot

# Interactive offline install over VNC on 127.0.0.1:5901, blank 24 GiB target disk, no network card
bash tests/smoke-qemu.sh out/flux-os-0.1.0-x86_64.iso vnc build/qemu-target.qcow2
```

Both scripts were written on Windows and have **not** been run. Check the serial log if the headless check fails before the target is reached.

Manual pass with VNC:

1. Boot the ISO. Check the live X11 desktop and Calamares within 60 seconds.
2. Check Onboard is visible and types into Calamares fields.
3. Check the desktop right-click menu has **Wi-Fi networks** and **Bluetooth pairing** (Blueman). Open Xournal++ and confirm it starts. No nm-applet or NetworkManager is present.
4. Install to the blank 24 GiB disk with **Erase disk**. No network card is attached, so this is the offline path.
5. Reboot into the installed system from the 24 GiB disk.
6. Log in at ReGreet using `wvkbd` only (hide the host keyboard).
7. Confirm niri starts and the Flux top bar, notch, dashboard and panels work.
8. Check `swapon --show` shows `zram0` of about 4 GiB on an 8 GiB VM.
9. Run `bash /usr/share/flux/tests/measure-idle.sh` with the browser closed and no other apps open. Target: 600 MiB or less. Run `bash /usr/share/flux/tests/measure-app-ram.sh` and `flux perf`; check the boot time and zram lines.
10. Check `systemctl is-active earlyoom` is `active`.
11. Check `mount | grep ' / '` and `mount | grep ' /home '` show `compress=zstd:3` and `noatime`. Check `systemctl is-active cups.socket` is inactive, `systemctl is-active systemd-oomd` is inactive, `systemctl is-active iwd systemd-networkd systemd-resolved` all say active, and `systemctl is-active NetworkManager wpa_supplicant` say inactive. Check `pacman -Qq` has exactly two font packages (`ttf-jetbrains-mono-nerd`, `ttf-dejavu`). Check no `modemmanager` and no WWAN modules in `lsmod`.
12. Start **Flux Office** from the launcher (or run `flux office`). Check the three mode buttons and that it is one process. Open a simple `.docx`, `.xlsx` and `.pptx`; edit and save each, then open the saved file in Word/Excel/PowerPoint on Windows and confirm it opens. Check formulas (`=SUM(A1:A3)`), an unknown function (must show a warning and keep the cell), a corrupt file (must fail and stay unchanged), a read-only complex file (warning, Save disabled), and the full-screen slideshow (Left/Right/Esc). Check the second launcher, Flux Browser as before.
13. If network is added later: `flux browser set firefox`, confirm Firefox opens and Flux Browser stays in `pacman -Q`, then `flux browser set flux-browser`, and confirm Flatpak Firefox is removed and Flux Browser is the default. `flux browser current` must show the right name. Also test `flux browser remove` returns to Flux Browser.
14. With network: use the shell Wi-Fi panel (`flux-wifi`) to join a network, and test `flux-wifi status|list|connect|disconnect|radio`. Ethernet must get DHCP from systemd-networkd. `systemctl start flux-browser-filters.service` must update `/var/lib/flux/browser/filters` and `systemctl status flux-browser-filters.timer` must be active.
15. With network: `sudo flux install-group coding` and `sudo flux remove-group coding`. The install must first print that it took a rollback snapshot.
16. With network: `sudo flux install-group schoolwork`. It must install only its package list, keep Flux Office and its launcher, and set `.docx`, `.xlsx` and `.pptx` defaults. No Flatpak ONLYOFFICE may be installed. Confirm `cups.socket` is active, while `cups-browsed` and `avahi-daemon` stay inactive. `sudo flux remove-group schoolwork` must leave Flux Office and its launcher installed. On a clean VM also test `sudo flux install-printer`: it must install CUPS and enable `cups.socket` only.
17. With a test Microsoft account: `flux onedrive setup`, sign in, wait for the first sync, and check a file created on each side appears on the other. `flux onedrive pause` must stop it; log out and back in and check it stays paused. `flux onedrive resume` must start it. `flux onedrive status` must never print the token. Check an "online only" placeholder file is missing until it syncs down.
18. `sudo flux rollback --list` must show the snapshot. `sudo flux rollback` must rewrite `flux.conf` to use `@snapshots/<name>` and the rollback kernel; reboot and confirm `/` is the snapshot (still with `compress=zstd:3`) and `/home` files are intact.
19. `sudo flux boot next windows` must write a one-shot entry; without Windows, `flux boot list` must report that Windows was not found rather than fail.
20. For the installer safety pass: add a second QEMU disk with a fake Windows layout (EFI FAT partition, Microsoft reserved, NTFS partition, recovery partition). On the Partitions page, Replace and Alongside must be absent. In manual partitioning, New Partition Table and Delete/Format on the Windows or EFI partitions must be refused. On a disk with no Windows, the page must show the "No Windows installation was found" warning. Erase disk on a separate blank disk must still work.

Calamares is interactive. A VNC view plus a manual pass is required for the partition and user pages. A fully unattended Calamares run is not provided.

### ESP safety tests

Use a loopback file or a second QEMU disk with a fake `/EFI/Microsoft/Boot/bootmgfw.efi` and `/EFI/BOOT/BOOTX64.EFI`.

- `flux-boot-install` must copy existing EFI files to `/var/backups/flux-esp` before writing.
- It must leave `/EFI/Microsoft` unchanged.
- It must stop if free ESP space is below kernel + initramfs + 100 MiB.
- The Flux entry, the Flux rollback entry, and the Windows Boot Manager entry must be present after reboot.

## Idle RAM, zram and performance targets

- Installed system: `zram-generator` is in `packages/base.list`; `/etc/systemd/zram-generator.conf` sets `zram-size = ram / 2` with zstd. On 8 GB RAM that is a 4 GiB compressed swap device. `swapon --show` must list `zram0`.
- `/etc/sysctl.d/99-flux-vm.conf` sets `vm.swappiness = 10`, `vm.vfs_cache_pressure = 50`, `vm.page-cluster = 0`, `vm.watermark_boost_factor = 0`, `vm.watermark_scale_factor = 125`, `vm.dirty_background_ratio = 5`, `vm.dirty_ratio = 15`.
- `earlyoom` is installed and `earlyoom.service` is enabled. `/etc/default/earlyoom` prefers browser processes and avoids the compositor, shell and core services. `systemd-oomd` is disabled.
- `/` and `/home` are btrfs with `compress=zstd:3`, `noatime`, `discard=async`; `flux-install-finalize` adds compression/noatime to fstab if missing, and `flux-snapshot` keeps them in snapshots.
- Rootfs and live image trim `/usr/share/doc`, `/usr/share/man`, `/usr/share/info`, `/usr/share/gtk-doc`, `/usr/share/help`, and every `/usr/share/locale` folder except `en*`, `C`, `C.*`.
- `tests/measure-idle.sh` waits 30 seconds, then prints `free -m` used memory, `FLUX_IDLE_USED_MIB`, swap devices, top RSS processes, and boot timings.
- `tests/measure-app-ram.sh` prints total RAM, zram swap, the top 20 processes by RSS, and per-command totals. It is installed at `/usr/share/flux/tests/measure-app-ram.sh`.
- `tests/qemu-idle.sh` builds an 8 GiB btrfs test disk from `build/rootfs`, boots it in QEMU (UEFI, 8 GiB RAM, no network) with a test-only autologin, waits for niri and the shell, runs both installed test scripts, sends the output to the serial port, and powers off. It writes `out/idle-ram.txt` and `out/app-ram.txt` and exits nonzero if the idle target is not met.
- The **Flux build** CI workflow runs `tools/build-iso.sh`, then `tests/qemu-idle.sh`, and uploads `out/idle-ram.txt`, `out/app-ram.txt` and `out/idle-serial.log` with the ISO.
- `flux perf` prints RAM use, top memory apps, boot time, slowest services and zram stats in plain text.

Target table:

| Target | Goal | Result here (2026-12-21) |
|---|---|---|
| Idle RAM, settled, browser closed | 600 MiB or less; stretch 450 MiB | **Not measured**; no QEMU/Linux here |
| Boot to greeter | 20 s or less | **Not measured** |
| Login to usable shell | 5 s or less | **Not measured** |
| zram | about 4 GiB on 8 GiB RAM, zstd | Config verified; **runtime not measured** |
| Per-app RAM | Report works | Script and stub test pass; **real report not run** |
| earlyoom | Active and protecting desktop | Config verified; **runtime not measured** |

**The QEMU idle test was written here but has NOT been run on this host** (no QEMU, no Linux, no ISO). No real idle RAM or boot-time number exists yet. `docs/optimisation.md` lists every change and its measurement method.

| Build | Test machine | Idle RAM (MiB) | Boot to greeter (s) | Login to shell (s) | Target met |
|---|---|---|---|---|---|
| Not yet built | — | — | — | — | — |

## Surface Pro 9 hardware checklist

Only Matt can run this. First do the **Try it from the USB first** checks above, then repeat after install.

### Installed system

- [ ] systemd-boot shows Flux, Flux OS (rollback) after the first snapshot, and Windows; Flux boots by default.
- [ ] Windows still boots from the systemd-boot menu and from the UEFI menu.
- [ ] ReGreet password entry works with the on-screen keyboard.
- [ ] Login reaches niri and the shell within 5 seconds.
- [ ] `swapon --show` lists `zram0` (about 4 GiB on 8 GB RAM). `flux perf` prints zram, RAM, top apps and boot time.
- [ ] `mount | grep ' / '` shows `compress=zstd:3` on `/` and `/home`; `systemctl is-active earlyoom` says active.
- [ ] Idle RAM after settling is 600 MiB or less (`bash /usr/share/flux/tests/measure-idle.sh`).
- [ ] `bash /usr/share/flux/tests/measure-app-ram.sh` shows the top apps and per-app totals.
- [ ] `uname -r` contains `surface`; `dmesg` shows no repeated `ithc` reset failure or ACPI interrupt storm.
- [ ] Screen does not flicker for 10 minutes (`i915.enable_psr=0`).
- [ ] Lock screen keyboard shows automatically, types, submits with Return, and hides/shows with the button.
- [ ] Touch scroll and pinch work in Flux Browser and a native app.
- [ ] Touch calibration feels correct. If not, check `/etc/iptsd.d/91-calibration.conf`.

### Surface extras

- [ ] **Auto-rotate:** rotate the tablet through all four orientations. The screen turns the right way and touch lands in the right place (`flux rotate status`). `flux rotate lock` and **SUPER + SHIFT + R** freeze rotation; `flux rotate unlock` allows it again. `flux rotate set 90` turns it by hand.
- [ ] **Brightness:** brightness keys change the screen; `flux brightness up|down|50%` works; the Rime quick-settings slider works; brightness survives a suspend/resume.
- [ ] **Volume buttons:** the physical volume up/down and mute buttons work after a cold boot (`pinctrl_tigerlake` in the initramfs).
- [ ] **Sleep:** power key and closing the Type Cover suspend the tablet; power or opening the Type Cover wakes it. Check Wi-Fi, touch and keyboard after resume, and battery drain after one hour asleep.
- [ ] **Type Cover:** keyboard, tap to click, two-finger scroll, right-click and drag all work; detach and reattach works; trackpad works after suspend.
- [ ] **AI Start:** **SUPER + ALT + A**, the **AI Start** launcher, and `flux ai start` each open OpenRouter chat and Freebuff together. **SUPER + A** opens the AI wheel.
- [ ] **Setup checklist:** `flux setup` shows the four groups with short descriptions; tapping two and pressing Install installs exactly those two, each after a snapshot.
- [ ] **Office:** Flux Office is in the launcher from first boot and `flux office` opens it. It opens and saves `.docx`, `.xlsx` and `.pptx`, and is the default app for those files. No ONLYOFFICE or LibreOffice is installed. The schoolwork group does not remove Flux Office.
- [ ] **OneDrive:** `flux onedrive setup` signs in, chooses a folder, starts the service, and syncs a test file both ways. `status`, `pause` and `resume` work; pause survives logout. Files marked online only sync down first.
- [ ] **Flux Browser:** `flux browser current` says `flux-browser`; the desktop and dock entry labelled **Flux Browser** opens it; no Vivaldi or browser Flatpak is installed; `flux browser set firefox` and back to `flux-browser` swaps cleanly and removes Flatpak Firefox.
- [ ] **Wi-Fi:** `systemctl is-active iwd systemd-networkd systemd-resolved` are active; `NetworkManager`, `wpa_supplicant` and `modemmanager` are absent; the shell Wi-Fi panel and `flux setup` join a network through iwd; no WWAN modules load.
- [ ] **Fonts:** `pacman -Qq` shows only `ttf-jetbrains-mono-nerd` and `ttf-dejavu`; the shell still shows icons and text.
- [ ] **No default services:** `systemctl is-active cups.socket cups-browsed avahi-daemon packagekit systemd-oomd` reports inactive; no tracker/baloo/plocate or ModemManager is installed; no boot splash appears.

### Groups, browser, updates and dual boot

- [ ] Flux Browser starts and its tabs, touch buttons, on-screen keyboard, ad shield, downloads, print to PDF and private window work; `flux browser set firefox` then `flux browser set flux-browser` swaps and sets the default.
- [ ] Optional groups install and launch.
- [ ] After `flux install-printer` or the schoolwork group, a known printer prints a test page. Auto-scan stays off unless `avahi-daemon` is enabled by hand. Before that, no CUPS service is active.
- [ ] `sudo flux update` takes a snapshot, completes, and reboots.
- [ ] `sudo flux rollback` after an update boots the pre-update snapshot with the old kernel; `/home` files remain.
- [ ] `sudo flux install-group coding` takes a snapshot before installing.
- [ ] Remove the USB and cold boot both systems again.
- [ ] Cameras: front and IR are expected to fail. Rear camera is not promised. Record what appears in `ls /dev/video*`.

## Known untested items

- **Flux Browser compile with Qt6 WebEngine, first launch, all UI features, ad block against real pages, tab sleep, print to PDF, downloads and private window.** No C++ compiler or Qt is on this host.
- `flux-browser` local package build in `tools/build-aur.sh`; AUR builds (Calamares safety patch, wvkbd, onedrive-abraunegg with ldc/liblphobos); checksum.
- QEMU UEFI boot, offline install, first boot (`tests/smoke-qemu.sh` has not been run).
- QEMU/CI idle RAM and per-app RAM measurement (`tests/qemu-idle.sh` has not been run here; no number recorded yet).
- Booting a real btrfs snapshot from systemd-boot and using `flux rollback` after a real kernel update.
- Onboard in the live image and `wvkbd` in the greeter.
- Flux shell touch patches and the iwd Wi-Fi panel in a live Quickshell session. QML is not linted here (`qmllint` is not on this host); no runtime QML test has run.
- Lock screen keyboard and PAM submit.
- iwd + systemd-networkd + systemd-resolved in a real boot: Wi-Fi association, DHCP, DNS, Ethernet, and persistence across suspend; `flux-wifi-menu` in the live X11 session; `flux setup` Wi-Fi.
- **Flux Office compile with Qt6 Widgets + libzip + libxml2, `ctest`, first launch, mode UI, formula engine, OOXML round trips, unknown-function preservation, read-only warnings, slideshow, and real Word/Excel/PowerPoint compatibility.** No C++ compiler or Qt is on this host.
- OneDrive real Microsoft sign-in, two-way sync, pause/resume across login, and online-only files.
- btrfs `compress=zstd:3` / `discard=async` on a real installed disk and rollback boot from a compressed snapshot.
- earlyoom actually kills a heavy browser process before a freeze; new sysctl values after reboot.
- Docs/man/locale trimming in the built rootfs and live image; Flux Browser and shell still work with two fonts only and no non-English locales.
- `flux-browser-filters.timer` firing on schedule and updating lists; `flux install-printer` and CUPS without Avahi auto-scan.
- Stock linux-surface kernel was kept; trimmed-kernel risk and savings were not tested (not built by choice).
- Real `efibootmgr` firmware entry creation (only `--no-nvram` and stub bootctl were tested).
- Calamares interactive pages, the Windows-protection refusal in a real install, and the no-Windows warning on a real disk.
- Auto-rotate mapping, brightness slider, hardware volume buttons, lid/power suspend, Type Cover trackpad: configured but not tested on the Surface.
- Touch, Wi-Fi, Bluetooth, audio, cameras on the Surface.
- Dual boot with Windows and BitLocker.
- Secure Boot. It is intentionally off in version 1.

## Flux Red, Flux AI, AI control and security (new)

Run on a Linux build host, in QEMU, then on the Surface. None of the C++/Qt builds or new runtime behaviour has run on the Windows workstation.

### Windows checks that passed
- Static checks (bash syntax, QML braces after shell patches, required files, desktop entries, secret scan, CRLF check, CRLF in `ai/`, `red/`, `files/`).
- Package-name check for all official and AUR packages, plus local `flux-browser`, `flux-office`, `flux-files`, `flux-ai`, `flux-red`.
- `tests/test-flux-cli.sh` (keyring stub: setup, no plain file, old `ai.env` import and removal, unsafe key rejection).
- `tests/test-ai.sh` (keyring helper, opt-in preview, privacy rules, control gates, kill switch).
- `tests/test-security.sh` (nftables config, hardening files, preinstalled tools, `flux security` audit with stubs, vault, update check).

### Linux build and QEMU checks to do
- [ ] `tools/build-aur.sh` builds and signs `flux-browser`, `flux-office`, `flux-files`, `flux-ai`, `flux-red`, AUR-only tools and AUR packages; `repo-add --sign` DB is trusted by `pacman`.
- [ ] `ai` CMake build: helper, client, context, term bridge, inputd, control and settings compile and link; `red` CTest passes; `files`, browser and office compile.
- [ ] Boot QEMU: `flux-firewall.service` active, `nft list ruleset` shows default drop input/forward, `ss -tuln` has no non-loopback listener, SSH package absent.
- [ ] `flux security` reports firewall on, lock configured, `/tmp` and `/dev/shm` noexec, update timer enabled, root login disabled, signed packages required.
- [ ] `flux security` root encryption shows no without LUKS, yes with a LUKS2 Calamares install (EFI unencrypted, Windows entry kept).
- [ ] Keyring unlock at greetd login; `flux ai setup` stores key; no `ai.env`; `flux ai status` hides key; `flux vault set/list/get/delete` work.
- [ ] No `flux-ai-*` process at login. First request starts helper; idle 5 minutes exits. Measure helper idle/active RAM, panel active, Files, Red empty/typical and broker RAM.
- [ ] Panel: **SUPER+SHIFT+A** opens over focused app; Read window shows indicator and preview; Send sends only after preview; private browser window gives no text; Office, Red, Files and terminal output tail are read; typed terminal input is absent from bridge log.
- [ ] AI control off at login. `flux ai control on` needs ENABLE; badge appears; broker creates/removes two mice and two keyboards on toggle; move/click/type/key/scroll/drag/screenshot work; **SUPER+SHIFT+X** stops all at once; lock, suspend and logout turn it off.
- [ ] Password field: typing refused. Payment field: click refused until `approve payment`, one action only. AI process cannot enable or approve. Audit log has every action and refusal without typed text.
- [ ] Flux Files: folder view, open, new folder, rename, trash; context file has text preview cap.
- [ ] Flux Red: all listed tools start on tap and stop with run; SQLite `red.db` is mode 0600 and output capped; sandbox has read-only system and private home; root tools ask through polkit.
- [ ] Risky tools need a fresh switch each launch and write audit; Wi-Fi warning and restore; keylogger test banner, chosen keyboard, 10-minute stop, no capture while locked; fake network on/off/cleanup and no LAN/WAN route; lab up/status/down with loopback only and memory caps; report preview and PDF; scope/evidence/out-of-scope warnings.
- [ ] Browser: public `http://` upgrades to `https://`; third-party cookies blocked; download warning; no auto-open; sandbox on. Office sandbox has no network.
- [ ] DoT resolves through Cloudflare/Quad9; random Wi-Fi MAC; signed `pacman -Syu`; daily timer and badge; one-tap update.

### Surface tests to do
- [ ] Touch, keyboard, Bluetooth, Wi-Fi, rotation, suspend, lid close lock, dual boot and Secure Boot off.
- [ ] Surface Wi-Fi monitor mode (may drop Wi-Fi; untested adapter support).
- [ ] Real LUKS2 install and unlock with the on-screen keyboard.

### Known gaps from the plan
- Office parsing runs inside the network-isolated Office sandbox, not a separate no-home worker.
- Delete and send actions are not detected automatically; password and payment context gates are best effort.
- Greenbone/OpenVAS is intentionally left out as too heavy for 8 GB RAM.

## Theme, appearance and bar (new)

### Windows checks that passed
- `tests/static-checks.sh` (theme TOML, helper scripts, shell overlays, QML braces, niri keys, no pen package).
- `tests/test-theme.sh` (theme JSON and colours output, bar order validation, Study mode, focus timer, gradient wallpaper, palette search).

### Linux build and Surface checks to do
- [ ] `flux-theme set` and Flux Settings -> Appearance repaint the shell bar, AI panel, Browser, Office, Red, Files, Settings, niri focus ring and foot terminal without logout.
- [ ] Light, dark and system modes; accent and panel colour; blur, radius, bar height, font scale, wallpaper, animation, touch mode and widgets save to `~/.config/flux/theme.toml`.
- [ ] Bar layout editor shows/hides and reorders AI button, security dot, clock, battery and network; the clock face ticks and the digits update.
- [ ] AI button glow: idle violet, thinking teal, AI control red.
- [ ] SUPER+Space command palette finds apps, files, settings, modes and AI actions; Up/Down/Enter work.
- [ ] AI wheel opens from SUPER+A and from the emoji button (keyd -> F20); each action answers on screen. `flux keycode` prints the real emoji key name/code.
- [ ] Emoji picker opens on SUPER+E.
- [ ] Study, Build, Red and Focus modes set accent, bar items, wallpaper and shortcuts; Focus turns DND on and widgets off.
- [ ] Gradient wallpaper button and `flux wallpaper set` change the desktop wallpaper.
- [ ] Notification panel shows DND and focus timer; lock screen big clock and blur only when blur > 0; desktop widget follows the widgets switch.
- [ ] Pen is absent (no libwacom-surface, no pen button, no pen test); touch still works.
