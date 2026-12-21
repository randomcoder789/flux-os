# Optimisation

Flux is tuned for one tablet: a Surface Pro 9 with 8 GB RAM, an Intel i5-1245U and a 256 GB SSD. This page lists every optimisation, what it is meant to save, and how to measure it. The target table is at the end.

Nothing below is a measured result unless the table says so. This repository was written on Windows with no Linux, C++/Qt toolchain, QEMU or Surface, so runtime numbers are still missing. The check methods are written so Matt or CI can fill them in.

## 1. Fewer background services and less network stack

Flux enables only these system services in the installed image:

| Service | Why it stays |
|---|---|
| `iwd.service` | Wi-Fi association (no NetworkManager, no wpa_supplicant) |
| `systemd-networkd.service` | DHCP and routing for Wi-Fi and Ethernet |
| `systemd-resolved.service` | DNS from networkd |
| `bluetooth.service` | Bluetooth |
| `iptsd.service` | Surface touch digitiser daemon |
| `greetd.service` | Login screen |
| `systemd-timesyncd.service` | Clock sync |
| `earlyoom.service` | Out-of-memory protection (section 4) |
| `flux-browser-filters.timer` | Weekly EasyList/EasyPrivacy update (section 5) |

The systemd system also runs its normal core units (`systemd-journald`, `systemd-udevd`, `systemd-logind`, `dbus`, and so on). There is no desktop environment shell service beyond niri, Quickshell (Rime Shell), and the small user helpers that `flux-autostart` starts: `awww-daemon`, `cliphist` watchers, the Polkit agent, `flux-rotate daemon`, and OneDrive when set up.

What is **not** installed or is disabled by default:

| Removed or off by default | How | What it saves |
|---|---|---|
| ModemManager and all WWAN support | Not in any package list. `/etc/modprobe.d/flux-no-wwan.conf` blacklists `qcserial`, `option`, `cdc_mbim`, `qmi_wwan`, `cdc_wdm` and `wwan`. The Surface has no SIM card. | No modem daemon and no WWAN kernel drivers loaded |
| NetworkManager and wpa_supplicant | Removed from every package list and disabled if a dependency brings a unit in. Replaced by `iwd` + `systemd-networkd` + `systemd-resolved`. | One large daemon and the old supplicant are gone from the running system |
| Printing service (CUPS, Avahi, printer setup) | Not in the default image. Only the `schoolwork` group or `sudo flux install-printer` installs CUPS. Only `cups.socket` is enabled. `cups-browsed` and `avahi-daemon` stay **off by default**, so network printer auto-scan is off. | No idle CUPS/Avahi sockets or mDNS auto-scan daemon on a tablet that does not print every day |
| File indexer (Tracker, Baloo, `plocate`) | Not installed; build and installer also disable any unit if a dependency pulls one in | No index database, no `updatedb` timer, no background disk scans |
| Package update checker | No Pamac, PackageKit or update-notifier is installed. `flux update` is manual only. | No periodic network polls or update applets |
| Telemetry or crash reporting | No telemetry package, no crash reporter, no analytics daemon | No background reporting and no upload traffic |
| `fstrim.timer` | Not enabled. Btrfs uses `discard=async` on the btrfs mounts instead. | One fewer weekly timer; discard runs async in the kernel |
| `systemd-oomd` | Not enabled. `earlyoom` is the one OOM daemon (section 4). | One less daemon and no duplicate killer |
| Vivaldi and Flatpak browsers | Vivaldi is gone from package lists, defaults, desktop entries and docs. Flux Browser is built from `browser/`; no browser Flatpak is in the image. | No Vivaldi package and no browser Flatpak/runtime copy |
| Boot splash | Flux has no Plymouth package, no splash kernel option and no boot splash service. Nothing was there to remove; the systemd-boot menu and text boot stay. | Nothing measured, as requested |
| Rime OS update polling | Shell patch turns off `ReleaseService`'s login timer and `UpdateStateService`'s 30 s re-arm timer | No 8 s login check, no 30 s timer forever (section 7) |

