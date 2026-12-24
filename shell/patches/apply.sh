#!/usr/bin/env bash
# Apply Flux's touch, keyboard, and wallpaper changes to a copy of Rime Shell.
#
# Usage: shell/patches/apply.sh <destination>
# The destination must not exist, or must be an empty directory. The script
# copies shell/upstream there and edits only that copy. It never edits
# shell/upstream itself.
set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SELF_DIR/.." && pwd)"
UPSTREAM="$ROOT_DIR/upstream"
DEST="${1:?usage: apply.sh <destination>}"
DEST="${DEST%/}"

[ -f "$UPSTREAM/shell.qml" ] || { echo "apply.sh: missing $UPSTREAM/shell.qml" >&2; exit 1; }
if [ -e "$DEST" ] && [ -n "$(ls -A "$DEST" 2>/dev/null || true)" ]; then
  echo "apply.sh: destination exists and is not empty: $DEST" >&2
  exit 1
fi

mkdir -p "$DEST"
cp -a "$UPSTREAM/." "$DEST/"

# Flux default wallpaper replaces the first bundled Rime wallpaper.
if [ -f "$SELF_DIR/overlays/flux-default.png" ]; then
  cp -f "$SELF_DIR/overlays/flux-default.png" "$DEST/src/assets/wallpapers/rime-shell-default-0.png"
fi

# The QML keyboard component lives beside the other components.
cp -f "$SELF_DIR/overlays/FluxOnScreenKeyboard.qml" "$DEST/src/components/FluxOnScreenKeyboard.qml"
# Flux AI side panel and control badge.
cp -f "$SELF_DIR/overlays/FluxAiPanel.qml" "$DEST/src/windows/FluxAiPanel.qml"
cp -f "$SELF_DIR/overlays/FluxAiBadge.qml" "$DEST/src/components/FluxAiBadge.qml"
# Flux shared theme, cozy clock, AI button, security dot, focus bar, palette,
# AI wheel, desktop widget and themed right bar cluster.
cp -f "$SELF_DIR/overlays/FluxTheme.qml" "$DEST/src/theme/FluxTheme.qml"
cp -f "$SELF_DIR/overlays/FluxClock.qml" "$DEST/src/modules/Right/Clock.qml"
cp -f "$SELF_DIR/overlays/FluxRightContent.qml" "$DEST/src/modules/Right/RightContent.qml"
cp -f "$SELF_DIR/overlays/FluxAiButton.qml" "$DEST/src/components/FluxAiButton.qml"
cp -f "$SELF_DIR/overlays/FluxSecurityDot.qml" "$DEST/src/components/FluxSecurityDot.qml"
cp -f "$SELF_DIR/overlays/FluxFocusBar.qml" "$DEST/src/components/FluxFocusBar.qml"
cp -f "$SELF_DIR/overlays/FluxPalette.qml" "$DEST/src/windows/FluxPalette.qml"
cp -f "$SELF_DIR/overlays/FluxAiWheel.qml" "$DEST/src/windows/FluxAiWheel.qml"
cp -f "$SELF_DIR/overlays/FluxWidgets.qml" "$DEST/src/windows/FluxWidgets.qml"
cp -f "$SELF_DIR/overlays/FluxNotificationsPane.qml" "$DEST/src/popups/NotificationsPane.qml"
# Flux feature wave: radial pie, quick note, panic screen, Settings panel, RAM pill.
cp -f "$SELF_DIR/overlays/FluxRadial.qml" "$DEST/src/windows/FluxRadial.qml"
cp -f "$SELF_DIR/overlays/FluxQuickNote.qml" "$DEST/src/windows/FluxQuickNote.qml"
cp -f "$SELF_DIR/overlays/FluxDecoy.qml" "$DEST/src/windows/FluxDecoy.qml"
cp -f "$SELF_DIR/overlays/FluxSettingsPanel.qml" "$DEST/src/windows/FluxSettingsPanel.qml"
cp -f "$SELF_DIR/overlays/FluxRamPill.qml" "$DEST/src/components/FluxRamPill.qml"
# Flux UI v2: timer pill, bottom taskbar, quick settings, layouts, snap preview, shot editor.
cp -f "$SELF_DIR/overlays/FluxTimerPill.qml" "$DEST/src/modules/Right/FluxTimerPill.qml"
cp -f "$SELF_DIR/overlays/FluxTaskbar.qml" "$DEST/src/windows/FluxTaskbar.qml"
cp -f "$SELF_DIR/overlays/FluxQuickSettings.qml" "$DEST/src/windows/FluxQuickSettings.qml"
cp -f "$SELF_DIR/overlays/FluxLayoutPicker.qml" "$DEST/src/windows/FluxLayoutPicker.qml"
cp -f "$SELF_DIR/overlays/FluxSnapPreview.qml" "$DEST/src/windows/FluxSnapPreview.qml"
cp -f "$SELF_DIR/overlays/FluxShotEditor.qml" "$DEST/src/windows/FluxShotEditor.qml"
# Flux Shots Studio: video editor, pinned shot card and recording pill.
cp -f "$SELF_DIR/overlays/FluxStudio.qml" "$DEST/src/windows/FluxStudio.qml"
cp -f "$SELF_DIR/overlays/FluxPin.qml" "$DEST/src/windows/FluxPin.qml"
cp -f "$SELF_DIR/overlays/FluxRecPill.qml" "$DEST/src/components/FluxRecPill.qml"
# Flux touch keyboard overlay: Flux styled, auto-shows when no keyboard is attached.
cp -f "$SELF_DIR/overlays/FluxKeyboardOverlay.qml" "$DEST/src/windows/FluxKeyboardOverlay.qml"

