#!/usr/bin/env bash
# Test Flux Office launcher, MIME defaults and schoolwork group behaviour with stubs.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUX="$ROOT/rootfs/usr/local/bin/flux"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "test-office: FAIL: $*" >&2; exit 1; }
ok()   { echo "test-office: ok: $*"; }

BIN="$TMP/bin"
mkdir -p "$BIN" "$TMP/calls" "$TMP/apps" "$TMP/stage/applications"
cat > "$BIN/flux-office" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" > "$TMP/calls/office"
exit 0
EOF
cat > "$BIN/id" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-u" ]; then echo 0; else echo root; fi
EOF
cat > "$BIN/pacman" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" >> "$TMP/calls/pacman"
if [ "\$1" = "-Q" ]; then [ -f "$TMP/installed" ] && exit 0 || exit 1; fi
exit 0
EOF
cat > "$BIN/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" >> "$TMP/calls/systemctl"
exit 0
EOF
cat > "$BIN/flatpak" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" >> "$TMP/calls/flatpak"
exit 1
EOF
cat > "$BIN/xdg-mime" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" >> "$TMP/calls/xdg-mime"
exit 0
EOF
cat > "$BIN/runuser" <<EOF
#!/usr/bin/env bash
while [ "\${1:-}" != "--" ] && [ \$# -gt 0 ]; do shift; done
shift
exec "\$@"
EOF
cat > "$BIN/update-desktop-database" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$BIN"/*

# 1. flux office launches /usr/bin/flux-office with the argument intact.
PATH="$BIN:$PATH" FLUX_OFFICE_BIN="$BIN/flux-office" bash "$FLUX" office "$TMP/My File.docx" > "$TMP/office.log" 2>&1 || { cat "$TMP/office.log" >&2; fail "flux office"; }
grep -q -- "$TMP/My File.docx" "$TMP/calls/office" || fail "flux office did not pass the file argument"
ok "flux office opens Flux Office with the file path"

# Stage a fake root copy of flux with the repository group lists.
cp "$ROOT/rootfs/usr/share/flux/applications/flux-office.desktop" "$TMP/stage/applications/flux-office.desktop"
sed -e "s#GROUP_DIR=\"/usr/share/flux/groups\"#GROUP_DIR=\"$ROOT/packages/groups\"#" \
    -e "s#OFFICE_DESKTOP_SRC:-/usr/share/flux/applications/flux-office.desktop#OFFICE_DESKTOP_SRC:-$TMP/stage/applications/flux-office.desktop#" \
    -e "s#OFFICE_DESKTOP_DIR:-/usr/share/applications#OFFICE_DESKTOP_DIR:-$TMP/apps#" "$FLUX" > "$TMP/flux-root"

# 2. groups output shows Flux Office as built in.
PATH="$BIN:$PATH" bash "$TMP/flux-root" groups > "$TMP/groups.log" 2>&1 || { cat "$TMP/groups.log" >&2; fail "flux groups"; }
grep -q 'Flux Office (Document, Spreadsheet, Slides) is always installed' "$TMP/groups.log" || fail "flux groups does not show Flux Office built in"
grep -q 'schoolwork group adds PDF' "$TMP/groups.log" || fail "flux groups does not explain schoolwork"
ok "flux groups lists Flux Office as built in"

# 3. schoolwork install installs only its package list, restores launcher/defaults, no ONLYOFFICE.
PATH="$BIN:$PATH" SUDO_USER=testuser bash "$TMP/flux-root" install-group schoolwork > "$TMP/group.log" 2>&1 || { cat "$TMP/group.log" >&2; fail "install-group schoolwork"; }
for pkg in $(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "$ROOT/packages/groups/schoolwork.list"); do
  grep -q -- "$pkg" "$TMP/calls/pacman" || fail "schoolwork package missing from pacman call: $pkg"
done
! grep -q -- '-S --needed --noconfirm.*onlyoffice' "$TMP/calls/pacman" || fail "schoolwork tried to install ONLYOFFICE"
[ -f "$TMP/apps/flux-office.desktop" ] || fail "schoolwork did not restore Flux Office launcher"
[ ! -e "$TMP/calls/flatpak" ] || fail "schoolwork called flatpak"
[ "$(grep -c 'flux-office.desktop' "$TMP/calls/xdg-mime")" -eq 3 ] || fail "schoolwork did not set the three Flux Office MIME defaults"
grep -q 'enable --now cups.socket' "$TMP/calls/systemctl" || fail "schoolwork did not enable cups.socket"
! grep -q 'enable --now avahi-daemon' "$TMP/calls/systemctl" || fail "schoolwork enabled printer auto-scan"
grep -q 'Flux Office is built in' "$TMP/group.log" || fail "schoolwork output does not mention built-in Flux Office"
ok "schoolwork installs its packages, restores Flux Office launcher/defaults, and does not install ONLYOFFICE"

# 4. remove-group schoolwork removes packages but never Flux Office, its launcher or defaults.
: > "$TMP/installed"
: > "$TMP/calls/pacman"
PATH="$BIN:$PATH" bash "$TMP/flux-root" remove-group schoolwork > "$TMP/remove.log" 2>&1 || { cat "$TMP/remove.log" >&2; fail "remove-group schoolwork"; }
grep -q -- '-Rns --noconfirm' "$TMP/calls/pacman" || fail "remove-group did not call pacman -Rns"
! grep -q -- 'flux-office' "$TMP/calls/pacman" || fail "remove-group tried to remove Flux Office"
[ -f "$TMP/apps/flux-office.desktop" ] || fail "remove-group removed the Flux Office launcher"
grep -q 'Flux Office is built in and stays installed' "$TMP/remove.log" || fail "remove-group output does not confirm Flux Office stays"
ok "remove-group schoolwork keeps Flux Office and its launcher"

# 5. Repo lists and docs have no ONLYOFFICE integration.
if grep -rniE 'onlyoffice|org\.onlyoffice' "$ROOT/packages" "$ROOT/rootfs/usr/local/bin/flux" "$ROOT/rootfs/usr/local/bin/flux-setup" "$ROOT/rootfs/usr/share/flux/applications" > "$TMP/only.log" 2>&1; then
  cat "$TMP/only.log" >&2; fail "ONLYOFFICE reference remains"
fi
ok "no ONLYOFFICE references remain in office control files"

echo "test-office: all tests passed"
