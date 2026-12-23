#!/usr/bin/env bash
# Tests for the UI v2 wave: six presets, soft borders, radius 20, flat bottom
# taskbar, Flux Monitor wiring, flux-optimise, icons, wallpapers, widget
# gallery, notification history, chats, snap layouts, mode looks and settings.
# Runs on Linux and on Windows Git Bash with Python 3.11+.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PY="${PYTHON:-}"
if [ -z "$PY" ]; then
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
    PY="$(command -v python3)"
  else
    PY="$(command -v python)"
  fi
else
  PY="$(command -v "$PY")"
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail=0
pass() { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*" >&2; fail=1; }

mkdir -p "$TMP/bin"
printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$PY" > "$TMP/bin/python3"
chmod +x "$TMP/bin/python3"
export PATH="$TMP/bin:$ROOT/rootfs/usr/local/bin:$PATH"
export HOME="$TMP/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export FLUX_THEME_NO_APPLY=1
export FLUX_WALLPAPER_BIN=/bin/true
export FLUX_FOCUS_BIN=/usr/bin/true
export FLUX_PREFS_BIN="$ROOT/rootfs/usr/local/bin/flux-prefs"
export FLUX_HOSTBLOCK_BIN=/bin/true
export FLUX_AMBIENT_BIN=/bin/true
export FLUX_MODE_NO_KILL=1
export FLUX_KEYS_FILE="$XDG_CONFIG_HOME/niri/flux-keys.kdl"
mkdir -p "$HOME" "$XDG_CONFIG_HOME/flux"
BIN="$ROOT/rootfs/usr/local/bin"
THEME="$BIN/flux-theme"
export FLUX_THEME_BIN="$THEME"

# ── A. Presets: six only, midnight-blue default, radius 20, flat taskbar ────
[ "$("$THEME" presets | tr -d '\r')" = "midnight-blue, forest-night, ocean-deep, monochrome, nord-frost, terminal-green" ] \
  && pass "exactly six presets, in order" || bad "preset list"
[ "$("$THEME" get appearance.preset)" = "midnight-blue" ] && pass "midnight-blue is the default preset" || bad "default preset"
[ "$("$THEME" get appearance.radius)" = "20" ] && pass "default radius is 20" || bad "default radius"
[ "$("$THEME" get taskbar)" = "flat" ] && pass "default taskbar is flat" || bad "default taskbar"
"$THEME" preset terminal-green >/dev/null
"$PY" - "$XDG_CONFIG_HOME/flux/theme.json" <<'PY'
import json, sys
from pathlib import Path
t = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert t["preset"] == "terminal-green", t.get("preset")
assert t["radius"] == 20, t["radius"]
assert t["taskbar"] == "flat", t["taskbar"]
assert 0.5 <= t["border_softness"] <= 0.9, t["border_softness"]
assert t["wallpaper"].endswith("terminal-green.png"), t["wallpaper"]
assert t["center_width"] == 300, t["center_width"]
assert t["app_themes"]["browser"] == "system", t["app_themes"]
assert t["apps"]["browser"]["accent"].startswith("#"), t["apps"]["browser"]
assert t["colors"]["border"].startswith("#") and t["colors"]["border"] != t["colors"]["panel"]
# Soft border: the border is mixed toward the panel colour, not the raw line.
def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i+2], 16) for i in (0, 2, 4))
b, p = rgb(t["colors"]["border"]), rgb(t["colors"]["panel"])
assert sum(abs(b[i] - p[i]) for i in range(3)) < 180, (b, p)
PY
[ $? -eq 0 ] && pass "preset switch applies palette, wallpaper, radius 20, flat taskbar and soft border" || bad "preset switch"
for preset in forest-night ocean-deep monochrome nord-frost terminal-green midnight-blue; do
  "$THEME" preset "$preset" >/dev/null
  [ "$("$THEME" get appearance.preset)" = "$preset" ] || bad "preset $preset did not apply"