python - "$DEST" <<'PY'
from pathlib import Path
import sys

dest = Path(sys.argv[1])

def patch(rel, replacements):
    p = dest / rel
    text = open(p, "r", encoding="utf-8", newline="").read()
    # Work in LF; QML does not care and diffs get simpler.
    text = text.replace("\r\n", "\n")
    for old, new in replacements:
        count = text.count(old)
        if count != 1:
            raise SystemExit(f"apply.sh: {rel}: expected 1 match, found {count} for:\n{old[:160]}")
        text = text.replace(old, new, 1)
    if "Flux" not in text and "flux" not in text:
        raise SystemExit(f"apply.sh: {rel}: patch produced no Flux marker")
    open(p, "w", encoding="utf-8", newline="\n").write(text)
    print(f"apply.sh: patched {rel}")

# ── Lock screen: in-surface keyboard, toggle, reset on each lock ────────────
patch("src/windows/Lockscreen.qml", [
    (
        'import "../components/auth"\n',
        'import "../components/auth"\nimport "../components"\n',
    ),
    (
        '        property real   shakeOffset: 0\n',
        '        property real   shakeOffset: 0\n'
        '        // Flux: touch-only unlock. The keyboard is drawn inside this\n'
        '        // lock surface; another layer-shell keyboard cannot cover it.\n'
        '        property bool   keyboardOpen: true\n',
    ),
    (
        '                    Accessible.name: surface.hasError ? surface.errorText\n'
        '                                   : (surface.capsOn ? "Caps Lock is on" : "")\n'
        '                }\n'
        '            }\n'
        '\n'
        '            // ── Error shake ──────────────────────────────────────────\n',
        '                    Accessible.name: surface.hasError ? surface.errorText\n'
        '                                   : (surface.capsOn ? "Caps Lock is on" : "")\n'
        '                }\n'
        '\n'
        '                // Flux: a visible keyboard button on the lock surface.\n'
        '                Rectangle {\n'
        '                    id: fluxKeyboardToggle\n'
        '                    anchors.horizontalCenter: parent.horizontalCenter\n'
        '                    width: 190; height: 40; radius: 20\n'
        '                    color: Qt.rgba(Theme.background.r, Theme.background.g, Theme.background.b, 0.55)\n'
        '                    border.width: 1\n'
        '                    border.color: Theme.border\n'
        '                    Text {\n'
        '                        anchors.centerIn: parent\n'
        '                        text: surface.keyboardOpen ? "Hide keyboard" : "Show keyboard"\n'
        '                        color: Theme.text\n'
        '                        font.family: "JetBrainsMono Nerd Font"\n'
        '                        font.pixelSize: theme.fs(14)\n'
        '                    }\n'
        '                    TapHandler { onTapped: surface.keyboardOpen = !surface.keyboardOpen }\n'
        '                }\n'
        '\n'
        '                // Flux: QML keys inside the lock surface.\n'
        '                FluxOnScreenKeyboard {\n'
        '                    id: fluxKeyboard\n'
        '                    anchors.horizontalCenter: parent.horizontalCenter\n'
        '                    anchors.bottom: parent.bottom\n'
        '                    anchors.bottomMargin: 12\n'
        '                    visible: surface.keyboardOpen && surface._card > 0.6\n'
        '                    opacity: surface._card\n'
        '                    target: passwordInput\n'
        '                    onSubmit: if (!surface.checking) surface.tryAuth()\n'
        '                    onDismiss: surface.keyboardOpen = false\n'
        '                }\n'
        '            }\n'
        '\n'
        '            // ── Error shake ──────────────────────────────────────────\n',
    ),
    (
        '        } else {\n'
        '            surface._takeCapture()\n'
        '            passwordInput.forceActiveFocus()\n',
        '        } else {\n'
        '            surface._takeCapture()\n'
        '            surface.keyboardOpen = true\n'
        '            passwordInput.forceActiveFocus()\n',
    ),
])

# ── IPC: keyboard toggle for the bottom-edge swipe ──────────────────────────
patch("src/state/IpcManager.qml", [
    (
        '    property var dashboardHome: IpcHandler {\n',
        '    // Flux: on-screen keyboard for the bottom-edge swipe and scripts.\n'
        '    property var keyboard: IpcHandler {\n'
        '        target: "keyboard-toggle"\n'
        '        function toggle(): string {\n'
        '            Popups.keyboardOpen = !Popups.keyboardOpen\n'
        '            return Popups.keyboardOpen ? "keyboard shown" : "keyboard hidden"\n'
        '        }\n'
        '    }\n'
        '    // Flux: FluxKeyboardOverlay show/hide/toggle (called by flux-keyboard).\n'
        '    property var keyboardOverlay: IpcHandler {\n'
        '        target: "keyboard-overlay"\n'
        '        function show(): string {\n'
        '            Popups.keyboardOpen = true\n'
        '            return "keyboard shown"\n'
        '        }\n'
        '        function hide(): string {\n'
        '            Popups.keyboardOpen = false\n'
        '            return "keyboard hidden"\n'
        '        }\n'
        '        function toggle(): string {\n'
        '            Popups.keyboardOpen = !Popups.keyboardOpen\n'
        '            return Popups.keyboardOpen ? "keyboard shown" : "keyboard hidden"\n'
        '        }\n'
        '    }\n'
        '\n'
        '    property var dashboardHome: IpcHandler {\n',
    ),
])

