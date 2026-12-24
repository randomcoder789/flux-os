import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"
import "../components/controls"

// Flux AI wheel: a ring of actions on what is on screen.
// Open with the AI key (SUPER+A) or Matt's emoji button (keyd -> F20).
// Actions: explain, fix, summarise, rewrite, screenshot to AI.
PanelWindow {
    id: root
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "ai-wheel"; open: Popups.aiWheelOpen }
    visible: life.mapped
    Component.onCompleted: {
        Popups.aiWheelOpen = true
        if (Popups.aiWheelAction !== "") runAction(Popups.aiWheelAction)
    }
    function close() { Popups.aiWheelOpen = false; Popups.aiWheelAction = "" }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }

    property string answer: ""
    property string status: ""
    property string pendingAction: ""
    property string pendingPrompt: ""
    property string contextText: ""
    property string shotPath: ""

    Connections {
        target: Popups
        function onAiWheelActionChanged() {
            if (Popups.aiWheelOpen && Popups.aiWheelAction !== "") {
                root.runAction(Popups.aiWheelAction)
            }
        }
    }

    readonly property var actions: [
        { id: "explain", label: "Explain", glyph: "?" },
        { id: "fix", label: "Fix", glyph: "!" },
        { id: "summarise", label: "Summarise", glyph: "=" },
        { id: "rewrite", label: "Rewrite", glyph: "~" },
        { id: "screenshot", label: "Screenshot", glyph: "*" },
        { id: "mic", label: "Microphone", glyph: "M" }
    ]
    property string recentText: ""

    Process {
        id: recentProc
        command: ["/usr/local/bin/flux-ai-tools", "wheel", "list"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.recentText = String(this.text).trim()
        }
    }
    Process {
        id: micProc
        command: ["/usr/local/bin/flux-dictate", "transcribe"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const t = String(this.text).trim()
                if (t !== "") root.answer = t
            }
        }
        onExited: root.status = ""
    }
    Component.onCompleted: recentProc.running = true
    // Honour ai.wheel_actions from the shared theme file; keep all actions as a fallback.
    readonly property var enabledActions: {
        const wanted = FluxTheme.wheelActions || []
        const ids = wanted.map(function (x) { return String(x).toLowerCase() })
        if (ids.length === 0) return actions
        const picked = actions.filter(function (a) { return ids.indexOf(a.id) >= 0 })
        return picked.length > 0 ? picked : actions
    }

    function labelFor(id) {
        for (let i = 0; i < enabledActions.length; i++) if (enabledActions[i].id === id) return enabledActions[i].label
        return id
    }
    function promptFor(id) {
        if (id === "rewrite") return "Rewrite the text on screen to be clearer. Keep its meaning."
        if (id === "screenshot") return "Look at this screenshot and explain what matters."
        return "Help me with what is on screen."
    }
    function runAction(id) {
        Popups.aiWheelAction = ""
        if (id === "mic") {
            root.pendingAction = id
            root.answer = ""
            root.status = "Listening..."
            micProc.running = true
            return
        }
        root.pendingAction = id
        root.answer = ""
        root.status = "Reading what is on screen..."
        root.contextText = ""
        root.shotPath = ""
        contextProc.command = id === "screenshot"
            ? ["/usr/bin/flux-ai-context", "--screenshot"]
            : ["/usr/bin/flux-ai-context"]
        contextProc.running = true
    }

    Process {
        id: contextProc
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = String(this.text).trim()
                try {
                    const j = JSON.parse(raw)
                    root.contextText = String(j.text || "")
                    root.shotPath = String(j.screenshot || "")
                    if (j.title) root.contextText = "Window: " + j.title + "\n" + root.contextText
                } catch (e) { root.contextText = "" }
            }
        }
        onExited: {
            root.status = "Thinking..."
            const action = root.pendingAction === "rewrite" ? "draft"
                : (root.pendingAction === "screenshot" ? "ask" : root.pendingAction)
            let cmd = ["/usr/bin/flux-ai-client", "ask", "--action", action, "--prompt", root.promptFor(root.pendingAction)]
            if (root.contextText !== "") cmd = cmd.concat(["--context-text", root.contextText])
            if (root.pendingAction === "screenshot" && root.shotPath !== "") cmd = cmd.concat(["--image", root.shotPath])
            askProc.command = cmd
            askProc.running = true
        }
    }
    Process {
        id: askProc
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const t = String(this.text).trim()
                if (t !== "") root.answer = t
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const t = String(this.text).trim()
                if (t !== "" && root.answer === "") root.answer = t
            }
        }
        onExited: { root.status = "" }
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.42 * life.scrimK()
        MouseArea { anchors.fill: parent; onClicked: root.close() }
    }

    Item {
        id: wheel
        anchors.centerIn: parent
        width: root.theme.px(420)
        height: root.theme.px(420)
        opacity: life.content * life.alpha

        Rectangle {
            anchors.centerIn: parent
            width: root.theme.px(150); height: width; radius: width / 2
            color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
            border.width: 2
            border.color: FluxTheme.accentColor
            Text {
                anchors.centerIn: parent
                text: root.status !== "" ? root.status : (root.recentText !== "" ? "Flux AI\n" + root.recentText : "Flux AI")
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: root.theme.typeCaption
                wrapMode: Text.Wrap
                width: parent.width - 24
                horizontalAlignment: Text.AlignHCenter
            }
        }
        Repeater {
            model: root.enabledActions
            delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property real ang: (-90 + index * (360 / root.enabledActions.length)) * Math.PI / 180
                x: wheel.width / 2 + Math.cos(ang) * root.theme.px(160) - width / 2
                y: wheel.height / 2 + Math.sin(ang) * root.theme.px(160) - height / 2
                width: root.theme.touchMode ? root.theme.px(86) : root.theme.px(76)
                height: width
                radius: width / 2
                color: Qt.rgba(FluxTheme.surface.r, FluxTheme.surface.g, FluxTheme.surface.b, 0.96)
                border.width: 1
                border.color: modelData.id === root.pendingAction ? FluxTheme.accent2Color : FluxTheme.border
                Column {
                    anchors.centerIn: parent
                    spacing: 2
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: modelData.glyph
                        color: FluxTheme.accentColor
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: root.theme.fs(16)
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: modelData.label
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: root.theme.typeCaption
                    }
                }
                TapHandler { onTapped: root.runAction(modelData.id) }
            }
        }
    }

    Rectangle {
        id: answerCard
        visible: root.answer !== ""
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.theme.px(28)
        width: Math.min(parent.width - root.theme.px(48), root.theme.px(700))
        height: root.theme.px(210)
        radius: FluxTheme.radius + 4
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
        border.width: 1
        border.color: FluxTheme.border
        Flickable {
            anchors.fill: parent
            anchors.margins: root.theme.px(14)
            clip: true
            contentWidth: width
            contentHeight: answerText.height
            Text {
                id: answerText
                width: parent.width
                text: root.answer
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: root.theme.typeBody
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }
        }
    }
}
