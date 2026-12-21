# Flux design

## Goal and target

Flux is a daily Linux system for one person and one tablet: Matt's **Surface Pro 9, Intel Core i5-1245U, 8 GB LPDDR5, 256 GB Samsung PM9B1 SSD**. Windows remains installed. The system is built around AI chat and coding, authorised security testing, coding, engineering, and study. The default install stays small. Tools outside those daily needs are one explicit optional group away.

## Decisions

| Area | Choice | Why |
|---|---|---|
| Base | Arch Linux x86_64, built with archiso | The linux-surface project publishes an Arch kernel and `iptsd`. Rime Shell supports Arch. Arch gives a small package set and a live environment we can fit with a touch keyboard and Bluetooth. Alpine uses musl, which breaks the Qt/Quickshell/Flatpak stack. Fedora bootc gives atomic updates, but replacing its kernel with linux-surface and building a touch-first, Bluetooth-capable installer is much more work for version 1. |
| Compositor | niri | Wayland, scrolling tiling, low memory use, and supported by Rime Shell. It uses fewer resources than Hyprland and fits a tablet better than a stacked desktop. |
| Shell | Fork of Rime Shell, pinned in `shell/upstream` | Rime Shell is MIT licensed and already has the dark top bar, centre notch, and springy dashboard and panels. Keeping it as a fork gives the requested look and avoids a rewrite. The original licence and commit are kept. |
| Browser | Flux Browser, our own C++/Qt6 app on Qt WebEngine (Chromium) | Qt is already in the stack. A native Chromium engine in a small app replaces Vivaldi and Flatpak browsers. It has tabs, bookmarks, history, downloads, find, zoom, full screen, print to PDF, private window, ad blocking and tab sleep. No extensions or extra side panels. Swapping to Firefox/Zen/LibreWolf remains one Flatpak command. |
| Network | iwd + systemd-networkd + systemd-resolved | Replaces NetworkManager and wpa_supplicant. Wi-Fi and Ethernet both use networkd DHCP. No ModemManager or WWAN support; the Surface has no SIM. |
| Office | Flux Office, our own C++/Qt6 Widgets app on `libzip` and `libxml2` | One built-in app with Document, Spreadsheet and Slides modes for `.docx`, `.xlsx` and `.pptx`. In the base image; one launcher and one process. No web view, no Electron and no embedded office library. Complex layouts are read-only with a warning. |
| OneDrive | `onedrive-abraunegg` (AUR) plus `flux onedrive` | No official Microsoft client exists for Linux. The client runs as a user service after `flux onedrive setup`; sign-in stays in `~/.config/onedrive`. |
| AI | Shared C++/Qt6 helper, Rime Shell side panel, keyring key; Freebuff CLI per user | One on-demand helper exits after 5 minutes idle. The OpenRouter key is in the system keyring, never in a plain file or the image. Existing AI Start, AI Chat and Freebuff entries stay. |
| Flux Red | C++/Qt6 Widgets console, PTY runner, SQLite run log, bubblewrap sandbox, Podman lab, fake netns, keylogger test | All listed white-hat tools are preinstalled. Every launch goes through Red. Risky tools need a fresh switch, root tools use polkit, and reports are previewed before export. |
| Flux Files | C++/Qt6 Widgets file manager | Flux had no file manager. Folder view, open, new folder, rename and trash; no web view. |
| Theme | One shared `~/.config/flux/theme.toml`, `flux-theme`, Appearance page in Flux Settings | Flux keeps Rime's spirit with its own cozy, eccentric, futuristic identity. One file repaints the shell, apps, niri and terminal. Details are in `docs/theme.md`. |
| Theme | One shared `~/.config/flux/theme.toml`, `flux-theme`, Appearance page in Flux Settings | Flux keeps Rime's spirit with its own cozy, eccentric, futuristic identity. One file repaints the shell, apps, niri and terminal. Details are in `docs/theme.md`. |
| Security | nftables default deny, optional LUKS2, signed packages, keyring vault, DoT, random Wi-Fi MAC, auto lock, sysctl and tmpfs hardening | `flux security` and Flux Settings report plain state. SSH is absent. Secure Boot stays off in version 1. |
| Boot | systemd-boot | Small, UEFI-only, and easy to edit. Entries are text files on the EFI partition. systemd-boot detects Windows Boot Manager on the same EFI partition. `flux boot` wraps the common changes. |
| Installer | Calamares on an X11 live desktop, with a Flux safety patch | Calamares is mature. X11 on the live USB lets Onboard, Blueman for pairing, the Flux Wi-Fi menu (`flux-wifi-menu`, iwd), and Xournal++ work together with touch. The build applies `installer/calamares/flux-calamares-safety.py` to Calamares: Replace and Alongside are removed, manual mode cannot make a new partition table over Windows, and delete/format/resize jobs refuse Windows, EFI, exFAT and unknown existing partitions. If Windows is not found, the partition page says so. The installed system is Wayland only. |
| Rollback | btrfs subvolumes plus `flux-snapshot` | Calamares mounts the root as `@`, `/home` as `@home`, and `/@snapshots` at `/.snapshots`. Before `flux update` and `install-group`, `flux-snapshot` makes a snapshot of `@`, rewrites the snapshot's root fstab entry, and copies the matching kernel and initramfs to the EFI partition. `flux rollback` points `flux.conf` at that snapshot and kernel. |
| Swap | zram-generator | 8 GB RAM gets a 4 GiB zstd compressed swap device. No disk swap partition or swap file. `vm.swappiness = 10` and related VM tuning are in `/etc/sysctl.d/99-flux-vm.conf`. |
| Memory pressure | earlyoom | One early out-of-memory daemon, tuned to prefer browser processes and protect the shell and compositor. `systemd-oomd` stays off. |
| Filesystem | btrfs with `compress=zstd:3`, `noatime`, `discard=async` | Set at install time in Calamares `mount.conf`, with an fstab guard in `flux-install-finalize`. `flux-snapshot` keeps the options in snapshot fstab entries. |