# ── Touch gestures on the screen edges ──────────────────────────────────────
patch("src/windows/Border.qml", [
    (
        '        width:  root.edge === "bottom" ? parent.width : root.radius\n'
        '        height: root.edge === "bottom" ? root.radius : parent.height\n',
        '        width:  root.edge === "bottom" ? parent.width : root.radius\n'
        '        // Flux: a slightly taller bottom edge so an upward swipe is easy.\n'
        '        height: root.edge === "bottom" ? Math.max(root.radius, root.theme.px(28)) : parent.height\n',
    ),
    (
        '            // Closed some other way with the pointer still here: stay quiet\n'
        '            // until it leaves, or a pointer parked at the edge reopens it.\n'
        '            Connections {\n'
        '                target: Popups\n'
        '                enabled: root.edge === "right"\n',
        '            // Flux: swipe in from the right edge opens the network panel.\n'
        '            DragHandler {\n'
        '                id: fluxRightSwipe\n'
        '                target: null\n'
        '                xAxis.enabled: true\n'
        '                yAxis.enabled: false\n'
        '                onActiveChanged: if (!active && root.edge === "right"\n'
        '                        && fluxRightSwipe.centroid.scenePressPosition.x - fluxRightSwipe.centroid.scenePosition.x > 48) {\n'
        '                    var next = !Popups.networkOpen\n'
        '                    Popups.closeAll()\n'
        '                    if (next) { Popups.networkPage = "wifi"; Popups.networkOpen = true }\n'
        '                }\n'
        '            }\n'
        '            // Closed some other way with the pointer still here: stay quiet\n'
        '            // until it leaves, or a pointer parked at the edge reopens it.\n'
        '            Connections {\n'
        '                target: Popups\n'
        '                enabled: root.edge === "right"\n',
    ),
    (
        '            TapHandler {\n'
        '                objectName: "wallpaperZone"\n'
        '                enabled: !SettingsService.declutterShell   // declutter-route: wallpaper-zone\n'
        '                onTapped: {\n'
        '                    var next = !Popups.wallpaperOpen\n'
        '                    Popups.closeAll()\n'
        '                    Popups.wallpaperOpen = next\n'
        '                }\n'
        '            }\n',
        '            TapHandler {\n'
        '                objectName: "wallpaperZone"\n'
        '                enabled: !SettingsService.declutterShell   // declutter-route: wallpaper-zone\n'
        '                onTapped: {\n'
        '                    var next = !Popups.wallpaperOpen\n'
        '                    Popups.closeAll()\n'
        '                    Popups.wallpaperOpen = next\n'
        '                }\n'
        '            }\n'
        '            // Flux: swipe up from the bottom centre toggles the keyboard.\n'
        '            DragHandler {\n'
        '                id: fluxBottomSwipe\n'
        '                target: null\n'
        '                xAxis.enabled: false\n'
        '                yAxis.enabled: true\n'
        '                onActiveChanged: if (!active\n'
        '                        && fluxBottomSwipe.centroid.scenePressPosition.y - fluxBottomSwipe.centroid.scenePosition.y > 24)\n'
        '                    IpcManager.toggleTarget("keyboard-toggle")\n'
        '            }\n',
    ),
    (
        '            TapHandler {\n'
        '                objectName: "clipboardZone"\n'
        '                enabled: !SettingsService.declutterShell   // declutter-route: clipboard-zone\n'
        '                onTapped: {\n'
        '                    var next = !Popups.clipboardOpen\n'
        '                    Popups.closeAll()\n'
        '                    Popups.clipboardOpen = next\n'
        '                }\n'
        '            }\n'
        '        }\n'
        '    }\n'
        '}\n',
        '            TapHandler {\n'
        '                objectName: "clipboardZone"\n'
        '                enabled: !SettingsService.declutterShell   // declutter-route: clipboard-zone\n'
        '                onTapped: {\n'
        '                    var next = !Popups.clipboardOpen\n'
        '                    Popups.closeAll()\n'
        '                    Popups.clipboardOpen = next\n'
        '                }\n'
        '            }\n'
        '        }\n'
        '\n'
        '        // ── Flux touch: left edge opens the power menu ───────────────\n'
        '        Item {\n'
        '            id: fluxPowerZone\n'
        '            visible: root.edge === "left"\n'
        '            anchors.fill: parent\n'
        '            TapHandler {\n'
        '                onTapped: {\n'
        '                    var next = !Popups.archMenuOpen\n'
        '                    Popups.closeAll()\n'
        '                    Popups.archMenuOpen = next\n'
        '                }\n'
        '            }\n'
        '            DragHandler {\n'
        '                id: fluxLeftSwipe\n'
        '                target: null\n'
        '                xAxis.enabled: true\n'
        '                yAxis.enabled: false\n'
        '                onActiveChanged: if (!active && root.edge === "left"\n'
        '                        && fluxLeftSwipe.centroid.scenePosition.x - fluxLeftSwipe.centroid.scenePressPosition.x > 36) {\n'
        '                    var next = !Popups.archMenuOpen\n'
        '                    Popups.closeAll()\n'
        '                    Popups.archMenuOpen = next\n'
        '                }\n'
        '            }\n'
        '        }\n'
        '\n'
        '        // ── Flux touch: bottom-left corner opens the power menu ──────\n'
        '        Item {\n'
        '            visible: root.edge === "bottom"\n'
        '            anchors.left: parent.left\n'
        '            anchors.top: parent.top\n'
        '            anchors.bottom: parent.bottom\n'
        '            width: Math.max(root.theme.px(72), root.radius * 3)\n'
        '            TapHandler {\n'
        '                onTapped: {\n'
        '                    var next = !Popups.archMenuOpen\n'
        '                    Popups.closeAll()\n'
        '                    Popups.archMenuOpen = next\n'
        '                }\n'
        '            }\n'
        '        }\n'
        '    }\n'
        '}\n',
    ),
])

