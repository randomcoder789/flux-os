#!/usr/bin/env bash
# Boot the built Flux ISO in QEMU (UEFI, headless, 8 GiB RAM) and run a full
# unattended Calamares install inside the live system, then check the target.
#
# Usage (Linux, as root, after tools/build-iso.sh; GitHub Actions installer-qemu job):
#   sudo bash tests/test-installer-qemu.sh
#
# What it does:
#   1. Boots the real ISO kernel and initramfs in QEMU with the ISO attached as
#      a CD-ROM and one blank 24 GiB virtio target disk. The kernel command line
#      has "archisosearchuuid=<ISO uuid> archisobasedir=flux flux.installer_test=1".
#   2. The live system detects flux.installer_test=1 (flux-installer-launch) and
#      runs /etc/calamares-test/run-test.sh from the live image. That starts the
#      real branded Calamares with the real /etc/calamares configs, plus the
#      test-only autoProceed/quit-at-end settings, and reports on /dev/ttyS0:
#        - the full unattended install (Welcome, Location, Keyboard, Partitions,
#          Users, Summary, all install jobs, Finished) must exit 0;
#        - a second Calamares run with a job that fails on purpose must write
#          /var/log/flux/calamares-failed.log (world-readable, with the failure).
#      Logs are sent to the serial port (gzip+base64) and saved under out/.
#   3. Checks the installed target disk from the host: GPT, EFI System
#      Partition (vfat) with systemd-boot, kernel, initramfs and flux.conf,
#      btrfs root with @, @home and @snapshots subvolumes, the installed system
#      files (flux-session, fstab, passwd, hostname, locale, machine-id empty,
#      ESP backup, greetd enabled) and /home/matt.
#
# Result files in out/ (override with FLUX_OUT):
#   installer-qemu.log                 this script's output
#   installer-qemu-serial.log          complete serial console of the live boot
#   installer-qemu-install-session.log the Calamares session log of the install
#   installer-qemu-install-stdout.log  Calamares stdout/stderr of the install
#   installer-qemu-failed-log.log      the saved failure log from the fail run
set -euo pipefail
export PATH="/usr/local/sbin:/usr/sbin:/sbin:$PATH"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ISO="${FLUX_ISO:-$(ls "$ROOT"/out/flux-os-*.iso 2>/dev/null | head -1 || true)}"
[ -n "$ISO" ] && [ -f "$ISO" ] || { echo "test-installer-qemu: ISO not found under $ROOT/out" >&2; exit 1; }
OUT_DIR="${FLUX_OUT:-$ROOT/out}"
VM_MEM="${FLUX_VM_MEM:-8192}"
VM_CPUS="${FLUX_VM_CPUS:-4}"
TARGET_SIZE="${FLUX_TARGET_SIZE:-24G}"
TIMEOUT="${QEMU_INSTALL_TIMEOUT:-3600}"
STALL_TIMEOUT="${QEMU_STALL_TIMEOUT:-240}"

fail() { echo "test-installer-qemu: FAIL: $*" >&2; exit 1; }
log()  { echo "test-installer-qemu: $*"; }
ok()   { echo "test-installer-qemu: ok: $*"; }
trap 'rc=$?; echo "test-installer-qemu: stopped at line $LINENO (exit $rc): $BASH_COMMAND" >&2' ERR

[ "$(id -u)" -eq 0 ] || { echo "test-installer-qemu: run as root (loop mounts and qemu)" >&2; exit 1; }
for c in qemu-system-x86_64 losetup mount umount blkid lsblk btrfs python3 truncate; do
  command -v "$c" >/dev/null 2>&1 || { echo "test-installer-qemu: missing command: $c. Install qemu-system-x86, ovmf, btrfs-progs, util-linux, python3." >&2; exit 1; }
done

OVMF_CODE=""
for d in /usr/share/edk2/x64 /usr/share/edk2-ovmf/x64 /usr/share/OVMF; do
  for c in OVMF_CODE.4m.fd OVMF_CODE_4M.fd OVMF_CODE.fd; do
    if [ -f "$d/$c" ]; then OVMF_CODE="$d/$c"; break 2; fi
  done