### Trade-offs accepted

- **Rollback is a single pre-update snapshot, not an atomic image.** Version 1 uses pacman updates with btrfs snapshots before `flux update` and `install-group`. `flux rollback` restores the last pre-update snapshot with its matching kernel. This needs a btrfs root (the default). If the boot loader or disk will not start at all, use the live USB. There is no separate snapshot history beyond the newest three, and no snapshot of `/home` (user files stay as they are).
- **Secure Boot is off.** The live media and linux-surface kernel are unsigned for this project. Windows BitLocker must be suspended before firmware or boot changes. A signed version is later work.
- **Single hardware target.** The image is built for the Intel Surface Pro 9. It also boots in generic x86_64 UEFI virtual machines, which is how it is tested. The SQ3/ARM model is not supported.
- **Own browser, small engine scope.** Flux Browser is our code, but Qt WebEngine is still a large Chromium runtime. It keeps a reduced Adblock Plus engine, not full Brave parity. The source is written here but has not been compiled or run on this host. Users can swap to Zen, Firefox or LibreWolf (Flatpak) in one command; Flux Browser stays installed as part of the OS.

## Boot and install flow

```text
USB (BIOS/UEFI)
  -> archiso -> linux-surface kernel + iptsd + firmware
  -> X11: openbox + tint2 + onboard + flux-wifi-menu + blueman-applet + xournalpp
  -> live "try it" session (no disk changes until Install is clicked)
  -> Calamares (erase whole disk, or manual free-space install; Windows/EFI protected by Flux patch)
       -> unpacks /usr/share/flux/rootfs.squashfs to the target
       -> creates user, locale, hostname, fstab; btrfs @, @home, @snapshots
       -> flux-install-finalize in the target (services, initramfs with pinctrl_tigerlake)
       -> flux-install-boot on the live system
            -> ESP backup, systemd-boot files, Flux and Windows entries
  -> reboot -> systemd-boot -> linux-surface
  -> greetd -> Sway kiosk -> ReGreet + wvkbd
  -> login -> niri -> flux-autostart -> quickshell (Flux shell)
  -> first login -> flux setup (Wi-Fi, AI, one-tap tool groups)
  -> flux update: snapshot @ + matching kernel slot -> pacman update
  -> flux rollback: point flux.conf at the snapshot and reboot
```

## Default image

Default packages are split between `packages/base.list` and `packages/default.list`:

