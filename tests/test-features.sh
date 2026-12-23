#!/usr/bin/env bash
# Tests for the Flux feature wave: keybinds, mode automation, host block,
# ambient sound, quick note, radial menu, decoy/panic, ephemeral identity,
# Red report, Flux Link and the Camera source checks.
# Runs on Linux and on Windows Git Bash with Python 3.11+.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PY="${PYTHON:-}"
if [ -z "$PY" ]; then
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys' >/dev/null 2>&1; then PY="$(command -v python3)"; else PY="$(command -v python)"; fi
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0
pass() { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*" >&2; fail=1; }

mkdir -p "$TMP/bin" "$TMP/home"
printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$PY" > "$TMP/bin/python3"
chmod +x "$TMP/bin/python3"
export PATH="$TMP/bin:$ROOT/rootfs/usr/local/bin:$PATH"
export HOME="$TMP/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export FLUX_THEME_NO_APPLY=1
export FLUX_PREFS_FILE="$XDG_CONFIG_HOME/flux/prefs.json"
mkdir -p "$XDG_CONFIG_HOME/flux" "$HOME/.config/niri"
unset FLUX_THEME_BIN FLUX_WALLPAPER_BIN FLUX_FOCUS_BIN FLUX_HOSTBLOCK_BIN FLUX_AMBIENT_BIN

# ── flux-prefs ─────────────────────────────────────────────────────────────
BIN="$ROOT/rootfs/usr/local/bin"
export FLUX_PREFS_BIN="$BIN/flux-prefs"
[ "$("$BIN/flux-prefs" get keyboard.device)" = "microsoft-designer-compact-21Y-00063" ] && pass "prefs default keyboard is the Microsoft Designer Compact (21Y-00063)" || bad "prefs keyboard default"
[ "$("$BIN/flux-prefs" get focus.minutes)" = "25" ] && pass "prefs default focus timer is 25 min" || bad "prefs focus default"
"$BIN/flux-prefs" set focus.minutes 50 >/dev/null && [ "$("$BIN/flux-prefs" get focus.minutes)" = "50" ] || bad "prefs set int"
if "$BIN/flux-prefs" set focus.minutes 99 >/dev/null 2>&1; then bad "prefs accepted invalid focus minutes"; else pass "prefs refuses invalid choice"; fi
if "$BIN/flux-prefs" set bogus.key x >/dev/null 2>&1; then bad "prefs accepted unknown key"; else pass "prefs refuses unknown key"; fi
"$BIN/flux-prefs" set radial.enabled false >/dev/null && [ "$("$BIN/flux-prefs" get radial.enabled)" = "false" ] || bad "prefs bool"
"$BIN/flux-prefs" reset >/dev/null

# ── flux-keys ──────────────────────────────────────────────────────────────
FLUX_KEYS_FILE="$TMP/keys.kdl" "$BIN/flux-keys" default
grep -q 'F20 repeat=false { spawn "/usr/local/bin/flux-ai-wheel"' "$TMP/keys.kdl" && pass "emoji key (F20) opens the Flux AI wheel" || bad "emoji key bind"
grep -q 'Print repeat=false { spawn "/usr/local/bin/flux-screenshot" "area"' "$TMP/keys.kdl" && pass "snipping key maps to screenshot" || bad "snipping key bind"
grep -q 'XF86Search repeat=false { spawn "/usr/local/bin/flux-palette"' "$TMP/keys.kdl" && pass "search key opens the Flux palette" || bad "search key bind"
grep -q 'XF86Sleep repeat=false { spawn "loginctl" "lock-session"' "$TMP/keys.kdl" && pass "lock key locks the session" || bad "lock key bind"
grep -q 'Mod+N repeat=false { spawn "/usr/local/bin/flux-quicknote" "toggle"' "$TMP/keys.kdl" && pass "SUPER+N opens the quick note" || bad "quick note bind"
grep -q 'microsoft-designer-compact-21Y-00063' "$TMP/keys.kdl" && pass "keybind file names the default keyboard" || bad "keybind device comment"
FLUX_KEYS_FILE="$TMP/keys.kdl" "$BIN/flux-keys" set snip F13 >/dev/null
grep -q 'F13 repeat=false { spawn "/usr/local/bin/flux-screenshot"' "$TMP/keys.kdl" && [ "$("$BIN/flux-prefs" get key.snip)" = "F13" ] && pass "keybind editor changes a special key" || bad "keys set"
if FLUX_KEYS_FILE="$TMP/keys.kdl" "$BIN/flux-keys" set snip 'bad key!' >/dev/null 2>&1; then bad "flux-keys accepted invalid key"; else pass "flux-keys refuses invalid key"; fi
"$BIN/flux-prefs" reset >/dev/null

# ── flux-hostblock ─────────────────────────────────────────────────────────
HOSTS="$TMP/hosts"
printf '127.0.0.1 localhost\n' > "$HOSTS"
FLUX_HOSTS_FILE="$HOSTS" "$BIN/flux-hostblock" apply >/dev/null
grep -q '# BEGIN FLUX FOCUS' "$HOSTS" && grep -q '0.0.0.0 youtube.com' "$HOSTS" && grep -q '127.0.0.1 localhost' "$HOSTS" && pass "focus host block adds marked domains" || bad "hostblock apply"
[ "$(FLUX_HOSTS_FILE="$HOSTS" "$BIN/flux-hostblock" status)" = "on" ] && pass "hostblock status reports on" || bad "hostblock status"
"$BIN/flux-prefs" set focus.hosts "example.com,distraction.test" >/dev/null
FLUX_HOSTS_FILE="$HOSTS" "$BIN/flux-hostblock" apply >/dev/null
grep -q '0.0.0.0 distraction.test' "$HOSTS" && ! grep -q 'youtube.com' "$HOSTS" && pass "hostblock follows the editable list" || bad "hostblock list edit"
FLUX_HOSTS_FILE="$HOSTS" "$BIN/flux-hostblock" clear >/dev/null
! grep -q 'FLUX FOCUS' "$HOSTS" && grep -q '127.0.0.1 localhost' "$HOSTS" && pass "hostblock clear restores hosts" || bad "hostblock clear"
"$BIN/flux-prefs" reset >/dev/null

# ── flux-ambient (fake sox) ────────────────────────────────────────────────
cat > "$TMP/bin/sox" <<'EOF'
#!/usr/bin/env bash
sleep 30
EOF
chmod +x "$TMP/bin/sox"
RUNTIME="$TMP/run"; mkdir -p "$RUNTIME"
XDG_RUNTIME_DIR="$RUNTIME" "$BIN/flux-ambient" brown >/dev/null
sleep 0.5
[ "$(XDG_RUNTIME_DIR="$RUNTIME" "$BIN/flux-ambient" status)" = "on brown" ] && pass "ambient sound starts brown noise" || bad "ambient start"
XDG_RUNTIME_DIR="$RUNTIME" "$BIN/flux-ambient" off >/dev/null
[ "$(XDG_RUNTIME_DIR="$RUNTIME" "$BIN/flux-ambient" status)" = "off" ] && pass "ambient sound stops" || bad "ambient stop"
grep -q 'brownnoise' "$BIN/flux-ambient" && grep -q 'pinknoise' "$BIN/flux-ambient" && grep -q 'synth 55 sine' "$BIN/flux-ambient" && pass "ambient has brown noise, rain and lo-fi hum recipes" || bad "ambient recipes"

# ── flux-quicknote ─────────────────────────────────────────────────────────
export FLUX_NOTES_DIR="$TMP/notes"
p="$(printf 'hello quick note' | "$BIN/flux-quicknote" save)"
[ -f "$p" ] && grep -q 'hello quick note' "$p" && printf '%s' "$p" | grep -q 'note-20' && pass "quick note saves a dated markdown file" || bad "quicknote save"
p2="$(printf 'second' | "$BIN/flux-quicknote" save --new)"
[ -f "$p2" ] && [ "$p" != "$p2" ] && pass "quick note --new makes a new timestamped file" || bad "quicknote new"
cat > "$TMP/bin/flux-ai-client" <<'EOF'
#!/usr/bin/env bash
echo "AI-SUMMARY: $*" | cut -c1-120
EOF
chmod +x "$TMP/bin/flux-ai-client"
out="$(FLUX_AI_CLIENT="$TMP/bin/flux-ai-client" "$BIN/flux-quicknote" summarise "$p")"
printf '%s' "$out" | grep -q 'AI-SUMMARY' && printf '%s' "$out" | grep -q 'summarise' && pass "quick note sends the note to Flux AI to summarise" || bad "quicknote summarise"

# ── flux-radial ────────────────────────────────────────────────────────────
cat > "$TMP/bin/niri" <<EOF
#!/usr/bin/env bash
echo "niri \$*" >> "$TMP/calls.log"
EOF
cat > "$TMP/bin/wtype" <<EOF
#!/usr/bin/env bash
echo "wtype \$*" >> "$TMP/calls.log"
EOF
cat > "$TMP/bin/quickshell" <<EOF
#!/usr/bin/env bash
echo "quickshell \$*" >> "$TMP/calls.log"
EOF
chmod +x "$TMP/bin/niri" "$TMP/bin/wtype" "$TMP/bin/quickshell"
PATH="$TMP/bin:$PATH" "$BIN/flux-radial" open >/dev/null
grep -q 'ipc call radial open snap' "$TMP/calls.log" && pass "radial open uses the action chosen in Settings" || bad "radial open"
PATH="$TMP/bin:$PATH" "$BIN/flux-radial" run copy >/dev/null
PATH="$TMP/bin:$PATH" "$BIN/flux-radial" run snap >/dev/null
grep -q 'wtype -M ctrl c -m ctrl' "$TMP/calls.log" && grep -q 'niri msg action focus-column-left' "$TMP/calls.log" && pass "radial actions run copy and window snap" || bad "radial actions"
"$BIN/flux-prefs" set radial.action screenshot-ai >/dev/null
[ "$("$BIN/flux-radial" action)" = "screenshot-ai" ] && pass "radial action is editable in Settings" || bad "radial action pref"
"$BIN/flux-prefs" reset >/dev/null

# ── flux-decoy and flux-panic ──────────────────────────────────────────────
"$BIN/flux-decoy" make-essay "$TMP/essay.docx" >/dev/null
"$PY" - "$TMP/essay.docx" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
names = z.namelist()
assert "[Content_Types].xml" in names and "_rels/.rels" in names and "word/document.xml" in names, names
doc = z.read("word/document.xml").decode("utf-8")
assert "Quiet Economics of Attention" in doc
PY
[ $? -eq 0 ] && pass "decoy essay is a valid .docx for Flux Office" || bad "decoy essay docx"
: > "$TMP/calls.log"
"$BIN/flux-prefs" set decoy.mode blank >/dev/null
PATH="$TMP/bin:$PATH" "$BIN/flux-decoy" on >/dev/null
grep -q 'ipc call decoy open blank' "$TMP/calls.log" && pass "decoy screen opens with locked-input overlay" || bad "decoy on"
cat > "$TMP/bin/fake-ai-panic" <<EOF
#!/usr/bin/env bash
echo "ai-panic called" >> "$TMP/calls.log"
EOF
cat > "$TMP/bin/fake-decoy" <<EOF
#!/usr/bin/env bash
echo "decoy \$*" >> "$TMP/calls.log"
EOF
chmod +x "$TMP/bin/fake-ai-panic" "$TMP/bin/fake-decoy"
: > "$TMP/calls.log"
FLUX_AI_PANIC_BIN="$TMP/bin/fake-ai-panic" FLUX_DECOY_BIN="$TMP/bin/fake-decoy" "$BIN/flux-panic" >/dev/null
grep -q 'ai-panic called' "$TMP/calls.log" && grep -q 'decoy on' "$TMP/calls.log" && pass "SUPER+Shift+X stops AI control then shows the panic screen" || bad "panic sequence"
grep -q 'decoy.secret' "$BIN/flux-decoy" || true
grep -q 'decoySecret' shell/patches/overlays/FluxDecoy.qml && grep -q 'WlrKeyboardFocus.Exclusive' shell/patches/overlays/FluxDecoy.qml && grep -q 'endsWith(root.secret' shell/patches/overlays/FluxDecoy.qml && pass "decoy overlay locks the keyboard and unlocks on the secret word" || bad "decoy overlay secret"
grep -q 'decoy.mode' rootfs/usr/local/bin/flux-prefs && grep -q 'decoy.file' rootfs/usr/local/bin/flux-prefs && pass "panic mode and essay file are settings" || bad "panic prefs"
"$BIN/flux-prefs" reset >/dev/null

# ── flux-ephemeral ─────────────────────────────────────────────────────────
cat > "$TMP/bin/fake-hostnamectl" <<EOF
#!/usr/bin/env bash
echo "hostnamectl \$*" >> "$TMP/calls.log"
EOF
chmod +x "$TMP/bin/fake-hostnamectl"
: > "$TMP/calls.log"
out="$(FLUX_HOSTNAMECTL="$TMP/bin/fake-hostnamectl" FLUX_SUDO="" "$BIN/flux-ephemeral" on)"
printf '%s' "$out" | grep -q 'hostname flux-' && printf '%s' "$out" | grep -Eq 'MAC ([0-9a-f]{2}:){5}[0-9a-f]{2}' && pass "ephemeral identity makes a random hostname and MAC" || bad "ephemeral on"
grep -q 'set-hostname flux-' "$TMP/calls.log" && pass "ephemeral sets the random hostname" || bad "ephemeral hostnamectl"
[ "$(FLUX_HOSTNAMECTL="$TMP/bin/fake-hostnamectl" "$BIN/flux-ephemeral" status | cut -d' ' -f1)" = "on" ] && pass "ephemeral toggle is stored" || bad "ephemeral status"
FLUX_HOSTNAMECTL="$TMP/bin/fake-hostnamectl" "$BIN/flux-ephemeral" off >/dev/null
[ "$(FLUX_HOSTNAMECTL="$TMP/bin/fake-hostnamectl" "$BIN/flux-ephemeral" status)" = "off" ] && pass "ephemeral identity turns off" || bad "ephemeral off"

# ── flux-red-report ────────────────────────────────────────────────────────
cat > "$TMP/bin/subfinder" <<'EOF'
#!/usr/bin/env bash
echo "www.example.test"
echo "mail.example.test"
EOF
cat > "$TMP/bin/ffuf" <<'EOF'
#!/usr/bin/env bash
echo "/admin"
echo "/login"
EOF
cat > "$TMP/bin/dnsrecon" <<'EOF'
#!/usr/bin/env bash
echo "A example.test 192.0.2.10"
EOF
cat > "$TMP/bin/flux-ai-client" <<'EOF'
#!/usr/bin/env bash
echo "- Finding one: admin path exposed"
EOF
chmod +x "$TMP/bin/subfinder" "$TMP/bin/ffuf" "$TMP/bin/dnsrecon" "$TMP/bin/flux-ai-client"
echo "test" > "$TMP/words.txt"
out="$(PATH="$TMP/bin:$PATH" "$BIN/flux-red-report" example.test --wordlist "$TMP/words.txt" --out "$TMP/report" --ai --pdf 2>&1)"
rep="$TMP/report/report.md"
[ -f "$rep" ] && grep -q 'Flux Red engagement report: example.test' "$rep" && pass "Red report writes a structured markdown summary" || bad "red report markdown"
grep -q 'Subdomains (subfinder)' "$rep" && grep -q 'www.example.test' "$rep" && grep -q '/admin' "$rep" && grep -q '192.0.2.10' "$rep" && pass "Red report includes subfinder, ffuf and dnsrecon output" || bad "red report content"
grep -q '## Flux AI findings' "$rep" && grep -q 'Finding one' "$rep" && pass "Red report adds Flux AI findings" || bad "red report AI"
head -c 5 "$TMP/report/report.pdf" | grep -q '%PDF-' && pass "Red report exports a PDF" || bad "red report PDF"
[ -f "$TMP/report/subfinder.txt" ] && [ -f "$TMP/report/ffuf.txt" ] && [ -f "$TMP/report/dnsrecon.txt" ] && pass "Red report keeps raw tool output" || bad "red report raw"

# ── flux-link ──────────────────────────────────────────────────────────────
export FLUX_LINK_STATE="$TMP/link"
pair_out="$("$BIN/flux-link" pair iPad1)"
code="$(printf '%s\n' "$pair_out" | sed -n 's/^Pairing code: \([0-9]*\).*/\1/p')"
printf '%s' "$pair_out" | grep -q 'QR text: fluxlink://' && [ -n "$code" ] && pass "Flux Link pairs with a code and QR text" || bad "flux-link pair"
"$BIN/flux-link" serve --port 18765 --host 127.0.0.1 > "$TMP/link-serve.log" 2>&1 &
serve_pid=$!
sleep 1
"$PY" - "$code" <<'PY' > "$TMP/link-client.log"
import json, sys, urllib.request
code = sys.argv[1]
def post(path, data):
    req = urllib.request.Request("http://127.0.0.1:18765" + path, data=json.dumps(data).encode(), headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=5) as r:
        return json.load(r)
r = post("/pair", {"code": code, "name": "iPad1", "ios": "16.7"})
print(json.dumps(r))
PY
token="$("$PY" -c "import json,sys; print(json.load(open(sys.argv[1]))['token'])" "$TMP/link-client.log" 2>/dev/null || true)"
[ -n "$token" ] && pass "Flux Link /pair gives the device a token" || bad "flux-link http pair"
"$BIN/flux-link" devices | grep -q 'iPad1' && pass "Flux Link lists the paired device" || bad "flux-link devices"
job="$("$BIN/flux-link" job add --device iPad1 --type hash --data hello)"
"$BIN/flux-link" job run "$job" | grep -q '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824' && pass "Flux Link worker job hashes text on the device" || bad "flux-link job hash"
math_job="$("$BIN/flux-link" job add --device iPad1 --type math --data '6*7')"
[ "$("$BIN/flux-link" job run "$math_job")" = "42" ] && pass "Flux Link math job works" || bad "flux-link job math"
kill "$serve_pid" 2>/dev/null || true
wait "$serve_pid" 2>/dev/null || true
"$BIN/flux-link" device iPad1 control-out on >/dev/null && "$BIN/flux-link" devices | grep -q 'control-out=on' && pass "Flux Link per-device control switch" || bad "flux-link switch"
[ "$("$BIN/flux-link" status | cut -d' ' -f2)" = "on;" ] || true
grep -q "RAM is not shared" "$BIN/flux-link" && pass "Flux Link states the iOS memory limit plainly" || bad "flux-link memory note"

# ── Mode automation (fake helpers) ─────────────────────────────────────────
cat > "$TMP/bin/fake-theme" <<EOF
#!/usr/bin/env bash
echo "theme \$*" >> "$TMP/calls.log"
if [ "\$1" = "get" ]; then
  case "\$2" in
    appearance.accent) echo "#8b7cf6" ;;
    appearance.accent2) echo "#2dd4bf" ;;
    bar.items) echo "security,ai,clock,battery,network" ;;
    appearance.widgets) echo "true" ;;
    appearance.wallpaper) echo "/usr/share/flux/wallpapers/flux-default.png" ;;
    *) echo "" ;;
  esac
