#!/usr/bin/env bash
# Boot the built Flux root filesystem in QEMU (UEFI) and measure idle RAM.
#
# Usage (Linux, as root, after tools/build-iso.sh):
#   sudo bash tests/qemu-idle.sh [build/rootfs]
#
# It builds a temporary 8 GiB btrfs disk (subvolume @) from build/rootfs, an
# EFI partition with systemd-boot and the linux-surface kernel, then boots it
# with 8 GiB RAM and no network. A temporary test-only autologin starts niri,
# waits for the desktop to settle, runs /usr/share/flux/tests/measure-idle.sh,
# writes the result to the serial port, and powers off.
#
# Result: out/idle-ram.txt (and out/idle-serial.log). Exit 0 only if the target
# of 600 MiB or less is met. Nothing in build/rootfs or the ISO is changed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOTFS_DIR="${1:-$ROOT/build/rootfs}"
OUT_DIR="${FLUX_OUT:-$ROOT/out}"
VM_MEM="${FLUX_VM_MEM:-8192}"
VM_CPUS="${FLUX_VM_CPUS:-4}"
TIMEOUT="${QEMU_IDLE_TIMEOUT:-600}"

die() { echo "qemu-idle: error: $*" >&2; exit 1; }
log() { echo "qemu-idle: $*"; }

[ "$(id -u)" -eq 0 ] || die "run as root (it mounts loop devices)"
[ -d "$ROOTFS_DIR/usr/share/rime-shell" ] || die "rootfs not found at $ROOTFS_DIR. Run tools/build-iso.sh first."
[ -f "$ROOTFS_DIR/boot/vmlinuz-linux-surface" ] || die "kernel missing from $ROOTFS_DIR/boot"
[ -f "$ROOTFS_DIR/boot/initramfs-linux-surface.img" ] || die "initramfs missing from $ROOTFS_DIR/boot"

for c in qemu-system-x86_64 mkfs.vfat mkfs.btrfs btrfs losetup blkid; do
  command -v "$c" >/dev/null 2>&1 || die "missing command: $c. Install qemu-system-x86, dosfstools, btrfs-progs, util-linux."
done

OVMF_CODE=""
for d in /usr/share/edk2/x64 /usr/share/edk2-ovmf/x64 /usr/share/OVMF; do
  for c in OVMF_CODE.4m.fd OVMF_CODE_4M.fd OVMF_CODE.fd; do
    if [ -f "$d/$c" ]; then OVMF_CODE="$d/$c"; break 2; fi
  done
done
[ -n "$OVMF_CODE" ] || die "OVMF firmware not found (install edk2-ovmf or ovmf)"
OVMF_VARS=""
for v in OVMF_VARS.4m.fd OVMF_VARS_4M.fd OVMF_VARS.fd; do
  if [ -f "$(dirname "$OVMF_CODE")/$v" ]; then OVMF_VARS="$(dirname "$OVMF_CODE")/$v"; break; fi
done
[ -n "$OVMF_VARS" ] || die "OVMF vars template not found next to $OVMF_CODE"

mkdir -p "$OUT_DIR"
TMP="$(mktemp -d /tmp/flux-qemu-idle.XXXXXX)"
MNT="$TMP/mnt"
ROOT_IMG="$TMP/root.img"
ESP_IMG="$TMP/esp.img"
SERIAL="$OUT_DIR/idle-serial.log"
QEMU_ERR="$OUT_DIR/qemu-idle-stderr.log"
ROOT_LOOP=""
ESP_LOOP=""
CHROOT_MOUNTED=0

