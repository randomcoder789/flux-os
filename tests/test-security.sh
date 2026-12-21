#!/usr/bin/env bash
# Security hardening and helper tests with stubs. No root or real nftables needed.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUX="$ROOT/rootfs/usr/local/bin/flux"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "test-security: FAIL: $*" >&2; exit 1; }
ok()   { echo "test-security: ok: $*"; }
need() { grep -Fq -- "$2" "$ROOT/$1" || fail "$1: missing: $2"; }

# 1. Firewall, sysctl, mounts, DNS, Wi-Fi MAC, login and lock config.
need rootfs/etc/nftables.conf 'policy drop;'
need rootfs/etc/nftables.conf 'chain output'
need rootfs/etc/nftables.conf 'iifname "lo" accept'
! grep -q 'ssh' "$ROOT/packages/base.list" "$ROOT/packages/aur.list" "$ROOT/profiles/flux/packages.x86_64" || fail "SSH server must not be installed"
need rootfs/etc/sysctl.d/99-flux-security.conf 'kernel.kptr_restrict = 2'
need rootfs/etc/sysctl.d/99-flux-security.conf 'kernel.dmesg_restrict = 1'
need rootfs/etc/sysctl.d/99-flux-security.conf 'kernel.yama.ptrace_scope = 1'
need rootfs/etc/sysctl.d/99-flux-security.conf 'kernel.unprivileged_bpf_disabled = 1'
need rootfs/etc/systemd/system/tmp.mount 'nosuid,nodev,noexec'
need rootfs/etc/systemd/system/dev-shm.mount 'nosuid,nodev,noexec'
need rootfs/etc/systemd/resolved.conf.d/flux.conf 'DNSOverTLS=yes'
need rootfs/etc/systemd/network/99-flux-wifi-random.link 'MACAddressPolicy=random'
need rootfs/etc/sudoers.d/99-flux-policy '%wheel ALL=(ALL:ALL) ALL'
! grep -v '^[[:space:]]*#' "$ROOT/rootfs/etc/sudoers.d/99-flux-policy" | grep -q 'NOPASSWD' || fail "Flux sudoers must not allow NOPASSWD"
need rootfs/usr/local/bin/flux-install-finalize 'usermod -s /usr/bin/nologin root'
need rootfs/usr/local/bin/flux-install-finalize 'passwd -l root'
need rootfs/usr/local/bin/flux-autostart 'swayidle -w timeout 600'
need rootfs/usr/local/bin/flux-autostart 'before-sleep'
need rootfs/etc/pam.d/greetd 'pam_gnome_keyring.so'
need docs/security.md 'Secure Boot'
ok "firewall, sysctl, tmpfs, DoT, random MAC, login, keyring unlock and auto lock are configured"

# 2. Services are enabled and documented.
for unit in flux-firewall.service flux-update-check.timer flux-red-netns-clean.service tmp.mount dev-shm.mount; do
  grep -q "$unit" "$ROOT/rootfs/usr/local/bin/flux-install-finalize" || fail "finalize does not enable $unit"
done
need packages/base.list 'gnome-keyring'
need packages/base.list 'libsecret'
need packages/base.list 'swayidle'
need packages/base.list 'nftables'
need packages/base.list 'bubblewrap'
need packages/base.list 'nmap'
need packages/base.list 'metasploit'
! grep -q '^nmap$' "$ROOT/packages/groups/hacking.list" || fail "nmap must be preinstalled, not in the optional hacking group"
need packages/groups/hacking.list 'podman'
need packages/groups/hacking.list 'ghidra'
OK_PKGS=1
for p in nmap zaproxy hashcat john aircrack-ng wireshark-cli metasploit sqlmap hydra gobuster nikto exploitdb mitmproxy bettercap openbsd-netcat socat tcpdump binwalk radare2 evtest; do
  grep -qx "$p" "$ROOT/packages/base.list" || { OK_PKGS=0; echo "missing preinstalled tool: $p" >&2; }
done
[ "$OK_PKGS" = 1 ] || fail "hacking tools must be preinstalled in base.list"
ok "security services enabled; hacking tools and hardening packages preinstalled; lab stays optional"

# 3. flux security reports plain results using stub tools.
BIN="$TMP/bin"; mkdir -p "$BIN" "$TMP/home"
cat > "$BIN/ss" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  is-active) exit 0 ;;
  is-enabled) exit 0 ;;
esac
exit 0
EOF
cat > "$BIN/pgrep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$BIN/findmnt" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *"OPTIONS /tmp"*) echo "rw,nosuid,nodev,noexec" ;;
  *"OPTIONS /dev/shm"*) echo "rw,nosuid,nodev,noexec" ;;
  *) echo "/dev/mapper/flux-root" ;;