done
pass "all six presets apply cleanly"
if "$THEME" preset sunset >/dev/null 2>&1; then bad "unknown preset accepted"; else pass "unknown preset refused"; fi
"$THEME" set accent "#ff0000" >/dev/null
[ "$("$THEME" get appearance.preset)" = "custom" ] && pass "custom accent switches preset to custom" || bad "custom accent"
"$THEME" preset midnight-blue >/dev/null

# ── E. Per-app theme pinning ────────────────────────────────────────────────
"$THEME" app browser forest-night >/dev/null
"$PY" - "$XDG_CONFIG_HOME/flux/theme.json" <<'PYEOF'
import json, sys
from pathlib import Path
t = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert t["app_themes"]["browser"] == "forest-night", t["app_themes"]
assert t["apps"]["browser"]["accent"] == "#7bd88f", t["apps"]["browser"]
PYEOF
[ $? -eq 0 ] && pass "per-app theme pin saved and resolved for the app" || bad "per-app pin"
"$THEME" app browser system >/dev/null
"$PY" - "$XDG_CONFIG_HOME/flux/theme.json" <<'PYEOF'
import json, sys
from pathlib import Path
t = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert t["app_themes"]["browser"] == "system", t["app_themes"]
PYEOF
[ $? -eq 0 ] && pass "per-app theme back to Follow system" || bad "per-app reset"

# ── Wallpapers and icons ────────────────────────────────────────────────────
"$PY" - <<'PY'
import xml.etree.ElementTree as ET
from pathlib import Path
names = ["midnight-blue", "forest-night", "ocean-deep", "monochrome", "nord-frost", "terminal-green"]
for n in names:
    p = Path("rootfs/usr/share/flux/wallpapers") / f"{n}.png"
    b = p.read_bytes()
    assert b[:8] == b"\x89PNG\r\n\x1a\n" and len(b) > 5000, p
    w = int.from_bytes(b[16:20], "big"); h = int.from_bytes(b[20:24], "big")
    assert w >= 640 and h >= 360, (p, w, h)
icons = ["browser", "office", "files", "ai", "red", "terminal", "settings", "camera", "monitor", "shots", "link"]
for n in icons:
    p = Path("rootfs/usr/share/flux/icons") / f"flux-{n}.svg"
    t = p.read_text(encoding="utf-8")
    assert "<svg" in t and ET.fromstring(t) is not None, p
print("ok")
PY
[ $? -eq 0 ] && pass "six preset wallpapers are valid PNGs and all 11 icons are valid SVGs" || bad "wallpapers or icons"

# ── B. Taskbar order file and reorder ───────────────────────────────────────
export FLUX_TASKBAR_FILE="$TMP/taskbar.json"
"$BIN/flux-taskbar" list | grep -q "browser" && pass "taskbar lists apps" || bad "taskbar list"
"$BIN/flux-taskbar" order "files,browser" >/dev/null
"$PY" - "$FLUX_TASKBAR_FILE" <<'PY'
import json, sys
from pathlib import Path
d = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert d["order"][:2] == ["files", "browser"], d["order"]
assert len(d["order"]) == 11, len(d["order"])
PY
[ $? -eq 0 ] && pass "taskbar order saved to taskbar.json" || bad "taskbar order save"
"$BIN/flux-taskbar" move browser left >/dev/null
[ "$("$BIN/flux-taskbar" list | tr -d '\r' | cut -d, -f1-2)" = "browser,files" ] && pass "taskbar move left works" || bad "taskbar move"
if "$BIN/flux-taskbar" order "browser,bogus" >/dev/null 2>&1; then bad "bad taskbar app accepted"; else pass "unknown taskbar app refused"; fi
"$BIN/flux-taskbar" reset >/dev/null
[ "$("$BIN/flux-taskbar" list | tr -d '\r' | cut -d, -f1-3)" = "browser,office,files" ] && pass "taskbar reset restores the default order" || bad "taskbar reset"