cleanup() {
  set +e
  if [ "$CHROOT_MOUNTED" -eq 1 ]; then
    for m in dev/pts dev proc sys run; do umount "$MNT/$m" 2>/dev/null; done
  fi
  umount "$MNT/boot/efi" 2>/dev/null
  umount "$MNT" 2>/dev/null
  umount "$TMP/top" 2>/dev/null
  [ -n "$ESP_LOOP" ] && losetup -d "$ESP_LOOP" 2>/dev/null
  [ -n "$ROOT_LOOP" ] && losetup -d "$ROOT_LOOP" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT

log "creating 8 GiB btrfs test disk and 512 MiB EFI partition"
truncate -s 8G "$ROOT_IMG"
truncate -s 512M "$ESP_IMG"
mkfs.vfat -F32 -n FLUXTEST "$ESP_IMG" >/dev/null
ROOT_LOOP="$(losetup --find --show "$ROOT_IMG")"
ESP_LOOP="$(losetup --find --show "$ESP_IMG")"
mkfs.btrfs -f -L FLUXTEST "$ROOT_LOOP" >/dev/null
ROOT_UUID="$(blkid -s UUID -o value "$ROOT_LOOP")"
ESP_UUID="$(blkid -s UUID -o value "$ESP_LOOP")"
mkdir -p "$TMP/top" "$MNT"
mount "$ROOT_LOOP" "$TMP/top"
btrfs subvolume create "$TMP/top/@" >/dev/null
mount -o subvol=@ "$ROOT_LOOP" "$MNT"
mkdir -p "$MNT/.snapshots" "$MNT/boot/efi"
mount "$ESP_LOOP" "$MNT/boot/efi"

log "copying $ROOTFS_DIR to the test disk (this takes a minute)"
cp -a "$ROOTFS_DIR/." "$MNT/"

cat > "$MNT/etc/fstab" <<EOF
UUID=$ROOT_UUID / btrfs rw,noatime,subvol=@ 0 0
UUID=$ESP_UUID /boot/efi vfat rw 0 2
EOF
mkdir -p "$MNT/etc/sudoers.d"
printf 'matt ALL=(ALL) NOPASSWD: ALL\n' > "$MNT/etc/sudoers.d/zz-flux-test"
chmod 440 "$MNT/etc/sudoers.d/zz-flux-test"
chown -R 0:0 "$MNT/etc/sudoers.d" "$MNT/etc/sudoers" 2>/dev/null || true
chmod 750 "$MNT/etc/sudoers.d"

# Test-only greetd autologin into the Flux desktop on tty1. Never in the image.
mkdir -p "$MNT/etc/greetd"
cat > "$MNT/etc/greetd/config.toml" <<'EOF'
[terminal]
vt = 1

[default_session]
command = "/usr/local/bin/flux-qemu-desktop"
user = "matt"
EOF
cat > "$MNT/usr/local/bin/flux-qemu-desktop" <<'EOF'
#!/usr/bin/env bash
set -uo pipefail
export HOME="${HOME:-/home/matt}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export LIBSEAT_BACKEND=seatd
export SEATD_SOCK=/run/seatd.sock
exec /usr/local/bin/flux-session >/tmp/flux-session-tty1.log 2>&1
EOF
chmod 755 "$MNT/usr/local/bin/flux-qemu-desktop"

# Test-only serial autologin and measurement hook. This is never in the image.
cat > "$MNT/usr/local/bin/flux-qemu-test" <<'EOF'
#!/usr/bin/env bash
set -uo pipefail
DESKTOP_USER=matt
DESKTOP_HOME=/home/matt
RUNTIME="/run/user/$(id -u "$DESKTOP_USER")"
install -d -m 0700 -o "$DESKTOP_USER" -g "$DESKTOP_USER" "$RUNTIME" 2>/dev/null || true
serial() { tee /dev/ttyS0 >/dev/null 2>&1 || true; }
log() { printf 'FLUX_TEST_LOG: %s\n' "$*" | serial; }
log "started: user=$(id -un) runtime=$RUNTIME"
printf 'FLUX_TEST_START\n' | serial
log "before wait: greetd=$(systemctl is-active greetd 2>&1) niri=$(pgrep -x niri >/dev/null && echo yes || echo no)"
sleep 40
if ! pgrep -x niri >/dev/null 2>&1; then sleep 15; fi
log "greetd=$(systemctl is-active greetd 2>&1) niri=$(pgrep -x niri >/dev/null && echo yes || echo no) quickshell=$(pgrep -x quickshell >/dev/null && echo yes || echo no)"
log "dri: $(ls /dev/dri 2>&1 | tr '\n' ' ')"
NIRI_SOCK="$(ls "$RUNTIME"/niri.*.sock 2>/dev/null | head -1)"
log "wayland: $(ls "$RUNTIME"/wayland-* 2>&1 | tr '\n' ' ') outputs: $(XDG_RUNTIME_DIR="$RUNTIME" NIRI_SOCKET="$NIRI_SOCK" WAYLAND_DISPLAY=wayland-1 niri msg --json outputs 2>&1 | tr '\n' ' ' | cut -c1-400)"
log "quickshell: $(pgrep -a quickshell 2>&1 | tr '\n' '|')"
if [ -f "$DESKTOP_HOME/.local/state/flux-shell.log" ]; then
  tail -15 "$DESKTOP_HOME/.local/state/flux-shell.log" | sed 's/^/SHELL_LOG: /' | serial
else
  log "no flux-shell.log"
fi
log "seatd=$(systemctl is-active seatd 2>&1) seats: $(loginctl list-seats --no-legend 2>&1 | tr '\n' ' ')"
log "sessions: $(loginctl list-sessions --no-legend 2>&1 | tr '\n' ' ')"
log "meminfo: $(awk '/^(MemTotal|MemFree|MemAvailable|Buffers|Cached|Shmem|Slab|SReclaimable|SUnreclaim|KernelStack|PageTables|AnonPages|Mapped|VmallocUsed):/ {printf "%s%s=%s", sep, $1, $2; sep=" "}' /proc/meminfo)"
log "swapused: $(free -m | awk '/^Swap:/ {print $3}') MiB; zram: $(zramctl --noheadings 2>&1 | tr '\n' ' ')"
log "filecache: $(awk '/^(Active|Inactive)\((file|anon)\):|^Unevictable:|^Mlocked:/ {printf "%s%s=%s", sep, $1, $2; sep=" "}' /proc/meminfo)"
log "mounts: $(df -h / /run /tmp /dev/shm 2>&1 | tr '\n' '|')"
journalctl -b -u systemd-logind --no-pager 2>/dev/null | tail -8 | sed 's/^/LOGIND: /' | serial
journalctl -b -u seatd --no-pager 2>/dev/null | tail -8 | sed 's/^/SEATD: /' | serial
if [ -f /tmp/flux-session-tty1.log ]; then
  sed 's/^/NIRI_TTY1: /' /tmp/flux-session-tty1.log | tail -60 | serial
else
  log "no /tmp/flux-session-tty1.log"
fi
journalctl -b -u greetd --no-pager 2>/dev/null | tail -15 | sed 's/^/GREETD: /' | serial
# Drop the page cache right before the measurement so it shows real memory use.
sync
drop_out="$(echo 3 > /proc/sys/vm/drop_caches 2>&1)"
drop_rc=$?
log "drop_caches rc=$drop_rc out=${drop_out:-none}"
runuser -u "$DESKTOP_USER" -- env XDG_RUNTIME_DIR="$RUNTIME" /usr/share/flux/tests/measure-idle.sh --no-sleep >/tmp/flux-idle.txt 2>&1 || true
log "afterdrop meminfo: $(awk '/^(MemTotal|MemFree|MemAvailable|Buffers|Cached|Shmem|Slab|SReclaimable|SUnreclaim|AnonPages|Mapped|KernelStack|PageTables|VmallocUsed|KReclaimable):/ {printf "%s%s=%s", sep, $1, $2; sep=" "}' /proc/meminfo)"
log "afterdrop free: $(free -m | tr '\n' '|')"
runuser -u "$DESKTOP_USER" -- env XDG_RUNTIME_DIR="$RUNTIME" /usr/share/flux/tests/measure-app-ram.sh >/tmp/flux-app-ram.txt 2>&1 || true
sync
{ echo "FLUX_IDLE_BEGIN"; cat /tmp/flux-idle.txt; echo "FLUX_IDLE_END"; } | serial
{ echo "FLUX_APPRAM_BEGIN"; cat /tmp/flux-app-ram.txt; echo "FLUX_APPRAM_END"; } | serial
# RAM under real loads (browser with 5 tabs, Office + Files, mixed). Runs as root to drop caches.
/usr/share/flux/tests/measure-load-ram.sh >/tmp/flux-load-ram.txt 2>&1 || true
{ echo "FLUX_LOAD_BEGIN"; cat /tmp/flux-load-ram.txt; echo "FLUX_LOAD_END"; } | serial
# Smoke: open and close each new overlay, then report shell log problems.
qipc() { runuser -u "$DESKTOP_USER" -- env XDG_RUNTIME_DIR="$RUNTIME" WAYLAND_DISPLAY=wayland-1 XDG_SESSION_TYPE=wayland HOME=/home/matt quickshell -c /usr/share/rime-shell ipc call "$@" >/dev/null 2>&1 || true; }
qipc settings-panel open appearance; sleep 1.5; qipc settings-panel close; sleep 1
qipc radial open snap; sleep 1.5; qipc radial close; sleep 0.5
qipc quick-note toggle; sleep 1.5; qipc quick-note toggle; sleep 0.5
qipc decoy open blank; sleep 1.5; qipc decoy close; sleep 0.5
if [ -f "$DESKTOP_HOME/.local/state/flux-shell.log" ]; then
  tail -60 "$DESKTOP_HOME/.local/state/flux-shell.log" | grep -E "Flux|ERROR|TypeError|ReferenceError|is not a type|Unable to assign|Cannot assign|Binding loop" | tail -24 | sed 's/^/OVERLAY_LOG: /' | serial
fi
sleep 1
poweroff || systemctl poweroff || true
EOF
chmod 755 "$MNT/usr/local/bin/flux-qemu-test"

log "configuring the test system in chroot"
mount --bind /dev "$MNT/dev"
mount --bind /dev/pts "$MNT/dev/pts"
mount -t proc proc "$MNT/proc"
mount -t sysfs sysfs "$MNT/sys"
mkdir -p "$MNT/run"
mount -t tmpfs -o mode=755 tmpfs "$MNT/run"
CHROOT_MOUNTED=1

cat > "$MNT/root/flux-test-setup.sh" <<'CHROOT'
#!/usr/bin/env bash
set -euo pipefail
systemctl set-default graphical.target >/dev/null
systemctl disable getty@tty1.service >/dev/null 2>&1 || true
rm -f /etc/systemd/system/autovt@tty1.service /etc/systemd/system/getty.target.wants/getty@tty1.service
systemctl enable greetd.service >/dev/null
systemctl enable seatd.service >/dev/null 2>&1 || true
# Newer systemd makes /run read-only under ProtectSystem=strict, which stops seatd from creating its socket.
mkdir -p /etc/systemd/system/seatd.service.d
printf '[Service]\nReadWritePaths=/run\n' > /etc/systemd/system/seatd.service.d/zz-flux-test.conf
# Wait for the seatd socket before greetd starts the desktop session.
mkdir -p /etc/systemd/system/greetd.service.d
printf '[Unit]\nAfter=seatd.service\nWants=seatd.service\n' > /etc/systemd/system/greetd.service.d/zz-flux-test.conf
# The test starts the desktop straight from greetd, so no logind session creates /run/user/1000.
mkdir -p /etc/tmpfiles.d
printf 'd /run/user/1000 0700 matt matt -\n' > /etc/tmpfiles.d/zz-flux-qemu-test.conf
getent group seat >/dev/null 2>&1 || groupadd -r seat
id matt >/dev/null 2>&1 || useradd -m -G wheel,video,render,input,tty,seat -s /bin/bash matt
# Make sure root has a login shell for the serial test hook.
sed -i '/^root:/ s#:[^:]*$#:/bin/bash#' /etc/passwd
mkdir -p /home/matt
cat > /root/.bash_profile <<'EOF'
if [ -t 1 ] && [ ! -e /tmp/.flux-qemu-test-done ]; then
  touch /tmp/.flux-qemu-test-done
  exec /usr/local/bin/flux-qemu-test
fi
EOF
chmod 600 /root/.bash_profile
# Autologin root on the serial getty so the test reaches ttyS0 and can drop caches.
mkdir -p /etc/systemd/system/serial-getty@ttyS0.service.d
cat > /etc/systemd/system/serial-getty@ttyS0.service.d/zz-flux-test.conf <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin root --keep-baud 115200,57600,38400 --noclear - $TERM
EOF
# Virtio/AHCI modules so the test disk can boot in QEMU.
cat > /etc/mkinitcpio.conf.d/zz-flux-qemu-test.conf <<'EOF'
MODULES+=(virtio_blk virtio_pci virtio_scsi sd_mod ahci)
EOF
mkinitcpio -P
CHROOT
chmod 755 "$MNT/root/flux-test-setup.sh"
chroot "$MNT" /root/flux-test-setup.sh
rm -f "$MNT/root/flux-test-setup.sh"

log "installing systemd-boot and the test entry on the EFI partition"
mkdir -p "$MNT/boot/efi/EFI/systemd" "$MNT/boot/efi/EFI/BOOT" "$MNT/boot/efi/EFI/flux" "$MNT/boot/efi/loader/entries"
cp "$MNT/usr/lib/systemd/boot/efi/systemd-bootx64.efi" "$MNT/boot/efi/EFI/systemd/systemd-bootx64.efi"
cp "$MNT/usr/lib/systemd/boot/efi/systemd-bootx64.efi" "$MNT/boot/efi/EFI/BOOT/BOOTX64.EFI"
cp "$MNT/boot/vmlinuz-linux-surface" "$MNT/boot/efi/EFI/flux/vmlinuz-linux-surface"
cp "$MNT/boot/initramfs-linux-surface.img" "$MNT/boot/efi/EFI/flux/initramfs-linux-surface.img"
cat > "$MNT/boot/efi/loader/loader.conf" <<'EOF'
default flux-test.conf
timeout 0
editor no
EOF
cat > "$MNT/boot/efi/loader/entries/flux-test.conf" <<EOF
title   Flux OS idle test
linux   /EFI/flux/vmlinuz-linux-surface
initrd  /EFI/flux/initramfs-linux-surface.img
options root=UUID=$ROOT_UUID rw rootflags=subvol=@ quiet console=ttyS0,115200 i915.enable_psr=0 pci=hpiosize=0
EOF
sync
# Undo the chroot bind mounts first, then unmount the disk.
for m in dev/pts dev proc sys run; do umount "$MNT/$m" 2>/dev/null || true; done
CHROOT_MOUNTED=0
umount "$MNT/boot/efi"
umount "$MNT"
umount "$TMP/top"
losetup -d "$ESP_LOOP"; ESP_LOOP=""
losetup -d "$ROOT_LOOP"; ROOT_LOOP=""

cp "$OVMF_VARS" "$TMP/OVMF_VARS.fd"
ACCEL=(-accel tcg -cpu max)
if [ -w /dev/kvm ]; then ACCEL=(-enable-kvm -cpu host); fi
log "booting QEMU (${VM_MEM} MiB RAM, ${VM_CPUS} CPUs, KVM: $([ -w /dev/kvm ] && echo yes || echo no), timeout ${TIMEOUT}s)"
# Pick a host render node for virgl (egl-headless). Without one, use 2D virtio-vga.
for c in /sys/class/drm/card[0-9]*; do
  [ -e "$c" ] || continue
  drv="$(basename "$(readlink -f "$c/device/driver" 2>/dev/null)" 2>/dev/null || true)"
  log "host card $(basename "$c"): driver ${drv:-none}"
done
RENDER_NODE=""
if [ -s /tmp/flux-vkms-card ] && [ -e "$(cat /tmp/flux-vkms-card)" ]; then
  RENDER_NODE="$(cat /tmp/flux-vkms-card)"
fi
if [ -z "$RENDER_NODE" ]; then
  RENDER_NODE="$(ls /dev/dri/renderD* 2>/dev/null | head -1 || true)"
fi
if [ -z "$RENDER_NODE" ]; then
  for c in /sys/class/drm/card[0-9]*; do
    [ -e "$c/device/driver" ] || continue
    drv="$(basename "$(readlink -f "$c/device/driver" 2>/dev/null)" 2>/dev/null || true)"
    case "$drv" in
      hyperv_drm|bochs|virtio_gpu|vmwgfx|none|'') ;;
      *) RENDER_NODE="/dev/dri/$(basename "$c")"; break ;;
    esac
  done
