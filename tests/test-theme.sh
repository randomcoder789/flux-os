#!/usr/bin/env bash
# Tests for the shared Flux theme, modes, focus timer, wallpaper and palette.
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

# Make `python3` work for the scripts even when the host only has `python`.
mkdir -p "$TMP/bin"
printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$PY" > "$TMP/bin/python3"
chmod +x "$TMP/bin/python3"
export PATH="$TMP/bin:$ROOT/rootfs/usr/local/bin:$PATH"
export HOME="$TMP/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export FLUX_THEME_NO_APPLY=1
export FLUX_WALLPAPER_BIN=/bin/true
export FLUX_FOCUS_BIN=/usr/bin/true
export FLUX_PREFS_BIN="$ROOT/rootfs/usr/local/bin/flux-prefs"
export FLUX_HOSTBLOCK_BIN=/bin/true
export FLUX_AMBIENT_BIN=/bin/true
export FLUX_KEYS_FILE="$XDG_CONFIG_HOME/niri/flux-keys.kdl"
export FLUX_MODE_NO_KILL=1
mkdir -p "$HOME" "$XDG_CONFIG_HOME/flux"

THEME="$ROOT/rootfs/usr/local/bin/flux-theme"

# Theme defaults and copies.
"$PY" - <<'PY'
import tomllib
from pathlib import Path
a = tomllib.loads(Path("theme/theme.toml").read_text(encoding="utf-8"))
for rel in ["rootfs/etc/skel/.config/flux/theme.toml", "rootfs/usr/share/flux/theme.toml"]:
    b = tomllib.loads(Path(rel).read_text(encoding="utf-8"))
    assert a == b, rel
assert a["appearance"]["accent"] == "#6ea8ff"
assert a["appearance"]["preset"] == "midnight-blue"
assert a["appearance"]["radius"] == 20
assert a["appearance"]["animation"] is False
assert a["appearance"]["taskbar"] == "flat"
assert a["bar"]["items"] == ["security", "ai", "timer", "clock"]
PY
pass "theme defaults parse and copies match (midnight-blue, radius 20, flat taskbar)"

[ "$("$THEME" get appearance.accent)" = "#6ea8ff" ] && pass "default accent is Midnight Blue" || bad "default accent"
[ "$("$THEME" presets | tr -d '\r')" = "midnight-blue, forest-night, ocean-deep, monochrome, nord-frost, terminal-green" ] && pass "six theme presets only" || bad "theme presets"
"$THEME" set appearance.accent "#ff0000" >/dev/null
"$THEME" set appearance.mode light >/dev/null
"$THEME" set bar.items "clock,ai,security" >/dev/null
"$THEME" set appearance.touch_mode true >/dev/null
"$THEME" set appearance.animation false >/dev/null
"$PY" - "$XDG_CONFIG_HOME/flux/theme.json" "$XDG_CACHE_HOME/rime-shell/colors.json" "$XDG_CONFIG_HOME/niri/flux-theme.kdl" "$XDG_CONFIG_HOME/foot/flux-theme.ini" <<'PY'
import json, sys
from pathlib import Path
t = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert t["accent"] == "#ff0000", t["accent"]
assert t["mode"] == "light", t["mode"]
assert t["bar_items"] == ["clock", "ai", "security"], t["bar_items"]
assert t["touch_mode"] is True
assert t["colors"]["background"].startswith("#")
c = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
assert c["active"] == "#ff0000"
niri = Path(sys.argv[3]).read_text(encoding="utf-8")
assert 'active-color "#ff0000"' in niri
foot = Path(sys.argv[4]).read_text(encoding="utf-8")
assert "cursor=#ff0000" in foot and "[colors]" in foot
PY
pass "set writes theme JSON, shell colours, niri colours and foot colours"

if "$THEME" set bar.items "clock,bogus" >/dev/null 2>&1; then bad "invalid bar item accepted"; else pass "invalid bar item refused"; fi
[ "$("$THEME" bar)" = "clock,ai,security" ] && pass "bar order round-trips" || bad "bar order"
"$THEME" reset >/dev/null
[ "$("$THEME" get appearance.accent)" = "#6ea8ff" ] && pass "reset returns to defaults" || bad "reset"

# Modes: Study changes accent, bar, wallpaper and mode shortcuts.
FLUX_THEME_BIN="$THEME" "$ROOT/rootfs/usr/local/bin/flux-mode" study >/dev/null
[ "$(cat "$XDG_CONFIG_HOME/flux/mode")" = "study" ] && pass "mode file written" || bad "mode file"
[ "$("$THEME" get appearance.accent)" = "#f5b971" ] && pass "Study mode accent" || bad "Study mode accent"
[ "$("$THEME" get mode.name)" = "study" ] && pass "Study mode name is stored in the theme" || bad "Study mode name"
[ "$("$THEME" get bar.items)" = "clock,network,ai,security" ] && pass "Study mode bar items" || bad "Study mode bar items"
grep -q 'flux-palette' "$XDG_CONFIG_HOME/niri/flux-mode.kdl" && pass "Study mode shortcuts" || bad "Study mode shortcuts"
FLUX_THEME_BIN="$THEME" "$ROOT/rootfs/usr/local/bin/flux-mode" focus >/dev/null
[ "$("$THEME" get appearance.widgets)" = "false" ] && pass "Focus mode turns widgets off" || bad "Focus widgets"
[ "$("$THEME" get mode.name)" = "focus" ] && pass "Focus mode name is stored in the theme" || bad "Focus mode name"
[ "$("$THEME" get bar.items)" = "clock" ] && pass "Focus mode bar items" || bad "Focus bar"