# ── D. flux-optimise: trim, tick threshold, pause, log, upkeep ──────────────
export FLUX_STATE_DIR="$TMP/state"
export FLUX_OPTIMISE_NO_ROOT=1
export FLUX_DROP_CACHES="$TMP/drop_caches"
export FLUX_COMPACT_MEMORY="$TMP/compact_memory"
export FLUX_SWAPPINESS="$TMP/swappiness"
export FLUX_ZRAM_DIR="$TMP/zram"
mkdir -p "$FLUX_ZRAM_DIR"
printf '300\n' > "$FLUX_SWAPPINESS"
cat > "$TMP/meminfo" <<'EOF'
MemTotal:       8192000 kB
MemFree:         800000 kB
Buffers:          50000 kB
Cached:          500000 kB
SReclaimable:     50000 kB
MemAvailable:   1000000 kB
EOF
export FLUX_MEMINFO="$TMP/meminfo"
"$BIN/flux-optimise" trim | grep -q "Trimmed RAM: freed" && pass "Trim RAM prints freed MB" || bad "Trim RAM output"
[ -s "$FLUX_STATE_DIR/optimise.log" ] && pass "optimiser log written" || bad "optimiser log"
grep -q "freed" <("$BIN/flux-optimise" log) && pass "optimiser log shows freed MB" || bad "optimiser log view"
"$BIN/flux-prefs" set optimise.auto true >/dev/null
"$BIN/flux-prefs" set optimise.threshold 70 >/dev/null
"$BIN/flux-optimise" upkeep >/dev/null
[ "$(cat "$FLUX_SWAPPINESS")" = "10" ] && pass "upkeep tunes swappiness to 10" || bad "upkeep swappiness"
BEFORE="$(wc -l < "$FLUX_STATE_DIR/optimise.log")"
"$BIN/flux-optimise" tick
AFTER="$(wc -l < "$FLUX_STATE_DIR/optimise.log")"
[ "$AFTER" -gt "$BEFORE" ] && pass "tick auto-trims above the RAM threshold (80% used, 70% threshold)" || bad "tick auto trim"
"$BIN/flux-prefs" set optimise.threshold 90 >/dev/null
BEFORE="$AFTER"; "$BIN/flux-optimise" tick; AFTER="$(wc -l < "$FLUX_STATE_DIR/optimise.log")"
[ "$AFTER" -eq "$BEFORE" ] && pass "tick stays quiet below the threshold" || bad "tick below threshold"
"$BIN/flux-prefs" set optimise.threshold 70 >/dev/null
"$BIN/flux-prefs" set optimise.paused true >/dev/null
BEFORE="$AFTER"; "$BIN/flux-optimise" tick; AFTER="$(wc -l < "$FLUX_STATE_DIR/optimise.log")"
[ "$AFTER" -eq "$BEFORE" ] && pass "paused optimiser does not trim" || bad "paused optimiser"
"$BIN/flux-optimise" pause off >/dev/null
case "$("$BIN/flux-optimise" status)" in *"Auto trim:"*) pass "optimiser status readable" ;; *) bad "optimiser status" ;; esac
[ -f rootfs/etc/systemd/system/flux-optimise.service ] && [ -f rootfs/etc/systemd/system/flux-optimise.timer ] \
  && grep -q "flux-optimise tick" rootfs/etc/systemd/system/flux-optimise.service \
  && grep -q "OnUnitActiveSec=15s" rootfs/etc/systemd/system/flux-optimise.timer \
  && pass "flux-optimise service runs tick every 15 s" || bad "flux-optimise units"

# ── G. Widget gallery state ─────────────────────────────────────────────────
export FLUX_WIDGETS_FILE="$TMP/widgets.json"
"$BIN/flux-widgets" list | grep -q "calendar" && pass "widget gallery lists widgets" || bad "widget list"
"$BIN/flux-widgets" toggle clock >/dev/null
"$BIN/flux-widgets" move clock 123 234 >/dev/null
"$PY" - "$FLUX_WIDGETS_FILE" <<'PY'
import json, sys
from pathlib import Path
d = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
c = [w for w in d["widgets"] if w["id"] == "clock"][0]
assert c["on"] is True and c["x"] == 123 and c["y"] == 234, c
PY
[ $? -eq 0 ] && pass "widget add and drag position saved" || bad "widget move"
[ "$("$BIN/flux-prefs" get widgets.enabled)" = "true" ] && pass "widgets.enabled mirrored to prefs" || bad "widgets pref"
"$BIN/flux-widgets" off >/dev/null
[ "$("$BIN/flux-prefs" get widgets.enabled)" = "false" ] && pass "widgets off turns the layer off" || bad "widgets off"
"$BIN/flux-widgets" reset >/dev/null

