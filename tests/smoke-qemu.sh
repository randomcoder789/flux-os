#!/usr/bin/env bash
# QEMU UEFI smoke test for the Flux ISO (run on a Linux machine with QEMU).
#
#   tests/smoke-qemu.sh out/flux-os-0.1.0-x86_64.iso boot
#       Boot without a display, capture serial output, look for the live
#       system reaching multi-user and starting the installer.
#   tests/smoke-qemu.sh out/flux-os-0.1.0-x86_64.iso vnc [target-disk.qcow2]
#       Start a VNC server on :1 with a blank target disk and no network, so
#       you can do the offline install in Calamares and test the installed OS.
#
# Requires: qemu-system-x86_64, OVMF (edk2-ovmf), KVM (/dev/kvm) recommended.
set -euo pipefail

ISO="${1:?usage: smoke-qemu.sh <iso> [boot|vnc] [target-disk]}"
MODE="${2:-boot}"
TARGET_DISK="${3:-}"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SELF/.." && pwd)"
TIMEOUT="${QEMU_TIMEOUT:-240}"

command -v qemu-system-x86_64 >/dev/null 2>&1 || { echo "smoke-qemu: qemu-system-x86_64 is missing" >&2; exit 1; }
[ -f "$ISO" ] || { echo "smoke-qemu: ISO not found: $ISO" >&2; exit 1; }

OVMF_CODE=""
OVMF_VARS=""
for d in /usr/share/edk2/x64 /usr/share/edk2-ovmf/x64 /usr/share/ovmf/x64 /usr/share/OVMF; do
  for c in OVMF_CODE.4m.fd OVMF_CODE_4M.fd OVMF_CODE.fd; do
    if [ -f "$d/$c" ]; then OVMF_CODE="$d/$c"; break 2; fi
  done
done
[ -n "$OVMF_CODE" ] || { echo "smoke-qemu: OVMF firmware not found (install edk2-ovmf)" >&2; exit 1; }
for v in OVMF_VARS.4m.fd OVMF_VARS_4M.fd OVMF_VARS.fd; do
  if [ -f "$(dirname "$OVMF_CODE")/$v" ]; then OVMF_VARS="$(dirname "$OVMF_CODE")/$v"; break; fi
done
[ -n "$OVMF_VARS" ] || { echo "smoke-qemu: OVMF vars template not found" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp "$OVMF_VARS" "$TMP/OVMF_VARS.fd"

ACCEL=""
[ -w /dev/kvm ] && ACCEL="-enable-kvm -cpu host" || { echo "smoke-qemu: /dev/kvm not writable, running without KVM (slow)"; ACCEL="-accel tcg"; }

if [ "$MODE" = "vnc" ]; then
  [ -n "$TARGET_DISK" ] || TARGET_DISK="$ROOT/build/qemu-target.qcow2"
  if [ ! -f "$TARGET_DISK" ]; then
    command -v qemu-img >/dev/null 2>&1 || { echo "smoke-qemu: qemu-img missing" >&2; exit 1; }
    qemu-img create -f qcow2 "$TARGET_DISK" 24G >/dev/null
  fi
  echo "smoke-qemu: VNC on 127.0.0.1:5901 (connect with a VNC client to 127.0.0.1:1)."
  echo "smoke-qemu: No network device is attached. Install to /dev/vda (24 GiB blank disk)."
  echo "smoke-qemu: Keep Windows off this test disk; it is a clean disk for the offline install test."
  echo "smoke-qemu: Press Ctrl+C to stop the VM."
  exec qemu-system-x86_64 $ACCEL -m 4096 -smp 2 \
    -machine q35 \
    -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" \
    -drive if=pflash,format=raw,file="$TMP/OVMF_VARS.fd" \
    -drive file="$ISO",media=cdrom,readonly=on \
    -drive file="$TARGET_DISK",if=virtio,format=qcow2 \
    -nic none \
    -vga std \
    -vnc 127.0.0.1:1 \
    -no-reboot
fi

[ "$MODE" = "boot" ] || { echo "smoke-qemu: unknown mode '$MODE'" >&2; exit 2; }

echo "smoke-qemu: booting $ISO headless with serial log (timeout ${TIMEOUT}s)"
set +e
timeout "$TIMEOUT" qemu-system-x86_64 $ACCEL -m 3072 -smp 2 \
  -machine q35 \
  -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" \
  -drive if=pflash,format=raw,file="$TMP/OVMF_VARS.fd" \
  -drive file="$ISO",media=cdrom,readonly=on \
  -boot d \
  -nic none \
  -nographic -serial "file:$TMP/serial.log" -monitor none \
  -no-reboot >/dev/null 2>&1
rc=$?
set -e
echo "smoke-qemu: QEMU exit code $rc (124 means timeout, which is expected after boot)"
LOG="$TMP/serial.log"
cp -f "$LOG" "$ROOT/build/qemu-serial.log" 2>/dev/null || true
echo "smoke-qemu: serial log saved to $ROOT/build/qemu-serial.log"

if grep -qE 'Reached target (multi-user|graphical)\.target|Startup finished in' "$LOG"; then
  echo "smoke-qemu: PASS: live system reached a boot target"
elif grep -qE 'archiso|Flux OS installer|linux-surface|Kernel panic|Failed to mount' "$LOG"; then
  echo "smoke-qemu: boot started, but no target was reached. Inspect the serial log." >&2
  exit 1
else
  echo "smoke-qemu: FAIL: no boot output found. Check the serial log." >&2
  exit 1
fi
