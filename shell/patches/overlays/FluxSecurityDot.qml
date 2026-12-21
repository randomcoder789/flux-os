import QtQuick
import Quickshell
import Quickshell.Io
import "../"
import "../components"

// Flux security dot: red when an update or AI control needs attention,
// soft green when all is quiet. Click opens Flux Settings.
Item {
    id: root
    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    property string controlText: ""
    property string updatesText: ""
    readonly property bool aiOn: controlText.indexOf("on") === 0
    readonly property bool updates: updatesText.trim() !== ""
    readonly property bool warn: aiOn || updates
    readonly property string detail: aiOn ? "AI control is on" : (updates ? updatesText.trim() : "No pending security items")
    implicitWidth: 22
    implicitHeight: 22

    FileView {
        id: controlFile
        path: root.runtime + "/flux/ai/control.state"
        watchChanges: true
        printErrors: false
        onFileChanged: root.controlText = String(controlFile.text() || "")
        onLoaded: root.controlText = String(controlFile.text() || "")
    }
    FileView {
        id: updatesFile
        path: "/var/lib/flux/updates-available"
        watchChanges: true
        printErrors: false
        onFileChanged: root.updatesText = String(updatesFile.text() || "")
        onLoaded: root.updatesText = String(updatesFile.text() || "")
    }

    Rectangle {
        anchors.centerIn: parent
        width: 9; height: 9; radius: 5
        color: root.warn ? "#ff5d6c" : "#6fd6a8"
        border.width: 1
        border.color: FluxTheme.background
    }
    HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
    TapHandler {
        onTapped: Quickshell.execDetached(["/usr/bin/flux-settings"])
    }
    BarTooltip {
        target: root
        text: "Flux security: " + root.detail
        shown: hov.hovered
    }
}
