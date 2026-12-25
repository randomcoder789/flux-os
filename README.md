# Flux

Flux is a small, personal Arch Linux system for Matt's **Surface Pro 9 (Intel Core i5-1245U, 8 GB RAM, 256 GB SSD)**. It keeps Windows in dual boot. It uses niri and a fork of the MIT-licensed Rime Shell.

Flux is built for AI work, authorised security testing, coding, engineering, and study. The default image holds the desktop, Surface support, Flux Browser, Flux Office, Flux Files, Flux Red with its preinstalled testing tools, the Flux AI helper and panel, and security hardening. The practice lab (Podman) and Ghidra stay in the optional `hacking` group; the other optional groups add coding, engineering and schoolwork apps.

> **Read this before you boot the USB**
>
> 1. **Suspend BitLocker in Windows.** Open Control Panel, go to BitLocker Drive Encryption, and choose **Suspend protection**. A firmware or boot change while BitLocker is active can make Windows ask for the 48-digit recovery key.
> 2. **Turn off Fast Startup in Windows.** Go to Control Panel, Power Options, "Choose what the power buttons do", and clear **Turn on fast startup**. Then shut down Windows fully once.
> 3. **Shrink Windows inside Windows.** Open Disk Management, right-click `C:`, choose **Shrink Volume**, and leave at least 24 GB free (40 GB is better). Create a **New Simple Volume** in the free space and accept the defaults. The Flux installer needs a real partition and never shrinks Windows for you.
> 4. **Back up your files and keep the BitLocker recovery key.** The installer writes to disks. A backup is your protection.

## What is in this repo

| Path | What it does |
|---|---|
| `docs/design.md` | The design, choices, and limits |
| `docs/surface-pro-9.md` | Surface kernel, packages, settings, and known limits |
| `docs/browser.md` | Flux Browser: features, ad block, tab sleep and how to swap it |
| `docs/ai.md` | OpenRouter key in the system keyring, Flux AI helper and panel, AI control |
| `docs/security.md` | Firewall, encryption, sandboxing, updates, login, AI control and their limits |
| `red/`, `ai/`, `files/` | Sources for Flux Red, Flux AI/control/settings and Flux Files |
| `docs/onedrive.md` | OneDrive sync: setup, pause, limits and excludes |
| `docs/optimisation.md` | Every performance change, what it saves, and how it is measured |
| `docs/test-plan.md` | What is checked, how, and what is still untested |
| `packages/` | Package lists for the default image, live USB, and optional groups |
| `profiles/flux/` | The live USB (archiso) profile |
| `installer/calamares/` | Calamares settings, branding, and module configuration |
| `shell/` | Vendored Rime Shell (MIT) plus Flux patches and config |
| `rootfs/` | The `flux` tool, system services, niri/greeter config, and desktop entries |
| `tools/` | Build scripts |
| `tests/` | Static, package, and QEMU checks |
| `.github/workflows/build.yml` | Builds the ISO on a Linux runner |

## Build the ISO

You need one of these:

- the GitHub Actions workflow **Flux build** on a pushed copy of this repo (its `iso` job saves the ISO as an artifact), or
- an Arch Linux machine with **podman or docker**, about 20 GB free disk, and internet.

On Linux, from the repo root:

```bash
./tools/build-iso.sh
```

The script starts an `archlinux:base-devel` container. It builds the AUR packages (Calamares, wvkbd, onedrive-abraunegg, and the tool packages that exist only on the AUR), the local packages Flux Browser (`browser/`), Flux Office (`office/`), Flux Files (`files/`), Flux AI (`ai/`) and Flux Red (`red/`), the installed root filesystem, and the live ISO. Local packages and the local repository are signed by a Flux build key. The finished files are in `out/`:

```text
out/flux-os-0.1.0-x86_64.iso
out/flux-os-0.1.0-x86_64.iso.sha256
out/flux-os.iso          # shortcut symlink to the same ISO
```

The build needs internet because Arch packages, the linux-surface kernel, AUR recipes and the Qt WebEngine build dependencies are downloaded. Flux Browser is built from this repo. The **installed base does not need internet** for normal use; the weekly filter-list update and optional groups do.

The build container needs about 20 GB free disk. It writes intermediate files under `build/` (set `FLUX_BUILD_DIR=/path` to move them) and leaves the finished ISO in `out/`.

