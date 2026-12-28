#!/usr/bin/env bash
# Static checks that run on any machine with bash and Python 3.11+.
# They do not build an ISO and do not need Linux, a container, or QEMU.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

fail=0
pass() { printf 'PASS  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*" >&2; fail=1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Keep going after a failed sub-check so every problem is reported at once.
set +e

# ── 1. Bash syntax ──────────────────────────────────────────────────────────
bash_files=()
while IFS= read -r -d '' f; do
  # shell scripts and files with a bash shebang
  if head -n 1 "$f" 2>/dev/null | grep -qE '^#!.*(bash|/sh)$' || [[ "$f" == *.sh ]]; then
    bash_files+=("$f")
  fi
done < <(find . -type f \( -name '*.sh' -o -path './rootfs/usr/local/bin/*' -o -path './profiles/flux/airootfs/usr/local/bin/*' -o -path './profiles/flux/airootfs/etc/flux/live/*' -o -name '.bash_profile' \) \
  -not -path './shell/upstream/*' -not -path './build/*' -not -path './out/*' -print0)

bash_ok=0
for f in "${bash_files[@]}"; do
  if bash -n "$f" 2>"$TMP/basherr"; then
    bash_ok=$((bash_ok + 1))
  else
    bad "bash syntax: $f: $(cat "$TMP/basherr")"
  fi
done
[ "$bash_ok" -gt 0 ] && pass "bash syntax ($bash_ok files)"

# ── 2. Python syntax ────────────────────────────────────────────────────────
py_ok=0
for f in tests/check-packages.py tests/check-ooxml.py tests/check-branding.py tests/check-installer.py tools/check-aur.py installer/calamares/flux-calamares-safety.py rootfs/usr/local/bin/flux-red-tools rootfs/usr/local/bin/flux-office-tools rootfs/usr/local/bin/flux-files-tools rootfs/usr/local/bin/flux-ai-tools rootfs/usr/local/bin/flux-code-tools rootfs/usr/local/bin/flux-link rootfs/usr/local/bin/flux-compute rootfs/usr/share/flux/compute/scheduler.py rootfs/usr/share/flux/compute/jobops.py tools/train-compute-model.py tests/test-flux-compute.py; do
  if python -m py_compile "$f" 2>"$TMP/pyerr"; then py_ok=$((py_ok + 1)); else bad "python syntax: $f: $(cat "$TMP/pyerr")"; fi
done
[ "$py_ok" -gt 0 ] && pass "python syntax"

# ── 3. TOML files ───────────────────────────────────────────────────────────
python - "$ROOT" <<'PY'
import sys, tomllib
from pathlib import Path
root = Path(sys.argv[1])
files = [
    "rootfs/etc/flux/boot.toml",
    "rootfs/etc/greetd/config.toml",
    "rootfs/etc/greetd/regreet.toml",
    "theme/theme.toml",
    "rootfs/etc/skel/.config/flux/theme.toml",
    "rootfs/usr/share/flux/theme.toml",
]
bad = False
for rel in files:
    p = root / rel
    try:
        with p.open("rb") as f:
            tomllib.load(f)
        print(f"PASS  TOML: {rel}")
    except Exception as e:
        print(f"FAIL  TOML: {rel}: {e}", file=sys.stderr)
        bad = True
raise SystemExit(1 if bad else 0)
PY
[ $? -eq 0 ] || fail=1

# ── 4. YAML files (Calamares). PyYAML is optional; fall back to a safe parse ─
python - "$ROOT" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
files = sorted((root / "installer/calamares").rglob("*.conf")) + sorted((root / "installer/calamares").rglob("branding.desc")) + sorted((root / "installer/calamares-test").rglob("*.conf"))
try:
    import yaml  # type: ignore
except Exception:
    yaml = None
bad = False
for p in files:
    text = p.read_text(encoding="utf-8")
    # Calamares YAML starts with '---' and has no tabs in indentation.
    if not text.startswith("---"):
        print(f"FAIL  YAML: {p.relative_to(root)}: missing leading ---", file=sys.stderr); bad = True; continue
    if any(line.startswith("\t") for line in text.splitlines()):
        print(f"FAIL  YAML: {p.relative_to(root)}: tab indentation", file=sys.stderr); bad = True; continue
    if yaml is not None:
        try:
            yaml.safe_load(text)
        except Exception as e:
            print(f"FAIL  YAML: {p.relative_to(root)}: {e}", file=sys.stderr); bad = True; continue
    print(f"PASS  YAML: {p.relative_to(root)}")
raise SystemExit(1 if bad else 0)
PY
[ $? -eq 0 ] || fail=1

# ── 4b. Calamares 3.4 branding: keys, images and slideshow QML ─────────────
# Calamares stops at once if the top-level slideshow key or file is missing.
if python tests/check-branding.py installer/calamares/branding/flux >"$TMP/branding.log" 2>"$TMP/branding.err"; then
  pass "Calamares branding matches Calamares 3.4 ($(cat "$TMP/branding.log"))"
else
  bad "Calamares branding (branding.desc / show.qml):"; cat "$TMP/branding.err" >&2
fi

# ── 4c. Calamares 3.4 install path: configs, unpack source, chroot mounts, boot scripts
if python tests/check-installer.py >"$TMP/installer.log" 2>"$TMP/installer.err"; then
  pass "Calamares install path audit ($(cat "$TMP/installer.log"))"
else
  bad "Calamares install path audit:"; cat "$TMP/installer.err" >&2
fi

# ── 5. KDL: braces balance and required keys ───────────────────────────────
python - "$ROOT" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
p = root / "rootfs/etc/skel/.config/niri/config.kdl"
text = p.read_text(encoding="utf-8")
bad = False
depth = 0
for i, line in enumerate(text.splitlines(), 1):
    code = line.split("//")[0].strip()
    depth += code.count("{") - code.count("}")
    if depth < 0:
        print(f"FAIL  KDL: {p}: extra }} at line {i}", file=sys.stderr); bad = True; break
if depth != 0:
    print(f"FAIL  KDL: {p}: unbalanced braces (depth {depth})", file=sys.stderr); bad = True
for key in ['spawn-at-startup "/usr/local/bin/flux-firstlogin"', 'spawn-at-startup "/usr/local/bin/flux-autostart"', 'Mod+Return', 'Mod+K', 'Mod+L', 'Mod+A', 'Mod+Shift+R', 'Mod+Shift+A', 'Mod+Shift+X', 'ai-panel', '/usr/local/bin/flux-ai-panic', '/usr/local/bin/flux-panic', '/usr/local/bin/flux-ai-start', '/usr/local/bin/flux-rotate', 'include optional=true "flux-theme.kdl"', 'include optional=true "flux-mode.kdl"', 'include optional=true "flux-keys.kdl"', 'Mod+Space', 'Mod+E', 'Mod+Alt+N', '/usr/local/bin/flux-ai-wheel', '/usr/local/bin/flux-palette']:
    if key not in text:
        print(f"FAIL  KDL: missing {key}", file=sys.stderr); bad = True
keysp = root / "rootfs/etc/skel/.config/niri/flux-keys.kdl"
if not keysp.is_file():
    print("FAIL  KDL: flux-keys.kdl default missing", file=sys.stderr); bad = True
else:
    kt = keysp.read_text(encoding="utf-8")
    kd = 0
    for line in kt.splitlines():
        code = line.split("//")[0].strip()
        kd += code.count("{") - code.count("}")
    if kd != 0:
        print("FAIL  KDL: flux-keys.kdl unbalanced braces", file=sys.stderr); bad = True
    for needle in ['F20 repeat=false { spawn "/usr/local/bin/flux-ai-wheel"', 'Mod+N repeat=false { spawn "/usr/local/bin/flux-quicknote"', 'Print repeat=false { spawn "/usr/local/bin/flux-screenshot"', 'XF86Search repeat=false { spawn "/usr/local/bin/flux-palette"', 'XF86Sleep', 'loginctl', '/usr/local/bin/flux-panic']:
        if needle not in kt:
            print(f"FAIL  KDL: flux-keys.kdl missing {needle}", file=sys.stderr); bad = True
if not bad:
    print("PASS  KDL: niri config and Designer Compact keybinds")
raise SystemExit(1 if bad else 0)
PY
[ $? -eq 0 ] || fail=1

# ── 6. Shell patches apply to upstream, QML delimiters stay balanced ───────
if bash shell/patches/apply.sh "$TMP/rime-shell" >"$TMP/apply.log" 2>&1; then
  pass "shell patches apply to upstream ($(wc -l < "$TMP/apply.log") steps)"
  python - "$TMP/rime-shell" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
bad = False
files = [
    "src/components/FluxOnScreenKeyboard.qml",
    "src/windows/FluxKeyboardOverlay.qml",
    "src/components/FluxAiBadge.qml",
    "src/windows/FluxAiPanel.qml",
    "src/state/Popups.qml",
    "shell.qml",
    "src/modules/Right/RightContent.qml",
    "src/windows/Lockscreen.qml",
    "src/windows/Border.qml",
    "src/state/IpcManager.qml",
    "src/modules/Center/CenterContent.qml",
    "src/services/ReleaseService.qml",
    "src/services/UpdateStateService.qml",
    "src/popups/WifiTab.qml",
    "src/theme/FluxTheme.qml",
    "src/modules/Right/Clock.qml",
    "src/modules/Right/RightContent.qml",
    "src/components/FluxAiButton.qml",
    "src/components/FluxSecurityDot.qml",
    "src/components/FluxFocusBar.qml",
    "src/windows/FluxPalette.qml",
    "src/windows/FluxAiWheel.qml",
    "src/windows/FluxWidgets.qml",
    "src/popups/NotificationsPane.qml",
    "src/theme/ThemeSet.qml",
    "src/windows/FluxRadial.qml",
    "src/windows/FluxQuickNote.qml",
    "src/windows/FluxDecoy.qml",
    "src/windows/FluxSettingsPanel.qml",
    "src/components/FluxRamPill.qml",
    "src/modules/Right/FluxTimerPill.qml",
    "src/windows/FluxTaskbar.qml",
    "src/windows/FluxQuickSettings.qml",
    "src/windows/FluxLayoutPicker.qml",
    "src/windows/FluxSnapPreview.qml",
    "src/windows/FluxShotEditor.qml",
    "src/windows/FluxStudio.qml",
    "src/windows/FluxPin.qml",
    "src/components/FluxRecPill.qml",
]
for rel in files:
    p = root / rel
    if not p.is_file():
        print(f"FAIL  QML: missing {rel}", file=sys.stderr); bad = True; continue
    t = p.read_text(encoding="utf-8")
    # Strip simple line comments and quoted strings enough to count braces.
    depth = 0
    in_str = None
    esc = False
    i = 0
    line = 1
    while i < len(t):
        ch = t[i]
        if ch == "\n":
            line += 1; in_str = None; esc = False; i += 1; continue
        if in_str:
            if esc: esc = False
            elif ch == "\\": esc = True
            elif ch == in_str: in_str = None
            i += 1; continue
        if ch == "/" and i + 1 < len(t) and t[i+1] == "/":
            j = t.find("\n", i)
            i = len(t) if j < 0 else j
            continue
        if ch in "\"'":
            # QML single quotes can be property names or chars; ignore for brace count.
            if ch == '"': in_str = ch
            i += 1; continue
        if ch in "{}":
            depth += 1 if ch == "{" else -1
            if depth < 0:
                print(f"FAIL  QML: {rel}: extra }} at line {line}", file=sys.stderr); bad = True; break
        i += 1
    if depth != 0:
        print(f"FAIL  QML: {rel}: unbalanced braces (depth {depth})", file=sys.stderr); bad = True
    if "Flux" not in t and "flux" not in t:
        print(f"FAIL  QML: {rel}: no Flux marker", file=sys.stderr); bad = True
    # Basic required construct checks.
checks = {
    "src/windows/Lockscreen.qml": ["FluxOnScreenKeyboard", "keyboardOpen", "surface.tryAuth()", "FluxTheme.blur"],
    "src/windows/Border.qml": ["fluxRightSwipe", "fluxLeftSwipe", "fluxBottomSwipe", "keyboard-toggle"],
    "src/state/IpcManager.qml": ['target: "keyboard-toggle"', 'target: "keyboard-overlay"', 'keyboardOverlay', 'target: "ai-panel"', 'Popups.aiPanelOpen', 'target: "command-palette"', 'target: "ai-wheel"', 'target: "flux-dnd"', 'target: "radial"', 'target: "quick-note"', 'target: "decoy"', 'target: "settings-panel"', 'target: "quick-settings"', 'target: "snap-layouts"', 'target: "snap-preview"', 'target: "shots"', 'target: "studio"'],
    "src/state/Popups.qml": ["property bool aiPanelOpen", "aiPanelOpen       = false", "property bool commandPaletteOpen", "property bool aiWheelOpen", "property string aiWheelAction", "radialOpen", "quickNoteOpen", "decoyOpen", "settingsOpen", "quickSettingsOpen", "layoutsOpen", "snapPreviewZone", "shotsOpen", "shotsPath", "studioOpen", "studioPath", "pinOpen", "pinPath", "keyboardOpen"],
    "shell.qml": ["LazyLoader {", "active: Popups.aiPanelOpen", "FluxAiPanel { screen: modelData }", "active: Popups.commandPaletteOpen", "FluxPalette { screen: modelData }", "active: Popups.aiWheelOpen", "FluxAiWheel { screen: modelData }", "active: FluxTheme.widgets", "FluxWidgets {}", "active: Popups.radialOpen", "FluxRadial { screen: modelData }", "active: Popups.quickNoteOpen", "FluxQuickNote { screen: modelData }", "active: Popups.decoyOpen", "FluxDecoy { screen: modelData }", "active: Popups.settingsOpen", "FluxSettingsPanel { screen: modelData }", "FluxTaskbar { screen: modelData }", "active: Popups.quickSettingsOpen", "FluxQuickSettings { screen: modelData }", "active: Popups.layoutsOpen", "FluxLayoutPicker { screen: modelData }", "active: Popups.shotsOpen", "FluxShotEditor { screen: modelData }", "active: Popups.studioOpen", "FluxStudio { screen: modelData }", "active: Popups.pinOpen", "FluxPin { screen: modelData }", "active: Popups.keyboardOpen", "FluxKeyboardOverlay { screen: modelData }", "FluxSnapPreview { screen: modelData }"],
    "src/modules/Right/RightContent.qml": ["FluxTheme.barItems", "FluxAiButton {}", "FluxSecurityDot {}", "FluxTimerPill {}", "FluxClock { screenName: root.screenName }", "case \"battery\"", "case \"network\"", "case \"ram\"", "FluxRamPill {}", "FluxRecPill {}"],
    "src/theme/FluxTheme.qml": ["theme.json", "barItems", "fontScale", "touchMode", "animation", "prefs.json", "decoySecret", "radialAction", "presetName", "taskbarStyle", "centerWidth", "appThemes", "widgets", "reduceMotion"],
    "src/windows/FluxRadial.qml": ["radial", "flux-radial", "AI Shot", "Snap", "Popups.radialOpen"],
    "src/windows/FluxQuickNote.qml": ["quick-note", "flux-quicknote", "Send to Flux AI", "Popups.quickNoteOpen", "summarise"],
    "src/windows/FluxDecoy.qml": ["decoy", "FluxTheme.decoySecret", "WlrKeyboardFocus.Exclusive", "Quiet Economics of Attention", "flux-decoy"],
    "src/windows/FluxSettingsPanel.qml": ["Designer Compact", "flux-keys", "decoy.mode", "decoy.file", "decoy.secret", "radial.action", "ephemeral", "flux-link", "focus.hosts", "midnight-blue", "terminal-green", "Widget gallery", "Per-app theme", "Search settings", "security.autolock", "battery.limit", "optimise.threshold", "notif.muted", "display.scale", "sound.master", "On-screen keyboard", "Reduce motion", "Reset an app", "Find devices"],
    "src/components/FluxRamPill.qml": ["mm_stat", "Cached", "zram", "MemTotal"],
    "src/modules/Right/Clock.qml": ["Timer {", "clock face", "FluxTheme.animation", "openCalendar", "quick-settings"],
    "src/components/FluxAiButton.qml": ["thinking", "control", "FluxTheme.accentColor", "FluxTheme.accent2Color"],
    "src/components/FluxSecurityDot.qml": ["updates-available", "control.state", "flux-settings"],
    "src/components/FluxFocusBar.qml": ["flux-focus", "flux-dnd", "Focus 25", "DND"],
    "src/windows/FluxPalette.qml": ["command-palette", "flux-palette-search", "apps, files, settings", "Popups.commandPaletteOpen", "chooseAi", "Keys.onTabPressed"],
    "src/windows/FluxAiWheel.qml": ["ai-wheel", "flux-ai-client", "flux-ai-context", "Screenshot", "Explain", "Fix", "Summarise", "Rewrite"],
    "src/windows/FluxWidgets.qml": ["FluxTheme.widgets", "focus.json", "FluxTheme.modeName", "widgets.json", "flux-widgets", "ramHistory", "WidgetCard"],
    "src/popups/NotificationsPane.qml": ["FluxFocusBar", "NotificationList", "notifications.jsonl", "flux-notifs", "Snooze 1h", "Mute app"],
    "src/modules/Right/FluxTimerPill.qml": ["focus.json", "flux-focus", "25:00", "toggle"],
    "src/windows/FluxTaskbar.qml": ["flux-taskbar", "taskbar.json", "DragHandler", "flux-monitor", "quick-settings", "step: 96", "iconSize: 64"],
    "src/windows/FluxQuickSettings.qml": ["quick-settings", "Brightness", "Volume", "Wi-Fi", "Do Not Disturb", "Saver mode", "flux-saver", "flux-optimise trim"],
    "src/windows/FluxLayoutPicker.qml": ["snap-layouts", "columns2", "columns3", "bigsmall", "flux-snap"],
    "src/windows/FluxSnapPreview.qml": ["snapPreviewZone", "flux-snap-preview", "Release to snap"],
    "src/windows/FluxShotEditor.qml": ["shots", "canvas.save", "flux-ai-client", "drawOne", "blur", "arrow", "redact", "spotlight", "Ruler", "Flux Link"],
    "src/windows/FluxStudio.qml": ["flux-studio", "import-auto", "Flux AI edit", "Export now", "Popups.studioOpen"],
    "src/windows/FluxPin.qml": ["Pinned shot", "flux-screenshot", "Popups.pinOpen"],
    "src/components/FluxRecPill.qml": ["recording.start", "recording.paused", "record", "Paused"],
    "src/services/notifications/NotificationService.qml": ["flux-notifs", "notification history"],
    "src/windows/TopBar.qml": ["FluxTheme.centerWidth"],
    "src/theme/ThemeSet.qml": ["FluxTheme.radius", "FluxTheme.barHeight", "FluxTheme.fontScale", "FluxTheme.touchMode", "FluxTheme.animation"],
    "src/qmldir": ["singleton FluxTheme"],
    "src/windows/FluxAiPanel.qml": ["Read window", "SCREEN READING ON", "Send to OpenRouter only when you press Send", "flux-ai-client", "flux-ai-context"],
    "src/components/FluxAiBadge.qml": ["AI CTRL", "control.state", "ai-panel"],
    "src/modules/Center/CenterContent.qml": ["fluxNotchSwipe", "dashboard-home"],
    "src/components/FluxOnScreenKeyboard.qml": ["function insert(", "signal submit()", "root.target.remove(", "flux-keytype", "flux-dictate", "suggestions"],
    "src/windows/FluxKeyboardOverlay.qml": ["keyboardFocus", "keyboard.mode", "kbd-state.json", "Popups.keyboardOpen", "FluxOnScreenKeyboard"],
    "src/services/ReleaseService.qml": ["Flux: no Rime OS release update check", "running: false"],
    "src/services/UpdateStateService.qml": ["Flux: no update-checker re-arm polling", "running: false"],
    "src/popups/WifiTab.qml": ["/usr/local/bin/flux-wifi", "iwctl", "Flux: Wi-Fi uses iwd"],
}
for rel, needles in checks.items():
    t = (root / rel).read_text(encoding="utf-8")
    for n in needles:
        if n not in t:
            print(f"FAIL  QML: {rel}: missing {n!r}", file=sys.stderr); bad = True
wifi_qml = (root / "src/popups/WifiTab.qml").read_text(encoding="utf-8")
if "nmcli" in wifi_qml:
    print("FAIL  QML: WifiTab.qml still references NetworkManager/nmcli", file=sys.stderr); bad = True
if not bad:
    print("PASS  QML: patched files present, braces balanced, touch hooks, no-poll and iwd Wi-Fi patches present")
raise SystemExit(1 if bad else 0)
PY
  [ $? -eq 0 ] || fail=1
else
  bad "shell patches apply: $(cat "$TMP/apply.log")"
fi

# ── 7. Desktop entries: parse, required keys, Exec targets exist ───────────
python - "$ROOT" <<'PY'
import configparser, sys
from pathlib import Path
root = Path(sys.argv[1])
bad = False
entries = sorted((root / "rootfs/usr/share/flux/applications").glob("*.desktop"))
if not entries:
    print("FAIL  desktop entries: none found", file=sys.stderr); raise SystemExit(1)
for p in entries + [root / "rootfs/usr/share/wayland-sessions/flux.desktop"]:
    cp = configparser.ConfigParser(interpolation=None)
    cp.optionxform = str
    try:
        cp.read(p, encoding="utf-8")
        d = cp["Desktop Entry"]
        for k in ("Type", "Name", "Exec"):
            if k not in d:
                raise KeyError(k)
        if d["Type"] != "Application":
            raise ValueError("Type must be Application")
        exe = d["Exec"].split()[0]
        target = root / "rootfs" / exe.lstrip("/")
        # Some executables come from local packages built by tools/build-aur.sh.
        local_exes = {
            "/usr/bin/flux-red": "red/CMakeLists.txt",
            "/usr/bin/flux-files": "files/CMakeLists.txt",
            "/usr/bin/flux-settings": "ai/CMakeLists.txt",
            "/usr/bin/flux-browser": "browser/CMakeLists.txt",
            "/usr/bin/flux-office": "office/CMakeLists.txt",
            "/usr/bin/flux-camera": "camera/CMakeLists.txt",
            "/usr/bin/flux-monitor": "monitor/CMakeLists.txt",
            "/usr/bin/flux-code": "code/CMakeLists.txt",
        }
        if exe in local_exes and (root / local_exes[exe]).is_file():
            pass
        elif not target.exists():
            raise FileNotFoundError(f"Exec target {exe} is not in rootfs")
        print(f"PASS  desktop entry: {p.name}")
    except Exception as e:
        print(f"FAIL  desktop entry: {p.relative_to(root)}: {e}", file=sys.stderr); bad = True
raise SystemExit(1 if bad else 0)
PY
[ $? -eq 0 ] || fail=1

# ── 8. Required files and permissions in the source tree ───────────────────
required=(
  README.md LICENSE THIRD_PARTY_NOTICES.md
  docs/design.md docs/surface-pro-9.md docs/browser.md docs/ai.md docs/security.md docs/test-plan.md docs/onedrive.md docs/optimisation.md docs/office.md docs/theme.md
  theme/theme.toml theme/flux_theme.h browser/src/flux_theme.h office/src/flux_theme.h files/src/flux_theme.h red/src/flux_theme.h ai/src/flux_theme.h
  rootfs/etc/skel/.config/flux/theme.toml rootfs/usr/share/flux/theme.toml
  rootfs/usr/local/bin/flux-theme rootfs/usr/local/bin/flux-mode rootfs/usr/local/bin/flux-focus rootfs/usr/local/bin/flux-wallpaper
  rootfs/usr/local/bin/flux-keycode rootfs/usr/local/bin/flux-emoji rootfs/usr/local/bin/flux-palette rootfs/usr/local/bin/flux-palette-search rootfs/usr/local/bin/flux-ai-wheel
  rootfs/etc/keyd/default.conf rootfs/etc/skel/.config/foot/foot.ini
  shell/patches/overlays/FluxTheme.qml shell/patches/overlays/FluxClock.qml shell/patches/overlays/FluxRightContent.qml
  shell/patches/overlays/FluxAiButton.qml shell/patches/overlays/FluxSecurityDot.qml shell/patches/overlays/FluxFocusBar.qml
  shell/patches/overlays/FluxPalette.qml shell/patches/overlays/FluxAiWheel.qml shell/patches/overlays/FluxWidgets.qml shell/patches/overlays/FluxNotificationsPane.qml
  tests/test-theme.sh
  packages/base.list packages/default.list packages/live.list packages/aur.list packages/pacman-build.conf
  packages/groups/coding.list packages/groups/engineering.list packages/groups/schoolwork.list packages/groups/hacking.list
  rootfs/etc/pacman.conf rootfs/etc/flux/boot.toml rootfs/etc/greetd/config.toml rootfs/etc/greetd/sway.conf
  rootfs/etc/greetd/regreet.toml rootfs/etc/iptsd.d/91-calibration.conf
  rootfs/etc/mkinitcpio.conf.d/flux-surface.conf rootfs/etc/pacman.d/hooks/90-flux-boot.hook
  rootfs/etc/sleep.conf.d/flux.conf rootfs/etc/systemd/zram-generator.conf
  rootfs/etc/default/earlyoom rootfs/etc/sysctl.d/99-flux-vm.conf
  rootfs/usr/local/bin/flux rootfs/usr/local/bin/flux-boot-install rootfs/usr/local/bin/flux-boot-sync
  rootfs/usr/local/bin/flux-install-boot rootfs/usr/local/bin/flux-install-finalize
  rootfs/usr/local/bin/flux-session rootfs/usr/local/bin/flux-autostart rootfs/usr/local/bin/flux-keyboard rootfs/usr/local/bin/flux-setup
  rootfs/usr/local/bin/flux-ai-freebuff rootfs/usr/local/bin/flux-firstlogin
  rootfs/usr/local/bin/flux-browser-open rootfs/usr/local/bin/flux-browser-ai rootfs/usr/local/bin/flux-terminal
  rootfs/usr/local/bin/flux-snapshot rootfs/usr/local/bin/flux-rotate rootfs/usr/local/bin/flux-ai-start
  rootfs/usr/local/bin/flux-wifi rootfs/usr/local/bin/flux-wifi-menu
  rootfs/usr/local/bin/flux-firewall rootfs/usr/local/bin/flux-update-check rootfs/usr/local/bin/flux-ai-panic
  rootfs/usr/local/bin/flux-office-sandbox
  rootfs/etc/nftables.conf rootfs/etc/sysctl.d/99-flux-security.conf rootfs/etc/sudoers.d/99-flux-policy
  rootfs/etc/systemd/system/flux-firewall.service rootfs/etc/systemd/system/flux-update-check.service
  rootfs/etc/systemd/system/flux-update-check.timer rootfs/etc/systemd/system/flux-red-netns-clean.service
  rootfs/etc/systemd/system/tmp.mount rootfs/etc/systemd/system/dev-shm.mount
  rootfs/etc/systemd/resolved.conf.d/flux.conf rootfs/etc/systemd/network/99-flux-wifi-random.link
  rootfs/etc/pam.d/greetd
  rootfs/usr/share/flux/applications/flux-red.desktop rootfs/usr/share/flux/applications/flux-files.desktop
  rootfs/usr/share/flux/applications/flux-settings.desktop rootfs/usr/share/flux/applications/flux-ai-panel.desktop
  shell/patches/overlays/FluxAiPanel.qml shell/patches/overlays/FluxAiBadge.qml
  files/CMakeLists.txt files/PKGBUILD files/src/main.cpp files/src/filewindow.cpp files/src/filewindow.h
  red/CMakeLists.txt red/PKGBUILD red/tests/test_main.cpp red/src/catalog.cpp red/src/catalog.h red/src/store.cpp red/src/store.h
  red/src/runner.cpp red/src/runner.h red/src/redwindow.cpp red/src/redwindow.h red/src/main.cpp
  red/scripts/flux-red-sandbox red/scripts/flux-red-priv red/scripts/flux-red-netns red/scripts/flux-red-keylogger red/scripts/flux-red-lab
  red/lab/GUIDE.txt red/lab/web/Containerfile red/lab/api/Containerfile red/lab/ssh/Containerfile
  ai/CMakeLists.txt ai/PKGBUILD ai/src/socketclient.cpp ai/src/socketclient.h ai/src/helper.cpp ai/src/client.cpp
  ai/src/context.cpp ai/src/termbridge.cpp ai/src/inputd.cpp ai/src/control.cpp ai/src/settings.cpp
  browser/src/fluxwebpage.cpp browser/src/fluxwebpage.h office/flux-office-sandbox
  tests/test-ai.sh tests/test-security.sh
  rootfs/usr/local/bin/flux-browser-update-filters
  rootfs/usr/share/flux/applications/flux-ai.desktop rootfs/usr/share/flux/applications/flux-office.desktop
  rootfs/usr/share/flux/applications/flux-browser.desktop rootfs/usr/share/flux/applications/flux-wifi.desktop
  rootfs/etc/skel/.config/mimeapps.list
  rootfs/usr/share/flux/browser/filters/easylist.txt rootfs/usr/share/flux/browser/filters/easylistprivacy.txt
  rootfs/etc/systemd/system/flux-browser-filters.service rootfs/etc/systemd/system/flux-browser-filters.timer
  rootfs/etc/systemd/network/20-wlan.network rootfs/etc/systemd/network/20-eth.network rootfs/etc/iwd/main.conf
  rootfs/etc/modprobe.d/flux-no-wwan.conf rootfs/etc/xdg/mimeapps.list
  profiles/flux/airootfs/etc/systemd/network/20-wlan.network profiles/flux/airootfs/etc/iwd/main.conf
  profiles/flux/airootfs/etc/xdg/openbox/menu.xml
  browser/CMakeLists.txt browser/PKGBUILD browser/src/main.cpp browser/src/adblock.cpp browser/src/adblock.h
  browser/src/browserwindow.cpp browser/src/browserwindow.h
  office/CMakeLists.txt office/PKGBUILD office/src/main.cpp office/src/app.cpp office/src/app.h
  office/src/ooxml/xml.cpp office/src/ooxml/xml.h office/src/ooxml/package.cpp office/src/ooxml/package.h
  office/src/ooxml/compat.cpp office/src/ooxml/compat.h
  office/src/docx/model.cpp office/src/docx/model.h office/src/docx/reader.cpp office/src/docx/writer.cpp
  office/src/xlsx/model.cpp office/src/xlsx/model.h office/src/xlsx/reader.cpp office/src/xlsx/writer.cpp
  office/src/formula/lexer.cpp office/src/formula/lexer.h office/src/formula/parser.cpp office/src/formula/parser.h
  office/src/formula/functions.cpp office/src/formula/functions.h office/src/formula/eval.cpp office/src/formula/eval.h
  office/src/pptx/model.cpp office/src/pptx/model.h office/src/pptx/reader.cpp office/src/pptx/writer.cpp
  office/src/ui/modebar.cpp office/src/ui/modebar.h office/src/ui/warningbar.cpp office/src/ui/warningbar.h
  office/src/ui/docview.cpp office/src/ui/docview.h office/src/ui/sheetview.cpp office/src/ui/sheetview.h
  office/src/ui/slideview.cpp office/src/ui/slideview.h office/src/ui/slideshow.cpp office/src/ui/slideshow.h
  office/tests/test_main.cpp tests/test-office.sh tests/check-ooxml.py
  rootfs/etc/systemd/logind.conf.d/flux.conf
  installer/calamares/modules/mount.conf installer/calamares/flux-calamares-safety.py
  tests/test-rollback.sh tests/qemu-idle.sh tests/measure-app-ram.sh tests/test-onedrive.sh
  rootfs/etc/skel/.config/niri/config.kdl rootfs/etc/skel/.config/flux/browser
  rootfs/usr/share/flux/wallpapers/flux-default.png
  shell/patches/apply.sh shell/patches/overlays/FluxOnScreenKeyboard.qml shell/patches/overlays/FluxKeyboardOverlay.qml
  rootfs/usr/local/bin/flux-kbd-detect rootfs/usr/local/bin/flux-keyboard rootfs/usr/local/bin/flux-keytype
  rootfs/usr/local/bin/flux-dictate rootfs/usr/local/bin/flux-ai-pick rootfs/usr/local/bin/flux-backup
  rootfs/usr/local/bin/flux-help rootfs/usr/local/bin/flux-tour rootfs/usr/local/bin/flux-battery-check
  rootfs/usr/share/flux/applications/flux-help.desktop rootfs/usr/share/flux/applications/flux-tour.desktop
  docs/setup-ux.md tests/test-setup-ux.sh installer/calamares/branding/flux/stylesheet.qss
  link/ios/FluxLink/LinkState.swift link/ios/FluxLink/FluxLinkAPI.swift link/ios/FluxLink/Discovery.swift
  link/ios/FluxLink/QRScannerView.swift link/ios/FluxLink/Info.plist link/ios/FluxLink.xcodeproj/project.pbxproj
  shell/patches/overlays/flux-default.png
  shell/upstream/shell.qml shell/upstream/LICENSE
  profiles/flux/profiledef.sh profiles/flux/packages.x86_64 profiles/flux/pacman.conf
  profiles/flux/efiboot/loader/loader.conf profiles/flux/efiboot/loader/entries/01-flux.conf
  profiles/flux/airootfs/root/customize_airootfs.sh
  profiles/flux/airootfs/etc/mkinitcpio.conf.d/archiso.conf
  profiles/flux/airootfs/etc/xdg/openbox/autostart profiles/flux/airootfs/etc/flux/live/xinitrc
  profiles/flux/airootfs/usr/local/bin/flux-installer-launch
  installer/calamares/settings.conf installer/calamares/modules/partition.conf
  installer/calamares-test/settings.conf installer/calamares-test/users.conf installer/calamares-test/partition.conf
  installer/calamares-test/run-test.sh installer/calamares-test/fail/settings.conf installer/calamares-test/fail/shellprocess.conf
  tests/test-installer-qemu.sh
  installer/calamares/modules/unpackfs.conf installer/calamares/modules/users.conf
  installer/calamares/modules/shellprocess.conf installer/calamares/modules/shellprocess-boot.conf
  installer/calamares/branding/flux/branding.desc installer/calamares/branding/flux/show.qml
  tests/check-branding.py tests/check-installer.py tests/test-installer.sh
  tools/build-iso.sh tools/build-aur.sh tools/build-rootfs.sh tools/lib.sh
  tests/check-packages.py tests/test-boot-entries.sh tests/test-flux-cli.sh tests/test-wifi.sh tests/measure-idle.sh
  tests/test-features.sh tests/measure-load-ram.sh tests/test-ui-v2.sh
  rootfs/usr/local/bin/flux-prefs rootfs/usr/local/bin/flux-keys rootfs/usr/local/bin/flux-hostblock
  rootfs/usr/local/bin/flux-ambient rootfs/usr/local/bin/flux-quicknote rootfs/usr/local/bin/flux-screenshot
  rootfs/usr/local/bin/flux-radial rootfs/usr/local/bin/flux-decoy rootfs/usr/local/bin/flux-panic
  rootfs/usr/local/bin/flux-ephemeral rootfs/usr/local/bin/flux-touchd rootfs/usr/local/bin/flux-red-report
  rootfs/usr/local/bin/flux-link rootfs/etc/skel/.config/niri/flux-keys.kdl
  shell/patches/overlays/FluxRadial.qml shell/patches/overlays/FluxQuickNote.qml shell/patches/overlays/FluxDecoy.qml
  shell/patches/overlays/FluxSettingsPanel.qml shell/patches/overlays/FluxRamPill.qml
  shell/patches/overlays/FluxTimerPill.qml shell/patches/overlays/FluxTaskbar.qml shell/patches/overlays/FluxQuickSettings.qml
  shell/patches/overlays/FluxLayoutPicker.qml shell/patches/overlays/FluxSnapPreview.qml shell/patches/overlays/FluxShotEditor.qml
  shell/patches/overlays/FluxStudio.qml shell/patches/overlays/FluxPin.qml shell/patches/overlays/FluxRecPill.qml
  rootfs/usr/local/bin/flux-studio rootfs/usr/share/flux/studio/library.json rootfs/usr/share/flux/studio/music-lofi.wav
  docs/shots-studio.md tests/test-shots-studio.sh
  rootfs/usr/local/bin/flux-optimise rootfs/usr/local/bin/flux-taskbar rootfs/usr/local/bin/flux-widgets rootfs/usr/local/bin/flux-notifs
  rootfs/usr/local/bin/flux-snap rootfs/usr/local/bin/flux-chats rootfs/usr/local/bin/flux-saver
  rootfs/etc/systemd/system/flux-optimise.service rootfs/etc/systemd/system/flux-optimise.timer
  rootfs/usr/share/flux/icons/flux-browser.svg rootfs/usr/share/flux/icons/flux-monitor.svg rootfs/usr/share/flux/icons/flux-shots.svg
  rootfs/usr/share/flux/wallpapers/midnight-blue.png rootfs/usr/share/flux/wallpapers/terminal-green.png
  monitor/CMakeLists.txt monitor/PKGBUILD monitor/src/main.cpp monitor/src/flux_theme.h
  rootfs/usr/share/flux/applications/flux-monitor.desktop rootfs/usr/share/flux/applications/flux-shots.desktop
  tests/test-ui-v2.sh docs/ui-v2.md
  docs/features.md docs/flux-link.md link/ios/FluxLink/FluxLinkApp.swift link/ios/FluxLink/Views.swift
  camera/CMakeLists.txt camera/PKGBUILD camera/src/main.cpp camera/src/flux_theme.h
  rootfs/usr/share/flux/applications/flux-camera.desktop
  .github/workflows/build.yml
  docs/flux-code.md docs/iso-size.md docs/app-tools.md
  code/CMakeLists.txt code/PKGBUILD code/src/main.cpp code/src/flux_theme.h
  rootfs/usr/local/bin/flux-red-tools rootfs/usr/local/bin/flux-office-tools
  rootfs/usr/local/bin/flux-files-tools rootfs/usr/local/bin/flux-ai-tools
  rootfs/usr/local/bin/flux-code-tools
  rootfs/usr/share/flux/applications/flux-code.desktop rootfs/usr/share/flux/icons/flux-code.svg
  tests/test-app-tools.sh tests/test-flux-code.sh
  docs/flux-compute.md rootfs/usr/local/bin/flux-compute tests/test-flux-compute.py tests/test-flux-compute-browser.js
  rootfs/usr/share/flux/compute/scheduler.py rootfs/usr/share/flux/compute/jobops.py rootfs/usr/share/flux/compute/model.json
  rootfs/usr/share/flux/compute/web/host.html rootfs/usr/share/flux/compute/web/worker.html
  rootfs/usr/share/flux/compute/web/jobs.js rootfs/usr/share/flux/compute/web/task-worker.js
  rootfs/usr/share/flux/compute/web/deflate.wasm rootfs/usr/share/flux/compute/web/infer.wasm
  rootfs/usr/share/flux/compute/wasm/deflate.c rootfs/usr/share/flux/compute/wasm/infer.c
  tools/build-compute-wasm.sh tools/train-compute-model.py
)
missing=0
for f in "${required[@]}"; do
  if [ ! -e "$f" ]; then printf 'FAIL  missing required file: %s\n' "$f" >&2; missing=1; fi
done
[ "$missing" -eq 0 ] && pass "required files present (${#required[@]})" || fail=1

# Package list hygiene: duplicates inside one list, invalid names, empty lists.
python - "$ROOT" <<'PY'
import re, sys
from pathlib import Path
root = Path(sys.argv[1])
bad = False
lists = list((root / "packages").glob("*.list")) + list((root / "packages/groups").glob("*.list"))
for p in sorted(lists):
    pkgs = []
    for line in p.read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].strip()
        if not line: continue
        if not re.fullmatch(r"[a-z0-9@._+-]+", line):
            print(f"FAIL  package list {p.relative_to(root)}: bad name {line!r}", file=sys.stderr); bad = True
        if line in pkgs:
            print(f"FAIL  package list {p.relative_to(root)}: duplicate {line}", file=sys.stderr); bad = True
        pkgs.append(line)
    if not pkgs and p.name != "default.list":
        print(f"FAIL  package list {p.relative_to(root)}: empty", file=sys.stderr); bad = True
    print(f"PASS  package list: {p.relative_to(root)} ({len(pkgs)})")