How to check: `systemctl list-units --type=service --state=running`, `systemctl --user list-units --type=service --state=running`, and `systemctl list-timers --all`. Look for cups, avahi, packagekit, tracker, baloo, plocate, systemd-oomd, NetworkManager, wpa_supplicant and ModemManager: they must not appear. Check `systemctl is-active iwd systemd-networkd systemd-resolved` all say active. Check `lsmod | grep -E 'qcserial|qmi_wwan|cdc_mbim|cdc_wdm|option|wwan'` prints nothing.

## 2. Filesystem: btrfs with zstd compression

`installer/calamares/modules/mount.conf` sets btrfs mount options at install time:

```text
options: [ defaults, noatime, compress=zstd:3, discard=async ]
```

- `compress=zstd:3` compresses `/` and `/home` from the first write.
- `noatime` stops a timestamp write on every file read.
- `discard=async` sends TRIM asynchronously, so no weekly `fstrim.timer` is needed.
- The `@`, `@home` and `@snapshots` subvolumes stay the same, so `flux rollback` still works.

`flux-install-finalize` also rewrites the btrfs `/` and `/home` lines in the target `/etc/fstab` to add `compress=zstd:3` and `noatime` if they are missing. That is a second guard.

**Rollback check:** `flux-snapshot` changes only the `subvol=` token in a snapshot's `/` fstab line. `compress=zstd:3`, `discard=async` and `noatime` stay. `tests/test-rollback.sh` starts with those options in the fake fstab and checks they are still present after `begin` and `rollback`. That test passed here (fake btrfs). A real boot from a compressed snapshot still needs a QEMU or Surface test.

What it saves: compressed system and home files use less SSD space and fewer disk writes. Exact savings depend on the data. Check with `compsize /` (not installed by default) or `btrfs filesystem df /` and compare before/after. Not measured here.

## 3. zram, swappiness and VM tuning

- `/etc/systemd/zram-generator.conf`: `zram-size = ram / 2`, `compression-algorithm = zstd`. On 8 GB RAM that is a 4 GiB compressed swap device. No disk swap partition or swap file exists.
- `/etc/sysctl.d/99-flux-vm.conf`: `vm.swappiness = 10`, `vm.vfs_cache_pressure = 50`, `vm.page-cluster = 0`, `vm.watermark_boost_factor = 0`, `vm.watermark_scale_factor = 125`, `vm.dirty_background_ratio = 5`, `vm.dirty_ratio = 15`.

How to check:

```bash
swapon --show
zramctl
cat /proc/sys/vm/swappiness /proc/sys/vm/vfs_cache_pressure /proc/sys/vm/page-cluster
```

What it saves: zram avoids SSD swap wear and lets 8 GB RAM hold more open apps. Low swappiness keeps the desktop responsive. Not measured here; `flux perf` prints zram and memory facts on the machine.

## 4. Early out-of-memory killer: earlyoom

`earlyoom` (official package `extra/earlyoom`) is installed in the base image and enabled as `earlyoom.service`. `systemd-oomd` is disabled.

Configuration in `/etc/default/earlyoom`:

```text
EARLYOOM_ARGS="-r 60 -m 8,4 -s 10,5 --avoid '^(niri|quickshell|greeter|sway|systemd|systemd-journald|dbus-daemon|iwd|systemd-networkd|systemd-resolved|iptsd|earlyoom)$' --prefer '^(flux-browser|QtWebEngineProcess|Web Content|Isolated Web|firefox|chromium|foot)$'"
```

- `-m 8,4` and `-s 10,5`: signal when available RAM drops below 8% and free zram swap below 10%; force-kill below 4% RAM / 5% swap.
- `--avoid` protects the compositor, shell, init, network and touch daemons, and earlyoom itself.
- `--prefer` picks Flux Browser / Chromium and terminals first. A heavy browser tab is the usual cause of a freeze on an 8 GB tablet.
- `-r 60`: log a memory report every 60 seconds.

How to check: `systemctl is-active earlyoom` must say `active`; `journalctl -u earlyoom -n 20` shows it started. Not run here.

## 5. Flux Browser instead of Vivaldi and Flatpak

