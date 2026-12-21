import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../"
import "../components"

// Small desktop widget: cozy clock, mode name and focus timer.
// Drawn under windows (layer Background). No blur, no shaders, one 30 s timer.
PanelWindow {
    id: root
    anchors { top: true; left: true; right: true; bottom: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    visible: FluxTheme.widgets

    property var now: new Date()
    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
    property string focusJson: ""

    Timer {
        interval: 30000
        running: root.visible
        repeat: true
        onTriggered: root.now = new Date()
    }
    FileView {
        id: focusFile
        path: Quickshell.env("XDG_CACHE_HOME") ? (Quickshell.env("XDG_CACHE_HOME") + "/flux/focus.json")
            : (Quickshell.env("HOME") + "/.cache/flux/focus.json")
        watchChanges: true
        printErrors: false
        onFileChanged: root.focusJson = String(focusFile.text() || "")
        onLoaded: root.focusJson = String(focusFile.text() || "")
    }

    Rectangle {
        anchors { left: parent.left; top: parent.top; leftMargin: 26; topMargin: 84 }
        width: widgetCol.implicitWidth + 34
        height: widgetCol.implicitHeight + 28
        radius: FluxTheme.radius
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, 0.72)
        border.width: 1
        border.color: FluxTheme.border

        Column {
            id: widgetCol
            anchors.centerIn: parent
            spacing: 4
            Text {
                text: {
                    const h = root.now.getHours()
                    const m = root.now.getMinutes()
                    return (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m
                }
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 32
                font.weight: Font.DemiBold
            }
            Text {
                text: Qt.formatDate(root.now, "dddd d MMMM")
                color: FluxTheme.subtext
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 12
            }
            Text {
                text: "Flux / " + FluxTheme.modeName
                color: FluxTheme.accent2Color
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 11
            }
            Text {
                visible: root.focusJson.indexOf("\"running\": true") >= 0
                text: "focus timer running"
                color: FluxTheme.accentColor
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 11
            }
        }
    }
}
