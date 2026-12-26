#!/usr/bin/env bash
# Build the installed-system root filesystem and pack it as rootfs.squashfs.
# Run inside the Arch build container as root, after tools/build-aur.sh.
set -euo pipefail
# shellcheck source=tools/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

need_root
need_cmd pacstrap
need_cmd arch-chroot
need_cmd mksquashfs
[ -f "$AUR_REPO/flux-aur.db.tar.gz" ] || die "local AUR repo missing. Run tools/build-aur.sh first."

write_build_pacman_conf

ROOTFS="$BUILD_DIR/rootfs"
rm -rf "$ROOTFS"
mkdir -p "$ROOTFS" "$BUILD_DIR"

# calamares is needed only on the live USB. The installed OS gets wvkbd and
# keyd remaps the emoji key for the AI wheel.
mapfile -t ROOTFS_PKGS < <(
  list_packages "$FLUX_ROOT/packages/base.list" \
                "$FLUX_ROOT/packages/default.list" \
                "$FLUX_ROOT/packages/aur.list" | grep -vx 'calamares'
)
log "installing ${#ROOTFS_PKGS[@]} packages with pacstrap"
pacstrap -C "$PACMAN_CONF" -M "$ROOTFS" "${ROOTFS_PKGS[@]}"

log "copying Flux files over the new root"
cp -a "$FLUX_ROOT/rootfs/." "$ROOTFS/"
# pacstrap -M skipped the host mirrorlist; the installed system needs one for updates.
mkdir -p "$ROOTFS/etc/pacman.d"
cp -f "$MIRRORLIST" "$ROOTFS/etc/pacman.d/mirrorlist"

log "applying the Flux Rime Shell patches"
rm -rf "$ROOTFS/usr/share/rime-shell"
"$FLUX_ROOT/shell/patches/apply.sh" "$ROOTFS/usr/share/rime-shell"

