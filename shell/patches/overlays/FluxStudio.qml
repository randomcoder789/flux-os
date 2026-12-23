import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"

// Flux Shots Studio: the built-in offline video editor (opened by
// `flux-screenshot studio [FILE]`, the taskbar, or any recording that stops).
// Three panes: projects + import on the left, preview and multi-track timeline
// in the middle, and the Flux AI chat panel on the right. The engine is
// /usr/local/bin/flux-studio; this file only drives it and draws its state.
// Preview frames are only requested while the window is visible (low RAM).
PanelWindow {
    id: root
    property var screen
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "studio"; open: Popups.studioOpen }
    visible: life.mapped
    readonly property string studioBin: "/usr/local/bin/flux-studio"
    readonly property string shotDir: (Quickshell.env("HOME") || "") + "/Pictures/Flux Shots"
    readonly property string home: Quickshell.env("HOME") || ""
    property var projects: []
    property var project: ({})
    property string pid: ""
    property real playhead: 0
    property string selectedClip: ""
    property string chatInput: ""
    property string status: "Ready"
    property bool busy: false
    property bool playing: false
    property bool exportOpen: false
    property string importPath: ""
    property var exportSizes: ({ "9:16": true, "16:9": false, "1:1": false, "4:5": false })
    property string exportFormat: "mp4"
    property string exportRes: "1080p"
    property bool exportBatch: false
    property bool exportThumbs: true
    property string previewPath: ""
    property int previewSeq: 0
    property string lastOutput: ""

    Component.onCompleted: { Popups.studioOpen = true; root.boot() }
    function close() { root.playing = false; Popups.studioOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open && !root.exportOpen; onActivated: root.close() }
    Shortcut { sequence: "Space"; enabled: life.open && root.pid !== ""; onActivated: root.togglePlay() }

    function boot() {
        root.refreshList()
        const p = String(Popups.studioPath || "")
        if (p !== "") {
            if (p.endsWith(".json") || !p.includes(".")) root.openProject(p)
            else importAutoProc.run([root.studioBin, "import-auto", p])
        } else if (root.pid !== "") root.refreshShow()
    }
    function refreshList() { listProc.run([root.studioBin, "list", "--json"]) }
    function refreshShow() {
        if (root.pid === "") return
        showProc.run([root.studioBin, "show", root.pid, "--json"])
    }
    function openProject(id) {
        root.pid = id
        root.selectedClip = ""
        root.playhead = 0
        root.project = ({})
        root.refreshShow()
    }
    function run(args, thenShow) {
        root.busy = true
        actProc.thenShow = thenShow !== false
        actProc.run([root.studioBin].concat(args))
    }
    function duration() {
        let d = 0
        const clips = root.project.clips || []
        for (let i = 0; i < clips.length; i++) d = Math.max(d, (clips[i].start || 0) + (clips[i].dur || 0))
        return Math.max(d, 0.1)
    }
    function clipsOn(track) {
        return (root.project.clips || []).filter(c => c.track === track)
    }
    function captionLines() {
        const tr = root.project.transcript || {}
        return (tr.segments || []).slice(0, 80)
    }
    function fmt(t) {
        const s = Math.max(0, t || 0)
        const m = Math.floor(s / 60)
        const r = s - m * 60
        return (m < 10 ? "0" : "") + m + ":" + (r < 10 ? "0" : "") + r.toFixed(1)
    }
    function togglePlay() {
        if (root.pid === "") return
        root.playing = !root.playing
    }
    function seek(t) {
        root.playhead = Math.max(0, Math.min(root.duration(), t))
        root.requestFrame()
    }
    function selected() {
        const clips = root.project.clips || []
        for (let i = 0; i < clips.length; i++) if (clips[i].id === root.selectedClip) return clips[i]
        return null
    }
    function splitAtPlayhead() {
        const c = root.selected()
        const at = Math.round((root.playhead - (c ? c.start : 0)) * 100) / 100
        if (!c || at <= 0.05 || at >= c.dur - 0.05) { root.status = "Select a clip and put the playhead inside it"; return }
        root.run(["split", root.pid, c.id, String(at)])
    }
    function trimHere() {
        const c = root.selected()
        if (!c) { root.status = "Select a clip first"; return }
        const a = Math.max(0, c.start - root.playhead)
        const b = Math.min(c.dur, c.start + c.dur - root.playhead)
        root.run(["trim", root.pid, c.id, String(Math.round(a * 100) / 100), String(Math.round(b * 100) / 100)])
    }
    function rippleDelete() {
        const c = root.selected()
        if (!c) { root.status = "Select a clip first"; return }
        root.run(["ripple", root.pid, c.id])
    }
    function cycleSpeed() {
        const c = root.selected()
        if (!c) { root.status = "Select a clip first"; return }
        const s = c.speed || 1
        const next = s < 0.75 ? 1 : (s < 1.25 ? 1.5 : (s < 1.75 ? 2 : 0.5))
        root.run(["speed", root.pid, c.id, String(next)])
    }
    function addTransition() {
        const c = root.selected()
        if (!c) { root.status = "Select a clip first"; return }
        root.run(["transition", root.pid, c.id, "fade"])
    }
    function addCaptions() { root.run(["captions", root.pid, "--style", "bold"]) }
    function transcribe() {
        root.status = "Transcribing locally..."
        root.run(["transcribe", root.pid])
    }
    function sendChat() {
        const text = root.chatInput.trim()
        if (text === "" || root.pid === "") return
        root.chatInput = ""
        root.status = "Flux AI is editing..."
        root.run(["chat", root.pid, text])
    }
    function requestFrame() {
        if (root.pid === "" || !root.visible || root.busy) return
        const out = root.home + "/.cache/flux/studio-preview.png"
        frameProc.run([root.studioBin, "frame", root.pid, String(root.playhead), "--out", out, "--run"])
    }
    function doExport() {
        if (root.pid === "") return
        const sizes = []
        for (const k in root.exportSizes) if (root.exportSizes[k]) sizes.push(k)
        if (sizes.length === 0) { root.status = "Pick at least one size"; return }
        const args = ["export", root.pid, "--size", sizes.join(","), "--res", root.exportRes, "--format", root.exportFormat, "--run"]
        if (root.exportBatch) args.push("--batch")
        if (!root.exportThumbs) args.push("--no-thumbnails")
        root.status = "Exporting " + sizes.join(", ") + "..."
        root.exportOpen = false
        root.run(args)
    }
    function toggleSize(k) {
        const next = Object.assign({}, root.exportSizes)
        next[k] = !next[k]
        root.exportSizes = next
    }

    // ── engine processes ────────────────────────────────────────────────
    Process {
        id: listProc
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.projects = JSON.parse(String(this.text).trim() || "[]") } catch (e) { root.projects = [] }
                if (root.pid === "" && root.projects.length > 0 && !Popups.studioPath) root.openProject(root.projects[0].id)
            }
        }
    }
    Process {
        id: showProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const j = JSON.parse(String(this.text).trim() || "{}")
                    if (j && j.id) {
                        root.project = j
                        root.pid = j.id
                        if (root.playhead > root.duration()) root.playhead = 0
                        root.requestFrame()
                    }
                } catch (e) { root.status = "Could not read the project" }
            }
        }
    }
    Process {
        id: frameProc
        stdout: StdioCollector {
            onStreamFinished: {
                const p = String(this.text).trim()
                if (p !== "") {
                    root.previewPath = "file://" + p + "?v=" + root.previewSeq
                    root.previewSeq = root.previewSeq + 1
                }
            }
        }
    }
    Process {
        id: actProc
        property bool thenShow: true
        stdout: StdioCollector { onStreamFinished: { root.lastOutput = String(this.text).trim() } }
        stderr: StdioCollector { onStreamFinished: { if (String(this.text).trim() !== "") root.lastOutput = String(this.text).trim() } }
        onExited: {
            root.busy = false
            root.status = root.lastOutput.split("\n").slice(-3).join("  ·  ").slice(0, 160)
            root.refreshList()
            if (root.thenShow) root.refreshShow()
        }
    }
    Process {
        id: importAutoProc
        stdout: StdioCollector {
            onStreamFinished: {
                const m = String(this.text).match(/project:\s*(\S+)/)
                if (m) { root.refreshList(); root.openProject(m[1]); root.status = "Imported" }
                else root.status = String(this.text).trim()
            }
        }
    }

    Timer {
        interval: 250
        repeat: true
        running: root.playing && root.visible && root.pid !== ""
        onTriggered: {
            const next = root.playhead + 0.25
            if (next >= root.duration()) { root.playing = false; root.playhead = root.duration(); root.requestFrame() }
            else { root.playhead = next; root.requestFrame() }
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.62 * life.scrimK()
    }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(parent.width - 32, 1420)
        height: Math.min(parent.height - 32, 880)
        radius: FluxTheme.radius
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
        border.width: 1
        border.color: FluxTheme.border
        opacity: life.content * life.alpha

        Column {
            anchors { fill: parent; margins: 14 }
            spacing: 10

            // ── Header ───────────────────────────────────────────────
            Row {
                width: parent.width
                spacing: 8
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Flux Shots Studio"
                    color: FluxTheme.text
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(80, parent.width - 560)
                    elide: Text.ElideRight
                    text: root.pid === "" ? "No project open. Import a clip to start." : (root.project.name || root.pid) + "  ·  " + (root.project.size || "9:16") + "  ·  " + root.fmt(root.duration())
                    color: FluxTheme.muted
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 11
                }
                Rectangle {
                    width: 70; height: 34; radius: 12
                    color: root.exportOpen ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.24) : FluxTheme.surface
                    border.width: 1; border.color: root.exportOpen ? FluxTheme.accentColor : FluxTheme.border
                    Text { anchors.centerIn: parent; text: "Export"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }
                    TapHandler { onTapped: root.exportOpen = !root.exportOpen }
                }
                Rectangle {
                    width: 70; height: 34; radius: 12; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: "Close"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }
                    TapHandler { onTapped: root.close() }
                }
            }

            // ── Body: projects | stage | chat ────────────────────────
            Row {
                width: parent.width
                height: parent.height - 96
                spacing: 10

                // Projects + import
                Column {
                    width: 210
                    height: parent.height
                    spacing: 8
                    Row {
                        spacing: 6
                        Rectangle {
                            width: 96; height: 32; radius: 10
                            color: Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.22)
                            border.width: 1; border.color: FluxTheme.accentColor
                            Text { anchors.centerIn: parent; text: "New project"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                            TapHandler { onTapped: root.run(["new", "Untitled reel", "--json"], true) }
                        }
                        Rectangle {
                            width: 96; height: 32; radius: 10; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                            Text { anchors.centerIn: parent; text: "Refresh"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                            TapHandler { onTapped: root.refreshList() }
                        }
                    }
                    Rectangle {
                        width: parent.width; height: 32; radius: 10; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                        TextInput {
                            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                            verticalAlignment: TextInput.AlignVCenter
                            text: root.importPath
                            color: FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 11
                            selectByMouse: true
                            onTextEdited: root.importPath = text
                        }
                    }
                    Rectangle {
                        width: parent.width; height: 30; radius: 10; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                        opacity: root.importPath !== "" && root.pid !== "" ? 1 : 0.5
                        Text { anchors.centerIn: parent; text: "Import file into project"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                        TapHandler {
                            onTapped: {
                                if (root.importPath === "" || root.pid === "") { root.status = "Open a project and type a file path"; return }
                                root.run(["import", root.pid, root.importPath.trim()])
                            }
                        }
                    }
                    Text {
                        text: "Projects (" + root.projects.length + ")"
                        color: FluxTheme.subtext
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 11
                    }
                    Flickable {
                        width: parent.width
                        height: parent.height - 170
                        clip: true
                        contentHeight: projCol.height
                        Column {
                            id: projCol
                            width: parent.width
                            spacing: 4
                            Repeater {
                                model: root.projects
                                delegate: Rectangle {
                                    required property var modelData
                                    width: projCol.width; height: 42; radius: 10
                                    color: root.pid === modelData.id ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.20) : FluxTheme.surface
                                    border.width: 1
                                    border.color: root.pid === modelData.id ? FluxTheme.accentColor : FluxTheme.border
                                    Column {
                                        anchors { fill: parent; leftMargin: 8; rightMargin: 8; topMargin: 4 }
                                        Text {
                                            width: parent.width
                                            text: modelData.name || modelData.id
                                            elide: Text.ElideRight
                                            color: FluxTheme.text
                                            font.family: "JetBrainsMono Nerd Font"
                                            font.pixelSize: 11
                                        }
                                        Text {
                                            text: modelData.size + "  ·  " + modelData.clips + " clips"
                                            color: FluxTheme.muted
                                            font.family: "JetBrainsMono Nerd Font"
                                            font.pixelSize: 10
                                        }
                                    }
                                    TapHandler { onTapped: root.openProject(modelData.id) }
                                }
                            }
                        }
                    }
                }

                // Stage + timeline
                Column {
                    width: parent.width - 210 - 280 - 20
                    height: parent.height
                    spacing: 8

                    // Preview
                    Rectangle {
                        width: parent.width
                        height: Math.max(140, parent.height - 250)
                        radius: FluxTheme.radius - 4
                        color: Qt.rgba(0, 0, 0, 0.45)
                        border.width: 1; border.color: FluxTheme.border
                        clip: true
                        Image {
                            id: preview
                            anchors.centerIn: parent
                            height: parent.height - 12
                            width: Math.min(parent.width - 12, height * 9 / 16)
                            fillMode: Image.PreserveAspectFit
                            cache: false
                            asynchronous: true
                            source: root.previewPath
                        }
                        Text {
                            visible: root.previewPath === ""
                            anchors.centerIn: parent
                            text: root.pid === "" ? "Import a clip (MP4, MOV, WebM, MKV, MP3, WAV, PNG, JPG) to begin." : "No frame yet. Move the playhead."
                            color: FluxTheme.muted
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 12
                        }
                    }

                    // Transport
                    Row {
                        spacing: 8
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 150
                            text: root.fmt(root.playhead) + " / " + root.fmt(root.duration())
                            color: FluxTheme.subtext
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 11
                            font.features: { "tnum": 1 }
                        }
                        Repeater {
                            model: [
                                { k: "play", l: "Play" }, { k: "split", l: "Split" }, { k: "trim", l: "Trim to playhead" },
                                { k: "ripple", l: "Ripple delete" }, { k: "speed", l: "Speed" }, { k: "trans", l: "Transition" },
                                { k: "undo", l: "Undo" }, { k: "redo", l: "Redo" }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                width: modelData.l.length * 7 + 18; height: 32; radius: 10
                                color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                                Text { anchors.centerIn: parent; text: modelData.l; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                                TapHandler {
                                    onTapped: {
                                        switch (modelData.k) {
                                            case "play": root.togglePlay(); break
                                            case "split": root.splitAtPlayhead(); break
                                            case "trim": root.trimHere(); break
                                            case "ripple": root.rippleDelete(); break
                                            case "speed": root.cycleSpeed(); break
                                            case "trans": root.addTransition(); break
                                            case "undo": root.run(["undo", root.pid]); break
                                            case "redo": root.run(["redo", root.pid]); break
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Scrub bar
                    Rectangle {
                        id: scrub
                        width: parent.width; height: 18; radius: 9
                        color: Qt.rgba(0, 0, 0, 0.35); border.width: 1; border.color: FluxTheme.border
                        Rectangle {
                            x: 3
                            width: Math.max(6, (scrub.width - 6) * Math.min(1, root.playhead / root.duration()))
                            height: parent.height - 6
                            y: 3
                            radius: 6
                            color: Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.55)
                        }
                        TapHandler {
                            onTapped: function(e) { root.seek((e.position.x / scrub.width) * root.duration()) }
                            onPressedChanged: function() {}
                        }
                    }

                    // Multi-track timeline (video, overlays, audio, captions)
                    Rectangle {
                        width: parent.width
                        height: Math.max(120, parent.height - 340)
                        radius: FluxTheme.radius - 4
                        color: Qt.rgba(0, 0, 0, 0.30)
                        border.width: 1; border.color: FluxTheme.border
                        clip: true

                        Column {
                            id: lanes
                            anchors { fill: parent; margins: 8 }
                            spacing: 4
                            Repeater {
                                model: [
                                    { id: "v1", name: "Video" }, { id: "o1", name: "Overlays" },
                                    { id: "a1", name: "Audio" }, { id: "c1", name: "Captions" }
                                ]
                                delegate: Item {
                                    required property var modelData
                                    width: lanes.width
                                    height: Math.max(24, (lanes.height - 12) / 4)
                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 8
                                        color: Qt.rgba(1, 1, 1, 0.03)
                                        Rectangle {
                                            width: 58; height: parent.height; radius: 8
                                            color: Qt.rgba(0, 0, 0, 0.25)
                                            Text {
                                                anchors.centerIn: parent
                                                text: modelData.name
                                                color: FluxTheme.muted
                                                font.family: "JetBrainsMono Nerd Font"
                                                font.pixelSize: 9
                                            }
                                        }
                                    }
                                    Item {
                                        x: 62
                                        width: parent.width - 62
                                        height: parent.height
                                        Repeater {
                                            model: root.clipsOn(modelData.id)
                                            delegate: Rectangle {
                                                required property var modelData
                                                property real cstart: modelData.start || 0
                                                property real cdur: Math.max(0.2, modelData.dur || 1)
                                                x: (laneClip.width) * (cstart / root.duration())
                                                width: Math.max(10, (laneClip.width) * (cdur / root.duration()) - 2)
                                                height: parent.height - 4
                                                y: 2
                                                radius: 6
                                                color: root.selectedClip === modelData.id
                                                    ? Qt.rgba(FluxTheme.accent2Color.r, FluxTheme.accent2Color.g, FluxTheme.accent2Color.b, 0.38)
                                                    : Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.26)
                                                border.width: 1
                                                border.color: root.selectedClip === modelData.id ? FluxTheme.accent2Color : FluxTheme.accentColor
                                                Text {
                                                    anchors { fill: parent; leftMargin: 5; rightMargin: 4 }
                                                    verticalAlignment: Text.AlignVCenter
                                                    elide: Text.ElideRight
                                                    text: (modelData.label || modelData.id) + (modelData.speed && modelData.speed !== 1 ? " x" + modelData.speed : "")
                                                    color: FluxTheme.text
                                                    font.family: "JetBrainsMono Nerd Font"
                                                    font.pixelSize: 10
                                                }
                                                TapHandler { onTapped: root.selectedClip = modelData.id }
                                            }
                                        }
                                    }
                                    Item { id: laneClip; anchors.fill: parent }
                                }
                            }
                        }
                        // playhead
                        Rectangle {
                            x: 70 + (lanes.width - 62) * Math.min(1, root.playhead / root.duration())
                            y: 8
                            width: 2
                            height: parent.height - 16
                            color: FluxTheme.accent2Color
                        }
                    }
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: root.status
                        color: FluxTheme.subtext
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 11
                    }
                }

                // Chat panel
                Rectangle {
                    width: 280
                    height: parent.height
                    radius: FluxTheme.radius - 4
                    color: Qt.rgba(0, 0, 0, 0.30)
                    border.width: 1; border.color: FluxTheme.border
                    Column {
                        anchors { fill: parent; margins: 10 }
                        spacing: 8
                        Text {
                            text: "Flux AI edit"
                            color: FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }
                        Row {
                            spacing: 6
                            Repeater {
                                model: [
                                    { l: "Cut silences", p: "cut the pauses and silences" },
                                    { l: "Captions", p: "add bold captions" },
                                    { l: "Lofi bed", p: "add lofi music under my voice" },
                                    { l: "9:16 reel", p: "make a 9:16 reel with a text hook" }
                                ]
                                delegate: Rectangle {
                                    required property var modelData
                                    width: modelData.l.length * 6.6 + 14; height: 24; radius: 12
                                    color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                                    Text { anchors.centerIn: parent; text: modelData.l; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 10 }
                                    TapHandler { onTapped: { if (root.pid !== "") root.run(["chat", root.pid, modelData.p]) } }
                                }
                            }
                        }
                        Flickable {
                            width: parent.width
                            height: parent.height - 100
                            clip: true
                            contentHeight: chatCol.height
                            Column {
                                id: chatCol
                                width: parent.width
                                spacing: 6
                                Repeater {
                                    model: (root.project.chat || []).slice(-24)
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: chatCol.width
                                        height: chatText.implicitHeight + 12
                                        radius: 8
                                        color: modelData.role === "user"
                                            ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.18)
                                            : Qt.rgba(1, 1, 1, 0.05)
                                        Text {
                                            id: chatText
                                            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 6 }
                                            width: parent.width - 12
                                            wrapMode: Text.Wrap
                                            text: (modelData.role === "user" ? "You: " : "Flux AI: ") + modelData.text
                                            color: FluxTheme.text
                                            font.family: "JetBrainsMono Nerd Font"
                                            font.pixelSize: 11
                                        }
                                    }
                                }
                            }
                        }
                        Rectangle {
                            width: parent.width; height: 34; radius: 10
                            color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                            TextInput {
                                id: chatField
                                anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                                verticalAlignment: TextInput.AlignVCenter
                                text: root.chatInput
                                color: FluxTheme.text
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: 11
                                selectByMouse: true
                                onTextEdited: root.chatInput = text
                                onAccepted: root.sendChat()
                            }
                        }
                        Row {
                            spacing: 6
                            Rectangle {
                                width: 120; height: 30; radius: 10
                                color: Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.24)
                                border.width: 1; border.color: FluxTheme.accentColor
                                Text { anchors.centerIn: parent; text: "Send to Flux AI"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                                TapHandler { onTapped: root.sendChat() }
                            }
                            Rectangle {
                                width: 110; height: 30; radius: 10; color: FluxTheme.surface; border.width: 1; border.color: FluxTheme.border
                                Text { anchors.centerIn: parent; text: "Caption tools"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                                TapHandler { onTapped: root.addCaptions() }
                            }
                        }
                    }
                }
            }
        }

        // ── Export sheet ─────────────────────────────────────────────
        Rectangle {
            visible: root.exportOpen
            anchors.centerIn: parent
            width: Math.min(parent.width - 80, 520)
            height: 340
            radius: FluxTheme.radius
            color: FluxTheme.surface
            border.width: 1; border.color: FluxTheme.accentColor
            Column {
                anchors { fill: parent; margins: 16 }
                spacing: 10
                Text {
                    text: "Export"
                    color: FluxTheme.text
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }
                Row {
                    spacing: 6
                    Repeater {
                        model: ["9:16", "16:9", "1:1", "4:5"]
                        delegate: Rectangle {
                            required property var modelData
                            width: 64; height: 30; radius: 10
                            color: root.exportSizes[modelData] ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.30) : Qt.rgba(1, 1, 1, 0.04)
                            border.width: 1; border.color: root.exportSizes[modelData] ? FluxTheme.accentColor : FluxTheme.border
                            Text { anchors.centerIn: parent; text: modelData; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                            TapHandler { onTapped: root.toggleSize(modelData) }
                        }
                    }
                }
                Row {
                    spacing: 6
                    Repeater {
                        model: ["mp4", "h265", "webm", "gif"]
                        delegate: Rectangle {
                            required property var modelData
                            width: 64; height: 30; radius: 10
                            color: root.exportFormat === modelData ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.30) : Qt.rgba(1, 1, 1, 0.04)
                            border.width: 1; border.color: root.exportFormat === modelData ? FluxTheme.accentColor : FluxTheme.border
                            Text { anchors.centerIn: parent; text: modelData; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                            TapHandler { onTapped: root.exportFormat = modelData }
                        }
                    }
                }
                Row {
                    spacing: 6
                    Repeater {
                        model: ["720p", "1080p", "4K"]
                        delegate: Rectangle {
                            required property var modelData
                            width: 70; height: 30; radius: 10
                            color: root.exportRes === modelData ? Qt.rgba(FluxTheme.accent2Color.r, FluxTheme.accent2Color.g, FluxTheme.accent2Color.b, 0.28) : Qt.rgba(1, 1, 1, 0.04)
                            border.width: 1; border.color: root.exportRes === modelData ? FluxTheme.accent2Color : FluxTheme.border
                            Text { anchors.centerIn: parent; text: modelData; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                            TapHandler { onTapped: root.exportRes = modelData }
                        }
                    }
                }
                Row {
                    spacing: 16
                    Text {
                        text: (root.exportBatch ? "☑" : "☐") + " Batch (one file per size)"
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 11
                        TapHandler { onTapped: root.exportBatch = !root.exportBatch }
                    }
                    Text {
                        text: (root.exportThumbs ? "☑" : "☐") + " Thumbnail"
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 11
                        TapHandler { onTapped: root.exportThumbs = !root.exportThumbs }
                    }
                }
                Text {
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: "Exports are written to the project's renders folder. The render uses the on-device GPU when available and never leaves this machine."
                    color: FluxTheme.muted
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 10
                }
                Row {
                    spacing: 8
                    Rectangle {
                        width: 120; height: 34; radius: 10
                        color: Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.26)
                        border.width: 1; border.color: FluxTheme.accentColor
                        Text { anchors.centerIn: parent; text: "Export now"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }
                        TapHandler { onTapped: root.doExport() }
                    }
                    Rectangle {
                        width: 80; height: 34; radius: 10; color: Qt.rgba(1, 1, 1, 0.05); border.width: 1; border.color: FluxTheme.border
                        Text { anchors.centerIn: parent; text: "Cancel"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }
                        TapHandler { onTapped: root.exportOpen = false }
                    }
                }
            }
        }
    }
}