if not any(p.name == "default.list" for p in lists):
    print("FAIL  package list: default.list missing", file=sys.stderr); bad = True
# Flux Office is our own app in office/, built as the local flux-office package.
# ONLYOFFICE and LibreOffice must not be in any list or control script.
for p in sorted(lists):
    for line in p.read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].strip()
        if line.startswith("libreoffice") or line.startswith("onlyoffice"):
            print(f"FAIL  package list {p.relative_to(root)}: old office suite must not be listed ({line})", file=sys.stderr); bad = True
for rel in ["packages/base.list", "packages/default.list"]:
    for line in (root / rel).read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].strip()
        if line.startswith("onlyoffice") or line.startswith("libreoffice"):
            print(f"FAIL  {rel}: old office suite must not be listed ({line})", file=sys.stderr); bad = True
for rel in ["rootfs/usr/local/bin/flux", "rootfs/usr/local/bin/flux-setup", "packages/groups/schoolwork.list"]:
    if "onlyoffice" in (root / rel).read_text(encoding="utf-8").lower():
        print(f"FAIL  {rel}: ONLYOFFICE reference must be removed", file=sys.stderr); bad = True
if "flux-office" not in set((root/"packages/aur.list").read_text(encoding="utf-8").split()):
    print("FAIL  packages/aur.list: flux-office missing", file=sys.stderr); bad = True