# ── Centre notch: swipe down opens the dashboard ────────────────────────────
patch("src/modules/Center/CenterContent.qml", [
    (
        '\t\t\tTapHandler {\n'
        '\t\t\t\tonTapped: {\n'
        '\t\t\t\t\t// Do nothing during screen rec setup — ESC / cancel button handles it\n'
        '\t\t\t\t\tif (ShellState.screenRecord && !ScreenRecService.recording) return\n'
        '\t\t\t\t\tvar next = !Popups.dashboardOpen || Popups.dashboardScreen !== root.screenName\n'
        '\t\t\t\t\tPopups.closeAll()\n'
        '\t\t\t\t\tif (next) Popups.dashboardScreen = root.screenName\n'
        '\t\t\t\t\tPopups.dashboardOpen = next\n'
        '\t\t\t\t}\n'
        '\t\t\t}\n'
        '\t\t}\n',
        '\t\t\tTapHandler {\n'
        '\t\t\t\tonTapped: {\n'
        '\t\t\t\t\t// Do nothing during screen rec setup — ESC / cancel button handles it\n'
        '\t\t\t\t\tif (ShellState.screenRecord && !ScreenRecService.recording) return\n'
        '\t\t\t\t\tvar next = !Popups.dashboardOpen || Popups.dashboardScreen !== root.screenName\n'
        '\t\t\t\t\tPopups.closeAll()\n'
        '\t\t\t\t\tif (next) Popups.dashboardScreen = root.screenName\n'
        '\t\t\t\t\tPopups.dashboardOpen = next\n'
        '\t\t\t\t}\n'
        '\t\t\t}\n'
        '\t\t\t// Flux: swipe down on the notch opens the dashboard on touch.\n'
        '\t\t\tDragHandler {\n'
        '\t\t\t\tid: fluxNotchSwipe\n'
        '\t\t\t\ttarget: null\n'
        '\t\t\t\txAxis.enabled: false\n'
        '\t\t\t\tyAxis.enabled: true\n'
        '\t\t\t\tonActiveChanged: if (!active\n'
        '\t\t\t\t\t\t&& fluxNotchSwipe.centroid.scenePosition.y - fluxNotchSwipe.centroid.scenePressPosition.y > 24)\n'
        '\t\t\t\t\tIpcManager.toggleTarget("dashboard-home")\n'
        '\t\t\t}\n'
        '\t\t}\n',
    ),
])

# ── Extreme optimisation: no background update polling in the shell ──────────
# Rime OS's release page check runs 8 s after every login. Flux has no rime-os
# release.json and no rpm-ostree; disable the startup timer so login stays quiet.
patch("src/services/ReleaseService.qml", [
    (
        '    Timer {\n'
        '        id: startTimer\n'
        '        interval: Math.max(0, root.startDelay)\n'
        '        running: true\n'
        '        onTriggered: root.check()\n'
        '    }\n',
        '    // Flux: no Rime OS release update check on Arch. Keep the timer off.\n'
        '    Timer {\n'
        '        id: startTimer\n'
        '        interval: Math.max(0, root.startDelay)\n'
        '        running: false\n'
        '        onTriggered: root.check()\n'
        '    }\n',
    ),
])

# The update indicator re-arms a 30 s timer forever when its /run/rime-* files
# are missing, which is every Flux boot. Flux uses pacman and flux update, not
# the rime-os updater, so stop that background re-arm poll. File watches stay.
patch("src/services/UpdateStateService.qml", [
    (
        '        running: !root._statusPresent || !root._checkerPresent\n',
        '        // Flux: no update-checker re-arm polling on Arch.\n'
        '        running: false\n',
    ),
])