# Focus timer and DND.
FOCUS="$ROOT/rootfs/usr/local/bin/flux-focus"
"$FOCUS" start 5 Study
"$FOCUS" status | grep -q 'timer: running' && pass "focus timer starts" || bad "focus timer start"
"$FOCUS" dnd on
[ "$("$FOCUS" dnd status)" = "on" ] && pass "DND on" || bad "DND on"
"$FOCUS" stop
"$FOCUS" status | grep -q 'timer: idle' && pass "focus timer stops" || bad "focus timer stop"

# Gradient wallpaper is a valid PNG and small.
OUT="$("$ROOT/rootfs/usr/local/bin/flux-wallpaper" make "$TMP/gradient.png")"
[ -s "$TMP/gradient.png" ] && "$PY" - "$TMP/gradient.png" <<'PY'
import sys
from pathlib import Path
b = Path(sys.argv[1]).read_bytes()
assert b[:8] == b"\x89PNG\r\n\x1a\n" and len(b) > 2000
PY
pass "gradient wallpaper PNG ($(wc -c < "$TMP/gradient.png") bytes)" || bad "gradient wallpaper"

# Command palette search returns JSON lines for settings, modes and AI actions.
"$ROOT/rootfs/usr/local/bin/flux-palette-search" appearance > "$TMP/pal.json"
"$PY" - "$TMP/pal.json" <<'PY'
import json, sys
from pathlib import Path
lines = [json.loads(l) for l in Path(sys.argv[1]).read_text(encoding="utf-8").splitlines() if l.strip()]
assert any(x["kind"] == "settings" and x["title"] == "Appearance" for x in lines), lines
assert all(isinstance(x["run"], list) and x["run"] for x in lines)
PY
[ $? -eq 0 ] && pass "palette search finds Appearance with a run command" || bad "palette search settings"
"$ROOT/rootfs/usr/local/bin/flux-palette-search" Summarise | grep -q '"kind": "ai"' && pass "palette search finds AI actions" || bad "palette search AI"
"$ROOT/rootfs/usr/local/bin/flux-palette-search" palette | grep -q 'flux-palette' && pass "palette search finds flux-palette launcher" || bad "palette search app"

# Static wiring: keyd emoji remap, settings Appearance tab, AI UI context, no pen package.
grep -q 'compose = f20' rootfs/etc/keyd/default.conf && pass "keyd emoji-key remap present" || bad "keyd remap"
grep -q 'flux-keycode' rootfs/usr/local/bin/flux-keycode && pass "keycode helper present" || bad "keycode helper"
grep -q 'Appearance' ai/src/settings.cpp && grep -q 'live preview' docs/theme.md && pass "Appearance page and docs present" || bad "Appearance docs"
grep -q 'c.blur' ai/src/settings.cpp && grep -q 'load().animation' ai/src/settings.cpp && pass "Appearance keeps blur and animation values" || bad "Appearance blur/animation"
grep -q 'getSeconds' shell/patches/overlays/FluxClock.qml && pass "Bar clock has a ticking second hand" || bad "Clock second hand"
grep -q 'enabledActions' shell/patches/overlays/FluxAiWheel.qml && grep -q 'FluxTheme.wheelActions' shell/patches/overlays/FluxAiWheel.qml && pass "AI wheel follows ai.wheel_actions" || bad "AI wheel actions"
grep -q 'Rime-inspired' ai/src/context.cpp && pass "AI context tells the model about the Rime-inspired Flux UI" || bad "AI UI context"
if grep -q 'libwacom-surface' packages/aur.list profiles/flux/packages.x86_64; then bad "pen package still listed"; else pass "no Surface pen package"; fi
grep -q 'flux-theme.kdl' rootfs/etc/skel/.config/niri/config.kdl && grep -q 'Mod+Space' rootfs/etc/skel/.config/niri/config.kdl && grep -q 'include optional=true "flux-keys.kdl"' rootfs/etc/skel/.config/niri/config.kdl && grep -q 'F20' rootfs/etc/skel/.config/niri/flux-keys.kdl && pass "niri theme/mode/keys includes and palette/AI keys" || bad "niri keys"
grep -q 'Mod+Alt+A' rootfs/etc/skel/.config/niri/config.kdl && grep -q 'Mod+Ctrl+Shift+X' rootfs/etc/skel/.config/niri/config.kdl && pass "niri AI Start and Ctrl+Shift panic keys" || bad "niri AI Start and panic keys"

if [ "$fail" -eq 0 ]; then echo "All theme tests passed."; else echo "Theme tests FAILED." >&2; fi
exit "$fail"
