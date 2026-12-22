import QtQuick
import Quickshell
import Quickshell.Io
import "../"
import "../components"

// Flux focus timer and Do Not Disturb row, shown at the top of the
// notification panel. State lives in ~/.cache/flux/focus.json.
Item {
    id: root
    required property ThemeSet theme
    property var state: ({})
    property double nowMs: Date.now()
    readonly property bool running: state.running === true && (state.end || 0) * 1000 > nowMs
    readonly property bool dnd: state.dnd === true
    readonly property int leftSec: running ? Math.max(0, Math.floor(state.end - nowMs / 1000)) : 0
    implicitHeight: row.implicitHeight + theme.px(12)

    FileView {
        id: stateFile
        path: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/flux/focus.json"
        watchChanges: true
        printErrors: false
        onFileChanged: root._parse(stateFile.text())
        onLoaded: root._parse(stateFile.text())
    }
    function _parse(raw) {
        try { root.state = JSON.parse(String(raw || "{}")) } catch (e) { root.state = ({}) }
    }
    Timer {
        interval: 1000
        running: root.running
        repeat: true
        onTriggered: root.nowMs = Date.now()
    }
    function call(args) {
        Quickshell.execDetached(args)
    }

    Row {
        id: row
        anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: root.theme.px(4) }
        spacing: root.theme.px(6)
        Rectangle {
            height: root.theme.px(34); radius: root.theme.radiusM
            width: dndLabel.implicitWidth + 20
            color: root.dnd ? FluxTheme.accentColor : FluxTheme.surface
            border.width: 1; border.color: root.dnd ? FluxTheme.accentColor : FluxTheme.border
            Text {
                id: dndLabel
                anchors.centerIn: parent
                text: root.dnd ? "DND on" : "DND"
                color: root.dnd ? FluxTheme.onAccent : FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: root.theme.typeCaption
            }
            TapHandler {
                onTapped: Quickshell.execDetached(["quickshell", "-c", Quickshell.shellDir, "ipc", "call", "flux-dnd", "toggle"])
            }
        }
        Rectangle {
            height: root.theme.px(34); radius: root.theme.radiusM
            width: 74
            color: FluxTheme.surface
            border.width: 1; border.color: FluxTheme.border
            Text {
                anchors.centerIn: parent
                text: "Focus 25"
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: root.theme.typeCaption
            }
            TapHandler {
                onTapped: root.call(["/usr/local/bin/flux-focus", "start", "25"])
            }
        }
        Rectangle {
            visible: root.running
            height: root.theme.px(34); radius: root.theme.radiusM
            width: 56
            color: FluxTheme.surface
            border.width: 1; border.color: FluxTheme.border
            Text {
                anchors.centerIn: parent
                text: "Stop"
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: root.theme.typeCaption
            }
            TapHandler { onTapped: root.call(["/usr/local/bin/flux-focus", "stop"]) }
        }
        Text {
            visible: root.running
            anchors.verticalCenter: parent.verticalCenter
            text: {
                const m = Math.floor(root.leftSec / 60)
                const s = root.leftSec % 60
                return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
            }
            color: FluxTheme.accent2Color
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: root.theme.typeBody
        }
    }
}
