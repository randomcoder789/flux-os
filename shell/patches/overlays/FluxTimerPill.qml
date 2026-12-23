import QtQuick
import Quickshell
import Quickshell.Io

// Flux focus timer pill for the top bar, directly beside the clock.
// State comes from ~/.cache/flux/focus.json (flux-focus). Click starts a
// 25 minute focus timer; click while running (or right click) stops it.
Item {
    id: root
    implicitWidth: pill.implicitWidth
    implicitHeight: pill.implicitHeight
    property var state: ({})
    property double nowMs: Date.now()
    readonly property bool running: state.running === true && (state.end || 0) * 1000 > nowMs
    readonly property int leftSec: running ? Math.max(0, Math.floor(state.end - nowMs / 1000)) : 0
    readonly property string timeText: {
        const m = Math.floor(root.leftSec / 60)
        const s = root.leftSec % 60
        return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
    }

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
    function toggle() {
        if (root.running) Quickshell.execDetached(["/usr/local/bin/flux-focus", "stop"])
        else Quickshell.execDetached(["/usr/local/bin/flux-focus", "start", "25"])
    }

    Rectangle {
        id: pill
        radius: height / 2
        height: 26
        implicitWidth: row.implicitWidth + 18
        color: root.running
            ? Qt.rgba(FluxTheme.accent2Color.r, FluxTheme.accent2Color.g, FluxTheme.accent2Color.b, 0.20)
            : "transparent"
        border.width: 1
        border.color: root.running ? FluxTheme.accent2Color : FluxTheme.border

        Row {
            id: row
            anchors.centerIn: parent
            spacing: 6
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "◷"
                color: root.running ? FluxTheme.accent2Color : FluxTheme.subtext
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 13
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.running ? root.timeText : "25:00"
                color: root.running ? FluxTheme.text : FluxTheme.subtext
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 12
                font.features: { "tnum": 1 }
            }
        }
    }

    Accessible.role: Accessible.Button
    Accessible.name: root.running ? "Focus timer, " + root.timeText + " left. Click to stop" : "Start a 25 minute focus timer"
    Accessible.onPressAction: root.toggle()
    TapHandler {
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onTapped: root.toggle()
    }
    BarTooltip {
        target: root
        text: root.running ? "Focus timer " + root.timeText + " (click or right click to stop)" : "Focus timer: click for 25 minutes"
        shown: hov.hovered
    }
    HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
}