esac
EOF
cat > "$BIN/lsblk" <<'EOF'
#!/usr/bin/env bash
echo crypt
EOF
cat > "$BIN/secret-tool" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$BIN"/*
PATH="$ROOT/rootfs/usr/local/bin:$BIN:$PATH" HOME="$TMP/home" bash "$FLUX" security > "$TMP/audit.log" 2>&1 || { cat "$TMP/audit.log" >&2; fail "flux security"; }
for needle in 'Firewall:' 'Listening ports' 'Auto lock: swayidle running' 'Root encryption: yes' 'Daily update check timer: enabled' '/tmp flags: nosuid,nodev,noexec' 'Secure Boot: off'; do
  grep -q "$needle" "$TMP/audit.log" || { cat "$TMP/audit.log" >&2; fail "flux security audit missing: $needle"; }
done
grep -q 'Listening ports on non-loopback addresses: none' "$TMP/audit.log" || fail "flux security should see no listening ports"
ok "flux security prints firewall, ports, lock, encryption, updates, tmpfs and Secure Boot status"

# 4. Password vault uses the keyring and never prints the secret when saving.
KEYRING="$TMP/keyring"; mkdir -p "$KEYRING"
cat > "$BIN/secret-tool" <<'EOF'
#!/usr/bin/env bash
store="${KEYRING:?}"; cmd="${1:-}"; shift || true; key=""
while [ $# -gt 0 ]; do
  case "$1" in
    --label=*) shift ;;
    --label) shift 2 ;;
    store|lookup|clear|search) cmd="$1"; shift ;;
    *) key="${key:+${key}_}$1"; shift ;;
  esac
done
case "$cmd" in
  store) mkdir -p "$store"; cat > "$store/$key"; exit 0 ;;
  lookup) [ -r "$store/$key" ] && { cat "$store/$key"; exit 0; }; exit 1 ;;
  clear) rm -f "$store/$key"; exit 0 ;;
  search) for f in "$store"/service_flux-vault_account_*; do [ -e "$f" ] || continue; printf 'attribute.account = %s
' "${f##*_account_}"; done; exit 0 ;;
esac
exit 1
EOF
chmod +x "$BIN/secret-tool"
export KEYRING
SECRET='not-a-real-password-value'
printf '%s\n%s\n' "$SECRET" "$SECRET" | PATH="$BIN:$PATH" HOME="$TMP/home" bash "$FLUX" vault set bank > "$TMP/vault-set.log" 2>&1 || { cat "$TMP/vault-set.log" >&2; fail "vault set"; }
[ "$(cat "$KEYRING/service_flux-vault_account_bank" 2>/dev/null || true)" = "$SECRET" ] || fail "vault did not store the secret in the keyring"
! grep -q "$SECRET" "$TMP/vault-set.log" || fail "vault set printed the secret"
PATH="$BIN:$PATH" HOME="$TMP/home" bash "$FLUX" vault list > "$TMP/vault-list.log" 2>&1
grep -qx 'bank' "$TMP/vault-list.log" || fail "vault list missing bank"
[ "$(PATH="$BIN:$PATH" HOME="$TMP/home" bash "$FLUX" vault get bank 2>/dev/null)" = "$SECRET" ] || fail "vault get did not return the secret"
PATH="$BIN:$PATH" HOME="$TMP/home" bash "$FLUX" vault delete bank >/dev/null 2>&1
[ ! -e "$KEYRING/service_flux-vault_account_bank" ] || fail "vault delete did not remove the secret"
ok "vault stores, lists, reads and deletes passwords in the keyring"

# 5. Update check writes and clears the waiting-state file.
cat > "$BIN/checkupdates" <<'EOF'
#!/usr/bin/env bash
if [ -f "$CHECKUPDATES_FILE" ]; then cat "$CHECKUPDATES_FILE"; exit 0; fi
exit 2
EOF
chmod +x "$BIN/checkupdates"
printf 'linux 6.12-1 -> 6.12-2\nfirefox 1 -> 2\n' > "$TMP/updates"
CHECKUPDATES_FILE="$TMP/updates" XDG_CACHE_HOME="$TMP/cache" PATH="$BIN:$PATH" bash "$ROOT/rootfs/usr/local/bin/flux-update-check" > "$TMP/upd1.log" 2>&1 || { cat "$TMP/upd1.log" >&2; fail "update check with updates"; }
grep -q 'Updates waiting: 2' "$TMP/upd1.log" || fail "update check count"
[ -s "$TMP/cache/flux/updates-available" ] || fail "update state file not written"
CHECKUPDATES_FILE="$TMP/missing" XDG_CACHE_HOME="$TMP/cache" PATH="$BIN:$PATH" bash "$ROOT/rootfs/usr/local/bin/flux-update-check" > "$TMP/upd2.log" 2>&1
grep -q 'No updates waiting' "$TMP/upd2.log" || fail "update check should report no updates"
[ ! -e "$TMP/cache/flux/updates-available" ] || fail "update state file not cleared"
ok "update check reports waiting updates and clears the state when none remain"

echo "test-security: all tests passed"
