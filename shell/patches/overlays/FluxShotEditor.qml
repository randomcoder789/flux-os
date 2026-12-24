import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"

// Flux Shots editor (opened by `flux-screenshot editor [FILE]` or the taskbar
// "shots" icon). Region image with tools: arrow, box, blur (pixelate), redact
// (solid block), step numbers, text, spotlight, crop, plus OCR, QR read, pin,
// colour picker, ruler, watermark, resize and a quick-share row.
// The canvas draws the image plus every annotation, so canvas.save() writes
// the final picture. Everything runs locally; Send to Flux AI is opt-in.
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
    readonly property string studioBin: "/usr/local/bin/flux-studio"
    readonly property string shotBin: "/usr/local/bin/flux-screenshot"
    Component.onCompleted: { Popups.shotsOpen = true; root.reload() }
    function close() { Popups.shotsOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }
    Shortcut { sequence: "Ctrl+Z"; enabled: life.open; onActivated: root.undo() }
    Shortcut { sequence: "Ctrl+C"; enabled: life.open; onActivated: root.copyShot() }
    Shortcut { sequence: "Ctrl+S"; enabled: life.open; onActivated: root.saveShot() }

    property string shotPath: Popups.shotsPath || ""
    readonly property string home: Quickshell.env("HOME") || ""
    readonly property string shotDir: home + "/Pictures/Flux Shots"
    readonly property string fileUrl: shotPath === "" ? "" : "file://" + shotPath
    readonly property bool isVideo: /\.(mp4|mov|webm|mkv|m4v|avi)$/i.test(shotPath)
    property string tool: "arrow"
    property var annotations: []
    property var pending: null
    property string textLabel: "Note"
    property string message: ""
    property string resultText: ""
    property bool showResult: false
    property real px: 0
    property real py: 0
    property int fitW: 0
    property int fitH: 0
    property int fitX: 0
    property int fitY: 0
    property int stepCounter: 0

    Process {
        id: opProc
        property string kind: ""
        property string nextShot: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const out = String(this.text).trim()
                if (opProc.kind === "ocr" || opProc.kind === "qr" || opProc.kind === "pick" || opProc.kind === "ruler") {
                    root.resultText = out === "" ? "(nothing found)" : out
                    root.showResult = true
                    root.message = opProc.kind === "ocr" ? "Text copied to clipboard" : (opProc.kind === "qr" ? "QR copied to clipboard" : "Copied to clipboard")
                } else if (out !== "") {
                    root.message = out.split("\n").slice(-1)[0].slice(0, 160)
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const s = String(this.text).trim()
                if (s !== "") root.message = s.split("\n").slice(-1)[0].slice(0, 160)
            }
        }
        onExited: {
            if (opProc.kind === "watermark" || opProc.kind === "resize" || opProc.kind === "crop") {
                if (opProc.nextShot !== "" && opProc.nextShot !== root.shotPath) {
                    Popups.shotsPath = opProc.nextShot
                    root.reload()
                }
            }
            opProc.kind = ""
            opProc.nextShot = ""
        }
    }

    function reload() {
        root.shotPath = Popups.shotsPath || ""
        if (root.isVideo) {
            // a video opened from Shots goes to Flux Shots Studio
            Popups.studioPath = root.shotPath
            Popups.studioOpen = true
            Popups.shotsOpen = false
            return
        }
        root.annotations = []
        root.pending = null
        root.message = ""
        root.stepCounter = 0
        root.showResult = false
        canvas.requestPaint()
    }
    function undo() {
        if (root.annotations.length > 0) {
            const last = root.annotations[root.annotations.length - 1]
            if (last.t === "steps") root.stepCounter = Math.max(0, root.stepCounter - 1)
            root.annotations = root.annotations.slice(0, root.annotations.length - 1)
            canvas.requestPaint()
        }
    }
    function commit() {
        if (root.pending) {
            const a = root.pending
            root.pending = null
            const big = Math.abs((a.x2 || 0) - a.x1) > 6 || Math.abs((a.y2 || 0) - a.y1) > 6
            if (a.t === "text") {
                const copy = root.annotations.slice()
                copy.push(a)
                root.annotations = copy
            } else if (a.t === "steps") {
                if (big) {
                    root.stepCounter = root.stepCounter + 1
                    const copy = root.annotations.slice()
                    copy.push({ t: "steps", x1: a.x1, y1: a.y1, x2: a.x2, y2: a.y2, n: root.stepCounter })
                    root.annotations = copy
                }
            } else if (big) {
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
    function naturalRect() {
        const list = root.annotations
        const a = list[list.length - 1]
        const sx = img.implicitWidth / Math.max(1, root.fitW)
        const sy = img.implicitHeight / Math.max(1, root.fitH)
        if (!a) return null
        const x = Math.max(0, Math.round(Math.min(a.x1, a.x2) * sx))
        const y = Math.max(0, Math.round(Math.min(a.y1, a.y2) * sy))
        const w = Math.round(Math.abs(a.x2 - a.x1) * sx)
        const h = Math.round(Math.abs(a.y2 - a.y1) * sy)
        return { x: x, y: y, w: Math.max(1, w), h: Math.max(1, h) }
    }
    function applyCrop() {
        if (root.shotPath === "") return
        let r = null
        const last = root.annotations[root.annotations.length - 1]
        if (last && last.t === "crop") r = root.naturalRect()
        if (!r) { root.message = "Draw a crop box first (Crop tool, drag on the image)"; return }
        const tmp = root.shotDir + "/.flux-crop-src.png"
        if (!root.saveTo(tmp)) { root.message = "Could not prepare the crop"; return }
        const out = root.shotPath.replace(/\.png$/i, "") + "-cropped.png"
        root.message = "Cropping..."
        opProc.kind = "crop"
        opProc.nextShot = out
        opProc.run([root.studioBin, "image", "crop", tmp, String(r.x), String(r.y), String(r.w), String(r.h), "--out", out])
    }
    function applyWatermark() {
        if (root.shotPath === "") return
        const tmp = root.shotDir + "/.flux-wm-src.png"
        if (!root.saveTo(tmp)) { root.message = "Could not prepare the watermark"; return }
        const out = root.shotPath.replace(/\.png$/i, "") + "-watermark.png"
        root.message = "Adding watermark..."
        opProc.kind = "watermark"
        opProc.nextShot = out
        opProc.run([root.studioBin, "image", "watermark", tmp, "--text", root.textLabel === "" ? "Flux Shots" : root.textLabel, "--out", out])
    }
    function applyResize() {
        if (root.shotPath === "") return
        const tmp = root.shotDir + "/.flux-rs-src.png"
        if (!root.saveTo(tmp)) { root.message = "Could not prepare the resize"; return }
        const w = Math.max(1, Math.round(root.fitW * 0 + img.implicitWidth / 2))
        const h = Math.max(1, Math.round(img.implicitHeight / 2))
        const out = root.shotPath.replace(/\.png$/i, "") + "-half.png"
        root.message = "Resizing..."
        opProc.kind = "resize"
        opProc.nextShot = out
        opProc.run([root.studioBin, "image", "resize", tmp, "--w", String(w), "--h", String(h), "--out", out])
    }
    function runRead(kind) {
        if (root.shotPath === "" && kind !== "pick" && kind !== "ruler") { root.message = "No shot open"; return }
        opProc.kind = kind
        if (kind === "pick" || kind === "ruler") opProc.run([root.shotBin, kind])
        else opProc.run([root.shotBin, kind, root.shotPath])
    }
    function shareVia(via) {
        if (root.shotPath === "") { root.message = "No shot open"; return }
        opProc.kind = "share"
        if (via === "link") opProc.run([root.shotBin, "share", root.shotPath, "link"])
        else if (via === "device") opProc.run([root.shotBin, "share", root.shotPath, "device"])
        else if (via === "mail") opProc.run([root.shotBin, "share", root.shotPath, "mail"])
        else root.message = "Unknown share target"
    }
    function pinShot() {
        if (root.shotPath === "") { root.message = "No shot open"; return }
        Quickshell.execDetached([root.shotBin, "pin", root.shotPath])
        root.message = "Pinned on screen"
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.62 * life.scrimK()
    }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(parent.width - 40, 1240)
        height: Math.min(parent.height - 40, 860)
        radius: FluxTheme.radius
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
        border.width: 1
        border.color: FluxTheme.border
        opacity: life.content * life.alpha

        Column {
            anchors { fill: parent; margins: 14 }
            spacing: 8

            // ── Toolbar row 1: tools ────────────────────────────────────
            Row {
                spacing: 6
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
                    width: Math.max(60, parent.width - 900)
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
                        { key: "redact", label: "Redact" },
                        { key: "steps", label: "Step" },
                        { key: "text", label: "Text" },
                        { key: "spotlight", label: "Spot" },
                        { key: "crop", label: "Crop" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        width: 62; height: 34; radius: 11
                        anchors.verticalCenter: parent.verticalCenter
                        color: root.tool === modelData.key ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.24) : FluxTheme.surface
                        border.width: 1
                        border.color: root.tool === modelData.key ? FluxTheme.accentColor : FluxTheme.border
                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            color: FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 11
                        }
                        TapHandler { onTapped: root.tool = modelData.key }
                    }
                }
                Rectangle {
                    visible: root.tool === "text" || root.tool === "steps"
                    anchors.verticalCenter: parent.verticalCenter
                    width: 136; height: 34; radius: 11
                    color: FluxTheme.surface
                    border.width: 1; border.color: FluxTheme.border
                    TextInput {
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: TextInput.AlignVCenter
                        text: root.textLabel
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 11
                        selectByMouse: true
                        onTextEdited: root.textLabel = text
                    }
                }
            }
            // ── Toolbar row 2: actions and quick share ──────────────────
            Row {
                spacing: 6
                width: parent.width
                Repeater {
                    model: [
                        { key: "undo", label: "Undo", w: 60 },
                        { key: "copy", label: "Copy", w: 60 },
                        { key: "save", label: "Save", w: 60 },
                        { key: "cropapply", label: "Apply crop", w: 88 },
                        { key: "watermark", label: "Watermark", w: 84 },
                        { key: "halve", label: "½ Size", w: 62 },
                        { key: "pin", label: "Pin", w: 50 },
                        { key: "ocr", label: "OCR", w: 52 },
                        { key: "qr", label: "QR", w: 46 },
                        { key: "pick", label: "Pick", w: 54 },
                        { key: "ruler", label: "Ruler", w: 60 },
                        { key: "link", label: "Flux Link", w: 82 },
                        { key: "device", label: "Send to iPad", w: 90 },
                        { key: "mail", label: "Mail", w: 54 },
                        { key: "studio", label: "Studio", w: 64 }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        width: modelData.w; height: 34; radius: 11
                        anchors.verticalCenter: parent.verticalCenter
                        color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                        Text { anchors.centerIn: parent; text: modelData.label; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                        TapHandler {
                            onTapped: {
                                switch (modelData.key) {
                                    case "undo": root.undo(); break
                                    case "copy": root.copyShot(); break
                                    case "save": root.saveShot(); break
                                    case "cropapply": root.applyCrop(); break
                                    case "watermark": root.applyWatermark(); break
                                    case "halve": root.applyResize(); break
                                    case "pin": root.pinShot(); break
                                    case "ocr": root.runRead("ocr"); break
                                    case "qr": root.runRead("qr"); break
                                    case "pick": root.runRead("pick"); break
                                    case "ruler": root.runRead("ruler"); break
                                    case "link": root.shareVia("link"); break
                                    case "device": root.shareVia("device"); break
                                    case "mail": root.shareVia("mail"); break
                                    case "studio": Quickshell.execDetached(["/usr/local/bin/flux-screenshot", "studio"]); root.close(); break
                                }
                            }
                        }
                    }
                }
                Rectangle {
                    width: 128; height: 34; radius: 11
                    anchors.verticalCenter: parent.verticalCenter
                    color: Qt.rgba(FluxTheme.accent2Color.r, FluxTheme.accent2Color.g, FluxTheme.accent2Color.b, 0.24)
                    border.width: 1; border.color: FluxTheme.accent2Color
                    Text { anchors.centerIn: parent; text: "Send to Flux AI"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                    TapHandler { onTapped: root.sendToAi() }
                }
                Rectangle {
                    width: 56; height: 34; radius: 11; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                    anchors.verticalCenter: parent.verticalCenter
                    Text { anchors.centerIn: parent; text: "Close"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                    TapHandler { onTapped: root.close() }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(40, parent.width - 1150)
                    elide: Text.ElideRight
                    text: root.message
                    color: FluxTheme.subtext
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 10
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
                        const rx = Math.max(0, Math.min(a.x1, a.x2)), ry = Math.max(0, Math.min(a.y1, a.y2))
                        const rw = Math.min(w - rx, Math.abs(a.x2 - a.x1)), rh = Math.min(h - ry, Math.abs(a.y2 - a.y1))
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
                            ctx.strokeRect(rx, ry, rw, rh)
                        } else if (a.t === "blur") {
                            // Mosaic pixelate: 12 px blocks, colours varied so the area is unreadable.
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
                        } else if (a.t === "redact") {
                            // solid opaque block: nothing underneath can be recovered
                            ctx.fillStyle = "#0b1020"
                            ctx.fillRect(rx, ry, rw, rh)
                            ctx.strokeStyle = FluxTheme.accent2Color
                            ctx.lineWidth = 2
                            ctx.strokeRect(rx, ry, rw, rh)
                        } else if (a.t === "spotlight") {
                            // dim everything outside the chosen rectangle
                            ctx.fillStyle = "rgba(4, 7, 14, 0.72)"
                            ctx.fillRect(0, 0, w, ry)
                            ctx.fillRect(0, ry + rh, w, h - ry - rh)
                            ctx.fillRect(0, ry, rx, rh)
                            ctx.fillRect(rx + rw, ry, w - rx - rw, rh)
                            ctx.strokeStyle = FluxTheme.accentColor
                            ctx.lineWidth = 2
                            ctx.strokeRect(rx, ry, rw, rh)
                        } else if (a.t === "steps") {
                            const cx = a.x1, cy = a.y1, r = 15
                            ctx.fillStyle = FluxTheme.accent2Color
                            ctx.beginPath()
                            ctx.arc(cx, cy, r, 0, Math.PI * 2)
                            ctx.fill()
                            ctx.fillStyle = "#0b1020"
                            ctx.font = "700 16px 'JetBrainsMono Nerd Font', monospace"
                            ctx.textAlign = "center"
                            ctx.textBaseline = "middle"
                            ctx.fillText(String(a.n || 1), cx, cy + 1)
                            ctx.textAlign = "start"
                            ctx.textBaseline = "alphabetic"
                        } else if (a.t === "crop") {
                            ctx.strokeStyle = FluxTheme.accent2Color
                            ctx.lineWidth = 2
                            ctx.setLineDash([8, 6])
                            ctx.strokeRect(rx, ry, rw, rh)
                            ctx.setLineDash([])
                            ctx.fillStyle = "rgba(4, 7, 14, 0.45)"
                            ctx.fillRect(0, 0, w, ry)
                            ctx.fillRect(0, ry + rh, w, h - ry - rh)
                            ctx.fillRect(0, ry, rx, rh)
                            ctx.fillRect(rx + rw, ry, w - rx - rw, rh)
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
                // OCR / QR / picker result box
                Rectangle {
                    visible: root.showResult
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 14 }
                    height: Math.min(180, Math.max(60, resultText.height + 24))
                    radius: 12
                    color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, 0.94)
                    border.width: 1; border.color: FluxTheme.accentColor
                    Text {
                        id: resultText
                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
                        width: parent.width - 20
                        text: root.resultText
                        wrapMode: Text.Wrap
                        elide: Text.ElideRight
                        maximumLineCount: 6
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 12
                    }
                    TapHandler { onTapped: root.showResult = false }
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
