import QtQuick
import Quickshell
import Quickshell.Io

// Flux live RAM and zram pill: real used RAM (excluding cache) and the zram
// compression ratio, refreshed every 2 seconds while the bar item is shown.
// Pure QML reads of /proc/meminfo and /sys/block/zram0/mm_stat: no helper.
Item {
    id: root
    readonly property var theme: null
    property real usedMiB: 0
    property real totalMiB: 0
    property real zramRatio: 0
    property bool zramOn: false
    implicitWidth: pill.implicitWidth
    implicitHeight: pill.implicitHeight

    Timer {
        interval: 2000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            memFile.reload()
            mmFile.reload()
        }
    }

    FileView {
        id: memFile
        path: "/proc/meminfo"
        watchChanges: false
        printErrors: false
        onLoaded: root.readMem(memFile.text())
    }
    FileView {
        id: mmFile
        path: "/sys/block/zram0/mm_stat"
        watchChanges: false
        printErrors: false
        onLoaded: root.readMm(mmFile.text())
    }

    function readMem(raw) {
        if (!raw) return
        const lines = String(raw).split("\n")
        let total = 0, free = 0, buffers = 0, cached = 0
        for (let i = 0; i < lines.length; i++) {
            const p = lines[i].split(/\s+/)
            const v = parseInt(p[1], 10) || 0
            if (p[0] === "MemTotal:") total = v
            else if (p[0] === "MemFree:") free = v
            else if (p[0] === "Buffers:") buffers = v
            else if (p[0] === "Cached:") cached = v
        }
        root.totalMiB = total / 1024
        root.usedMiB = Math.max(0, (total - free - buffers - cached) / 1024)
    }

    function readMm(raw) {
        if (!raw) { root.zramOn = false; return }
        const p = String(raw).trim().split(/\s+/)
        const orig = parseInt(p[0], 10) || 0
        const compr = parseInt(p[1], 10) || 0
        root.zramOn = compr > 0
        root.zramRatio = compr > 0 ? (orig / compr) : 0
    }

    Rectangle {
        id: pill
        radius: 10
        color: Qt.rgba(FluxTheme.surface.r, FluxTheme.surface.g, FluxTheme.surface.b, 0.85)
        border.width: 1
        border.color: FluxTheme.border
        implicitWidth: label.implicitWidth + 18
        implicitHeight: 24
        Text {
            id: label
            anchors.centerIn: parent
            text: Math.round(root.usedMiB) + "M" + (root.zramOn ? "  z" + root.zramRatio.toFixed(1) + "x" : "")
            color: FluxTheme.text
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: (root.theme && root.theme.typeCaption) ? root.theme.typeCaption : 11
        }
    }

    Accessible.role: Accessible.StaticText
    Accessible.name: "Memory " + Math.round(root.usedMiB) + " MiB" + (root.zramOn ? ", zram ratio " + root.zramRatio.toFixed(1) : "")
    BarTooltip {
        target: root
        text: "Flux memory: " + Math.round(root.usedMiB) + " of " + Math.round(root.totalMiB) + " MiB used"
            + (root.zramOn ? ", zram " + root.zramRatio.toFixed(1) + "x" : ", zram idle")
        shown: hov.hovered
    }
    HoverHandler { id: hov }
}
