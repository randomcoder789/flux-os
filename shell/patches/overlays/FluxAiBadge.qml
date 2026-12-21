import QtQuick
import Quickshell
import Quickshell.Io
import "../"

// Flux: shows a red badge while AI control or screen reading is active.
Item {
    id: root
    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    property string stateText: ""
    visible: stateText.indexOf("on:") === 0 || stateText.indexOf("on") === 0
    implicitWidth: visible ? badge.width : 0
    implicitHeight: badge.height

    FileView {
        id: stateFile
        path: root.runtime + "/flux/ai/control.state"
        watchChanges: true
        printErrors: false
        onFileChanged: root.stateText = String(stateFile.text() || "")
    }
    Component.onCompleted: root.stateText = String(stateFile.text() || "")

    Rectangle {
        id: badge
        width: 72
        visible: root.visible
        height: 26
        radius: 8
        color: "#a3212d"
        border.width: 1
        border.color: "#ff9aa3"
        Text {
            anchors.centerIn: parent
            text: "AI CTRL"
            color: "white"
            font.pixelSize: 11
            font.weight: Font.Bold
        }
        MouseArea {
            anchors.fill: parent
            onClicked: Quickshell.execDetached(["quickshell", "-c", "/usr/share/rime-shell", "ipc", "call", "ai-panel", "toggle"])
        }
    }
}