- Arch base, kernel, firmware, microcode, and linux-surface packages
- niri, Quickshell, xwayland-satellite, and portals
- Rime Shell from `shell/upstream`
- PipeWire, WirePlumber, iwd, systemd-networkd, systemd-resolved, BlueZ, UPower, Polkit agent
- greetd, ReGreet, a small Sway greeter session, and `wvkbd`
- `foot`, two font packages (`ttf-jetbrains-mono-nerd`, `ttf-dejavu`), Matugen, awww, screenshot and clipboard tools
- Flux Browser from `browser/` on Qt WebEngine (`qt6-webengine`), with Flatpak only for optional swapped browsers
- Flux Office from `office/` on Qt6 Widgets, `libzip` and `libxml2` (started inside `flux-office-sandbox`)
- Flux Files (`files/`), Flux AI helper/panel/control/settings (`ai/`) and Flux Red (`red/`)
- Theme tools and keyd (`flux-theme`, `flux-mode`, `flux-focus`, `flux-wallpaper`, `keyd`, `wev`, `wtype`), plus the shared theme file
- Theme tools and keyd (`flux-theme`, `flux-mode`, `flux-focus`, `flux-wallpaper`, `keyd`, `wev`, `wtype`), plus the shared theme file
- All Flux Red testing tools preinstalled, plus bubblewrap, nftables, gnome-keyring/libsecret, swayidle, pacman-contrib, cryptsetup and iproute2
- Security config: nftables, daily update timer, optional LUKS2, sysctl, hardened `/tmp` and `/dev/shm`, DoT, random Wi-Fi MAC, auto lock, no root login
- `earlyoom`, iwd + systemd-networkd, the VM tuning and the filter-list timer from `docs/optimisation.md`
- Node.js and npm, only because Freebuff needs them
- the `flux` tool and first-run launchers

No third-party office suite, compiler, CAD tool, mail app, game, or extra browser is in the default image. Flux Office, Flux Files, Flux Red and its listed white-hat tools are built in or preinstalled. Podman and Ghidra stay optional. There is no NetworkManager, wpa_supplicant, ModemManager/WWAN, printing service, network printer auto-scan, file indexer, update checker, boot splash or telemetry by default. `docs/optimisation.md` has the full list.

## Optional groups

| Group | Contents | Notes |
|---|---|---|
| `coding` | git, Neovim, base-devel, clang, cmake, ninja, Python, pip, ripgrep, fd, fzf, tmux, jq, GitHub CLI, gdb | Installed on request. |
| `engineering` | KiCad, FreeCAD, OpenSCAD, Arduino CLI, PrusaSlicer | Large; install only if needed. |
| `schoolwork` | Okular, Xournal++, Qalculate, SymPy, Obsidian, CUPS, printer setup, Avahi | Enables `cups.socket`; Flux Office is built into the base image and stays installed. `cups-browsed` and Avahi stay off by default; `sudo flux install-printer` installs CUPS alone. |
| `hacking` | Podman (practice lab) and Ghidra | The testing tools and Flux Red are preinstalled. ZAP replaces Burp; Burp Suite and Greenbone/OpenVAS are not included. |

`flux install-group <name>` installs a list. `flux remove-group <name>` removes it. Group lists are in `packages/groups/`. No group is included in the live USB or the installed base.

## Desktop and touch

Rime Shell runs from `/usr/share/rime-shell` under niri. The image keeps Rime's dark palette and its single motion system. Flux patches are applied at build time, not mixed into `shell/upstream`:

1. **Branding.** Flux default wallpaper, boot label, launcher entries, and greeter text. Rime's internal data paths stay `~/.config/rime-shell` so upstream updates remain compatible.
2. **Edge gestures.** The shell's existing left, right, and top notch actions are also reachable by touch:
   - tap the centre notch, or swipe down from the top centre, for the dashboard;
   - tap the bottom-left corner, or swipe in from the left edge, for the power menu;
   - tap the right edge, or swipe in from the right edge, for network, Bluetooth, audio, and notifications;
   - tap the bottom centre for wallpaper; swipe up from the bottom centre for the on-screen keyboard.
