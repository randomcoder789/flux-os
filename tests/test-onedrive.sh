#!/usr/bin/env bash
# Test flux onedrive config/status/pause/resume and flux perf with stub tools.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUX="$ROOT/rootfs/usr/local/bin/flux"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "test-onedrive: FAIL: $*" >&2; exit 1; }
ok()   { echo "test-onedrive: ok: $*"; }

BIN="$TMP/bin"
HOME_DIR="$TMP/home"
CFG="$TMP/config"
CALLS="$TMP/calls"
mkdir -p "$BIN" "$HOME_DIR" "$CFG" "$CALLS"
printf '#!/usr/bin/env bash\necho %s\n' 1000 > "$BIN/id"
cat > "$BIN/onedrive" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" >> "$CALLS/onedrive"
if [ "\${1:-}" = "--version" ]; then echo "onedrive v2.5.12"; exit 0; fi
if [ "\${1:-}" = "--confdir" ]; then
  mkdir -p "\$2"
  printf 'FAKE-TOKEN-DO-NOT-PRINT\\n' > "\$2/refresh_token"
  exit 0
fi
exit 0
EOF
cat > "$BIN/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" >> "$CALLS/systemctl"
case "\${2:-}" in
  is-active) echo active ;;
  is-enabled) echo enabled ;;