# ── Flux Wi-Fi: iwd instead of NetworkManager ───────────────────────────────
# The network panel keeps the same look and touch controls. Only the backend
# changes: every nmcli call goes through /usr/local/bin/flux-wifi (iwctl).
patch("src/popups/WifiTab.qml", [
    (
        '// PEAP/MSCHAPv2 profile; nmcli autoconnects it afterwards — the common\n'
        '// school/university setup. Exotic EAP configs remain available via nmtui.\n',
        '// Flux: Wi-Fi uses iwd through flux-wifi. Personal/open networks work\n'
        '// here; 802.1X enterprise profiles are managed with iwctl.\n',
    ),
    (
        '                // nmcli prints enterprise security as e.g. "WPA2 802.1X"\n',
        '                // flux-wifi reports enterprise security as "WPA2 802.1X"\n',
    ),
    (
        '    // WPA2-Enterprise (802.1X): school/university networks are almost always\n'
        '    // PEAP/MSCHAPv2. `con add` saves a profile (nmcli autoconnects it from\n'
        '    // then on), so subsequent connections are automatic. Any stale profile\n'
        '    // from a failed earlier attempt is replaced first.\n',
        '    // Flux: 802.1X enterprise profiles are managed with iwctl. The panel\n'
        '    // passes the fields to flux-wifi, which reports that it is not supported\n'
        '    // in this simple panel yet instead of pretending to connect.\n',
    ),
    (
        '    // nmtui needs a terminal: the user\'s default one, through the shell\'s one\n'
        '    // terminal launcher (src/scripts/rime-terminal.sh — xdg-terminal-exec\n'
        '    // first, then $TERMINAL and the emulators it knows, each with its own exec\n'
        '    // flag). It sends the "No terminal found" notification itself.\n'
        '    Process {\n'
        '        id: nmtuiProc\n'
        '        command: ["sh", Quickshell.shellDir + "/src/scripts/rime-terminal.sh", "nmtui"]\n',
        '    // Flux: iwctl is the interactive iwd editor. It opens in the user\'s terminal.\n'
        '    Process {\n'
        '        id: nmtuiProc\n'
        '        command: ["sh", Quickshell.shellDir + "/src/scripts/rime-terminal.sh", "iwctl"]\n',
    ),
    (
        '        command: ["bash", "-c", "nmcli radio wifi"]\n',
        '        command: ["/usr/local/bin/flux-wifi", "radio", "status"]\n',
    ),
    (
        '        radioProc.command = ["bash", "-c", "nmcli radio wifi " + (on ? "on" : "off")]\n',
        '        radioProc.command = ["/usr/local/bin/flux-wifi", "radio", on ? "on" : "off"]\n',
    ),
    (
        '        scanProc.command = ["bash", "-c",\n'
        '            "nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY dev wifi list " +\n'
        '            (rescan ? "--rescan yes" : "--rescan no") + " 2>/dev/null"]\n',
        '        scanProc.command = rescan ? ["/usr/local/bin/flux-wifi", "list", "scan"]\n'
        '                                  : ["/usr/local/bin/flux-wifi", "list"]\n',
    ),
    (
        '        actionProc.command = ["bash", "-c",\n'
        '            "nmcli con down \\"$(nmcli -t -f NAME,TYPE con show --active" +\n'
        '            " | grep \':802-11-wireless\' | head -1 | cut -d: -f1)\\" 2>/dev/null"]\n',
        '        actionProc.command = ["/usr/local/bin/flux-wifi", "disconnect"]\n',
    ),
    (
        '        actionProc.command = [\n'
        '            "bash", "-c",\n'
        '            "for uuid in $(nmcli -g UUID,TYPE connection show | awk -F: \'$2==\\"802-11-wireless\\"{print $1}\'); do " +\n'
        '            "if [ \\"$(nmcli -g 802-11-wireless.ssid connection show \\"$uuid\\" 2>/dev/null)\\" = \\"$1\\" ]; then " +\n'
        '            "nmcli connection delete \\"$uuid\\"; " +\n'
        '            "fi; done",\n'
        '            "--", ssid\n'
        '        ];\n',
        '        actionProc.command = ["/usr/local/bin/flux-wifi", "forget", ssid];\n',
    ),
    (
        '        connectProc.command = ["bash", "-c",\n'
        '            "nmcli con up id \\"$1\\" 2>&1 ||" +\n'
        '            " nmcli dev wifi connect \\"$1\\" 2>&1",\n'
        '            "--", ssid]\n',
        '        connectProc.command = ["/usr/local/bin/flux-wifi", "connect", ssid]\n',
    ),
    (
        '        passProc.command = ["bash", "-c",\n'
        '            "nmcli dev wifi connect \\"$1\\" password \\"$2\\" 2>/dev/null",\n'
        '            "--", ssid, password]\n',
        '        passProc.command = ["/usr/local/bin/flux-wifi", "connect", ssid, password]\n',
    ),
    (
        '        passProc.command = ["bash", "-c",\n'
        '            "nmcli con delete \\"$1\\" 2>/dev/null; " +\n'
        '            "nmcli con add type wifi con-name \\"$1\\" ssid \\"$1\\" -- " +\n'
        '            "wifi-sec.key-mgmt wpa-eap " +\n'
        '            "802-1x.eap peap " +\n'
        '            "802-1x.phase2-auth mschapv2 " +\n'
        '            "802-1x.identity \\"$2\\" " +\n'
        '            "802-1x.password \\"$3\\"",\n'
        '            "--", ssid, identity, password]\n',
        '        passProc.command = ["/usr/local/bin/flux-wifi", "enterprise", ssid, identity, password]\n',
    ),
])

# ── Flux AI panel, command palette, AI wheel: state and IPC ─────────────────
patch("src/state/Popups.qml", [
    (
        '    property bool cheatSheetOpen:    false\n',
        '    // Flux: AI panel, command palette and AI wheel state.\n'
        '    property bool aiPanelOpen:       false\n'
        '    property bool commandPaletteOpen: false\n'
        '    property bool aiWheelOpen:       false\n'
        '    property string aiWheelAction:   ""\n'
        '    // Flux: radial pie, quick note, panic screen and Settings panel state.\n'
        '    property bool radialOpen:         false\n'
        '    property string radialAction:     ""\n'
        '    property bool quickNoteOpen:      false\n'
        '    property bool decoyOpen:          false\n'
        '    property string decoyMode:        ""\n'
        '    property bool settingsOpen:       false\n'
        '    property string settingsTab:      ""\n'
        '    // Flux UI v2: quick settings, window layouts, snap preview and shot editor.\n'
        '    property bool quickSettingsOpen: false\n'
        '    property bool layoutsOpen:       false\n'
        '    property string snapPreviewZone: ""\n'
        '    property bool shotsOpen:         false\n'
        '    property string shotsPath:       ""\n'
        '    property bool studioOpen:        false\n'
        '    property string studioPath:      ""\n'
        '    property bool pinOpen:           false\n'
        '    property string pinPath:         ""\n'
        '    // Flux touch keyboard overlay (FluxKeyboardOverlay).\n'
        '    property bool keyboardOpen:      false\n'
        '    property bool cheatSheetOpen:    false\n',
    ),
    (
        '        cheatSheetOpen    = false\n'
        '        notificationReplyId = null\n',
        '        aiPanelOpen       = false\n'
        '        commandPaletteOpen = false\n'
        '        aiWheelOpen       = false\n'
        '        aiWheelAction     = ""\n'
        '        radialOpen        = false\n'
        '        radialAction      = ""\n'
        '        quickNoteOpen     = false\n'
        '        decoyOpen         = false\n'
        '        decoyMode         = ""\n'
        '        settingsOpen      = false\n'
        '        settingsTab       = ""\n'
        '        quickSettingsOpen = false\n'
        '        layoutsOpen       = false\n'
        '        snapPreviewZone   = ""\n'
        '        shotsOpen         = false\n'
        '        shotsPath         = ""\n'
        '        studioOpen        = false\n'
        '        studioPath        = ""\n'
        '        pinOpen           = false\n'
        '        pinPath           = ""\n'
        '        keyboardOpen      = false\n'
        '        cheatSheetOpen    = false\n'
        '        notificationReplyId = null\n',
    ),
])

