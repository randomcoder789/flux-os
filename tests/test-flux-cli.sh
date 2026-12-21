#!/usr/bin/env bash
# Test the pure-logic parts of the flux CLI with stub system tools.
# No Flatpak, pacman or root access is needed.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUX="$ROOT/rootfs/usr/local/bin/flux"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "test-flux-cli: FAIL: $*" >&2; exit 1; }
ok()   { echo "test-flux-cli: ok: $*"; }

# ── Browser state and swap ──────────────────────────────────────────────────
BIN="$TMP/bin"
mkdir -p "$BIN" "$TMP/config/flux" "$TMP/calls"
cat > "$BIN/flatpak" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TMP/calls/flatpak"
case "\$1" in
  info) id="\${@: -1}"; [ -f "$TMP/installed/\$id" ] ;;
  install) id="\${@: -1}"; mkdir -p "$TMP/installed"; : > "$TMP/installed/\$id" ;;
  uninstall) id="\${@: -1}"; rm -f "$TMP/installed/\$id" ;;
  *) exit 0 ;;
esac
EOF
cat > "$BIN/sudo" <<'EOF'
#!/usr/bin/env bash
"$@"
EOF
cat > "$BIN/pacman" <<EOF
#!/usr/bin/env bash
printf '%s
' "\$*" >> "$TMP/calls/pacman-browser"
exit 0
EOF
# Flux Browser is built into the OS.
printf '#!/usr/bin/env bash
exit 0
' > "$BIN/flux-browser"
cat > "$BIN/xdg-settings" <<EOF
#!/usr/bin/env bash
printf 'xdg-settings %s\n' "\$*" >> "$TMP/calls/xdg"
exit 0
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$BIN/update-desktop-database"
chmod +x "$BIN"/*

run_flux() {
  PATH="$BIN:$PATH" XDG_CONFIG_HOME="$TMP/config" bash "$FLUX" "$@"
}

[ "$(run_flux browser current)" = "none" ] || fail "fresh browser should be none"
run_flux browser set flux-browser > "$TMP/set1.log" 2>&1 || { cat "$TMP/set1.log" >&2; fail "browser set flux-browser"; }
[ "$(run_flux browser current)" = "flux-browser" ] || fail "browser not saved as flux-browser"
grep -q 'flux-browser.desktop' "$TMP/calls/xdg" || fail "default browser not set to Flux Browser"
! grep -q 'org.mozilla.firefox' "$TMP/calls/flatpak" 2>/dev/null || fail "Flux Browser should not use Flatpak"

run_flux browser set firefox > "$TMP/set2.log" 2>&1 || { cat "$TMP/set2.log" >&2; fail "browser set firefox"; }
[ "$(run_flux browser current)" = "firefox" ] || fail "browser not swapped to firefox"
[ -f "$TMP/installed/org.mozilla.firefox" ] || fail "Firefox stub not installed"
[ -x "$BIN/flux-browser" ] || fail "built-in Flux Browser must stay installed after swap"
grep -q 'org.mozilla.firefox.desktop' "$TMP/calls/xdg" || fail "default browser not set to Firefox"

run_flux browser set flux-browser > "$TMP/set3.log" 2>&1 || { cat "$TMP/set3.log" >&2; fail "browser set flux-browser back"; }
[ "$(run_flux browser current)" = "flux-browser" ] || fail "browser not swapped back to Flux Browser"
[ ! -f "$TMP/installed/org.mozilla.firefox" ] || fail "Flatpak Firefox not removed on swap back"
grep -q 'uninstall --system --noninteractive -y org.mozilla.firefox' "$TMP/calls/flatpak" || fail "Flatpak uninstall not called"

run_flux browser set firefox > /dev/null 2>&1
run_flux browser remove > "$TMP/remove.log" 2>&1 || { cat "$TMP/remove.log" >&2; fail "browser remove firefox"; }
[ "$(run_flux browser current)" = "flux-browser" ] || fail "browser remove did not return to built-in Flux Browser"
[ ! -f "$TMP/installed/org.mozilla.firefox" ] || fail "Firefox stub not removed by browser remove"
run_flux browser remove > "$TMP/remove-builtin.log" 2>&1 || { cat "$TMP/remove-builtin.log" >&2; fail "browser remove with built-in"; }
grep -q 'cannot be removed' "$TMP/remove-builtin.log" || fail "built-in remove message"
[ "$(run_flux browser current)" = "flux-browser" ] || fail "built-in browser state changed"
ok "browser set/swap/remove keeps built-in Flux Browser, removes swapped Flatpaks, and sets the default"

# Invalid browser name fails and keeps state.
if run_flux browser set chrome > "$TMP/bad.log" 2>&1; then fail "unknown browser accepted"; fi
[ "$(run_flux browser current)" = "flux-browser" ] || fail "invalid browser changed state"
ok "unknown browser is rejected"

# browser open with no browser fails clearly.
printf 'none\n' > "$TMP/config/flux/browser"
if run_flux browser open > "$TMP/open.log" 2>&1; then fail "browser open worked with no browser"; fi
grep -q 'No browser is selected' "$TMP/open.log" || fail "browser open error message"
printf 'flux-browser\n' > "$TMP/config/flux/browser"
ok "browser open explains how to select a browser"

# ── AI key handling (system keyring) ───────────────────────────────────────
KEYRING="$TMP/keyring"
mkdir -p "$KEYRING"
cat > "$BIN/secret-tool" <<EOF
#!/usr/bin/env bash
store="$KEYRING"
cmd="\${1:-}"; shift || true
key=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    --label=*) shift ;;
    --label) shift 2 ;;
    --all) shift ;;
    store|lookup|clear|search) cmd="\$1"; shift ;;
    *) key="\${key:+\${key}_}\$1"; shift ;;
  esac
done
case "\$cmd" in
  store) mkdir -p "\$store"; cat > "\$store/\$key"; exit 0 ;;
  lookup) [ -r "\$store/\$key" ] && { cat "\$store/\$key"; exit 0; }; exit 1 ;;
  clear) rm -f "\$store/\$key"; exit 0 ;;
  search) for f in "\$store"/service_flux-vault_account_*; do [ -e "\$f" ] || continue; printf 'attribute.account = %s\n' "\${f##*_account_}"; done; exit 0 ;;
esac
exit 1
EOF
chmod +x "$BIN/secret-tool"
TESTKEY='test-key-not-a-real-openrouter-key'
ENVFILE="$TMP/config/flux/ai.env"
KEYFILE="$KEYRING/service_flux-ai_key_openrouter"

printf '%s
' "$TESTKEY" |   PATH="$BIN:$PATH" XDG_CONFIG_HOME="$TMP/config" bash "$FLUX" ai setup > "$TMP/ai.log" 2>&1 || { cat "$TMP/ai.log" >&2; fail "ai setup"; }
[ -f "$KEYFILE" ] || fail "key not stored in the keyring stub"
[ "$(cat "$KEYFILE")" = "$TESTKEY" ] || fail "keyring value mismatch"
[ ! -e "$ENVFILE" ] || fail "ai setup must not write a plain ai.env file"
! grep -q "$TESTKEY" "$TMP/ai.log" || fail "ai setup printed the key"
PATH="$BIN:$PATH" XDG_CONFIG_HOME="$TMP/config" bash "$FLUX" ai status > "$TMP/status.log" 2>&1
grep -q 'OpenRouter key: present (system keyring)' "$TMP/status.log" || fail "ai status does not report key in keyring"
! grep -q "$TESTKEY" "$TMP/status.log" || fail "ai status printed the key"
ok "ai setup saves the key in the system keyring, writes no plain file, and status never prints it"

# A key containing a quote is rejected and the old key remains.
before="$(cat "$KEYFILE")"
if printf "bad'quote-key
" | PATH="$BIN:$PATH" XDG_CONFIG_HOME="$TMP/config" bash "$FLUX" ai setup > "$TMP/ai-bad.log" 2>&1; then
  fail "key with quote was accepted"
fi
[ "$(cat "$KEYFILE")" = "$before" ] || fail "rejected key modified the keyring"
ok "unsafe key input is rejected without touching the keyring"

# An old plain ai.env is imported into the keyring and then removed.
OLDKEY='old-key-not-a-real-openrouter-key'
rm -f "$KEYFILE"
mkdir -p "$(dirname "$ENVFILE")"
printf "export OPENROUTER_API_KEY='%s'
export OPENROUTER_BASE_URL='https://openrouter.ai/api/v1'
" "$OLDKEY" > "$ENVFILE"
PATH="$BIN:$PATH" XDG_CONFIG_HOME="$TMP/config" bash "$FLUX" ai setup < /dev/null > "$TMP/ai-import.log" 2>&1 || { cat "$TMP/ai-import.log" >&2; fail "ai setup import"; }
[ ! -e "$ENVFILE" ] || fail "old ai.env was not removed after import"
[ "$(cat "$KEYFILE" 2>/dev/null || true)" = "$OLDKEY" ] || fail "old key was not imported into the keyring"
! grep -q "$OLDKEY" "$TMP/ai-import.log" || fail "ai import printed the key"
grep -q 'moved the old OpenRouter key' "$TMP/ai-import.log" || fail "ai import did not explain the move"
ok "old plain ai.env key is moved into the keyring and the file is removed"

# ── Optional group install builds the right package list ───────────────────
ROOTBIN="$TMP/rootbin"
mkdir -p "$ROOTBIN"
cat > "$ROOTBIN/id" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-u" ]; then echo 0; else echo root; fi
EOF
cat > "$ROOTBIN/pacman" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TMP/calls/pacman"
if [ "\$1" = "-Q" ]; then exit 1; fi
exit 0
EOF
cat > "$ROOTBIN/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TMP/calls/systemctl"
exit 0
EOF
chmod +x "$ROOTBIN"/*
# Group list directory is read from the installed path; stage a fake root
# copy of flux with GROUP_DIR pointed at the repository package lists.
sed "s#GROUP_DIR=\"/usr/share/flux/groups\"#GROUP_DIR=\"$ROOT/packages/groups\"#" "$FLUX" > "$TMP/flux-root"
PATH="$ROOTBIN:$PATH" bash "$TMP/flux-root" install-group coding > "$TMP/group.log" 2>&1 || { cat "$TMP/group.log" >&2; fail "install-group coding"; }
grep -q -- '-S --needed --noconfirm' "$TMP/calls/pacman" || fail "pacman not called with install flags"
for pkg in $(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "$ROOT/packages/groups/coding.list"); do
  grep -q -- "$pkg" "$TMP/calls/pacman" || fail "group package missing from pacman call: $pkg"
done
# Make sure the group list used was the repository's coding list, not another group.
! grep -q -- 'kicad' "$TMP/calls/pacman" || fail "coding install pulled engineering packages"
ok "install-group passes exactly the coding package list to pacman"

PATH="$ROOTBIN:$PATH" bash "$TMP/flux-root" install-printer > "$TMP/printer.log" 2>&1 || { cat "$TMP/printer.log" >&2; fail "install-printer"; }
for pkg in cups cups-filters system-config-printer; do
  grep -q -- "$pkg" "$TMP/calls/pacman" || fail "install-printer did not install $pkg"
done
grep -q 'enable --now cups.socket' "$TMP/calls/systemctl" || fail "install-printer did not enable cups.socket"
! grep -q 'enable --now avahi-daemon' "$TMP/calls/systemctl" || fail "install-printer enabled printer auto-scan (avahi)"
grep -q 'disable cups-browsed.service avahi-daemon.service' "$TMP/calls/systemctl" || fail "install-printer did not keep auto-scan off"
ok "install-printer installs CUPS, enables cups.socket, and leaves network auto-scan off"

if PATH="$ROOTBIN:$PATH" bash "$TMP/flux-root" install-group unknown > "$TMP/group-bad.log" 2>&1; then
  fail "unknown group accepted"
fi
grep -q "unknown group" "$TMP/group-bad.log" || fail "unknown group error message"
ok "unknown group is rejected"

echo "test-flux-cli: all tests passed"
