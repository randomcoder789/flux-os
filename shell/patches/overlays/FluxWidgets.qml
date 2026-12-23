import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../"
import "../components"

// Flux desktop widget layer. Widgets come from ~/.config/flux/widgets.json
// (flux-widgets, managed from Flux Settings -> Appearance -> Widget gallery):
// clock, calendar, music, weather, ram graph and focus timer. Drag a widget
// to move it; the position is saved back with `flux-widgets move ID X Y`.
// Layers below windows, no blur, one shared 1 s clock timer.
PanelWindow {
    id: root
    anchors { top: true; left: true; right: true; bottom: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    visible: FluxTheme.widgets

    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
    property var widgets: []
    property var now: new Date()
    property var focus: ({})
    property string music: ""
    property var ramHistory: []
    property int ramPct: -1

    FileView {
        id: widgetsFile
        path: root.configHome + "/flux/widgets.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseWidgets(widgetsFile.text())
    }
    FileView {
        id: focusFile
        path: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/flux/focus.json"
        watchChanges: true
        printErrors: false
        onFileChanged: root.parseFocus(focusFile.text())
        onLoaded: root.parseFocus(focusFile.text())
    }
    function parseWidgets(raw) {
        try {
            const o = JSON.parse(String(raw || "{}"))
            if (o && Array.isArray(o.widgets)) root.widgets = o.widgets.filter(function(w) { return w && w.on === true })
        } catch (e) {}
    }
    function parseFocus(raw) {
        try { root.focus = JSON.parse(String(raw || "{}")) } catch (e) { root.focus = ({}) }
    }
    function savePos(w, nx, ny) {
        const copy = root.widgets.slice()
        for (let i = 0; i < copy.length; i++) {
            if (copy[i].id === w.id) {
                const n = Object.assign({}, copy[i])
                n.x = Math.max(0, Math.round(nx))
                n.y = Math.max(0, Math.round(ny))
                copy[i] = n
            }
        }
        root.widgets = copy
        Quickshell.execDetached(["/usr/local/bin/flux-widgets", "move", w.id, String(Math.max(0, Math.round(nx))), String(Math.max(0, Math.round(ny)))])
    }

    Timer {
        interval: 1000
        running: root.visible
        repeat: true
        onTriggered: root.now = new Date()
    }
    Timer {
        interval: 4000
        running: root.visible && root.widgets.some(function(w) { return w.type === "music" })
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!musicProc.running) musicProc.running = true
    }
    Process {
        id: musicProc
        command: ["bash", "-c", "playerctl metadata --format '{{artist}} - {{title}}' 2>/dev/null | head -1"]
        stdout: StdioCollector {
            onStreamFinished: root.music = String(this.text || "").trim()
        }
    }
    Timer {
        interval: 2000
        running: root.visible && root.widgets.some(function(w) { return w.type === "ram" })
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!ramProc.running) ramProc.running = true
    }
    Process {
        id: ramProc
        command: ["bash", "-c", "awk '/MemTotal/{t=$2} /MemAvailable/{a=$2} END{if(t>0) printf \"%d\", (t-a)*100/t}' /proc/meminfo"]
        stdout: StdioCollector {
            onStreamFinished: {
                const n = parseInt(String(this.text || "").trim(), 10)
                if (isNaN(n)) return
                root.ramPct = n
                const h = root.ramHistory.slice()
                h.push(n)
                if (h.length > 48) h.shift()
                root.ramHistory = h
            }
        }
    }

    component WidgetCard: Rectangle {
        id: card
        property var w: ({})
        property string kind: w.type || "clock"
        property real dx: 0
        property real dy: 0
        property bool dragging: false
        x: (w.x || 0) + dx
        y: (w.y || 0) + dy
        width: w.w || 260
        height: w.h || 140
        radius: FluxTheme.radius
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, 0.78)
        border.width: 1
        border.color: cardHov.hovered || dragging ? FluxTheme.accentColor : FluxTheme.border
        z: dragging ? 10 : 1
        scale: dragging ? 1.03 : 1.0

        // ── clock ───────────────────────────────────────────────────────
        Column {
            visible: card.kind === "clock"
            anchors.centerIn: parent
            spacing: 4
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: {
                    const h = root.now.getHours(), m = root.now.getMinutes()
                    return (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m
                }
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 34
                font.weight: Font.DemiBold
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Qt.formatDate(root.now, "dddd d MMMM")
                color: FluxTheme.subtext
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 12
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Flux / " + FluxTheme.modeName
                color: FluxTheme.accent2Color
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 11
            }
        }

        // ── calendar ────────────────────────────────────────────────────
        Column {
            visible: card.kind === "calendar"
            anchors { fill: parent; margins: 14 }
            spacing: 6
            Text {
                text: Qt.formatDate(root.now, "MMMM yyyy")
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            Row {
                spacing: 0
                Repeater {
                    model: ["M", "T", "W", "T", "F", "S", "S"]
                    delegate: Text {
                        required property string modelData
                        width: (card.width - 28) / 7
                        horizontalAlignment: Text.AlignHCenter
                        text: modelData
                        color: FluxTheme.muted
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 10
                    }
                }
            }
            Grid {
                columns: 7
                Repeater {
                    model: {
                        const y = root.now.getFullYear(), m = root.now.getMonth()
                        const first = (new Date(y, m, 1).getDay() + 6) % 7
                        const days = new Date(y, m + 1, 0).getDate()
                        const out = []
                        for (let i = 0; i < first; i++) out.push({ d: "", today: false })
                        for (let d = 1; d <= days; d++) out.push({ d: d, today: d === root.now.getDate() })
                        return out
                    }
                    delegate: Rectangle {
                        required property var modelData
                        width: (card.width - 28) / 7
                        height: 22
                        radius: 7
                        color: modelData.today ? FluxTheme.accentColor : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: modelData.d
                            color: modelData.today ? FluxTheme.onAccent : FluxTheme.subtext
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 10
                        }
                    }
                }
            }
        }

        // ── music ───────────────────────────────────────────────────────
        Column {
            visible: card.kind === "music"
            anchors { fill: parent; margins: 16 }
            spacing: 6
            Text { text: "Now playing"; color: FluxTheme.muted; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
            Text {
                width: parent.width
                elide: Text.ElideRight
                text: root.music === "" ? "No music playing" : root.music
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            Text {
                text: root.music === "" ? "Start a player, then reload" : "playerctl"
                color: FluxTheme.accent2Color
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 11
            }
        }

        // ── weather ─────────────────────────────────────────────────────
        Column {
            visible: card.kind === "weather"
            anchors { fill: parent; margins: 16 }
            spacing: 6
            Text { text: "Weather"; color: FluxTheme.muted; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
            Text {
                width: parent.width
                elide: Text.ElideRight
                text: String(FluxTheme.pref("weather.city", "Set a city in Settings")) || "Set a city in Settings"
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            Text {
                text: "Forecast loads through Flux AI when online"
                color: FluxTheme.subtext
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 11
            }
        }

        // ── ram graph ───────────────────────────────────────────────────
        Column {
            visible: card.kind === "ram"
            anchors { fill: parent; margins: 14 }
            spacing: 6
            Row {
                spacing: 8
                Text { text: "RAM"; color: FluxTheme.muted; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                Text {
                    text: root.ramPct >= 0 ? root.ramPct + "% used" : "--"
                    color: root.ramPct >= 85 ? "#ff8a8a" : FluxTheme.text
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
            }
            Canvas {
                id: ramCanvas
                width: parent.width
                height: parent.height - 24
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    ctx.fillStyle = Qt.rgba(FluxTheme.surfaceHigh.r, FluxTheme.surfaceHigh.g, FluxTheme.surfaceHigh.b, 0.6)
                    ctx.fillRect(0, 0, width, height)
                    const h = root.ramHistory
                    if (h.length < 2) return
                    ctx.strokeStyle = FluxTheme.accentColor
                    ctx.lineWidth = 2
                    ctx.beginPath()
                    for (let i = 0; i < h.length; i++) {
                        const x = (i / 47) * width
                        const y = height - (h[i] / 100) * height
                        if (i === 0) ctx.moveTo(x, y)
                        else ctx.lineTo(x, y)
                    }
                    ctx.stroke()
                }
            }
        }

        // ── focus timer ─────────────────────────────────────────────────
        Column {
            visible: card.kind === "timer"
            anchors.centerIn: parent
            spacing: 4
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Focus timer"
                color: FluxTheme.muted
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 11
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: {
                    const run = root.focus.running === true && (root.focus.end || 0) * 1000 > root.now.getTime()
                    if (!run) return "25:00"
                    const left = Math.max(0, Math.floor(root.focus.end - root.now.getTime() / 1000))
                    const m = Math.floor(left / 60), s = left % 60
                    return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
                }
                color: root.focus.running === true ? FluxTheme.accent2Color : FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 28
                font.weight: Font.DemiBold
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.focus.running === true ? "tap the top bar timer to stop" : "tap the top bar timer to start"
                color: FluxTheme.muted
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 10
            }
        }

        HoverHandler { id: cardHov; cursorShape: card.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor }
        DragHandler {
            id: cardDrag
            target: null
            onActiveChanged: {
                if (active) {
                    card.dragging = true
                } else if (card.dragging) {
                    card.dragging = false
                    const nx = card.x, ny = card.y
                    card.dx = 0
                    card.dy = 0
                    root.savePos(card.w, nx, ny)
                }
            }
            onActiveTranslationChanged: {
                if (!active) return
                card.dx = activeTranslation.x
                card.dy = activeTranslation.y
            }
        }
    }

    Repeater {
        model: root.widgets
        delegate: WidgetCard {
            required property var modelData
            w: modelData
        }
    }
}