3. **Surface extras.** `flux-autostart` starts `flux-rotate daemon` (iio-sensor-proxy to niri output transform, with `flux rotate lock` and SUPER + SHIFT + R). niri binds brightness keys and volume keys to `brightnessctl` and `wpctl`. `flux brightness` is a CLI for the slider. logind sleeps on lid close and power key. `iio-sensor-proxy`, `brightnessctl`, `xf86-input-libinput` (live), and `xournalpp` (live and schoolwork) provide the rest. The Surface pen is not supported; touch stays. Details are in `docs/surface-pro-9.md`.
4. **AI hotkey, AI wheel and one button.** SUPER + A (the AI key) and the emoji button on Matt's keyboard (keyd maps it to F20) open the Flux AI wheel (Explain, Fix, Summarise, Rewrite, Screenshot to AI). **SUPER + Alt + A**, the **AI Start** desktop entry, and `flux ai start` open OpenRouter chat and Freebuff together. **SUPER + Space** opens the command palette; the emoji picker is on **SUPER + E**.
5. **On-screen keyboard.**
   - Normal apps use `wvkbd` (Wayland on-screen keyboard) as a bottom layer. `flux keyboard` toggles it.
   - The greeter runs ReGreet with `wvkbd` in a Sway kiosk, so login works without a physical keyboard.
   - The lock screen is a native Wayland session lock. Another program's layer surface cannot draw above it, so the lock screen has an in-surface QML keyboard button. It inserts characters into the same password field and submits through the same PAM path. It adds no unlock path.

After login, niri starts the shell and `wvkbd` stays hidden until requested. This keeps idle RAM low.

## Greeter

`greetd` starts a minimal Sway session with `/etc/greetd/sway.conf`. Sway starts ReGreet and `wvkbd`. ReGreet lists the Wayland sessions in `/usr/share/wayland-sessions`, including Flux. After a successful login, greetd ends the kiosk and starts `/usr/share/wayland-sessions/flux.desktop`, which runs `/usr/local/bin/flux-session`; that script sets the environment and runs `niri`. niri then starts `/usr/local/bin/flux-autostart`, which starts the desktop helpers and the shell. Sway is used only for the greeter; it is not the desktop session.

## Browser layer

Flux Office is built from `office/` by `tools/build-aur.sh` as the local package `flux-office` and installed in the default image. Its launcher is **Flux Office** (`flux-office.desktop`), and `.docx`, `.xlsx` and `.pptx` default to it. The `schoolwork` group does not install or remove it. Details are in `docs/office.md`.

Flux Browser is built from `browser/` by `tools/build-aur.sh` as the local package `flux-browser` and installed in the default image. It uses Qt WebEngine (Chromium) with a C++/Qt front end. It is started through the `flux-browser.desktop` entry (**Flux Browser**). `flux browser set` installs Flatpak Firefox/Zen/LibreWolf and sets it as default; Flux Browser stays installed. `flux browser set flux-browser` or `flux browser remove` removes the swapped Flatpak and returns to Flux Browser. Ad blocking uses shipped EasyList/EasyPrivacy starter copies, updated weekly by `flux-browser-filters.timer`. Details and limits are in `docs/browser.md`.

## AI layer

- `flux ai setup` stores the OpenRouter key in the system keyring (`gnome-keyring` + `libsecret`), moving and removing any old plain `ai.env`. Login shells do not export it.
- A shared C++/Qt6 `flux-ai-helper` starts on demand over a private Unix socket and exits after 5 minutes idle. No login start, web view or Electron.
- The Flux AI side panel is a QML overlay in patched Rime Shell, loaded only while open (**SUPER+SHIFT+A**, launcher, `flux ai panel`). **Read window** is opt-in per use: niri IPC, app context, terminal output tail and `grim` screenshot are previewed before **Send**. Target app is fixed when the panel opens; sources are Browser, Office, Red, Files and terminal. Private browser windows never share context.
- **AI Start** (SUPER + A, launcher, `flux ai start`) opens OpenRouter chat and Freebuff together. **AI Chat** opens OpenRouter chat in Flux Browser. **Freebuff** installs per user and runs `freebuff login` in `~/Projects`.
- `flux-ai-inputd` provides AI mouse/keyboard control only while on: two named uinput mice and two named keyboards, off by default and each login, Matt-only `ENABLE` confirmation, kill switch **SUPER+SHIFT+X** (`flux-ai-panic`), auto-off on lock/suspend/logout, audit log, password typing refused and payment clicks gated by one-time approval. niri has one cursor and one keyboard focus.
- `flux-settings` gives Appearance, Firewall, Connections, Vault, Updates, Audit and AI tabs. Appearance has a live preview and the bar layout editor.
- The Flux AI side panel, palette, bar clock and AI button use the shared theme. The AI context tells the model that the UI is Rime-inspired with its own Flux identity and can be restyled on request.