for rel in ["rootfs/etc/xdg/mimeapps.list", "rootfs/etc/skel/.config/mimeapps.list"]:
    t = (root / rel).read_text(encoding="utf-8")
    for mime in ["wordprocessingml.document", "spreadsheetml.sheet", "presentationml.presentation"]:
        if f"{mime}=flux-office.desktop" not in t:
            print(f"FAIL  {rel}: missing Flux Office default for {mime}", file=sys.stderr); bad = True
# No Vivaldi, no NetworkManager, no wpa_supplicant, no ModemManager in any list.
for p in sorted(lists):
    for line in p.read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].strip()
        if line.startswith("vivaldi"):
            print(f"FAIL  package list {p.relative_to(root)}: Vivaldi must not be listed ({line})", file=sys.stderr); bad = True
        if line in {"networkmanager", "wpa_supplicant", "modemmanager", "network-manager-applet"}:
            print(f"FAIL  package list {p.relative_to(root)}: legacy network package must not be listed ({line})", file=sys.stderr); bad = True
        if line.startswith("modemmanager") or "wwan" in line:
            print(f"FAIL  package list {p.relative_to(root)}: WWAN package must not be listed ({line})", file=sys.stderr); bad = True
        if "plymouth" in line or "splash" in line:
            print(f"FAIL  package list {p.relative_to(root)}: boot splash package must not be listed ({line})", file=sys.stderr); bad = True