done
[ -n "$OVMF_CODE" ] || fail "OVMF firmware not found (install edk2-ovmf or ovmf)"
OVMF_VARS=""
for v in OVMF_VARS.4m.fd OVMF_VARS_4M.fd OVMF_VARS.fd; do
  if [ -f "$(dirname "$OVMF_CODE")/$v" ]; then OVMF_VARS="$(dirname "$OVMF_CODE")/$v"; break; fi
done
[ -n "$OVMF_VARS" ] || fail "OVMF vars template not found next to $OVMF_CODE"

mkdir -p "$OUT_DIR"
TMP="$(mktemp -d /tmp/flux-installer-qemu.XXXXXX)"
SERIAL="$OUT_DIR/installer-qemu-serial.log"
QEMU_ERR="$OUT_DIR/installer-qemu-qemu-stderr.log"
TARGET_IMG="$TMP/target.img"
MNT_ISO="$TMP/iso"
ESP_MNT="$TMP/esp"
TOP_MNT="$TMP/top"
ROOT_MNT="$TMP/root"
HOME_MNT="$TMP/home"
LOOP_T=""
mkdir -p "$MNT_ISO" "$ESP_MNT" "$TOP_MNT" "$ROOT_MNT" "$HOME_MNT"

cleanup() {
  set +e
  for m in "$HOME_MNT" "$ROOT_MNT" "$TOP_MNT" "$ESP_MNT" "$MNT_ISO"; do
    mountpoint -q "$m" 2>/dev/null && umount "$m" 2>/dev/null
  done
  [ -n "$LOOP_T" ] && losetup -d "$LOOP_T" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT

# ── 1. ISO kernel, initramfs and archiso search uuid ────────────────────────
log "mounting $ISO read-only to get its kernel, initramfs and search uuid"
mount -o loop,ro "$ISO" "$MNT_ISO"
KERNEL="$MNT_ISO/flux/boot/x86_64/vmlinuz-linux-surface"
INITRD="$MNT_ISO/flux/boot/x86_64/initramfs-linux-surface.img"
[ -f "$KERNEL" ] || fail "ISO is missing flux/boot/x86_64/vmlinuz-linux-surface"
[ -f "$INITRD" ] || fail "ISO is missing flux/boot/x86_64/initramfs-linux-surface.img"
UUID_FILE="$(find "$MNT_ISO/boot" -maxdepth 1 -name '*.uuid' -print -quit 2>/dev/null || true)"
SEARCH_UUID=""
[ -n "$UUID_FILE" ] && SEARCH_UUID="$(basename "$UUID_FILE" .uuid)"
cp -f "$KERNEL" "$TMP/vmlinuz-linux-surface"
cp -f "$INITRD" "$TMP/initramfs-linux-surface.img"
umount "$MNT_ISO"
BOOTARGS="archisobasedir=flux copytoram=n flux.installer_test=1 console=ttyS0,115200 i915.enable_psr=0 pci=hpiosize=0"
if [ -n "$SEARCH_UUID" ]; then
  BOOTARGS="archisosearchuuid=$SEARCH_UUID $BOOTARGS"
  log "archiso search uuid: $SEARCH_UUID"
else
  BOOTARGS="archisodevice=/dev/sr0 $BOOTARGS"
  log "no /boot/*.uuid in the ISO; booting with archisodevice=/dev/sr0"
fi

# ── 2. Blank 24 GiB target disk (the only disk in the VM) ───────────────────
log "creating a blank $TARGET_SIZE target disk and OVMF variables"
truncate -s "$TARGET_SIZE" "$TARGET_IMG"
cp -f "$OVMF_VARS" "$TMP/OVMF_VARS.fd"

# ── 3. Boot the live ISO and wait for the unattended install result ─────────
ACCEL=(-accel tcg -cpu max)
if [ -w /dev/kvm ]; then ACCEL=(-enable-kvm -cpu host); fi
log "booting live ISO in QEMU (${VM_MEM} MiB RAM, ${VM_CPUS} CPUs, KVM: $([ -w /dev/kvm ] && echo yes || echo no), timeout ${TIMEOUT}s, stall ${STALL_TIMEOUT}s)"
rm -f "$SERIAL" "$QEMU_ERR"
qemu-system-x86_64 "${ACCEL[@]}" -m "$VM_MEM" -smp "$VM_CPUS" -machine q35 \
  -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" \
  -drive if=pflash,format=raw,file="$TMP/OVMF_VARS.fd" \
  -drive file="$TARGET_IMG",if=virtio,format=raw \
  -device ich9-ahci,id=cdbus \
  -drive file="$ISO",media=cdrom,readonly=on,if=none,id=cd0,format=raw \
  -device ide-cd,drive=cd0,bus=cdbus.0 \
  -kernel "$TMP/vmlinuz-linux-surface" -initrd "$TMP/initramfs-linux-surface.img" \
  -append "$BOOTARGS" \
  -vga virtio -display none -nic none -monitor none \
  -serial "file:$SERIAL" -no-reboot >/dev/null 2>"$QEMU_ERR" &
QPID=$!
START="$SECONDS"
LAST_SIZE=-1
LAST_CHANGE="$SECONDS"
while kill -0 "$QPID" 2>/dev/null; do
  if grep -q 'FLUX_INSTALL_TEST: RESULT=' "$SERIAL" 2>/dev/null; then
    # Give the guest a moment to power off, then stop QEMU.
    for _ in $(seq 1 20); do
      kill -0 "$QPID" 2>/dev/null || break
      sleep 1
    done
    kill "$QPID" 2>/dev/null || true
    break
  fi
  # The guest prints boot messages, then the runner prints a heartbeat every
  # 20 s while Calamares runs. If the serial log does not grow for
  # STALL_TIMEOUT seconds, the VM has stopped, panicked, or a console prompt
  # (for example a first-boot wizard) is waiting for a key. Stop early.
  SERIAL_SIZE="$(stat -c %s "$SERIAL" 2>/dev/null || echo 0)"
  if [ "$SERIAL_SIZE" != "$LAST_SIZE" ]; then
    LAST_SIZE="$SERIAL_SIZE"
    LAST_CHANGE="$SECONDS"
  elif [ "$((SECONDS - LAST_CHANGE))" -ge "$STALL_TIMEOUT" ]; then
    log "no serial output for ${STALL_TIMEOUT}s: the live system stopped, panicked, or waits at a console prompt; stopping QEMU"
    kill "$QPID" 2>/dev/null || true
    break
  fi
  if [ "$((SECONDS - START))" -ge "$TIMEOUT" ]; then
    log "timeout after ${TIMEOUT}s"
    kill "$QPID" 2>/dev/null || true
    break
  fi
  sleep 2
done
wait "$QPID" 2>/dev/null || true

# ── 4. Decode the gzip+base64 logs that the guest sent to the serial port ───
python3 - "$SERIAL" "$OUT_DIR" <<'PY'
import base64
import gzip
import sys
from pathlib import Path

serial = Path(sys.argv[1])
out = Path(sys.argv[2])
if not serial.is_file():
    raise SystemExit("test-installer-qemu: no serial log")
logs = {}
name = None
chunks = []
for raw in serial.read_text(encoding="utf-8", errors="replace").splitlines():
    line = raw.rstrip("\r")
    if line.startswith("FLUXCALLOG64-BEGIN "):
        name = line.split(" ", 1)[1].strip()
        chunks = []
        continue
    if line.startswith("FLUXCALLOG64-END "):
        if name and line.split(" ", 1)[1].strip() == name:
            logs[name] = "".join(chunks)
        name = None
        chunks = []
        continue
    if name is not None and line.startswith("FLUXCALLOG64: "):
        chunks.append(line[len("FLUXCALLOG64: "):].strip())
for log_name, payload in logs.items():
    try:
        data = gzip.decompress(base64.b64decode(payload))
    except Exception as exc:  # noqa: BLE001
        print(f"test-installer-qemu: could not decode {log_name} log: {exc}")
        continue
    target = out / f"installer-qemu-{log_name}.log"
    target.write_bytes(data)
    print(f"test-installer-qemu: saved {target.name} ({len(data)} bytes)")
PY

# ── 5. The unattended install and the failure-log check must both pass ──────
if ! grep -q 'FLUX_INSTALL_TEST: RESULT=PASS' "$SERIAL"; then
  echo "test-installer-qemu: serial log tail ($SERIAL):" >&2
  tail -60 "$SERIAL" >&2 || true
  for f in "$OUT_DIR/installer-qemu-install-session.log" "$OUT_DIR/installer-qemu-install-stdout.log"; do
    if [ -f "$f" ]; then
      echo "test-installer-qemu: $(basename "$f") tail:" >&2
      tail -60 "$f" >&2 || true
    fi
  done
  if [ -s "$QEMU_ERR" ]; then
    echo "test-installer-qemu: QEMU stderr:" >&2
    tail -10 "$QEMU_ERR" >&2 || true
  fi
  fail "the live ISO did not pass the unattended Calamares install (see $SERIAL)"
fi
grep -q 'FLUX_INSTALL_TEST: INSTALL RESULT=PASS' "$SERIAL" || fail "install result PASS line missing from serial log"
grep -q 'FLUX_INSTALL_TEST: FAIL-LOG-CHECK=PASS' "$SERIAL" || fail "failure-log check PASS line missing from serial log"
[ -s "$OUT_DIR/installer-qemu-install-session.log" ] || fail "the Calamares install session log was not received over serial"
[ -s "$OUT_DIR/installer-qemu-failed-log.log" ] || fail "the saved failure log was not received over serial"
grep -q 'Installation failed:' "$OUT_DIR/installer-qemu-failed-log.log" || fail "the saved failure log has no failure message"
ok "live ISO: real Calamares ran the full unattended install and exited 0"
ok "live ISO: failing run saved /var/log/flux/calamares-failed.log (readable by flux)"

# ── 6. Check the installed target disk from the host ────────────────────────
log "checking the installed target disk"
LOOP_T="$(losetup --find --show --partscan "$TARGET_IMG")"
for _ in $(seq 1 40); do
  [ -b "${LOOP_T}p1" ] && [ -b "${LOOP_T}p2" ] && break
  sleep 0.25
done
[ -b "${LOOP_T}p1" ] && [ -b "${LOOP_T}p2" ] || fail "the target disk has no two partitions (ESP and root) after the install"
ESP_DEV="${LOOP_T}p1"
ROOT_DEV="${LOOP_T}p2"

PART_COUNT="$(lsblk -lno TYPE "$LOOP_T" | grep -c '^part$' || true)"
[ "$PART_COUNT" = "2" ] || fail "the target disk has $PART_COUNT partitions, expected 2 (ESP and root)"
# Read the GPT partition types straight from the image. lsblk PARTTYPE needs
# the udev database, which is not filled for partitions of a loop device on
# the CI runner (it printed an empty PARTTYPE for the ESP).
read -r GPT_PARTS GPT_P1 GPT_P2 < <(python3 - "$TARGET_IMG" <<'PY'
import struct
import sys

with open(sys.argv[1], "rb") as img:
    img.seek(512)
    hdr = img.read(92)
    if hdr[:8] != b"EFI PART":
        print("0 none none")
        raise SystemExit
    entries_lba, = struct.unpack_from("<Q", hdr, 72)
    num_entries, entry_size = struct.unpack_from("<II", hdr, 80)

    def guid(raw):
        return "%08x-%04x-%04x-%s-%s" % (
            struct.unpack_from("<I", raw, 0)[0],
            struct.unpack_from("<H", raw, 4)[0],
            struct.unpack_from("<H", raw, 6)[0],
            raw[8:10].hex(),
            raw[10:16].hex(),
        )

    types = []
    img.seek(entries_lba * 512)
    for _ in range(min(num_entries, 128)):
        entry = img.read(entry_size)
        if len(entry) < entry_size:
            break
        ptype = guid(entry[:16])
        if ptype != "00000000-0000-0000-0000-000000000000":
            types.append(ptype)
print(len(types), types[0] if types else "none", types[1] if len(types) > 1 else "none")
PY
)
[ "$GPT_PARTS" = "2" ] || fail "the target GPT has $GPT_PARTS partitions, expected 2 (ESP and root)"
[ "$GPT_P1" = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b" ] || fail "partition 1 is not an EFI System Partition (GPT type ${GPT_P1})"
[ "$GPT_P2" = "0fc63daf-8483-4772-8e79-3d69d8477de4" ] || fail "partition 2 is not a Linux filesystem (GPT type ${GPT_P2})"
ESP_FS="$(blkid -p -o value -s TYPE "$ESP_DEV" || true)"
[ "$ESP_FS" = "vfat" ] || fail "the ESP filesystem is '${ESP_FS}', expected vfat"
ROOT_FS="$(blkid -p -o value -s TYPE "$ROOT_DEV" || true)"
[ "$ROOT_FS" = "btrfs" ] || fail "the root filesystem is '${ROOT_FS}', expected btrfs"
ROOT_UUID="$(blkid -p -o value -s UUID "$ROOT_DEV" || true)"
[ -n "$ROOT_UUID" ] || fail "cannot read the root filesystem UUID"
ok "target layout: GPT, vfat ESP (partition 1) and btrfs root (partition 2)"

# ESP: systemd-boot, kernel, initramfs and the Flux boot entry.
mount -o ro "$ESP_DEV" "$ESP_MNT"
for f in EFI/systemd/systemd-bootx64.efi EFI/BOOT/BOOTX64.EFI \
         EFI/flux/vmlinuz-linux-surface EFI/flux/initramfs-linux-surface.img \
         loader/loader.conf loader/entries/flux.conf; do
  [ -s "$ESP_MNT/$f" ] || fail "the ESP is missing $f"
done
[ ! -e "$ESP_MNT/loader/entries/windows.conf" ] || fail "windows.conf was written on a disk without Windows"
grep -q '^default flux.conf' "$ESP_MNT/loader/loader.conf" || fail "loader.conf does not default to flux.conf"
grep -q -- "root=UUID=$ROOT_UUID" "$ESP_MNT/loader/entries/flux.conf" || fail "flux.conf does not use the target root UUID $ROOT_UUID"
grep -qE 'rootflags=subvol=/?@' "$ESP_MNT/loader/entries/flux.conf" || fail "flux.conf is missing rootflags=subvol=@"
grep -q -- 'i915.enable_psr=0' "$ESP_MNT/loader/entries/flux.conf" || fail "flux.conf is missing i915.enable_psr=0"
umount "$ESP_MNT"
ok "ESP: systemd-boot, kernel, initramfs, loader.conf and flux.conf are right"

# btrfs top level: @, @home and @snapshots subvolumes.
mount -o ro,subvolid=5 "$ROOT_DEV" "$TOP_MNT"
SUBS="$(btrfs subvolume list "$TOP_MNT")"
for sv in @ @home @snapshots; do
  [ -d "$TOP_MNT/$sv" ] || fail "btrfs has no $sv subvolume"
  echo "$SUBS" | grep -q "path $sv\$" || fail "btrfs $sv is not a subvolume"
done
ok "btrfs subvolumes: @, @home and @snapshots exist"

# Root subvolume: installed system files and config written by the install jobs.
mount -o ro,subvol=@ "$ROOT_DEV" "$ROOT_MNT"
for f in usr/local/bin/flux-session usr/local/bin/flux-install-finalize \
         usr/local/bin/flux-boot-install etc/flux/boot.toml etc/fstab \
         etc/sudoers.d/99-flux-policy boot/vmlinuz-linux-surface \
         boot/initramfs-linux-surface.img etc/locale.conf etc/hostname \
         etc/hosts etc/vconsole.conf etc/X11/xorg.conf.d/00-keyboard.conf; do
  [ -s "$ROOT_MNT/$f" ] || fail "the installed system is missing $f"
done
[ "$(stat -c '%s' "$ROOT_MNT/boot/initramfs-linux-surface.img")" -gt 1000000 ] || fail "the installed initramfs is too small; mkinitcpio -P did not run"
[ "$(stat -c '%a' "$ROOT_MNT/etc/sudoers.d/99-flux-policy")" = "440" ] || fail "99-flux-policy must be mode 0440"
[ -f "$ROOT_MNT/etc/machine-id" ] && [ ! -s "$ROOT_MNT/etc/machine-id" ] || fail "/etc/machine-id is not empty after flux-install-finalize"
grep -qE '^matt:.*:/home/matt:/bin/bash$' "$ROOT_MNT/etc/passwd" || fail "/etc/passwd has no matt user with /home/matt and /bin/bash"
grep -qE '^matt:' "$ROOT_MNT/etc/shadow" || fail "/etc/shadow has no matt entry"
grep -qE '^root:!' "$ROOT_MNT/etc/shadow" || fail "the root account is not locked in /etc/shadow"
grep -E '^wheel:' "$ROOT_MNT/etc/group" | grep -qw matt || fail "matt is not in the wheel group"
grep -E '^matt:' "$ROOT_MNT/etc/group" >/dev/null || fail "the matt group is missing"
HOSTNAME_VALUE="$(tr -d ' \n' < "$ROOT_MNT/etc/hostname")"
case "$HOSTNAME_VALUE" in flux-*) ;; *) fail "/etc/hostname is '${HOSTNAME_VALUE}', expected flux-*" ;; esac
grep -qw "$HOSTNAME_VALUE" "$ROOT_MNT/etc/hosts" || fail "/etc/hosts does not list ${HOSTNAME_VALUE}"
grep -qE '^LANG=en_(US|AU)\.UTF-8$' "$ROOT_MNT/etc/locale.conf" || fail "/etc/locale.conf does not set an English UTF-8 LANG"
grep -qE '^KEYMAP=[a-z]' "$ROOT_MNT/etc/vconsole.conf" || fail "/etc/vconsole.conf has no KEYMAP"
[ "$(readlink "$ROOT_MNT/etc/localtime" 2>/dev/null || true)" = "/usr/share/zoneinfo/Australia/Perth" ] || fail "/etc/localtime is not Australia/Perth"
grep -qE "UUID=$ROOT_UUID[[:space:]]+/[[:space:]]+btrfs" "$ROOT_MNT/etc/fstab" || fail "/etc/fstab has no btrfs root entry with the target UUID"
ROOT_LINE="$(grep -E "[[:space:]]/[[:space:]]+btrfs" "$ROOT_MNT/etc/fstab" | head -1)"
for needle in 'subvol=/@' 'compress=zstd:3' 'discard=async' 'noatime'; do
  case "$ROOT_LINE" in *"$needle"*) ;; *) fail "/etc/fstab root line is missing $needle: $ROOT_LINE" ;; esac
