import QtQuick
import Quickshell
import Quickshell.Io

// Flux Shots recording pill for the top bar. Shows the recording timer while
// `flux-screenshot record start` is running: state comes from the files in
// ~/.cache/flux/recording.*. Left click pauses/resumes, right click stops.
Item {
    id: root
    visible: active
    implicitWidth: active ? pill.implicitWidth : 0
    implicitHeight: active ? pill.implicitHeight : 0
    property string stateDir: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/flux"
    property bool active: false
    property double startEpoch: 0
    property bool paused: false
    property double nowMs: Date.now()
    readonly property int elapsed: active ? Math.max(0, Math.floor(nowMs / 1000) - startEpoch) : 0
    readonly property string timeText: {
        const t = root.elapsed
        const h = Math.floor(t / 3600), m = Math.floor((t % 3600) / 60), s = t % 60
        function p(n) { return (n < 10 ? "0" : "") + n }
        return (h > 0 ? p(h) + ":" : "") + p(m) + ":" + p(s)
    }

    FileView {
        id: startFile
        path: root.stateDir + "/recording.start"
        watchChanges: true
        printErrors: false
        onFileChanged: root._read()
        onLoaded: root._read()
    }
    FileView {
        id: pausedFile
        path: root.stateDir + "/recording.paused"
        watchChanges: true
        printErrors: false
        onFileChanged: root._read()
        onLoaded: root._read()
    }
    function _read() {
        const s = String(startFile.text() || "").trim()
        if (s === "") { root.active = false; return }
        const n = parseInt(s, 10)
        if (isNaN(n) || n <= 0) { root.active = false; return }
        root.startEpoch = n
        root.paused = String(pausedFile.text() || "0").trim() === "1"
        root.active = true
    }
    Timer {
        interval: 1000
        running: root.active
        repeat: true
        onTriggered: {
            root.nowMs = Date.now()
            root._read()
        }
    }
    function primary() {
        if (!root.active) return
        Quickshell.execDetached(["/usr/local/bin/flux-screenshot", "record", root.paused ? "resume" : "pause"])
    }
    function stop() {
        if (!root.active) return
        Quickshell.execDetached(["/usr/local/bin/flux-screenshot", "record", "stop"])
        root.active = false
    }

    Rectangle {
        id: pill
        radius: height / 2
        height: 26
        implicitWidth: row.implicitWidth + 18
        color: Qt.rgba(FluxTheme.accent2Color.r, FluxTheme.accent2Color.g, FluxTheme.accent2Color.b, 0.22)
        border.width: 1
        border.color: FluxTheme.accent2Color
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 6
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 8; height: 8; radius: 4
                color: FluxTheme.accent2Color
                opacity: root.paused ? 0.4 : 1.0
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.paused ? "Paused " + root.timeText : root.timeText
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 12
                font.features: { "tnum": 1 }
            }
        }
    }
    Accessible.role: Accessible.Button
    Accessible.name: root.paused ? "Recording paused at " + root.timeText + ". Click to resume" : "Recording " + root.timeText + ". Click to pause, right click to stop"
    Accessible.onPressAction: root.primary()
    TapHandler {
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onTapped: function(e) {
            if (e.button === Qt.RightButton) root.stop()
            else root.primary()
        }
    }
    BarTooltip {
        target: root
        text: root.paused ? "Recording paused at " + root.timeText + " (click to resume, right click to stop)" : "Recording " + root.timeText + " (click to pause, right click to stop)"
        shown: hov.hovered && root.active
    }
    HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
}