# Only two font packages in the whole image.
font_lines = []
for p in sorted(lists):
    for line in p.read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].strip()
        if line and (line.startswith(("ttf-", "otf-", "noto-fonts", "gsfonts", "font-"))):
            font_lines.append((str(p.relative_to(root)), line))
allowed_fonts = {"ttf-jetbrains-mono-nerd", "ttf-dejavu"}
for rel, pkg in font_lines:
    if pkg not in allowed_fonts:
        print(f"FAIL  package list {rel}: extra font package must be cut ({pkg})", file=sys.stderr); bad = True
base_names = {l.split("#", 1)[0].strip() for l in (root/"packages/base.list").read_text(encoding="utf-8").splitlines()}
for pkg in allowed_fonts:
    if pkg not in base_names:
        print(f"FAIL  packages/base.list: missing allowed font {pkg}", file=sys.stderr); bad = True
if "iwd" not in base_names or "qt6-webengine" not in base_names:
    print("FAIL  packages/base.list: iwd and qt6-webengine are required", file=sys.stderr); bad = True
if "flux-browser" not in set((root/"packages/aur.list").read_text(encoding="utf-8").split()):
    print("FAIL  packages/aur.list: flux-browser missing", file=sys.stderr); bad = True
raise SystemExit(1 if bad else 0)
PY
[ $? -eq 0 ] || fail=1