patch("src/state/IpcManager.qml", [
    (
        '    property var dashboardHome: IpcHandler {\n',
        '    // Flux: side panel toggle for SUPER+SHIFT+A and the launcher.\n'
        '    property var aiPanel: IpcHandler {\n'
        '        target: "ai-panel"\n'
        '        function toggle(): string {\n'
        '            const next = !Popups.aiPanelOpen\n'
        '            Popups.closeAll()\n'
        '            Popups.aiPanelOpen = next\n'
        '            return next ? "ai panel open" : "ai panel closed"\n'
        '        }\n'
        '        function open(): string {\n'
        '            Popups.closeAll()\n'
        '            Popups.aiPanelOpen = true\n'
        '            return "ai panel open"\n'
        '        }\n'
        '        function close(): string {\n'
        '            Popups.aiPanelOpen = false\n'
        '            return "ai panel closed"\n'
        '        }\n'
        '    }\n'
        '\n'
        '    property var dashboardHome: IpcHandler {\n',
    ),
    (
        '    property var dashboardHome: IpcHandler {\n',
        '    // Flux: command palette (SUPER+Space).\n'
        '    property var commandPalette: IpcHandler {\n'
        '        target: "command-palette"\n'
        '        function toggle(): string {\n'
        '            const next = !Popups.commandPaletteOpen\n'
        '            Popups.closeAll()\n'
        '            Popups.commandPaletteOpen = next\n'
        '            return next ? "palette open" : "palette closed"\n'
        '        }\n'
        '    }\n'
        '    // Flux: AI wheel. open() shows the ring; run(action) runs one action.\n'
        '    property var aiWheel: IpcHandler {\n'
        '        target: "ai-wheel"\n'
        '        function open(): string {\n'
        '            Popups.closeAll()\n'
        '            Popups.aiWheelOpen = true\n'
        '            Popups.aiWheelAction = ""\n'
        '            return "ai wheel open"\n'
        '        }\n'
        '        function close(): string {\n'
        '            Popups.aiWheelOpen = false\n'
        '            return "ai wheel closed"\n'
        '        }\n'
        '        function run(action: string): string {\n'
        '            Popups.closeAll()\n'
        '            Popups.aiWheelOpen = true\n'
        '            Popups.aiWheelAction = action\n'
        '            return "ai wheel " + action\n'
        '        }\n'
        '    }\n'
        '    // Flux: radial pie menu (3-finger tap), quick note, panic screen and Settings panel.\n'
        '    property var radial: IpcHandler {\n'
        '        target: "radial"\n'
        '        function open(action: string): string {\n'
        '            Popups.closeAll()\n'
        '            Popups.radialAction = action\n'
        '            Popups.radialOpen = true\n'
        '            return "radial open"\n'
        '        }\n'
        '        function close(): string {\n'
        '            Popups.radialOpen = false\n'
        '            return "radial closed"\n'
        '        }\n'
        '    }\n'
        '    property var quickNote: IpcHandler {\n'
        '        target: "quick-note"\n'
        '        function toggle(): string {\n'
        '            const next = !Popups.quickNoteOpen\n'
        '            Popups.closeAll()\n'
        '            Popups.quickNoteOpen = next\n'
        '            return next ? "quick note open" : "quick note closed"\n'
        '        }\n'
        '    }\n'
        '    property var decoy: IpcHandler {\n'
        '        target: "decoy"\n'
        '        function open(mode: string): string {\n'
        '            Popups.closeAll()\n'
        '            Popups.decoyMode = mode\n'
        '            Popups.decoyOpen = true\n'
        '            return "decoy open " + mode\n'
        '        }\n'
        '        function close(): string {\n'
        '            Popups.decoyOpen = false\n'
        '            return "decoy closed"\n'
        '        }\n'
        '    }\n'
        '    property var settingsPanel: IpcHandler {\n'
        '        target: "settings-panel"\n'
        '        function toggle(): string {\n'
        '            const next = !Popups.settingsOpen\n'
        '            Popups.closeAll()\n'
        '            Popups.settingsOpen = next\n'
        '            return next ? "settings open" : "settings closed"\n'
        '        }\n'
        '        function open(tab: string): string {\n'
        '            Popups.closeAll()\n'
        '            Popups.settingsTab = tab\n'
        '            Popups.settingsOpen = true\n'
        '            return "settings open " + tab\n'
        '        }\n'
        '        function close(): string {\n'
        '            Popups.settingsOpen = false\n'
        '            return "settings closed"\n'
        '        }\n'
        '    }\n'
        '    // Flux: Do Not Disturb toggle shared with the notification panel.\n'
        '    property var fluxDnd: IpcHandler {\n'
        '        target: "flux-dnd"\n'
        '        function toggle(): string {\n'
        '            ShellState.dnd = !ShellState.dnd\n'
        '            Quickshell.execDetached(["/usr/local/bin/flux-focus", "dnd", ShellState.dnd ? "on" : "off"])\n'
        '            return ShellState.dnd ? "dnd on" : "dnd off"\n'
        '        }\n'
        '        function set(on: bool): string {\n'
        '            ShellState.dnd = on\n'
        '            Quickshell.execDetached(["/usr/local/bin/flux-focus", "dnd", on ? "on" : "off"])\n'
        '            return on ? "dnd on" : "dnd off"\n'
        '        }\n'
        '    }\n'
        '\n'
        '    property var quickSettings: IpcHandler {\n'
        '        target: "quick-settings"\n'
        '        function toggle(): string {\n'
        '            const next = !Popups.quickSettingsOpen\n'
        '            Popups.closeAll()\n'
        '            Popups.quickSettingsOpen = next\n'
        '            return next ? "quick settings open" : "quick settings closed"\n'
        '        }\n'
        '        function open(): string {\n'
        '            Popups.closeAll()\n'
        '            Popups.quickSettingsOpen = true\n'
        '            return "quick settings open"\n'
        '        }\n'
        '        function close(): string {\n'
        '            Popups.quickSettingsOpen = false\n'
        '            return "quick settings closed"\n'
        '        }\n'
        '    }\n'
        '    property var snapLayouts: IpcHandler {\n'
        '        target: "snap-layouts"\n'
        '        function toggle(): string {\n'
        '            const next = !Popups.layoutsOpen\n'
        '            Popups.closeAll()\n'
        '            Popups.layoutsOpen = next\n'
        '            return next ? "layouts open" : "layouts closed"\n'
        '        }\n'
        '        function close(): string {\n'
        '            Popups.layoutsOpen = false\n'
        '            return "layouts closed"\n'
        '        }\n'
        '    }\n'
        '    property var snapPreview: IpcHandler {\n'
        '        target: "snap-preview"\n'
        '        function show(zone: string): string {\n'
        '            Popups.snapPreviewZone = zone\n'
        '            return "snap preview " + zone\n'
        '        }\n'
        '        function hide(): string {\n'
        '            Popups.snapPreviewZone = ""\n'
        '            return "snap preview off"\n'
        '        }\n'
        '    }\n'
        '    property var shots: IpcHandler {\n'
        '        target: "shots"\n'
        '        function open(path: string): string {\n'
        '            Popups.closeAll()\n'
        '            Popups.shotsPath = path\n'
        '            Popups.shotsOpen = true\n'
        '            return "shots open " + path\n'
        '        }\n'
        '        function close(): string {\n'
        '            Popups.shotsOpen = false\n'
        '            return "shots closed"\n'
        '        }\n'
        '        function pin(path: string): string {\n'
        '            Popups.closeAll()\n'
        '            Popups.pinPath = path\n'
        '            Popups.pinOpen = true\n'
        '            return "shots pin " + path\n'
        '        }\n'
        '    }\n'
        '    property var studio: IpcHandler {\n'
        '        target: "studio"\n'
        '        function open(path: string): string {\n'
        '            Popups.closeAll()\n'
        '            Popups.studioPath = path\n'
        '            Popups.studioOpen = true\n'
        '            return "studio open " + path\n'
        '        }\n'
        '        function close(): string {\n'
        '            Popups.studioOpen = false\n'
        '            return "studio closed"\n'
        '        }\n'
        '    }\n'
        '    property var dashboardHome: IpcHandler {\n',
    ),
])

