#!/usr/bin/env bash
# Test the Calamares install steps against the built ISO and rootfs image.
# Run as root on a Linux host with loop devices (GitHub Actions iso job):
#
#   sudo bash tests/test-installer.sh
#
# What it does:
#   1. Mounts the ISO and its live image (airootfs.sfs) read-only, like the
#      archiso boot hook mounts /run/archiso/airootfs. Builds an overlayfs
#      root with a 256 MiB tmpfs upper (the archiso cowspace).
#   2. Shows the old failure: "mount -t squashfs -o loop" on
#      /usr/share/flux/rootfs.squashfs in the overlay fails with ENOSPC.
#   3. Uses the unpackfs.conf from the live image and runs the same steps as
#      Calamares: mount the source with "mount -t squashfs -o loop", rsync
#      into a btrfs target with @, @home, @snapshots and an empty vfat ESP,
#      with the mount.conf extraMounts mounted.
#   4. Runs /usr/local/bin/flux-install-finalize in the target chroot and
#      /usr/local/bin/flux-install-boot (dontChroot) against the target.
set -euo pipefail
# Loop setup and sfdisk live in sbin on some hosts.
export PATH="/usr/local/sbin:/usr/sbin:/sbin:$PATH"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ISO="${FLUX_ISO:-$(ls "$ROOT"/out/flux-os-*.iso 2>/dev/null | head -1 || true)}"
[ -n "$ISO" ] && [ -f "$ISO" ] || { echo "test-installer: ISO not found under $ROOT/out" >&2; exit 1; }

fail() { echo "test-installer: FAIL: $*" >&2; exit 1; }
log()  { echo "test-installer: $*"; }
ok()   { echo "test-installer: ok: $*"; }
trap 'rc=$?; echo "test-installer: stopped at line $LINENO (exit $rc): $BASH_COMMAND" >&2' ERR

[ "$(id -u)" -eq 0 ] || { echo "test-installer: run as root" >&2; exit 1; }
for c in unsquashfs rsync mount losetup findmnt mkfs.vfat mkfs.btrfs btrfs sfdisk chroot python3; do
  command -v "$c" >/dev/null 2>&1 || { echo "test-installer: missing command: $c" >&2; exit 1; }
done

TMP="$(mktemp -d /tmp/flux-installer-test.XXXXXX)"
TARGET="$TMP/target"
LIVE="$TMP/live"
MNT="$TMP/mnt"
DISK_IMG="$TMP/disk.img"
DISK_LOOP=""
mkdir -p "$TARGET" "$LIVE/iso" "$LIVE/merged" "$LIVE/run/archiso/airootfs" "$LIVE/vol" \
  "$MNT/iso" "$MNT/old" "$MNT/unpack"