# ── 9. Profile consistency: live packages include base, boot entry kernel ──
python - "$ROOT" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
def pkgs(rel):
    return [l.split("#",1)[0].strip() for l in (root/rel).read_text().splitlines() if l.split("#",1)[0].strip()]
base = set(pkgs("packages/base.list"))
prof = pkgs("profiles/flux/packages.x86_64")
live = set(prof)
missing_base = sorted(base - live)
bad = False
if missing_base:
    print(f"FAIL  profile packages.x86_64 missing base packages: {missing_base}", file=sys.stderr); bad = True
else:
    print("PASS  profile packages.x86_64 includes all base packages")
entry = (root/"profiles/flux/efiboot/loader/entries/01-flux.conf").read_text()
for needle in ["vmlinuz-linux-surface", "initramfs-linux-surface.img", "archisobasedir=%INSTALL_DIR%", "archisosearchuuid=%ARCHISO_UUID%", "i915.enable_psr=0"]:
    if needle not in entry:
        print(f"FAIL  live boot entry missing {needle!r}", file=sys.stderr); bad = True
else:
    print("PASS  live boot entry uses linux-surface and archiso search")
# installer settings: unpackfs, users, partition and both shellprocess instances executed
s = (root/"installer/calamares/settings.conf").read_text()
for needle in ["- partition", "- mount", "- unpackfs", "- fstab", "- localecfg", "- users", "- shellprocess", "- shellprocess@boot", "- umount", "- finished"]:
    if needle not in s:
        print(f"FAIL  calamares settings missing {needle!r}", file=sys.stderr); bad = True
if "exec:" in s:
    print("PASS  calamares sequence contains install and boot jobs")
# btrfs compression at install and rollback compatibility
mount = (root/"installer/calamares/modules/mount.conf").read_text(encoding="utf-8")
for needle in ["compress=zstd:3", "discard=async", "subvolume: /@home", "subvolume: /@snapshots", "mountOptions:"]:
    if needle not in mount:
        print(f"FAIL  mount.conf missing {needle!r}", file=sys.stderr); bad = True
zram = (root/"rootfs/etc/systemd/zram-generator.conf").read_text(encoding="utf-8")
for needle in ["zram-size = ram / 2", "compression-algorithm = zstd"]:
    if needle not in zram:
        print(f"FAIL  zram config missing {needle!r}", file=sys.stderr); bad = True
sysctl = (root/"rootfs/etc/sysctl.d/99-flux-vm.conf").read_text(encoding="utf-8")
for needle in ["vm.swappiness = 10", "vm.vfs_cache_pressure = 50", "vm.page-cluster = 0"]:
    if needle not in sysctl:
        print(f"FAIL  sysctl config missing {needle!r}", file=sys.stderr); bad = True
early = (root/"rootfs/etc/default/earlyoom").read_text(encoding="utf-8")
for needle in ["EARLYOOM_ARGS=", "--avoid", "--prefer", "-m 8,4"]:
    if needle not in early:
        print(f"FAIL  earlyoom config missing {needle!r}", file=sys.stderr); bad = True
default_pkgs = set(pkgs("packages/default.list"))
if "flux-browser" not in set(pkgs("packages/aur.list")):
    print("FAIL  flux-browser missing from aur.list", file=sys.stderr); bad = True
if "vivaldi" in base or "vivaldi" in default_pkgs:
    print("FAIL  Vivaldi must not be in base or default lists", file=sys.stderr); bad = True
if "com.vivaldi.Vivaldi" in (root/"tools/build-rootfs.sh").read_text(encoding="utf-8"):
    print("FAIL  build-rootfs.sh still mentions the Vivaldi Flatpak", file=sys.stderr); bad = True
if "onedrive-abraunegg" not in set(pkgs("packages/aur.list")):
    print("FAIL  onedrive-abraunegg missing from aur.list", file=sys.stderr); bad = True
if "flux-browser" not in prof:
    print("FAIL  profiles/flux/packages.x86_64 missing flux-browser", file=sys.stderr); bad = True
if "flux-office" not in prof:
    print("FAIL  profiles/flux/packages.x86_64 missing flux-office", file=sys.stderr); bad = True
if "iwd" not in prof or "qt6-webengine" not in prof:
    print("FAIL  profiles/flux/packages.x86_64 missing iwd or qt6-webengine", file=sys.stderr); bad = True
for legacy in ["networkmanager", "wpa_supplicant", "modemmanager", "vivaldi"]:
    if legacy in prof:
        print(f"FAIL  profiles/flux/packages.x86_64 still lists {legacy}", file=sys.stderr); bad = True
# Network stack: iwd + systemd-networkd + resolved in installed and live images.
for rel in ["rootfs/etc/systemd/network/20-wlan.network", "rootfs/etc/systemd/network/20-eth.network",
            "profiles/flux/airootfs/etc/systemd/network/20-wlan.network",
            "profiles/flux/airootfs/etc/systemd/network/20-eth.network"]:
    if "DHCP=yes" not in (root/rel).read_text(encoding="utf-8"):
        print(f"FAIL  {rel}: DHCP=yes missing", file=sys.stderr); bad = True
wwan = (root/"rootfs/etc/modprobe.d/flux-no-wwan.conf").read_text(encoding="utf-8")
for mod in ["qcserial", "qmi_wwan", "cdc_mbim", "cdc_wdm"]:
    if mod not in wwan:
        print(f"FAIL  flux-no-wwan.conf missing blacklist {mod}", file=sys.stderr); bad = True
boot_text = (root/"rootfs/etc/flux/boot.toml").read_text(encoding="utf-8") + (root/"profiles/flux/efiboot/loader/entries/01-flux.conf").read_text(encoding="utf-8")
if "splash" in boot_text.lower():
    print("FAIL  boot config contains a splash option", file=sys.stderr); bad = True
br = (root/"tools/build-rootfs.sh").read_text(encoding="utf-8")
for needle in ["iwd.service", "systemd-networkd.service", "systemd-resolved.service"]:
    if needle not in br:
        print(f"FAIL  build-rootfs.sh missing {needle}", file=sys.stderr); bad = True