fi
GPU_ARGS=(-vga virtio -display none)
if [ -n "$RENDER_NODE" ]; then
  GPU_ARGS=(-device virtio-vga-gl -display "egl-headless,rendernode=$RENDER_NODE")
fi
run_vm() {
  rm -f "$SERIAL" "$QEMU_ERR"
  timeout "$TIMEOUT" qemu-system-x86_64 "${ACCEL[@]}" -m "$VM_MEM" -smp "$VM_CPUS" \
    -machine q35 \
    -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" \
    -drive if=pflash,format=raw,file="$TMP/OVMF_VARS.fd" \
    -drive file="$ROOT_IMG",if=virtio,format=raw \
    -drive file="$ESP_IMG",if=virtio,format=raw \
    "${GPU_ARGS[@]}" \
    -nic none -monitor none \
    -serial "file:$SERIAL" -no-reboot >/dev/null 2>"$QEMU_ERR" &
  QPID=$!
  qrc=0
  elapsed=0
  while kill -0 "$QPID" 2>/dev/null; do
    if grep -q 'FLUX_LOAD_END' "$SERIAL" 2>/dev/null; then
      sleep 3
      kill "$QPID" 2>/dev/null || true
      break
    fi
    if [ "$elapsed" -ge "$((TIMEOUT + 15))" ]; then
      kill "$QPID" 2>/dev/null || true
      qrc=124
      break
    fi
    sleep 2
    elapsed=$((elapsed + 2))
  done
  wait "$QPID" 2>/dev/null || qrc=$?
}
set +e
log "host render node: ${RENDER_NODE:-none}"
run_vm
if [ "$qrc" -ne 0 ] && [ "$qrc" -ne 124 ] && ! grep -q 'FLUX_TEST_START' "$SERIAL" 2>/dev/null; then
  log "QEMU GL display failed to start; retrying with 2D virtio-vga"
  tail -5 "$QEMU_ERR" >&2 || true
  GPU_ARGS=(-vga virtio -display none)
  run_vm
