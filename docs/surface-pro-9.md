# Surface Pro 9 (Intel) notes

This image targets the **Intel Core i5-1245U / Core i7** Surface Pro 9. Matt's model is the Core i5-1245U with 8 GB LPDDR5 and a 256 GB Samsung PM9B1 SSD. The mainline Linux kernel lacks some Surface drivers. Flux uses the linux-surface project.

## Packages

From the official linux-surface Arch repository (`https://pkg.surfacelinux.com/arch/`, signing key fingerprint `56C464BAAC421453`):

- `linux-surface` — patched kernel with Surface drivers
- `linux-surface-headers` — headers for kernel modules
- `iptsd` — userspace touch processor for Intel touch controllers
- `libwacom-surface` — Surface pen and tablet descriptions (AUR package, built by the build script). It provides `libwacom` and conflicts with the stock `libwacom` package, so only `libwacom-surface` is installed.

From Arch:

- `linux-firmware`, `linux-firmware-intel`, `intel-ucode`
- `bluez`, `bluez-utils` — Bluetooth
- `iwd` + `systemd-networkd` + `systemd-resolved` — Wi-Fi and Ethernet, replacing NetworkManager and wpa_supplicant. No ModemManager or WWAN support; the Surface has no SIM.

The linux-surface repository stays configured as a `[linux-surface]` section in `/etc/pacman.conf`, so kernel updates arrive with normal system updates.

## Kernel

Flux keeps the **stock `linux-surface` kernel**. A trimmed kernel was considered, but it was objected to and not built: there is no kernel config or Linux/Surface test path here, and removing modules risks Wi-Fi, Bluetooth, touch, audio, suspend or display on the one tablet this image targets. `docs/optimisation.md` explains the objection.

## Kernel command line

Set in `/etc/flux/boot.toml` and written to the systemd-boot entry:

| Option | Why |
|---|---|
| `i915.enable_psr=0` | Stops screen flicker reported on the Surface Pro 9. |
| `pci=hpiosize=0` | Avoids the ACPI interrupt storm on lid close, charger plug-in, Thunderbolt hot-plug, and lid resume. |
| `mem_sleep_default=s2idle` | Forces the modern standby path used on the Intel Surface Pro 9. |
| `quiet` | Less boot text. Remove it with `sudo flux boot cmdline` when debugging. |

## Initramfs

`/etc/mkinitcpio.conf.d/flux-surface.conf` adds `pinctrl_tigerlake` to `MODULES`. Without it, the power and volume buttons can fail because `soc_button_array` loads before the pin controller. The build also adds `i915` to `MODULES` so the display comes up early with the encrypted or multi-disk boot path.

The initramfs is rebuilt after install and after kernel updates. The `linux-surface` preset writes `/boot/initramfs-linux-surface.img` (and a fallback image by default). The boot entry uses the non-fallback image. If the EFI System Partition is small, the installer checks free space before copying anything to it and stops with a message if there is not enough room.

## Touch

- The touchscreen depends on the linux-surface kernel and `iptsd`.
- `/etc/iptsd.d/91-calibration.conf` contains the Surface Pro 9 calibration from the linux-surface wiki. The file is commented with its source. Without it, touch can jump or behave erratically.
- To recalibrate, edit that file and run `sudo systemctl restart iptsd`.
- Touch in apps needs Wayland. Flux runs niri; Flux Browser (Qt WebEngine), most Qt/GTK apps, and Chromium-based Flatpaks use Wayland. Apps under XWayland treat touch as a pointer.

Check after install:

```bash
uname -r                         # must contain "surface"
systemctl status iptsd
ls /etc/iptsd.d/
sudo dmesg | grep -iE 'ithc|ipts|surface' | head
```

If the touchscreen is dead, check that the system booted `linux-surface`, not a stock kernel. `sudo flux boot apply` reinstalls the entry.

## Surface extras: rotation, brightness, volume, sleep, pen and Type Cover

Each row says what Flux sets up, what it needs, and what still needs a real test on the tablet.