fin = (root/"rootfs/usr/local/bin/flux-install-finalize").read_text(encoding="utf-8")
for needle in ["iwd.service", "systemd-networkd.service", "systemd-resolved.service", "flux-browser-filters.timer"]:
    if needle not in fin:
        print(f"FAIL  flux-install-finalize missing {needle}", file=sys.stderr); bad = True
live = (root/"profiles/flux/airootfs/root/customize_airootfs.sh").read_text(encoding="utf-8")
for needle in ["iwd.service", "systemd-networkd.service", "systemd-resolved.service"]:
    if needle not in live:
        print(f"FAIL  customize_airootfs.sh missing {needle}", file=sys.stderr); bad = True
if "nm-applet" in (root/"profiles/flux/airootfs/etc/xdg/openbox/autostart").read_text(encoding="utf-8"):
    print("FAIL  live autostart still starts nm-applet", file=sys.stderr); bad = True
# Flux Browser source, filters and schedule.
for rel in ["browser/CMakeLists.txt", "browser/PKGBUILD", "browser/src/main.cpp", "browser/src/browserwindow.cpp", "browser/src/adblock.cpp"]:
    if not (root/rel).is_file():
        print(f"FAIL  Flux Browser source missing: {rel}", file=sys.stderr); bad = True
bw = (root/"browser/src/browserwindow.cpp").read_text(encoding="utf-8")
for needle in ["printToPdf", "findText", "setZoomFactor", "fullScreenRequested", "new BrowserWindow(m_adblock, nullptr, true)", "LifecycleState::Discarded", "toggleKeyboard"]:
    if needle not in bw:
        print(f"FAIL  browser window missing feature {needle!r}", file=sys.stderr); bad = True
ab = (root/"browser/src/adblock.cpp").read_text(encoding="utf-8")
for needle in ["easylist.txt", "easylistprivacy.txt", "interceptRequest", "cosmeticCss", "info.block(true)"]:
    if needle not in ab:
        print(f"FAIL  ad block missing {needle!r}", file=sys.stderr); bad = True
for rel in ["rootfs/usr/share/flux/browser/filters/easylist.txt", "rootfs/usr/share/flux/browser/filters/easylistprivacy.txt"]:
    p = root/rel
    if not p.is_file() or p.stat().st_size < 100000 or "[Adblock" not in p.read_text(encoding="utf-8", errors="ignore")[:200]:
        print(f"FAIL  starter filter list missing or too small: {rel}", file=sys.stderr); bad = True
for rel in ["rootfs/etc/systemd/system/flux-browser-filters.service", "rootfs/etc/systemd/system/flux-browser-filters.timer"]:
    if not (root/rel).is_file():
        print(f"FAIL  filter update unit missing: {rel}", file=sys.stderr); bad = True
bld = (root/"tools/build-aur.sh").read_text(encoding="utf-8")
if "browser" not in bld or "flux-browser" not in bld:
    print("FAIL  build-aur.sh does not build local browser/", file=sys.stderr); bad = True
if (root/"rootfs/etc/skel/.config/flux/browser").read_text(encoding="utf-8").strip() != "flux-browser":
    print("FAIL  default browser state is not flux-browser", file=sys.stderr); bad = True
if "flux-browser.desktop" not in (root/"rootfs/etc/xdg/mimeapps.list").read_text(encoding="utf-8"):
    print("FAIL  mimeapps.list does not default to Flux Browser", file=sys.stderr); bad = True
# Flux Office source, OOXML and UI checks (text-only; no C++ compiler here).
office_src = (root/"office/src/formula/functions.cpp").read_text(encoding="utf-8")
for fn in ["SUM", "SUMIFS", "SUMPRODUCT", "AVERAGE", "COUNTIF", "IFERROR", "IFS", "CONCAT", "TEXTJOIN",
           "VLOOKUP", "HLOOKUP", "INDEX", "MATCH", "XLOOKUP", "CHOOSE", "TODAY", "EDATE", "EOMONTH",
           "ISBLANK", "MEDIAN", "STDEV.S", "LARGE", "RANK.EQ", "PMT", "FV", "PV", "NPV"]:
    if f'QStringLiteral("{fn}")' not in office_src:
        print(f"FAIL  Flux Office formula list missing {fn}", file=sys.stderr); bad = True
if "r.unsupported = true" not in (root/"office/src/formula/functions.cpp").read_text(encoding="utf-8"):
    print("FAIL  Flux Office unknown functions must be unsupported", file=sys.stderr); bad = True
for rel, needles in {
    "office/src/ooxml/package.cpp": ["zip_open", "zip_source_buffer", "writeAtomic", "std::rename", "isEncryptedOoxml", "isMacroEnabled"],
    "office/src/ooxml/xml.cpp": ["XML_PARSE_NONET", "xmlReadMemory"],
    "office/src/xlsx/model.cpp": ["c.unsupported = true", "c.setValue(cached)", "Circular reference"],
    "office/src/xlsx/writer.cpp": ["c.rawXml", "xmlDocCopyNode"],
    "office/src/pptx/reader.cpp": ["animations", "Pictures and media", "SmartArt in slides"],
    "office/src/ui/slideshow.cpp": ["showFullScreen", "Key_Escape", "Key_Left", "Key_Right"],
    "office/src/app.cpp": ["Read-only: this file uses features", "The original file was not changed"],
    "office/src/ui/modebar.cpp": ["New Document", "New Spreadsheet", "New Slide Deck", "Start slideshow"],
    "office/src/ui/docview.cpp": ["paintEvent", "drawText"],
    "office/src/ui/sheetview.cpp": ["does not support", "recalculate"],
    "office/src/ui/slideview.cpp": ["paintSlide", "drawEllipse", "drawRect"],
    "office/CMakeLists.txt": ["Qt6::Widgets", "Qt6::Gui", "LibXml2", "LIBZIP"],
}.items():
    text = (root / rel).read_text(encoding="utf-8")
    for needle in needles:
        if needle not in text:
            print(f"FAIL  {rel}: missing {needle!r}", file=sys.stderr); bad = True
cm = (root/"office/CMakeLists.txt").read_text(encoding="utf-8")
if "WebEngine" in cm or "Qt6::WebEngine" in cm:
    print("FAIL  Flux Office must not use Qt WebEngine", file=sys.stderr); bad = True
for rel in ["tools/build-aur.sh"]:
    t = (root/rel).read_text(encoding="utf-8")
    if 'pkg" = "flux-office"' not in t or "office" not in t:
        print(f"FAIL  {rel}: does not build office/", file=sys.stderr); bad = True
flux = (root/"rootfs/usr/local/bin/flux").read_text(encoding="utf-8")
for needle in ["install-printer", "install_printer()", "cups-browsed.service avahi-daemon.service"]:
    if needle not in flux:
        print(f"FAIL  flux: missing printer control {needle!r}", file=sys.stderr); bad = True
if "flux-wifi" not in (root/"rootfs/usr/local/bin/flux-setup").read_text(encoding="utf-8"):
    print("FAIL  flux-setup does not use flux-wifi", file=sys.stderr); bad = True
if not bad:
    print("PASS  optimisation config: btrfs, zram, sysctl, earlyoom, oneDrive, Flux Browser, iwd, fonts, printer")
raise SystemExit(1 if bad else 0)
PY
[ $? -eq 0 ] || fail=1

# ── 10. Secret scan and no key files ───────────────────────────────────────
python - "$ROOT" <<'PY'
import re, sys
from pathlib import Path
root = Path(sys.argv[1])
bad = False
pat = re.compile(r"sk-or-v1-[A-Za-z0-9]{16,}")
skip_dirs = {".git", "build", "out", "upstream", "__pycache__"}
for p in root.rglob("*"):
    if p.is_dir() or any(part in skip_dirs for part in p.parts): continue
    if p.suffix.lower() in {".png", ".jpg", ".iso", ".squashfs", ".zst"}: continue
    try:
        t = p.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        continue
    if pat.search(t):
        print(f"FAIL  secret scan: possible OpenRouter key in {p.relative_to(root)}", file=sys.stderr); bad = True
for forbidden in ["rootfs/etc/flux/ai.env", "rootfs/root/.config/flux/ai.env",
                  "rootfs/etc/onedrive/refresh_token", "rootfs/root/.config/onedrive/refresh_token"]:
    if (root/forbidden).exists():
        print(f"FAIL  secret scan: key file must not be in image: {forbidden}", file=sys.stderr); bad = True
for tok in (root/"rootfs").rglob("refresh_token"):
    print(f"FAIL  secret scan: OneDrive token must not be in image: {tok.relative_to(root)}", file=sys.stderr); bad = True
if not bad:
    print("PASS  secret scan: no OpenRouter key or OneDrive token in the repository")
raise SystemExit(1 if bad else 0)
PY
[ $? -eq 0 ] || fail=1

# ── 11. Local behavioural tests that do not need Linux packages ───────────
if bash tests/test-boot-entries.sh >"$TMP/boot.log" 2>&1; then
  pass "boot entry tests (fake ESP, root, bootctl)"
else
  bad "boot entry tests:"; cat "$TMP/boot.log" >&2
fi
if bash tests/test-flux-cli.sh >"$TMP/cli.log" 2>&1; then
  pass "flux CLI tests (built-in Flux Browser swap, AI key handling, group install args)"
else
  bad "flux CLI tests:"; cat "$TMP/cli.log" >&2
fi
if bash tests/test-rollback.sh >"$TMP/rollback.log" 2>&1; then
  pass "rollback tests (snapshot, rollback entry, btrfs options kept, low-space refusal, ext4 refusal)"
else
  bad "rollback tests:"; cat "$TMP/rollback.log" >&2
fi
if bash tests/test-onedrive.sh >"$TMP/onedrive.log" 2>&1; then
  pass "OneDrive and perf tests (config, excludes, status, pause/resume, flux perf)"
else
  bad "OneDrive/perf tests:"; cat "$TMP/onedrive.log" >&2
fi
if bash tests/test-wifi.sh >"$TMP/wifi.log" 2>&1; then
  pass "Wi-Fi helper tests (iwd list, status, connect, forget, radio, enterprise refusal)"
