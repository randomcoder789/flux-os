#!/usr/bin/env bash
# Test flux-boot-install against a fake target root and fake ESP.
# Runs on any host with bash, coreutils and GNU tar (including Git Bash).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/rootfs/usr/local/bin/flux-boot-install"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "test-boot-entries: FAIL: $*" >&2; exit 1; }
ok()   { echo "test-boot-entries: ok: $*"; }

# Fake tools: bootctl pretends to install systemd-boot into the ESP.
STUB="$TMP/stub"
mkdir -p "$STUB"
cat > "$STUB/bootctl" <<'EOF'
#!/usr/bin/env bash
esp=""
for a in "$@"; do case "$a" in --esp-path=*) esp="${a#--esp-path=}" ;; esac; done
[ -n "$esp" ] || exit 2
mkdir -p "$esp/EFI/systemd" "$esp/EFI/BOOT"
printf 'fake systemd-boot\n' > "$esp/EFI/systemd/systemd-bootx64.efi"
printf 'fake fallback\n' > "$esp/EFI/BOOT/BOOTX64.EFI"
EOF
chmod +x "$STUB/bootctl"

# Fake findmnt: first call UUID, second call FSTYPE, third call OPTIONS.
cat > "$STUB/findmnt" <<'EOF'
#!/usr/bin/env bash
fmt=""
for a in "$@"; do case "$a" in -no) ;; UUID|FSTYPE|OPTIONS) fmt="$a" ;; esac; done
mode="${FAKE_FINDMNT_MODE:-btrfs}"
case "$fmt" in
  UUID) echo "11111111-2222-3333-4444-555555555555" ;;
  FSTYPE) [ "$mode" = "btrfs" ] && echo btrfs || echo ext4 ;;
  OPTIONS) [ "$mode" = "btrfs" ] && echo "rw,relatime,subvol=@" || echo "rw,relatime" ;;
  *) echo "" ;;
esac
EOF
chmod +x "$STUB/findmnt"

make_target() {
  local t="$1"
  rm -rf "$t"
  mkdir -p "$t/etc/flux" "$t/boot/efi/EFI/Microsoft/Boot" "$t/var/backups"
  cp "$ROOT/rootfs/etc/flux/boot.toml" "$t/etc/flux/boot.toml"
  # Sparse files keep this fast; sizes only matter for the free-space estimate.
  truncate -s 2M "$t/boot/vmlinuz-linux-surface" 2>/dev/null || dd if=/dev/zero of="$t/boot/vmlinuz-linux-surface" bs=1024 count=2048 status=none
  truncate -s 4M "$t/boot/initramfs-linux-surface.img" 2>/dev/null || dd if=/dev/zero of="$t/boot/initramfs-linux-surface.img" bs=1024 count=4096 status=none
  printf 'fake windows boot manager\n' > "$t/boot/efi/EFI/Microsoft/Boot/bootmgfw.efi"
}

T="$TMP/target"
make_target "$T"

PATH="$STUB:$PATH" FAKE_FINDMNT_MODE=btrfs \
  bash "$SCRIPT" --root "$T" --no-nvram > "$TMP/run1.log" 2>&1 || { cat "$TMP/run1.log" >&2; fail "first install run failed"; }