# ── Flux UI v2: taskbar on every output ─────────────────────────────────────
patch("shell.qml", [
    (
        '                        TopBar    { id: topBar;        screen: modelData }\n',
        '                        TopBar    { id: topBar;        screen: modelData }\n'
        '                        // Flux: bottom taskbar (start, icons, tray, RAM pill).\n'
        '                        FluxTaskbar { screen: modelData }\n',
    ),
])

patch("shell.qml", [
    (
        '                            CheatSheet { screen: modelData }\n'
        '                        }\n',
        '                            CheatSheet { screen: modelData }\n'
        '                        }\n'
        '\n'
        '                        // Flux: AI side panel, palette and AI wheel. Built while open only.\n'
        '                        LazyLoader {\n'
        '                            active: Popups.aiPanelOpen\n'
        '                            FluxAiPanel { screen: modelData }\n'
        '                        }\n'
        '                        LazyLoader {\n'
        '                            active: Popups.commandPaletteOpen\n'
        '                            FluxPalette { screen: modelData }\n'
        '                        }\n'
        '                        LazyLoader {\n'
        '                            active: Popups.aiWheelOpen\n'
        '                            FluxAiWheel { screen: modelData }\n'
        '                        }\n'
        '                        // Flux: radial pie, quick note, panic screen and Settings panel.\n'
        '                        LazyLoader {\n'
        '                            active: Popups.radialOpen\n'
        '                            FluxRadial { screen: modelData }\n'
        '                        }\n'
        '                        LazyLoader {\n'
        '                            active: Popups.quickNoteOpen\n'
        '                            FluxQuickNote { screen: modelData }\n'
        '                        }\n'
        '                        LazyLoader {\n'
        '                            active: Popups.decoyOpen\n'
        '                            FluxDecoy { screen: modelData }\n'
        '                        }\n'
        '                        LazyLoader {\n'
        '                            active: Popups.settingsOpen\n'
        '                            FluxSettingsPanel { screen: modelData }\n'
        '                        }\n'
        '                        // Flux desktop widgets, only while widgets are on.\n'
        '                        LazyLoader {\n'
        '                            active: FluxTheme.widgets\n'
        '                            FluxWidgets {}\n'
        '                        }\n'
        '                        // Flux UI v2: quick settings, window layouts, shot editor and snap preview.\n'
        '                        LazyLoader {\n'
        '                            active: Popups.quickSettingsOpen\n'
        '                            FluxQuickSettings { screen: modelData }\n'
        '                        }\n'
        '                        LazyLoader {\n'
        '                            active: Popups.layoutsOpen\n'
        '                            FluxLayoutPicker { screen: modelData }\n'
        '                        }\n'
        '                        LazyLoader {\n'
        '                            active: Popups.shotsOpen\n'
        '                            FluxShotEditor { screen: modelData }\n'
        '                        }\n'
        '                        LazyLoader {\n'
        '                            active: Popups.studioOpen\n'
        '                            FluxStudio { screen: modelData }\n'
        '                        }\n'
        '                        LazyLoader {\n'
        '                            active: Popups.pinOpen\n'
        '                            FluxPin { screen: modelData }\n'
        '                        }\n'
        '                        // Flux: touch keyboard overlay, only while it is shown.\n'
        '                        LazyLoader {\n'
        '                            active: Popups.keyboardOpen\n'
        '                            FluxKeyboardOverlay { screen: modelData }\n'
        '                        }\n'
        '                        FluxSnapPreview { screen: modelData }\n',
    ),
])