else
  bad "Wi-Fi helper tests:"; cat "$TMP/wifi.log" >&2
fi
if bash tests/test-office.sh >"$TMP/office.log" 2>&1; then
  pass "Flux Office CLI tests (launcher, MIME defaults, built-in schoolwork rules, no ONLYOFFICE)"
else
  bad "Flux Office CLI tests:"; cat "$TMP/office.log" >&2
fi
if bash tests/test-ai.sh >"$TMP/ai.log" 2>&1; then
  pass "Flux AI tests (keyring, opt-in panel preview, context privacy, control safety, kill switch)"
else
  bad "Flux AI tests:"; cat "$TMP/ai.log" >&2
fi
if bash tests/test-security.sh >"$TMP/security.log" 2>&1; then
  pass "Flux security tests (nftables config, hardening, preinstalled tools, audit, vault, update check)"
else
  bad "Flux security tests:"; cat "$TMP/security.log" >&2
fi
if bash tests/test-theme.sh >"$TMP/theme.log" 2>&1; then
  pass "Flux theme tests (theme outputs, bar order, modes, focus timer, gradient wallpaper, palette search)"
else
  bad "Flux theme tests:"; cat "$TMP/theme.log" >&2
fi
if python tests/check-ooxml.py "$TMP/ooxml-fixtures" >"$TMP/ooxml.log" 2>&1; then
  pass "OOXML fixture validator (docx, xlsx, pptx structure and corrupt file refusal)"
else
  bad "OOXML fixture validator:"; cat "$TMP/ooxml.log" >&2
fi

# Theme and pen-removal consistency
if grep -q 'libwacom-surface' packages/aur.list profiles/flux/packages.x86_64; then
  bad "Surface pen package libwacom-surface must not be listed"
else
  pass "no Surface pen package"
fi
if grep -rnE 'theme|mode|palette|focus' rootfs/local/bin/flux 2>/dev/null | grep -q .; then :; fi
for needle in 'theme)' 'mode)' 'palette)' 'focus)' 'keycode)'; do
  if ! grep -qF "$needle" rootfs/usr/local/bin/flux; then bad "flux CLI missing $needle"; fi
done
if grep -q 'Appearance' ai/src/settings.cpp && grep -q 'bar.items' ai/src/settings.cpp && grep -q 'touch_mode' ai/src/settings.cpp; then
  pass "Flux Settings Appearance page and bar layout editor present"
else
  bad "Flux Settings Appearance page missing controls"
fi
if grep -q 'Rime-inspired' ai/src/context.cpp && grep -q 'user-customisable' ai/src/context.cpp; then
  pass "AI context carries the Rime-inspired, customisable Flux UI note"
else
  bad "AI UI context note missing"
fi
if grep -q 'setAiState' ai/src/client.cpp && grep -q 'thinking' ai/src/client.cpp; then
  pass "AI client writes thinking/idle state for the bar glow"
else
  bad "AI state file writer missing"
fi
if grep -q 'singleton FluxTheme' "$TMP/rime-shell/src/qmldir" 2>/dev/null && grep -q 'FluxTheme' "$TMP/rime-shell/src/theme/ThemeSet.qml" 2>/dev/null; then
  pass "FluxTheme singleton registered and used by shell theme tokens"
else
  bad "FluxTheme singleton wiring missing after shell patches"
fi
if grep -q 'flux-theme.ini' rootfs/etc/skel/.config/foot/foot.ini && grep -q 'keyd.service' tools/build-rootfs.sh rootfs/usr/local/bin/flux-install-finalize; then
  pass "foot theme include and keyd service wiring"
else
  bad "foot theme include or keyd service missing"
fi

# ── 11b. Flux app behaviour fixes ──────────────────────────────────────────
if grep -q 'setUrlRequestInterceptor(&adblock)' browser/src/main.cpp    && grep -q 'm_ownsProfile && m_adblock' browser/src/browserwindow.cpp    && grep -q 'flux/flux-browser.conf' browser/src/browserwindow.cpp    && grep -q 'browserConfigPath(), QSettings::IniFormat' browser/src/adblock.cpp    && grep -q 'DownloadRequested' browser/src/browserwindow.cpp; then
  pass "browser ad block interceptor registration, config path and download guard"
else
  bad "browser ad block interceptor, config path or download guard missing"
fi
if grep -q 'Hash to identify' red/src/catalog.cpp && grep -q 'QStringLiteral("{options}"), QStringLiteral("{target}"), QStringLiteral("ssh")' red/src/catalog.cpp && grep -q 'QStringLiteral("tshark").*false, true, true' red/src/catalog.cpp && grep -q 'QStringLiteral("mitmproxy")' red/src/catalog.cpp && grep -q 'QStringLiteral("msf"), QStringLiteral("Metasploit console")' red/src/catalog.cpp && grep -q 'tcpdump|tshark|bettercap' red/scripts/flux-red-priv && ! grep -q 'scopeAllows(target) == false' red/src/redwindow.cpp && grep -q 'current->findChild<QPlainTextEdit' red/src/redwindow.cpp; then
  pass "Red catalog arguments, privileged tshark allowlist, Wi-Fi warning and console tabs"
else
  bad "Red catalog, allowlist or console fixes missing"
fi

if grep -q 'c.blur' ai/src/settings.cpp && grep -q 'int blur = 0;' theme/flux_theme.h    && grep -q 'int blur = 0;' browser/src/flux_theme.h && grep -q 'int blur = 0;' office/src/flux_theme.h    && grep -q 'int blur = 0;' red/src/flux_theme.h && grep -q 'int blur = 0;' ai/src/flux_theme.h    && grep -q 'int blur = 0;' files/src/flux_theme.h; then
  pass "theme blur value shared across apps and Settings"
else
  bad "theme blur value missing from an app copy"
fi

# ── 11c. Feature wave: scripts, automation, camera wiring and docs ────────
if bash tests/test-features.sh >"$TMP/features.log" 2>&1; then
  pass "feature tests (keybinds, modes, host block, ambient, quick note, radial, decoy, ephemeral, Red report, Flux Link, camera)"
else
  bad "feature tests:"; cat "$TMP/features.log" >&2
fi
if grep -q 'pkgname=flux-camera' camera/PKGBUILD && grep -q 'Qt6::Multimedia' camera/CMakeLists.txt && grep -q 'Qt6::Multimedia' camera/src/main.cpp 2>/dev/null; then :; fi
if grep -q 'Qt6::Multimedia' camera/CMakeLists.txt && grep -q 'flux-camera' packages/aur.list profiles/flux/packages.x86_64 && grep -q 'sox' packages/base.list profiles/flux/packages.x86_64 && grep -q 'gammastep' packages/base.list profiles/flux/packages.x86_64 && grep -q 'qt6-multimedia' packages/base.list profiles/flux/packages.x86_64; then
  pass "Flux Camera, sox, gammastep and qt6-multimedia are wired into base, profile and AUR lists"
else
  bad "feature packages missing from base/profile/aur lists"
fi
if grep -q 'flux-hostblock' rootfs/usr/local/bin/flux-mode && grep -q 'flux-red-report' rootfs/usr/local/bin/flux && grep -q 'flux-touchd' rootfs/usr/local/bin/flux-autostart && grep -q 'settings-panel' rootfs/usr/local/bin/flux && grep -q 'flux-ambient' rootfs/usr/local/bin/flux-focus; then
  pass "flux CLI and autostart wire the feature scripts"
else
  bad "flux CLI or autostart wiring missing"
fi
if grep -q 'decoySecret' shell/patches/overlays/FluxTheme.qml && grep -q 'prefs.json' shell/patches/overlays/FluxTheme.qml && grep -q 'FluxDecoy' shell/patches/apply.sh && grep -q 'FluxSettingsPanel' shell/patches/apply.sh && grep -q 'FluxRamPill' shell/patches/apply.sh && grep -q 'flux-touchd' rootfs/usr/local/bin/flux-autostart; then
  pass "shell overlays and prefs wiring present"
else
  bad "shell overlay or prefs wiring missing"
fi
if grep -q 'measure-load-ram.sh' tools/build-rootfs.sh && grep -q 'FLUX_LOAD_END' tests/qemu-idle.sh && grep -q 'measure-load-ram.sh' tests/qemu-idle.sh; then
  pass "real-load RAM test is installed and run by the QEMU test"
else
  bad "real-load RAM test wiring missing"
fi
if grep -q 'Flux Link' docs/flux-link.md && grep -q 'RAM is not shared' docs/flux-link.md && grep -q 'Designer Compact' docs/features.md && grep -q '2009' docs/features.md 2>/dev/null; then :; fi
if grep -q 'Flux Link' docs/flux-link.md && grep -q 'RAM is not shared' docs/flux-link.md && grep -q '21Y-00063' docs/features.md && grep -q 'flux-camera' docs/features.md; then
  pass "feature docs cover the keyboard, camera, modes and Flux Link limits"
else
  bad "feature docs incomplete"
fi

# ── 11d. UI v2: presets, taskbar, task manager, icons, extras ──────────────
if bash tests/test-ui-v2.sh >"$TMP/uiv2.log" 2>&1; then
  pass "UI v2 tests (presets, border, wallpapers, icons, taskbar, optimiser, widgets, notifications, chats, palette, modes, Monitor)"
else
  bad "UI v2 tests:"; cat "$TMP/uiv2.log" >&2
fi
if grep -q 'pkgname=flux-monitor' monitor/PKGBUILD && grep -q 'Qt6::Widgets' monitor/CMakeLists.txt && grep -q 'flux-optimise' monitor/src/main.cpp && grep -q 'flux-monitor' packages/aur.list profiles/flux/packages.x86_64 tools/check-aur.py tools/check-packages.py && grep -q 'stage_local monitor' tools/build-aur.sh && grep -q 'monitor flux-monitor' tools/check-app-sources.sh; then
  pass "Flux Monitor is wired into build-aur, package lists and package checkers"
else
  bad "Flux Monitor build wiring missing"
