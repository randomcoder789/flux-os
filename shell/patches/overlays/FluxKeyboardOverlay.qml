import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"

// FluxKeyboardOverlay — the Flux on-screen keyboard over every app.
//
// Shown by itself when no physical keyboard is attached: USB and the Surface
// Type Cover and Bluetooth keyboards all count (flux-kbd-detect writes
// $XDG_RUNTIME_DIR/flux/kbd-state.json). Hides when one connects. Settings:
// keyboard.mode = auto | always | never, keyboard.auto = true | false,
// keyboard.size, keyboard.sound. Keys type through flux-keytype (wtype).
// The lock screen draws its own in-surface keyboard (FluxOnScreenKeyboard).
// One overlay only, created by a LazyLoader while Popups.keyboardOpen is true.
PanelWindow {
    id: root
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { left: true; right: true; bottom: true }
    implicitHeight: kb.implicitHeight + root.theme.px(18)
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    visible: Popups.keyboardOpen

    property bool attached: false
    readonly property string mode: String(FluxTheme.pref("keyboard.mode", "auto"))
    readonly property bool autoOn: FluxTheme.pref("keyboard.auto", true) !== false

    FileView {
        id: stateFile
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/flux/kbd-state.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.readState(stateFile.text())
    }
    Timer {
        interval: 3000
        running: true
        repeat: true
        onTriggered: stateFile.reload()
    }
    function readState(raw) {
        try {
            var o = JSON.parse(String(raw || "{}"))
            root.attached = o.attached === true
        } catch (e) {}
    }
    function policy() {
        if (root.mode === "never") { Popups.keyboardOpen = false; return }
        if (root.mode === "always") { Popups.keyboardOpen = true; return }
        if (!root.autoOn) return
        Popups.keyboardOpen = !root.attached
    }
    onAttachedChanged: policy()
    onModeChanged: policy()
    onAutoOnChanged: policy()
    Component.onCompleted: { stateFile.reload(); policy() }

    Connections {
        target: FluxTheme
        function onPrefsDataChanged() { root.policy() }
    }

    Item {
        id: holder
        anchors.fill: parent
        Item {
            id: kbWrap
            width: kb.implicitWidth
            height: kb.implicitHeight
            x: Math.max(8, Math.min(holder.width - width - 8, (holder.width - width) / 2 + kb.dragX))
            y: root.theme.px(6) + kb.dragY
            FluxOnScreenKeyboard {
                id: kb
                floating: true
                onDismiss: Popups.keyboardOpen = false
            }
        }
    }
}