done
grep -qE "[[:space:]]/home[[:space:]]+btrfs[[:space:]]+.*subvol=/@home" "$ROOT_MNT/etc/fstab" || fail "/etc/fstab has no @home entry"
grep -qE "[[:space:]]/\.snapshots[[:space:]]+btrfs[[:space:]]+.*subvol=/@snapshots" "$ROOT_MNT/etc/fstab" || fail "/etc/fstab has no @snapshots entry"
grep -qE "[[:space:]]/boot/efi[[:space:]]+vfat" "$ROOT_MNT/etc/fstab" || fail "/etc/fstab has no vfat /boot/efi entry"
compgen -G "$ROOT_MNT/var/backups/flux-esp/esp-*.tar" >/dev/null || fail "flux-boot-install did not back up the ESP"
# The greetd package has no WantedBy; 'systemctl enable greetd.service' only
# creates the display-manager.service alias.
[ "$(readlink "$ROOT_MNT/etc/systemd/system/display-manager.service" 2>/dev/null || true)" = "/usr/lib/systemd/system/greetd.service" ] || fail "greetd.service is not enabled (display-manager.service must point to /usr/lib/systemd/system/greetd.service)"
ok "installed root: passwd/group, hostname, locale, timezone, machine-id, fstab, ESP backup and enabled units are right"

# /home subvolume: the user's home directory.
mount -o ro,subvol=@home "$ROOT_DEV" "$HOME_MNT"
[ -d "$HOME_MNT/matt" ] || fail "the @home subvolume has no matt home directory"
ok "@home: /home/matt exists"

log "all QEMU installer checks passed"