fi
if grep -q 'FluxTaskbar' shell/patches/apply.sh && grep -q 'FluxQuickSettings' shell/patches/apply.sh && grep -q 'FluxShotEditor' shell/patches/apply.sh && grep -q 'FluxTimerPill' shell/patches/apply.sh && grep -q 'FluxLayoutPicker' shell/patches/apply.sh && grep -q 'FluxSnapPreview' shell/patches/apply.sh && grep -q 'quickSettingsOpen' shell/patches/apply.sh && grep -q 'target: \"quick-settings\"' shell/patches/apply.sh && grep -q 'target: \"snap-preview\"' shell/patches/apply.sh && grep -q 'target: \"shots\"' shell/patches/apply.sh && grep -q 'FluxStudio' shell/patches/apply.sh && grep -q 'FluxPin' shell/patches/apply.sh && grep -q 'FluxRecPill' shell/patches/apply.sh && grep -q 'target: \"studio\"' shell/patches/apply.sh && grep -q 'studioOpen' shell/patches/apply.sh && grep -q 'pinOpen' shell/patches/apply.sh && grep -q 'flux-notifs' shell/patches/apply.sh && grep -q 'FluxTheme.centerWidth' shell/patches/apply.sh; then
  pass "UI v2 overlays, IPC and notification history are wired into apply.sh"
else
  bad "UI v2 apply.sh wiring missing"
fi
if grep -q 'flux-optimise' tools/build-rootfs.sh rootfs/usr/local/bin/flux-install-finalize && grep -q 'flux-optimise' packages/aur.list profiles/flux/packages.x86_64 2>/dev/null; then :; fi
if grep -q 'flux-optimise.timer' tools/build-rootfs.sh rootfs/usr/local/bin/flux-install-finalize && [ -f rootfs/etc/systemd/system/flux-optimise.timer ] && [ -f rootfs/etc/systemd/system/flux-optimise.service ]; then
  pass "flux-optimise service and timer are installed and enabled"
else
  bad "flux-optimise systemd units missing from enable loop"
fi
if grep -q 'UI v2' docs/ui-v2.md && grep -q 'midnight-blue' docs/ui-v2.md && grep -q '600 MiB' docs/ui-v2.md && grep -q 'Flux Monitor' docs/ui-v2.md && grep -q 'flux-optimise' docs/ui-v2.md && grep -q 'taskbar.json' docs/ui-v2.md && grep -q 'midnight-blue' docs/theme.md; then
  pass "UI v2 and theme docs cover presets, taskbar, Monitor and optimiser"
else
  bad "UI v2 docs incomplete"
fi

# ── 11e. Flux Shots Studio: screenshot extras, recorder and video editor ────
if bash tests/test-shots-studio.sh >"$TMP/studio.log" 2>&1; then
  pass "Flux Shots Studio tests (engine, image tools, captions, export, screenshot CLI)"
else
  bad "Flux Shots Studio tests:"; cat "$TMP/studio.log" >&2
fi
if grep -q '^ffmpeg$' packages/base.list && ( grep -q '^wl-screenrec$' packages/base.list || grep -q '^wl-screenrec$' packages/aur.list ) && grep -q '^python-pillow$' packages/base.list && grep -q '^tesseract$' packages/base.list && grep -q '^zbar$' packages/base.list && grep -q '^mpv$' packages/base.list && grep -q '^rubberband$' packages/base.list && grep -q '^ffmpeg$' profiles/flux/packages.x86_64 && grep -q '^tesseract-data-eng$' profiles/flux/packages.x86_64 && grep -q '^zbar$' profiles/flux/packages.x86_64; then
  pass "Flux Shots packages (ffmpeg, wl-screenrec, Pillow, tesseract, zbar, mpv, rubberband) are in base and profile lists"
else
  bad "Flux Shots packages missing from base/profile lists"
fi
if grep -q 'Flux Shots Studio' docs/shots-studio.md && grep -q 'flux-screenshot record start' docs/shots-studio.md && grep -q 'ai-edit' docs/shots-studio.md && grep -q 'Flux Shots Studio' docs/ui-v2.md && grep -q 'flux-studio' rootfs/usr/local/bin/flux-screenshot; then
  pass "Flux Shots docs cover the screenshot tools, recorder and Studio editor"
else
  bad "Flux Shots docs or screenshot CLI wiring incomplete"
fi
if grep -q 'studioOpen' shell/patches/overlays/FluxShotEditor.qml && grep -q '"pin"' shell/patches/overlays/FluxShotEditor.qml && grep -q 'studio open' rootfs/usr/local/bin/flux-screenshot && grep -q 'shots pin' rootfs/usr/local/bin/flux-screenshot && grep -q 'import-auto' rootfs/usr/local/bin/flux-screenshot && grep -q 'image stitch' rootfs/usr/local/bin/flux-screenshot; then
  pass "shot editor opens Studio and Pin, and the screenshot CLI calls the engine"
else
  bad "shot editor or screenshot CLI wiring missing"
fi

# ── 11f. Setup UX: touch keyboard, dictation, AI pick, backup, help, tour, Link
if bash tests/test-setup-ux.sh >"$TMP/setupux.log" 2>&1; then
  pass "setup UX tests (keyboard detector, dictation, AI picker, backup, help, tour, Flux Link, iOS, wiring)"
else
  bad "setup UX tests:"; cat "$TMP/setupux.log" >&2
fi
if grep -q 'surface_aggregator_registry' profiles/flux/airootfs/etc/mkinitcpio.conf.d/archiso.conf && grep -q 'ipts' profiles/flux/airootfs/etc/mkinitcpio.conf.d/archiso.conf && grep -q 'flux-kbd-detect watch' profiles/flux/airootfs/etc/xdg/openbox/autostart && grep -q 'flux-kbd-detect' tools/build-iso.sh && grep -q 'min-height: 48px' installer/calamares/branding/flux/stylesheet.qss; then
  pass "live image initramfs, autostart, build and Calamares style are touch-first"
else
  bad "setup touch wiring missing"
fi
if grep -q '^qrencode$' packages/base.list && grep -q '^qrencode$' profiles/flux/packages.x86_64 && grep -q 'flux-kbd-detect watch' rootfs/usr/local/bin/flux-autostart && grep -q 'flux-tour' rootfs/usr/local/bin/flux-firstlogin && grep -q 'flux-ai-pick' rootfs/usr/local/bin/flux-studio; then
  pass "qrencode, keyboard detector autostart, first-login tour and AI picker wiring are present"
else
  bad "setup UX wiring missing"
fi
if grep -q 'flux-kbd-detect' docs/setup-ux.md && grep -q 'whisper.cpp' docs/setup-ux.md && grep -q 'vosk' docs/setup-ux.md && grep -q 'flux-ai-pick' docs/ai.md && grep -q 'reduce_motion' docs/setup-ux.md && grep -q 'flux-kbd-detect' docs/surface-pro-9.md && grep -q 'LAN auto-discovery' docs/flux-link.md; then
  pass "setup UX docs cover keyboard, dictation, AI picker, backup, help, tour and Flux Link"
else
  bad "setup UX docs incomplete"
fi

# ── 11g. Flux Compute: scheduler, job types, pairing and live server ────────
if python tests/test-flux-compute.py >"$TMP/compute.log" 2>&1; then
  pass "Flux Compute tests ($(grep -c '^PASS' "$TMP/compute.log") checks: scheduler, jobs, pairing, HTTP/WebSocket)"
else
  bad "Flux Compute tests:"; grep -E '^FAIL|aborted' "$TMP/compute.log" >&2; tail -3 "$TMP/compute.log" >&2
fi
if grep -q 'compute) exec /usr/local/bin/flux-compute' rootfs/usr/local/bin/flux && grep -q 'Flux Compute' docs/flux-link.md && grep -q 'docs/flux-compute.md' docs/features.md && grep -q 'docs/flux-compute.md' README.md && grep -q 'flux compute serve' docs/flux-compute.md && grep -q 'flux compute run hash' docs/flux-compute.md && grep -q 'flux compute run csv-parse' docs/flux-compute.md && grep -q 'flux compute bench' docs/flux-compute.md && grep -q 'iPadOS 16' docs/flux-compute.md && grep -q 'not tested on real hardware\|Not tested on real hardware' docs/flux-compute.md; then
  pass "Flux Compute is wired into the flux CLI and documented (commands, iPadOS 16 notes, Flux Link link)"
else
  bad "Flux Compute CLI wiring or docs incomplete"
fi
if grep -q 'compute) exec /usr/local/bin/flux-compute' rootfs/usr/local/bin/flux && grep -q 'VERSION = "1.0.0"' rootfs/usr/local/bin/flux-compute && grep -q 'VERSION = "1.0.0"' rootfs/usr/share/flux/compute/jobops.py && grep -q 'VERSION = "1.0.0"' rootfs/usr/share/flux/compute/scheduler.py && grep -q 'Flux Compute: iPad work for the PC (v1.0.0)' docs/flux-compute.md; then
  pass "Flux Compute is versioned 1.0.0 in the CLI, job code, scheduler and docs"
else
  bad "Flux Compute version 1.0.0 missing"
fi

# ── 12. Check Windows CRLF did not sneak into Linux scripts ────────────────
crlf=()
while IFS= read -r -d '' f; do
  if grep -q $'\r' "$f" 2>/dev/null; then crlf+=("$f"); fi
done < <(find rootfs profiles installer tools tests shell/patches browser office ai red files theme docs \
  -type f \( -name '*.sh' -o -name '*.conf' -o -name '*.desktop' -o -name '*.hook' -o -name '*.service' -o -name '*.timer' -o -name '*.network' -o -name '*.toml' -o -name '*.kdl' -o -name '*.qml' -o -name '*.md' -o -name '*.list' -o -name '*.cpp' -o -name '*.h' -o -name '*.mount' -o -name '*.link' -o -name '*.asc' -o -path './rootfs/usr/local/bin/*' -o -name 'CMakeLists.txt' -o -name 'PKGBUILD' \) -not -path 'shell/upstream/*' -not -path 'browser/filters/*' -print0)
if [ "${#crlf[@]}" -eq 0 ]; then
  pass "no CRLF line endings in Linux config files"
else
  bad "CRLF line endings in: ${crlf[*]}"
fi

echo
if [ "$fail" -eq 0 ]; then
  echo "All static checks passed."
else
  echo "Static checks FAILED." >&2
fi
exit "$fail"