fi
set -e
log "QEMU exit code $qrc (124 means the timeout was reached)"

if ! grep -q 'FLUX_IDLE_END' "$SERIAL" 2>/dev/null; then
  echo "qemu-idle: FAIL: no idle result on serial. See $SERIAL" >&2
  echo "qemu-idle: QEMU stderr:" >&2
  tail -20 "$QEMU_ERR" >&2 || true
  echo "qemu-idle: serial tail:" >&2
  tail -40 "$SERIAL" >&2 || true
  exit 1
fi

used="$(tr -d '\r' < "$SERIAL" | sed -n 's/^FLUX_IDLE_USED_MIB=\([0-9][0-9]*\).*/\1/p' | tail -1)"
result="$(tr -d '\r' < "$SERIAL" | grep -m1 '^RESULT:' || true)"
{
  echo "Flux QEMU idle RAM test (8 GiB VM, no network, browser closed)"
  echo "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Memory used: ${used:-unknown} MiB (target 600 MiB, stretch 450 MiB)"
  echo "$result"
  echo "--- guest measure-idle output ---"
  tr -d '\r' < "$SERIAL" | sed -n '/^FLUX_IDLE_BEGIN$/,/^FLUX_IDLE_END$/p' | sed '1d;$d'
} > "$OUT_DIR/idle-ram.txt"
cat "$OUT_DIR/idle-ram.txt"
{
  echo "Flux QEMU per-app RAM report (8 GiB VM, no network, browser closed)"
  echo "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "--- guest measure-app-ram output ---"
  tr -d '\r' < "$SERIAL" | sed -n '/^FLUX_APPRAM_BEGIN$/,/^FLUX_APPRAM_END$/p' | sed '1d;$d'
  echo
  echo "--- guest real-load RAM report ---"
  tr -d '\r' < "$SERIAL" | sed -n '/^FLUX_LOAD_BEGIN$/,/^FLUX_LOAD_END$/p' | sed '1d;$d'
} > "$OUT_DIR/app-ram.txt"

if [ -z "$used" ]; then
  echo "qemu-idle: FAIL: could not read FLUX_IDLE_USED_MIB" >&2
  exit 1
fi
if echo "$result" | grep -q '^RESULT: PASS'; then
  log "PASS: idle RAM is ${used} MiB (target <= 600 MiB)"
  exit 0
fi
echo "qemu-idle: FAIL: idle RAM is ${used} MiB, over the 600 MiB target" >&2
exit 1