esac
exit 0
EOF
cat > "$BIN/free" <<'EOF'
#!/usr/bin/env bash
printf '               total        used        free      shared  buff/cache   available\n'
printf 'Mem:            7800         420        3100          80        4280        7000\n'
printf 'Swap:           3900          25        3875\n'
EOF
cat > "$BIN/swapon" <<'EOF'
#!/usr/bin/env bash
printf '/dev/zram0 partition 3.9G 24M\n'
EOF
cat > "$BIN/zramctl" <<'EOF'
#!/usr/bin/env bash
printf 'NAME ALGORITHM DISKSIZE DATA COMPR TOTAL STREAMS MOUNTPOINTS\n'
printf '/dev/zram0 zstd 3.8G 120M 30M 12M 8 [SWAP]\n'
EOF
cat > "$BIN/ps" <<'EOF'
#!/usr/bin/env bash
printf '  512000 flux-browser\n  300000 QtWebEngineProcess\n'
printf '  180000 quickshell\n'
printf '   90000 niri\n'
EOF
cat > "$BIN/systemd-analyze" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "blame" ]; then printf '1.2s iwd.service\n0.4s greetd.service\n'; else printf 'Startup finished in 4.2s (firmware) + 1.1s (loader) + 5.0s (kernel) + 3.0s (userspace) = 13.3s\n'; fi
EOF
chmod +x "$BIN"/*
run_flux() {
  PATH="$BIN:$PATH" HOME="$HOME_DIR" XDG_CONFIG_HOME="$CFG" bash "$FLUX" "$@"
}

# Not set up yet.
run_flux onedrive status > "$TMP/status0.log" 2>&1 || { cat "$TMP/status0.log" >&2; fail "onedrive status before setup"; }
grep -q 'not set up' "$TMP/status0.log" || fail "status should say not set up"

# Setup: empty answer accepts the default sync folder; stub signs in and writes a token.
printf '\n' | run_flux onedrive setup > "$TMP/setup.log" 2>&1 || { cat "$TMP/setup.log" >&2; fail "onedrive setup"; }
CONF="$HOME_DIR/.config/onedrive/config"
[ -f "$CONF" ] || fail "onedrive config not created"
grep -q "sync_dir = \"$HOME_DIR/OneDrive\"" "$CONF" || fail "sync folder is not ~/OneDrive"
grep -Fq 'skip_file = "~*|.~*|*.tmp|*.swp|*.partial|Thumbs.db|desktop.ini|.DS_Store"' "$CONF" || fail "default skip_file missing"
grep -q 'skip_dir = "node_modules|__pycache__|venv"' "$CONF" || fail "default skip_dir missing"
grep -q 'skip_dotfiles = "true"' "$CONF" || fail "skip_dotfiles not enabled"
grep -q 'skip_symlinks = "true"' "$CONF" || fail "skip_symlinks not enabled"
grep -q -- "--confdir $HOME_DIR/.config/onedrive" "$CALLS/onedrive" || fail "onedrive sign-in command not run"
grep -q -- '--user enable --now onedrive.service' "$CALLS/systemctl" || fail "onedrive user service not enabled"
[ -s "$HOME_DIR/.config/onedrive/refresh_token" ] || fail "sign-in token missing from user config"
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) echo "test-onedrive: note: skipping strict file-mode check on Windows" ;;
  *) [ "$(stat -c '%a' "$CONF")" = "600" ] || fail "onedrive config mode is not 600" ;;
esac
ok "setup writes private config with sync folder and excludes, signs in, starts service"

# Custom relative folder becomes under home.
printf 'Sync\n' | run_flux onedrive setup > "$TMP/setup2.log" 2>&1 || { cat "$TMP/setup2.log" >&2; fail "onedrive setup with custom folder"; }
grep -q "sync_dir = \"$HOME_DIR/Sync\"" "$CONF" || fail "custom folder not under home"
[ -d "$HOME_DIR/Sync" ] || fail "custom sync folder not created"
ok "setup accepts a custom sync folder"

# Status never prints the sign-in token.
run_flux onedrive status > "$TMP/status.log" 2>&1 || { cat "$TMP/status.log" >&2; fail "onedrive status"; }
grep -q 'Sync folder:' "$TMP/status.log" || fail "status missing sync folder"
grep -q 'Excluded files:' "$TMP/status.log" || fail "status missing excluded files"
grep -q 'Excluded folders:' "$TMP/status.log" || fail "status missing excluded folders"
grep -q 'Sync: active' "$TMP/status.log" || fail "status missing active state"
! grep -q 'FAKE-TOKEN' "$TMP/status.log" || fail "status printed the sign-in token"
ok "status shows folder, excludes and service state without the token"

# Pause writes a marker and stops the service; resume removes it and starts it.
run_flux onedrive pause > "$TMP/pause.log" 2>&1 || { cat "$TMP/pause.log" >&2; fail "onedrive pause"; }
[ -f "$CFG/flux/onedrive-paused" ] || fail "pause marker missing"
grep -q -- '--user stop onedrive.service' "$CALLS/systemctl" || fail "pause did not stop service"
run_flux onedrive status > "$TMP/status2.log" 2>&1
grep -q 'Sync: paused' "$TMP/status2.log" || fail "status should say paused"
run_flux onedrive resume > "$TMP/resume.log" 2>&1 || { cat "$TMP/resume.log" >&2; fail "onedrive resume"; }
[ ! -e "$CFG/flux/onedrive-paused" ] || fail "pause marker not removed"
grep -q -- '--user start onedrive.service' "$CALLS/systemctl" || fail "resume did not start service"
ok "pause and resume stop/start the service and persist the pause marker"

# Perf prints plain-text RAM, top apps, boot time and zram stats.
run_flux perf > "$TMP/perf.log" 2>&1 || { cat "$TMP/perf.log" >&2; fail "flux perf"; }
grep -q 'Flux performance snapshot' "$TMP/perf.log" || fail "perf missing title"
grep -q 'used 420 MiB of 7800 MiB' "$TMP/perf.log" || fail "perf missing RAM use"
grep -q 'zram0' "$TMP/perf.log" || fail "perf missing zram stats"
grep -q 'flux-browser' "$TMP/perf.log" || fail "perf missing top apps"
grep -q 'Startup finished in' "$TMP/perf.log" || fail "perf missing boot time"
ok "flux perf prints RAM, top apps, boot time and zram stats"

echo "test-onedrive: all tests passed"