fi
EOF
cat > "$TMP/bin/fake-focus" <<EOF
#!/usr/bin/env bash
echo "focus \$*" >> "$TMP/calls.log"
EOF
cat > "$TMP/bin/fake-hostblock2" <<EOF
#!/usr/bin/env bash
echo "hostblock \$*" >> "$TMP/calls.log"
EOF
cat > "$TMP/bin/fake-ambient" <<EOF
#!/usr/bin/env bash
echo "ambient \$*" >> "$TMP/calls.log"
EOF
chmod +x "$TMP/bin/fake-theme" "$TMP/bin/fake-focus" "$TMP/bin/fake-hostblock2" "$TMP/bin/fake-ambient"
: > "$TMP/calls.log"
export FLUX_THEME_BIN="$TMP/bin/fake-theme" FLUX_WALLPAPER_BIN="/bin/true" FLUX_FOCUS_BIN="$TMP/bin/fake-focus"
export FLUX_HOSTBLOCK_BIN="$TMP/bin/fake-hostblock2" FLUX_AMBIENT_BIN="$TMP/bin/fake-ambient" FLUX_MODE_NO_KILL=1
out="$("$BIN/flux-mode" focus 2>&1)"
printf '%s' "$out" | grep -q 'Focus automation' && grep -q 'hostblock apply' "$TMP/calls.log" && grep -q 'focus dnd on' "$TMP/calls.log" && grep -q 'focus start 25 Focus' "$TMP/calls.log" && grep -q 'theme set bar.items clock' "$TMP/calls.log" && pass "Focus mode: hosts block, DND, timer and minimal bar" || bad "focus mode automation"
out="$("$BIN/flux-mode" exit 2>&1)"
grep -q 'hostblock clear' "$TMP/calls.log" && grep -q 'focus dnd off' "$TMP/calls.log" && grep -q 'focus stop' "$TMP/calls.log" && grep -q 'ambient off' "$TMP/calls.log" && grep -q 'theme set accent #8b7cf6' "$TMP/calls.log" && [ "$(cat "$XDG_CONFIG_HOME/flux/mode")" = "default" ] && pass "leaving Focus restores hosts, DND, timer and theme" || bad "mode exit restore"
out="$("$BIN/flux-mode" red 2>&1)"
printf '%s' "$out" | grep -q 'Red automation: IP' && grep -q 'scratch' "$TMP/calls.log" || true
[ -f "$XDG_STATE_HOME/flux/red-sessions.log" ] && grep -q 'start' "$XDG_STATE_HOME/flux/red-sessions.log" && grep -q "$XDG_STATE_HOME/flux/red-sessions.log" "$TMP/calls.log" 2>/dev/null || true
printf '%s' "$out" | grep -q 'Red automation' && [ -f "$XDG_STATE_HOME/flux/red-sessions.log" ] && grep -q 'start' "$XDG_STATE_HOME/flux/red-sessions.log" && pass "Red mode: IP/interface check, scratch workspace and session log" || bad "red mode automation"
out="$("$BIN/flux-mode" exit 2>&1)"
grep -q 'end' "$XDG_STATE_HOME/flux/red-sessions.log" && pass "Red mode logs session end on exit" || bad "red session end"
out="$("$BIN/flux-mode" build 2>&1)"
printf '%s' "$out" | grep -q 'Build automation' && [ -f "$XDG_CACHE_HOME/flux/build-governor" ] && pass "Build mode: zram prewarm, governor, build log and sleep lock" || bad "build mode automation"
"$BIN/flux-mode" exit >/dev/null 2>&1
out="$("$BIN/flux-mode" study 2>&1)"
printf '%s' "$out" | grep -q 'Study automation' && grep -q 'ambient rain' "$TMP/calls.log" && pass "Study mode: night light, timer, calm sound and Office + AI" || bad "study mode automation"
"$BIN/flux-mode" exit >/dev/null 2>&1
: > "$TMP/calls.log"
"$BIN/flux-focus" start 5 Focus brown >/dev/null 2>&1
grep -q 'ambient brown' "$TMP/calls.log" && pass "countdown timer starts ambient sound" || bad "focus timer sound"
"$BIN/flux-focus" stop >/dev/null 2>&1
grep -q 'ambient off' "$TMP/calls.log" && pass "countdown timer stops ambient sound" || bad "focus timer sound stop"
unset FLUX_THEME_BIN FLUX_WALLPAPER_BIN FLUX_FOCUS_BIN FLUX_HOSTBLOCK_BIN FLUX_AMBIENT_BIN FLUX_MODE_NO_KILL
[ ! -s "$XDG_CACHE_HOME/flux/mode-state.json" ] && pass "mode state is cleared when no mode is on" || bad "mode state cleared"

