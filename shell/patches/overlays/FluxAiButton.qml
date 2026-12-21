import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"

// Flux AI bar button with a state glow.
// idle: violet, thinking: teal, in control of the computer: red.
Item {
    id: root
    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    property string controlText: ""
    property string aiText: ""
    readonly property string aiState: controlText.indexOf("on") === 0 ? "control"
        : (aiText.indexOf("thinking") === 0 ? "thinking" : "idle")
    readonly property color glow: aiState === "control" ? "#ff4d5a"
        : (aiState === "thinking" ? FluxTheme.accent2Color : FluxTheme.accentColor)
    readonly property string stateLabel: aiState === "control" ? "AI in control"
        : (aiState === "thinking" ? "AI thinking" : "AI idle")
    implicitWidth: pill.implicitWidth
    implicitHeight: pill.implicitHeight

    FileView {
        id: controlFile
        path: root.runtime + "/flux/ai/control.state"
        watchChanges: true
        printErrors: false
        onFileChanged: root.controlText = String(controlFile.text() || "")
        onLoaded: root.controlText = String(controlFile.text() || "")
    }
    FileView {
        id: aiFile
        path: root.runtime + "/flux/ai/state"
        watchChanges: true
        printErrors: false
        onFileChanged: root.aiText = String(aiFile.text() || "")
        onLoaded: root.aiText = String(aiFile.text() || "")
    }

    Rectangle {
        id: pill
        implicitWidth: pillRow.implicitWidth + 16
        implicitHeight: 24
        radius: height / 2
        color: Qt.rgba(root.glow.r, root.glow.g, root.glow.b, 0.16)
        border.width: 1
        border.color: root.glow
        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: 5
            Rectangle {
                id: dot
                width: 8; height: 8; radius: 4
                anchors.verticalCenter: parent.verticalCenter
                color: root.glow
                // Soft glow only when motion is on. Off by default.
                SequentialAnimation on scale {
                    running: FluxTheme.animation && root.aiState === "thinking"
                    loops: Animation.Infinite
                    NumberAnimation { to: 1.5; duration: 520; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1.0; duration: 520; easing.type: Easing.InOutSine }
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "AI"
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }
        }
    }
    HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
    TapHandler {
        onTapped: Quickshell.execDetached(["quickshell", "-c", Quickshell.shellDir, "ipc", "call", "ai-panel", "toggle"])
    }
    BarTooltip {
        target: root
        text: root.stateLabel + ": click for the Flux AI panel"
        shown: hov.hovered && !Popups.aiPanelOpen
    }
}