| Feature | What Flux configures | Packages or kernel settings | Still needs a real Surface test |
|---|---|---|---|
| **Auto-rotate and rotation lock** | `iio-sensor-proxy` reads the accelerometer. `flux-rotate daemon` (started by `flux-autostart`) turns the sensor orientation into a niri output transform: `normal`, `90`, `180`, `270`. `flux rotate lock` / `unlock` / `toggle` (also **SUPER + SHIFT + R**) freezes or allows rotation by creating `~/.config/flux/rotation-lock`. `flux rotate set 90` rotates by hand. `flux rotate status` prints the state. | `iio-sensor-proxy` (base), niri IPC (`niri msg output eDP-1 transform ...`). | Rotate the tablet in all four directions. Check the screen turns the right way, the lock holds, touch and pen still land in the right place, and auto-rotate stays off while typing. |
| **Brightness keys and slider** | niri binds **XF86MonBrightnessUp/Down** to `brightnessctl set 5%+` / `5%-`. `flux brightness up`, `down`, `status`, or `50%` works from a terminal or shortcut. Rime Shell's quick settings has the brightness slider. | `brightnessctl` (base). The user must be in the `video` group; Calamares adds `matt` to `video`. | Both brightness keys, the shell slider, minimum and maximum brightness, and that brightness does not get stuck after resume. |
| **Volume buttons** | niri binds **XF86AudioRaiseVolume**, **XF86AudioLowerVolume** and **XF86AudioMute** to `wpctl`. `playerctl` is installed for media keys. The physical volume buttons come from the Surface button array. | `linux-surface` kernel, `pinctrl_tigerlake` in `MODULES` (so the buttons work after a cold boot), `wireplumber`, PipeWire, `wpctl`, `playerctl`. | The two hardware volume buttons and mute after a cold boot, and volume changes while the screen is locked. |
| **Sleep and lid** | `/etc/systemd/logind.conf.d/flux.conf`: closing the Type Cover or lid suspends; power key suspends; idle action off. `/etc/systemd/sleep.conf.d/flux.conf`: `AllowSuspend=yes`, `SuspendState=mem`, hibernation off. The kernel uses `mem_sleep_default=s2idle`. | `systemd-logind`, `linux-surface`, `mem_sleep_default=s2idle` kernel option. | Suspend with the power key and by closing the Type Cover. Resume with power or the keyboard. Check Wi-Fi reconnect, touch and keyboard after resume, and battery drain after one hour asleep. Hibernation is not enabled. |
| **Surface Pen** | `libwacom-surface` supplies the Surface pen and tablet descriptions (it replaces `libwacom`). niri and libinput handle pen position, pressure and buttons in Wayland apps. XWayland apps see the pen as a pointer. The live USB and the `schoolwork` group include **Xournal++** for drawing. | `linux-surface`, `libwacom-surface` (AUR, built by `tools/build-aur.sh`), `iptsd` for the shared touch digitiser, niri/libinput, `xournalpp` on the live USB and in `schoolwork`. | Draw in Xournal++ on the live USB and after install. Check pressure, erase button, side buttons, palm rejection and that touch still works after using the pen. |
| **Type Cover keyboard and trackpad** | niri's `input` block enables touchpad `tap`, `natural-scroll`, `dwt` (disable while typing) and mouse natural scroll. libinput handles the Type Cover keyboard and touchpad. | `linux-surface` kernel, `libinput` through niri, `xf86-input-libinput` on the live USB, `libwacom-surface`. | Type, tap, two-finger scroll, right-click and drag. Detach and reattach the Type Cover. Check the trackpad after suspend and after reattaching. |

If auto-rotate turns the wrong way, report the direction. Change the mapping in `/usr/local/bin/flux-rotate` (`right-up`, `left-up`, `bottom-up`). To start without rotation lock, delete `~/.config/flux/rotation-lock`.

## Pen and Type Cover

The Type Cover keyboard and touchpad need the linux-surface kernel. The Surface Pen works through the same touch stack. Flux does not install a separate note-taking app by default; `xournalpp` is on the live USB for the pen test and in the `schoolwork` group.

## Bluetooth, Wi-Fi, audio