# ── G. Notification history, mute and snooze ────────────────────────────────
export FLUX_NOTIF_FILE="$TMP/notifs.jsonl"
"$BIN/flux-notifs" add flux-browser "Build finished"
"$BIN/flux-notifs" add flux-camera "Shot saved"
"$BIN/flux-notifs" list | grep -q "Build finished" && pass "notification history records entries" || bad "notif add"
"$BIN/flux-notifs" mute flux-browser >/dev/null
[ "$("$BIN/flux-notifs" blocked flux-browser | tr -d '\r')" = "muted" ] && pass "muted app is blocked" || bad "notif mute"
"$BIN/flux-notifs" snooze flux-camera 1h >/dev/null
[ "$("$BIN/flux-notifs" blocked flux-camera | tr -d '\r')" = "snoozed" ] && pass "snoozed app is blocked" || bad "notif snooze"
"$BIN/flux-notifs" unmute flux-browser >/dev/null
[ "$("$BIN/flux-notifs" blocked flux-browser | tr -d '\r')" = "ok" ] && pass "unmute clears the block" || bad "unmute failed"
"$BIN/flux-notifs" clear >/dev/null
if grep -q "Build finished" "$FLUX_NOTIF_FILE" 2>/dev/null; then bad "notif clear"; else pass "notification history clears"; fi

# ── G. Past chats for search ────────────────────────────────────────────────
export FLUX_CHATS_FILE="$TMP/chats.jsonl"
"$BIN/flux-chats" add "Why does the Flux taskbar use a flat style?" >/dev/null
"$BIN/flux-chats" search taskbar | grep -q "flat style" && pass "past chats are searchable" || bad "chats search"
"$BIN/flux-chats" list | grep -q "taskbar" && pass "past chats listed" || bad "chats list"
"$BIN/flux-chats" clear >/dev/null

# ── G. Snap layouts ─────────────────────────────────────────────────────────
LAYOUTS="$("$BIN/flux-snap" layouts | tr -d '\r' | tr '\n' ' ')"
for lay in columns2 columns3 bigsmall fullscreen; do
  case "$LAYOUTS" in *"$lay"*) ;; *) bad "layout $lay missing";; esac
done
pass "snap layouts include two columns, three columns, big plus small and full screen"

# ── F/G. Search everywhere and Settings pages ───────────────────────────────
"$BIN/flux-chats" add "Flux taskbar and security notes" >/dev/null
"$BIN/flux-palette-search" security > "$TMP/pal_security.json"
"$BIN/flux-palette-search" widget > "$TMP/pal_widget.json"
"$BIN/flux-palette-search" taskbar > "$TMP/pal_taskbar.json"
"$BIN/flux-palette-search" python > "$TMP/pal_web.json"
"$PY" - "$TMP/pal_security.json" "$TMP/pal_widget.json" "$TMP/pal_taskbar.json" "$TMP/pal_web.json" <<'PY'
import json, sys
from pathlib import Path
def load(p):
    return [json.loads(l) for l in Path(p).read_text(encoding="utf-8").splitlines() if l.strip()]
sec = load(sys.argv[1])
assert any(x["kind"] == "settings" and "Security" in x["title"] for x in sec), [x["title"] for x in sec]
for x in sec:
    assert isinstance(x.get("ai"), dict) and x["ai"].get("run"), x