cleanup() {
  set +e
  for m in "$TARGET/boot/efi" "$TARGET/run/udev" "$TARGET/run" "$TARGET/dev" \
           "$TARGET/sys/firmware/efi/efivars" "$TARGET/sys" "$TARGET/proc" \
           "$TARGET/home" "$TARGET/.snapshots" "$TARGET" \
           "$LIVE/merged/run/archiso/airootfs" "$LIVE/merged/run" "$LIVE/merged" \
           "$MNT/unpack" "$MNT/old" "$LIVE/run/archiso/airootfs" "$MNT/iso" \
           "$TMP/root-top" "$LIVE/vol"; do
    umount "$m" 2>/dev/null
  done
  [ -n "$DISK_LOOP" ] && losetup -d "$DISK_LOOP" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT

# ── 1. Simulate the live system's mounts ────────────────────────────────────
log "mounting $ISO and its live image read-only"
mount -o loop,ro "$ISO" "$MNT/iso"
AIROOTFS_SFS="$(find "$MNT/iso" -name airootfs.sfs -print -quit)"
[ -n "$AIROOTFS_SFS" ] || fail "airootfs.sfs not found in the ISO"
mount -o loop,ro "$AIROOTFS_SFS" "$LIVE/run/archiso/airootfs"
[ -f "$LIVE/run/archiso/airootfs/usr/share/flux/rootfs.squashfs" ] \
  || fail "the live image does not contain /usr/share/flux/rootfs.squashfs"
[ -f "$LIVE/run/archiso/airootfs/etc/calamares/modules/unpackfs.conf" ] \
  || fail "the live image does not contain /etc/calamares/modules/unpackfs.conf"

# 256 MiB tmpfs upper = archiso cowspace; lower = the read-only live image.
mount -t tmpfs -o size=256M,mode=0755 cowspace "$LIVE/vol"
mkdir -p "$LIVE/vol/upper" "$LIVE/vol/work"
mount -t overlay overlay \
  -o "lowerdir=$LIVE/run/archiso/airootfs,upperdir=$LIVE/vol/upper,workdir=$LIVE/vol/work" \
  "$LIVE/merged"
# The live system has /run on a tmpfs with the airootfs mount inside it, so
# /run/archiso/airootfs/... resolves to the read-only squashfs, not the overlay.
mkdir -p "$LIVE/merged/run"
mount -t tmpfs -o size=64M,mode=0755 run "$LIVE/merged/run"
mkdir -p "$LIVE/merged/run/archiso/airootfs"
mount --bind "$LIVE/run/archiso/airootfs" "$LIVE/merged/run/archiso/airootfs"

# Read the unpack settings that are really in the live image.
LIVE_UNPACK_CONF="$LIVE/merged/run/archiso/airootfs/etc/calamares/modules/unpackfs.conf"
LIVE_MOUNT_CONF="$LIVE/merged/run/archiso/airootfs/etc/calamares/modules/mount.conf"
read_cfg() {  # file key -> value
  sed -n "s/^[[:space:]]*\(-[[:space:]]*\)\{0,1\}$2:[[:space:]]*\"\{0,1\}\([^\"]*\)\"\{0,1\}[[:space:]]*$/\2/p" "$1" | head -1
}
CONF_SOURCE="$(read_cfg "$LIVE_UNPACK_CONF" source)"
CONF_SOURCEFS="$(read_cfg "$LIVE_UNPACK_CONF" sourcefs)"
REPO_SOURCE="$(read_cfg "$ROOT/installer/calamares/modules/unpackfs.conf" source)"
[ "$CONF_SOURCE" = "$REPO_SOURCE" ] || fail "live unpackfs.conf source ($CONF_SOURCE) differs from the repo ($REPO_SOURCE)"
[ "$CONF_SOURCEFS" = "squashfs" ] || fail "live unpackfs sourcefs is '$CONF_SOURCEFS', expected squashfs"
case "$CONF_SOURCE" in
  /run/archiso/airootfs/*) ;;
  *) fail "live unpackfs source is $CONF_SOURCE; it must be under /run/archiso/airootfs" ;;
esac
[ -f "$LIVE/merged$CONF_SOURCE" ] || fail "live source path $CONF_SOURCE does not exist"
ok "live unpackfs.conf reads $CONF_SOURCE (squashfs)"

# Extra mounts from the live mount.conf (these are mounted before unpackfs).
EXTRA_POINTS="$(python3 - "$LIVE_MOUNT_CONF" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
block = text.split("extraMounts:", 1)[1]
block = re.split(r"\n[a-zA-Z]", block, maxsplit=1)[0]
for m in re.finditer(r"mountPoint:\s*(\S+)", block):
    print(m.group(1))
PY
)"
echo "$EXTRA_POINTS" | grep -qx /proc || fail "live mount.conf extraMounts has no /proc"
echo "$EXTRA_POINTS" | grep -qx /dev || fail "live mount.conf extraMounts has no /dev"
echo "$EXTRA_POINTS" | grep -qx /run || fail "live mount.conf extraMounts has no /run"
EXCLUDES=()
while IFS= read -r p; do
  if [ -n "$p" ]; then EXCLUDES+=(--exclude "$p/"); fi
done <<< "$EXTRA_POINTS"
ok "live mount.conf extraMounts: $(echo "$EXTRA_POINTS" | tr '\n' ' ')"

# ── 2. Reproduce the old failure with the old path ──────────────────────────
log "reproducing the old failure: mount -t squashfs -o loop /usr/share/flux/rootfs.squashfs (inside the overlay)"
if mount -t squashfs -o loop "$LIVE/merged/usr/share/flux/rootfs.squashfs" "$MNT/old" 2>"$TMP/old-mount.err"; then
  umount "$MNT/old"
  fail "the old unpack source unexpectedly mounted; the overlay copy-up did not fail"
fi
ok "old source fails as reported: $(tr '\n' ' ' < "$TMP/old-mount.err" | cut -c1-160)"

# ── 3. Target disk: btrfs @/@home/@snapshots + empty vfat ESP ───────────────
log "creating a 12 GiB disk with an EFI System Partition and a btrfs root"
truncate -s 12G "$DISK_IMG"
sfdisk --quiet "$DISK_IMG" >/dev/null <<'EOF'
label: gpt
start=2048, size=1048576, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="EFI"
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="root"
EOF
DISK_LOOP="$(losetup --find --show --partscan "$DISK_IMG")"
for _ in $(seq 1 40); do
  [ -b "${DISK_LOOP}p1" ] && [ -b "${DISK_LOOP}p2" ] && break
  sleep 0.25
done
[ -b "${DISK_LOOP}p1" ] && [ -b "${DISK_LOOP}p2" ] || fail "loop partitions did not appear"
ESP_DEV="${DISK_LOOP}p1"
ROOT_DEV="${DISK_LOOP}p2"
mkfs.vfat -F32 -n FLUXTEST "$ESP_DEV" >/dev/null
mkfs.btrfs -f -L FLUXTEST "$ROOT_DEV" >/dev/null
mkdir -p "$TMP/root-top"
mount "$ROOT_DEV" "$TMP/root-top"
btrfs subvolume create "$TMP/root-top/@" "$TMP/root-top/@home" "$TMP/root-top/@snapshots" >/dev/null
umount "$TMP/root-top"
rmdir "$TMP/root-top"
mount -o noatime,compress=zstd:3,subvol=@ "$ROOT_DEV" "$TARGET"
mkdir -p "$TARGET/home" "$TARGET/.snapshots" "$TARGET/boot/efi"
mount -o noatime,compress=zstd:3,subvol=@home "$ROOT_DEV" "$TARGET/home"
mount -o noatime,compress=zstd:3,subvol=@snapshots "$ROOT_DEV" "$TARGET/.snapshots"
mount "$ESP_DEV" "$TARGET/boot/efi"
[ ! -e "$TARGET/boot/efi/EFI" ] || fail "new ESP is not empty"

# What Calamares' mount module mounts before unpackfs (mount.conf extraMounts).
mkdir -p "$TARGET/proc" "$TARGET/sys" "$TARGET/dev" "$TARGET/run"
mount -t proc proc "$TARGET/proc"
mount -t sysfs sysfs "$TARGET/sys"
mount --bind /dev "$TARGET/dev"
mount -t tmpfs -o mode=755 tmpfs "$TARGET/run"
if [ -d /run/udev ]; then
  mkdir -p "$TARGET/run/udev"
  mount --bind /run/udev "$TARGET/run/udev"
fi
if [ -d /sys/firmware/efi/efivars ]; then
  mkdir -p "$TARGET/sys/firmware/efi/efivars" 2>/dev/null || true
  if [ -d "$TARGET/sys/firmware/efi/efivars" ]; then
    mount --bind /sys/firmware/efi/efivars "$TARGET/sys/firmware/efi/efivars"
  fi
fi
ok "target ready: subvolumes, empty ESP and chroot mounts"

# ── 4. The unpackfs steps, using the live config's source ───────────────────
MERGED_SRC="$LIVE/merged$CONF_SOURCE"
unsquashfs -s "$MERGED_SRC" >"$TMP/unsquashfs-s.txt" 2>&1 || true
grep -q '^Number of inodes' "$TMP/unsquashfs-s.txt" \
  || { cat "$TMP/unsquashfs-s.txt" >&2; fail "unsquashfs cannot read $CONF_SOURCE"; }
if ! mount -t squashfs -o loop "$MERGED_SRC" "$MNT/unpack" 2>"$TMP/new-mount.err"; then
  fail "configured source did not mount: $(tr '\n' ' ' < "$TMP/new-mount.err")"
fi
if [ -n "$(find "$LIVE/vol/upper" -name 'rootfs.squashfs*' -print -quit)" ]; then
  fail "mounting $CONF_SOURCE copied the image into the 256 MiB cowspace"
fi
ok "configured source mounts read-only with mount -t squashfs -o loop; cowspace stays empty"
# Same rsync arguments as Calamares unpackfs (FileCopy.run).

log "rsync the image to the target (this takes a few minutes)"
set +e
rsync -aHAXSr --filter='-x trusted.overlay.*' "${EXCLUDES[@]}" "$MNT/unpack/" "$TARGET/" >"$TMP/rsync.log" 2>&1
RSYNC_RC=$?
set -e
umount -l "$MNT/unpack" 2>/dev/null || true
if [ "$RSYNC_RC" -ne 0 ] && [ "$RSYNC_RC" -ne 23 ]; then
  tail -20 "$TMP/rsync.log" >&2
  fail "rsync failed with exit code $RSYNC_RC"
fi
[ -f "$TARGET/usr/local/bin/flux-install-finalize" ] || fail "target has no flux-install-finalize after unpack"
[ -f "$TARGET/boot/vmlinuz-linux-surface" ] || fail "target has no vmlinuz-linux-surface after unpack"
mountpoint -q "$TARGET/proc" || fail "target /proc is not mounted any more after unpack"
mountpoint -q "$TARGET/boot/efi" || fail "target /boot/efi is not mounted any more after unpack"
ok "unpack copied the image (rsync rc=$RSYNC_RC); extra mount points were skipped"

# ── 5. Chroot job: flux-install-finalize (shellprocess, dontChroot false) ────
log "running flux-install-finalize in the target chroot (mkinitcpio -P takes a while)"
if ! chroot "$TARGET" /usr/local/bin/flux-install-finalize >"$TMP/finalize.log" 2>&1; then
  tail -40 "$TMP/finalize.log" >&2
  fail "flux-install-finalize failed in the target chroot"
fi
grep -q 'flux-install-finalize: done' "$TMP/finalize.log" || { tail -20 "$TMP/finalize.log" >&2; fail "flux-install-finalize did not finish"; }
[ -s "$TARGET/boot/initramfs-linux-surface.img" ] || fail "flux-install-finalize did not build the initramfs"
[ ! -s "$TARGET/etc/machine-id" ] || fail "flux-install-finalize did not clear /etc/machine-id"
ok "flux-install-finalize built the initramfs and finished in the chroot"

# ── 6. Live job: flux-install-boot (shellprocess@boot, dontChroot true) ──────
log "running flux-install-boot against the target (with a stub efibootmgr)"
mkdir -p "$TMP/efibin"
cat > "$TMP/efibin/efibootmgr" <<'EOF'
#!/usr/bin/env bash
echo "Boot0001* Flux OS"
EOF
chmod +x "$TMP/efibin/efibootmgr"
if ! PATH="$TMP/efibin:$PATH" "$TARGET/usr/local/bin/flux-install-boot" "$TARGET" >"$TMP/boot.log" 2>&1; then
  cat "$TMP/boot.log" >&2
  fail "flux-install-boot failed on the target with a new empty ESP"
fi
ESP="$TARGET/boot/efi"
[ -f "$ESP/EFI/systemd/systemd-bootx64.efi" ] || { cat "$TMP/boot.log" >&2; fail "systemd-boot was not installed to the ESP"; }
[ -f "$ESP/EFI/flux/vmlinuz-linux-surface" ] || fail "kernel was not copied to the ESP"
[ -f "$ESP/EFI/flux/initramfs-linux-surface.img" ] || fail "initramfs was not copied to the ESP"
[ -f "$ESP/loader/entries/flux.conf" ] || fail "loader/entries/flux.conf missing"
grep -q 'root=UUID=' "$ESP/loader/entries/flux.conf" || fail "flux.conf has no root=UUID"
grep -q 'rootflags=subvol=' "$ESP/loader/entries/flux.conf" || fail "flux.conf has no btrfs rootflags=subvol"
grep -q 'i915.enable_psr=0' "$ESP/loader/entries/flux.conf" || fail "flux.conf has no Surface kernel options"
[ ! -f "$ESP/loader/entries/windows.conf" ] || fail "windows.conf written without Windows"
compgen -G "$TARGET/var/backups/flux-esp/esp-*.tar" >/dev/null || fail "ESP backup tar missing"
ok "flux-install-boot installed systemd-boot, copied kernel/initramfs, wrote flux.conf on an empty ESP"

log "all installer target-path checks passed"