- Wi-Fi: Intel AX211; works with `iwlwifi` in `linux-firmware-intel`, `iwd` for association and `systemd-networkd` for DHCP/routing. DNS goes through `systemd-resolved`. The Flux Wi-Fi panel, `flux setup` and `flux-wifi` all use `iwctl`; there is no NetworkManager or wpa_supplicant.
- Bluetooth: Intel AX211; works with BlueZ. It is enabled on the live USB and the installed system. Use the Bluetooth panel in the shell, or `bluetoothctl`. Blueman is kept on the live USB for pairing only.
- Audio: `snd_sof` / `sof-firmware`. Flux includes `sof-firmware` and PipeWire. Speakers and the Type Cover microphone are expected to work; test on hardware.
- WWAN / mobile data: removed. The Surface Pro 9 has no SIM card. ModemManager is not installed, and WWAN kernel modules are blacklisted in `/etc/modprobe.d/flux-no-wwan.conf`.
- Enterprise Wi-Fi (802.1X): the simple `flux-wifi` panel does not create 802.1X profiles yet. Use `iwctl` in a terminal to add the profile.

The live USB uses Blueman for Bluetooth pairing and the **Wi-Fi networks** entry in the desktop right-click menu (`flux-wifi-menu`, iwd) for Wi-Fi, so both are usable **before** install.

## Sleep and power

- Suspend (s2idle) works according to the linux-surface matrix. Screen-off standby saves little power on this model. Expect some battery drain in a bag; shut down for long storage.
- Hibernation is **off** in Flux. If you enable it later, set `HibernateMode=reboot` in `/etc/systemd/sleep.conf.d/` first. The Surface Pro 9 wiki recommends that mode.
- The power and volume buttons need `pinctrl_tigerlake` in the initramfs.
- Shutdown needs a kernel newer than 6.1.12-2 per the linux-surface wiki; the current linux-surface kernel meets that.

## Cameras

This is the largest hardware gap.

- **Front camera:** not supported.
- **IR / Windows Hello camera:** not supported.
- **Rear camera:** the sensor may work with extra libcamera setup on recent kernels, but Flux does not install or promise that setup. Treat the camera as unavailable.
- Video calls need a USB webcam.

Do not expect Face ID or Windows Hello.

## Dual boot with Windows

1. In Windows, suspend BitLocker and turn off Fast Startup (see the README warning).
2. Update Surface firmware and drivers through Windows Update before installing. This can fix firmware-level bugs.
3. Shrink `C:` in Disk Management and create a new partition in the free space. Leave at least 24 GB (40 GB or more recommended).
4. In the Surface UEFI, disable Secure Boot and, if present, Secure Core for the USB boot. Secure Core can block USB boot even when other settings allow it.
5. Install Flux with manual partitioning. Mount the existing EFI partition at `/boot/efi` without formatting it.
6. Boot Windows from the systemd-boot menu with the keyboard, or with Volume Down + Power at startup. Change the default with `sudo flux boot default windows` and switch back with `sudo flux boot default flux`.

The installer checks for about 100 MB free on the EFI partition and stops if it is too full. It backs up the ESP to `/var/backups/flux-esp/` on the Flux root. It does not modify `/EFI/Microsoft`.

## Recovery keys and Windows changes

A firmware change while BitLocker is active can lock Windows at the next start. Suspend BitLocker first, and keep the recovery key. If you turn Secure Boot off, Windows may report that BitLocker protection is suspended; resume it in Windows after you finish firmware changes, or leave it suspended until you finish testing Flux.

## SQ3 / ARM model

The Surface Pro 9 5G uses a Microsoft SQ3 ARM chip. The linux-surface project lists the **Surface Pro 9 (ARM/SQ3) as unsupported**. This image is x86_64 only and will not boot on it. linux-surface has no kernel for it. A separate ARM64 Linux project would be needed; nothing in this repo applies to that model. If Matt's tablet is the SQ3, stop here and use Windows or a dedicated Snapdragon Linux port.

## Sources

- linux-surface supported devices and feature matrix: https://github.com/linux-surface/linux-surface/wiki/Supported-Devices-and-Features
- Surface Pro 9 page: https://github.com/linux-surface/linux-surface/wiki/Surface-Pro-9
- Installation and setup: https://github.com/linux-surface/linux-surface/wiki/Installation-and-Setup
- Camera support: https://github.com/linux-surface/linux-surface/wiki/Camera-Support
- ArchWiki Surface Pro 9: https://wiki.archlinux.org/title/Microsoft_Surface_Pro_9