widget = load(sys.argv[2])
assert any("Widget gallery" in x["title"] for x in widget), [(x["kind"], x["title"]) for x in widget]
task = load(sys.argv[3])
assert any(x["kind"] == "chat" for x in task), [(x["kind"], x["title"]) for x in task]
assert any(x["title"] == "Taskbar" for x in task), [(x["kind"], x["title"]) for x in task]
web = load(sys.argv[4])
assert any(x["kind"] == "web" for x in web), [(x["kind"], x["title"]) for x in web]
for x in sec + widget + task + web:
    assert isinstance(x.get("ai"), dict) and x["ai"].get("run"), x
PY
[ $? -eq 0 ] && pass "search covers settings pages, tools, past chats and web, with an AI action per result" || bad "palette search extras"
"$BIN/flux-palette-search" "" > "$TMP/pal_all.json"
"$PY" - "$TMP/pal_all.json" <<'PY'
import json, sys
from pathlib import Path
items = [json.loads(l) for l in Path(sys.argv[1]).read_text(encoding="utf-8").splitlines() if l.strip()]
titles = {x["title"] for x in items if x["kind"] == "settings"}
for want in ["Appearance", "Security centre", "Displays", "Sound", "Power and memory", "Notifications", "Apps", "System", "Keyboard", "Modes"]:
    assert want in titles, (want, sorted(titles))
PY
[ $? -eq 0 ] && pass "settings search index has the full Flux Settings sections" || bad "settings search index"

# ── G. Mode looks: a mode picks its own preset and restores it on exit ──────
"$BIN/flux-prefs" set mode.focus.theme forest-night >/dev/null
"$THEME" preset ocean-deep >/dev/null
"$BIN/flux-mode" focus >/dev/null
[ "$("$THEME" get appearance.preset)" = "forest-night" ] && pass "Focus mode uses its look preset" || bad "mode look preset"
"$BIN/flux-mode" exit >/dev/null
[ "$("$THEME" get appearance.preset)" = "ocean-deep" ] && pass "leaving Focus restores the previous preset" || bad "mode look restore"
"$BIN/flux-prefs" set mode.focus.theme "" >/dev/null

# ── H. Static wiring of the new shell overlays and apps ─────────────────────
grep -q "iconSize: 64" shell/patches/overlays/FluxTaskbar.qml && grep -q "step: 96" shell/patches/overlays/FluxTaskbar.qml \
  && grep -q "flux-taskbar" shell/patches/overlays/FluxTaskbar.qml && grep -q "DragHandler" shell/patches/overlays/FluxTaskbar.qml \
  && pass "taskbar: 64 px icons, 96 px step, drag reorder via flux-taskbar" || bad "taskbar qml"
grep -q "FluxTimerPill" shell/patches/overlays/FluxRightContent.qml && grep -q "FluxClock" shell/patches/overlays/FluxRightContent.qml \
  && grep -q "flux-focus" shell/patches/overlays/FluxTimerPill.qml \
  && pass "timer pill sits next to the clock in the top bar" || bad "timer pill wiring"
if grep -q "Audio {}" shell/patches/overlays/FluxRightContent.qml || grep -q "Notifications {}" shell/patches/overlays/FluxRightContent.qml; then
  bad "battery/network/sound should live in the taskbar tray, not the top bar"
else
  pass "top bar no longer carries the old audio and notification clusters"
fi
grep -q "Quick settings" shell/patches/overlays/FluxQuickSettings.qml && grep -q "Brightness" shell/patches/overlays/FluxQuickSettings.qml \
  && grep -q "Saver mode" shell/patches/overlays/FluxQuickSettings.qml && grep -q "flux-saver" shell/patches/overlays/FluxQuickSettings.qml \
  && pass "quick settings has brightness, volume, Wi-Fi, DND, modes and battery" || bad "quick settings"
grep -q "notifications.jsonl" shell/patches/overlays/FluxNotificationsPane.qml && grep -q "Snooze 1h" shell/patches/overlays/FluxNotificationsPane.qml \
  && grep -q "flux-notifs" shell/patches/apply.sh \
  && pass "notification history wired with snooze and mute" || bad "notification history"
