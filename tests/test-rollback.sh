#!/usr/bin/env bash
# Test flux-snapshot snapshot and rollback file logic with a fake btrfs tree.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SNAP="$ROOT/rootfs/usr/local/bin/flux-snapshot"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "test-rollback: FAIL: $*" >&2; exit 1; }
ok()   { echo "test-rollback: ok: $*"; }

STUB="$TMP/stub"
mkdir -p "$STUB"
cat > "$STUB/findmnt" <<'EOF'
#!/usr/bin/env bash
fmt=""
for a in "$@"; do case "$a" in -no) ;; FSTYPE|UUID|OPTIONS) fmt="$a" ;; esac; done
case "$fmt" in
  FSTYPE) echo btrfs ;;
  UUID) echo 11111111-2222-3333-4444-555555555555 ;;
  OPTIONS) echo "rw,relatime,subvol=@" ;;
esac
EOF
# Fake btrfs: snapshot copies the root's etc directory into the new subvolume.
cat > "$STUB/btrfs" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "subvolume" ] && [ "$2" = "snapshot" ]; then
  src="$3"; dest="$4"
  mkdir -p "$dest"
  cp -a "$src/etc" "$dest/etc"
  exit 0
fi
if [ "$1" = "subvolume" ] && [ "$2" = "delete" ]; then
  rm -rf "$3"
  exit 0