Flux now has its own **Flux Browser** in `browser/` (C++/Qt6 Widgets + Qt WebEngine, which is Chromium). Vivaldi is removed from package lists, default apps, desktop entries and documentation. No browser Flatpak is in the image.

Why Qt WebEngine:

- Qt is already in the Flux stack for Rime Shell. Qt WebEngine is the lightest option that fits: CEF is not packaged for Arch and needs a larger custom build; ungoogled-chromium is a full separate browser and front end.
- One package (`qt6-webengine`, official extra `6.140.1-1` on 2026-12-21) provides the Chromium engine. The front end is our own small C++ app, not a second browser vendor.
- Vivaldi was about 470 MiB installed. Flux Browser is much smaller as an app, but Qt WebEngine itself is still a Chromium runtime. **Exact installed size and RAM are not measured here** because this host has no compiler or Qt.

What Flux Browser keeps: tabs, address bar, back/forward/reload/stop, home, bookmarks, history, downloads, find in page, zoom, full screen, print to PDF, private window, large touch buttons and the on-screen keyboard toggle.

What is cut: sessions, workspaces, calendar, mail, RSS, reading list, sync, VPN, notes, side panel extras, extensions and any extension gallery. No extension runs in the background. Background tabs sleep after 5 minutes (`QWebEnginePage::LifecycleState::Discarded`) and wake when tapped.

Ad blocking: EasyList and EasyPrivacy starter copies are shipped in `/usr/share/flux/browser/filters/` (2,195,819 and 1,532,991 bytes on 2026-12-21). A weekly `flux-browser-filters.timer` downloads fresh copies to `/var/lib/flux/browser/filters/`. The interceptor blocks requests and injects element-hiding CSS. The Shield button shows a per-page count and a per-site on/off switch. It is a reduced Adblock Plus engine; advanced options and cosmetic exceptions are skipped. Details and limits are in `docs/browser.md`.

`flux browser set|remove|current` still works. `flux browser set firefox|zen|librewolf` installs the Flatpak and makes it the default; Flux Browser stays installed. `flux browser set flux-browser` or `remove` removes the swapped Flatpak and returns to Flux Browser.

What it saves: no Vivaldi package, no Flatpak browser copy, no vendor browser features running. **Not measured**; the C++ app has not been compiled or launched on this host.

## 6. Trimmed image and fonts

The installed rootfs build and the live image remove:

- `/usr/share/doc`, `/usr/share/info`, `/usr/share/man`, `/usr/share/gtk-doc`, `/usr/share/help`.
- All `/usr/share/locale` folders except `en*`, `C` and `C.*`. Only `en_US.UTF-8` is generated.
- Package cache, build files and temporary files (`/var/cache/pacman/pkg`, `/var/tmp`, `/tmp`).
- No games, no second office suite.

Fonts: the base image ships **two font packages only**: `ttf-jetbrains-mono-nerd` (the shell font and icons) and `ttf-dejavu` (fallback). Removed from the lists: `ttf-nerd-fonts-symbols-common`, `noto-fonts-emoji`, `ttf-liberation` (live and schoolwork) and `gsfonts` (schoolwork). If a font is missing for a specific document, the schoolwork group can install one on request; the base stays at two.

How to check: `du -sh /usr/share/doc /usr/share/man /usr/share/locale` should be small/absent; `pacman -Qq | grep -E '^(ttf-|otf-|noto-fonts|gsfonts)'` should show only the two allowed packages. Not measured here.

## 7. Lower shell cost

Rime Shell already gates expensive timers by reference count. Flux patches in `shell/patches/apply.sh` change these files:

| Patch | Change | What it saves |
|---|---|---|
| `src/services/ReleaseService.qml` | `startTimer.running` is `false`. The Rime OS release page check never runs at login. | No process/network probe 8 s after login; no 20-minute retry timer |
| `src/services/UpdateStateService.qml` | The re-arm timer's `running` is `false`. File watches stay. | No 30 s background timer that ran forever because `/run/rime-update/state` and `/run/rime-live/status.json` never exist on Flux |
| `src/popups/WifiTab.qml` | Wi-Fi calls go to `/usr/local/bin/flux-wifi` (iwd), not nmcli/NetworkManager | No NetworkManager dependency in the network panel |