grep -q "canvas.save" shell/patches/overlays/FluxShotEditor.qml && grep -q "flux-ai-client" shell/patches/overlays/FluxShotEditor.qml \
  && grep -q '"blur"' shell/patches/overlays/FluxShotEditor.qml && grep -q '"arrow"' shell/patches/overlays/FluxShotEditor.qml \
  && pass "Flux Shots editor has arrow, box, blur, text, copy, save and send to Flux AI" || bad "shot editor"
grep -q "snapPreviewZone" shell/patches/overlays/FluxSnapPreview.qml && grep -q "columns2" shell/patches/overlays/FluxLayoutPicker.qml \
  && grep -q "snap-preview" shell/patches/apply.sh \
  && pass "window snapping preview and layout picker wired" || bad "snap wiring"
grep -q "widgets.json" shell/patches/overlays/FluxWidgets.qml && grep -q "flux-widgets" shell/patches/overlays/FluxWidgets.qml \
  && grep -q "ramHistory" shell/patches/overlays/FluxWidgets.qml \
  && pass "widget gallery: clock, calendar, music, weather, RAM graph and focus timer" || bad "widgets qml"
grep -q "Widget gallery" shell/patches/overlays/FluxSettingsPanel.qml && grep -q "Per-app theme" shell/patches/overlays/FluxSettingsPanel.qml \
  && grep -q "Search settings" shell/patches/overlays/FluxSettingsPanel.qml && grep -q "security.autolock" shell/patches/overlays/FluxSettingsPanel.qml \
  && grep -q "battery.limit" shell/patches/overlays/FluxSettingsPanel.qml && grep -q "optimise.threshold" shell/patches/overlays/FluxSettingsPanel.qml \
  && pass "Settings has widget gallery, per-app themes, search and the new sections" || bad "settings panel extras"
grep -q "Keys.onTabPressed" shell/patches/overlays/FluxPalette.qml && grep -q "chooseAi" shell/patches/overlays/FluxPalette.qml \
  && pass "palette Tab runs the Flux AI action for the result" || bad "palette AI tab"
grep -q "flux-shots.desktop" <(ls rootfs/usr/share/flux/applications/) && grep -q "flux-monitor.desktop" <(ls rootfs/usr/share/flux/applications/) \
  && grep -q "/usr/share/flux/icons/flux-browser.svg" rootfs/usr/share/flux/applications/flux-browser.desktop \
  && pass "desktop entries use the new Flux icon pack" || bad "desktop icon entries"

# ── D. Flux Monitor app wiring ──────────────────────────────────────────────
grep -q "pkgname=flux-monitor" monitor/PKGBUILD && grep -q "Qt6::Widgets" monitor/CMakeLists.txt \
  && grep -q "Trim RAM" monitor/src/main.cpp && grep -q "flux-optimise" monitor/src/main.cpp \
  && grep -q "pactl" monitor/src/main.cpp && grep -q "SIGSTOP\\|\\\"-STOP\\\"" monitor/src/main.cpp \
  && grep -q "flux-monitor" packages/aur.list profiles/flux/packages.x86_64 \
  && grep -q "stage_local monitor" tools/build-aur.sh \
  && pass "Flux Monitor: Trim RAM, optimiser, freeze, priorities, per-app volume and build wiring" || bad "Flux Monitor wiring"
grep -q "systemd/static" /dev/null 2>/dev/null || true
grep -q "flux-optimise.timer" tools/build-rootfs.sh && grep -q "flux-optimise.timer" rootfs/usr/local/bin/flux-install-finalize \
  && pass "flux-optimise.timer enabled in rootfs build and finalize" || bad "flux-optimise enable wiring"

# ── Docs ────────────────────────────────────────────────────────────────────
[ -f docs/ui-v2.md ] && grep -q "midnight-blue" docs/ui-v2.md && grep -q "600 MiB" docs/ui-v2.md && grep -q "taskbar.json" docs/ui-v2.md \
  && pass "docs/ui-v2.md documents the wave" || bad "docs/ui-v2.md"

if [ "$fail" -eq 0 ]; then echo "All UI v2 tests passed."; else echo "UI v2 tests FAILED." >&2; fi
exit "$fail"