# ── Flux theme tokens: geometry and type follow the shared theme ────────────
patch("src/qmldir", [
    (
        'singleton Theme      theme/Theme.qml\n',
        'singleton Theme      theme/Theme.qml\nsingleton FluxTheme  theme/FluxTheme.qml\n',
    ),
])

patch("src/theme/ThemeSet.qml", [
    (
        'import QtQuick\nimport "../services"\n',
        'import QtQuick\nimport ".."\nimport "../services"\n',
    ),
    (
        '    function fs(v) {\n        return Math.max(7, Math.round(v * set.scale))\n    }\n',
        '    function fs(v) {\n        return Math.max(7, Math.round(v * set.scale * FluxTheme.fontScale * (FluxTheme.touchMode ? 1.08 : 1)))\n    }\n',
    ),
    (
        '    property int cornerRadius:  px(SettingsService.cornerRadius)\n    property int notchRadius:   px(SettingsService.notchRadius)\n    property int notchHeight:   px(SettingsService.notchHeight)\n',
        '    property int cornerRadius:  px(FluxTheme.radius)\n    property int notchRadius:   px(Math.min(FluxTheme.radius, 30))\n    property int notchHeight:   px(FluxTheme.barHeight)\n',
    ),
    (
        '    property int controlStandard:    px(32)   // buttons, inputs, row actions\n    property int controlComfortable: px(36)   // Nexus controls, toggle rows\n    property int controlProminent:   px(40)   // primary action, search field, tab bar\n',
        '    property int controlStandard:    px(FluxTheme.touchMode ? 42 : 32)   // buttons, inputs, row actions\n    property int controlComfortable: px(FluxTheme.touchMode ? 46 : 36)   // Nexus controls, toggle rows\n    property int controlProminent:   px(FluxTheme.touchMode ? 50 : 40)   // primary action, search field, tab bar\n',
    ),
    (
        '    property int hitMin:             px(32)   // the smallest target outside the bar\n',
        '    property int hitMin:             px(FluxTheme.touchMode ? 44 : 32)   // the smallest target outside the bar\n',
    ),
    (
        '    property int animDuration: SettingsService.effectiveAnim\n',
        '    property int animDuration: FluxTheme.animation ? SettingsService.effectiveAnim : 0\n',
    ),
])

# ── Lock screen: soft wallpaper blur only when blur is on in the theme ───────
patch("src/windows/Lockscreen.qml", [
    (
        '                    blurEnabled:  true\n'
        '                    blur:         1.0\n'
        '                    blurMax:      48\n',
        '                    blurEnabled:  FluxTheme.blur > 0\n'
        '                    blur:         Math.min(1.0, FluxTheme.blur / 100)\n'
        '                    blurMax:      48\n',
    ),
])

# ── Flux UI v2: wide horizontal centre pill, notification history capture ──
patch("src/windows/TopBar.qml", [
    (
        '        target: root.osdHere ? theme.cNotchMaxWidth\n'
        '              : Math.max(theme.cNotchMinWidth,\n'
        '                         Math.min(theme.cNotchMaxWidth, centerContent.implicitWidth + theme.notchPadding * 2))\n',
        '        target: root.osdHere ? theme.cNotchMaxWidth\n'
        '              : Math.max(theme.cNotchMinWidth, FluxTheme.centerWidth,\n'
        '                         Math.min(theme.cNotchMaxWidth, centerContent.implicitWidth + theme.notchPadding * 2))\n',
    ),
])

patch("src/services/notifications/NotificationService.qml", [
    (
        '        if (ShellState.dnd) return\n',
        '        // Flux: record every arrival in the notification history (last 200).\n'
        '        Quickshell.execDetached(["/usr/local/bin/flux-notifs", "add",\n'
        '            String(n.appName || n.app || n.desktopEntry || "app"),\n'
        '            String(n.summary || n.body || "")])\n'
        '        if (ShellState.dnd) return\n',
    ),
])

print("apply.sh: all Flux shell patches applied")
PY
