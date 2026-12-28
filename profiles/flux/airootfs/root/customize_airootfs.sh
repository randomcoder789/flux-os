#!/usr/bin/env bash
# Flux live image customisation. Runs once inside the airootfs chroot.
set -euo pipefail

# Live user. The password is only for this live USB and is documented in README.
if ! id flux >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash --groups wheel,network,audio,video,render,input,storage,optical flux
fi
printf 'flux:flux\n' | chpasswd

# Live services: iwd + systemd-networkd for network, Bluetooth, Surface touch,
# and autologin on tty1. No NetworkManager, ModemManager or wpa_supplicant.
for unit in iwd.service systemd-networkd.service systemd-resolved.service bluetooth.service iptsd.service getty@tty1.service; do
  systemctl enable "$unit" >/dev/null 2>&1 || true
done
for unit in NetworkManager.service ModemManager.service wpa_supplicant.service; do
  systemctl disable "$unit" >/dev/null 2>&1 || true
done
# arch-chroot bind-mounts /etc/resolv.conf while this script runs. Set the
# symlink now if possible; otherwise systemd-tmpfiles sets it on first boot.
if mountpoint -q /etc/resolv.conf 2>/dev/null; then
  mkdir -p /etc/tmpfiles.d
  printf 'L+ /etc/resolv.conf - - - - /run/systemd/resolve/stub-resolv.conf\n' > /etc/tmpfiles.d/flux-resolv.conf
else
  ln -sfn /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
fi
systemctl set-default multi-user.target >/dev/null 2>&1 || true

# Locale for Calamares and the X11 session.
if [ -f /etc/locale.gen ]; then
  sed -i 's/^#\s*en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
  locale-gen >/dev/null 2>&1 || true
fi
printf 'LANG=en_US.UTF-8\n' > /etc/locale.conf

# Trim docs, man pages, build leftovers and unused locales from the live image too.
rm -rf /usr/share/doc /usr/share/info /usr/share/man /usr/share/gtk-doc /usr/share/help
if [ -d /usr/share/locale ]; then
  find /usr/share/locale -mindepth 1 -maxdepth 1 -type d ! -name 'en*' ! -name 'C' ! -name 'C.*' -exec rm -rf {} +
fi
rm -rf /usr/include /usr/share/aclocal /usr/share/i18n/charmaps /usr/share/i18n/locales /var/cache/pacman/pkg/* /var/lib/pacman/sync/* /var/tmp/* /tmp/* 2>/dev/null || true
find /usr/lib /usr/lib64 -name '*.a' -type f -delete 2>/dev/null || true
find /usr -type d -name '__pycache__' -prune -exec rm -rf {} + 2>/dev/null || true
find /usr -name '*.pyc' -type f -delete 2>/dev/null || true
# Keep only Surface Pro 9 firmware (Intel Wi-Fi/Bluetooth/GPU/IPU camera + regulatory DB).
if [ -d /usr/lib/firmware ]; then
  for entry in /usr/lib/firmware/*; do
    base="$(basename "$entry")"
    case "$base" in
      intel|i915|xe|iwlwifi|regulatory.db|regulatory.db.p7s|ibt-*|LICENSE*|WHENCE*) ;;
      *) rm -rf "$entry" ;;
    esac
  done
fi

# Rebuild the live initramfs after all packages are installed, then verify it.
# The archiso hook is the mount handler for the live medium, and memdiskfind
# comes from syslinux. Without them the ISO drops to an emergency shell.
mkinitcpio -P
initrd=/boot/initramfs-linux-surface.img
[ -r "$initrd" ] || { echo "live initramfs missing: $initrd" >&2; exit 1; }
lsinitcpio "$initrd" > /tmp/flux-initrd-list
if ! grep -q 'hooks/archiso' /tmp/flux-initrd-list; then
  echo "live initramfs is missing the archiso hook (install mkinitcpio-archiso)" >&2
  exit 1
fi
if ! grep -q 'bin/memdiskfind$' /tmp/flux-initrd-list; then
  echo "live initramfs is missing memdiskfind (install syslinux)" >&2
  exit 1
fi
rm -f /tmp/flux-initrd-list

# Keep live state fresh. mkarchiso writes "uninitialized" to /etc/machine-id
# after this script, which systemd treats as a first boot. The live profile
# masks systemd-firstboot.service (etc/systemd/system/systemd-firstboot.service
# -> /dev/null) so the interactive first-boot wizard never blocks the live
# desktop on the console.
: > /etc/machine-id
rm -f /root/flux-live-done