## Make the USB stick

Use an **8 GB or larger** USB stick. This erases the whole stick.

On Windows, use [Rufus](https://rufus.ie/):

1. Pick the USB stick under **Device**. Check the size twice.
2. Choose **SELECT** and pick `flux-os-0.1.0-x86_64.iso` (or the `flux-os.iso` shortcut).
3. Click **START**, confirm the erase warning, and wait.
4. If Rufus asks about ISO mode, choose **Write in DD Image mode**.

On Linux, write the whole disk, not a partition:

```bash
sha256sum -c flux-os-0.1.0-x86_64.iso.sha256
sudo dd if=flux-os-0.1.0-x86_64.iso of=/dev/sdX bs=4M status=progress oflag=sync
```

Replace `/dev/sdX` with your USB stick. Check the name with `lsblk` first. A wrong name erases that disk.

## Prepare the Surface for USB boot

1. Plug in the USB stick.
2. Shut down the tablet. Hold **Volume Up** and press **Power** to open the UEFI settings.
3. In **Security**, suspend BitLocker in Windows first (see the warning at the top), then turn **Secure Boot** off. If the page shows **Secure Core**, turn it off for the install. You can turn Secure Core back on after Flux is installed.
4. Enable **Boot from USB** or set USB storage ahead of the internal disk.
5. Boot the USB. If it does not start, use **Volume Down + Power** to open the boot menu and pick the USB entry.

Secure Boot is **off** in Flux version 1. Flux uses unsigned live media and the linux-surface kernel. Do not re-enable Secure Boot until a later signed version exists. If you turn Secure Boot back on later, turn it off again before booting the Flux USB.

## Try it from the USB first

You can test Flux on the Surface before you install anything. **The live USB does not write to the internal disk until you click Install in Calamares.** Your Windows files, partitions and boot entries stay as they are. If you only want to look, close the installer and reboot.

1. Boot the USB as described above.
2. The Flux live desktop starts and opens the installer (Calamares). To test the desktop first, close the installer window with its **X** button or **Alt + F4**. To open it again, right-click the desktop, open **Terminal**, and run `sudo -E calamares`.
3. Test these things in the live session:
   - **Touchscreen and on-screen keyboard:** tap buttons and text fields. The **Flux keyboard** (styled to the Flux theme) opens by itself when no USB, Type Cover or Bluetooth keyboard is attached. Swipe up from the bottom edge or run `flux keyboard` to show it by hand. In the live image the detector starts from `openbox/autostart`; on the installed system from `flux-autostart`.
   - **Bluetooth:** click the Bluetooth icon in the bottom panel (Blueman), power on the adapter, and pair a device. Blueman is for pairing only.
   - **Wi-Fi:** right-click the desktop and choose **Wi-Fi networks** (`flux-wifi-menu`). Wi-Fi uses iwd + systemd-networkd, not NetworkManager.
      - **Type Cover keyboard and trackpad:** type in a terminal, move the pointer, tap to click, two-finger scroll and right-click.
   - **The installer starts:** open Calamares again (or leave it open at boot), move through the Welcome, Language, Keyboard and Partitions pages, then close it without clicking Install.
4. When you finish, shut down from the desktop menu or run `sudo poweroff`, then remove the USB stick. Windows starts normally.

If something fails in the live session, note it in `docs/test-plan.md` before you install. The live USB has the same `linux-surface` kernel, `iptsd` touch daemon, firmware, calibration, and libinput touch and touchpad support as the installed system, so this is the best low-risk test.

## Install Flux beside Windows

1. Start the live USB. Wait for the desktop and the Flux installer. Touch works. The **Flux keyboard** shows on the desktop when no keyboard is attached. If it is hidden, open it from the panel or run `flux-keyboard show` in a terminal.
2. Use the **Bluetooth** icon on the bottom panel if you want a Bluetooth keyboard or mouse during setup. Right-click the desktop and choose **Wi-Fi networks** to join Wi-Fi. The base install does not need Wi-Fi, but it makes setup easier.
3. In Calamares, choose language, keyboard, and time zone. **Perth** is the default.
4. On the **Partitions** page:
   - If no Windows installation is found, the page shows a clear warning. That is normal on a blank disk.
   - To wipe a whole disk and start again, choose **Erase disk**. This removes everything on the disk you pick.
   - To keep Windows, choose **Manual partitioning** and use only the free space you made in Windows. **Replace a partition** and **Install alongside** are not offered: they can erase or shrink Windows. Manual partitioning also refuses to create a new partition table on a disk with Windows, and refuses to delete, format or resize a Windows or EFI partition.
   - Create a new partition in the free space, mount it at `/` with **btrfs**, and format it. Use btrfs: rollback snapshots need it. The installer creates the `@`, `@home` and `@snapshots` subvolumes for you.
   - Mount the existing EFI partition at `/boot/efi` (usually a 100–300 MB FAT32 partition), **keep its contents**, and do not format it.
   - The installer checks for about 20 GB free on the new root, and about 100 MB free on the EFI partition. It stops with a clear message if there is not enough room. It backs up the EFI files under `/var/backups/flux-esp` on Flux.
5. Create the user **matt**. Give it a password you can type on a touch keyboard. This password is also the `sudo` password. Root login is disabled.
6. Check the summary. The boot loader is **systemd-boot**. The installer adds a **Flux** entry and keeps **Windows Boot Manager** on the same EFI partition. Click **Install** and wait.
7. When it finishes, remove the USB stick and click **Reboot**.

The installer never shrinks Windows and never formats a partition you did not select.

## First start

systemd-boot shows a short menu. It starts Flux by default. Windows is on the same menu; select it with the arrow keys and **Enter**. systemd-boot does not respond to touch, so use the Type Cover, a USB keyboard, or change the default entry (see below).

1. At the login screen, tap the password field and use the on-screen keyboard. Type Matt's password.
2. On the first login, a terminal opens `flux setup`. Follow the questions:
   - Wi-Fi with iwd (you can skip it if you use Ethernet),
   - OpenRouter API key (optional now; you can add it later),
   - install Freebuff and sign in (optional now),
   - optional tool groups: a touch-friendly checklist with **coding**, **engineering**, **schoolwork** and **hacking**, each with a short description. Tap the groups you want, then press **Install**. Nothing is selected by default.
3. Close the setup window when it finishes. Flux is ready. zram compressed swap is already on (about 4 GiB on 8 GB RAM), earlyoom protects against out-of-memory freezes, and btrfs `/` and `/home` use zstd compression. Run `flux perf` to check memory and boot time.

If the touch keyboard does not open in an app, swipe up from the bottom edge, or run `flux keyboard` in a terminal. The lock screen has its own keyboard button.

## Daily use

- **Tap the centre notch** to open the dashboard.
- **Swipe down from the top centre** for the dashboard.
- **Swipe in from the left edge** for the power menu.
- **Swipe in from the right edge** to open the network panel. Bluetooth, audio, and notifications are in the same quick-settings area.
- **Swipe up from the bottom centre** for the on-screen keyboard.
- **Tap the bottom centre** for wallpaper. **Tap the bottom left for the power menu** if the edge swipe is awkward.
- **SUPER + Q** opens the app launcher on a Type Cover or keyboard.
- **SUPER + A** opens the Flux AI wheel. **SUPER + ALT + A** opens OpenRouter chat and Freebuff together.
- **SUPER + SHIFT + A** opens the Flux AI side panel. Press **Read window** to preview what will be sent, then **Send**.
- **SUPER + SHIFT + X** (also **SUPER + CTRL + SHIFT + X**) is the AI control kill switch (`flux-ai-panic`).
- **SUPER + SHIFT + R** locks or unlocks auto-rotation. You can also run `flux rotate lock` / `flux rotate unlock`.
- **Flux Files** (`flux files`) is the small file manager: folders, open, new folder, rename and trash.
- **Flux Red** (`flux red`) is the authorised testing console. All listed tools are preinstalled; every launch is recorded in a private SQLite run log.
- **Volume buttons** change volume; **brightness keys** and `flux brightness up|down|50%` change screen brightness. The shell's quick settings also has sliders.

### Browser: Flux Browser

Flux Browser is the built-in browser. It is a small C++/Qt app in `browser/` that uses Qt WebEngine (Chromium). It has tabs, an address bar, back/forward/reload/stop, home, bookmarks, history, downloads, find in page, zoom, full screen, print to PDF and a private window. Buttons are large for touch, and the Keyboard button opens the on-screen keyboard. It has no sessions, workspaces, mail, calendar, RSS, reading list, sync, VPN, notes, side panel extras or extensions.

Ad blocking is on by default with EasyList and EasyPrivacy. The Shield button shows the blocked count for the page and has a per-site on/off switch. A weekly timer updates the lists. Background tabs go to sleep after 5 minutes and wake when tapped. See `docs/browser.md` for the exact behaviour and limits.

```bash
flux browser current            # usually flux-browser
flux browser set firefox        # install Flatpak Firefox and make it the default
flux browser set zen            # Zen Browser from Flathub
flux browser set librewolf      # LibreWolf from Flathub
flux browser set flux-browser   # return to the built-in browser
flux browser remove             # remove the swapped Flatpak and return to Flux Browser
flux browser open [url]         # open the current browser
```

Flux Browser is part of the OS and stays installed when another browser is selected. The swapped-in Flatpak browser is removed when you return to Flux Browser. The **Flux Browser** launcher is in the app list and dock.

### Performance check

```bash
flux perf                     # RAM use, top memory apps, boot time and zram stats
bash /usr/share/flux/tests/measure-idle.sh      # idle RAM test (target: 600 MiB or less)
bash /usr/share/flux/tests/measure-app-ram.sh   # per-app RAM report
```

The targets are 600 MiB idle RAM (stretch 450 MiB), 20 seconds from power-on to the login screen, and 5 seconds from login to the shell. `docs/optimisation.md` lists every tuning change, including the browser, iwd/networkd, font cuts, printer, no boot splash and the kernel objection, and which numbers are still unmeasured.

### AI, Flux Red and security

```bash
flux ai setup                 # store or move the OpenRouter key in the system keyring
flux ai status                # key, helper and AI control state; never prints the key
flux ai freebuff              # install Freebuff for this user and start login
flux ai start                 # open OpenRouter chat and Freebuff together
flux ai panel                 # open the side panel (also SUPER+SHIFT+A)
flux ai control status        # AI mouse/keyboard control is off by default
flux red                      # Flux Red testing console
flux files                    # Flux Files
flux settings                 # firewall, connections, vault, updates, audit and AI
flux security                 # quick plain security audit
flux vault set NAME           # small password vault in the system keyring
flux firewall status          # nftables firewall state and listening ports
flux updates status           # signed updates waiting from the daily timer
```

The **AI Start** launcher, **SUPER + ALT + A**, and `flux ai start` open OpenRouter chat and Freebuff together. **SUPER + A** and the keyboard emoji key open the Flux AI wheel. The OpenRouter key is stored in the encrypted system keyring (`gnome-keyring`/`libsecret`), never in a plain file or login environment. The shared helper starts on demand and exits after 5 minutes idle. The side panel is opt-in: press **Read window**, check the preview, then **Send**.

AI control creates virtual mice and keyboards only while Matt turns it on with a confirmation. It is off at every login, shows a red badge, needs approval for payment or password-sensitive actions, and has a **SUPER + SHIFT + X** (or **SUPER + CTRL + SHIFT + X**) kill switch. niri has one cursor and one keyboard focus, so AI cannot run two pointers or target a background window. See `docs/ai.md` and `docs/security.md`.

### Next feature wave

- **Keyboard**: profile for the Microsoft Designer Compact Keyboard (21Y-00063). Emoji key opens the Flux AI wheel, snipping key takes a screenshot, search key opens the palette, lock key locks the session, Super+N opens a quick note. Edit keys in Flux Settings -> Keyboard (`flux keys`).
- **Modes**: `flux mode focus|study|build|red` now automates each mode (hosts block, dim, timer, sound, scratch workspace, zram prewarm, night light) and `flux mode exit` restores everything.
- **Touch**: three-finger tap opens the radial pie menu; Super+N quick note saves dated markdown and sends to Flux AI.
- **Panic**: Super+Shift+X stops AI control and shows a decoy essay (locked input, unlocks on the secret word) or a blank screen.
- **Red**: `flux red report TARGET --ai --pdf` makes an engagement report.
- **Extras**: `flux ephemeral` (random MAC and hostname), `flux ambient brown|rain|lofi` in the timer, live RAM/zram bar pill, Flux Camera (`flux camera`), Flux Settings panel (`flux settings`), Flux Link (`flux link`, docs/flux-link.md) and Flux Compute (`flux compute`, docs/flux-compute.md).
- RAM under real loads is measured in the QEMU test; see docs/features.md.

See `docs/features.md` for details.

### Optional tool groups

```bash
flux groups                         # list groups and what is installed
sudo flux install-group coding      # git, Neovim, compilers, Python, build tools
sudo flux install-group engineering # KiCad, FreeCAD, OpenSCAD, Arduino CLI, slicer
sudo flux install-group schoolwork  # PDF, notes, maths, printing (Flux Office is built in)
sudo flux install-group hacking     # practice lab (Podman) and Ghidra; tools and Flux Red are preinstalled
sudo flux remove-group hacking      # remove a group again
```

Optional groups need internet. They are never in the live USB or the default image. Use security tools only on systems you own or have written permission to test.

### Printer

CUPS is kept out of the base image. It is installed only by the `schoolwork` group or by:

```bash
sudo flux install-printer
```

This installs CUPS, printer setup and enables `cups.socket`. The network printer auto-scan service (`cups-browsed`) and Avahi stay **off by default**. Enable `avahi-daemon` by hand only if you need automatic network printer discovery.

### Office: Word, Excel and PowerPoint

**Flux Office** is Flux's own office app and is in the base image. One app has three modes: **Document** (`.docx`), **Spreadsheet** (`.xlsx`) and **Slides** (`.pptx`). It writes real Office Open XML files so OneDrive sync and Windows apps can open them. It is the only office suite in Flux; ONLYOFFICE and LibreOffice are not installed.

- Start it from the launcher (**Flux Office**) or run `flux office`.
- It opens `.docx`, `.xlsx` and `.pptx` files directly. These three file types default to Flux Office.
- It is built on Qt6 Widgets with `libzip` and `libxml2`. It has no web view, no Electron and no embedded office library.
- The `schoolwork` group adds PDF, notes, maths and printer tools; it does not install or remove Flux Office.
- **Very complex layouts can shift, and some features are not supported.** Flux Office shows a read-only warning for files outside its limits, and refuses files it cannot open. Complex files, macros, tracked changes, animations and advanced charts are not edited. A file it cannot open stays untouched. Check important files in Word, Excel or PowerPoint before you rely on the layout.
- RAM targets: 40 MiB empty, 80 MiB typical, 120 MiB for a 10-slide image deck. These are targets, not measured results.

See `docs/office.md` for features, formula functions, limits and safety rules. `docs/optimisation.md` explains the resource target.

### OneDrive

Microsoft has no official OneDrive app for Linux. Flux uses the free, open-source `onedrive-abraunegg` client.

```bash
flux onedrive setup    # sign in, pick the sync folder, start the service
flux onedrive status   # sign-in state, folder, service state and excludes
flux onedrive pause    # stop syncing until you resume (stays paused after login)
flux onedrive resume   # start syncing again
```

After setup, OneDrive starts automatically after each login. The login token stays in `~/.config/onedrive` in Matt's home folder, never in the image. Files marked **online only** in Windows must sync down before you open them in Flux. See `docs/onedrive.md` for what syncs, what does not, and the default exclude list.

### Boot entries

```bash
flux boot list
sudo flux boot default windows      # start Windows on every boot until changed
sudo flux boot default flux         # start Flux again
sudo flux boot next windows         # start Windows for the next boot only
sudo flux boot next flux            # start Flux for the next boot only
sudo flux boot cmdline              # edit Flux kernel options
```

You can also choose **Windows Boot Manager** in the Surface UEFI boot menu. Hold **Volume Down** and press **Power** at startup.

### Updates and security

```bash
flux security          # firewall, listening ports, lock, encryption, updates audit
flux updates status    # updates found by the daily timer
sudo flux update       # snapshot, signed update, Flatpaks, boot sync
```

`flux-update-check.timer` checks daily. The shell badge shows when updates wait. `flux update` first takes a btrfs snapshot of the system root and saves the matching kernel and initramfs on the EFI partition. It then runs a normal signed Arch update (including Flux Browser, Flux Office, iwd and OneDrive), updates system Flatpaks such as swapped browsers, and resyncs the boot entries. Pacman requires signatures; locally built Flux packages are signed with a Flux build key. The firewall denies incoming traffic and SSH is not installed. Root encryption is an optional LUKS2 choice in Calamares. `flux security` and Flux Settings show the current state. Details and limits are in `docs/security.md`.

### Rollback

If an update breaks something, go back to the snapshot taken just before that update:

```bash
sudo flux rollback
sudo reboot
```

`flux rollback` points the Flux boot entry at the pre-update snapshot and its saved kernel. Your files in `/home` stay as they are; only the system root goes back. A **Flux OS (rollback)** entry is also added to the systemd-boot menu. `flux rollback --list` lists snapshots. `sudo flux snapshot` takes one by hand. `flux update` and `sudo flux install-group` take a snapshot automatically and keep the newest three.

Rollback needs a **btrfs** root, which is the installer default. It does not work on ext4; `flux update` stops with a clear message on ext4 before changing anything. Snapshot storage is the `/@snapshots` subvolume, mounted at `/.snapshots`. The EFI partition holds one rollback kernel slot, so leave about 100 MB free there. `/` and `/home` use btrfs `compress=zstd:3` and `noatime`; snapshots keep those options, so rollback works with compression.

## Recovery

If Flux does not start:

1. Boot the Flux USB again.
2. Open a terminal. Your installed disk is mounted with:

   ```bash
   lsblk -f
   sudo mount /dev/nvme0n1pX /mnt      # the Flux root partition
   sudo mount /dev/nvme0n1p1 /mnt/boot/efi
   sudo arch-chroot /mnt
   ```

3. In the chroot:
   - Reinstall the boot entries: `flux-boot-install`
   - Rebuild the initramfs: `mkinitcpio -P`
   - Update the system: `pacman -Syu`
   - Reset Matt's password: `passwd matt`
   - If Flux still boots but an update broke it, you can instead boot normally and run `sudo flux rollback`.
4. Type `exit`, then `reboot`.

If Windows does not start:

1. Start the Surface UEFI menu (Volume Down + Power).
2. Pick **Windows Boot Manager**.
3. If BitLocker asks for a key, use the recovery key from your Microsoft account. This is why you suspend BitLocker first.
4. In Windows, run `bcdedit /set {bootmgr} path \EFI\Microsoft\Boot\bootmgfw.efi` from an administrator prompt only if the Windows entry was changed. Normally the Flux installer does not touch it.

To remove Flux, boot Windows, open Disk Management, delete the Flux root partition, then use `bcdedit /enum firmware` and `bcdedit /delete {id}` to remove the Flux entry. Do not delete the EFI partition or the Windows entry.

## What is not tested

The repository was written on a Windows machine with no Linux container or QEMU. Static checks, the local boot-entry, rollback, OneDrive/perf, Wi-Fi helper, Flux Office CLI, OOXML fixture, AI/control source tests, security-helper tests, theme helper tests and package-name checks were run here. The ISO build, the **Flux Browser, Flux Office, Flux Files, Flux AI, Flux Red and Flux Settings C++/Qt builds and first launches** (there is no C++/Qt toolchain here), AUR builds (including OneDrive and AUR-only tools), QEMU boot, installer including LUKS2, keyring unlock, nftables, DoT, random MAC, IWD/systemd-networkd in a real boot, real idle-RAM and per-app RAM measurement (the QEMU tests are wired into CI but were not run here), OneDrive sign-in, opening real Office files in Flux Office or Microsoft Office, Flux Red tools/lab/fake network/keylogger, AI control with uinput, and all Surface hardware tests (touch, keyboard, Bluetooth, Wi-Fi, rotation, sleep, dual boot) were **not** run here. See `docs/test-plan.md` for the exact test list and results.

## Licences

Flux's own files, including Flux Browser, Flux Office, Flux Files, Flux AI, Flux Red, Flux Settings and the Flux shell overlays, are MIT licensed (see `LICENSE`). `shell/upstream/` is Rime Shell, MIT licensed, with its original `LICENSE`. See `THIRD_PARTY_NOTICES.md`. Qt WebEngine/Chromium, Qt6, libzip, libxml2, EasyList/EasyPrivacy, the OneDrive client and the fonts have their own licences.