No other shell animation or look is changed. Rime's single motion system stays for the look; `Reduce Motion` in Rime settings turns spatial animation off if wanted. No extra polling or update checker is added.

How to check: open `quickshell` and run `flux perf`; inspect `systemd-analyze` and compare idle RAM with the previous image. Not measured here.

## 8. Office, OneDrive and printer choices that keep the base lean

- **Flux Office** is our own Qt6 Widgets app in `office/`, built as the local package `flux-office` and installed in the base image. It replaces ONLYOFFICE and LibreOffice, which are removed from every package list and control script. One app and one process handle Documents, Spreadsheets and Slides (`.docx`, `.xlsx`, `.pptx`). It uses Qt6 Gui/Widgets, `libzip` and `libxml2` only: no web view, no Electron and no embedded office library. Loading is limited to the used sheet range, pages on demand and one slide at a time. Targets: 40 MiB RSS empty, 80 MiB typical, 120 MiB for a 10-slide deck with small images (image slides are currently read-only); cold start 2.5 s, warm start 1 s. **These are targets, not measured results.** Complex files open read-only with a warning; a file that cannot open stays untouched. Details are in `docs/office.md`.
- **OneDrive** uses the AUR package `onedrive-abraunegg` (2.5.12-1; `d-runtime` from `liblphobos`, `d-compiler` from `ldc`). It adds no background daemon until `flux onedrive setup` runs. See `docs/onedrive.md`.
- **Printer**: CUPS, `cups-filters` and `system-config-printer` are only in `schoolwork` or installed with `sudo flux install-printer`. `cups.socket` is enabled; `cups-browsed` and `avahi-daemon` stay off by default, so network printer auto-scan is off. Check with `systemctl is-active cups-browsed avahi-daemon` (must be inactive).

## 9. Kernel: stock linux-surface kept (objection to trimming)

Flux **keeps the stock `linux-surface` kernel** and does not ship a trimmed custom kernel in this round. This is a deliberate objection:

- There is no linux-surface kernel config or build recipe in this repo, and no Linux build or Surface hardware here to test a cut kernel.
- Removing virtualisation, old network drivers and unused sound drivers needs the exact Surface Pro 9 module set. A wrong cut can remove Wi-Fi (`iwlwifi`), Bluetooth, touch (`iptsd` needs HID), audio (`snd_sof`), keyboard/trackpad, suspend or display support.
- The Surface Pro 9 is one tablet; a failed cut costs a full USB rescue, while the stock kernel is known to boot.

The stock kernel stays in `packages/base.list` (`linux-surface`, `linux-surface-headers`). If a trimmed kernel is wanted later, it should be a separate package built from the pinned linux-surface config with a QEMU smoke boot and a full Surface hardware checklist before it becomes the default. What it saves is **not measured** because it was not done.

## 10. Measurement tools

Run these on the installed system as Matt:

```bash
bash /usr/share/flux/tests/measure-idle.sh      # idle RAM after 30 s settle
bash /usr/share/flux/tests/measure-app-ram.sh   # per-app RAM report
flux perf                                       # RAM, top apps, boot time, zram
```

`tests/qemu-idle.sh` (CI ISO job) runs `measure-idle.sh --no-sleep` and `measure-app-ram.sh` on an 8 GiB QEMU/UEFI boot of the built rootfs with no network. It saves `out/idle-ram.txt`, `out/app-ram.txt` and `out/idle-serial.log`.

## Target table