fi
exit 0
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$STUB/mountpoint"
cat > "$STUB/id" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-u" ]; then echo 0; else echo root; fi
EOF
cat > "$STUB/df" <<'EOF'
#!/usr/bin/env bash
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf '/dev/fake 500000 100000 %s 20%% /boot/efi\n' "${FAKE_DF_AVAIL:-350000}"
EOF
chmod +x "$STUB"/*

T="$TMP/root"
mkdir -p "$T/etc/flux" "$T/etc" "$T/boot/efi/EFI/Microsoft/Boot" "$T/snapshots"
cp "$ROOT/rootfs/etc/flux/boot.toml" "$T/etc/flux/boot.toml"
cat > "$T/etc/fstab" <<'EOF'
UUID=11111111-2222-3333-4444-555555555555 / btrfs rw,noatime,compress=zstd:3,discard=async,subvol=/@ 0 0
UUID=11111111-2222-3333-4444-555555555555 /home btrfs rw,noatime,compress=zstd:3,discard=async,subvol=/@home 0 0
UUID=ABCD-1234 /boot/efi vfat rw 0 2
EOF
truncate -s 1M "$T/boot/vmlinuz-linux-surface" 2>/dev/null || dd if=/dev/zero of="$T/boot/vmlinuz-linux-surface" bs=1024 count=1024 status=none
truncate -s 2M "$T/boot/initramfs-linux-surface.img" 2>/dev/null || dd if=/dev/zero of="$T/boot/initramfs-linux-surface.img" bs=1024 count=2048 status=none
printf 'fake windows\n' > "$T/boot/efi/EFI/Microsoft/Boot/bootmgfw.efi"

run_snap() {
  PATH="$STUB:$PATH" FLUX_ESP="$T/boot/efi" FLUX_BOOT_DIR="$T/boot" \
    FLUX_SNAPSHOT_ROOT="$T/snapshots" FLUX_ROOT_TARGET="$T" \
    bash "$SNAP" "$@"
}

name="$(run_snap begin)" || fail "snapshot begin failed"
case "$name" in [0-9]*-[0-9]*) ;; *) fail "bad snapshot name: $name" ;; esac
[ -d "$T/snapshots/$name" ] || fail "snapshot directory missing"
grep -q "subvol=@snapshots/$name" "$T/snapshots/$name/etc/fstab" || fail "snapshot root fstab not rewritten"
grep -q "subvol=/@home" "$T/snapshots/$name/etc/fstab" || fail "home subvol changed"
grep -q "compress=zstd:3" "$T/snapshots/$name/etc/fstab" || fail "snapshot lost btrfs compression"
grep -q "discard=async" "$T/snapshots/$name/etc/fstab" || fail "snapshot lost async discard"
grep -q "noatime" "$T/snapshots/$name/etc/fstab" || fail "snapshot lost noatime"
[ -f "$T/boot/efi/EFI/flux/rollback/vmlinuz-linux-surface" ] || fail "rollback kernel missing"
[ -f "$T/boot/efi/EFI/flux/rollback/initramfs-linux-surface.img" ] || fail "rollback initramfs missing"
[ -f "$T/boot/efi/loader/entries/flux-rollback.conf" ] || fail "flux-rollback.conf missing"
grep -q "rootflags=subvol=@snapshots/$name" "$T/boot/efi/loader/entries/flux-rollback.conf" || fail "rollback entry subvol"
grep -q "linux   /EFI/flux/rollback/vmlinuz-linux-surface" "$T/boot/efi/loader/entries/flux-rollback.conf" || fail "rollback entry kernel"
grep -q "root=UUID=11111111-2222-3333-4444-555555555555" "$T/boot/efi/loader/entries/flux-rollback.conf" || fail "rollback entry root UUID"
ok "begin makes a snapshot, rewrites its fstab, copies kernel/initrd, writes rollback entry"

# Listing shows the snapshot and marks it as the rollback target.
run_snap list > "$TMP/list.log" || fail "list failed"
grep -q "$name" "$TMP/list.log" || fail "list does not show snapshot"
grep -q "yes" "$TMP/list.log" || fail "list does not mark rollback snapshot"
ok "list shows snapshots"

# Rollback points flux.conf at the rollback kernel and snapshot root.
printf 'default windows.conf\ntimeout 3\n' > "$T/boot/efi/loader/loader.conf"
run_snap rollback > "$TMP/rollback.log" 2>&1 || { cat "$TMP/rollback.log" >&2; fail "rollback failed"; }
[ -f "$T/boot/efi/loader/entries/flux.conf" ] || fail "flux.conf missing after rollback"
grep -q "linux   /EFI/flux/rollback/vmlinuz-linux-surface" "$T/boot/efi/loader/entries/flux.conf" || fail "flux.conf rollback kernel"
grep -q "rootflags=subvol=@snapshots/$name" "$T/boot/efi/loader/entries/flux.conf" || fail "flux.conf snapshot root"
grep -q '^default flux.conf$' "$T/boot/efi/loader/loader.conf" || fail "loader default not set to flux.conf"
grep -q "subvol=@snapshots/$name" "$T/snapshots/$name/etc/fstab" || fail "snapshot fstab subvol after rollback"
ok "rollback sets flux.conf to the snapshot and makes Flux the default entry"

# Low ESP space stops the snapshot before any change.
before="$(ls "$T/snapshots" | wc -l | tr -d ' ')"
if FAKE_DF_AVAIL=100 PATH="$STUB:$PATH" FLUX_ESP="$T/boot/efi" FLUX_BOOT_DIR="$T/boot" \
    FLUX_SNAPSHOT_ROOT="$T/snapshots" FLUX_ROOT_TARGET="$T" bash "$SNAP" begin > "$TMP/low.log" 2>&1; then
  fail "snapshot succeeded with no ESP space"
fi
grep -q 'not enough free space' "$TMP/low.log" || { cat "$TMP/low.log" >&2; fail "low space message"; }
after="$(ls "$T/snapshots" | wc -l | tr -d ' ')"
[ "$before" = "$after" ] || fail "low space snapshot changed snapshots"
ok "low ESP space is rejected before making a snapshot"

# Non-btrfs root is rejected clearly.
cat > "$STUB/findmnt" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do case "$a" in FSTYPE) fmt="$a" ;; esac; done
[ "${@: -2:1}" = "FSTYPE" ] && echo ext4 || echo "rw,relatime"
EOF
chmod +x "$STUB/findmnt"
if PATH="$STUB:$PATH" FLUX_ESP="$T/boot/efi" FLUX_BOOT_DIR="$T/boot" \
    FLUX_SNAPSHOT_ROOT="$T/snapshots" FLUX_ROOT_TARGET="$T" bash "$SNAP" begin > "$TMP/ext4.log" 2>&1; then
  fail "snapshot succeeded on ext4"
fi
grep -q 'needs a btrfs root' "$TMP/ext4.log" || { cat "$TMP/ext4.log" >&2; fail "ext4 message"; }
ok "non-btrfs root is rejected"

echo "test-rollback: all tests passed"