Details are in `docs/ai.md` and `docs/security.md`.

## Boot and boot entries

systemd-boot lives on the existing EFI System Partition (ESP). The ESP is mounted at `/boot/efi`. The installer stores a copy of the ESP files in `/var/backups/flux-esp` before writing its own loader and entries. It does not touch `/EFI/Microsoft`.

`flux-boot-install` writes:

- `/boot/efi/loader/loader.conf` with default `flux.conf` and timeout 3;
- `/boot/efi/loader/entries/flux.conf` for the `linux-surface` kernel;
- `/boot/efi/loader/entries/windows.conf` only when `/EFI/Microsoft/Boot/bootmgfw.efi` exists on the same ESP.

`flux boot` reads and writes those files, and uses `bootctl set-oneshot` for "next boot" choices. Kernel options come from `/etc/flux/boot.toml` plus the root UUID. Editing `/etc/flux/boot.toml` and running `sudo flux boot apply` regenerates the boot entries. Run `sudo mkinitcpio -P` separately after changing initramfs modules.

Default Surface options:

```text
root=UUID=<root> rw rootflags=subvol=@ quiet
i915.enable_psr=0 pci=hpiosize=0
```

`pinctrl_tigerlake` is forced into the initramfs so the power and volume buttons are reliable.

## Surface Pro 9 support

The build adds the official linux-surface Arch repository. It installs `linux-surface`, `linux-surface-headers` and `iptsd`. The Surface pen is not supported; touch stays. It adds the Surface Pro 9 touch calibration from the linux-surface wiki and leaves a backup comment. `docs/surface-pro-9.md` has the details and limits.

## Resource targets

| Target | Value | How it is checked |
|---|---|---|
| Idle RAM | **600 MiB or less**, stretch 450 MiB | After login, no apps open and browser closed, settled idle. `tests/measure-idle.sh` reports `free -m` used memory. `tests/qemu-idle.sh` boots the built rootfs in QEMU (UEFI, 8 GiB RAM, no network), runs the same script, and records the number in `out/idle-ram.txt`. The CI ISO job runs it. |
| Live USB to installer | 60 s or less | QEMU and bare-metal stopwatch. |
| Installed cold boot to greeter | 20 s or less | QEMU and bare-metal stopwatch. |
| Login to usable shell | 5 s or less | Visual check. |
| Installed base size | About 5 GiB or less | `df` after install, Qt WebEngine runtime included. |

These are targets, not measured results. The actual numbers belong in `docs/test-plan.md` after a build and hardware run.

## Security notes

- The installer image runs as root automatically on the live USB. Do not leave it in an untrusted machine.
- The live user has passwordless sudo for installation. The installed system uses the normal `wheel` group, asks for Matt's password, disables root login and has no NOPASSWD rule.
- nftables denies incoming and allows outgoing by default. SSH is not installed. `flux security` audits firewall, listening ports, lock, encryption, updates and keyring state.
- `/tmp` and `/dev/shm` are nosuid,nodev,noexec; sysctl sets kptr_restrict=2, dmesg_restrict=1, ptrace_scope=1 and unprivileged BPF off; resolved uses DNS-over-TLS; Wi-Fi uses a random MAC; swayidle auto-locks after 10 minutes idle and before sleep.
- Root encryption is an optional LUKS2 choice in Calamares; EFI stays unencrypted. The OpenRouter key and vault use the system keyring. Local Flux packages and the local build repo are signed.
- Flux Red tools are sandboxed with bubblewrap; the practice lab (Podman) and fake network use isolated network namespaces. Office runs in bubblewrap with no network, private `/tmp` and read-only system, but still has home access; the separate no-home parse worker is not done.
- The firmware and kernel are unsigned in version 1. Secure Boot stays off. Details and limits are in `docs/security.md`.

## Known limits

- Rollback is one pre-update btrfs snapshot, not an atomic image.
- No Secure Boot support in version 1.
- Cameras: front and IR do not work. Rear camera is not enabled and not promised.
- Hibernation is off by default and needs `HibernateMode=reboot` if enabled.
- The systemd-boot menu needs a keyboard. The default entry can be changed from Flux or Windows.
- The ARM/SQ3 Surface Pro 9 cannot use this image.