log "installing optional group lists and desktop entries"
mkdir -p "$ROOTFS/usr/share/flux/groups" "$ROOTFS/usr/share/applications"
cp -f "$FLUX_ROOT"/packages/groups/*.list "$ROOTFS/usr/share/flux/groups/"
# Flux Office is in the base image, so its launcher is always installed.
for desktop in "$FLUX_ROOT"/rootfs/usr/share/flux/applications/*.desktop; do
  cp -f "$desktop" "$ROOTFS/usr/share/applications/"
done
# The idle-RAM test is installed so Matt and the QEMU test can run the same script.
mkdir -p "$ROOTFS/usr/share/flux/tests"
cp -f "$FLUX_ROOT/tests/measure-idle.sh" "$ROOTFS/usr/share/flux/tests/measure-idle.sh"
cp -f "$FLUX_ROOT/tests/measure-app-ram.sh" "$ROOTFS/usr/share/flux/tests/measure-app-ram.sh"
cp -f "$FLUX_ROOT/tests/measure-load-ram.sh" "$ROOTFS/usr/share/flux/tests/measure-load-ram.sh"
chmod 0755 "$ROOTFS/usr/share/flux/tests/measure-idle.sh" "$ROOTFS/usr/share/flux/tests/measure-app-ram.sh" "$ROOTFS/usr/share/flux/tests/measure-load-ram.sh"

# Make sure scripts keep their executable bit after copying from Windows hosts.
chmod 0755 "$ROOTFS"/usr/local/bin/flux* "$ROOTFS"/usr/local/bin/flux "$ROOTFS"/usr/share/wayland-sessions/* 2>/dev/null || true
chmod 0440 "$ROOTFS/etc/sudoers.d/99-flux-policy" 2>/dev/null || true
# Public key that verifies locally built Flux packages during image builds.
if [ -f /usr/share/flux/flux-build-key.gpg ]; then
  mkdir -p "$ROOTFS/usr/share/flux"
  cp -f /usr/share/flux/flux-build-key.gpg "$ROOTFS/usr/share/flux/flux-build-key.gpg"
elif [ -f /etc/flux-build-key.asc ]; then
  mkdir -p "$ROOTFS/usr/share/flux"
  cp -f /etc/flux-build-key.asc "$ROOTFS/usr/share/flux/flux-build-key.asc"
fi

cat > "$ROOTFS/root/flux-build-setup.sh" <<'CHROOT'
#!/usr/bin/env bash
# Run once inside the new root by tools/build-rootfs.sh.
set -euo pipefail

log() { printf '[rootfs-setup] %s\n' "$*"; }

log "initialising package keyring"
pacman-key --init
pacman-key --populate archlinux
pacman-key --recv-keys 56C464BAAC421453
pacman-key --lsign-key 56C464BAAC421453

log "locale and time zone"
sed -i 's/^#\s*en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
locale-gen
printf 'LANG=en_US.UTF-8\n' > /etc/locale.conf
ln -sf /usr/share/zoneinfo/Australia/Perth /etc/localtime

log "greeter user"
if ! id greeter >/dev/null 2>&1; then
  useradd --system --home-dir /var/lib/greeter --create-home --shell /usr/bin/nologin greeter
fi
usermod -aG video,render,input greeter

log "enabling the minimal service set"
for unit in keyd.service iwd.service systemd-networkd.service systemd-resolved.service bluetooth.service iptsd.service greetd.service systemd-timesyncd.service earlyoom.service flux-browser-filters.timer flux-firewall.service flux-update-check.timer flux-red-netns-clean.service flux-optimise.timer tmp.mount dev-shm.mount; do
  if systemctl list-unit-files "$unit" 2>/dev/null | grep -q "^$unit"; then
    systemctl enable "$unit"
  else
    printf 'rootfs-setup: warning: unit not found: %s\n' "$unit" >&2
  fi
done

# No root login in the installed image. sudo always needs Matt's password.
chmod 0440 /etc/sudoers.d/99-flux-policy 2>/dev/null || true
passwd -l root >/dev/null 2>&1 || true
usermod -s /usr/bin/nologin root >/dev/null 2>&1 || true
# Extreme optimisation: no printing, file indexer, update checker or telemetry by default.
# These units are only present if a package pulled them in; disable if found.
for unit in NetworkManager.service ModemManager.service wpa_supplicant.service \
            cups.service cups.socket cups-browsed.service avahi-daemon.service packagekit.service \
            systemd-oomd.service tracker-miner-fs.service tracker-miner-fs-3.service \
            baloo_file.service plocate-updatedb.timer; do
  systemctl disable "$unit" >/dev/null 2>&1 || true
done

# iwd + systemd-networkd use systemd-resolved for DNS.
# arch-chroot bind-mounts /etc/resolv.conf, so skip it while it is mounted.
if ! mountpoint -q /etc/resolv.conf 2>/dev/null; then
  ln -sfn /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
fi

# Flux Browser is built from browser/ by build-aur.sh and installed from the
# local repository. No external browser or Flatpak browser is in the image.
log "building initramfs for linux-surface"
mkinitcpio -P

log "trimming docs, man pages, unused locales, firmware and build state"
rm -rf /usr/share/doc /usr/share/info /usr/share/man /usr/share/gtk-doc /usr/share/help
if [ -d /usr/share/locale ]; then
  find /usr/share/locale -mindepth 1 -maxdepth 1 -type d ! -name 'en*' ! -name 'C' ! -name 'C.*' -exec rm -rf {} +
fi
# Build-only leftovers: headers, static libraries, Python bytecode, package cache.
rm -rf /usr/include /usr/share/aclocal /var/cache/pacman/pkg/* /var/lib/pacman/sync/* /var/tmp/* /tmp/* 2>/dev/null || true
find /usr/lib /usr/lib64 -name '*.a' -type f -delete 2>/dev/null || true
find /usr -type d -name '__pycache__' -prune -exec rm -rf {} + 2>/dev/null || true
find /usr -name '*.pyc' -type f -delete 2>/dev/null || true
# Keep /usr/share/i18n/charmaps and /usr/share/i18n/locales: Calamares runs
# locale-gen in the target (localecfg) to generate the language that the user
# picks on the locale page.
# Keep Surface Pro 9 firmware only (Intel Wi-Fi/Bluetooth/GPU/IPU camera + regulatory DB).
# Trim the very large GPU/SoC firmware sets for hardware this image does not target.
if [ -d /usr/lib/firmware ]; then
  for entry in /usr/lib/firmware/*; do
    base="$(basename "$entry")"
    case "$base" in
      intel|i915|xe|iwlwifi|regulatory.db|regulatory.db.p7s|ibt-*|LICENSE*|WHENCE*) ;;
      *) rm -rf "$entry" ;;
    esac
  done
  # Deduplicate identical firmware files with hardlinks (same bytes, one block).
  python - <<'PYEOF'
import hashlib, os
from pathlib import Path
root = Path("/usr/lib/firmware")
seen = {}
for p in root.rglob("*"):
    if not p.is_file() or p.is_symlink() or p.stat().st_size < 1024:
        continue
    h = hashlib.sha256(p.read_bytes()).hexdigest()
    if h in seen:
        try:
            p.unlink(); os.link(seen[h], p)
        except OSError:
            pass
    else:
        seen[h] = p
PYEOF
fi
# Extra archive/PDF/speech helpers used by the Flux app tools.
rm -f /root/flux-build-setup.sh
CHROOT
chmod 0755 "$ROOTFS/root/flux-build-setup.sh"

log "running chroot setup"
arch-chroot "$ROOTFS" /root/flux-build-setup.sh
# The chroot had the host resolv.conf bind-mounted; set the real target symlink now.
ln -sfn /run/systemd/resolve/stub-resolv.conf "$ROOTFS/etc/resolv.conf"

# The setup script removes itself; make sure no build-only file survived.
rm -f "$ROOTFS/root/flux-build-setup.sh"
[ -f "$ROOTFS/usr/share/rime-shell/shell.qml" ] || die "patched shell is missing from rootfs"

log "packing rootfs.squashfs"
mksquashfs "$ROOTFS" "$BUILD_DIR/rootfs.squashfs" \
  -comp xz -Xbcj x86 -Xdict-size 100% -b 1M -noappend -quiet
ls -lh "$BUILD_DIR/rootfs.squashfs"
log "rootfs build complete"