| Cut or target | Goal | How it is measured | Result here |
|---|---|---|---|
| Idle RAM, settled, browser closed | **600 MiB or less**; stretch **450 MiB** | `measure-idle.sh`, `out/idle-ram.txt`, QEMU and Surface | **Not measured** (no Linux or QEMU) |
| Boot to greeter | **20 s or less** | `systemd-analyze`, QEMU and Surface stopwatch | **Not measured** |
| Login to usable shell | **5 s or less** | `systemd-analyze`, journal and visual check | **Not measured** |
| zram | 4 GiB (half of 8 GB), zstd, in use | `swapon --show`, `zramctl`, `flux perf` | Config checked statically; **not measured** |
| Per-app RAM | Report ready | `measure-app-ram.sh` | Script written; **not run** on Flux |
| btrfs compression | `/` and `/home` use `zstd:3` | `mount` / `/proc/mounts`; rollback test | Config and fake-btrfs rollback test passed; **not measured** on a real disk |
| earlyoom | Active and protects desktop | `systemctl is-active earlyoom` | Config checked; **not run** |
| Installed base size | Keep the default image lean | `df` after install | **Not measured** |
| ModemManager + WWAN | No modem daemon, no WWAN modules | `pacman -Q modemmanager`; `lsmod` check | Absent from lists and blacklisted; **runtime not measured** |
| NetworkManager + wpa_supplicant -> iwd + networkd + resolved | Fewer network daemons; Wi-Fi and Ethernet work | `systemctl is-active` on all five; Wi-Fi join and DHCP test | Config and stub helper test passed; **not measured** in a real boot |
| Fonts | 2 or 3 font packages only | `pacman -Qq` font filter; package size compare | Lists cut to 2; **size not measured** |
| Printer | CUPS only from schoolwork/`install-printer`; auto-scan off | `systemctl is-active cups.socket cups-browsed avahi-daemon` | Config and command checks passed; **not run** |
| Flux Browser | Small native browser, lower RAM than Vivaldi/Flatpak | `du` of package, `flux perf`, `measure-app-ram.sh` with browser open | Source and stub tests only; **not compiled or measured** |
| Flux Office | 40 MiB empty, 80 MiB typical, 120 MiB for a 10-slide image deck (image slides currently read-only); cold start 2.5 s, warm 1 s | `VmRSS` / `measure-app-ram.sh` with one file open; stopwatch start | Source, CLI and OOXML fixture tests only; **not compiled or measured** |
| ONLYOFFICE -> Flux Office | Remove the Flatpak office suite; no ONLYOFFICE in base or schoolwork | `flatpak list --system`; `pacman -Q flux-office`; package list checks | ONLYOFFICE gone from lists/scripts; **not run** on a built image |
| Trimmed linux-surface kernel | Lower RAM and image size | Kernel size, `lsmod`, Surface hardware test | **Not done (objected)**; stock kernel kept |
| Boot splash | None | No Plymouth/splash package or kernel option | None existed; **nothing to remove, not measured** |
| Ad filter lists | Starter copy plus weekly update | Files in `/usr/share` and `/var/lib`, timer status | Starter files 2,195,819 and 1,532,991 bytes; **timer not run** |

Exact source-level checks that did run on this host are listed in `docs/test-plan.md` (static checks and package-name checks). Package facts came from the Arch package API on 2026-12-21: `qt6-webengine 6.140.1-1` and `iwd 3.12-2` are in `extra`; `earlyoom 1.9.0-1` is in `extra`; `onedrive-abraunegg 2.5.12-1` is in the AUR; `qt6-base`, `libzip` and `libxml2` are official packages; `flux-browser` is local source in `browser/` and `flux-office` is local source in `office/`. ONLYOFFICE is not used.

## Security services and memory targets (new)

- Enabled security units: `flux-firewall.service`, `flux-update-check.timer` (daily), `flux-red-netns-clean.service` (cleanup only), `tmp.mount`, `dev-shm.mount`. The firewall is nftables with one small inet table; the update timer runs briefly once a day.
- Not started at login: `flux-ai-helper` (on demand, exits after 5 minutes idle), `flux-ai-inputd` (only while Matt turns control on), Flux AI panel (built only while open), Flux Red, Flux Files, Flux Settings.
- Targets to measure in QEMU and on the Surface:
  - idle with no AI process at login;
  - `flux-ai-helper` 0 MiB idle, about 40 MiB active;
  - AI panel about 40 MiB while open and 0 when closed;
  - Flux Files about 40 MiB;
  - Flux Red about 60 MiB empty, 100 MiB typical without tool children;
  - `flux-ai-inputd` about 10 MiB only while control is on.
- The preinstalled testing tools add disk size, not idle RAM. They run only when started from Flux Red.