[ -f "$T/boot/efi/loader/loader.conf" ] || fail "loader.conf missing"
grep -q '^default flux.conf$' "$T/boot/efi/loader/loader.conf" || fail "default is not flux.conf"
grep -q '^timeout 3$' "$T/boot/efi/loader/loader.conf" || fail "timeout not 3"
grep -q '^editor no$' "$T/boot/efi/loader/loader.conf" || fail "editor not disabled"
[ -f "$T/boot/efi/loader/entries/flux.conf" ] || fail "flux.conf missing"
[ -f "$T/boot/efi/loader/entries/windows.conf" ] || fail "windows.conf missing when bootmgfw exists"
grep -q '^title   Flux OS$' "$T/boot/efi/loader/entries/flux.conf" || fail "flux title"
grep -q '^linux   /EFI/flux/vmlinuz-linux-surface$' "$T/boot/efi/loader/entries/flux.conf" || fail "flux kernel path"
grep -q '^initrd  /EFI/flux/initramfs-linux-surface.img$' "$T/boot/efi/loader/entries/flux.conf" || fail "flux initrd path"
grep -q 'root=UUID=11111111-2222-3333-4444-555555555555' "$T/boot/efi/loader/entries/flux.conf" || fail "root UUID missing"
grep -q 'rootflags=subvol=@' "$T/boot/efi/loader/entries/flux.conf" || fail "btrfs subvol option missing"
grep -q 'i915.enable_psr=0 pci=hpiosize=0' "$T/boot/efi/loader/entries/flux.conf" || fail "Surface kernel options missing"
grep -q '^loader  /EFI/Microsoft/Boot/bootmgfw.efi$' "$T/boot/efi/loader/entries/windows.conf" || fail "windows loader path"
[ -f "$T/boot/efi/EFI/flux/vmlinuz-linux-surface" ] || fail "kernel not copied to ESP"
[ -f "$T/boot/efi/EFI/flux/initramfs-linux-surface.img" ] || fail "initramfs not copied to ESP"
[ -f "$T/boot/efi/EFI/systemd/systemd-bootx64.efi" ] || fail "bootctl stub did not run"
compgen -G "$T/var/backups/flux-esp/esp-*.tar" >/dev/null || fail "ESP backup tar missing"
tar -tf "$T/var/backups/flux-esp/"esp-*.tar | grep -q 'EFI/Microsoft/Boot/bootmgfw.efi' || fail "ESP backup lacks Windows loader"
ok "first run writes Flux and Windows entries, copies kernel, backs up ESP, handles btrfs subvol"

# Second run with --sync-only after Windows disappears: windows.conf removed.
rm -f "$T/boot/efi/EFI/Microsoft/Boot/bootmgfw.efi"
PATH="$STUB:$PATH" FAKE_FINDMNT_MODE=ext4 \
  bash "$SCRIPT" --root "$T" --sync-only > "$TMP/run2.log" 2>&1 || { cat "$TMP/run2.log" >&2; fail "sync-only run failed"; }
[ ! -f "$T/boot/efi/loader/entries/windows.conf" ] || fail "stale windows.conf kept"
! grep -q 'rootflags=subvol' "$T/boot/efi/loader/entries/flux.conf" || fail "ext4 entry has btrfs subvol option"
[ "$(ls "$T/var/backups/flux-esp"/esp-*.tar | wc -l | tr -d ' ')" -eq 1 ] || fail "sync-only made an extra backup"
ok "sync-only updates entries, removes stale windows.conf, does not back up again"

# Out of space on ESP: must fail before changing loader files or making a backup.
T2="$TMP/target2"
make_target "$T2"
cat > "$STUB/lowdf" <<'EOF'
#!/usr/bin/env bash
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf '/dev/fake 500000 499000 1000 100%% /boot/efi\n'
EOF
chmod +x "$STUB/lowdf"
# Use a PATH where df resolves to the fake one, but real tools remain.
mkdir -p "$TMP/lowbin"
cp "$STUB/bootctl" "$STUB/findmnt" "$TMP/lowbin/"
cp "$STUB/lowdf" "$TMP/lowbin/df"
if PATH="$TMP/lowbin:$PATH" bash "$SCRIPT" --root "$T2" --no-nvram > "$TMP/low.log" 2>&1; then
  fail "low-space install unexpectedly succeeded"
fi
grep -q 'not enough free space' "$TMP/low.log" || { cat "$TMP/low.log" >&2; fail "low-space error message missing"; }
[ ! -f "$T2/boot/efi/loader/loader.conf" ] || fail "low-space install wrote loader.conf"
[ ! -f "$T2/boot/efi/EFI/flux/vmlinuz-linux-surface" ] || fail "low-space install copied kernel"
compgen -G "$T2/var/backups/flux-esp/esp-*.tar" >/dev/null && fail "low-space install made a backup before checking space"
ok "low ESP space is rejected before any change"

# Missing EFI mount is rejected.
T3="$TMP/target3"
make_target "$T3"
rm -rf "$T3/boot/efi/EFI"
if PATH="$STUB:$PATH" bash "$SCRIPT" --root "$T3" --no-nvram > "$TMP/noefi.log" 2>&1; then
  fail "missing EFI/ directory unexpectedly succeeded"
fi
grep -q 'does not exist' "$TMP/noefi.log" || fail "missing EFI error message"
ok "missing EFI/ directory is rejected"

# NVRAM branch is compiled/tested only via no-nvram here; real efibootmgr needs UEFI.
echo "test-boot-entries: all tests passed"