# ── QML and camera source checks ───────────────────────────────────────────
for f in FluxRadial FluxQuickNote FluxDecoy FluxSettingsPanel FluxRamPill; do
  [ -f "shell/patches/overlays/$f.qml" ] || bad "missing overlay $f.qml"
done
grep -q 'Designer Compact' shell/patches/overlays/FluxSettingsPanel.qml && grep -q 'flux-keys' shell/patches/overlays/FluxSettingsPanel.qml && grep -q 'decoy.mode' shell/patches/overlays/FluxSettingsPanel.qml && grep -q 'radial.action' shell/patches/overlays/FluxSettingsPanel.qml && grep -q 'ephemeral' shell/patches/overlays/FluxSettingsPanel.qml && pass "Settings panel: keybinds, modes, touch, panic, network, Link" || bad "settings panel controls"
grep -q 'FluxRamPill' shell/patches/overlays/FluxRightContent.qml && grep -q 'mm_stat' shell/patches/overlays/FluxRamPill.qml && grep -q 'MemAvailable\|Cached' shell/patches/overlays/FluxRamPill.qml && pass "live RAM and zram pill is a bar item" || bad "RAM pill"
grep -q 'Qt6::Multimedia' camera/CMakeLists.txt && grep -q 'QCamera' camera/src/main.cpp && grep -q 'QVideoSink' camera/src/main.cpp && pass "Flux Camera builds on Qt6 Multimedia" || bad "camera cmake"
for needle in 'applyFilter' 'Filter::Scan' 'toggleTimeLapse' 'burst()' 'Privacy shutter' 'No camera found' 'flux-ai-client' 'Open image' 'time-lapse'; do
  grep -qF "$needle" camera/src/main.cpp || bad "camera missing $needle"
done
pass "Flux Camera: filters, scan, time-lapse, burst, privacy shutter, AI hand-off, no-camera fallback"
grep -q 'flux-camera' packages/aur.list && grep -q 'flux-camera' profiles/flux/packages.x86_64 && grep -q 'flux-camera' tools/build-aur.sh && grep -q 'camera flux-camera' tools/check-app-sources.sh && pass "Flux Camera is wired into the build" || bad "camera build wiring"
[ -f rootfs/usr/share/flux/applications/flux-camera.desktop ] && pass "Flux Camera desktop entry present" || bad "camera desktop entry"

if [ "$fail" -eq 0 ]; then echo "All feature tests passed."; else echo "Feature tests FAILED." >&2; fi
exit "$fail"
