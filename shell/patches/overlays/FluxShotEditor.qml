import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"

// Flux Shots editor (opened by `flux-screenshot editor [FILE]` or the taskbar
// "shots" icon). Region image with tools: arrow, box, blur (pixelate), text,
// undo, copy to clipboard, save as PNG, and send to Flux AI. The canvas draws
// the image plus every annotation, so canvas.save() writes the final picture.
PanelWindow {
    id: root
    property var screen
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "shots"; open: Popups.shotsOpen }
    visible: life.mapped
    Component.onCompleted: { Popups.shotsOpen = true; root.reload() }
    function close() { Popups.shotsOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }
    Shortcut { sequence: "Ctrl+Z"; enabled: life.open; onActivated: root.undo() }

    property string shotPath: Popups.shotsPath || ""
    readonly property string home: Quickshell.env("HOME") || ""
    readonly property string shotDir: home + "/Pictures/Flux Shots"
    readonly property string fileUrl: shotPath === "" ? "" : "file://" + shotPath
    property string tool: "arrow"
    property var annotations: []
    property var pending: null
    property string textLabel: "Note"
    property string message: ""
    property real px: 0
    property real py: 0
    property int fitW: 0
    property int fitH: 0
    property int fitX: 0
    property int fitY: 0

    function reload() {
        root.shotPath = Popups.shotsPath || ""
        root.annotations = []
        root.pending = null
        root.message = ""
        canvas.requestPaint()
    }
    function undo() {
        if (root.annotations.length > 0) {
            root.annotations = root.annotations.slice(0, root.annotations.length - 1)
            canvas.requestPaint()
        }
    }
    function commit() {
        if (root.pending) {
            const a = root.pending
            root.pending = null
            const big = Math.abs((a.x2 || 0) - a.x1) > 6 || Math.abs((a.y2 || 0) - a.y1) > 6
            if (a.t === "text" || big) {
                const copy = root.annotations.slice()
                copy.push(a)
                root.annotations = copy
            }
        }
        canvas.requestPaint()
    }
    function fitRect() {
        const iw = img.implicitWidth, ih = img.implicitHeight
        const aw = stage.width - 24, ah = stage.height - 24
        if (iw <= 0 || ih <= 0 || aw <= 0 || ah <= 0) { root.fitW = 0; root.fitH = 0; return }
        const s = Math.min(aw / iw, ah / ih)
        root.fitW = Math.round(iw * s)
        root.fitH = Math.round(ih * s)
        root.fitX = Math.round((stage.width - root.fitW) / 2)
        root.fitY = Math.round((stage.height - root.fitH) / 2)
    }
    function shotName(suffix) {
        const d = new Date()
        function p(n) { return (n < 10 ? "0" : "") + n }
        return root.shotDir + "/Flux Shot " + d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate()) + "-" + p(d.getHours()) + p(d.getMinutes()) + p(d.getSeconds()) + suffix + ".png"
    }
    function saveTo(path) {
        const ok = canvas.save(path)
        return ok
    }
    function saveShot() {
        const path = root.shotPath !== "" && root.annotations.length === 0
            ? root.shotPath.replace(/\.png$/i, "") + "-edited.png"
            : root.shotName("-edited")
        if (root.saveTo(path)) {
            root.message = "Saved to " + path
            Quickshell.execDetached(["bash", "-c", "notify-send 'Flux Shots' 'Saved to " + path.replace(/'/g, "") + "' 2>/dev/null || true"])
        } else {
            root.message = "Could not save. Is ~/Pictures/Flux Shots writable?"
        }
    }
    function copyShot() {
        const path = root.shotDir + "/.flux-copy.png"
        if (root.saveTo(path)) {
            Quickshell.execDetached(["bash", "-c", "wl-copy < '" + path.replace(/'/g, "'\\''") + "' 2>/dev/null || true"])
            root.message = "Copied to clipboard"
        } else {
            root.message = "Could not copy"
        }
    }
    function sendToAi() {
        const path = root.shotDir + "/.flux-ai.png"
        if (!root.saveTo(path)) { root.message = "Could not prepare the image for Flux AI"; return }
        root.message = "Sent to Flux AI in the terminal"
        Quickshell.execDetached(["/usr/local/bin/flux-terminal", "-e", "/usr/bin/flux-ai-client", "ask",
            "--action", "ask", "--prompt", "Look at this screenshot and explain what matters.",
            "--image", path])
        root.close()
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.62 * life.scrimK()
    }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(parent.width - 40, 1180)
        height: Math.min(parent.height - 40, 800)
        radius: FluxTheme.radius
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
        border.width: 1
        border.color: FluxTheme.border
        opacity: life.content * life.alpha

        Column {
            anchors { fill: parent; margins: 14 }
            spacing: 10

            // ── Toolbar ─────────────────────────────────────────────────
            Row {
                spacing: 8
                width: parent.width
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Flux Shots"
                    color: FluxTheme.text
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(80, parent.width - 720)
                    text: root.shotPath === "" ? "No shot selected. Take one with flux-screenshot area." : root.shotPath
                    elide: Text.ElideMiddle
                    color: FluxTheme.muted
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 11
                }
                Repeater {
                    model: [
                        { key: "arrow", label: "Arrow" },
                        { key: "box", label: "Box" },
                        { key: "blur", label: "Blur" },
                        { key: "text", label: "Text" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        width: 66; height: 36; radius: 12
                        anchors.verticalCenter: parent.verticalCenter
                        color: root.tool === modelData.key ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.24) : FluxTheme.surface
                        border.width: 1
                        border.color: root.tool === modelData.key ? FluxTheme.accentColor : FluxTheme.border
                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            color: FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 12
                        }
                        TapHandler { onTapped: root.tool = modelData.key }
                    }
                }
                Rectangle {
                    visible: root.tool === "text"
                    anchors.verticalCenter: parent.verticalCenter
                    width: 150; height: 36; radius: 12
                    color: FluxTheme.surface
                    border.width: 1; border.color: FluxTheme.border
                    TextInput {
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: TextInput.AlignVCenter
                        text: root.textLabel
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 12
                        selectByMouse: true
                        onTextEdited: root.textLabel = text
                    }
                }
            }
            Row {
                spacing: 8
                width: parent.width
                Rectangle {
                    width: 72; height: 36; radius: 12; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: "Undo"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }
                    TapHandler { onTapped: root.undo() }
                }
                Rectangle {
                    width: 86; height: 36; radius: 12; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: "Copy"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }
                    TapHandler { onTapped: root.copyShot() }
                }
                Rectangle {
                    width: 86; height: 36; radius: 12
                    color: Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.24)
                    border.width: 1; border.color: FluxTheme.accentColor
                    Text { anchors.centerIn: parent; text: "Save"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }
                    TapHandler { onTapped: root.saveShot() }
                }
                Rectangle {
                    width: 140; height: 36; radius: 12
                    color: Qt.rgba(FluxTheme.accent2Color.r, FluxTheme.accent2Color.g, FluxTheme.accent2Color.b, 0.24)
                    border.width: 1; border.color: FluxTheme.accent2Color
                    Text { anchors.centerIn: parent; text: "Send to Flux AI"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }
                    TapHandler { onTapped: root.sendToAi() }
                }
                Rectangle {
                    width: 72; height: 36; radius: 12; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: "Close"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }
                    TapHandler { onTapped: root.close() }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(60, parent.width - 620)
                    text: root.message
                    elide: Text.ElideRight
                    color: FluxTheme.subtext
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 11
                }
            }

            // ── Canvas stage ────────────────────────────────────────────
            Item {
                id: stage
                width: parent.width
                height: parent.height - 92
                clip: true
                Rectangle {
                    anchors.fill: parent
                    radius: FluxTheme.radius - 4
                    color: Qt.rgba(0, 0, 0, 0.35)
                    border.width: 1
                    border.color: FluxTheme.border
                }
                Image {
                    id: img
                    visible: false
                    source: root.fileUrl
                    asynchronous: false
                    cache: false
                    onStatusChanged: {
                        root.fitRect()
                        canvas.requestPaint()
                    }
                }
                Canvas {
                    id: canvas
                    x: root.fitX
                    y: root.fitY
                    width: root.fitW
                    height: root.fitH
                    visible: root.shotPath !== "" && root.fitW > 0
                    renderTarget: Canvas.Image
                    renderStrategy: Canvas.Cooperative
                    opacity: root.shotPath === "" ? 0 : 1

                    onPaint: {
                        const ctx = getContext("2d")
                        const w = canvas.width, h = canvas.height
                        ctx.clearRect(0, 0, w, h)
                        if (w <= 0 || h <= 0) return
                        ctx.fillStyle = "#0b1020"
                        ctx.fillRect(0, 0, w, h)
                        if (img.status === Image.Ready) {
                            try { ctx.drawImage(img, 0, 0, w, h) } catch (e) {}
                        }
                        const list = root.annotations.slice()
                        if (root.pending) list.push(root.pending)
                        for (let i = 0; i < list.length; i++) drawOne(ctx, list[i])
                    }
                    function drawOne(ctx, a) {
                        const w = canvas.width, h = canvas.height
                        if (a.t === "arrow") {
                            ctx.strokeStyle = FluxTheme.accentColor
                            ctx.fillStyle = FluxTheme.accentColor
                            ctx.lineWidth = 4
                            ctx.beginPath()
                            ctx.moveTo(a.x1, a.y1)
                            ctx.lineTo(a.x2, a.y2)
                            ctx.stroke()
                            const ang = Math.atan2(a.y2 - a.y1, a.x2 - a.x1)
                            const hl = 16
                            ctx.beginPath()
                            ctx.moveTo(a.x2, a.y2)
                            ctx.lineTo(a.x2 - hl * Math.cos(ang - 0.42), a.y2 - hl * Math.sin(ang - 0.42))
                            ctx.lineTo(a.x2 - hl * Math.cos(ang + 0.42), a.y2 - hl * Math.sin(ang + 0.42))
                            ctx.closePath()
                            ctx.fill()
                        } else if (a.t === "box") {
                            ctx.strokeStyle = FluxTheme.accentColor
                            ctx.lineWidth = 4
                            const rx = Math.min(a.x1, a.x2), ry = Math.min(a.y1, a.y2)
                            const rw = Math.abs(a.x2 - a.x1), rh = Math.abs(a.y2 - a.y1)
                            ctx.strokeRect(rx, ry, rw, rh)
                        } else if (a.t === "blur") {
                            // Mosaic pixelate: 12 px blocks, colours varied so the area is unreadable.
                            const rx = Math.max(0, Math.min(a.x1, a.x2)), ry = Math.max(0, Math.min(a.y1, a.y2))
                            const rw = Math.min(w - rx, Math.abs(a.x2 - a.x1)), rh = Math.min(h - ry, Math.abs(a.y2 - a.y1))
                            const bs = 12
                            for (let yy = ry; yy < ry + rh; yy += bs) {
                                for (let xx = rx; xx < rx + rw; xx += bs) {
                                    const k = (Math.floor(xx / bs) * 73 + Math.floor(yy / bs) * 131) % 7
                                    ctx.fillStyle = ["#1a2437", "#243150", "#141b2c", "#2a3a5e", "#1e2840", "#33456e", "#101624"][k]
                                    ctx.fillRect(xx, yy, Math.min(bs, rx + rw - xx), Math.min(bs, ry + rh - yy))
                                }
                            }
                            ctx.strokeStyle = FluxTheme.accent2Color
                            ctx.lineWidth = 2
                            ctx.strokeRect(rx, ry, rw, rh)
                        } else if (a.t === "text") {
                            ctx.font = "600 18px 'JetBrainsMono Nerd Font', monospace"
                            const tw = ctx.measureText(a.text).width
                            ctx.fillStyle = "rgba(12, 18, 32, 0.72)"
                            ctx.fillRect(a.x1 - 6, a.y1 - 20, tw + 12, 28)
                            ctx.fillStyle = FluxTheme.accentColor
                            ctx.fillText(a.text, a.x1, a.y1)
                        }
                    }
                }
                Text {
                    visible: root.shotPath === ""
                    anchors.centerIn: parent
                    text: "No shot open. Take one with SUPER+SHIFT+S (area) or `flux-screenshot area`."
                    color: FluxTheme.muted
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 13
                }
                MouseArea {
                    id: drawArea
                    anchors.fill: parent
                    enabled: root.shotPath !== "" && root.fitW > 0
                    preventStealing: true
                    onPressed: function(m) {
                        const ax = m.x - root.fitX, ay = m.y - root.fitY
                        if (ax < 0 || ay < 0 || ax > root.fitW || ay > root.fitH) return
                        if (root.tool === "text") {
                            const copy = root.annotations.slice()
                            copy.push({ t: "text", x1: ax, y1: ay, x2: ax, y2: ay, text: root.textLabel === "" ? "Note" : root.textLabel })
                            root.annotations = copy
                            canvas.requestPaint()
                        } else {
                            root.pending = { t: root.tool, x1: ax, y1: ay, x2: ax, y2: ay }
                            canvas.requestPaint()
                        }
                    }
                    onPositionChanged: function(m) {
                        if (!pressed || !root.pending) return
                        const ax = Math.max(0, Math.min(root.fitW, m.x - root.fitX))
                        const ay = Math.max(0, Math.min(root.fitH, m.y - root.fitY))
                        const p = root.pending
                        p.x2 = ax
                        p.y2 = ay
                        root.pending = p
                        canvas.requestPaint()
                    }
                    onReleased: root.commit()
                    onCanceled: root.commit()
                }
            }
        }
    }
}
