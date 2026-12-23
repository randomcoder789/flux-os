import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// Flux Shots pin window: keeps a screenshot on top of every window while you
// work (opened by `flux-screenshot pin [FILE]` or the Pin button in the editor).
PanelWindow {
    id: root
    property var screen
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "pin"; open: Popups.pinOpen }
    visible: life.mapped
    property string pinPath: Popups.pinPath || ""
    readonly property string fileUrl: pinPath === "" ? "" : "file://" + pinPath
    property real cardX: 80
    property real cardY: 90
    property real cardW: 460
    property real cardH: 340
    property string message: ""
    Component.onCompleted: { Popups.pinOpen = true }
    function close() { Popups.pinOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }

    Process {
        id: opProc
        stdout: StdioCollector { onStreamFinished: { root.message = String(this.text).trim().slice(0, 200) } }
        stderr: StdioCollector { onStreamFinished: { const s = String(this.text).trim(); if (s !== "") root.message = s.slice(0, 200) } }
    }

    Rectangle {
        id: card
        x: root.cardX
        y: root.cardY
        width: root.cardW
        height: root.cardH
        radius: FluxTheme.radius
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
        border.width: 1
        border.color: FluxTheme.accentColor
        opacity: life.content * life.alpha
        clip: true

        Column {
            anchors { fill: parent; margins: 8 }
            spacing: 6
            Row {
                width: parent.width
                spacing: 6
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(60, parent.width - 230)
                    elide: Text.ElideMiddle
                    text: root.pinPath === "" ? "Pinned shot" : root.pinPath
                    color: FluxTheme.subtext
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 10
                }
                Rectangle {
                    width: 54; height: 28; radius: 9; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: "Edit"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                    TapHandler {
                        onTapped: {
                            const p = root.pinPath
                            root.close()
                            Quickshell.execDetached(["/usr/local/bin/flux-screenshot", "editor", p])
                        }
                    }
                }
                Rectangle {
                    width: 54; height: 28; radius: 9; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: "Copy"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                    TapHandler { onTapped: opProc.run(["/usr/local/bin/flux-screenshot", "copy", root.pinPath]) }
                }
                Rectangle {
                    width: 54; height: 28; radius: 9; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: "Close"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                    TapHandler { onTapped: root.close() }
                }
            }
            Image {
                width: parent.width
                height: parent.height - 76
                fillMode: Image.PreserveAspectFit
                cache: false
                asynchronous: true
                source: root.fileUrl
            }
            Text {
                width: parent.width
                elide: Text.ElideRight
                text: root.message
                color: FluxTheme.muted
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 10
            }
        }

        // drag the card by its top strip; resize from the bottom-right corner
        MouseArea {
            x: 0; y: 0; width: parent.width - 90; height: 38
            acceptedButtons: Qt.LeftButton
            cursorShape: Qt.SizeAllCursor
            property real sx: 0
            property real sy: 0
            onPressed: function(m) { root.sx = root.cardX - m.scenePosition.x; root.sy = root.cardY - m.scenePosition.y }
            onPositionChanged: function(m) {
                if (!pressed) return
                root.cardX = Math.max(0, Math.min(root.width - root.cardW, m.scenePosition.x + root.sx))
                root.cardY = Math.max(0, Math.min(root.height - root.cardH, m.scenePosition.y + root.sy))
            }
        }
        MouseArea {
            anchors { right: parent.right; bottom: parent.bottom }
            width: 22; height: 22
            acceptedButtons: Qt.LeftButton
            cursorShape: Qt.SizeFDiagCursor
            property real sx: 0
            property real sy: 0
            onPressed: function(m) { root.sx = root.cardW - m.scenePosition.x; root.sy = root.cardH - m.scenePosition.y }
            onPositionChanged: function(m) {
                if (!pressed) return
                root.cardW = Math.max(240, Math.min(root.width - root.cardX, m.scenePosition.x + root.sx))
                root.cardH = Math.max(180, Math.min(root.height - root.cardY, m.scenePosition.y + root.sy))
            }
        }
    }
}
